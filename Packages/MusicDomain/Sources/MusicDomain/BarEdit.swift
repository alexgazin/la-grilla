import Foundation

// MARK: - 57 · Mood words on chords

/// "Darker", "brighter", "more tension" on the chords of some bars. Darker borrows from the
/// parallel minor (IV→iv, vi→♭VI, V→v); brighter goes back (iv→IV, ♭VI→vi, v→V); tension puts
/// V7sus4→V7 in the last bar and a riser at the end of the part when the next part follows.
public enum MoodHarmony {
    public enum Mood: String, CaseIterable, Sendable { case darker, brighter, tension }

    public struct Change: Equatable, Sendable {
        public enum Kind: String, Equatable, Sendable { case chord, riser }
        public var kind: Kind
        /// Song bar from 1.
        public var bar: Int
        public var before: String
        public var after: String
    }

    static let toMinor: [Quality: Quality] = [.major: .minor, .seventh: .m7, .maj7: .m7, .sixth: .m6, .add9: .minorAdd9, .ninth: .m9, .maj9: .m9]
    static func toMajor(_ quality: Quality, dominant: Bool) -> Quality? {
        switch quality {
        case .minor: .major
        case .m7: dominant ? .seventh : .maj7
        case .m6: .sixth
        case .minorAdd9: .add9
        case .m9: dominant ? .ninth : .maj9
        default: nil
        }
    }

    /// The chord a mood turns `chord` into, or nil when it stays as it is.
    public static func mapped(_ chord: Chord, mood: Mood, keyRoot: Int, minor: Bool) -> Chord? {
        guard chord.customIntervals == nil else { return nil }
        let degree = ((chord.root - keyRoot) % 12 + 12) % 12
        var root = chord.root
        let quality: Quality?
        switch (mood, degree) {
        case (.darker, 5), (.darker, 7): quality = toMinor[chord.quality]
        case (.darker, 9) where !minor:
            quality = toMajor(chord.quality, dominant: false); root = (keyRoot + 8) % 12
        case (.brighter, 5): quality = toMajor(chord.quality, dominant: false)
        case (.brighter, 7): quality = toMajor(chord.quality, dominant: true)
        case (.brighter, 8) where !minor:
            quality = toMinor[chord.quality]; root = (keyRoot + 9) % 12
        default: return nil
        }
        guard let quality else { return nil }
        return rebuilt(chord, root: root, quality: quality)
    }

    /// The same chord with a new root and quality, keeping its octave and a slash bass that still fits.
    static func rebuilt(_ chord: Chord, root: Int, quality: Quality) -> Chord {
        var result = chord
        let shift = root - chord.root
        result.voicedNotes = nil
        result.root = root
        result.quality = quality
        if let bass = chord.slashBass {
            let moved = ((bass + shift) % 12 + 12) % 12
            let tones = Set(quality.intervals.map { (root + $0) % 12 })
            result.slashBass = tones.contains(moved) ? moved : nil
        }
        if result.inversion >= quality.intervals.count { result.inversion = 0 }
        if (try? result.validate()) == nil { result.rootBassPitch = nil }
        if (try? result.validate()) == nil { result = Chord(root: root, quality: quality) }
        return result
    }

    /// What a mood would change in these song bars (0-based, upper bound exclusive), before anything changes.
    public static func changes(_ mood: Mood, bars: Range<Int>, project: Project) -> [Change] {
        guard bars.lowerBound >= 0, !bars.isEmpty, bars.upperBound * barTicks <= project.length else { return [] }
        if mood == .tension {
            let bar = bars.upperBound - 1
            let before = Arrangement.harmony(project, section: Section(name: "Bar", start: bar * barTicks, length: barTicks)).map(\.chord.symbol)
            let dominant = (project.keyRoot + 7) % 12
            var result = [Change(kind: .chord, bar: bar + 1, before: before.isEmpty ? "—" : before.joined(separator: " "),
                                 after: Chord(root: dominant, quality: .sevenSus4).symbol + " " + Chord(root: dominant, quality: .seventh).symbol)]
            if let part = riserPart(bar: bar, project: project) { result.append(Change(kind: .riser, bar: bar + 1, before: part.name, after: "riser")) }
            return result
        }
        let span = Section(name: "Bars", start: bars.lowerBound * barTicks, length: bars.count * barTicks)
        return Arrangement.harmony(project, section: span).compactMap { event in
            guard let next = mapped(event.chord, mood: mood, keyRoot: project.keyRoot, minor: project.minor) else { return nil }
            return Change(kind: .chord, bar: (span.start + event.tick) / barTicks + 1, before: event.chord.symbol, after: next.symbol)
        }
    }

    /// One line per change for previews.
    public static func rows(_ changes: [Change]) -> [String] {
        changes.map { change in
            switch change.kind {
            case .chord: String(format: NSLocalizedString("Bar %d: %@ → %@", comment: "Bar edit change"), change.bar, change.before, change.after)
            case .riser: String(format: NSLocalizedString("End of %@: a riser into the next part", comment: "Bar edit change"), change.before)
            }
        }
    }

    /// The part a riser goes on: the part whose last bar is `bar`, when another part follows it.
    static func riserPart(bar: Int, project: Project) -> Section? {
        guard project.tracks.count > 1, project.tracks[1].locked != true,
              let index = project.sections.firstIndex(where: { ($0.start + $0.length) / barTicks - 1 == bar }),
              index + 1 < project.sections.count else { return nil }
        return project.sections[index]
    }

    /// Applies a mood to the chords of the bars (one edit; the caller records the Undo).
    @discardableResult
    public static func apply(_ mood: Mood, bars: Range<Int>, in project: inout Project) throws -> [Change] {
        guard let track = project.tracks.firstIndex(where: { $0.role == .harmony }) else { throw MusicError.invalidProject }
        guard project.tracks[track].locked != true else { throw BackingEditor.BackingError.harmonyLocked }
        guard bars.lowerBound >= 0, !bars.isEmpty, bars.upperBound * barTicks <= project.length else { throw MusicError.invalidProject }
        let found = changes(mood, bars: bars, project: project)
        guard !found.isEmpty else { throw SongEditError.notApplicable }
        if mood == .tension { try tension(bar: bars.upperBound - 1, track: track, in: &project) }
        else {
            let requested = bars.lowerBound * barTicks..<bars.upperBound * barTicks
            let range = SongEditor.isolationRange(project, track: track, requested: requested)
            let index = try SongEditor.isolate(&project, track: track, range: range)
            var pattern = project.patterns[index]
            let window = (requested.lowerBound - range.lowerBound)..<(requested.upperBound - range.lowerBound)
            let key = project.keyRoot, minor = project.minor
            let takesMood = { (chord: Chord) in mapped(chord, mood: mood, keyRoot: key, minor: minor) != nil }
            // A chord that sounds across the edge is split there, so bars outside keep their chord.
            pattern.chords = split(pattern.chords, at: window.lowerBound, when: takesMood)
            pattern.chords = split(pattern.chords, at: window.upperBound, when: takesMood)
            for i in pattern.chords.indices where window.contains(pattern.chords[i].tick) {
                if let next = mapped(pattern.chords[i].chord, mood: mood, keyRoot: project.keyRoot, minor: project.minor) { pattern.chords[i].chord = next }
            }
            pattern.chords.sort { $0.tick < $1.tick }
            project.patterns[index] = pattern
        }
        project.removeUnusedPatterns()
        try project.validate()
        return found
    }

    static func split(_ chords: [ChordEvent], at tick: Int, when changes: (Chord) -> Bool) -> [ChordEvent] {
        chords.flatMap { event -> [ChordEvent] in
            guard event.tick < tick, event.tick + event.duration > tick, changes(event.chord) else { return [event] }
            var first = event; first.duration = tick - event.tick
            let second = ChordEvent(tick: tick, duration: event.tick + event.duration - tick, chord: event.chord, velocity: event.velocity)
            return [first, second]
        }
    }

    /// V7sus4 for two beats, then V7, in `bar`; a riser at the end of its part when another part follows.
    static func tension(bar: Int, track: Int, in project: inout Project) throws {
        let start = bar * barTicks, end = start + barTicks
        let range = SongEditor.isolationRange(project, track: track, requested: start..<end)
        let index = try SongEditor.isolate(&project, track: track, range: range)
        var pattern = project.patterns[index]
        let lower = start - range.lowerBound, upper = end - range.lowerBound
        var kept: [ChordEvent] = []
        for event in pattern.chords {
            let eventEnd = event.tick + event.duration
            if eventEnd <= lower || event.tick >= upper { kept.append(event); continue }
            if event.tick < lower { var head = event; head.duration = lower - event.tick; kept.append(head) }
            if eventEnd > upper { kept.append(ChordEvent(tick: upper, duration: eventEnd - upper, chord: event.chord, velocity: event.velocity)) }
        }
        let dominant = (project.keyRoot + 7) % 12
        kept.append(ChordEvent(tick: lower, duration: barTicks / 2, chord: Chord(root: dominant, quality: .sevenSus4)))
        kept.append(ChordEvent(tick: lower + barTicks / 2, duration: barTicks / 2, chord: Chord(root: dominant, quality: .seventh)))
        pattern.chords = kept.sorted { $0.tick < $1.tick }
        project.patterns[index] = pattern
        if let part = riserPart(bar: bar, project: project), let i = project.sections.firstIndex(where: { $0.id == part.id }) {
            project.sections[i].transition = SongActionResolver.transition("riser")
        }
    }
}

// MARK: - 57 · Bar edits on this iPhone first

/// Edits of selected bars in words: the local parser (with mood words) first, Claude only when
/// the request is not something the parser can do.
public enum BarEditPlanner {
    public enum Local: Sendable {
        /// A candidate ready to preview (65: with what was left out or changed, one line each).
        case ready(project: Project, rows: [String], explanation: String, repairs: [String])
        /// The request fits several places; the musician picks one.
        case choose(SongEditPlan)
        /// Not something the parser can do (the reasons are English; the app localizes them).
        case needsClaude([String])
    }

    /// Song bars (0-based, inclusive) as a range inside the song.
    public static func scope(_ bars: ClosedRange<Int>, in project: Project) -> Range<Int> {
        let total = project.length / barTicks
        let lower = min(max(0, bars.lowerBound), max(0, total - 1))
        return lower..<min(total, max(lower + 1, bars.upperBound + 1))
    }

    /// 65 · The reason `needsClaude` gives when the words were read but nothing would sound different.
    public static let nothingChanges = "nothing would change in these bars"

    public static func local(_ text: String, project: Project, bars: ClosedRange<Int>) -> Local {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return .needsClaude([]) }
        let scope = scope(bars, in: project)
        // 65: instruments, a key's chords or a beat for these bars, or the drums left out, which the
        // parser's note edits don't do ("quiet ambient, no drums: handpan and bansuri flute").
        // A style's beat alone ("jazzier chords") stays the parser's or Claude's, as before.
        let additions = BarWords.additions(request, project: project, scope: scope)
        let silent = BarWords.leavesOutDrums(request)
        if silent || additions.contains(where: { $0.kind != "setRhythm" }) {
            return combined(request, additions: additions, silent: silent, project: project, scope: scope)
        }
        let plan = SongEditParser.plan(request, project: project, bars: scope)
        if plan.needsClarification && plan.problems.isEmpty { return .choose(plan) }
        guard plan.isApplicable else { return .needsClaude(plan.problems.map(\.fragment)) }
        return finish(plan, project: project)
    }

    /// Applies a parsed plan to a copy of the song (after a choice, or directly).
    public static func finish(_ plan: SongEditPlan, project: Project) -> Local {
        guard plan.isApplicable else { return .needsClaude(plan.problems.map(\.fragment)) }
        do {
            let candidate = try SongEditor.applyLogged(plan, to: project)
            // 65: a plan that changes nothing you can hear is no plan to apply.
            guard SongEditDiff.audible(before: project, after: candidate) else { return .needsClaude([nothingChanges]) }
            return .ready(project: candidate, rows: rows(plan, project: project), explanation: NSLocalizedString("Done on this iPhone from your words.", comment: "Bar edit"), repairs: [])
        } catch { return .needsClaude([error.localizedDescription]) }
    }

    static func rows(_ plan: SongEditPlan, project: Project) -> [String] {
        var rows: [String] = []
        for op in plan.operations {
            if op.kind.isMood {
                let mood: MoodHarmony.Mood = op.kind == .darker ? .darker : op.kind == .brighter ? .brighter : .tension
                rows += MoodHarmony.rows(MoodHarmony.changes(mood, bars: op.bars, project: project))
            } else { rows.append(op.summary(in: project)) }
        }
        return rows
    }

    /// 65 · The parser's note edits (read without the instrument words, so "bansuri" is no melody to
    /// remove), the drums left out of these bars, then the song actions the words add, limited to the
    /// selected bars like Claude's answer. Whatever does not fit is a repair line, not a refusal.
    static func combined(_ request: String, additions: [SongAction], silent: Bool, project: Project, scope: Range<Int>) -> Local {
        var plan = SongEditParser.plan(withoutInstruments(request), project: project, bars: scope)
        // Words the parser doesn't know ("quiet ambient") don't stop the edits it does know.
        if !plan.choices.isEmpty || plan.problems.contains(where: { $0.reason != .unsupported && $0.reason != .silent }) { plan.operations = [] }
        // "Make the melody a flute" chooses a sound; it writes no new hook.
        if additions.contains(where: \.isInstrument) { plan.operations.removeAll { $0.kind == .hook } }
        plan.problems = []; plan.choices = []
        if silent, let drums = project.tracks.first(where: { $0.role == .drums }), drums.locked != true, BarWords.hasDrums(project, scope),
           !plan.operations.contains(where: { $0.kind == .remove && $0.target.trackID == drums.id && $0.target.pads == nil }) {
            plan.operations.append(SongEditOperation(kind: .remove, target: SongEditTarget(trackID: drums.id), bars: scope))
        }
        var candidate = project, rows: [String] = [], repairs: [String] = []
        if !plan.operations.isEmpty, let edited = try? SongEditor.applyLogged(plan, to: project) {
            candidate = edited; rows = Self.rows(plan, project: project)
        }
        var explanation = NSLocalizedString("Done on this iPhone from your words.", comment: "Bar edit")
        if !additions.isEmpty {
            let input = BarEditTask.Input(project: candidate, bars: scope.lowerBound...(scope.upperBound - 1), text: request, language: "")
            do {
                let result = try BarEditTask.result(BarEditPlan(explanation: explanation, actions: additions), input: input)
                candidate = result.output.project; rows += result.output.rows; repairs = result.repairs
            } catch { repairs.append(error.localizedDescription) }
        }
        guard !rows.isEmpty, SongEditDiff.audible(before: project, after: candidate) else { return .needsClaude([nothingChanges]) }
        if let left = leftIn(request, before: project, after: candidate, scope: scope) { return .needsClaude([left]) }
        if !repairs.isEmpty { explanation = NSLocalizedString("Done on this iPhone from your words; what didn't fit is listed.", comment: "Bar edit") }
        return .ready(project: candidate, rows: rows, explanation: explanation, repairs: repairs)
    }

    /// 84 · "Take the violin out and add a flute", «исключи барабаны, добавь виолончель»: what the words leave out and these bars still play. The phone takes
    /// out the parts it knows by name; to do half of an edit and say nothing of the rest is worse than to leave it all to Claude.
    static func leftIn(_ text: String, before: Project, after: Project, scope: Range<Int>) -> String? {
        let words = InstrumentRequest.words(text), readings = InstrumentRequest.readings(words), noDrums = DrumWish.of(text).refused
        let refused = readings.filter { !$0.entry.isKit && RefusedWords.inEdit(words, at: $0.index) }
        guard noDrums || !refused.isEmpty else { return nil }
        // A crash the song adds by itself is no beat: what counts is whether these bars have fewer notes of it.
        func notes(_ project: Project, _ isIt: (Track) -> Bool) -> Int {
            let tracks = Set(project.tracks.indices.filter { isIt(project.tracks[$0]) })
            return tracks.isEmpty ? 0 : Compiler.notes(project, range: (scope.lowerBound * barTicks)..<(scope.upperBound * barTicks)).lazy.filter { tracks.contains($0.track) }.count
        }
        func stays(_ isIt: (Track) -> Bool) -> Bool { let left = notes(after, isIt); return left > 0 && left >= notes(before, isIt) }
        if noDrums, stays({ $0.role == .drums }) { return words.first(where: InstrumentRequest.isBeatWord) ?? "drums" }
        let wanted = Set(readings.map(\.entry.id)).subtracting(refused.map(\.entry.id))
        return refused.first { reading in
            let kin = InstrumentRequest.kin(reading, in: words).subtracting(wanted)
            return stays { $0.role != .drums && kin.contains($0.studioSound ?? "") }
        }.map { words[$0.index] }
    }

    /// The request with the instrument words it asks for blanked out, for the parser's note edits.
    static func withoutInstruments(_ text: String) -> String {
        var characters = Array(SongEditParser.normalize(text))
        let tokens = SongEditParser.tokens(text), words = tokens.map(\.text)
        var index = 0
        while index < tokens.count {
            let next = index + 1 < tokens.count ? tokens[index + 1].text : ""
            guard !SongEditParser.isDrumPart(words, at: index), let match = InstrumentWords.match(words[index], next: next),
                  !RefusedWords.inEdit(words, at: index) else { index += 1; continue }
            for token in tokens[index..<min(tokens.count, index + match.length)] {
                for offset in token.offset..<min(characters.count, token.offset + token.length) { characters[offset] = " " }
            }
            index += match.length
        }
        return String(characters)
    }
}

// MARK: - 57 · Song actions limited to selected bars

/// Applies song actions only where they stay inside the selected bars (plus the boundary at
/// their end for transitions); the rest is listed as repairs.
public enum BarScope {
    /// Chord slots from "Dm 4, Bb 4"; unknown symbols are reported.
    static func slots(_ value: String, project: Project, repairs: inout [String]) -> [BackingEditor.ChordSlot] {
        value.split(separator: ",").compactMap { item -> BackingEditor.ChordSlot? in
            let parts = item.split(separator: " ").map(String.init).filter { !$0.isEmpty }
            guard let symbol = parts.first else { return nil }
            guard let chord = try? Chord.parse(symbol) else {
                repairs.append(String(format: NSLocalizedString("The chord %@ was not understood and was left out.", comment: "AI repair"), symbol))
                return nil
            }
            let beats = parts.count > 1 ? Int(parts[1]) ?? 4 : 4
            // A chosen scale keeps chords inside it; otherwise borrowed colours are welcome.
            return BackingEditor.ChordSlot(project.scale != nil ? ScaleChords.nearest(chord, in: project) : chord, beats: min(64, max(1, beats)))
        }
    }

    /// Writes chords over song bars (0-based, upper exclusive), repeating them to fill the bars.
    static func writeChords(_ slots: [BackingEditor.ChordSlot], bars: Range<Int>, in project: inout Project) throws {
        guard let track = project.tracks.firstIndex(where: { $0.role == .harmony }) else { throw MusicError.invalidProject }
        guard project.tracks[track].locked != true else { throw BackingEditor.BackingError.harmonyLocked }
        guard !slots.isEmpty else { throw BackingEditor.BackingError.noChords }
        let requested = bars.lowerBound * barTicks..<bars.upperBound * barTicks
        let range = SongEditor.isolationRange(project, track: track, requested: requested)
        let index = try SongEditor.isolate(&project, track: track, range: range)
        var pattern = project.patterns[index]
        let lower = requested.lowerBound - range.lowerBound, upper = requested.upperBound - range.lowerBound
        var kept: [ChordEvent] = []
        for event in pattern.chords {
            let end = event.tick + event.duration
            if end <= lower || event.tick >= upper { kept.append(event); continue }
            if event.tick < lower { var head = event; head.duration = lower - event.tick; kept.append(head) }
            if end > upper { kept.append(ChordEvent(tick: upper, duration: end - upper, chord: event.chord, velocity: event.velocity)) }
        }
        var tick = lower, i = 0
        while tick < upper && i < 256 {
            let slot = slots[i % slots.count]
            let duration = min(slot.beats * (barTicks / 4), upper - tick)
            kept.append(ChordEvent(tick: tick, duration: duration, chord: slot.chord))
            tick += duration; i += 1
        }
        pattern.chords = kept.sorted { $0.tick < $1.tick }
        project.patterns[index] = pattern
        project.removeUnusedPatterns()
        try project.validate()
    }

    static func partBars(_ section: Section) -> Range<Int> { (section.start / barTicks)..<((section.start + section.length) / barTicks) }

    /// Applies one action inside `scope` (song bars, 0-based); throws a repair line when it can't.
    static func apply(_ action: SongAction, scope: Range<Int>, to project: inout Project) throws {
        let part = project.sections.indices.contains(action.part - 1) ? project.sections[action.part - 1] : nil
        func refuse(_ key: String) -> Error { BarScopeRefusal(text: String(format: NSLocalizedString(key, comment: "AI repair"), action.describe(in: project))) }
        switch action.kind {
        case "setChords":
            var bars = scope
            if let part {
                let span = partBars(part)
                bars = max(bars.lowerBound, span.lowerBound)..<min(bars.upperBound, span.upperBound)
            }
            if action.fromBar >= 1, action.toBar >= action.fromBar {
                bars = max(bars.lowerBound, action.fromBar - 1)..<min(bars.upperBound, action.toBar)
            }
            guard !bars.isEmpty else { throw refuse("Outside the selected bars, left out: %@") }
            var repairs: [String] = []
            let slots = slots(action.value, project: project, repairs: &repairs)
            guard !slots.isEmpty else { throw BarScopeRefusal(text: repairs.first ?? NSLocalizedString("A chord change had no chords and was left out.", comment: "AI repair")) }
            try writeChords(slots, bars: bars, in: &project)
            if !repairs.isEmpty { throw BarScopeRefusal(text: repairs.joined(separator: " "), applied: true) }
        case "setRhythm":
            guard let preset = BeatPreset.preset(action.value) else { throw refuse("Unknown beat, left out: %@") }
            let sections = part.map { [$0] } ?? project.sections.filter { partBars($0).overlaps(scope) }
            // 65: a beat for some bars keeps the drum track's kit; putting the beat's recorded kit on
            // the track would refit the beats of every other bar and change bars outside the selection.
            let wish: RecordedKits.Wish? = scope.lowerBound == 0 && scope.upperBound * barTicks >= project.length ? nil : .machine(nil)
            var placed = false
            for section in sections {
                let span = partBars(section)
                let lower = max(span.lowerBound, scope.lowerBound), upper = min(span.upperBound, scope.upperBound)
                guard lower < upper else { continue }
                guard !BackingEditor.hasHandMadeDrums(project, sectionID: section.id) else { throw refuse("Your own drums were kept: %@") }
                try BackingEditor.placeRhythm(preset, at: .init(sectionID: section.id, bars: (lower - span.lowerBound)..<(upper - span.lowerBound)), in: &project, wish: wish)
                placed = true
            }
            guard placed else { throw refuse("Outside the selected bars, left out: %@") }
        case "setEnergy", "setTexture", "setBass":
            guard let part else { throw refuse("Outside the selected bars, left out: %@") }
            let span = partBars(part)
            guard span.lowerBound >= scope.lowerBound, span.upperBound <= scope.upperBound else { throw refuse("This changes a whole part; select all of it first: %@") }
            try SongActionResolver.apply(action, to: &project)
        case "addTransition", "removeTransition":
            guard let part else { throw refuse("Outside the selected bars, left out: %@") }
            guard scope.contains(partBars(part).upperBound - 1) else { throw refuse("Outside the selected bars, left out: %@") }
            try SongActionResolver.apply(action, to: &project)
        case "repeatBars":
            guard action.fromBar >= 1, action.toBar >= action.fromBar, scope.contains(action.fromBar - 1), scope.contains(action.toBar - 1) else { throw refuse("Outside the selected bars, left out: %@") }
            try SongActionResolver.apply(action, to: &project)
        case "setInstrument", "setKit":
            // 59: an instrument is a whole track's sound; no note moves, inside or outside the bars.
            // 65: a melody track added for it ("melody N") plays only in the selected bars.
            try SongActionResolver.apply(action, to: &project, only: scope.lowerBound...(scope.upperBound - 1))
        default:
            throw refuse("Not a change to the selected bars, left out: %@")
        }
    }

    /// Bars outside the selection must sound as before (the bass follows the chords, so it is not compared).
    static func verify(before original: Project, after: Project, scope: Range<Int>) -> Bool {
        // 65: a kit is the whole drum track's sound (59). The hits the song adds as it plays (a
        // transition's fill and crash, a dense part's crash) move to the pads the new kit has
        // (`RecordedKits.padMap`), so they are compared as the new kit plays them; written hits are not.
        var before = original
        if let drums = before.tracks.firstIndex(where: { $0.role == .drums }), let kit = after.tracks.firstIndex(where: { $0.role == .drums }) {
            before.tracks[drums].studioSound = after.tracks[kit].studioSound
            before.tracks[drums].studioKitOwnPads = after.tracks[kit].studioKitOwnPads
        }
        let bassBefore = before.tracks.firstIndex { $0.role == .bass }, bassAfter = after.tracks.firstIndex { $0.role == .bass }
        // 65: the crash a transition lands on is the pad the kit plays it on (a cajón has no crash).
        let crashes: Set<Int> = [9, after.tracks.first { $0.role == .drums }.map { RecordedKits.padMap(for: $0)[9] } ?? 9]
        func keys(_ project: Project, _ range: Range<Int>, bass: Int?, skipCrashAtStart: Bool) -> [String] {
            guard !range.isEmpty, range.upperBound <= project.length else { return [] }
            return Compiler.written(project, range: range).filter { $0.track != bass && !(skipCrashAtStart && $0.tick == 0 && crashes.contains($0.pad)) }
                .map { "\($0.tick)|\($0.duration)|\($0.pitch)|\($0.velocity)|\($0.track)|\($0.pad)" }
        }
        let head = 0..<(scope.lowerBound * barTicks)
        guard keys(before, head, bass: bassBefore, skipCrashAtStart: false) == keys(after, head, bass: bassAfter, skipCrashAtStart: false) else { return false }
        guard before.length == after.length else { return true }
        let tail = (scope.upperBound * barTicks)..<before.length
        return keys(before, tail, bass: bassBefore, skipCrashAtStart: true) == keys(after, tail, bass: bassAfter, skipCrashAtStart: true)
    }
}

struct BarScopeRefusal: Error {
    var text: String
    /// The action was applied with corrections (the text lists them).
    var applied = false
}

// MARK: - 57 · Bar edits with Claude

public struct BarEditPlan: Codable, Equatable, Sendable {
    public var explanation: String
    public var actions: [SongAction]
    public init(explanation: String, actions: [SongAction]) { self.explanation = explanation; self.actions = actions }
}

public struct BarEditResult: Sendable {
    public var project: Project
    public var actions: [SongAction]
    /// What changes, one line each.
    public var rows: [String]
}

/// Words that map to song actions without Claude (the bar edit's offline plan).
public enum BarWords {
    public static func plan(_ text: String, project: Project, bars: ClosedRange<Int>) -> BarEditPlan? {
        let scope = BarEditPlanner.scope(bars, in: project)
        let words = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        func has(_ stems: [String]) -> Bool { stems.contains { words.contains($0) } }
        let parts = project.sections.enumerated().filter { BarScope.partBars($0.element).overlaps(scope) }
        let whole = parts.filter { BarScope.partBars($0.element).lowerBound >= scope.lowerBound && BarScope.partBars($0.element).upperBound <= scope.upperBound }
        let ending = project.sections.enumerated().first { scope.contains(BarScope.partBars($0.element).upperBound - 1) }
        var actions: [SongAction] = []
        func perWhole(_ kind: String, _ value: String) { for (index, _) in whole { actions.append(SongAction(kind: kind, part: index + 1, value: value)) } }
        if has(["denser", "busier", "fuller", "плотн", "гуще", "насыщ"]) { perWhole("setEnergy", "dense") }
        else if has(["calmer", "quieter", "softer", "sparser", "спокойн", "тише", "мягче", "реже"]) { perWhole("setEnergy", "calm") }
        if has(["arpeggio", "арпедж"]) { perWhole("setTexture", "arpeggio") }
        else if has(["pulse", "пульс"]) { perWhole("setTexture", "pulse") }
        else if has(["offbeat", "reggae", "офбит", "регги"]) { perWhole("setTexture", "offbeat") }
        else if has(["strum", "бой"]) { perWhole("setTexture", "strum") }
        else if has(["pad", "пэд"]) { perWhole("setTexture", "pad") }
        if has(["walking", "шагающ"]) { perWhole("setBass", "walking") }
        else if has(["octave", "октав"]) { perWhole("setBass", "octaves") }
        if let index = ending?.offset {
            if has(["riser", "подъем", "подъём"]) { actions.append(SongAction(kind: "addTransition", part: index + 1, value: "riser")) }
            else if has(["stop", "стоп", "брейк", "break"]) { actions.append(SongAction(kind: "addTransition", part: index + 1, value: "stop")) }
            else if has(["toms", "томы"]) { actions.append(SongAction(kind: "addTransition", part: index + 1, value: "toms")) }
            else if has(["fill", "сбивк"]) { actions.append(SongAction(kind: "addTransition", part: index + 1, value: "fill-crash")) }
        }
        actions += additions(text, project: project, scope: scope)
        guard !actions.isEmpty else { return nil }
        return BarEditPlan(explanation: NSLocalizedString("Made on this iPhone from the words it knows.", comment: "Bar edit"), actions: actions)
    }

    /// What the words add to the selected bars beyond the parser's note edits: a key's chords, a beat,
    /// the instruments they name, and no drum fill at the end of a part when they leave the drums out.
    static func additions(_ text: String, project: Project, scope: Range<Int>) -> [SongAction] {
        let parts = project.sections.enumerated().filter { BarScope.partBars($0.element).overlaps(scope) }
        let wholeSong = scope.lowerBound == 0 && scope.upperBound * barTicks >= project.length
        var actions: [SongAction] = []
        // 65: «в до миноре» for some bars is their chords in C minor (i–VI–III–VII; major I–vi–IV–V);
        // the song keeps its key, and a song already in that key keeps its chords (the whole song's key is a command).
        if !wholeSong, let key = SongEditParser.namedKey(SongEditParser.tokens(text).map(\.text)), key.root != project.keyRoot || key.minor != project.minor {
            let chords = SongFormBrief.diatonic(keyRoot: key.root, minor: key.minor)
            let value = (key.minor ? [0, 5, 2, 6] : [0, 5, 3, 4]).map { ClaudeBacking.symbol(chords[$0]) + " 4" }.joined(separator: ", ")
            actions.append(SongAction(kind: "setChords", fromBar: scope.lowerBound + 1, toBar: scope.upperBound, value: value))
        }
        // 61: a style brings its beat, but naming only melodic instruments ("handpan and bansuri flute") does not.
        // 65: a beat named among the instruments («саксофон, бит, контрабас») plays where these bars have no drums.
        // 84: «бубен тише» and "make the tombak louder, add a flute" name a drum of the song: no beat comes with them.
        let sounds = SongEditParser.instrumentActions(text, project: project, newTracks: !wholeSong)
        let isPart = InstrumentRequest.instruments(in: text).contains { HandDrums.isHand($0.id) } && !sounds.contains { $0.kind == "setKit" }
        if !isPart, InstrumentRequest.wantsRhythm(text), !leavesOutDrums(text), let first = parts.first {
            let listed = asksForBeat(text) && !InstrumentRequest.instruments(in: text).isEmpty
            let genre = RulesBackingComposer.genre(for: text) ?? (listed && !hasDrums(project, scope) ? .lofi : nil)
            if let genre, let preset = RulesBackingComposer.rhythm(for: genre, bpm: project.bpm, kit: HandDrums.kit(of: project)) {
                actions.append(SongAction(kind: "setRhythm", part: first.offset + 1, fromBar: scope.lowerBound + 1, toBar: scope.upperBound, value: preset.id))
            }
        }
        // 59: "chorus strings and brass" chooses the tracks' instruments. 65: in part of the song a
        // named instrument gets a new track that plays only in these bars.
        actions += sounds
        // 65: "no drums", «без ударных», "ambient": the fill a part ends with is drums too.
        if leavesOutDrums(text) {
            for (index, section) in parts where section.transition != nil && scope.contains(BarScope.partBars(section).upperBound - 1) {
                actions.append(SongAction(kind: "removeTransition", part: index + 1))
            }
        }
        return actions
    }

    /// 65 · Whether the words leave the drums out of these bars: "no drums", «без ударных», «без бита»,
    /// or an ambient piece that asks for no beat («тихий эмбиент»).
    static func leavesOutDrums(_ text: String) -> Bool {
        let words = InstrumentRequest.words(text)
        let consumed = Set(InstrumentRequest.readings(words).flatMap { $0.index..<($0.index + $0.length) })
        // 84: "no loud drums" and "no kick" leave the beat in (`DrumWish`).
        let wish = DrumWish.of(text), leaves = wish.refused || !wish.silent.isEmpty
        for (index, word) in words.enumerated() where leaves && !consumed.contains(index) && InstrumentRequest.isBeatWord(word) {
            if RefusedWords.inEdit(words, at: index, verbs: false) { return true }
        }
        let ambient = words.contains { ["эмбиент", "эмбиэнт", "амбиент", "эмбиента", "эмбиенте", "ambient"].contains($0) }
        return ambient && !asksForBeat(text)
    }

    /// Whether the words ask for drums or a beat (a word for them that no negation leaves out).
    static func asksForBeat(_ text: String) -> Bool {
        let words = InstrumentRequest.words(text)
        let consumed = Set(InstrumentRequest.readings(words).flatMap { $0.index..<($0.index + $0.length) })
        return words.enumerated().contains { index, word in
            !consumed.contains(index) && InstrumentRequest.isBeatWord(word) && !RefusedWords.inEdit(words, at: index, verbs: false)
        }
    }

    /// Whether the drum track plays in these bars.
    static func hasDrums(_ project: Project, _ scope: Range<Int>) -> Bool {
        guard let drums = project.tracks.firstIndex(where: { $0.role == .drums }) else { return false }
        return Compiler.notes(project, range: (scope.lowerBound * barTicks)..<(scope.upperBound * barTicks)).contains { $0.track == drums }
    }
}

public enum BarEditTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        /// Song bars (0-based, inclusive): the Grid's selection.
        public var bars: ClosedRange<Int>
        public var text: String
        public var language: String
        /// The musician's usual choices (style memory), when allowed.
        public var style: String?
        public var variation: Int
        public init(project: Project, bars: ClosedRange<Int>, text: String, language: String, style: String? = nil, variation: Int = 0) {
            self.project = project; self.bars = bars; self.text = text; self.language = language; self.style = style; self.variation = variation
        }
    }
    public typealias Plan = BarEditPlan
    public typealias Output = BarEditResult

    public static let profile = ClaudeTaskProfile(id: "bar-edit", tier: .heavy, maxTokens: 3000, scopes: [.music])

    public static let instructions = """
    TASK: CHANGE THE SELECTED BARS
    The musician selected some bars and says in words what should change there. Answer with song actions that \
    change only those bars.
    - setChords: value "Dm 4, Bb 4" (beats); fromBar..toBar are the song bars it covers (inside the selection). \
    The chords repeat to fill those bars.
    - setRhythm: a beat for the selected bars of that part (fromBar..toBar).
    - setEnergy, setTexture, setBass change a whole part: use them only for a part that lies completely inside the selection.
    - addTransition, removeTransition: only for a part whose last bar is selected.
    - repeatBars: only bars inside the selection.
    - setInstrument, setKit: only when the musician names instruments ("strings and brass", "brushes"), ids from \
    INSTRUMENTS only. On a track the song has, they change that track's sound in the whole song.
    - To add an instrument only in the selected bars (the usual wish: "just these bars"), give it the new melody \
    track named under Tracks ("melody N <id>"); it plays a part in the selected bars alone. One instrument per track.
    - A key for these bars ("in C minor"): setChords in that key for the selected bars; never setScale.
    - Never change tempo, scale, mix or other parts. Keep chords in the key or scale unless asked otherwise.
    - Use as few actions as the request needs.
    - explanation: one short sentence on what you changed and why.
    """

    public static var schema: JSONValue {
        Schema.object(["explanation": Schema.string("One short sentence in the musician's language"), "actions": Schema.array(SongAction.schema)])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let scope = BarEditPlanner.scope(input.bars, in: input.project)
        var lines = [ClaudePipeline.header(task: "change the selected bars", language: input.language, variation: input.variation)]
        lines.append("Selected bars: \(scope.lowerBound + 1)–\(scope.upperBound) (song bars).")
        for (index, section) in input.project.sections.enumerated() {
            let span = BarScope.partBars(section)
            guard span.overlaps(scope) else { continue }
            let whole = span.lowerBound >= scope.lowerBound && span.upperBound <= scope.upperBound
            lines.append("Part \(index + 1) bars \(span.lowerBound + 1)–\(span.upperBound): \(whole ? "completely selected" : "partly selected")\(scope.contains(span.upperBound - 1) ? "; its last bar is selected" : "").")
        }
        // 65: the tracks by their action ids, and the id a new instrument for these bars takes.
        var tracks = "Tracks: " + input.project.tracks.indices.map { SongDigest.trackTitle(input.project, index: $0) }.joined(separator: ", ")
        let melodies = input.project.tracks.filter { $0.role == .melody }.count
        tracks += input.project.tracks.count < 8 ? "; new melody track: melody \(melodies + 1) (then melody \(melodies + 2)…)." : "; no room for a new track."
        lines.append(tracks)
        lines.append("Request: " + MusicianWords.sent(input.text))
        lines.append("Song:\n" + SongDigest.text(input.project, focus: .bars(scope.lowerBound...(scope.upperBound - 1)), detail: [.harmony, .backing]))
        if let style = input.style, !style.isEmpty { lines.append("Musician usually: " + style) }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> BarEditPlan? {
        guard let plan = BarWords.plan(input.text, project: input.project, bars: input.bars) else { return nil }
        // 84: nor half of an edit here (`leftIn`).
        guard let made = try? result(plan, input: input) else { return plan }
        return BarEditPlanner.leftIn(input.text, before: input.project, after: made.output.project, scope: BarEditPlanner.scope(input.bars, in: input.project)) == nil ? plan : nil
    }

    public static func fixturePlan(_ input: Input) -> BarEditPlan {
        let scope = BarEditPlanner.scope(input.bars, in: input.project)
        let chords = SongFormBrief.diatonic(keyRoot: input.project.keyRoot, minor: input.project.minor)
        // vi IV I V: different from the demo song's I vi IV V, so a test can hear and see the change (59).
        let value = [5, 3, 0, 4].map { ClaudeBacking.symbol(chords[$0]) + " 4" }.joined(separator: ", ")
        var actions = [SongAction(kind: "setChords", fromBar: scope.lowerBound + 1, toBar: scope.upperBound, value: value)]
        if let ending = input.project.sections.firstIndex(where: { scope.contains(BarScope.partBars($0).upperBound - 1) }), ending + 1 < input.project.sections.count {
            actions.append(SongAction(kind: "addTransition", part: ending + 1, value: "fill-crash"))
        }
        return BarEditPlan(explanation: "Fixture: new chords in the selected bars and a fill into the next part.", actions: actions)
    }

    public static func result(_ plan: BarEditPlan, input: Input) throws -> ClaudeTaskResult<BarEditResult> {
        try input.project.validate()
        let scope = BarEditPlanner.scope(input.bars, in: input.project)
        var candidate = input.project, repairs: [String] = [], applied: [SongAction] = [], rows: [String] = [], outside = 0
        let wholeSong = scope.lowerBound == 0 && scope.upperBound * barTicks >= input.project.length
        if plan.actions.count > 12 { repairs.append(NSLocalizedString("Only the first 12 changes were used.", comment: "AI repair")) }
        for action in plan.actions.prefix(12) {
            var attempt = candidate, note: String?
            do {
                try BarScope.apply(action, scope: scope, to: &attempt)
            } catch let refusal as BarScopeRefusal {
                guard refusal.applied else { repairs.append(refusal.text); continue }
                note = refusal.text
            } catch {
                repairs.append(String(format: NSLocalizedString("Skipped: %@", comment: "AI repair"), action.describe(in: candidate)))
                continue
            }
            // 65: each action is checked on its own, so one that changes bars outside the selection is
            // left out with a line saying so and the rest still applies (before, the whole plan was refused).
            let repeats = action.kind == "repeatBars" || applied.contains { $0.kind == "repeatBars" }
            guard repeats || BarScope.verify(before: input.project, after: attempt, scope: scope) else {
                outside += 1
                repairs.append(String(format: NSLocalizedString("Changed bars outside the selection, left out: %@", comment: "AI repair"), action.describe(in: candidate)))
                continue
            }
            if let note { repairs.append(note) }
            // 65: a sound chosen for a track the song has is heard in every bar of it; a new melody track is not.
            if action.isInstrument, !wholeSong, SongActionResolver.newMelody(action.instrumentValue?.track ?? "", in: candidate) == nil {
                repairs.append(String(format: NSLocalizedString("%@: the track's sound changes in the whole song.", comment: "AI repair"), action.describe(in: candidate)))
            }
            // 65: each row is read in the song as it stands before its action, so a second new track is "Melody 2".
            rows.append(action.describe(in: candidate)); candidate = attempt; applied.append(action)
        }
        guard !applied.isEmpty else {
            throw ClaudeComposerError.invalidAnswer(outside > 0 ? NSLocalizedString("the answer changed bars outside the selection", comment: "AI composer")
                                                                : NSLocalizedString("no change fits the selected bars", comment: "AI composer"))
        }
        candidate.removeUnusedPatterns()
        try candidate.validate()
        // 61: an instrument the library plays with a stand-in says so.
        if applied.contains(where: \.isInstrument) {
            for note in InstrumentRequest.standInNotes(in: input.text, project: candidate) where !repairs.contains(note) { repairs.append(note) }
        }
        let explanation = String(plan.explanation.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        return ClaudeTaskResult(output: BarEditResult(project: candidate, actions: applied, rows: rows), explanation: explanation, repairs: repairs, baseRevision: input.project.revision)
    }
}
