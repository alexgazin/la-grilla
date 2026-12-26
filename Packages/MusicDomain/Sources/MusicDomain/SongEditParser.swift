import Foundation

/// Local RU/EN parser for edits of the open project. It works without network
/// or a system model. Scope (section occurrence, bars) and protected parts are
/// established first; events are computed only by SongEditor afterwards.
/// The parser recognises words and their forms, not whole stored examples:
/// it handles numerals, "first two", "last", "before the second chorus",
/// "every other bar", exceptions ("everything except the bass"), negation
/// ("don't remove the hats") and single-letter typos in longer words.
public enum SongEditParser {

    // MARK: Public API

    public static func intent(_ text: String, project: Project?) -> SongEditIntent {
        if SongFormBrief.recognizes(text) { return .create }
        // 59: "chorus strings and brass" chooses instruments, a song action (`instrumentActions`,
        // applied by the bar edit's words on this iPhone or by Claude), not this parser's note edit.
        if let project, !instrumentActions(text, project: project).isEmpty { return .unknown }
        let clauses = Self.clauses(Self.tokens(text))
        let edits = clauses.map { analyse($0, project: project) }
        let hasAction = edits.contains { ($0.action != nil && $0.action != .make) || $0.kind != nil }
        let hasScope = edits.contains { $0.hasScope }
        let hasPart = edits.contains { !$0.targets.isEmpty || $0.fillNoun }
        // "Make a chillhop beat at 88 bpm, 8 bars, laid back keys" describes a new
        // song: it starts with a creation verb, the offline arranger understands
        // it, and it names no place in the open song (section, first/last bars).
        let names = edits.contains { $0.sectionKind != nil || $0.sectionName != nil || $0.firstBars != nil || $0.lastBars != nil || $0.everyOther }
        let normalized = normalize(text).trimmingCharacters(in: .whitespacesAndNewlines)
        let creationVerb = ["create ", "make ", "generate ", "compose ", "создай ", "сделай ", "сгенерируй ", "сочини ", "напиши "].contains { normalized.hasPrefix($0) }
        if creationVerb, !names, (try? TrackBrief.offlineCreationRequest(text)) != nil { return .create }
        if project != nil, hasAction, hasPart || hasScope { return .edit }
        if (try? TrackBrief.offlineCreationRequest(text)) != nil { return .create }
        if project != nil, (hasAction && hasPart) || (edits.contains { $0.action == .make } && hasScope) { return .edit }
        return .unknown
    }

    /// `bars` (57): song bars the edit is limited to (the Grid's bar selection, 0-based, upper
    /// bound exclusive). A request without its own place applies to these bars; first/last bars
    /// count inside them; operations are clipped to them and one that falls outside is a problem.
    public static func plan(_ text: String, project: Project, selectedSectionID: UUID? = nil, bars scope: Range<Int>? = nil) -> SongEditPlan {
        let total = project.length / barTicks
        let scope = scope.map { max(0, $0.lowerBound)..<min(total, $0.upperBound) }.flatMap { $0.isEmpty ? nil : $0 }
        var plan = SongEditPlan(projectID: project.id, baseRevision: project.revision, text: text,
                                protectedTracks: [], protectedPads: [], operations: [], problems: [], choices: [])
        let original = Array(text)
        let tokens = Self.tokens(text)
        let clauseList = Self.clauses(tokens)
        var analysed = clauseList.map { analyse($0, project: project) }
        // I42: "here" / "in this section" means the selected section.
        if let selected = selectedSectionID, let section = project.sections.first(where: { $0.id == selected }) {
            for i in analysed.indices where analysed[i].here && analysed[i].sectionKind == nil && analysed[i].sectionName == nil {
                analysed[i].selectedSection = section.id
            }
        }
        func fragment(_ clause: [Token]) -> String {
            guard let first = clause.first, let last = clause.last else { return "" }
            let lower = first.offset, upper = last.offset + last.length
            if upper <= original.count { return String(original[lower..<upper]) }
            return clause.map(\.text).joined(separator: " ")
        }
        // 1. Protected parts.
        for (clause, edit) in zip(clauseList, analysed) where edit.action == .keep && edit.kind == nil {
            let ids = resolve(edit.targets, except: edit.exceptions, project: project, forEdit: false)
            if ids.isEmpty { plan.problems.append(.init(fragment: fragment(clause), reason: .missing)); continue }
            for id in ids {
                if id.pads == nil { if !plan.protectedTracks.contains(id.trackID) { plan.protectedTracks.append(id.trackID) } }
                else if !plan.protectedPads.contains(id) { plan.protectedPads.append(id) }
            }
        }
        // I39: locked parts are always kept.
        for track in project.tracks where track.locked == true && !plan.protectedTracks.contains(track.id) { plan.protectedTracks.append(track.id) }
        // 2. Operations in the established scope.
        for (clause, edit) in zip(clauseList, analysed) {
            guard edit.action != .keep || edit.kind != nil else { continue }
            guard let kind = edit.kind else {
                if edit.meaningful { plan.problems.append(.init(fragment: fragment(clause), reason: .unsupported)) }
                continue
            }
            var resolution = resolveOperations(kind: kind, edit: edit, project: project, protected: plan.protectedTracks, protectedPads: plan.protectedPads, scope: scope)
            if let scope { resolution = clip(resolution, to: scope) }
            switch resolution {
            case .operations(let ops):
                let audible = ops.filter { sounds($0, in: project) }
                if audible.isEmpty { plan.problems.append(.init(fragment: fragment(clause), reason: .silent)) }
                plan.operations.append(contentsOf: audible)
            case .choices(let choices): plan.choices.append(contentsOf: choices)
            case .problem(let reason): plan.problems.append(.init(fragment: fragment(clause), reason: reason))
            }
        }
        // 84: "Delete everything and write a waltz" is a new song: the part this parser knows would leave an empty one.
        let writes = tokens.contains { ["write", "compose", "create", "generate", "напиши", "сочини", "создай", "сгенерируй"].contains($0.text) }
        if !plan.problems.isEmpty || writes, zip(clauseList, analysed).contains(where: { $0.1.kind == .remove && $0.1.targets == [.all] && $0.1.exceptions.isEmpty && !$0.1.hasScope }) {
            plan.operations = []; plan.choices = []
            if plan.problems.isEmpty { plan.problems.append(.init(fragment: text, reason: .unsupported)) }
        }
        // 3. Contradictions with protection or between operations.
        for (index, op) in plan.operations.enumerated() {
            let padConflict = plan.protectedPads.contains { kept in
                kept.trackID == op.target.trackID && (op.target.pads.map { !Set($0).isDisjoint(with: kept.pads ?? []) } ?? true)
            }
            if plan.protectedTracks.contains(op.target.trackID) || (padConflict && op.kind != .fill) {
                plan.problems.append(.init(fragment: describe(op, project: project), reason: .contradiction))
            }
            if changesDerivedBass(op, project: project) {
                if let bass = project.tracks.first(where: { $0.role == .bass }), plan.protectedTracks.contains(bass.id) {
                    plan.problems.append(.init(fragment: describe(op, project: project), reason: .derivedBass))
                }
            }
            for other in plan.operations[(index + 1)...] where other.target.trackID == op.target.trackID && other.bars.overlaps(op.bars) {
                let pair = Set([op.kind, other.kind])
                if pair == [.denser, .sparser] || pair == [.fadeIn, .fadeOut] || pair == [.darker, .brighter] || (pair.contains(.remove) && pair.count == 2 && !pair.contains(.fill) && padsOverlap(op, other)) {
                    plan.problems.append(.init(fragment: describe(op, project: project) + " / " + describe(other, project: project), reason: .contradiction))
                }
            }
        }
        if plan.operations.isEmpty, plan.choices.isEmpty, plan.problems.isEmpty, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            plan.problems.append(.init(fragment: text, reason: .unsupported))
        }
        return plan
    }

    /// Whether the operation's part plays in its bars (fill and arpeggio create new material).
    static func sounds(_ op: SongEditOperation, in project: Project) -> Bool {
        if [.fill, .arpeggiate, .hook, .stopBreak, .bassFromKick, .duplicateSection, .tension].contains(op.kind) { return true }
        // Darker or brighter changes something only where a chord can take the mood.
        if op.kind == .darker || op.kind == .brighter { return !MoodHarmony.changes(op.kind == .darker ? .darker : .brighter, bars: op.bars, project: project).isEmpty }
        guard let index = project.tracks.firstIndex(where: { $0.id == op.target.trackID }) else { return false }
        let range = op.bars.lowerBound * barTicks..<op.bars.upperBound * barTicks
        let pads = op.target.pads.map(Set.init)
        return Compiler.notes(project, range: range).contains { $0.track == index && (pads?.contains($0.pad) ?? true) }
    }

    static func padsOverlap(_ a: SongEditOperation, _ b: SongEditOperation) -> Bool {
        guard let x = a.target.pads, let y = b.target.pads else { return true }
        return !Set(x).isDisjoint(with: y)
    }

    static func describe(_ op: SongEditOperation, project: Project) -> String { op.summary(in: project) }

    /// Changing chord timing or presence changes a bass that is derived from chords.
    static func changesDerivedBass(_ op: SongEditOperation, project: Project) -> Bool {
        guard project.tracks.contains(where: { $0.role == .bass }),
              project.tracks.first(where: { $0.id == op.target.trackID })?.role == .harmony else { return op.kind == .arpeggiate && op.replacesChords && project.tracks.contains { $0.role == .bass } }
        return [.remove, .denser, .sparser, .delay, .stopBreak, .reharmonize, .darker, .brighter, .tension].contains(op.kind)
    }

    /// 57 · Keeps a resolution inside the selected bars: ranges are cut to them; a fill, stop or
    /// tension must sit on a selected bar; copying a part is not a bar edit.
    static func clip(_ resolution: Resolution, to scope: Range<Int>) -> Resolution {
        func clipped(_ op: SongEditOperation) -> SongEditOperation? {
            switch op.kind {
            case .duplicateSection: return nil
            case .fill, .stopBreak, .tension:
                return op.bars.lowerBound >= scope.lowerBound && op.bars.upperBound <= scope.upperBound ? op : nil
            default:
                let lower = max(op.bars.lowerBound, scope.lowerBound), upper = min(op.bars.upperBound, scope.upperBound)
                guard lower < upper else { return nil }
                var copy = op; copy.bars = lower..<upper
                return copy
            }
        }
        switch resolution {
        case .problem: return resolution
        case .operations(let ops):
            let kept = ops.compactMap(clipped)
            return kept.isEmpty ? .problem(ops.contains { $0.kind == .duplicateSection } ? .unsupported : .missing) : .operations(kept)
        case .choices(let choices):
            let kept = choices.compactMap { choice -> SongEditChoice? in
                let ops = choice.operations.compactMap(clipped)
                guard ops.count == choice.operations.count, !ops.isEmpty else { return nil }
                return SongEditChoice(label: choice.label, sectionID: choice.sectionID, operations: ops)
            }
            if kept.isEmpty { return .problem(choices.contains { $0.operations.contains { $0.kind == .duplicateSection } } ? .unsupported : .missing) }
            return kept.count == 1 ? .operations(kept[0].operations) : .choices(kept)
        }
    }

    // MARK: Tokens

    struct Token: Equatable {
        var text: String
        var offset: Int
        var length: Int
        var isPunctuation: Bool { text.count == 1 && ",.;!?".contains(text) }
    }

    static func normalize(_ text: String) -> String {
        String(text.lowercased().map { c -> Character in
            switch c { case "ё": "е"; case "–", "—": "-"; case "’": "'"; default: c }
        })
    }

    static func tokens(_ text: String) -> [Token] {
        let chars = Array(normalize(text))
        var result: [Token] = [], current = "", start = 0
        func flush(_ end: Int) { if !current.isEmpty { result.append(Token(text: current, offset: start, length: end - start)); current = "" } }
        for (i, c) in chars.enumerated() {
            if c.isLetter || c.isNumber || c == "#" || c == "♭" || c == "♯" || c == "/" || c == "'" || (c == "-" && !current.isEmpty && i + 1 < chars.count && (chars[i + 1].isLetter || chars[i + 1].isNumber)) {
                if current.isEmpty { start = i }
                current.append(c)
            } else {
                flush(i)
                if ",.;!?\n".contains(c) { result.append(Token(text: c == "\n" ? "." : String(c), offset: i, length: 1)) }
            }
        }
        flush(chars.count)
        return result
    }

    static let joiners: Set<String> = [",", "и", "а", "но", "затем", "потом", "and", "then", "but", "also", "также", "плюс", "plus"]

    /// Sentences split at . ; ! ? and then into segments at "and", "but",
    /// "then" or a comma. A segment without its own action or edit word joins
    /// the previous segment (or the next one at the start), so "bass and chords
    /// keep" and "remove the kick and the hats" stay one instruction while
    /// "remove the kick and add a fill" becomes two.
    static func clauses(_ tokens: [Token]) -> [[Token]] {
        var sentences: [[Token]] = [[]]
        for t in tokens {
            if [".", ";", "!", "?"].contains(t.text) { if !(sentences.last?.isEmpty ?? true) { sentences.append([]) } }
            else { sentences[sentences.count - 1].append(t) }
        }
        var result: [[Token]] = []
        for sentence in sentences where !sentence.isEmpty {
            var segments: [[Token]] = [[]]
            for (place, t) in sentence.enumerated() {
                // 84: "Remove everything but the guitar": an exception, no second instruction.
                if t.text == "but", let last = segments.last?.last?.text, any(last, ["everything", "all", "anything", "track", "instrument"]), place + 1 < sentence.count, sentence[place + 1].text != "not" {
                    var except = t; except.text = "except"
                    segments[segments.count - 1].append(except); continue
                }
                if joiners.contains(t.text) { if !(segments.last?.isEmpty ?? true) { segments.append([]) }; continue }
                segments[segments.count - 1].append(t)
            }
            segments.removeAll { $0.isEmpty }
            var merged: [[Token]] = []
            var carry: [Token] = []
            for var segment in segments {
                var words = segment.map(\.text)
                // 84: "Darker chords but not the drums", «темнее, но не барабаны»: an exception to what stands before.
                if !merged.isEmpty, words.count > 1, ["not", "не"].contains(words[0]), !bearsAction(words) { segment[0].text = "except"; words[0] = "except" }
                if bearsAction(words) {
                    merged.append(carry + segment); carry = []
                } else if merged.isEmpty {
                    carry += segment
                } else {
                    merged[merged.count - 1] += segment
                }
            }
            if !carry.isEmpty { if merged.isEmpty { merged.append(carry) } else { merged[0] = carry + merged[0] } }
            result += merged
        }
        return result
    }

    /// Whether a segment carries its own instruction (an action or edit word).
    static func bearsAction(_ words: [String]) -> Bool {
        words.enumerated().contains { i, w in
            any(w, Lexicon.keep + Lexicon.remove + Lexicon.add + Lexicon.make + Lexicon.fill + Lexicon.arpeggio + Lexicon.delay
                + Lexicon.denser + Lexicon.sparser + Lexicon.fadeIn + Lexicon.fadeOut + ["fade", "введи", "вводи", "выведи", "затух"]
                + Lexicon.darker + Lexicon.brighter + Lexicon.tension)
                || (w == "не" && i + 1 < words.count && any(words[i + 1], ["трога", "меня", "измен"] + Lexicon.remove + Lexicon.keep))
                || leavesAlone(words, at: i)
                || w == "без" || w == "without"
        }
    }

    /// 84 · "Don't touch the drums", "do not change the bass", "never touch".
    static func leavesAlone(_ words: [String], at index: Int) -> Bool {
        guard ["don't", "dont", "not", "never", "without"].contains(words[index]), index + 1 < words.count else { return false }
        return ["touch", "touching", "change", "changing", "alter", "edit"].contains(words[index + 1])
    }

    static func startsAction(_ tokens: [Token], at i: Int) -> Bool {
        let t = tokens[i].text
        if t == "не" || t == "don't" || t == "dont" || t == "do" { return i + 1 < tokens.count && startsAction(tokens, at: i + 1) }
        return Lexicon.actionStart.contains { matches(t, $0) }
    }

    static func clauseHasAction(_ clause: [Token]) -> Bool { clause.indices.contains { startsAction(clause, at: $0) } }

    // MARK: Fuzzy matching

    /// A token matches a stem when it starts with it, or (for stems of four or
    /// more letters) when its prefix differs by one edit, keeping the first letter.
    static func matches(_ token: String, _ stem: String) -> Bool {
        if token.hasPrefix(stem) { return true }
        guard stem.count >= 5, token.count >= stem.count - 1, token.first == stem.first else { return false }
        let a = Array(token.prefix(stem.count + 1)), b = Array(stem)
        // Edit distance between the stem and the best-matching prefix of the token.
        var previous = Array(0...b.count)
        var best = Int.max
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            if i >= b.count - 1 { best = min(best, row[b.count]) }
            previous = row
        }
        return best <= 1
    }

    static func any(_ token: String, _ stems: [String]) -> Bool { stems.contains { matches(token, $0) } }
    static func exact(_ token: String, _ words: [String]) -> Bool { words.contains(token) }

    // MARK: Clause analysis

    enum Action: Equatable { case keep, remove, add, make }
    enum TargetSpec: Equatable { case pads([Int]), drums, bass, harmony, keys, melody, track(UUID), all
        /// 84: an instrument the words name and no track plays.
        case absent
    }
    enum Place: Equatable { case inside, before, after }

    struct Edit {
        init() {}
        init(copying other: Edit, variants: Bool) { self = other; self.variants = variants }
        var action: Action?
        var kind: SongEditOperation.Kind?
        var targets: [TargetSpec] = []
        var exceptions: [TargetSpec] = []
        var fillNoun = false
        var sectionKind: [String]? = nil
        var sectionName: String? = nil
        var sectionOrdinal: Int? = nil   // 1-based; -1 = last
        var place: Place = .inside
        var firstBars: Int? = nil
        var lastBars: Int? = nil
        var barRange: ClosedRange<Int>? = nil // 1-based inclusive
        var everyOther = false
        var delayTicks: Int? = nil
        var percent: Int? = nil
        var here = false
        var selectedSection: UUID? = nil
        var variants = false
        var copyBars = 0
        var style: HarmonyStyle = .expressive
        var steps: Int = 1
        var delayMilliseconds: Double? = nil
        var fillTicks = 2 * ppq
        var replacesChords = false
        var meaningful = false
        var hasScope: Bool { sectionKind != nil || sectionName != nil || firstBars != nil || lastBars != nil || barRange != nil || everyOther }
    }

    static func number(_ token: String) -> Int? {
        if let n = Int(token.trimmingCharacters(in: CharacterSet(charactersIn: "-йгмоыхяе"))), (1...64).contains(n) { return n }
        let digits = token.prefix { $0.isNumber }
        if !digits.isEmpty, let n = Int(digits), (1...64).contains(n) { return n }
        for (value, words) in Lexicon.numbers where words.contains(where: { token == $0 || (token.count > 3 && $0.count >= 4 && token.hasPrefix($0)) }) { return value }
        return nil
    }

    static func analyse(_ clause: [Token], project: Project?) -> Edit {
        var edit = Edit()
        let words = clause.map(\.text).filter { !Token(text: $0, offset: 0, length: 0).isPunctuation }
        edit.meaningful = words.contains { !Lexicon.stopwords.contains($0) && $0.count > 2 }
        // Action and its negation.
        for (i, w) in words.enumerated() {
            let negated = i > 0 && ["не", "don't", "dont", "never", "not"].contains(words[i - 1])
                || (i > 1 && words[i - 2] == "do" && words[i - 1] == "not")
            var found: Action?
            if any(w, Lexicon.keep) || (w == "не" && i + 1 < words.count && any(words[i + 1], ["трога", "меня", "измен"])) || leavesAlone(words, at: i) { found = .keep }
            else if any(w, Lexicon.remove) { found = .remove }
            else if any(w, Lexicon.add) { found = .add }
            else if any(w, Lexicon.make) { found = .make }
            guard var action = found else { continue }
            if w == "не" || leavesAlone(words, at: i) { action = .keep }
            else if negated { action = action == .remove ? .keep : (action == .keep ? .remove : action) }
            if edit.action == nil || (edit.action == .make && action != .make) { edit.action = action }
        }
        let text = " " + words.joined(separator: " ") + " "
        func phrase(_ list: [String]) -> Bool { list.contains { text.contains(" " + $0) } }
        // Operation kind.
        edit.fillNoun = words.contains { any($0, Lexicon.fill) }
        let stopBreak = phrase(["стоп-брейк", "стоп брейк", "stop-break", "stop break", "стоп‑брейк"]) || words.contains("стоп-брейк") || words.contains("stop-break")
        let fadeWord = words.firstIndex { $0 == "fade" || $0 == "fades" || $0 == "fading" }
        let fadeOutWord = fadeWord.map { f in words[f...].contains("out") } ?? false
        let fadeInWord = fadeWord.map { f in words[(f + 1)...].contains("in") && !words[f...].contains("out") } ?? false
        if phrase(Lexicon.fadeOutPhrases) || fadeOutWord || words.contains(where: { any($0, Lexicon.fadeOut) }) { edit.kind = .fadeOut }
        else if phrase(Lexicon.fadeInPhrases) || fadeInWord || words.contains(where: { any($0, Lexicon.fadeIn) }) { edit.kind = .fadeIn }
        else if fadeWord != nil { edit.kind = .fadeOut }
        else if phrase(["бас по бочке", "бас за бочкой", "бас под бочку", "bass from the kick", "bass follow the kick", "bass follows the kick", "bass to the kick", "bass with the kick"]) { edit.kind = .bassFromKick; edit.targets = [.bass] }
        // 57 · Mood words: the chords get darker, brighter or build tension (MoodHarmony).
        else if words.contains(where: { any($0, Lexicon.tension) }) || phrase(["build up", "build-up", "build tension"]) { edit.kind = .tension }
        // 65: a key the words name («в до миноре», "C major") is no mood: «миноре» is not «минорнее».
        else if moodWords(words).contains(where: { any($0, Lexicon.darker) }) { edit.kind = .darker }
        else if moodWords(words).contains(where: { any($0, Lexicon.brighter) }) { edit.kind = .brighter }
        else if words.contains(where: { any($0, ["очелове", "humaniz", "humanis", "живее", "loosen"]) }) { edit.kind = .humanize }
        else if words.contains(where: { any($0, ["свинг", "swing", "шаффл", "shuffle"]) }) {
            edit.kind = .swing
            edit.percent = words.compactMap { w in Int(w.trimmingCharacters(in: CharacterSet(charactersIn: "%"))) }.first { (50...75).contains($0) }
        }
        else if words.contains(where: { any($0, ["транспон", "transpos", "ступен", "step", "steps", "октав", "octave"]) }) && words.contains(where: { any($0, ["вверх", "выше", "подним", "up", "higher", "raise", "вниз", "ниже", "опусти", "down", "lower"]) }) {
            edit.kind = .scaleShift
            let down = words.contains { any($0, ["вниз", "ниже", "опусти", "down", "lower"]) }
            let octave = words.contains { any($0, ["октав", "octave"]) }
            let count = words.compactMap { cardinal($0) }.first { $0 <= 7 } ?? 1
            edit.steps = (octave ? 7 : count) * (down ? -1 : 1)
        }
        else if words.contains(where: { any($0, Lexicon.harmony) }), let style = Lexicon.harmonyStyles.first(where: { styles in words.contains { w in any(w, styles.1) } })?.0 {
            edit.kind = .reharmonize; edit.style = style
        }
        else if stopBreak { edit.kind = .stopBreak; edit.fillTicks = ppq }
        else if edit.fillNoun { edit.kind = .fill }
        else if words.contains(where: { any($0, Lexicon.arpeggio) }) { edit.kind = .arpeggiate }
        else if (edit.action == .add || edit.action == .make) && words.contains(where: { any($0, ["мелоди", "хук", "мотив", "melody", "hook", "motif", "riff", "рифф", "лид", "lead", "topline"]) }) && !words.contains(where: { any($0, Lexicon.remove) }) { edit.kind = .hook }
        else if words.contains(where: { any($0, Lexicon.delay) }) || phrase(["behind the beat", "laid back", "laid-back"]) { edit.kind = .delay }
        else if words.contains(where: { any($0, Lexicon.denser) }) { edit.kind = .denser }
        else if words.contains(where: { any($0, Lexicon.sparser) }) { edit.kind = .sparser }
        else if edit.action == .remove { edit.kind = .remove }
        else if edit.action == nil, words.contains(where: { $0 == "без" || $0 == "without" }) { edit.action = .remove; edit.kind = .remove }
        if edit.kind != nil, edit.action == .keep { edit.action = .make }
        edit.here = phrase(["здесь", "тут", "в этой секции", "в этом месте", "here", "this section", "in this part"])
        edit.variants = words.contains { any($0, ["вариант", "версии", "версий", "options", "versions", "variants"]) } && edit.kind == .hook
        if edit.kind == nil || edit.kind == .hook && !edit.variants, phrase(["ещё один", "еще один", "вариант", "копию", "дублир", "another", "duplicate", "copy of", "variation of"]),
           words.contains(where: { w in Lexicon.sectionKinds.joined().contains { w.hasPrefix($0) } }) {
            edit.kind = .duplicateSection
            edit.copyBars = words.indices.compactMap { i -> Int? in
                guard any(words[i], Lexicon.bar), i > 0, let n = Int(words[i - 1]) ?? cardinal(words[i - 1]), (1...16).contains(n) else { return nil }
                return n
            }.first ?? 0
        }
        if edit.kind == .arpeggiate, phrase(["вместо аккорд", "instead of the chord", "instead of chord", "replace the chord", "замени аккорд"]) { edit.replacesChords = true }
        if edit.kind == .fill || edit.kind == .stopBreak {
            if words.contains(where: { any($0, ["коротк", "небольш", "маленьк", "short", "quick", "brief", "small"]) }) || phrase(["полтакта", "half bar", "half a bar", "half-bar"]) { edit.fillTicks = 2 * ppq }
            if words.contains(where: { any($0, ["длинн", "больш", "long", "big"]) }) || phrase(["целый такт", "на весь такт", "на такт", "full bar", "whole bar", "one bar", "один такт"]) { edit.fillTicks = barTicks }
            if phrase(["одну долю", "на долю", "one beat", "a beat", "single beat"]) { edit.fillTicks = ppq }
        }
        // Targets, with exceptions after "except"/"кроме".
        var exceptionMode = false
        var skip = 0
        for (i, w) in words.enumerated() {
            if skip > 0 { skip -= 1; continue }
            if ["кроме", "except", "excluding", "besides"].contains(w) || (w == "but" && i > 0 && any(words[i - 1], ["everything", "all", "track", "instrument", "все"])) || (w == "but" && i + 1 < words.count && words[i + 1] == "not") || (w == "за" && i + 1 < words.count && words[i + 1] == "исключением") { exceptionMode = true; continue }
            let next = i + 1 < words.count ? words[i + 1] : ""
            // Section and bar words never name a part ("chorus" is not "chord").
            if Lexicon.sectionKinds.joined().contains(where: { w.hasPrefix($0) }) || Lexicon.bar.contains(where: { w.hasPrefix($0) }) || Lexicon.part.contains(where: { w.hasPrefix($0) }) { continue }
            var spec: TargetSpec?
            // 84: an instrument is the track that plays it: "remove the piano" took the chords away from the guitar.
            if let project, let named = instrumentSpecs(words, at: i, project: project) {
                skip = named.length - 1
                for spec in named.specs {
                    if exceptionMode { if !edit.exceptions.contains(spec) { edit.exceptions.append(spec) } }
                    else if !edit.targets.contains(spec) { edit.targets.append(spec) }
                }
                continue
            }
            if let project, let id = trackNameMatch(w, next: next, project: project) { spec = .track(id); if trackNameIsTwoWords(w, next, project) { skip = 1 } }
            else if (exact(w, Lexicon.bassWords) && (next == "drum" || next == "drums" || any(next, ["бочк"]))) || any(w, Lexicon.kick) { spec = .pads([0]); if exact(w, Lexicon.bassWords) { skip = 1 } }
            else if any(w, Lexicon.snare) { spec = .pads([1]) }
            else if any(w, Lexicon.clap) { spec = .pads([4]) }
            else if any(w, Lexicon.hat) {
                let open = (i > 0 && any(words[i - 1], ["открыт", "open"])), closed = (i > 0 && any(words[i - 1], ["закрыт", "closed"]))
                spec = .pads(open ? [3] : closed ? [2] : [2, 3])
            }
            else if any(w, Lexicon.toms) { spec = .pads([6, 7, 8]) }
            // 84: "the crash" and "the ride" are one cymbal each.
            else if any(w, Lexicon.cymbals) { spec = .pads(any(w, ["крэш", "креш", "crash"]) ? [9] : any(w, ["райд", "ride"]) ? [10] : [9, 10]) }
            else if any(w, Lexicon.percussion) { spec = .pads([11, 12, 13, 14, 15]) }
            else if exact(w, Lexicon.bassWords) || any(w, ["басов", "bassline"]) { spec = .bass }
            else if any(w, Lexicon.drums) || exact(w, ["бит", "бита", "биту", "битом", "бите", "биты", "beat", "beats"]) { spec = .drums }
            else if namesHarmony(w, next: next, project: project) { spec = .harmony }
            else if any(w, Lexicon.keys) { spec = .keys }
            else if any(w, Lexicon.melody) { spec = .melody }
            else if exact(w, Lexicon.all) { spec = .all }
            guard let spec else { continue }
            if exceptionMode { if !edit.exceptions.contains(spec) { edit.exceptions.append(spec) } }
            else if !edit.targets.contains(spec) { edit.targets.append(spec) }
        }
        // Scope.
        // 84: "from bar 5 to bar 8", «такты с 1 по 4», «с 9 по 16 такт».
        let span = barSpan(text)
        for (i, w) in words.enumerated() {
            let previous = i > 0 ? words[i - 1] : "", before2 = i > 1 ? words[i - 2] : ""
            let next = i + 1 < words.count ? words[i + 1] : ""
            // "chords" is not "chorus": harmony words never name a section.
            let harmonyWord = Lexicon.harmony.contains { w.hasPrefix($0) }
            if !harmonyWord, let kind = Lexicon.sectionKinds.first(where: { $0.contains { stem in matches(w, stem) } }) {
                // "fill" never names a section; "break" names one only with a section word.
                edit.sectionKind = kind
                if let n = ordinal(previous) ?? ordinal(next) { edit.sectionOrdinal = n }
                else if let n = number(next), Int(next) != nil { edit.sectionOrdinal = n }
                let preposition = [previous, before2, i > 2 ? words[i - 3] : ""]
                if preposition.contains(where: { ["перед", "before", "до", "into", "к"].contains($0) }) { edit.place = .before }
                else if preposition.contains(where: { ["после", "after", "out"].contains($0) }) { edit.place = .after }
            }
            if let project, !harmonyWord, edit.sectionKind == nil, edit.sectionName == nil,
               let section = project.sections.first(where: { s in let n = normalize(s.name); return n.count >= 3 && (n == w || (w.count >= 4 && matches(w, n))) }) {
                edit.sectionName = normalize(section.name)
                if let n = ordinal(previous) ?? ordinal(next) { edit.sectionOrdinal = n }
                if ["перед", "before", "до"].contains(previous) || ["перед", "before", "до"].contains(before2) { edit.place = .before }
                if ["после", "after"].contains(previous) || ["после", "after"].contains(before2) { edit.place = .after }
            }
            if any(w, Lexicon.part) && !any(w, ["партию", "партия", "партии"]), let n = ordinal(previous) ?? ordinal(next) ?? number(next) {
                edit.sectionKind = ["#part"]; edit.sectionOrdinal = n
                if ["перед", "before", "до"].contains(before2) || ["перед", "before", "до"].contains(previous) { edit.place = .before }
            }
            if any(w, Lexicon.bar), span == nil {
                // "first two bars", "первых 2 тактах", "last bar", "the last 4 bars"
                let window = Array(words[max(0, i - 3)..<i])
                let firstIndex = window.lastIndex { any($0, ["перв", "first", "начал", "opening"]) }
                let lastIndex = window.lastIndex { any($0, ["последн", "last", "final", "конечн"]) }
                let count = window.reversed().compactMap { word -> Int? in ordinal(word) == nil || Int(word) != nil || cardinal(word) != nil ? (cardinal(word) ?? Int(word)) : nil }.first
                if let firstIndex, lastIndex.map({ firstIndex > $0 }) ?? true { edit.firstBars = count ?? 1 }
                else if lastIndex != nil { edit.lastBars = count ?? 1 }
                else if ["через", "every", "каждый", "каждом"].contains(previous) || (["каждый", "каждом", "every"].contains(before2) && any(previous, ["втор", "other", "second"])) { edit.everyOther = true }
                // 65: "4 bars", «4 такта», «на 4 тактах» are a length, not bar 4 (that is "bar 4", «такт 4», «в 4 такте»).
                else if let n = number(next) ?? (ordinal(previous) ?? (countsBars(w, before: before2) ? nil : Int(previous))) {
                    // "bar 5", "такт 5", "5-м такте", "bars 5-8", "тактах 5–8", "с 5 по 8 такт"
                    var upper = n
                    if next.contains("-"), let parts = Optional(next.split(separator: "-")), parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]) { edit.barRange = min(a, b)...max(a, b); continue }
                    if i + 3 < words.count, ["-", "по", "to", "through", "до"].contains(words[i + 2]), let m = number(words[i + 3]) { upper = m }
                    edit.barRange = min(n, upper)...max(n, upper)
                }
                if edit.barRange == nil, let s = words[max(0, i - 4)..<i].firstIndex(where: { $0 == "с" || $0 == "from" }),
                   s + 1 < i, let a = number(words[s + 1]), let p = words[(s + 1)..<i].firstIndex(where: { ["по", "to", "до", "through"].contains($0) }), p + 1 < i, let b = number(words[p + 1]) {
                    edit.barRange = min(a, b)...max(a, b); edit.firstBars = nil
                }
            }
            if (w == "every" && next == "other") || phrase(["через такт", "every other", "every second bar", "каждый второй такт", "в каждом втором такте"]) { edit.everyOther = true }
        }
        if let span { edit.barRange = span }
        // 84: "for two bars" says how long and not where: the whole song lost its drums. «На 4 тактах» is the place that is selected.
        if edit.kind == .remove, !edit.hasScope, words.indices.contains(where: { i in any(words[i], Lexicon.bar) && words[i] != "тактах" && i > 1 && cardinal(words[i - 1]) != nil && ["for", "на"].contains(words[i - 2]) }) { edit.kind = nil }
        // Delay amount.
        if edit.kind == .delay {
            for (i, w) in words.enumerated() {
                if let ms = Double(w.filter { $0.isNumber || $0 == "." }), i + 1 < words.count, ["мс", "ms", "миллисекунд"].contains(where: { words[i + 1].hasPrefix($0) }) { edit.delayMilliseconds = ms }
                if w.hasSuffix("ms"), let ms = Double(w.dropLast(2)) { edit.delayMilliseconds = ms }
                if w == "1/16" || any(w, ["шестнадцат", "sixteenth"]) { edit.delayTicks = ppq / 4 }
                if w == "1/8" || any(w, ["восьм", "eighth"]) { edit.delayTicks = ppq / 2 }
                if w == "1/32" || any(w, ["тридцатьвтор", "thirty-second"]) { edit.delayTicks = ppq / 8 }
            }
        }
        return edit
    }

    /// 65 · Whether a bar word after a plain number counts bars ("4 bars", «4 такта», «8 тактов»,
    /// «на 4 тактах») rather than naming one («в 5 такте», «5 такт», «до 4 такта»: the genitive
    /// after a preposition is a bar's place). English numbers before "bars" are always a length.
    static func countsBars(_ word: String, before: String) -> Bool {
        if !word.hasPrefix("такт") { return true }
        if ["тактов", "тактах", "тактам", "тактами"].contains(word) { return true }
        return word == "такта" && !["до", "с", "со", "после", "от", "из", "для", "конца", "конце", "начала", "начале", "середины", "середине"].contains(before)
    }

    /// 65 · A key the words name: «до минор», «в ля миноре», «фа-диез мажор», "C minor", "in F# major":
    /// its root (0–11), whether it is minor and the words it takes; nil when they name none.
    static func namedKey(_ words: [String]) -> (root: Int, minor: Bool, words: Range<Int>)? {
        for index in words.indices.dropFirst() {
            let minor = ["минор", "миноре", "минора", "минором", "minor"].contains(words[index])
            guard minor || ["мажор", "мажоре", "мажора", "мажором", "major"].contains(words[index]) else { continue }
            var start = index - 1, shift = 0
            if start > 0, let accidental = accidentals[words[start]] { shift = accidental; start -= 1 }
            guard let root = noteRoot(words[start]) else { continue }
            let key = NamedKey(root: ((root + shift) % 12 + 12) % 12, minor: minor)
            // "a minor change" names no key: a Latin "a" counts after "in"/"to". 84: "in a minor key" names only a mode, as in a description.
            if words[start] == "a", start == 0 || !["in", "to", "into"].contains(words[start - 1]) || NamedKey.first(in: words[start...].joined(separator: " ")) != key { continue }
            if words[start] == "до", NamedKey.isTo(words[start...index].joined(separator: " "), after: words[..<start].joined(separator: " ") + " ") { continue }
            return (key.root, key.minor, start..<(index + 1))
        }
        return nil
    }

    static let accidentals: [String: Int] = ["диез": 1, "бемоль": -1, "sharp": 1, "flat": -1]

    /// A note name: до…си or C…B (H too), with a sign ("c#", "eb") or a hyphenated word («фа-диез»).
    static func noteRoot(_ word: String) -> Int? {
        let solfege = ["до": 0, "ре": 2, "ми": 4, "фа": 5, "соль": 7, "ля": 9, "си": 11]
        let letters: [Character: Int] = ["c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11, "h": 11]
        let parts = word.split(separator: "-").map(String.init)
        guard let head = parts.first, parts.count <= 2 else { return nil }
        var shift = 0
        if parts.count == 2 { guard let sign = accidentals[parts[1]] else { return nil }; shift = sign }
        if let root = solfege[head] { return root + shift }
        guard let letter = head.first, let root = letters[letter] else { return nil }
        switch head.dropFirst() {
        case "": return root + shift
        case "#", "♯": return root + 1 + shift
        case "b", "♭": return root - 1 + shift
        default: return nil
        }
    }

    /// The words without the key they name, for the mood words.
    static func moodWords(_ words: [String]) -> [String] {
        guard let key = namedKey(words) else { return words }
        return words.enumerated().filter { !key.words.contains($0.offset) }.map(\.element)
    }

    static func ordinal(_ token: String) -> Int? {
        if any(token, ["последн", "last", "final"]) { return -1 }
        for (value, words) in Lexicon.ordinals where words.contains(where: { token.hasPrefix($0) }) { return value }
        if token.hasSuffix("st") || token.hasSuffix("nd") || token.hasSuffix("rd") || token.hasSuffix("th"), let n = Int(token.dropLast(2)) { return n }
        if token.contains("-"), let n = Int(token.split(separator: "-").first ?? "") , token.split(separator: "-").count == 2, Int(token.split(separator: "-")[1]) == nil { return n }
        return nil
    }

    static func cardinal(_ token: String) -> Int? {
        if let n = Int(token), (1...64).contains(n) { return n }
        for (value, words) in Lexicon.cardinals where words.contains(token) { return value }
        if let o = ordinal(token), o > 0 { return o }
        return nil
    }

    /// 84 · The bars a clause names from one to another; nil when it doesn't.
    private static let barSpanPattern = try! NSRegularExpression(pattern: #"(?:(bars?|measures?|такт\p{L}*)\s+)?(?:(?:from|between|с|со)\s+)?(?:(bars?|measures?|такт\p{L}*)\s+)?(\d{1,3})(?:-?(?:й|го|ого))?(?:\s*-\s*|\s+(?:to|through|till|until|and|по|до)\s+)(?:(bars?|measures?|такт\p{L}*)\s+)?(\d{1,3})(?:-?(?:й|го|ый))?(?:\s+(bars?\b|measures?\b|такт\p{L}*))?"#)
    static func barSpan(_ text: String) -> ClosedRange<Int>? {
        for match in barSpanPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            func group(_ index: Int) -> String? { Range(match.range(at: index), in: text).map { String(text[$0]) } }
            guard [1, 2, 4, 6].contains(where: { group($0) != nil }), let a = group(3).flatMap(Int.init), let b = group(5).flatMap(Int.init), a > 0, b > 0 else { continue }
            // "Bars 5 and 8" are two bars.
            if group(0)?.contains(" and ") == true, group(0)?.contains("between") != true { continue }
            return min(a, b)...max(a, b)
        }
        return nil
    }

    /// 84 · The tracks that play the instrument named at `index` (its own recording or one of its kind), then a track of that name. Nil for a word
    /// that names no instrument, a bass or a kit, and for one a built-in voice may be playing (the roles read it, as before).
    static func instrumentSpecs(_ words: [String], at index: Int, project: Project) -> (specs: [TargetSpec], length: Int)? {
        guard !["клавиш", "keys", "tom", "том"].contains(where: { words[index].hasPrefix($0) }), !InstrumentRequest.isBeatWord(words[index]),
              let match = InstrumentRequest.match(words, at: index), !match.entry.isKit, match.entry.family != .bass else { return nil }
        let kin = InstrumentRequest.kin(.init(entry: match.entry, index: index, length: match.length, negated: false), in: words)
        let playing = project.tracks.filter { $0.role != .drums && $0.studioSound.map(kin.contains) == true }.map { TargetSpec.track($0.id) }
        if !playing.isEmpty { return (playing, match.length) }
        let next = index + 1 < words.count ? words[index + 1] : ""
        if trackNameMatch(words[index], next: next, project: project) != nil { return nil }
        let pitched = project.tracks.filter { $0.role == .harmony || $0.role == .melody }
        return pitched.allSatisfy({ $0.studioSound != nil }) || pitched.isEmpty ? ([.absent], match.length) : nil
    }

    static func trackNameMatch(_ word: String, next: String, project: Project) -> UUID? {
        for track in project.tracks where track.name != nil {
            let name = normalize(track.name!)
            let parts = name.split(separator: " ").map(String.init)
            if parts.count == 2, parts[0] == word, parts[1] == next { return track.id }
            if parts.count == 1, name.count >= 3, word == name || (name.count >= 4 && word.hasPrefix(name)) || (name.count >= 5 && matches(word, name)) { return track.id }
            if parts.count == 2, Int(parts[1]) == nil, parts[0].count >= 4, word == parts[0] { return track.id }
        }
        // A localized display name for a role ("Bass" track named in the user's language).
        if exact(word, Lexicon.bassWords), let bass = project.tracks.first(where: { $0.role == .melody && isBassName($0.name) }) { return bass.id }
        return nil
    }

    /// 84 · «Убери аккордеон» and "remove the harmonica" took the chords away: an instrument that begins like their word means them only where it plays them.
    static func namesHarmony(_ word: String, next: String, project: Project?) -> Bool {
        guard any(word, Lexicon.harmony) else { return false }
        guard let named = InstrumentWords.match(word, next: next)?.entry ?? InstrumentRequest.instruments(in: word).first else { return true }
        return project?.tracks.contains { $0.role == .harmony && $0.studioSound == named.id } == true
    }

    static func trackNameIsTwoWords(_ word: String, _ next: String, _ project: Project) -> Bool {
        project.tracks.contains { t in
            guard let name = t.name else { return false }
            let parts = normalize(name).split(separator: " ").map(String.init)
            return parts.count == 2 && parts[0] == word && parts[1] == next
        }
    }

    static func isBassName(_ name: String?) -> Bool {
        guard let name else { return false }
        let n = normalize(name)
        return exact(n, Lexicon.bassWords) || n.hasPrefix("bass") || n.hasPrefix("бас") && !n.hasPrefix("бансур")
    }

    static func isArpName(_ name: String?) -> Bool {
        guard let name else { return false }
        return any(normalize(name), Lexicon.arpeggio)
    }

    // MARK: Resolution

    /// Track IDs (with pads) for target words. A melody track named "Bass" is
    /// the bass in generated songs; a derived bass role track is kept as a
    /// protection target but cannot be edited directly.
    static func resolve(_ specs: [TargetSpec], except: [TargetSpec], project: Project, forEdit: Bool) -> [SongEditTarget] {
        var result: [SongEditTarget] = []
        func add(_ t: SongEditTarget) { if !result.contains(t) { result.append(t) } }
        let drums = project.tracks.first { $0.role == .drums }
        let harmony = project.tracks.first { $0.role == .harmony }
        let namedBass = project.tracks.first { $0.role == .melody && isBassName($0.name) }
        let derivedBass = project.tracks.first { $0.role == .bass }
        let melodies = project.tracks.filter { $0.role == .melody && !isBassName($0.name) }
        let keysTrack = project.tracks.first { t in
            guard let name = t.name else { return false }
            return any(normalize(name), Lexicon.keys)
        }
        for spec in specs {
            switch spec {
            case .pads(let pads): if let drums { add(SongEditTarget(trackID: drums.id, pads: pads)) }
            case .drums: if let drums { add(SongEditTarget(trackID: drums.id)) }
            case .bass:
                if let namedBass { add(SongEditTarget(trackID: namedBass.id)) }
                if let derivedBass { add(SongEditTarget(trackID: derivedBass.id)) }
            case .harmony: if let harmony { add(SongEditTarget(trackID: harmony.id)) }
            case .keys: if let keysTrack { add(SongEditTarget(trackID: keysTrack.id)) } else if let harmony { add(SongEditTarget(trackID: harmony.id)) }
            case .melody: for m in melodies where !isArpName(m.name) || melodies.count == 1 { add(SongEditTarget(trackID: m.id)) }
            case .track(let id): add(SongEditTarget(trackID: id))
            case .absent: break
            case .all:
                for t in project.tracks where t.role != .bass || !forEdit { add(SongEditTarget(trackID: t.id)) }
            }
        }
        if !except.isEmpty {
            let excluded = resolve(except, except: [], project: project, forEdit: forEdit)
            var narrowed: [SongEditTarget] = []
            for target in result {
                let hits = excluded.filter { $0.trackID == target.trackID }
                if hits.isEmpty { narrowed.append(target); continue }
                // "all drums except the kick" keeps the other pads.
                if let removedPads = hits.compactMap(\.pads).first, hits.allSatisfy({ $0.pads != nil }) {
                    let remaining = (target.pads ?? Array(0..<16)).filter { !removedPads.contains($0) }
                    if !remaining.isEmpty { narrowed.append(SongEditTarget(trackID: target.trackID, pads: remaining)) }
                }
            }
            result = narrowed
        }
        return result
    }

    enum Resolution { case operations([SongEditOperation]), choices([SongEditChoice]), problem(SongEditProblem.Reason) }

    static func sections(matching edit: Edit, project: Project) -> [Section]? {
        if let selected = edit.selectedSection { return project.sections.filter { $0.id == selected } }
        if edit.sectionKind == ["#part"] { return project.sections }
        if let name = edit.sectionName { return project.sections.filter { normalize($0.name) == name } }
        guard let kind = edit.sectionKind else { return nil }
        return project.sections.filter { section in
            let name = normalize(section.name)
            return name.split(separator: " ").contains { word in kind.contains { matches(String(word), $0) } } || kind.contains { name.hasPrefix($0) }
        }
    }

    static func label(_ section: Section, project: Project, place: Place) -> String {
        let bar = place == .before ? section.start / barTicks : section.start / barTicks + 1
        let key = place == .before ? "Before %@ (bar %d)" : place == .after ? "After %@ (bar %d)" : "%@ (bar %d)"
        let barNumber = place == .after ? (section.start + section.length) / barTicks : bar
        return String(format: NSLocalizedString(key, comment: "Song edit choice"), section.name, barNumber)
    }

    static func resolveOperations(kind: SongEditOperation.Kind, edit: Edit, project: Project, protected: [UUID], protectedPads: [SongEditTarget] = [], scope: Range<Int>? = nil) -> Resolution {
        let totalBars = project.length / barTicks
        // Edits that sit on the last bar before a boundary.
        let boundary = kind == .fill || kind == .stopBreak || kind == .tension
        var targets: [SongEditTarget]
        if kind == .stopBreak {
            // Named parts, or everything that is not kept; a derived bass follows its chords.
            let named = edit.targets.isEmpty ? [] : resolve(edit.targets, except: edit.exceptions, project: project, forEdit: true)
            targets = (named.isEmpty ? project.tracks.filter { $0.role != .bass }.map { SongEditTarget(trackID: $0.id) } : named)
                .filter { target in !protected.contains(target.trackID) && project.tracks.first(where: { $0.id == target.trackID })?.role != .bass }
            guard !targets.isEmpty else { return .problem(.missing) }
        } else if kind == .fill {
            guard let drums = project.tracks.first(where: { $0.role == .drums }) else { return .problem(.missing) }
            targets = [SongEditTarget(trackID: drums.id)]
        } else if kind.isMood {
            // Mood words change the chords; naming another part ("darker drums") is not a mood edit.
            guard let harmony = project.tracks.first(where: { $0.role == .harmony }) else { return .problem(.missing) }
            if edit.targets.contains(where: { $0 != .harmony && $0 != .keys && $0 != .all }) { return .problem(.unsupported) }
            targets = [SongEditTarget(trackID: harmony.id)]
        } else if kind == .duplicateSection {
            targets = []
        } else if kind == .bassFromKick {
            guard let bass = project.tracks.first(where: { $0.role == .melody && isBassName($0.name) }) else {
                return .problem(project.tracks.contains { $0.role == .bass } ? .derivedBass : .missing)
            }
            targets = [SongEditTarget(trackID: bass.id)]
        } else if kind == .hook {
            let named = resolve(edit.targets.filter { if case .track = $0 { return true } else { return false } }, except: [], project: project, forEdit: true)
            let melodyTarget = named.first { t in project.tracks.first { $0.id == t.trackID }?.role == .melody && !isBassName(project.tracks.first { $0.id == t.trackID }?.name) }
            if let melodyTarget { targets = [melodyTarget] }
            else {
                guard project.tracks.count < 8, let harmony = project.tracks.first(where: { $0.role == .harmony }) else { return .problem(.trackLimit) }
                targets = [SongEditTarget(trackID: harmony.id)]
            }
        } else if kind == .arpeggiate {
            let explicit = resolve(edit.targets, except: edit.exceptions, project: project, forEdit: true)
            let melodyTarget = explicit.first { t in project.tracks.first { $0.id == t.trackID }?.role == .melody }
            let arpTrack = project.tracks.first { $0.role == .melody && isArpName($0.name) }
            let harmony = project.tracks.first { $0.role == .harmony }
            guard let target = melodyTarget ?? arpTrack.map({ SongEditTarget(trackID: $0.id) }) ?? harmony.map({ SongEditTarget(trackID: $0.id) }) else { return .problem(.missing) }
            if project.tracks.first(where: { $0.id == target.trackID })?.role == .harmony, project.tracks.count >= 8 { return .problem(.trackLimit) }
            targets = [target]
        } else {
            guard !edit.targets.isEmpty else { return .problem(.unsupported) }
            // 84: a named instrument no track plays is not left out of the answer in silence.
            if edit.targets.contains(.absent) || edit.exceptions.contains(.absent) { return .problem(.missing) }
            targets = resolve(edit.targets, except: edit.exceptions, project: project, forEdit: true)
            if kind == .remove, project.tracks.contains(where: { $0.role == .bass }), let harmony = project.tracks.first(where: { $0.role == .harmony }) {
                // 84: nor is the bass that follows the chords («убери барабаны и бас», "everything but the guitar", «все, кроме баса»).
                // An instrument by name is that one: Claude takes the guitar out and leaves the bass its line.
                if edit.targets.contains(.track(harmony.id)), !edit.targets.contains(.harmony), !edit.targets.contains(.bass), !edit.targets.contains(.all) { return .problem(.derivedBass) }
                let chords = targets.contains { $0.trackID == harmony.id }, spared = edit.exceptions.contains(.bass)
                if edit.targets.contains(.bass) || edit.targets.contains(.all) ? (chords ? spared : !spared) && !targets.isEmpty && !protected.contains(harmony.id) : false { return .problem(.derivedBass) }
            }
            if edit.targets == [.all] || edit.targets.contains(.all) {
                // "everything" never touches protected parts or pads.
                targets.removeAll { protected.contains($0.trackID) }
                targets = targets.compactMap { target in
                    let kept = Set(protectedPads.filter { $0.trackID == target.trackID }.flatMap { $0.pads ?? [] })
                    guard !kept.isEmpty else { return target }
                    let pads = (target.pads ?? Array(0..<16)).filter { !kept.contains($0) }
                    return pads.isEmpty ? nil : SongEditTarget(trackID: target.trackID, pads: pads)
                }
            }
            if targets.contains(where: { t in project.tracks.first { $0.id == t.trackID }?.role == .bass }) {
                if targets.allSatisfy({ t in project.tracks.first { $0.id == t.trackID }?.role == .bass }) { return .problem(.derivedBass) }
                targets.removeAll { t in project.tracks.first { $0.id == t.trackID }?.role == .bass }
            }
            guard !targets.isEmpty else { return .problem(.missing) }
        }
        // Delay amount at the project tempo.
        var amount = 0
        if kind == .delay {
            if let ticks = edit.delayTicks { amount = ticks }
            else {
                let ms = edit.delayMilliseconds ?? 24
                amount = max(1, Int((ms / 1000 * project.bpm * Double(ppq) / 60).rounded()))
            }
        }
        if kind == .fill || kind == .stopBreak { amount = edit.fillTicks }
        if kind == .swing { amount = edit.percent ?? 58 }
        if kind == .reharmonize { amount = HarmonyStyle.allCases.firstIndex(of: edit.style) ?? 2 }
        if kind == .duplicateSection {
            guard let candidates = sections(matching: edit, project: project), !candidates.isEmpty else { return .problem(.missing) }
            guard project.sections.count < maximumSections else { return .problem(.missing) }
            func op(_ s: Section) -> SongEditOperation {
                SongEditOperation(kind: .duplicateSection, target: SongEditTarget(trackID: project.tracks[0].id), bars: (s.start / barTicks)..<((s.start + s.length) / barTicks), sectionID: s.id, amount: edit.copyBars)
            }
            if let o = edit.sectionOrdinal { let i = o == -1 ? candidates.count - 1 : o - 1; return candidates.indices.contains(i) ? .operations([op(candidates[i])]) : .problem(.missing) }
            if candidates.count == 1 { return .operations([op(candidates[0])]) }
            return .choices(candidates.prefix(6).map { SongEditChoice(label: label($0, project: project, place: .inside), sectionID: $0.id, operations: [op($0)]) })
        }
        if kind == .scaleShift { amount = edit.steps }
        func make(_ bars: Range<Int>, section: UUID?) -> [SongEditOperation] {
            targets.map { SongEditOperation(kind: kind, target: $0, bars: bars, sectionID: section, everyOther: edit.everyOther, amount: amount, replacesChords: edit.replacesChords) }
        }
        // Bars inside a section (or the song) for first/last/explicit ranges.
        func bars(in span: Range<Int>) -> Range<Int>? {
            if let n = edit.firstBars { return n <= span.count ? span.lowerBound..<(span.lowerBound + n) : nil }
            if let n = edit.lastBars { return n <= span.count ? (span.upperBound - n)..<span.upperBound : nil }
            if let r = edit.barRange {
                let lower = span.lowerBound + r.lowerBound - 1, upper = span.lowerBound + r.upperBound
                return upper <= span.upperBound ? lower..<upper : nil
            }
            return span
        }
        let song = 0..<totalBars
        if kind == .hook && edit.variants {
            let base = resolveOperations(kind: kind, edit: Edit(copying: edit, variants: false), project: project, protected: protected, protectedPads: protectedPads, scope: scope)
            guard case .operations(let ops) = base, let first = ops.first else { return base }
            // I49: three takes of the hook with different seeds, auditioned as choices.
            return .choices((0..<3).map { v in
                var o = first; o.amount = v
                return SongEditChoice(label: String(format: NSLocalizedString("Hook take %@", comment: "Song edit choice"), ["A", "B", "C"][v]), sectionID: first.sectionID ?? project.sections[0].id, operations: [o])
            })
        }
        guard let candidates = sections(matching: edit, project: project) else {
            // No section named.
            if boundary {
                if let r = edit.barRange { return r.upperBound <= totalBars ? .operations(make((r.upperBound - 1)..<r.upperBound, section: nil)) : .problem(.missing) }
                // 57: with selected bars, at the end of the selection.
                if let scope { return .operations(make((scope.upperBound - 1)..<scope.upperBound, section: nil)) }
                if edit.lastBars != nil { return .operations(make((totalBars - 1)..<totalBars, section: nil)) }
                let boundaries = project.sections.filter { $0.start > 0 }
                guard !boundaries.isEmpty else { return .problem(.noBarBefore) }
                if boundaries.count == 1, let s = boundaries.first { return .operations(make((s.start / barTicks - 1)..<(s.start / barTicks), section: s.id)) }
                return .choices(boundaries.prefix(6).map { s in
                    SongEditChoice(label: label(s, project: project, place: .before), sectionID: s.id, operations: make((s.start / barTicks - 1)..<(s.start / barTicks), section: s.id))
                })
            }
            // 57: first/last bars count inside the selection; "bars 5–8" are song bars.
            let span = edit.barRange == nil ? (scope ?? song) : song
            guard let range = bars(in: span) else { return .problem(.missing) }
            return .operations(make(range, section: nil))
        }
        guard !candidates.isEmpty else { return .problem(.missing) }
        func resolveSection(_ s: Section) -> Resolution {
            let span = (s.start / barTicks)..<((s.start + s.length) / barTicks)
            if boundary {
                switch edit.place {
                case .before:
                    guard s.start > 0 else { return .problem(.noBarBefore) }
                    return .operations(make((span.lowerBound - 1)..<span.lowerBound, section: s.id))
                case .after, .inside:
                    return .operations(make((span.upperBound - 1)..<span.upperBound, section: s.id))
                }
            }
            switch edit.place {
            case .before:
                // "in the two bars before the chorus"
                let n = edit.lastBars ?? edit.firstBars ?? 1
                guard span.lowerBound - n >= 0 else { return .problem(.noBarBefore) }
                return .operations(make((span.lowerBound - n)..<span.lowerBound, section: s.id))
            case .after:
                let n = edit.firstBars ?? edit.lastBars ?? 1
                guard span.upperBound + n <= totalBars else { return .problem(.missing) }
                return .operations(make(span.upperBound..<(span.upperBound + n), section: s.id))
            case .inside:
                guard let range = bars(in: span) else { return .problem(.missing) }
                return .operations(make(range, section: s.id))
            }
        }
        if let ordinal = edit.sectionOrdinal {
            let index = ordinal == -1 ? candidates.count - 1 : ordinal - 1
            guard candidates.indices.contains(index) else { return .problem(.missing) }
            return resolveSection(candidates[index])
        }
        if candidates.count == 1 { return resolveSection(candidates[0]) }
        // Several occurrences and the choice matters: offer each as a target.
        var choices: [SongEditChoice] = []
        for s in candidates.prefix(6) {
            if case .operations(let ops) = resolveSection(s) {
                choices.append(SongEditChoice(label: label(s, project: project, place: boundary ? (edit.place == .before ? .before : .after) : edit.place), sectionID: s.id, operations: ops))
            }
        }
        guard !choices.isEmpty else { return .problem(.missing) }
        return choices.count == 1 ? .operations(choices[0].operations) : .choices(choices)
    }
}

// MARK: - Lexicon

enum Lexicon {
    static let keep = ["остав", "сохран", "keep", "leave", "preserve", "untouched", "intact", "retain"]
    static let remove = ["убер", "убир", "удал", "выключ", "отключ", "заглуш", "выреж", "выкин", "сними", "убра", "remove", "delete", "drop", "mute", "kill", "silence", "strip", "cut", "долой", "прочь"]
    static let add = ["добав", "встав", "впиш", "вставь", "add", "insert", "put", "include"]
    static let make = ["сделай", "сделать", "пусть", "make", "turn", "play", "сыграй", "играй"]
    static let actionStart = keep + remove + add + make + ["не", "введи", "fade", "затуш", "запазд", "сдвинь", "shift", "delay", "плавно", "постепенно"]
    static let fill = ["сбивк", "сбивоч", "fill", "fills", "drum-fill"]
    static let fadeIn = ["нарастан"]
    static let fadeOut = ["затух", "затуш", "рассеи", "fadeout"]
    static let fadeInPhrases = ["fade in", "fade-in", "fades in", "fading in", "введи постепенно", "введи плавно", "постепенно введи", "плавно введи", "постепенно вводи", "плавное появление", "плавно появ", "постепенно появ", "введи", "вводи"]
    static let fadeOutPhrases = ["fade out", "fade-out", "fades out", "fading out", "плавно убер", "постепенно убер", "плавно убир", "постепенно убир", "выведи", "уведи", "потихоньку убер", "затухание"]
    static let arpeggio = ["арпедж", "арпеж", "арпидж", "arpegg", "arpeg", "arpeggio"]
    static let delay = ["запазд", "опазд", "отстава", "позже", "сдвин", "late", "later", "delay", "shift", "drag"]
    static let denser = ["плотн", "гуще", "чаще", "насыщ", "активн", "удвой", "busier", "busy", "denser", "dense", "double", "fuller"]
    static let sparser = ["реже", "редк", "проще", "разреж", "пореже", "упрост", "sparser", "sparse", "simpler", "simplify", "thinner", "thin", "fewer", "halve"]
    // 57 · Mood words for the chords of the chosen bars.
    static let darker = ["darker", "dark", "gloom", "moodier", "sadder", "мрачн", "темн", "грустн", "минорн", "печальн"]
    static let brighter = ["brighter", "bright", "happier", "sunnier", "uplifting", "светле", "радостн", "веселе", "мажорн", "солнечн"]
    static let tension = ["tension", "tense", "suspense", "напряж", "нагнет", "саспенс"]
    static let kick = ["бочк", "бочек", "бочь", "кик", "kick", "kicks"]
    static let snare = ["малы", "малог", "малом", "малому", "снейр", "снэр", "снер", "рабоч", "snare", "snares"]
    static let clap = ["хлоп", "клэп", "клеп", "clap", "claps"]
    static let hat = ["хэт", "хет", "хай-хэт", "хайхэт", "хай-хет", "хайхет", "hat", "hats", "hihat", "hi-hat", "hi-hats", "hh"]
    static let toms = ["томы", "томов", "томам", "том-том", "tom", "toms"]
    static let cymbals = ["тарелк", "крэш", "креш", "райд", "crash", "cymbal", "ride"]
    static let percussion = ["перкусс", "шейкер", "тамбурин", "percussion", "shaker", "tambourine", "cowbell", "коубел"]
    static let drums = ["ударн", "барабан", "drum", "drums", "percussion"]
    static let bassWords = ["бас", "баса", "басу", "басом", "басе", "басы", "басов", "басовую", "басовая", "басовой", "bass", "basses"]
    static let harmony = ["аккорд", "гармон", "пэд", "chord", "chords", "harmony"]
    static let harmonyStyles: [(HarmonyStyle, [String])] = [
        (.expressive, ["джаз", "jazz", "богаче", "richer", "насыщенн", "сочнее", "color", "colour"]),
        (.reharmonize, ["реармон", "reharmon", "замени", "substitut", "неожиданн", "surprising"]),
        (.voiceLeading, ["голосовед", "voice-lead", "voice lead", "плавнее", "smoother"]),
        (.gentle, ["мягче", "gentle", "gentler", "softer", "нежнее"]),
    ]
    static let keys = ["пианин", "фортепиан", "рояль", "клавиш", "клавиш", "piano", "keys", "rhodes", "родес"]
    static let melody = ["мелоди", "лид", "соло", "флейт", "бансури", "melody", "melodies", "lead", "solo", "flute", "bansuri", "topline"]
    static let all = ["все", "всё", "всех", "всю", "весь", "всем", "everything", "all"]
    static let bar = ["такт", "bar", "bars", "measure", "measures"]
    static let part = ["част", "part"]
    static let sectionKinds: [[String]] = [
        ["припев", "хук", "рефрен", "chorus", "choruses", "hook", "refrain"],
        ["куплет", "verse", "verses"],
        ["вступлен", "интро", "intro"],
        ["бридж", "мост", "bridge"],
        ["концовк", "аутро", "outro", "ending", "финал", "coda", "кода"],
        ["проигрыш", "брейкдаун", "breakdown", "interlude"],
    ]
    static let ordinals: [(Int, [String])] = [
        (1, ["перв", "first", "1st"]), (2, ["втор", "second", "2nd"]), (3, ["трет", "third", "3rd"]),
        (4, ["четверт", "fourth"]), (5, ["пят", "fifth"]), (6, ["шест", "sixth"]), (7, ["седьм", "seventh"]), (8, ["восьм", "eighth"]),
    ]
    static let cardinals: [(Int, [String])] = [
        (1, ["один", "одного", "одном", "одну", "одним", "одна", "one", "a"]), (2, ["два", "две", "двух", "двум", "двумя", "two", "couple"]),
        (3, ["три", "трех", "трем", "тремя", "three"]), (4, ["четыре", "четырех", "четырем", "four"]), (5, ["пять", "пяти", "five"]),
        (6, ["шесть", "шести", "six"]), (7, ["семь", "семи", "seven"]), (8, ["восемь", "восьми", "eight"]),
        (12, ["двенадцать", "двенадцати", "twelve"]), (16, ["шестнадцать", "шестнадцати", "sixteen"]),
    ]
    static let numbers: [(Int, [String])] = cardinals + ordinals
    static let stopwords: Set<String> = ["и", "в", "во", "на", "с", "по", "к", "у", "о", "а", "но", "the", "a", "an", "in", "on", "of", "and", "to", "for", "with", "это", "этот", "эту", "там", "тут", "please", "пожалуйста", "bars", "тактах", "такта", "такт", "bar"]
}

// MARK: - 59 · Instruments in words

public extension SongEditParser {
    /// "Chorus strings and brass", «припев струнными и медью», "chords on piano, melody trumpet",
    /// «щётки на ударных»: setInstrument / setKit song actions for the tracks the words name
    /// (instruments apply to whole tracks; a named part only says where the musician listens).
    /// An instrument without a track word goes to the track that suits it: a kit to the drums, a
    /// bass to the bass, then the chords, then the melodies in order. Empty when the words name no
    /// instrument this catalog has, or ask for another edit (remove, fill, denser…).
    /// 65: with `newTracks` (a bar edit of part of the song), an instrument without a track word that
    /// can play a line gets a new melody track of its own (it then plays only in those bars) instead
    /// of changing the sound of a track the song has in every bar; a kit or a bass keeps its track.
    static func instrumentActions(_ text: String, project: Project, newTracks: Bool = false) -> [SongAction] {
        // 65: a colon ends a phrase ("no drums: handpan and bansuri").
        let all = tokens(text.replacingOccurrences(of: ":", with: ",")), texts = all.map(\.text)
        let clauseList = clauses(all), parts = Set(all.indices.filter { isDrumPart(texts, at: $0) }.map { all[$0].offset })
        var assigned: [Int: String] = [:], order: [Int] = [], loose: [InstrumentEntry] = []
        // «Скрипка громче, добавь флейту»: the first of them is about the violin of the song.
        if clauseList.contains(where: { isVolume($0.map(\.text)) }) || texts.split(whereSeparator: { joiners.contains($0) || InstrumentRequest.isPunctuation($0) }).contains(where: { isVolume(Array($0), after: true) }) { return [] }
        for clause in clauseList {
            guard let first = clause.first?.offset, let last = clause.last?.offset else { continue }
            // The edit words are read without the instrument words ("strings" is not "strip").
            let edit = analyse(withoutInstruments(clause, keeping: parts), project: project)
            // 65: «без ударных: хэндпан и бансури» leaves the drums out and still asks for the instruments;
            // only a remove or keep verb ("remove the strings", «оставь гитару») names a part, not a sound.
            let leavesOut = edit.action == .remove && !clause.contains { any($0.text, Lexicon.remove) }
            // Removing or keeping a part names it; it does not choose its sound.
            if (edit.action == .remove && !leavesOut) || edit.action == .keep { return [] }
            if let kind = edit.kind, kind != .hook, !(leavesOut && kind == .remove) { return [] }
            // 65: the clause's words with its commas and "and"s, which end what a word ties to.
            let words = all.filter { (first...last).contains($0.offset) && !parts.contains($0.offset) }.map(\.text)
            // 84: "make the piano quieter" is about the piano that plays; it added one.
            if words.contains(where: { word in ["quieter", "louder", "volume", "тише", "потише", "громч", "погромч", "громкост"].contains { word.hasPrefix($0) } || edit.action == .make && ["quiet", "loud", "тихим", "громким"].contains(word) }), edit.action != .add { return [] }
            // 84: "replace the piano with a violin", «вместо гитары арфу»: the named one is the track, the other its new sound.
            if let swap = swapped(words, project: project) {
                guard !swap.tracks.isEmpty, !newTracks else { return [] }
                for track in swap.tracks { if assigned[track] == nil { order.append(track) }; assigned[track] = swap.id }
                continue
            }
            let found = instrumentWords(words, project: project)
            // "Make the melody a trumpet" chooses a sound; "add a melody" writes one.
            if edit.kind == .hook, edit.action != .make || found.isEmpty || found.contains(where: { $0.track == nil }) { return [] }
            for item in found {
                guard let track = item.track else {
                    if !loose.contains(where: { $0.id == item.entry.id }) { loose.append(item.entry) }
                    continue
                }
                if assigned[track] == nil { order.append(track) }
                assigned[track] = item.entry.id
            }
        }
        // 61: a melody instrument with no free track gets a new melody track ("handpan and bansuri
        // flute" on a song with chords, drums and bass only), within the 8-track limit.
        var newMelodies: [String] = []
        for entry in loose where !assigned.values.contains(entry.id) {
            let room = project.tracks.count + newMelodies.count < 8
            let line = !entry.isKit && entry.roles.contains(.melody) && entry.roles != [.bass] && entry.family != .bass
            // 84: "add a gong", «добавь танпуру»: they play beside the band, the chords' track is not theirs.
            let beside = NamedTextures.isBeside(entry.id)
            if newTracks || beside, room, line {
                if !newMelodies.contains(entry.id) { newMelodies.append(entry.id) }
            } else if !beside, let track = suitedTrack(for: entry, project: project, taken: Set(assigned.keys), roomForMelody: room) {
                order.append(track)
                assigned[track] = entry.id
            } else if room, !entry.isKit, entry.roles.contains(.melody), !newMelodies.contains(entry.id) {
                newMelodies.append(entry.id)
            }
        }
        var actions = order.compactMap { index -> SongAction? in
            guard let id = assigned[index], let entry = InstrumentCatalog.entry(id) else { return nil }
            if project.tracks[index].role == .drums { return entry.isKit ? SongAction(kind: "setKit", value: entry.id) : nil }
            guard !entry.isKit, let name = InstrumentTargets.actionID(of: index, in: project) else { return nil }
            return SongAction(kind: "setInstrument", value: name + " " + entry.id)
        }
        let melodies = project.tracks.filter { $0.role == .melody }.count
        for (offset, id) in newMelodies.enumerated() {
            actions.append(SongAction(kind: "setInstrument", value: "melody \(melodies + offset + 1) " + id))
        }
        return actions
    }
}

extension SongEditParser {
    /// 84 · "The viola is too loud", «сделай пианино чуть тише», «скрипка не громче пианино», «аккордеон громче в припеве»: an instrument of the song and how
    /// loud it is, also with a verb ("turn the piano down", «прибавь скрипку», "less piano"). The bar editor added a second one. `after`: only as said of an instrument before it ("add a violin and a louder flute" adds two).
    private static func isVolume(_ clause: [String], after: Bool = false) -> Bool {
        func isPlace(_ word: String) -> Bool {
            ["in", "on", "at", "from", "to", "of", "end", "start", "beginning", "middle", "в", "во", "на", "с", "по", "до"].contains(word) || ["конц", "начал", "середин"].contains { word.hasPrefix($0) } || ordinal(word) != nil || number(word) != nil || any(word, Lexicon.sectionKinds.joined() + Lexicon.bar + Lexicon.part)
        }
        var named = false, heard = false, index = 0
        while index < clause.count {
            let word = clause[index]
            if let found = InstrumentWords.match(word, next: index + 1 < clause.count ? clause[index + 1] : "") { named = true; index += found.length; continue }
            let isLoud = any(word, MixWords.Lexicon.louder + MixWords.Lexicon.quieter), last = index > 0 ? clause[index - 1] : ""
            let less = ["less", "fewer", "меньше", "поменьше"].contains(word), turns = less || ["up", "down", "volume", "boost", "raise"].contains(word) || (["громкост", "прибав", "подним", "усиль", "убав", "приглуш", "опусти", "ослаб"].contains { word.hasPrefix($0) } && !word.hasPrefix("приглушенн"))
            if turns || isLoud, turns || word.hasSuffix("er") || word.hasSuffix("ше") || word.hasSuffix("че") || ["too", "so", "not", "слишком", "не"].contains(last) || last.hasPrefix("так") { heard = heard || named || less || !after
            } else if !["the", "a", "is", "are", "too", "so", "be", "not", "than", "should", "much", "bit", "little", "make", "turn", "bring", "crank", "half", "full", "please", "сделай", "сделайте", "слишком", "чуть", "немного", "намного", "побольше", "поменьше", "выше", "ниже", "полную", "пожалуйста", "звучит", "не", "чем", "быть"].contains(word),
                      !["так", "долж", "electric", "acoustic", "электрическ", "акустическ"].contains(where: word.hasPrefix), !isPlace(word) { return false }
            index += 1
        }
        return named && heard
    }
    /// 84 · A shaker, congas, bongos or a tambourine in an edit are a part of the beat: "make the shaker quieter", "add a shaker" and «добавь конги» stay
    /// with the parser and Claude, and so does "a louder tabla". They are the drums' whole sound where the words put them in the drums' place: "drums on
    /// congas", «барабаны: только шейкер», «бубен вместо барабанов».
    static func isDrumPart(_ words: [String], at index: Int) -> Bool {
        let word = words[index], isPart = HandDrums.congas.contains(word) || HandDrums.shakers.contains(word) || HandDrums.tambourines.contains(word) || word.hasPrefix("бубен") || word.hasPrefix("бубн")
        guard isPart || InstrumentWords.match(word, next: index + 1 < words.count ? words[index + 1] : "").map({ HandDrums.isHand($0.entry.id) }) == true else { return false }
        // The words of its own clause.
        func ends(_ word: String) -> Bool { InstrumentRequest.isPunctuation(word) || ["and", "и", "but", "но", "then", "потом"].contains(word) }
        let clause = Array(words[..<index].reversed().prefix { !ends($0) }) + Array(words[(index + 1)...].prefix { !ends($0) })
        if clause.contains(where: { any($0, MixWords.Lexicon.louder + MixWords.Lexicon.quieter) || ["more", "less", "больше", "меньше", "побольше", "поменьше"].contains($0) }) { return true }
        guard isPart else { return false }
        if clause.contains(where: { any($0, Lexicon.add) }) { return true }
        let swaps = words.contains { word in ["replac", "swap", "замен"].contains { word.hasPrefix($0) } }
        func isSmall(_ word: String) -> Bool { [",", "on", "to", "for", "as", "the", "a", "only", "just", "instead", "of", "на", "в", "для", "как", "только", "лишь", "вместо"].contains(word) || (swaps && ["with", "by"].contains(word)) }
        func isDrums(_ word: String?) -> Bool { word.map { any($0, Lexicon.drums + ["установк"]) || $0 == "kit" } ?? false }
        return !(isDrums(words[..<index].last { !isSmall($0) }) || isDrums(words[(index + 1)...].first { !isSmall($0) }))
    }

    /// The clause without its instrument words, for reading the edit words around them; `keeping`: where the words of a part of the beat stand.
    static func withoutInstruments(_ clause: [Token], keeping parts: Set<Int> = []) -> [Token] {
        var kept: [Token] = []
        var index = 0
        while index < clause.count {
            let next = index + 1 < clause.count ? clause[index + 1].text : ""
            if !parts.contains(clause[index].offset), let match = InstrumentWords.match(clause[index].text, next: next) { index += match.length; continue }
            kept.append(clause[index])
            index += 1
        }
        return kept
    }

    /// 84 · "Replace X with Y", "X instead of Y", «поменяй X на Y», "make the X a Y": the tracks that play the one and the id of the other. Nil for other
    /// words; no tracks when none plays the instrument to replace.
    private static func swapped(_ words: [String], project: Project) -> (tracks: [Int], id: String)? {
        let named = InstrumentRequest.readings(words).filter { !$0.entry.isKit }
        guard named.count == 2 else { return nil }
        let first = named[0], second = named[1], between = words[(first.index + first.length)..<second.index]
        let marker = words.firstIndex { ["instead", "вместо", "заместо", "взамен"].contains($0) }
        let old: InstrumentRequest.Reading, new: InstrumentRequest.Reading
        if let marker { (old, new) = marker < first.index ? (first, second) : (second, first) }
        else if words.contains(where: { word in MusicStyleProfile.replaceStems.contains { word.hasPrefix($0) } }), between.contains(where: MusicStyleProfile.withWords.contains) { (old, new) = (first, second) }
        else if !between.contains(where: { ["and", "и", ",", "with", "с"].contains($0) }), words.contains(where: { any($0, ["сделай", "make", "turn"]) }) { (old, new) = (first, second) }
        else { return nil }
        guard let specs = instrumentSpecs(words, at: old.index, project: project)?.specs else { return nil }
        let tracks = project.tracks.indices.filter { specs.contains(.track(project.tracks[$0].id)) }
        return (tracks, new.entry.id)
    }

    /// One instrument a clause names and the track a word next to it names (nil: none).
    struct InstrumentWord: Equatable {
        var entry: InstrumentEntry
        var track: Int?
    }

    /// The instruments of one clause in order, each tied to the track word before it ("chords
    /// strings") or right after it ("strings on the chords"). A project track named like an
    /// instrument ("Flute") is a track, not an instrument.
    /// 65: a comma ends both ties and "and" ends a tie back ("sax, beat": the sax is not on the
    /// drums); a word after "no", "without" or «без» names what is left out, so it is skipped.
    /// 84: "a cello instead of the piano", «замени пианино на виолончель»: the cello takes the piano's track, and nothing changes where it cannot play that part.
    static func instrumentWords(_ words: [String], project: Project) -> [InstrumentWord] {
        let readings = InstrumentRequest.readings(words), swap = MusicStyleProfile.substitutions(words, readings: readings).first { !$0.replaced.isEmpty && $0.role != .drums }
        // "The keys" are the chords' track, whatever plays there.
        var replaced = readings.first { reading in !InstrumentRequest.keysWords.contains(words[reading.index]) && swap.map { MusicStyleProfile.same($0.replaced, reading.entry.id) } ?? false }
        var result: [InstrumentWord] = []
        var pending: Int? = nil, tieable = false
        var index = 0
        // "A rhodes piano" and "a baby grand piano" are one instrument.
        func length(_ match: (entry: InstrumentEntry, length: Int)) -> Int { max(match.length, readings.first { $0.index == index && $0.entry.id == match.entry.id }?.length ?? 0) }
        while index < words.count {
            let word = words[index]
            if Token(text: word, offset: 0, length: 0).isPunctuation { pending = nil; tieable = false; index += 1; continue }
            if InstrumentRequest.breaks.contains(word) { tieable = false; index += 1; continue }
            let next = index + 1 < words.count && !Token(text: words[index + 1], offset: 0, length: 0).isPunctuation ? words[index + 1] : ""
            // "Replace the piano with a kazoo", «поменяй пианино на что-то мягче»: what goes, though nobody knows the one that comes. "Change the guitar to
            // electric", «замени гитару на акустическую»: another kind of it comes.
            let new = InstrumentWords.match(word, next: next).flatMap { incoming(after: index, length: $0.length, in: words) }
            if let new, !readings.contains(where: { $0.index == new }), let kind = InstrumentWords.phrase(words[new], next: word)?.entry { result.append(InstrumentWord(entry: kind, track: pending)) }
            if new != nil, replaced == nil { replaced = readings.first { $0.index == index } }
            let negated = index == replaced?.index || new != nil || RefusedWords.inEdit(words, at: index)
            // Two-word names first ("bass guitar" is an instrument, not the bass track).
            if let match = InstrumentWords.phrase(word, next: next) {
                if !negated { result.append(InstrumentWord(entry: match.entry, track: pending)); tieable = true }
                pending = nil
                index += length(match)
                continue
            }
            if let track = instrumentTrackWord(words, at: index, project: project) {
                if negated {
                    tieable = false
                } else if pending == nil, tieable, let last = result.indices.last, result[last].track == nil {
                    result[last].track = track.index
                } else {
                    pending = track.index
                }
                index += track.length
                continue
            }
            if !HandDrums.isOther(words, at: index), let match = InstrumentWords.match(word, next: next) {
                if !negated { result.append(InstrumentWord(entry: match.entry, track: pending)); tieable = true }
                pending = nil
                index += length(match)
                continue
            }
            index += 1
        }
        if let replaced, result.count == 1, result[0].track == nil, !result[0].entry.isKit {
            let kin = InstrumentRequest.kin(replaced, in: words)
            guard let track = project.tracks.firstIndex(where: { $0.role != .drums && kin.contains($0.studioSound ?? "") }) else { return result }
            guard result[0].entry.roles.contains(project.tracks[track].role) else { return [] }
            result[0].track = track
        }
        return result
    }

    /// 84: where the words say what comes for this instrument: "replace the piano with …", «пианино поменяй на …»; nil where nothing replaces it.
    private static func incoming(after index: Int, length: Int, in words: [String]) -> Int? {
        func changes(_ word: String?) -> Bool { word.map { word in (MusicStyleProfile.replaceStems + ["change", "меня"]).contains { word.hasPrefix($0) } } ?? false }
        func isSmall(_ word: String) -> Bool { MusicStyleProfile.fillers.contains(word) }
        var after = index + length
        if after < words.count, changes(words[after]) { after += 1 } else if !changes(words[..<index].last { !isSmall($0) }) { return nil }
        guard after < words.count, MusicStyleProfile.withWords.contains(words[after]) else { return nil }
        return words[(after + 1)...].firstIndex { !isSmall($0) }
    }

    /// A word naming a track for an instrument: a track's own name, the chords, the melody (with
    /// its number), the bass or the drums.
    static func instrumentTrackWord(_ words: [String], at index: Int, project: Project) -> (index: Int, length: Int)? {
        let word = words[index], next = index + 1 < words.count ? words[index + 1] : ""
        if let id = trackNameMatch(word, next: next, project: project), let found = project.tracks.firstIndex(where: { $0.id == id }) {
            return (found, trackNameIsTwoWords(word, next, project) ? 2 : 1)
        }
        // Section words never name a track ("chorus" is not "chord").
        if Lexicon.sectionKinds.joined().contains(where: { word.hasPrefix($0) }) { return nil }
        if namesHarmony(word, next: next, project: project) || any(word, ["клавиш", "keys"]) {
            return InstrumentTargets.track(for: .harmony, in: project).map { ($0, 1) }
        }
        if any(word, ["мелоди", "лид", "соло", "melody", "melodies", "lead", "solo", "topline"]) {
            let melodies = InstrumentTargets.melodies(project)
            let previous = index > 0 ? words[index - 1] : ""
            if let number = Int(next), melodies.indices.contains(number - 1) { return (melodies[number - 1], 2) }
            if let place = ordinal(previous), place > 0, melodies.indices.contains(place - 1) { return (melodies[place - 1], 1) }
            return melodies.first.map { ($0, 1) }
        }
        if exact(word, Lexicon.bassWords) || any(word, ["басов", "bassline"]) {
            return InstrumentTargets.track(for: .bass, in: project).map { ($0, 1) }
        }
        if any(word, ["ударн", "барабан", "drum", "drums"]) || exact(word, ["бит", "бита", "биту", "битом", "бите", "beat", "beats"]) {
            return InstrumentTargets.track(for: .drums, in: project).map { ($0, 1) }
        }
        return nil
    }

    /// The track a loose instrument suits: a kit the drums, a bass-only instrument the bass, else
    /// the chords, else the next free melody (the chords again when there is none). 61: with
    /// `roomForMelody`, a melody instrument without a free track gets nil (a new melody track)
    /// instead of the chords.
    static func suitedTrack(for entry: InstrumentEntry, project: Project, taken: Set<Int>, roomForMelody: Bool = false) -> Int? {
        func free(_ index: Int?) -> Int? { index.flatMap { taken.contains($0) ? nil : $0 } }
        if entry.isKit { return free(InstrumentTargets.track(for: .drums, in: project)) }
        if entry.roles == [.bass] || entry.family == .bass { return free(InstrumentTargets.track(for: .bass, in: project)) }
        let chords = free(InstrumentTargets.track(for: .harmony, in: project))
        let melody = InstrumentTargets.melodies(project).first { !taken.contains($0) }
        if entry.roles.contains(.harmony), let chords { return chords }
        if entry.roles.contains(.melody), let melody { return melody }
        if roomForMelody, entry.roles.contains(.melody) { return nil }
        return chords ?? melody
    }
}

/// RU/EN instrument words: stems that name a catalog instrument in any case form ("струнными",
/// "медью", "трубой"), two-word names first. Only ids the catalog has count; a word the stems do
/// not know may still name an instrument by its exact English or Russian title.
enum InstrumentWords {
    /// (stems, catalog id), most specific first. A stem matches the start of a word.
    static let stems: [([String], String)] = [
        (["трубчат", "tubular", "тубуляр"], "tubular-bells"),
        (["пиццикато", "pizzicato", "pizz"], "strings-pizz"), (["тремоло", "tremolo"], "strings-tremolo"), (["спиккато", "spiccato"], "strings-spiccato"),
        (["струнн", "strings", "string", "оркестр", "orchestra"], "strings-ensemble"),
        (["скрипк", "скрипок", "скрипоч", "violin", "fiddle", "электроскрип"], "violins"), (["виолончел", "cello", "violoncell", "электровиолонч"], "cellos"), (["контрабас", "upright"], "upright-pizz"),
        (["медь", "медью", "медн", "брасс", "brass", "horns"], "brass-section"),
        (["валторн", "horn"], "french-horn"), (["тромбон", "trombone"], "trombone"), (["труб", "trumpet"], "trumpet"),
        (["альт-сакс", "alto-sax"], "sax-alto"), (["тенор-сакс", "tenor-sax"], "sax-tenor"), (["баритон-сакс", "baritone-sax"], "sax-baritone"),
        (["сопрано-сакс", "soprano-sax"], "saxello"), (["саксофон", "сакс", "sax"], "sax-alto"),
        (["блокфлейт", "блок-флейт", "recorder", "дудочк", "дудочек", "дудк", "дудок"], "recorder"), (["пикколо", "piccolo"], "piccolo"), (["бансури", "bansuri"], "concert-flute"),
        (["флейт", "flute"], "concert-flute"),
        (["кларнет", "clarinet"], "clarinet"), (["гобо", "oboe"], "oboe"), (["фагот", "bassoon"], "bassoon"), (["окарин", "ocarina", "свистульк"], "ocarina"),
        (["электропиан", "электро-пиан", "электрофортеп", "rhodes", "родес", "e-piano", "epiano"], "rhodes"), (["рояль", "рояле", "роялем", "роялю", "рояля", "steinway", "стейнвей", "стэйнвей"], "grand-steinway"),
        (["пианин", "фортепиан", "фортепьян", "пиано", "piano"], "piano-v2"), (["клавесин", "harpsichord"], "harpsichord"),
        (["орган", "organ", "электроорган", "hammond", "хаммонд", "хэммонд"], "organ-drawbar"), (["аккордеон", "accordion", "баян", "squeezebox"], "accordion"), (["гармошк", "гармоник", "harmonica"], "harmonica"),
        (["дисторш", "овердрайв", "distortion", "overdrive"], "electric-overdrive"), (["электрогитар", "электрух", "egtr", "stratocaster", "telecaster", "стратокастер", "телекастер"], "electric-clean"), (["арчтоп"], "archtop-guitar"), (["полуакустик"], "hollowbody-guitar"), (["басгитар"], "bass-finger"), (["нейлон", "nylon"], "nylon-guitar-v2"), (["гитар", "guitar", "gtr"], "steel-guitar"),
        (["банджо", "banjo"], "banjo"), (["укулел", "ukulele"], "ukulele"), (["арф", "harp"], "concert-harp"), (["псалтер"], "psaltery"), (["steelpan", "steeldrum", "стилпан", "стилпэн", "стилдрам"], "steel-pan"),
        // 84: names musicians type that the titles do not give.
        (["альт", "альта", "альту", "альтом", "альты", "альтов", "viola"], "violas"), (["туба", "тубы", "тубу", "тубой", "тубе", "tuba"], "tuba"), (["гармонь", "гармонью", "гармони", "гармошеч", "concertina"], "accordion"),
        (["sleigh"], "tex-sleigh-bells"), (["стил-пэн", "стил-пан", "стальн-барабан"], "steel-pan"), (["псалтир", "гусл"], "psaltery"),
        (["клавинет", "clavinet"], "clavisynth-tx81z"), (["скрипичн", "скрыпк", "скрипоч"], "violins"),
        (["маримб", "marimba"], "concert-marimba"), (["вибрафон", "vibraphone", "vibes"], "vibes"), (["ксилофон", "xylophone"], "xylophone"),
        (["глокеншпил", "glockenspiel", "колокольчик", "челест", "celesta", "металлофон", "metallophone"], "glockenspiel"), (["бубенц", "бубенч"], "tex-sleigh-bells"), (["гонг", "gong"], "tex-gong"), (["танпур", "тампур", "tanpur"], "tanpura"), (["флексатон"], "tex-flexatone"),
        (["тингша", "tingsha"], "tex-nepalese-bells"), (["hangdrum"], "hang"), (["handbell"], "hand-chimes"), (["колокол", "bells"], "tubular-bells"),
        (["литавр", "timpani", "kettledrum"], "timpani"), (["калимб", "kalimba"], "kalimba"), (["мбир", "mbira"], "mbira"),
        (["ханг", "хэндпан", "хендпан", "handpan"], "hang"), (["диджериду", "didge"], "didgeridoo"), (["балафон", "balafon"], "balafon"),
        (["щетк", "щётк", "щеток", "щёток", "brushes"], "kit-brushes"), (["кахон", "cajon"], "kit-cajon"), (["табла", "таблу", "таблы", "табле", "tabla"], "kit-tabla"), (["ситар", "sitar"], "strumstick"), (["джембе", "djembe"], "kit-african"),
    ]

    /// 84 · Stems that are whole words: «альтернатива» is no viola, «гармония» no accordion.
    static let wholeStems: Set<String> = ["альт", "альта", "альту", "альтом", "альты", "альтов", "туба", "тубы", "тубу", "тубой", "тубе", "tuba", "гармонь", "гармонью", "гармони"]

    /// Two-word names; an empty second stem means the first word alone.
    static let phrases: [(String, String, String)] = [
        ("heavy", "guitar", "electric-overdrive"), ("distorted", "guitar", "electric-overdrive"), ("rock", "guitar", "electric-overdrive"),
        ("тяжёл", "гитар", "electric-overdrive"), ("тяжел", "гитар", "electric-overdrive"), ("перегруженн", "гитар", "electric-overdrive"),
        ("рок", "гитар", "electric-overdrive"),
        ("electric", "piano", "rhodes"), ("электр", "пиан", "rhodes"), ("электр", "фортеп", "rhodes"), ("fender", "rhodes", "rhodes"), ("электр", "гитар", "electric-clean"), ("гитар", "электрич", "electric-clean"), ("elec", "guitar", "electric-clean"), ("elec", "gtr", "electric-clean"), ("electric", "gtr", "electric-clean"), ("church", "organ", "organ-church"), ("upright", "piano", "upright-piano"),
        ("церковн", "орган", "organ-church"), ("double", "bass", "upright-pizz"), ("upright", "bass", "upright-pizz"), ("bass", "guitar", "bass-finger"),
        ("бас-гитар", "", "bass-finger"), ("french", "horn", "french-horn"), ("grand", "piano", "grand-steinway"), ("acoustic", "guitar", "steel-guitar"),
        ("акустическ", "гитар", "steel-guitar"), ("классическ", "гитар", "nylon-guitar-v2"),
        // 84: the other guitars with nylon strings.
        ("classical", "guitar", "nylon-guitar-v2"), ("spanish", "guitar", "nylon-guitar-v2"), ("испанск", "гитар", "nylon-guitar-v2"),
        ("alto", "sax", "sax-alto"), ("tenor", "sax", "sax-tenor"),
        ("baritone", "sax", "sax-baritone"), ("live", "drums", "kit-studio"), ("acoustic", "drums", "kit-studio"), ("живые", "барабан", "kit-studio"),
        ("живые", "ударн", "kit-studio"), ("rock", "kit", "kit-rock"), ("рок", "установк", "kit-rock"),
        ("soprano", "sax", "saxello"), ("сопрано", "сакс", "saxello"), ("альт", "сакс", "sax-alto"), ("тенор", "сакс", "sax-tenor"), ("баритон", "сакс", "sax-baritone"),   // 84
        ("muted", "trumpet", "trumpet-muted"), ("труб", "сурдин", "trumpet-muted"), ("steel", "pan", "steel-pan"), ("стальн", "барабан", "steel-pan"), ("sleigh", "bell", "tex-sleigh-bells"),
        ("медн", "духов", "brass-section"), ("духов", "секци", "brass-section"), ("hammond", "organ", "organ-drawbar"), ("орган", "хаммонд", "organ-drawbar"), ("тягов", "орган", "organ-drawbar"),
        // 61: a bansuri is one instrument however it is named; a hang drum is no drum kit.
        ("bamboo", "flute", "concert-flute"), ("бамбуков", "флейт", "concert-flute"), ("bansuri", "flute", "concert-flute"),
        ("флейт", "бансури", "concert-flute"), ("бансури", "флейт", "concert-flute"), ("flute", "bansuri", "concert-flute"),
        ("hammond", "organ", "organ-drawbar"), ("орган", "хаммонд", "organ-drawbar"), ("орган", "хэммонд", "organ-drawbar"), ("honky-tonk", "piano", "honky-tonk"),
        // The orchestra's percussion is no string section.
        ("orchestral", "percuss", "kit-orchestral"), ("orchestral", "drum", "kit-orchestral"), ("оркестров", "перкус", "kit-orchestral"), ("оркестров", "ударн", "kit-orchestral"),
        ("оркестров", "барабан", "kit-orchestral"),
        // 84: names of two words that read as their second one, or as nothing.
        ("concert", "grand", "grand-steinway"), ("baby", "grand", "grand-steinway"), ("pipe", "organ", "organ-church"), ("cathedral", "organ", "organ-church"), ("духов", "орган", "organ-church"),
        ("piccolo", "flute", "piccolo"), ("пикколо", "флейт", "piccolo"), ("флейт", "пикколо", "piccolo"), ("piano", "accordion", "accordion"), ("губн", "гармон", "harmonica"),
        ("mouth", "organ", "harmonica"), ("thumb", "piano", "kalimba"), ("пальчиков", "пиан", "kalimba"), ("kettle", "drum", "timpani"), ("ручн", "колокольчик", "hand-chimes"), ("dan", "tranh", "dan-tranh"),
        ("стальн", "барабан", "steel-pan"),
        // 84: kinds of a saxophone, a guitar, strings and a trumpet, before the name or after it.
        ("тенор", "сакс", "sax-tenor"), ("сакс", "тенор", "sax-tenor"), ("баритон", "сакс", "sax-baritone"), ("сакс", "баритон", "sax-baritone"), ("bari", "sax", "sax-baritone"), ("альт", "сакс", "sax-alto"), ("сакс", "альт", "sax-alto"),
        ("soprano", "sax", "saxello"), ("сопран", "сакс", "saxello"), ("сакс", "сопран", "saxello"), ("clean", "guitar", "electric-clean"), ("чиста", "гитар", "electric-clean"), ("чисту", "гитар", "electric-clean"), ("чистой", "гитар", "electric-clean"), ("staccato", "string", "strings-spiccato"),
        ("стаккато", "струнн", "strings-spiccato"), ("струнн", "стаккато", "strings-spiccato"), ("приглушенн", "труб", "trumpet-muted"), ("приглушенн", "гитар", "electric-muted"), ("приглушенн", "электрогитар", "electric-muted"),
        // 84: nor is an orchestra of wind players.
        ("духов", "оркестр", "brass-section"), ("военн", "оркестр", "brass-section"), ("wind", "orchestra", "brass-section"), ("wind", "band", "brass-section"), ("marching", "band", "brass-section"), ("military", "band", "brass-section"),
        // Sounds that are no harp, no harmonica and no drum.
        ("ocean", "drum", "tex-ocean-drum"), ("океан", "барабан", "tex-ocean-drum"), ("океан", "драм", "tex-ocean-drum"), ("барабан", "океан", "tex-ocean-drum"), ("bowed", "cymbal", "tex-bowed-cymbal"),
        ("wine", "glass", "tex-wine-glasses"), ("glass", "harp", "tex-wine-glasses"), ("glass", "harmonic", "tex-wine-glasses"), ("glass", "armonic", "tex-wine-glasses"),
        ("поющ", "бокал", "tex-wine-glasses"), ("стеклянн", "гармони", "tex-wine-glasses"), ("стеклянн", "арф", "tex-wine-glasses"),
        ("tibetan", "bell", "tex-nepalese-bells"), ("тибетск", "колокольчик", "tex-nepalese-bells"), ("непальск", "колокольчик", "tex-nepalese-bells"),
        // 84: the library's own drums by their Russian names, and the ones of steel.
        ("ручн", "перкус", "kit-hand-percussion"), ("african", "percuss", "kit-african"), ("африканск", "барабан", "kit-african"), ("африканск", "перкус", "kit-african"),
        ("steel", "drum", "steel-pan"), ("стил", "драм", "steel-pan"),
        ("hang", "drum", "hang"), ("handpan", "drum", "hang"), ("хэндпан", "барабан", "hang"), ("ханг", "барабан", "hang"),
    ]

    /// 61: words that start like an instrument but name none ("chill vibes", "organic", «органичный»).
    static let notInstruments: Set<String> = ["vibe", "vibes", "vibey"]
    static let notInstrumentStems = ["organic", "organis", "organiz", "организ", "органич", "таблет", "tablat"]   // 84: «таблетка», "tablature"

    /// A two-word name at this word (or a one-word phrase such as «бас-гитара»), or nil.
    static func phrase(_ word: String, next: String) -> (entry: InstrumentEntry, length: Int)? {
        if let id = pair(word, next: next), let entry = InstrumentCatalog.entry(id) { return (entry, 2) }
        for (first, second, id) in phrases where word.hasPrefix(first) && (second.isEmpty || next.hasPrefix(second)) {
            if let entry = InstrumentCatalog.entry(id) { return (entry, second.isEmpty ? 1 : 2) }
        }
        return nil
    }

    /// 84 · Whole words: "viola", not "violation"; «альт», not «альт саксофон» nor «альт рок»; «туба», not «тубус».
    private static func whole(_ word: String, next: String) -> (id: String, length: Int)? {
        if ["туба", "тубы", "тубу", "тубе", "тубой", "sousaphone", "сузафон"].contains(word) { return ("tuba", 1) }
        if word == "uke" { return ("ukulele", 1) }
        if word.hasSuffix("-пикколо") { return ("piccolo", 1) }
        guard ["viola", "альт", "альта", "альту", "альтом", "альте", "альты", "альтов", "альтами"].contains(word), !["сакс", "флейт", "рок", "поп", "метал"].contains(where: { next.hasPrefix($0) }) else { return nil }
        return ("violas", 1)
    }
    /// Pairs of whole words: "a string bass", not "strings bass"; «бас гитара», not «без баса гитара»; "a horn section" is no French horn.
    private static func pair(_ word: String, next: String) -> String? {
        if word == "бас" || word.hasPrefix("басов"), next.hasPrefix("гитар") { return "bass-finger" }
        if word == "horn", ["section", "stab", "hit", "riff", "player", "arrang"].contains(where: next.hasPrefix) { return "brass-section" }
        return next.isEmpty ? nil : pairs[word + " " + next]
    }
    private static let pairs = ["string bass": "upright-pizz", "blues harp": "harmonica", "e piano": "rhodes", "finger piano": "kalimba", "hand bells": "hand-chimes", "стил пан": "steel-pan", "стил пана": "steel-pan", "стил паном": "steel-pan"]
    /// The instrument at this word (and how many words it takes), or nil.
    static func match(_ word: String, next: String) -> (entry: InstrumentEntry, length: Int)? {
        if notInstruments.contains(word) || notInstrumentStems.contains(where: { word.hasPrefix($0) }) { return nil }
        if let found = special(word, next: next) { return found }
        return listed(word, next: next)
    }
    private static func special(_ word: String, next: String) -> (entry: InstrumentEntry, length: Int)? {
        if ["hand", "хэнд", "хенд"].contains(word), ["pan", "pans", "пан", "пана", "паном", "пане", "паны"].contains(next), let hang = InstrumentCatalog.entry("hang") { return (hang, 2) }
        // 84: a tombak, a darbuka, a frame drum: the recorded hand drums (`HandDrums`).
        if let drum = HandDrums.instrument(word, next: next) { return drum }
        // 84: a kanun, an oud, a lap steel: the nearest recording, and a note (`MissingSounds`).
        if let missing = MissingSounds.instrument(word, next: next) { return missing }
        return nil
    }
    private static func listed(_ word: String, next: String) -> (entry: InstrumentEntry, length: Int)? {
        if let found = phrase(word, next: next) { return found }
        if let named = whole(word, next: next), let entry = InstrumentCatalog.entry(named.id) { return (entry, named.length) }
        if let entry = InstrumentCatalog.entry(word) { return (entry, 1) }
        if let pair = stems.first(where: { pair in pair.0.contains { wholeStems.contains($0) ? word == $0 : word.hasPrefix($0) } }) {
            return InstrumentCatalog.entry(pair.1).map { ($0, 1) }
        }
        // An exact title of one or two words ("marimba", «банджо», "concert grand").
        let two = InstrumentCatalog.normalize(word + " " + next), one = InstrumentCatalog.normalize(word)
        let catalog = InstrumentCatalog.current, pair = next.isEmpty ? nil : catalog.titled(two), single = catalog.titled(one)
        if let pair, pair.place <= single?.place ?? .max { return (pair.entry, 2) }
        return single.map { ($0.entry, 1) }
    }
}
