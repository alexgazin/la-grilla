import Foundation

// MARK: - 57 · Shared pieces of the melody, phrase, part and continue generators

/// Why a generator could not make a candidate.
public enum GeneratorError: Error, LocalizedError, Equatable {
    case outsideSong, noMelody, noRoom, melodyLocked, emptyAnswer, songFull, sourceChanged
    public var errorDescription: String? {
        let key = switch self {
        case .outsideSong: "Those bars are not in the song."
        case .noMelody: "There is no melody in these bars yet. Play or hum one first."
        case .noRoom: "The song already has eight tracks. Delete one in the Mixer first."
        case .melodyLocked: "The melody track is locked. Unlock it in the Mixer first."
        case .emptyAnswer: "The answer had no usable notes or chords."
        case .songFull: "The song already has 64 bars."
        case .sourceChanged: "The song itself would change, so nothing was added."
        }
        return NSLocalizedString(key, comment: "Generators")
    }
}

/// One bar of a melody in a plan: the song bar (from 1) and its note line.
public struct MelodyBarLine: Codable, Equatable, Sendable {
    public var bar: Int
    public var notes: String
    public init(bar: Int, notes: String) { self.bar = bar; self.notes = notes }
    static var schema: JSONValue {
        Schema.object(["bar": Schema.int("Song bar from 1"), "notes": Schema.string("One bar as a note line; beats add up to 4")])
    }
}

/// Reading, placing and writing generated melodies.
public enum MelodyWriting {
    /// Where written melodies sit when the song has no handpan layout (E3–D6).
    public static let range = 52...86
    static let sixteenth = barTicks / 16

    /// A span of song bars (0-based, inclusive) as a section-shaped window.
    static func window(_ bars: ClosedRange<Int>) -> Section {
        Section(name: "Window", start: bars.lowerBound * barTicks, length: bars.count * barTicks)
    }

    /// True when the bars are inside the song.
    public static func fits(_ bars: ClosedRange<Int>, in project: Project) -> Bool {
        bars.lowerBound >= 0 && bars.upperBound < project.length / barTicks
    }

    /// A melody track's notes over song bars, ticks counted from the first bar.
    public static func notes(_ project: Project, track: Int, bars: ClosedRange<Int>) -> [NoteEvent] {
        guard project.tracks.indices.contains(track), fits(bars, in: project) else { return [] }
        return (Arrangement.materialize(project, track: project.tracks[track], section: window(bars)).notes ?? []).sorted { $0.tick < $1.tick }
    }

    /// The pitches melodies use: the handpan's notes, else the scale's notes over `range`.
    public static func ladder(_ project: Project) -> [Int] {
        if let notes = project.instrumentPitches { return notes.sorted() }
        let classes = project.pitchClasses
        return range.filter { classes.contains($0 % 12) }
    }

    /// A pitch moved by octaves into the song's melody range (the handpan's own range when it has one).
    static func fold(_ pitch: Int, in project: Project) -> Int {
        let low = project.instrumentPitches?.min() ?? range.lowerBound
        let high = project.instrumentPitches?.max() ?? range.upperBound
        var value = pitch
        while value < low { value += 12 }
        while value > high, value - 12 >= 0 { value -= 12 }
        return value
    }

    /// A pitch in the song's range and, with a scale, on its notes. On a handpan only the
    /// instrument's notes are used: the same note name when it has one, else the nearest note.
    public static func place(_ pitch: Int, in project: Project) -> Int {
        let value = fold(pitch, in: project)
        if let notes = project.instrumentPitches {
            let same = notes.filter { $0 % 12 == ((value % 12) + 12) % 12 }
            if let best = same.min(by: { abs($0 - value) < abs($1 - value) }) { return best }
            return notes.min { abs($0 - value) == abs($1 - value) ? $0 < $1 : abs($0 - value) < abs($1 - value) } ?? value
        }
        return project.scale != nil ? ScaleFit.snap(value, in: project) : value
    }

    /// Note lines for song bars, as notes counted from the window's first bar, checked and
    /// repaired: bars outside the window are skipped, notes snapped into the scale (when the song
    /// has one) and moved into range, notes past a bar's end cut. With `loop`, bars without a line
    /// repeat the written bars in order (the plan's shorthand for a loop, not a repair).
    static func parse(_ lines: [MelodyBarLine], bars: ClosedRange<Int>, project: Project, loop: Bool) -> (notes: [NoteEvent], repairs: [String]) {
        var repairs: [String] = []
        var byBar: [Int: [NoteEvent]] = [:]
        var moved = false
        for line in lines.prefix(64) {
            let bar = line.bar - 1
            guard bars.contains(bar) else {
                repairs.append(String(format: NSLocalizedString("Bar %d is outside the chosen bars and was skipped.", comment: "AI repair"), line.bar)); continue
            }
            guard byBar[bar] == nil else {
                repairs.append(String(format: NSLocalizedString("Bar %d was written twice; the first line was kept.", comment: "AI repair"), line.bar)); continue
            }
            let parsed = NoteLine.parse(line.notes, barStart: 0, project: project, snap: project.scale != nil)
            repairs += parsed.repairs
            byBar[bar] = parsed.notes.map { note in
                var copy = note
                if fold(note.pitch, in: project) != note.pitch { moved = true }
                copy.pitch = place(note.pitch, in: project)
                copy.duration = max(1, min(copy.duration, barTicks - copy.tick))
                return copy
            }
        }
        if moved { repairs.append(NSLocalizedString("Some notes were moved by an octave into the melody's range.", comment: "AI repair")) }
        if loop, !byBar.isEmpty, byBar.count < bars.count {
            let written = byBar.keys.sorted()
            for (index, bar) in bars.enumerated() where byBar[bar] == nil { byBar[bar] = byBar[written[index % written.count]] }
        }
        var notes: [NoteEvent] = []
        for (bar, barNotes) in byBar {
            for note in barNotes {
                var copy = note
                copy.id = UUID()
                copy.tick += (bar - bars.lowerBound) * barTicks
                notes.append(copy)
            }
        }
        return (notes.sorted { $0.tick < $1.tick }, unique(repairs))
    }

    /// Notes (ticks from the first bar) as one note line per bar, on a sixteenth grid.
    public static func lines(_ notes: [NoteEvent], bars: ClosedRange<Int>) -> [MelodyBarLine] {
        let length = bars.count * barTicks
        var grid = notes.filter { $0.tick >= 0 && $0.tick < length }.sorted { $0.tick < $1.tick }.map { note -> NoteEvent in
            var copy = note
            copy.tick = min(length - sixteenth, (note.tick + sixteenth / 2) / sixteenth * sixteenth)
            copy.duration = max(sixteenth, (note.duration + sixteenth / 2) / sixteenth * sixteenth)
            return copy
        }
        // One note at a time: a later note cuts the one before it; notes on the same step keep the first.
        var kept: [NoteEvent] = []
        for note in grid {
            if let last = kept.last {
                if last.tick == note.tick { continue }
                if last.tick + last.duration > note.tick { kept[kept.count - 1].duration = note.tick - last.tick }
            }
            kept.append(note)
        }
        grid = kept
        return bars.enumerated().compactMap { offset, bar in
            let start = offset * barTicks
            let inBar = grid.filter { $0.tick >= start && $0.tick < start + barTicks }.map { note -> NoteEvent in
                var copy = note; copy.tick -= start; copy.duration = min(copy.duration, barTicks - copy.tick); return copy
            }
            return inBar.isEmpty ? nil : MelodyBarLine(bar: bar + 1, notes: NoteLine.format(inBar))
        }
    }

    /// Writes notes (ticks from the first bar) over song bars of a melody track; only those bars change.
    static func write(_ notes: [NoteEvent], track: Int, bars: ClosedRange<Int>, in project: inout Project) {
        let window = window(bars)
        var pattern = Pattern(length: window.length)
        pattern.notes = notes.filter { $0.tick >= 0 && $0.tick < window.length }.prefix(4096).map { note in
            var copy = note
            copy.id = UUID()
            copy.duration = max(1, min(note.duration, window.length - note.tick))
            copy.velocity = min(127, max(1, note.velocity))
            copy.pitch = min(127, max(0, note.pitch))
            return copy
        }
        BeatMachine.place(pattern, on: track, section: window, in: &project)
        project.removeUnusedPatterns()
    }

    /// The melody track a generator writes to: the chosen track when it is an unlocked melody
    /// track; otherwise a new track named `name`; with no room for one, the first unlocked
    /// melody track. Throws when there is nowhere to write.
    static func target(_ preferred: UUID?, name: String, in project: inout Project, repairs: inout [String]) throws -> Int {
        if let preferred, let index = project.tracks.firstIndex(where: { $0.id == preferred }), project.tracks[index].role == .melody {
            if project.tracks[index].locked != true { return index }
            repairs.append(NSLocalizedString("The melody track is locked, so the notes go to a new track.", comment: "AI repair"))
        }
        if project.tracks.count < 8 {
            try project.addMelody(name: String(name.prefix(40)))
            return project.tracks.count - 1
        }
        if let index = project.tracks.firstIndex(where: { $0.role == .melody && $0.locked != true }) {
            repairs.append(String(format: NSLocalizedString("There is no room for a new track, so the notes go to %@ in these bars.", comment: "AI repair"), project.tracks[index].displayName))
            return index
        }
        throw GeneratorError.noRoom
    }

    /// The chords that sound over song bars, ticks counted from the first bar.
    static func chords(_ project: Project, bars: ClosedRange<Int>) -> [ChordEvent] {
        Arrangement.harmony(project, section: window(bars))
    }

    static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    /// Bars as "bars 5–8" (1-based) for requests.
    static func span(_ bars: ClosedRange<Int>) -> String {
        bars.count == 1 ? "bar \(bars.lowerBound + 1)" : "bars \(bars.lowerBound + 1)–\(bars.upperBound + 1)"
    }

    /// "Bars 5–8" for previews (localized).
    public static func title(_ bars: ClosedRange<Int>) -> String {
        bars.count == 1 ? String(format: NSLocalizedString("Bar %d", comment: "Bar selection"), bars.lowerBound + 1)
            : String(format: NSLocalizedString("Bars %d–%d", comment: "Bar selection"), bars.lowerBound + 1, bars.upperBound + 1)
    }
}

// MARK: - Offline melodies in the song's scale

extension MelodySketcher {
    /// 57 · The same singable melody, in the song's own notes: only pitches of
    /// `project.pitchClasses` (on a handpan, only the instrument's notes), chord tones on strong
    /// beats when the scale has them. Deterministic for a seed.
    public static func inScale(chords: [ChordEvent], length: Int, project: Project, low: Int? = nil, high: Int? = nil,
                               density: Double = 0.5, seed: UInt64 = 1) -> [NoteEvent] {
        let ladder = MelodyWriting.ladder(project)
        let handpan = project.instrumentPitches != nil
        let lowBound = low ?? (handpan ? (ladder.first ?? 60) : 60)
        let highBound = max(lowBound + 7, high ?? (handpan ? (ladder.last ?? 76) : 76))
        let pool = ladder.filter { $0 >= lowBound && $0 <= highBound }
        guard length > 0, pool.count >= 2 else { return [] }
        var random = SeededRandom(seed: seed)
        func chordTones(at tick: Int) -> Set<Int> {
            let chord = chords.last { $0.tick <= tick && tick < $0.tick + $0.duration } ?? chords.first
            return Set((chord?.chord.notes ?? [project.keyRoot + 60]).map { (($0 % 12) + 12) % 12 })
        }
        let step = density > 0.66 ? barTicks / 8 : density > 0.33 ? barTicks / 4 : barTicks / 2
        let climax = length * 2 / 3
        let rest = density < 0.25 ? 0.4 : 0.2
        var notes: [NoteEvent] = []
        var pitch = pool[pool.count / 2]
        var tick = 0
        while tick < length {
            let phraseEnd = (tick / (barTicks * 2) + 1) * barTicks * 2
            let lastOfPhrase = tick + step >= min(length, phraseEnd)
            let strong = tick % (barTicks / 2) == 0
            if !strong && !lastOfPhrase && random.chance(rest) { tick += step; continue }
            let tones = chordTones(at: tick)
            let fitting = pool.filter { tones.contains($0 % 12) }
            let lean = tick < climax ? 1 : -1
            let reach = handpan ? (strong ? 9 : 5) : (strong ? 7 : 4)
            let candidates = pool.filter { candidate in
                let allowed = (strong || lastOfPhrase) && !fitting.isEmpty ? tones.contains(candidate % 12) : true
                return allowed && abs(candidate - pitch) <= reach
            }
            let ranked = candidates.sorted { a, b in
                let da = abs(a - pitch) - (a - pitch) * lean / 2, db = abs(b - pitch) - (b - pitch) * lean / 2
                return da == db ? a < b : da < db
            }
            let fallback = (fitting.isEmpty ? pool : fitting).min { abs($0 - pitch) < abs($1 - pitch) }
            guard let choice = ranked.prefix(3).randomElement(using: &random) ?? fallback else { tick += step; continue }
            pitch = choice
            let duration = lastOfPhrase ? min(length, phraseEnd) - tick : step
            notes.append(NoteEvent(tick: tick, duration: max(1, duration), pitch: pitch, velocity: strong ? 96 : 84))
            tick += max(1, duration)
        }
        return Array(notes.prefix(4096))
    }
}

/// 57 · A repeating figure from the chord tones, the way a handpan player keeps a groove going:
/// the low note ("dum") on the downbeat and upper tones in a 3-3-2, 3-3-3-3-2-2 or dum-tak
/// rhythm. On a handpan only the instrument's notes are used. Every note is editable afterwards.
public enum OstinatoWriter {
    public enum Figure: String, CaseIterable, Sendable {
        case threeThreeTwo = "3-3-2", tresillo = "3-3-3-3-2-2", dumTak = "dum-tak"
        /// Onsets in sixteenths of a bar.
        public var onsets: [Int] {
            switch self {
            case .threeThreeTwo: [0, 3, 6, 8, 11, 14]
            case .tresillo: [0, 3, 6, 9, 12, 14]
            case .dumTak: [0, 2, 6, 8, 12]
            }
        }
        /// Onsets the low note takes.
        var dums: Set<Int> { self == .dumTak ? [0, 8] : [0] }
        /// English name; the app localizes it.
        public var title: String {
            switch self {
            case .threeThreeTwo: "3-3-2"
            case .tresillo: "3-3-3-3-2-2"
            case .dumTak: "Dum-tak"
            }
        }
    }

    /// The notes an ostinato may use: the handpan's notes, else two octaves of the scale from the key root in octave 3.
    public static func pool(_ project: Project) -> [Int] {
        if let notes = project.instrumentPitches { return notes.sorted() }
        let base = 48 + project.keyRoot
        return (base...(base + 24)).filter { project.pitchClasses.contains($0 % 12) }
    }

    /// The figure over `length` ticks of chords (ticks from the start). `sparse` leaves out every
    /// other upper tone. Deterministic for a seed: the tone order is chosen once, so bars repeat.
    public static func write(chords: [ChordEvent], length: Int, project: Project, figure: Figure, seed: UInt64, sparse: Bool = false) -> [NoteEvent] {
        let pool = pool(project)
        guard length > 0, pool.count >= 3 else { return [] }
        var random = SeededRandom(seed: seed)
        let orders: [[Int]] = [[0, 2, 1, 3, 2, 1], [0, 1, 2, 3, 1, 2], [2, 1, 0, 1, 3, 2], [1, 3, 2, 0, 2, 1]]
        let order = orders[Int(random.next() % UInt64(orders.count))]
        let sixteenth = barTicks / 16
        let onsets = figure.onsets
        var notes: [NoteEvent] = []
        for bar in 0..<((length + barTicks - 1) / barTicks) {
            var upperIndex = 0
            for (index, step) in onsets.enumerated() {
                let tick = bar * barTicks + step * sixteenth
                guard tick < length else { break }
                let dum = figure.dums.contains(step)
                if sparse && !dum && upperIndex % 2 == 1 { upperIndex += 1; continue }
                let chord = chords.last { $0.tick <= tick && tick < $0.tick + $0.duration } ?? chords.first
                let classes = Set((chord?.chord.notes ?? [project.keyRoot]).map { (($0 % 12) + 12) % 12 })
                let tones = pool.filter { classes.contains($0 % 12) }
                let low: Int
                if project.instrumentPitches != nil, classes.contains(pool[0] % 12) { low = pool[0] } else { low = tones.first ?? pool[0] }
                let upper = (tones.count >= 3 ? tones : pool).filter { $0 > low }
                let pitch: Int
                if dum { pitch = low } else {
                    let usable = upper.isEmpty ? pool : upper
                    pitch = usable[order[upperIndex % order.count] % usable.count]
                    upperIndex += 1
                }
                let next = index + 1 < onsets.count ? onsets[index + 1] : 16
                let duration = min((next - step) * sixteenth, length - tick)
                let accent = step == 0 || step == 8 || (figure != .dumTak && (step == 3 || step == 6))
                notes.append(NoteEvent(tick: tick, duration: max(1, duration), pitch: pitch, velocity: step == 0 ? 100 : accent ? 90 : 76))
            }
        }
        return Array(notes.prefix(4096))
    }
}

// MARK: - 57 · F2 Melody / ostinato writer

/// The feel the musician asks the melody writer for.
public enum MelodyCharacter: String, Codable, CaseIterable, Sendable {
    case calm, flowing, rhythmic, sparse, bright
    /// English name; the app localizes it.
    public var title: String {
        switch self {
        case .calm: "Calm"
        case .flowing: "Flowing"
        case .rhythmic: "Rhythmic"
        case .sparse: "Sparse"
        case .bright: "Bright"
        }
    }
    var density: Double {
        switch self {
        case .calm: 0.3
        case .flowing: 0.5
        case .rhythmic: 0.8
        case .sparse: 0.15
        case .bright: 0.55
        }
    }
}

/// A singable line or a repeating handpan figure.
public enum MelodyKind: String, Codable, CaseIterable, Sendable {
    case melody, ostinato
    public var title: String { self == .melody ? "Melody" : "Ostinato" }
}

/// 57 · Writes melodies and ostinatos in the song's scale: Claude's note lines or the rules on
/// the device, checked bar by bar and written to a melody track (only the chosen bars change).
public enum MelodyWriter {
    public static let maxVariants = 3

    public struct Candidate: Sendable {
        public var label: String
        public var character: MelodyCharacter
        public var project: Project
        public var rows: [String]
        public var noteCount: Int
        /// The track the notes were written to.
        public var track: Int
    }

    public struct Result: Sendable {
        public var candidates: [Candidate]
        public var bars: ClosedRange<Int>
    }

    /// Up to three candidate songs from a plan. Every note is checked (scale, range, bar length),
    /// and each fix is listed once.
    public static func candidates(_ plan: MelodyTask.Plan, input: MelodyTask.Input) throws -> ClaudeTaskResult<Result> {
        let project = input.project
        try project.validate()
        guard MelodyWriting.fits(input.bars, in: project) else { throw GeneratorError.outsideSong }
        var repairs: [String] = []
        if plan.variants.count > maxVariants { repairs.append(String(format: NSLocalizedString("Only the first %d variants were used.", comment: "AI repair"), maxVariants)) }
        var candidates: [Candidate] = []
        for (index, variant) in plan.variants.prefix(maxVariants).enumerated() {
            let label = ClipVariants.label(index)
            let character: MelodyCharacter
            if let known = MelodyCharacter(rawValue: variant.character) { character = known } else {
                character = input.character
                repairs.append(String(format: NSLocalizedString("Variant %@: unknown character \"%@\", shown as %@.", comment: "AI repair"), label, variant.character, NSLocalizedString(input.character.title, comment: "Melody character")))
            }
            let parsed = MelodyWriting.parse(variant.bars, bars: input.bars, project: project, loop: true)
            repairs += parsed.repairs
            guard !parsed.notes.isEmpty else {
                repairs.append(String(format: NSLocalizedString("Variant %@ had no usable notes and was left out.", comment: "AI repair"), label)); continue
            }
            var candidate = project
            var trackRepairs: [String] = []
            let track = try MelodyWriting.target(input.trackID, name: NSLocalizedString("Melody (AI)", comment: "Track name"), in: &candidate, repairs: &trackRepairs)
            if index == 0 { repairs += trackRepairs }
            MelodyWriting.write(parsed.notes, track: track, bars: input.bars, in: &candidate)
            try candidate.validate()
            let rows = [
                String(format: NSLocalizedString("%@ · %@", comment: "Melody preview"), candidate.tracks[track].displayName, MelodyWriting.title(input.bars)),
                String(format: NSLocalizedString("%d notes · %@", comment: "Melody preview"), parsed.notes.count, NSLocalizedString(character.title, comment: "Melody character")),
            ] + (project.scale != nil ? [String(format: NSLocalizedString("Every note in %@", comment: "Melody preview"), project.scaleName)] : [])
            candidates.append(Candidate(label: label, character: character, project: candidate, rows: rows, noteCount: parsed.notes.count, track: track))
        }
        guard !candidates.isEmpty else { throw GeneratorError.emptyAnswer }
        return ClaudeTaskResult(output: Result(candidates: candidates, bars: input.bars), explanation: plan.explanation,
                                repairs: MelodyWriting.unique(repairs), baseRevision: project.revision)
    }

    /// Three variants from the rules: the scale-aware sketcher for a melody (three seeds), or
    /// three ostinato figures. Deterministic for the input's variation.
    public static func offlinePlan(_ input: MelodyTask.Input) -> MelodyTask.Plan {
        let project = input.project
        guard MelodyWriting.fits(input.bars, in: project) else { return MelodyTask.Plan(explanation: "", variants: []) }
        let chords = MelodyWriting.chords(project, bars: input.bars)
        let length = input.bars.count * barTicks
        let figures = OstinatoWriter.Figure.allCases
        var variants: [MelodyTask.Plan.Variant] = []
        for index in 0..<maxVariants {
            let seed = UInt64(max(0, input.variation) * maxVariants + index + 1)
            let notes: [NoteEvent]
            switch input.kind {
            case .ostinato:
                let figure = figures[(index + max(0, input.variation)) % figures.count]
                notes = OstinatoWriter.write(chords: chords, length: length, project: project, figure: figure, seed: seed, sparse: input.character == .sparse || input.character == .calm)
            case .melody:
                let handpan = project.instrumentPitches != nil
                let low: Int? = input.character == .bright ? (handpan ? (MelodyWriting.ladder(project).dropFirst(2).first) : 65) : nil
                let high: Int? = input.character == .bright && !handpan ? 81 : nil
                notes = MelodySketcher.inScale(chords: chords, length: length, project: project, low: low, high: high, density: input.character.density, seed: seed)
            }
            variants.append(.init(label: ClipVariants.label(index), character: input.character.rawValue, bars: MelodyWriting.lines(notes, bars: input.bars)))
        }
        let explanation = input.kind == .ostinato
            ? String(format: NSLocalizedString("Three figures from the chord tones of %@: 3-3-2, 3-3-3-3-2-2 and dum-tak.", comment: "Melody writer"), project.scaleName)
            : String(format: NSLocalizedString("Three ideas in %@: chord tones on the strong beats, scale steps between them.", comment: "Melody writer"), project.scaleName)
        return MelodyTask.Plan(explanation: explanation, variants: variants)
    }
}

/// 57 · The melody writer as a task of the shared AI layer.
public enum MelodyTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        /// Song bars (0-based, inclusive).
        public var bars: ClosedRange<Int>
        /// The melody track to write into (only the chosen bars change); nil = a new track.
        public var trackID: UUID?
        public var kind: MelodyKind
        public var character: MelodyCharacter
        public var language: String
        public var variation: Int
        /// The on-device style summary, when the musician allows it.
        public var styleMemory: String?
        public init(project: Project, bars: ClosedRange<Int>, trackID: UUID? = nil, kind: MelodyKind = .melody, character: MelodyCharacter = .flowing,
                    language: String = "en", variation: Int = 0, styleMemory: String? = nil) {
            self.project = project; self.bars = bars; self.trackID = trackID; self.kind = kind; self.character = character
            self.language = language; self.variation = variation; self.styleMemory = styleMemory
        }
    }
    public struct Plan: Codable, Equatable, Sendable {
        public struct Variant: Codable, Equatable, Sendable {
            public var label: String
            public var character: String
            public var bars: [MelodyBarLine]
            public init(label: String, character: String, bars: [MelodyBarLine]) { self.label = label; self.character = character; self.bars = bars }
        }
        public var explanation: String
        public var variants: [Variant]
        public init(explanation: String, variants: [Variant]) { self.explanation = explanation; self.variants = variants }
    }
    public typealias Output = MelodyWriter.Result

    public static let profile = ClaudeTaskProfile(id: "melody", tier: .heavy, maxTokens: 6000, scopes: [.music, .notes])

    public static let instructions = """
    TASK: WRITE A MELODY OR AN OSTINATO
    Write three different variants (A, B, C) for the bars named in the request, over the chords that sound there.
    - Each variant: label, character (calm, flowing, rhythmic, sparse or bright) and one note line per bar; bar is the \
    song bar counted from 1 and must be one of the requested bars.
    - A melody: singable, chord tones on beats 1 and 3, scale steps between them, a phrase every two bars that ends on \
    a longer note, one high point about two thirds of the way through.
    - An ostinato: a one- or two-bar figure that repeats, built from chord tones; handpan figures such as 3-3-2 or \
    dum-tak (the low note on beat 1, upper tones between). Follow the chord changes.
    - When the song has a scale or handpan notes, use only those notes. Keep melodies between E3 and D6, or inside \
    the handpan's notes when it has them.
    - For more than 8 bars, write a loop of up to 8 bars; the app repeats it to fill the rest.
    - Make the three variants clearly different in rhythm, register and contour.
    - explanation: one short sentence on the idea.
    """

    public static var schema: JSONValue {
        let variant = Schema.object([
            "label": Schema.string("A, B or C"),
            "character": Schema.oneOf(MelodyCharacter.allCases.map(\.rawValue)),
            "bars": Schema.array(MelodyBarLine.schema),
        ])
        return Schema.object(["explanation": Schema.string("One short sentence in the musician's language"), "variants": Schema.array(variant)])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let project = input.project
        guard MelodyWriting.fits(input.bars, in: project) else { throw GeneratorError.outsideSong }
        var lines = [ClaudePipeline.header(task: input.kind == .ostinato ? "write an ostinato" : "write a melody", language: input.language, variation: input.variation)]
        lines.append("Write \(input.kind == .ostinato ? "an ostinato" : "a melody") for \(MelodyWriting.span(input.bars)) (\(input.bars.count) bars). Character: \(input.character.rawValue).")
        if let id = input.trackID, let index = project.tracks.firstIndex(where: { $0.id == id }), project.tracks[index].role == .melody {
            lines.append("It replaces what \(SongDigest.trackLabel(project.tracks[index], index: index)) plays in these bars.")
        } else {
            lines.append("It goes on a new melody track.")
        }
        lines.append(SongDigest.text(project, focus: .bars(input.bars), detail: [.harmony, .backing, .notes]))
        if let style = input.styleMemory, !style.isEmpty { lines.append("Musician usually: " + String(style.prefix(500))) }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> Plan? { MelodyWriter.offlinePlan(input) }

    public static func fixturePlan(_ input: Input) -> Plan {
        var fixed = input
        fixed.variation = 0
        var plan = MelodyWriter.offlinePlan(fixed)
        plan.explanation = "Fixture: three ideas in the scale."
        return plan
    }

    public static func result(_ plan: Plan, input: Input) throws -> ClaudeTaskResult<Output> {
        try MelodyWriter.candidates(plan, input: input)
    }
}
