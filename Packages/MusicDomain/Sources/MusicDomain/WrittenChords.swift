import Foundation

// MARK: - 84 · The chords a request writes out

/// "75 BPM, C–D–Bm–Em", «аккорды C4-E4-G4 / D4-F#4-A4 / B3-D4-F#4 / E4-G4-B4», «до мажор, ре мажор, си минор», "verse: Am F C G, chorus: F G Am",
/// "ii–V–I in B♭ major". Claude is told to keep them; the composer that works without it played progressions of its own, and the Track Builder
/// read them only after "chords:".
enum WrittenChords {
    struct Step: Equatable {
        var chord: Chord
        var beats: Int
    }

    /// One progression and the part the words give it to (nil: the whole song).
    struct Line: Equatable {
        var part: StyleHarmony.PartKind?
        var steps: [Step]
        /// The mode Roman numerals spell ("i–VI–VII" is minor); nil for chord names.
        var minor: Bool?
        var beats: Int { steps.reduce(0) { $0 + $1.beats } }
    }

    // MARK: Notes and words as chord names

    private static let note = #"[A-Ga-g][#♯b♭]?[1-8]"#

    /// The text with its chords of notes and of words written as symbols: "C4-E4-G4 / B3-D4-F#4" is "C, Bm", «ре мажор, си минор» "D, Bm". One key
    /// («в до миноре») stays as it is, and so does a scale or a melody, whose notes are no chord.
    static func named(_ text: String) -> String {
        spelledOut(groups(text))
    }

    private static func groups(_ text: String) -> String {
        let source = text as NSString
        let joined = #"(?<![\p{L}\d#♯♭])"# + note + #"(?:\s*[-–—+]\s*"# + note + #"){1,5}(?![\p{L}\d#♯♭]|\s*[-–—+]\s*[A-Ga-g][#♯b♭]?[1-8])"#
        let spaced = #"(?<![\p{L}\d#♯♭])"# + note + #"(?:\s+"# + note + #"){2,5}(?![\p{L}\d#♯♭]|\s+[A-Ga-g][#♯b♭]?[1-8])"#
        for pattern in [joined, spaced] {
            let found = SongFormBrief.matches(pattern, text).map(\.range)
            let chords = found.map { chord(ofNotes: source.substring(with: $0)) }
            guard !found.isEmpty, chords.allSatisfy({ $0 != nil }) else { continue }
            // "E5–G5–A5" are three power chords; "C5-E5-G5 / D5-F#5-A5" and anything with a "C4" in it are notes.
            let symbols = found.allSatisfy { range in notes(source.substring(with: range)).allSatisfy { (try? Chord.parse($0)) != nil } }
            guard found.count > 1 || (!symbols && pattern == joined) else { continue }
            var result = "", end = 0
            for (range, chord) in zip(found, chords) {
                let between = source.substring(with: NSRange(location: end, length: range.location - end))
                // " / " and line breaks between two of them are a list's commas.
                result += end > 0 && between.allSatisfy({ $0.isWhitespace || "/|,;–—-→".contains($0) }) ? ", " : between
                result += chord?.symbol ?? ""
                end = NSMaxRange(range)
            }
            return result + source.substring(from: end)
        }
        return text
    }

    private static func notes(_ group: String) -> [String] {
        group.split { $0.isWhitespace || "-–—+".contains($0) }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    /// The chord of written notes, the lowest first ("B3-D4-F#4" is Bm, "E4-G4-C5" C/E); nil when they are no chord.
    static func chord(ofNotes group: String) -> Chord? {
        let pitches = notes(group).compactMap { name -> Int? in
            guard let octave = name.last?.wholeNumberValue, let root = try? Chord.parse(String(name.dropLast())).root else { return nil }
            return root + 12 * octave
        }
        guard pitches.count == notes(group).count, let lowest = pitches.min() else { return nil }
        let classes = Set(pitches.map { $0 % 12 }), bass = lowest % 12
        for root in [bass] + classes.subtracting([bass]).sorted() {
            let shape = Set(classes.map { ($0 - root + 12) % 12 })
            if shape == [0, 7] { return try? Chord.parse(Chord.roots[root] + "5") }
            if let quality = Quality.allCases.first(where: { Set($0.intervals.map { $0 % 12 }) == shape }) {
                return Chord(root: root, quality: quality, slashBass: root == bass ? nil : bass)
            }
        }
        return nil
    }

    private static let spoken = #"(?<![\p{L}\d])(до|ре|ми|фа|соль|ля|си|[A-Ga-g])(?:([#♯b♭])|[\s-]*(sharp|flat|диез|бемоль))?[\s-]+(major|minor|мажор|минор)(?![\p{L}\d])"#

    /// «До мажор, ре мажор, си минор», "C major, D major, B minor": two or more in a row are chords.
    private static func spelledOut(_ text: String) -> String {
        let source = text as NSString, found = SongFormBrief.matches(spoken, text)
        guard found.count > 1 else { return text }
        func part(_ match: NSTextCheckingResult, _ group: Int) -> String {
            match.range(at: group).location == NSNotFound ? "" : source.substring(with: match.range(at: group)).lowercased()
        }
        func isList(_ index: Int) -> Bool {
            let from = NSMaxRange(found[index].range), between = source.substring(with: NSRange(location: from, length: found[index + 1].range.location - from))
            return between.range(of: #"^\s*(?:[,/|;–—→-]\s*)?(?:(?:and|then|и|потом|затем)\s+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil && !between.isEmpty
        }
        let letters = ["до": "C", "ре": "D", "ми": "E", "фа": "F", "соль": "G", "ля": "A", "си": "B"]
        var result = "", end = 0
        for (index, match) in found.enumerated() {
            guard (index > 0 && isList(index - 1)) || (index + 1 < found.count && isList(index)) else { continue }
            let sign = part(match, 2) + part(match, 3)
            let accidental = ["#", "♯", "sharp", "диез"].contains(sign) ? "#" : sign.isEmpty ? "" : "b"
            result += source.substring(with: NSRange(location: end, length: match.range.location - end))
            result += (letters[part(match, 1)] ?? part(match, 1).uppercased()) + accidental + (["minor", "минор"].contains(part(match, 4)) ? "m" : "")
            end = NSMaxRange(match.range)
        }
        return result + source.substring(from: end)
    }

    // MARK: Reading

    private enum Token {
        case chord(Chord, bare: Bool), degree(Degree), bar, gap, stop, word(String)
    }

    /// A step of the scale by its Roman numeral.
    struct Degree: Equatable {
        var step: Int, isMinor: Bool, suffix: String, sign: Int
        func chord(root: Int, minor: Bool, sevenths: Bool) -> Chord? {
            let place = (minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11])[step] + sign
            var quality = suffix
            if quality.isEmpty || quality == "7" {
                let seventh = sevenths || quality == "7", diminished = isMinor && (minor ? step == 1 : step == 6)
                quality = diminished ? seventh ? "m7b5" : "dim" : isMinor ? seventh ? "m7" : "m" : !seventh ? "" : step == 4 || (minor && step == 6) || suffix == "7" ? "7" : "maj7"
            } else if isMinor, !quality.hasPrefix("m"), !["dim", "sus2", "sus4"].contains(quality) { quality = "m" + quality }
            return try? Chord.parse(Chord.roots[((root + place) % 12 + 12) % 12] + quality)
        }
    }

    private static func degree(_ token: String) -> Degree? {
        guard let match = SongFormBrief.matches(#"^([b#♭♯]?)((?-i:VII|VI|IV|V|III|II|I|vii|vi|iv|v|iii|ii|i))(°|o|ø7?|dim|maj7|maj9|m7b5|m7|m9|7|9|6|sus2|sus4|add9)?$"#, token).first else { return nil }
        let source = token as NSString
        func part(_ group: Int) -> String { match.range(at: group).location == NSNotFound ? "" : source.substring(with: match.range(at: group)) }
        let numeral = part(2)
        guard let step = ["i", "ii", "iii", "iv", "v", "vi", "vii"].firstIndex(of: numeral.lowercased()) else { return nil }
        let suffix = ["°": "dim", "o": "dim", "ø": "m7b5", "ø7": "m7b5"][part(3)] ?? part(3)
        return Degree(step: step, isMinor: numeral == numeral.lowercased(), suffix: suffix, sign: ["b", "♭"].contains(part(1)) ? -1 : part(1).isEmpty ? 0 : 1)
    }

    private static func scan(_ text: String) -> [Token] {
        var tokens: [Token] = []
        // In a list with an H the B is flat, as songbooks of Germany and Russia write it.
        let german = !SongFormBrief.matches(#"(?<![\p{L}\d])(?-i:H)(?:m|7|m7|dim|sus4)?(?![\p{L}\d])"#, text).isEmpty
        func symbol(_ piece: String) -> Token? {
            guard piece.count <= 12, let first = piece.first, first.isUppercase, let chord = ChordTextParser.chord(piece, german: german) else { return nil }
            return .chord(chord, bare: piece.dropFirst().allSatisfy { "#b♯♭".contains($0) })
        }
        func single(_ piece: String) -> Token? { symbol(piece) ?? degree(piece).map { .degree($0) } }
        let spaced = text.replacingOccurrences(of: #"([|,;:\n])"#, with: " $1 ", options: .regularExpression)
        for raw in spaced.components(separatedBy: " ") where !raw.isEmpty {
            if raw == "\n" || raw == ":" { tokens.append(.stop); continue }
            if raw == "|" { tokens.append(.bar); continue }
            if raw.allSatisfy({ ",;/-–—→>+".contains($0) }) { tokens.append(.gap); continue }
            let ends = raw.last.map { ".!?".contains($0) } ?? false
            let piece = raw.trimmingCharacters(in: CharacterSet(charactersIn: "()[]{}«»\"“”'’.!?"))
            defer { if ends { tokens.append(.stop) } }
            guard !piece.isEmpty else { continue }
            if piece.range(of: #"^(?:[xх×]\d|\d[xх×])$"#, options: [.regularExpression, .caseInsensitive]) != nil { tokens.append(.gap); continue }
            if let one = single(piece) { tokens.append(one); continue }
            // "C–D–Bm–Em", "Am/F/C/G" (one slash is a bass note).
            let pieces = [piece.split(whereSeparator: { "-–—→>".contains($0) }), piece.split(separator: "/")].first { list in list.count > 1 && list.allSatisfy { single(String($0)) != nil } }
            if let pieces { for piece in pieces { if let one = single(String(piece)) { tokens += [one, .gap] } } } else { tokens.append(.word(piece.lowercased())) }
        }
        return tokens
    }

    private static let labels = ["chord", "progression", "harmon", "аккорд", "гармони", "последовательност", "changes", "vamp", "вамп"]
    /// Words that make a list of bare letters the parts of a form, the strings of a guitar or the notes of a scale.
    private static let letters = ["form", "форм", "part", "част", "section", "секци", "scale", "гамм", "лад", "строй", "строе", "strings", "струн", "tun", "настр", "note", "нот", "kurd", "курд", "hijaz",
                                  "celtic", "pygmy", "пигм", "ding", "динг", "структур", "structure"]

    private static func partKind(_ word: String) -> StyleHarmony.PartKind? {
        let kinds: [(StyleHarmony.PartKind, [String])] = [
            (.intro, ["intro", "вступлен", "интро"]), (.prechorus, ["pre-chorus", "prechorus", "предприпев", "пред-припев"]), (.verse, ["verse", "куплет"]),
            (.chorus, ["chorus", "hook", "refrain", "припев", "рефрен"]), (.bridge, ["bridge", "бридж", "мостик"]), (.outro, ["outro", "coda", "ending", "аутро", "концовк", "кода", "коде", "финал"]),
        ]
        return kinds.first { $0.1.contains { word.hasPrefix($0) } }?.0
    }

    /// The progressions of the text. `root` and `minor` place Roman numerals.
    static func lines(_ text: String, root: Int = 0, minor: Bool = false) -> [Line] {
        guard text.count <= 4000 else { return [] }
        let text = named(text), tokens = scan(text)
        let each = beatsPerChord(text), sevenths = InstrumentRequest.words(text).contains { word in ["jazz", "bossa", "swing", "bebop", "джаз", "босс", "свинг", "бибоп"].contains { word.hasPrefix($0) } }
        var lines: [Line] = [], index = 0
        var part: StyleHarmony.PartKind?, before: [String] = []
        while index < tokens.count {
            switch tokens[index] {
            case .word(let word): part = partKind(word) ?? part; before.append(word); index += 1; continue
            case .bar, .gap, .stop: index += 1; continue
            case .chord, .degree: break
            }
            // A run: chords with separators between them ("Am, F, C and G").
            var steps: [(token: Token, bar: Int)] = [], bar = 0, bars = false, separated = false, end = index
            var at = index
            while at < tokens.count {
                if case .chord = tokens[at] { steps.append((tokens[at], bar)); at += 1; end = at; continue }
                if case .degree = tokens[at] { steps.append((tokens[at], bar)); at += 1; end = at; continue }
                if case .bar = tokens[at] { if !steps.isEmpty { bar += 1; bars = true }; at += 1; continue }
                if case .gap = tokens[at] { separated = true; at += 1; continue }
                if case .word(let word) = tokens[at], steps.count > 1, ["and", "then", "и", "потом", "затем"].contains(word), at + 1 < tokens.count, isChord(tokens[at + 1]) { at += 1; continue }
                break
            }
            index = max(end, index + 1)
            var after = ""
            if index < tokens.count, case .word(let word) = tokens[index] { after = word }
            let near = before.suffix(3) + [after]
            defer { before = []; }
            guard accepts(steps.map(\.token), near: Array(near), before: before, separated: separated || bars) else { continue }
            let isMinor = steps.allSatisfy { if case .degree = $0.token { true } else { false } } ? steps.contains { if case .degree(let degree) = $0.token { degree.step == 0 && degree.isMinor } else { false } } : nil
            let counts = Dictionary(grouping: steps, by: \.bar).mapValues(\.count)
            var read: [Step] = []
            for (number, step) in steps.enumerated() {
                let shared = bars ? counts[step.bar] ?? 1 : 1
                // Three chords in a bar: two beats, one and one.
                let first = number == 0 || steps[number - 1].bar != step.bar
                let beats = !bars ? each : shared <= 1 ? 4 : shared == 2 ? 2 : shared == 3 && first ? 2 : 1
                switch step.token {
                case .chord(let chord, _): read.append(Step(chord: chord, beats: beats))
                case .degree(let degree): if let chord = degree.chord(root: root, minor: isMinor ?? minor, sevenths: sevenths) { read.append(Step(chord: chord, beats: beats)) }
                default: break
                }
            }
            guard !read.isEmpty, read.count <= 64 else { continue }
            lines.append(Line(part: part, steps: read, minor: isMinor))
            part = nil
        }
        return lines
    }

    private static func isChord(_ token: Token) -> Bool {
        switch token { case .chord, .degree: true; default: false }
    }

    private static func accepts(_ run: [Token], near: [String], before: [String], separated: Bool) -> Bool {
        let labelled = before.suffix(4).contains { word in labels.contains { word.hasPrefix($0) } }
        let degrees = run.compactMap { if case .degree(let degree) = $0 { degree } else { nil } }
        // "I" is also a word: numerals are a list of at least two with separators, or three in a row.
        if degrees.count == run.count { return degrees.count > 2 || (degrees.count == 2 && separated) || (labelled && degrees.count > 1) }
        guard degrees.isEmpty else { return false }
        let bare = run.allSatisfy { if case .chord(_, true) = $0 { true } else { false } }
        let names = run.compactMap { token -> String? in if case .chord(let chord, _) = token { chord.symbol } else { nil } }
        // One chord is a vamp only where the words say so ("a vamp on Em7", «джем на Dm7»): "in Dm" is the key.
        if run.count == 1 { return labelled || (!bare && ["on", "over", "на", "поверх"].contains(before.last ?? "") && !names[0].hasSuffix("5")) }
        guard bare else { return true }
        if labelled { return true }
        if near.contains(where: { word in letters.contains { word.hasPrefix($0) } }) { return false }
        // "A B A C" is a form; "E A D G B E" the strings of a guitar; seven letters in a row a scale.
        var next = 0
        let form = names.allSatisfy { name in
            guard let place = ["A", "B", "C", "D"].firstIndex(of: name), place <= next else { return false }
            if place == next { next += 1 }
            return true
        }
        return !form && names != ["E", "A", "D", "G", "B", "E"] && Set(names).count < 7 && (separated || names.count > 2)
    }

    /// "По два такта на аккорд", "2 bars each", "two chords per bar": how long a chord sounds, a bar when nothing is said.
    private static func beatsPerChord(_ text: String) -> Int {
        if !SongFormBrief.matches(#"(?:two|2)\s+chords?\s+(?:per|a|in\s+(?:a|each))\s*(?:bar|measure)|(?:два|2)\s+аккорда\s+(?:на|в)\s+такт|(?:по\s+)?пол[\s-]*такта|half\s+a\s+(?:bar|measure)"#, text).isEmpty { return 2 }
        guard let first = SongFormBrief.matches(SongFormBrief.perChordPattern, text).first else { return 4 }
        let bars = SongFormBrief.value(first, in: text as NSString).isEmpty ? 1 : (try? SongFormBrief.duration(first, in: text)) ?? 1
        return 4 * min(4, max(1, bars))
    }

    // MARK: Over a plan's parts

    /// 84 · An answer in another key than the words name, or without the chords they write, is put right, with a note; the offline composer's plan
    /// holds both already. A melody written for the answer's own chords moves with the key and goes with the chords.
    static func kept(_ plan: BackingPlan, brief: BackingBrief, project: Project) -> (plan: BackingPlan, note: String?) {
        guard brief.form == .free, !brief.fitting(project).keepsKey, HeldTracks(project).isEmpty else { return (plan, nil) }
        let words = brief.words, planned = (root: ClaudeBacking.roots.firstIndex(of: plan.key.root) ?? ChordPhotoTask.pitchClass(plan.key.root) ?? 0, minor: plan.key.mode == "minor")
        let spelled = SongFormBrief.spelledKey(words), lines = lines(words, root: spelled?.root ?? planned.root, minor: spelled?.minor ?? planned.minor)
        func roots(_ chords: [Chord]) -> [Int] { chords.map(\.root).reduce(into: []) { if $0.last != $1 { $0.append($1) } } }
        let played = plan.sections.map { roots($0.chords.compactMap { try? Chord.parse($0.symbol) }) }
        let missing = lines.contains { line in
            let wanted = roots(line.steps.map(\.chord))
            return !played.contains { list in list.count >= wanted.count && (0...(list.count - wanted.count)).contains { Array(list[$0..<($0 + wanted.count)]) == wanted } }
        }
        if missing {
            var result = applied(to: plan, brief: brief, project: project)
            result.hook = nil; result.lines = nil
            return (result, NSLocalizedString("The answer had other chords: the ones you wrote play.", comment: "AI repair"))
        }
        guard lines.isEmpty, let spelled, spelled != planned else { return (plan, nil) }
        let shift = ((spelled.minor == planned.minor ? spelled.root : spelled.minor ? spelled.root + 3 : spelled.root + 9) - planned.root + 12) % 12, near = shift > 6 ? shift - 12 : shift
        var result = plan
        result.key = .init(root: ClaudeBacking.roots[spelled.root], mode: spelled.minor ? "minor" : "major")
        for index in result.sections.indices {
            result.sections[index].chords = result.sections[index].chords.map { step in (try? Chord.parse(step.symbol)).map { .init(symbol: moved($0, by: shift).symbol, beats: step.beats) } ?? step }
        }
        func movedLine(_ hook: HookPlan) -> HookPlan {
            var hook = hook
            hook.notes = hook.notes.split(separator: " ").map { item in
                var fields = item.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                guard let first = fields.first, let octave = first.last.flatMap({ Int(String($0)) }), let root = ChordPhotoTask.pitchClass(String(first.dropLast())) else { return String(item) }
                let pitch = octave * 12 + root + near
                fields[0] = ClaudeBacking.roots[((pitch % 12) + 12) % 12] + String(pitch >= 0 ? pitch / 12 : 0)
                return fields.joined(separator: ":")
            }.joined(separator: " ")
            return hook
        }
        result.hook = result.hook.map(movedLine); result.lines = result.lines?.map(movedLine)
        return (result, String(format: NSLocalizedString("The answer was in another key and was moved to %@.", comment: "AI repair"),
                               MusicalNotation.keyTonic(spelled.root, minor: spelled.minor) + " " + NSLocalizedString(spelled.minor ? "minor" : "major", comment: "Key mode")))
    }

    /// The plan of the composer that works without Claude with the chords the words write: each part plays its own progression, or the song's.
    /// A new part is as long as whole rounds of it. Without a key in the words the song is in the one the chords spell.
    static func applied(to plan: BackingPlan, brief: BackingBrief, project: Project) -> BackingPlan {
        let words = brief.words
        let planned = (root: ClaudeBacking.roots.firstIndex(of: plan.key.root) ?? project.keyRoot, minor: plan.key.mode == "minor")
        let spelled = SongFormBrief.spelledKey(words)
        let lines = lines(words, root: spelled?.root ?? planned.root, minor: spelled?.minor ?? planned.minor)
        guard !lines.isEmpty else { return plan }
        var plan = plan
        // The key: named, else what the chords spell; the musician's own pan or a kept key stays.
        var key = spelled ?? lines[0].minor.map { (planned.root, $0) } ?? ChordKeyFinder.key(of: lines.flatMap { $0.steps.map(\.chord) }, mode: ChordKeyFinder.mode(in: words)) ?? planned
        if brief.fitting(project).keepsKey { key = (project.keyRoot, project.minor) }
        let shift = (key.1 == planned.minor ? key.0 : key.1 ? key.0 + 3 : key.0 + 9) - planned.root
        plan.key = .init(root: ClaudeBacking.roots[key.0], mode: key.1 ? "minor" : "major")
        let general = lines.filter { $0.part == nil }
        func line(for kind: StyleHarmony.PartKind) -> Line? {
            if let own = lines.first(where: { $0.part == kind }) { return own }
            if !general.isEmpty { return kind == .chorus && general.count > 1 ? general[1] : kind == .bridge && general.count > 2 ? general[2] : general[0] }
            // Chords for one part only: the song's edges and its build play them too, the other parts keep the style's, in the same key.
            return kind == .intro || kind == .outro || lines.count > 1 ? lines.first { $0.part == .verse } ?? lines[0] : nil
        }
        var played: [Int: Int] = [:]
        plan.sections = plan.sections.map { section in
            var section = section
            let kind = StyleHarmony.kind(of: section.name)
            guard let line = line(for: kind), let number = lines.firstIndex(of: line) else {
                section.chords = section.chords.map { step in
                    guard shift % 12 != 0, let chord = try? Chord.parse(step.symbol) else { return step }
                    return .init(symbol: moved(chord, by: shift).symbol, beats: step.beats)
                }
                return section
            }
            let round = max(1, (line.beats + 3) / 4), edge = kind == .intro || kind == .outro
            if brief.form != .keep, !(edge && round > section.bars) {
                section.bars = min(16, round * max(1, Int((Double(section.bars) / Double(round)).rounded(edge ? .down : .toNearestOrAwayFromZero))))
            }
            // A progression longer than a part goes on in the next one; the ending plays its last bars.
            let start = kind == .outro && round > section.bars ? (round - section.bars) * 4 : edge ? 0 : played[number, default: 0] % (round * 4)
            if !edge { played[number, default: 0] += section.bars * 4 }
            section.chords = laid(line, rounds: round * 4, from: start, beats: section.bars * 4)
            return section
        }
        if brief.form == .free {
            // The song's limit: a part that comes again goes before the last one is lost.
            while plan.sections.reduce(0, { $0 + $1.bars }) > ClaudeBacking.maxBars, plan.sections.count > 2 {
                let kinds = plan.sections.map { StyleHarmony.kind(of: $0.name) }
                plan.sections.remove(at: kinds.indices.dropFirst().dropLast().last { kinds.prefix($0).contains(kinds[$0]) } ?? plan.sections.count - 2)
            }
        }
        return plan
    }

    /// The same for the whole song the app writes without Claude: a part keeps its role, its beat and its players.
    static func applied(to plan: WholeSongPlan, brief: WholeSongBrief) -> WholeSongPlan {
        var backing = BackingPlan(title: "", tempo: plan.tempo, key: plan.key, sections: plan.parts.map(WholeSongBuilder.backingPart), explanation: "")
        // Its number stands in the place of the beat: a part may go to keep the song in its limit.
        for index in backing.sections.indices { backing.sections[index].rhythm = String(index) }
        let written = applied(to: backing, brief: BackingBrief(style: brief.text, mood: "", keepKeyAndTempo: false, form: .free), project: Project(name: "", bars: 1))
        guard written != backing else { return plan }
        var plan = plan
        let parts = plan.parts
        plan.key = written.key
        plan.parts = written.sections.compactMap { section in
            guard let number = Int(section.rhythm), parts.indices.contains(number) else { return nil }
            var part = parts[number]
            part.bars = section.bars; part.chords = section.chords
            return part
        }
        return plan
    }

    private static func moved(_ chord: Chord, by shift: Int) -> Chord {
        var chord = chord
        let bass = chord.slashBass
        chord.root = ((chord.root + shift) % 12 + 12) % 12
        chord.slashBass = bass.map { (($0 + shift) % 12 + 12) % 12 }
        return chord
    }

    /// `beats` of the progression from `start`, round and round.
    private static func laid(_ line: Line, rounds: Int, from start: Int, beats: Int) -> [BackingPlan.ChordStep] {
        var whole = line.steps
        if rounds > line.beats, let last = whole.indices.last { whole[last].beats += rounds - line.beats }
        var result: [BackingPlan.ChordStep] = [], skip = start, left = beats, index = 0
        while left > 0 {
            var length = whole[index % whole.count].beats
            let symbol = whole[index % whole.count].chord.symbol
            index += 1
            if skip >= length { skip -= length; continue }
            length = min(left, length - skip); skip = 0; left -= length
            result.append(.init(symbol: symbol, beats: length))
        }
        return result
    }
}
