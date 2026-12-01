import Foundation

// MARK: - 57 · Harmony teacher

/// Five levels over the course's lessons; each check uses one lesson's exercise (or a teacher's
/// assignment) on the musician's own song.
public struct TeacherLevel: Identifiable, Equatable, Sendable {
    public let number: Int
    /// English; the app localizes it.
    public let title: String
    public let lessonIDs: [String]
    public var id: Int { number }
    public var lessons: [Lesson] { lessonIDs.compactMap(HarmonyCourse.lesson) }

    public static let all: [TeacherLevel] = [
        TeacherLevel(number: 1, title: "First chords", lessonIDs: ["degrees", "functions"]),
        TeacherLevel(number: 2, title: "Common progressions", lessonIDs: ["pop-four", "circle"]),
        TeacherLevel(number: 3, title: "Minor keys and endings", lessonIDs: ["minor-key", "cadences"]),
        TeacherLevel(number: 4, title: "Colour", lessonIDs: ["two-five-one", "borrowed"]),
        TeacherLevel(number: 5, title: "Beyond the key", lessonIDs: ["secondary-dominant", "inversions"]),
    ]
    public static func level(_ number: Int) -> TeacherLevel { all[min(all.count - 1, max(0, number - 1))] }

    /// The lesson that suits the song: the first one in the song's mode (major or minor).
    public func lesson(for project: Project) -> Lesson? { lessons.first { $0.minor == project.minor } ?? lessons.first }

    /// The course lesson after `lesson`, for "next step".
    public static func lesson(after lesson: Lesson) -> Lesson? {
        guard let index = HarmonyCourse.lessons.firstIndex(where: { $0.id == lesson.id }), index + 1 < HarmonyCourse.lessons.count else { return nil }
        return HarmonyCourse.lessons[index + 1]
    }
}

public enum TeacherVerdict: String, Codable, CaseIterable, Sendable {
    case passed, almost, notYet
    /// English; the app localizes it.
    public var title: String { switch self { case .passed: "Passed"; case .almost: "Almost"; case .notYet: "Not yet" } }
}

/// The exercise rules checked on the song, with how close each failed rule came.
public enum TeacherCheck {
    public struct Placed: Equatable, Sendable {
        public var chord: Chord
        /// Song bar from 1.
        public var bar: Int
    }
    public struct Outcome: Equatable, Sendable {
        public var rule: ExerciseRule
        public var met: Bool
        /// 0…1: how much of the rule is in place (1 when met).
        public var closeness: Double
        /// Chords that would meet the rule if changed: (index in playing order, wanted degree).
        public var misses: [(index: Int, wanted: Degree)]
        public static func == (a: Outcome, b: Outcome) -> Bool { a.rule == b.rule && a.met == b.met && a.closeness == b.closeness && a.misses.map(\.index) == b.misses.map(\.index) }
    }

    /// The song's chords in playing order with their bars (as `HarmonyCourse.chords`).
    public static func placed(_ project: Project) -> [Placed] {
        Arrangement.harmony(project, section: Section(name: "Song", start: 0, length: max(barTicks, project.length)))
            .sorted { $0.tick < $1.tick }.map { Placed(chord: $0.chord, bar: $0.tick / barTicks + 1) }
    }

    /// A chord's place in the key as a Roman numeral ("IV", "ii7", "♭VI"), or "?" outside it.
    public static func roman(_ chord: Chord, keyRoot: Int) -> String {
        let kinds: [Degree.Kind] = [.dominant, .major7, .minor7, .diminished, .minor, .major]
        let offset = chord.root - keyRoot
        guard let kind = kinds.first(where: { Degree(offset, $0).matches(chord, keyRoot: keyRoot) }) else { return "?" }
        return Degree(offset, kind).roman
    }

    public static func evaluate(_ project: Project, rules: [ExerciseRule]) -> (outcomes: [Outcome], verdict: TeacherVerdict) {
        let chords = placed(project).map(\.chord)
        let outcomes = rules.map { outcome($0, chords: chords, project: project) }
        let met = outcomes.filter(\.met).count
        let credit = outcomes.reduce(0.0) { $0 + ($1.met ? 1 : $1.closeness) }
        let verdict: TeacherVerdict = met == outcomes.count && !outcomes.isEmpty ? .passed : credit / Double(max(1, outcomes.count)) >= 0.5 ? .almost : .notYet
        return (outcomes, verdict)
    }

    static func outcome(_ rule: ExerciseRule, chords: [Chord], project: Project) -> Outcome {
        let key = project.keyRoot
        if rule.isMet(by: project) { return Outcome(rule: rule, met: true, closeness: 1, misses: []) }
        switch rule {
        case .progression(let degrees):
            let (start, matched) = bestWindow(degrees.count, count: chords.count) { offset, index in degrees[offset].matches(chords[index], keyRoot: key) }
            let misses = degrees.indices.compactMap { offset -> (index: Int, wanted: Degree)? in
                let index = start + offset
                return index < chords.count && !degrees[offset].matches(chords[index], keyRoot: key) ? (index, degrees[offset]) : nil
            }
            return Outcome(rule: rule, met: false, closeness: Double(matched) / Double(max(1, degrees.count)), misses: misses)
        case .ends(let degrees):
            let start = max(0, chords.count - degrees.count)
            let shift = max(0, degrees.count - chords.count)
            var matched = 0
            var misses: [(index: Int, wanted: Degree)] = []
            for (offset, degree) in degrees.enumerated() where offset >= shift {
                let index = start + offset - shift
                if degree.matches(chords[index], keyRoot: key) { matched += 1 } else { misses.append((index, degree)) }
            }
            return Outcome(rule: rule, met: false, closeness: Double(matched) / Double(max(1, degrees.count)), misses: misses)
        case .functions(let wanted):
            let functions = chords.map { ChordFunction.of($0, keyRoot: key, minor: project.minor) }
            let (_, matched) = bestWindow(wanted.count, count: functions.count) { offset, index in functions[index] == wanted[offset] }
            return Outcome(rule: rule, met: false, closeness: Double(matched) / Double(max(1, wanted.count)), misses: [])
        case .chords(let count):
            return Outcome(rule: rule, met: false, closeness: Double(chords.count) / Double(max(1, count)), misses: [])
        case .contains, .inversion:
            return Outcome(rule: rule, met: false, closeness: 0, misses: [])
        }
    }

    /// The window of `length` chords with the most matches (aligned at the start when the song is shorter).
    static func bestWindow(_ length: Int, count: Int, matches: (Int, Int) -> Bool) -> (start: Int, matched: Int) {
        guard length > 0, count > 0 else { return (0, 0) }
        var best = (start: 0, matched: -1)
        for start in 0...max(0, count - length) {
            let matched = (0..<length).filter { start + $0 < count && matches($0, start + $0) }.count
            if matched > best.matched { best = (start, matched) }
        }
        return (best.start, max(0, best.matched))
    }
}

/// What the teacher says: verdict (decided by the rules check), praise, notes per bar, a next
/// step and up to three song actions to try (each checked against the song).
public struct TeacherReport: Sendable {
    public struct Note: Equatable, Sendable {
        /// Song bar from 1.
        public var bar: Int
        /// The part that holds the bar (0-based).
        public var part: Int
        public var text: String
    }
    public struct Hint: Sendable {
        public var action: SongAction
        public var title: String
        /// The song with this action applied, to listen to.
        public var candidate: Project
    }
    public struct Check: Equatable, Sendable {
        public var title: String
        public var met: Bool
    }
    public var verdict: TeacherVerdict
    /// What the answer said, before the rules check.
    public var answered: TeacherVerdict?
    public var praise: String
    public var feedback: [Note]
    public var nextStep: String
    public var hints: [Hint]
    public var checks: [Check]
}

/// Claude's answer for the teacher.
public struct TeacherPlan: Codable, Equatable, Sendable {
    public struct Feedback: Codable, Equatable, Sendable { public var bar: Int; public var text: String }
    public var verdict: String
    public var praise: String
    public var feedback: [Feedback]
    public var nextStep: String
    public var hint: [SongAction]
}

public enum TeacherTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        /// The lesson title (English, localized by the app) or the assignment's own title.
        public var title: String
        /// 1–5, or 0 for a teacher's assignment.
        public var level: Int
        public var rules: [ExerciseRule]
        public var nextLesson: String?
        public var language: String
        public var styleMemory: String?
        public var variation: Int

        public init(project: Project, lesson: Lesson, level: TeacherLevel, language: String, styleMemory: String? = nil, variation: Int = 0) {
            self.project = project; title = lesson.title; self.level = level.number; rules = lesson.rules
            nextLesson = TeacherLevel.lesson(after: lesson)?.title; self.language = language; self.styleMemory = styleMemory; self.variation = variation
        }
        public init(project: Project, assignment: HarmonyAssignment, language: String, styleMemory: String? = nil, variation: Int = 0) {
            self.project = project; title = assignment.title; level = 0; rules = assignment.rules
            nextLesson = assignment.lessonID.flatMap(HarmonyCourse.lesson).flatMap(TeacherLevel.lesson(after:))?.title
            self.language = language; self.styleMemory = styleMemory; self.variation = variation
        }
    }
    public typealias Plan = TeacherPlan
    public typealias Output = TeacherReport

    public static let profile = ClaudeTaskProfile(id: "teacher", tier: .heavy, maxTokens: 2000, scopes: [.music])
    public static let maxNotes = 6, maxHints = 3
    /// Actions a teacher may suggest: harmony and arrangement, never the mix, tempo or scale.
    public static let hintKinds: Set<String> = ["setChords", "setTexture", "setBass", "setEnergy", "addTransition"]

    public static let instructions = """
    TASK: HARMONY TEACHER
    The musician wrote chords for a harmony exercise. Be a kind, precise teacher.
    - The app has already checked the exercise rules on the song ("Rules check" in the request). Your verdict must be the \
    same: passed only when every rule is met, almost when the song is close, notYet otherwise.
    - praise: one sentence on something that really works (a chord move, the ending, a colour).
    - feedback: up to 6 short notes, each on a song bar (from 1) where something happens: what the chord does there and, \
    when a rule is not met, which chord would meet it. Name chords by symbol and Roman numeral (G7, V7).
    - nextStep: one concrete thing to do next.
    - hint: up to 3 song actions that move the song toward the rules, usually setChords for one part ("Dm 4, G 4, C 8"); \
    keep the musician's other chords where you can. Empty when every rule is met.
    - At most two sentences per note. Write in the answer language.
    """

    public static var schema: JSONValue {
        Schema.object([
            "verdict": Schema.oneOf(TeacherVerdict.allCases.map(\.rawValue)),
            "praise": Schema.string(),
            "feedback": Schema.array(Schema.object(["bar": Schema.int("Song bar from 1"), "text": Schema.string()])),
            "nextStep": Schema.string(),
            "hint": Schema.array(SongAction.schema),
        ])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let project = input.project
        let (outcomes, verdict) = TeacherCheck.evaluate(project, rules: input.rules)
        var lines = [ClaudePipeline.header(task: "check a harmony exercise and teach", language: input.language, variation: input.variation)]
        lines.append(input.level > 0 ? "Exercise: \(input.title) (level \(input.level) of 5)" : "Exercise from a teacher: \(String(input.title.prefix(80)))")
        lines.append("Rules (checked by the app):")
        for outcome in outcomes { lines.append("- \(englishTitle(outcome.rule)): \(outcome.met ? "met" : "not met")") }
        lines.append("Rules check: \(verdict.rawValue)")
        let placed = TeacherCheck.placed(project).prefix(64)
        lines.append(placed.isEmpty ? "Chord order: no chords yet" : "Chord order: " + placed.map {
            "bar \($0.bar) \(ClaudeBacking.symbol($0.chord)) (\(TeacherCheck.roman($0.chord, keyRoot: project.keyRoot)))"
        }.joined(separator: ", "))
        lines.append(SongDigest.text(project, focus: .song, detail: [.harmony, .backing]))
        if let memory = input.styleMemory, !memory.isEmpty { lines.append("Musician usually: " + String(memory.prefix(500))) }
        return [.text(lines.joined(separator: "\n"))]
    }

    /// The rule in plain English for the request (never localized).
    static func englishTitle(_ rule: ExerciseRule) -> String {
        switch rule {
        case .progression(let degrees): "play " + degrees.map(\.roman).joined(separator: " – ") + " one after another"
        case .ends(let degrees): "end on " + degrees.map(\.roman).joined(separator: " – ")
        case .functions(let functions): "functions " + functions.map(\.letter).joined(separator: " – ") + " one after another"
        case .contains(let degrees): "use " + degrees.map(\.roman).joined(separator: " or ")
        case .inversion: "a chord with another chord note in the bass"
        case .chords(let count): "at least \(count) chords"
        }
    }

    public static func offlinePlan(_ input: Input) -> TeacherPlan? {
        let project = input.project
        let (outcomes, verdict) = TeacherCheck.evaluate(project, rules: input.rules)
        let placed = TeacherCheck.placed(project)
        let lastBar = max(1, project.length / barTicks)
        var feedback: [TeacherPlan.Feedback] = []
        var tips: [String] = []
        var hints: [SongAction] = []
        var kinds = Set<String>()
        for outcome in outcomes where !outcome.met {
            if kinds.insert(kind(outcome.rule)).inserted { tips.append(tip(outcome.rule, project: project)) }
            for miss in outcome.misses.prefix(4) where placed.indices.contains(miss.index) {
                let found = placed[miss.index]
                feedback.append(.init(bar: found.bar, text: String(format: NSLocalizedString("Here %@ would meet the rule instead of %@.", comment: "Teacher"),
                                                                      symbol(miss.wanted.chord(keyRoot: project.keyRoot), project: project), symbol(found.chord, project: project))))
            }
            if let hint = hint(outcome, project: project), hints.count < maxHints, !hints.contains(hint) { hints.append(hint) }
        }
        if placed.isEmpty {
            feedback.append(.init(bar: 1, text: NSLocalizedString("No chords yet. Write the first ones here.", comment: "Teacher")))
        } else if outcomes.contains(where: { if case .chords = $0.rule { return !$0.met } else { return false } }) {
            feedback.append(.init(bar: lastBar, text: String(format: NSLocalizedString("So far the song has %d chords.", comment: "Teacher"), placed.count)))
        }
        let met = outcomes.filter(\.met).count
        let praise: String
        switch verdict {
        case .passed: praise = NSLocalizedString("Every rule is met. Well done!", comment: "Teacher")
        case .almost: praise = met > 0 ? String(format: NSLocalizedString("Nearly there: %d of %d rules met.", comment: "Teacher"), met, outcomes.count)
                                       : NSLocalizedString("Nearly there: most of the chords are already in place.", comment: "Teacher")
        case .notYet: praise = placed.isEmpty ? NSLocalizedString("A blank page is a fine start. Let's write the first chords.", comment: "Teacher")
                                              : NSLocalizedString("A good start. Let's build it step by step.", comment: "Teacher")
        }
        let nextStep: String
        if verdict == .passed {
            nextStep = input.nextLesson.map { String(format: NSLocalizedString("Next lesson: %@.", comment: "Teacher"), NSLocalizedString($0, comment: "Lesson title")) }
                ?? NSLocalizedString("Try the same exercise in another key.", comment: "Teacher")
        } else {
            nextStep = tips.joined(separator: " ")
        }
        return TeacherPlan(verdict: verdict.rawValue, praise: praise, feedback: Array(feedback.prefix(maxNotes)), nextStep: nextStep, hint: hints)
    }

    public static func fixturePlan(_ input: Input) -> TeacherPlan {
        var plan = offlinePlan(input) ?? TeacherPlan(verdict: "notYet", praise: "", feedback: [], nextStep: "", hint: [])
        // Says "passed" whatever the song is, so UI tests see the rules check decide.
        plan.verdict = TeacherVerdict.passed.rawValue
        plan.praise = "Fixture: the ending lands well."
        plan.feedback = [.init(bar: 1, text: "Fixture: bar 1 sets up the key.")] + plan.feedback.prefix(2)
        return plan
    }

    public static func result(_ plan: TeacherPlan, input: Input) throws -> ClaudeTaskResult<TeacherReport> {
        let project = input.project
        try project.validate()
        let (outcomes, verdict) = TeacherCheck.evaluate(project, rules: input.rules)
        var repairs: [String] = []
        let answered = TeacherVerdict(rawValue: plan.verdict)
        if answered == nil {
            repairs.append(String(format: NSLocalizedString("The verdict “%@” is unknown; the rules check decides.", comment: "AI repair"), plan.verdict))
        } else if answered != verdict {
            repairs.append(String(format: NSLocalizedString("The rules check decides the verdict: %@.", comment: "AI repair"), NSLocalizedString(verdict.title, comment: "Teacher verdict")))
        }
        let bars = max(1, project.length / barTicks)
        var notes: [TeacherReport.Note] = []
        for item in plan.feedback {
            let text = clean(item.text, limit: 300)
            guard !text.isEmpty else { continue }
            guard (1...bars).contains(item.bar) else {
                repairs.append(String(format: NSLocalizedString("A note about bar %d was outside the song and was left out.", comment: "AI repair"), item.bar))
                continue
            }
            guard notes.count < maxNotes else {
                repairs.append(String(format: NSLocalizedString("Only the first %d notes were kept.", comment: "AI repair"), maxNotes))
                break
            }
            let tick = (item.bar - 1) * barTicks
            let part = project.sections.firstIndex { $0.start <= tick && tick < $0.start + $0.length } ?? 0
            notes.append(.init(bar: item.bar, part: part, text: text))
        }
        var hints: [TeacherReport.Hint] = []
        for action in plan.hint {
            guard hints.count < maxHints else {
                repairs.append(String(format: NSLocalizedString("Only the first %d suggestions were kept.", comment: "AI repair"), maxHints))
                break
            }
            guard hintKinds.contains(action.kind) else {
                repairs.append(String(format: NSLocalizedString("A suggestion of kind “%@” is not for this lesson and was left out.", comment: "AI repair"), action.kind))
                continue
            }
            var candidate = project
            do { try apply(action, to: &candidate) } catch {
                repairs.append(String(format: NSLocalizedString("Skipped: %@", comment: "AI repair"), action.describe(in: project)))
                continue
            }
            guard candidate != project else { continue }
            hints.append(.init(action: action, title: action.describe(in: project), candidate: candidate))
        }
        var praise = clean(plan.praise, limit: 300)
        if praise.isEmpty { praise = NSLocalizedString(verdict == .passed ? "Every rule is met. Well done!" : "A good start. Let's build it step by step.", comment: "Teacher") }
        let checks = outcomes.map { TeacherReport.Check(title: $0.rule.title, met: $0.met) }
        let report = TeacherReport(verdict: verdict, answered: answered, praise: praise, feedback: notes, nextStep: clean(plan.nextStep, limit: 400), hints: hints, checks: checks)
        return ClaudeTaskResult(output: report, explanation: praise, repairs: repairs, baseRevision: project.revision)
    }

    /// Applies a suggestion. Chords are written exactly as suggested (a borrowed ♭VI or a major V
    /// in minor is the point of a lesson, so they are not snapped into the key); other kinds go
    /// through the shared resolver. Locked tracks refuse, as everywhere.
    public static func apply(_ action: SongAction, to project: inout Project) throws {
        guard action.kind == "setChords" else { try SongActionResolver.apply(action, to: &project); return }
        guard project.tracks[0].locked != true else { throw BackingEditor.BackingError.harmonyLocked }
        guard project.sections.indices.contains(action.part - 1) else { throw MusicError.invalidProject }
        let section = project.sections[action.part - 1]
        let slots = try chordSlots(action.value)
        // Like BackingEditor.writeChords (the progression repeats to the end of the part), but a
        // slash chord or new quality on the same root is written as given, not merged into the old one.
        var events: [ChordEvent] = []
        var tick = 0, index = 0
        while tick < section.length, events.count < 256 {
            let slot = slots[index % slots.count]
            let duration = min(slot.beats * (barTicks / 4), section.length - tick)
            events.append(ChordEvent(tick: tick, duration: duration, chord: slot.chord))
            tick += duration; index += 1
        }
        try Arrangement.replaceHarmony(events, in: section, project: &project)
        project.removeUnusedPatterns()
        try project.validate()
    }

    /// "Dm 4, G 4, C 8" as slots; any symbol the app doesn't know refuses the whole suggestion.
    static func chordSlots(_ value: String) throws -> [BackingEditor.ChordSlot] {
        let items = value.split(separator: ",")
        let slots = items.compactMap { item -> BackingEditor.ChordSlot? in
            let parts = item.split(separator: " ").map(String.init).filter { !$0.isEmpty }
            guard let symbol = parts.first, let chord = try? Chord.parse(symbol) else { return nil }
            return BackingEditor.ChordSlot(chord, beats: min(64, max(1, parts.count > 1 ? Int(parts[1]) ?? 4 : 4)))
        }
        guard !slots.isEmpty, slots.count == items.count else { throw BackingEditor.BackingError.noChords }
        return slots
    }

    static func clean(_ text: String, limit: Int) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    // MARK: Offline tips and hints

    static func kind(_ rule: ExerciseRule) -> String {
        switch rule {
        case .progression: "progression"
        case .ends: "ends"
        case .functions: "functions"
        case .contains: "contains"
        case .inversion: "inversion"
        case .chords: "chords"
        }
    }

    static func symbol(_ chord: Chord, project: Project) -> String {
        MusicalNotation.chordSymbol(chord, keyRoot: project.keyRoot, minor: project.minor)
    }

    static func names(_ degrees: [Degree], project: Project) -> String {
        degrees.map { symbol($0.chord(keyRoot: project.keyRoot), project: project) }.joined(separator: " – ")
    }

    /// Example degrees for a run of functions: I/i for tonic, IV/iv for subdominant, V for dominant.
    static func degrees(for functions: [ChordFunction], minor: Bool) -> [Degree] {
        functions.map { function in
            switch function {
            case .tonic: Degree(0, minor ? .minor : .major)
            case .subdominant: Degree(5, minor ? .minor : .major)
            case .dominant: Degree(7, .major)
            }
        }
    }

    /// One tip for a failed rule (English; the app localizes it).
    public static func tip(_ rule: ExerciseRule, project: Project) -> String {
        switch rule {
        case .progression(let degrees):
            return String(format: NSLocalizedString("Write %@ one after another, a bar each: %@.", comment: "Teacher tip"), degrees.map(\.roman).joined(separator: " – "), names(degrees, project: project))
        case .ends(let degrees):
            return String(format: NSLocalizedString("End the song on %@: %@.", comment: "Teacher tip"), degrees.map(\.roman).joined(separator: " – "), names(degrees, project: project))
        case .functions(let functions):
            return String(format: NSLocalizedString("Walk %@ (home, away, tension, home), for example %@.", comment: "Teacher tip"),
                          functions.map(\.letter).joined(separator: " – "), names(degrees(for: functions, minor: project.minor), project: project))
        case .contains(let degrees):
            return String(format: NSLocalizedString("Use %@ somewhere, for example %@.", comment: "Teacher tip"),
                          degrees.map(\.roman).joined(separator: NSLocalizedString(" or ", comment: "Exercise rule")), symbol(degrees[0].chord(keyRoot: project.keyRoot), project: project))
        case .inversion:
            let example = inverted(Degree(7, .major).chord(keyRoot: project.keyRoot))
            return String(format: NSLocalizedString("Give one chord another chord note in the bass, for example %@.", comment: "Teacher tip"), symbol(example, project: project))
        case .chords(let count):
            return String(format: NSLocalizedString("Write at least %d chords.", comment: "Teacher tip"), count)
        }
    }

    /// The chord with its third in the bass (G → G/B).
    static func inverted(_ chord: Chord) -> Chord {
        let third = chord.effectiveIntervals.count > 1 ? chord.effectiveIntervals[1] : 4
        return Chord(root: chord.root, quality: chord.quality, slashBass: (chord.root + third) % 12)
    }

    static func value(_ slots: [(Chord, Int)]) -> String {
        slots.filter { $0.1 > 0 }.map { "\(ClaudeBacking.symbol($0.0)) \($0.1)" }.joined(separator: ", ")
    }

    /// A part long enough for `bars` bars (the first such part, else the longest).
    static func part(for bars: Int, in project: Project) -> Int {
        project.sections.firstIndex { $0.length / barTicks >= bars } ?? project.sections.indices.max { project.sections[$0].length < project.sections[$1].length } ?? 0
    }

    /// A setChords action that would meet a failed rule (nil when none fits).
    static func hint(_ outcome: TeacherCheck.Outcome, project: Project) -> SongAction? {
        let key = project.keyRoot
        switch outcome.rule {
        case .progression(let degrees):
            let index = part(for: degrees.count, in: project)
            return SongAction(kind: "setChords", part: index + 1, value: value(degrees.map { ($0.chord(keyRoot: key), 4) }))
        case .functions(let functions):
            let index = part(for: functions.count, in: project)
            return SongAction(kind: "setChords", part: index + 1, value: value(degrees(for: functions, minor: project.minor).map { ($0.chord(keyRoot: key), 4) }))
        case .chords(let count):
            let wanted = project.minor ? [Degree(0, .minor), Degree(8, .major), Degree(3, .major), Degree(10, .major)]
                                       : [Degree(0, .major), Degree(7, .major), Degree(9, .minor), Degree(5, .major)]
            let index = part(for: min(count, 4), in: project)
            let beats = max(1, min(4, project.sections[index].length / barTicks * 4 / max(1, count)))
            return SongAction(kind: "setChords", part: index + 1, value: value((0..<count).map { (wanted[$0 % wanted.count].chord(keyRoot: key), beats) }))
        case .ends(let degrees):
            guard let last = project.sections.indices.last else { return nil }
            let section = project.sections[last]
            let partBeats = section.length / barTicks * 4
            let each = max(1, min(4, partBeats / max(1, degrees.count)))
            var head = max(0, partBeats - each * degrees.count)
            var slots: [(Chord, Int)] = []
            for slot in BackingEditor.chordSlots(project, sectionID: section.id) where head > 0 {
                slots.append((slot.chord, min(slot.beats, head))); head -= min(slot.beats, head)
            }
            if head > 0 { slots.append((Degree(0, project.minor ? .minor : .major).chord(keyRoot: key), head)) }
            return SongAction(kind: "setChords", part: last + 1, value: value(slots + degrees.map { ($0.chord(keyRoot: key), each) }))
        case .contains(let degrees):
            guard let last = project.sections.indices.last, let wanted = degrees.first else { return nil }
            var slots = BackingEditor.chordSlots(project, sectionID: project.sections[last].id).map { ($0.chord, $0.beats) }
            if slots.count >= 2 { slots[slots.count - 2].0 = wanted.chord(keyRoot: key) }
            else { slots.append((wanted.chord(keyRoot: key), 4)) }
            return SongAction(kind: "setChords", part: last + 1, value: value(slots))
        case .inversion:
            guard let index = project.sections.firstIndex(where: { BackingEditor.chordSlots(project, sectionID: $0.id).count >= 2 }) else { return nil }
            var slots = BackingEditor.chordSlots(project, sectionID: project.sections[index].id).map { ($0.chord, $0.beats) }
            slots[1].0 = inverted(slots[1].0)
            return SongAction(kind: "setChords", part: index + 1, value: value(slots))
        }
    }
}
