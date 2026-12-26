import Foundation

// MARK: - 66 · K: the first sound, song starters, starter progressions, section skipping and Capture
//
// The December 2026 guidelines report («Онбординг и пустые состояния», plan P1/P2): the first run opens on a
// playing loop instead of a form, four starters are one tap away, an empty part offers progressions to hear,
// the lock screen skips by section while the song plays, and played keys can be kept after the fact
// ("Capture", as in Ableton Note). Everything here is local, editable music: none of it is model-generated.

/// One of the four song starters ("Pop in four chords", "Lo-fi", "12-bar blues", "Ballad"): chords, a beat and
/// the root bass in a comfortable key, ready to play and change.
public enum SongStarter: String, CaseIterable, Sendable, Identifiable {
    case popFour, lofi, blues12, ballad
    public var id: String { rawValue }

    /// English key; the app translates it (table `Onboarding`).
    public var title: String {
        switch self {
        case .popFour: "Pop in four chords"
        case .lofi: "Lo-fi"
        case .blues12: "12-bar blues"
        case .ballad: "Ballad"
        }
    }
    /// Roman numerals of the progression, as the card shows them.
    public var numerals: String {
        switch self {
        case .popFour: "I–V–vi–IV"
        case .lofi: "Imaj7–vi7–ii7–V7"
        case .blues12: "I7–IV7–I7–V7"
        case .ballad: "I–V–vi–iii–IV–I–IV–V"
        }
    }
    public var symbol: String {
        switch self {
        case .popFour: "square.grid.3x3"
        case .lofi: "moon.stars"
        case .blues12: "guitars"
        case .ballad: "heart"
        }
    }
    /// A key that sits well for voices and guitars: C, F, A and G major.
    public var keyRoot: Int {
        switch self {
        case .popFour: 0
        case .lofi: 5
        case .blues12: 9
        case .ballad: 7
        }
    }
    public var bpm: Double {
        switch self {
        case .popFour: 100
        case .lofi: 80
        case .blues12: 96
        case .ballad: 72
        }
    }
    /// 84 · Whose recorded instruments, room and feel it starts with ("Sound for new songs"). All of them are inside the app: the
    /// first sound anybody hears must not wait for a pack. Until 84 the bass was the synthesized one.
    public var genre: BeatPreset.Genre { self == .lofi ? .lofi : .pop }
    /// One chord a bar: (semitones above the key, quality).
    public var bars: [(offset: Int, quality: Quality)] {
        switch self {
        case .popFour: [(0, .major), (7, .major), (9, .minor), (5, .major)]
        case .lofi: [(0, .maj7), (9, .m7), (2, .m7), (7, .seventh)]
        case .blues12: [(0, .seventh), (0, .seventh), (0, .seventh), (0, .seventh),
                        (5, .seventh), (5, .seventh), (0, .seventh), (0, .seventh),
                        (7, .seventh), (5, .seventh), (0, .seventh), (7, .seventh)]
        case .ballad: [(0, .major), (7, .major), (9, .minor), (4, .minor), (5, .major), (0, .major), (5, .major), (7, .major)]
        }
    }
}

public enum SongStarters {
    /// Pads of the starter kit: 0 kick, 1 snare, 2 closed hat (as in `Project.demo()`).
    static let kick = 0, snare = 1, hat = 2

    /// The starter as a normal project: one part with a chord a bar, its beat and the root bass. `name` empty keeps
    /// the starter's English title (the app passes the translated one).
    public static func make(_ starter: SongStarter, name: String = "", keyRoot: Int? = nil) throws -> Project {
        let root = ((keyRoot ?? starter.keyRoot) % 12 + 12) % 12
        let bars = starter.bars
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var project = try ProjectTemplates.make(name: title.isEmpty ? starter.title : title, bpm: starter.bpm, root: root,
                                                minor: false, bars: bars.count, template: .empty)
        project.patterns[0].chords = bars.enumerated().map { index, bar in
            ChordEvent(tick: index * barTicks, chord: Chord(root: (root + bar.offset) % 12, quality: bar.quality))
        }
        project.patterns[1].drums = (0..<bars.count).flatMap { beat(starter, bar: $0) }
        project.tracks.append(Track(role: .bass))
        try project.validate()
        return project
    }

    /// One bar of the starter's beat, at song ticks.
    static func beat(_ starter: SongStarter, bar: Int) -> [DrumEvent] {
        let start = bar * barTicks, eighth = ppq / 2
        var hits: [DrumEvent] = []
        func add(_ tick: Int, _ pad: Int, _ velocity: Int = 100) { hits.append(DrumEvent(tick: start + tick, pad: pad, velocity: velocity)) }
        switch starter {
        case .popFour:
            add(0, kick); add(2 * ppq, kick); add(ppq, snare); add(3 * ppq, snare)
            for step in 0..<8 { add(step * eighth, hat, step % 2 == 0 ? 80 : 64) }
        case .lofi:
            // Laid back: the kick on one and the "and" of two, soft offbeat hats.
            add(0, kick, 96); add(ppq + eighth, kick, 84); add(ppq, snare, 88); add(3 * ppq, snare, 88)
            for step in 0..<8 { add(step * eighth, hat, step % 2 == 0 ? 60 : 44) }
        case .blues12:
            add(0, kick); add(2 * ppq, kick); add(ppq, snare); add(3 * ppq, snare)
            for beat in 0..<4 { add(beat * ppq, hat, 76) }
        case .ballad:
            // Half time: the kick on one, the snare on three, quiet quarter hats.
            add(0, kick, 92); add(2 * ppq, snare, 84)
            for beat in 0..<4 { add(beat * ppq, hat, 56) }
        }
        return hits
    }
}

/// Two or three progressions an empty part offers ("teach by doing"): a tap writes them, a chord a bar, through
/// the part, in the song's key.
public struct StarterProgression: Sendable, Identifiable, Equatable {
    public let id: String
    /// Roman numerals, e.g. "I–V–vi–IV".
    public let numerals: String
    let degrees: [(offset: Int, quality: Quality)]
    public static func == (a: StarterProgression, b: StarterProgression) -> Bool { a.id == b.id }

    public static let major: [StarterProgression] = [
        .init(id: "pop", numerals: "I–V–vi–IV", degrees: [(0, .major), (7, .major), (9, .minor), (5, .major)]),
        .init(id: "sad-pop", numerals: "vi–IV–I–V", degrees: [(9, .minor), (5, .major), (0, .major), (7, .major)]),
        .init(id: "fifties", numerals: "I–vi–IV–V", degrees: [(0, .major), (9, .minor), (5, .major), (7, .major)]),
    ]
    public static let minor: [StarterProgression] = [
        .init(id: "epic", numerals: "i–VI–III–VII", degrees: [(0, .minor), (8, .major), (3, .major), (10, .major)]),
        .init(id: "drive", numerals: "i–iv–VII–III", degrees: [(0, .minor), (5, .minor), (10, .major), (3, .major)]),
        .init(id: "andalusian", numerals: "i–VII–VI–V", degrees: [(0, .minor), (10, .major), (8, .major), (7, .major)]),
    ]
    /// The three progressions for a key.
    public static func offered(minor: Bool) -> [StarterProgression] { minor ? Self.minor : Self.major }

    /// The chords in a key, a bar each.
    public func chords(keyRoot: Int) -> [Chord] {
        let root = (keyRoot % 12 + 12) % 12
        return degrees.map { Chord(root: (root + $0.offset) % 12, quality: $0.quality) }
    }
    /// "C · G · Am · F", spelled in the key.
    public func label(keyRoot: Int, minor: Bool) -> String {
        chords(keyRoot: keyRoot).map { MusicalNotation.chordSymbol($0, keyRoot: keyRoot, minor: minor) }.joined(separator: " · ")
    }
    /// Writes the progression through the part (a chord a bar, repeated to its end); one undoable edit for the app.
    public func apply(to project: inout Project, sectionID: UUID) throws {
        let slots = chords(keyRoot: project.keyRoot).map { BackingEditor.ChordSlot($0, beats: 4) }
        try BackingEditor.writeChords(slots, sectionID: sectionID, fill: true, in: &project)
    }
}

/// 84 · Levels worked out in advance for the music the app itself begins with (`AutoLevels.measure` on the recorded instruments inside the
/// app, at a new song's −6 dB faders and −3 dB master): the first loop anybody hears can neither wait for them nor play some 18 dB quieter
/// than the next song. Measure them again when one of these recordings or the balance of `AutoMix` changes.
public struct KnownLevels: Equatable, Sendable {
    /// What the tracks play, in order, and where their faders go, dB.
    public var sounds: [String]
    public var faders: [Double]
    /// The master's lift, dB, and the song after it.
    public var gainDB: Double
    public var measured: MasteringMeasurement

    init(_ sounds: [String], faders: [Double], gainDB: Double, lufs: Double, before: Double, range: Double, correlation: Double) {
        self.sounds = sounds; self.faders = faders; self.gainDB = gainDB
        measured = MasteringMeasurement(revision: 0, integratedLUFS: lufs, truePeakDBTP: -1.4, loudnessRange: range, correlation: correlation,
                                        loudestTick: 0, matchDB: lufs - before)
    }

    /// Puts the levels on a song that plays those sounds and stands as it was written; false leaves it as it is. `revision`: the one the
    /// song is saved with.
    @discardableResult public func apply(to project: inout Project, revision: Int) -> Bool {
        guard AutoMaster.wants(project), project.tracks.map({ $0.studioSound ?? "" }) == sounds, project.master == AutoLevels.startingMasterDB,
              project.tracks.allSatisfy({ $0.gain == Track(role: $0.role).gain }) else { return false }
        for index in project.tracks.indices { project.tracks[index].gain = faders[index] }
        project.master = AutoLevels.masterCeilingDB
        var known = measured
        known.revision = revision
        project.mastering = Mastering(target: .custom, customLUFS: AutoMaster.targetLUFS, glue: .medium, gainDB: gainDB, measured: known)
        project.normalizeSchema()
        return true
    }

    /// The example song.
    public static let example = KnownLevels(["piano-v2", "kit-studio", "bass-finger"], faders: [-10.5, -6, 6], gainDB: 18, lufs: -15.2, before: -31.1, range: 2.5, correlation: 0.98)
}

public extension SongStarter {
    /// 84 · See `KnownLevels`.
    var levels: KnownLevels {
        let pop = ["piano-v2", "kit-studio", "bass-finger"], lofi = ["rhodes", "kit-lofi", "upright-pizz"]
        switch self {
        case .popFour: return KnownLevels(pop, faders: [-11.2, -3.9, 6], gainDB: 18, lufs: -15.4, before: -30.7, range: 2.6, correlation: 0.97)
        case .lofi: return KnownLevels(lofi, faders: [0, 4.1, 6], gainDB: 16.7, lufs: -15.5, before: -29.8, range: 1.5, correlation: 0.91)
        case .blues12: return KnownLevels(pop, faders: [-14.6, -2.5, 6], gainDB: 17.1, lufs: -15, before: -29.4, range: 2.7, correlation: 0.97)
        case .ballad: return KnownLevels(pop, faders: [-11.8, 1.9, 6], gainDB: 18, lufs: -16, before: -31.5, range: 6.3, correlation: 0.96)
        }
    }
}

/// How the app opens after its first bootstrap: on the studio as it was, on the welcome sheet (asked for), or on
/// the starter loop already playing (the first run). The welcome sheet is a form; the first run is not.
public enum FirstRunPolicy {
    public enum Opening: Equatable, Sendable {
        case studio
        case welcomeSheet
        /// The first run: the loop plays at once unless that would cut into another app's audio, VoiceOver
        /// speech or an error notice (then the card offers Play).
        case playingLoop(autoplay: Bool)
    }
    public struct Context: Equatable, Sendable {
        public var welcomeCompleted: Bool
        /// Production, or a UI test that asks for the real behaviour (`--respect-welcome`, `--first-run`).
        public var respectsWelcome: Bool
        /// A UI test that asks for the welcome sheet itself (`--show-welcome`, the 60 path).
        public var showWelcome: Bool
        public var otherAudioPlaying: Bool
        public var voiceOverRunning: Bool
        /// A bootstrap or audio error is on screen: its recovery must stay visible.
        public var notice: Bool
        /// The library holds at most the song made at bootstrap. Someone with songs of their own (an update from a
        /// build before the welcome) opens on their work, never on music they did not start.
        public var freshLibrary: Bool
        public init(welcomeCompleted: Bool, respectsWelcome: Bool, showWelcome: Bool = false, otherAudioPlaying: Bool = false,
                    voiceOverRunning: Bool = false, notice: Bool = false, freshLibrary: Bool = true) {
            self.welcomeCompleted = welcomeCompleted; self.respectsWelcome = respectsWelcome; self.showWelcome = showWelcome
            self.otherAudioPlaying = otherAudioPlaying; self.voiceOverRunning = voiceOverRunning; self.notice = notice
            self.freshLibrary = freshLibrary
        }
    }

    public static func opening(_ context: Context) -> Opening {
        if context.notice { return .studio }
        if context.showWelcome { return .welcomeSheet }
        guard context.respectsWelcome, !context.welcomeCompleted, context.freshLibrary else { return .studio }
        return .playingLoop(autoplay: !context.otherAudioPlaying && !context.voiceOverRunning)
    }
}

/// 66 · Next and previous section from the lock screen, Control Center and headphones while the song plays.
public enum SectionNavigation {
    /// The index of the section that holds `tick` (the last one past the end, the first before the start).
    public static func index(at tick: Int, in sections: [Section]) -> Int? {
        guard !sections.isEmpty else { return nil }
        if let found = sections.lastIndex(where: { $0.start <= tick }) { return found }
        return 0
    }
    /// The section a skip lands on. Forward: the next section (none after the last). Back: the start of the current
    /// section when the playhead is more than `restart` ticks into it (a music player's "previous"), else the
    /// section before it (the first stays the first).
    public static func target(from tick: Int, step: Int, sections: [Section], restart: Int = barTicks) -> Int? {
        guard let current = index(at: tick, in: sections) else { return nil }
        if step > 0 { return current + 1 < sections.count ? current + 1 : nil }
        if tick - sections[current].start > restart { return current }
        return max(0, current - 1)
    }
}

/// 66 · Capture (Ableton Note): the keys played without Record during the last minutes, kept after the fact.
/// A note carries the time it began and ended (seconds on one monotonic clock) and, while the transport ran,
/// its song tick; a capture lays the most recent notes into a part as one undoable edit.
public struct NoteCaptureBuffer: Sendable {
    public struct Note: Equatable, Sendable {
        public var pitch: Int
        public var velocity: Int
        public var start: Double
        public var end: Double
        /// The song tick at the note's start while the transport played; nil when it was stopped.
        public var tick: Int?
        public init(pitch: Int, velocity: Int, start: Double, end: Double, tick: Int?) {
            self.pitch = pitch; self.velocity = velocity; self.start = start; self.end = end; self.tick = tick
        }
    }
    /// How long played notes are kept: five minutes.
    public static let retention: Double = 300
    public let capacity: Int
    public private(set) var notes: [Note] = []
    private var held: [Int: Note] = [:]

    public init(capacity: Int = 4096) { self.capacity = max(1, capacity) }

    public var isEmpty: Bool { notes.isEmpty && held.isEmpty }

    /// A key went down (`down`) or up at `time`; `tick` is the song position while the transport plays.
    public mutating func receive(pitch: Int, down: Bool, velocity: Int = 100, time: Double, tick: Int?) {
        guard (0...127).contains(pitch), time.isFinite else { return }
        if down {
            if let open = held.removeValue(forKey: pitch) { keep(Note(pitch: pitch, velocity: open.velocity, start: open.start, end: time, tick: open.tick)) }
            held[pitch] = Note(pitch: pitch, velocity: min(127, max(1, velocity)), start: time, end: time, tick: tick)
        } else if var open = held.removeValue(forKey: pitch) {
            open.end = max(open.start, time)
            keep(open)
        }
        prune(now: time)
    }

    /// Notes still held end now; keys left down when the keyboard closes.
    public mutating func releaseAll(at time: Double) {
        for (_, var open) in held { open.end = max(open.start, time); keep(open) }
        held = [:]
    }

    /// Forgets everything (after a capture, or for another part).
    public mutating func clear() { notes = []; held = [:] }

    private mutating func keep(_ note: Note) {
        notes.append(note)
        if notes.count > capacity { notes.removeFirst(notes.count - capacity) }
    }

    private mutating func prune(now: Double) {
        guard let first = notes.first, now - first.end > Self.retention else { return }
        notes.removeAll { now - $0.end > Self.retention }
    }

    /// The notes of the last `seconds` up to the last key played (held notes end at `now`), laid into a part `length` ticks
    /// long that starts at song tick `partStart`. Notes played over the running transport keep their place in
    /// the part (a loop pass wraps); a later pass replaces an earlier note of the same pitch on the same tick.
    /// Notes played with the transport stopped start the part and follow at `bpm`. Durations follow `bpm`.
    public func capture(lastSeconds seconds: Double, now: Double, bpm: Double, partStart: Int, length: Int) -> [NoteEvent] {
        guard seconds > 0, bpm.isFinite, bpm > 0, length > 0 else { return [] }
        let ticksPerSecond = bpm * Double(ppq) / 60
        // 85: the pass ends with the last key played, not with the tap on the button. After a pause longer than the part the button did nothing.
        guard let last = (notes.map(\.start) + held.values.map(\.start)).filter({ $0 <= now }).max() else { return [] }
        var recent = notes.filter { last - $0.start < seconds && $0.start <= now }
        for open in held.values where last - open.start < seconds { var closed = open; closed.end = now; recent.append(closed) }
        recent.sort { $0.start < $1.start }
        guard !recent.isEmpty else { return [] }
        let firstFree = recent.first { $0.tick == nil }?.start
        var placed: [String: NoteEvent] = [:]
        for note in recent {
            let local: Int
            if let tick = note.tick {
                local = ((tick - partStart) % length + length) % length
            } else {
                guard let firstFree else { continue }
                let offset = Int(((note.start - firstFree) * ticksPerSecond).rounded())
                guard offset < length else { continue }
                local = offset
            }
            let duration = max(1, min(length - local, Int(((note.end - note.start) * ticksPerSecond).rounded())))
            placed["\(note.pitch):\(local)"] = NoteEvent(tick: local, duration: duration, pitch: note.pitch, velocity: note.velocity)
        }
        return placed.values.sorted { ($0.tick, $0.pitch) < ($1.tick, $1.pitch) }
    }

    /// Seconds in `bars` bars at `bpm` (a capture's window: the last pass of a part).
    public static func seconds(bars: Int, bpm: Double) -> Double {
        guard bpm.isFinite, bpm > 0 else { return 0 }
        return Double(max(1, bars) * barTicks) / Double(ppq) * 60 / bpm
    }
}
