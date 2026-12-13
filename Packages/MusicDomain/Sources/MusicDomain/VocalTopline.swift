import Foundation

// MARK: - 65 · Guide vocal (sketch voice)
//
// Tester feedback on build 64: "add vocals, at least as an option or a layer, to hear how the track sounds with a
// voice". An optional topline for a generated song, sung by the guide singer (`GuideVoice`: our own formant synth,
// a sketch voice, not a real singer and not AI). Off by default, so songs and tests without it do not change.
//
// The melody is singable: within a ninth, two-bar phrases with two beats to breathe after each, chord tones on the
// strong beats and at phrase ends, steps more than leaps. The verse sits low and starts off the beat; the chorus
// sits higher, starts on the beat with longer notes, and its first phrase comes back as the hook. Parts that repeat
// over the same chords sing the same line. Without words it sings neutral syllables ("loo", "la"…); with Claude's
// lyrics draft (Whole Song) it sings the words. Deterministic for a seed.

public enum VocalTopline {
    public enum Role: String, CaseIterable, Sendable { case verse, preChorus, chorus, bridge }

    /// A part that sings: the section's index and how it sings.
    public struct Part: Equatable, Sendable {
        public var section: Int
        public var role: Role
        public init(section: Int, role: Role) { self.section = section; self.role = role }
    }

    /// The widest a topline goes, lowest to highest note: a ninth (14 semitones).
    public static let span = 14
    /// The vocal track's level: over the generated lead (−6 dB) so the voice sits in front of the band.
    /// 66: −5 (was −4). After the per-voice trims (`VoiceLevel`) the voice measured 3.3–4.2 LU over the band; one dB
    /// less puts it 2.4–3.2 LU over, as `GuideVoice.faderOffsetDB` intends.
    public static let gain = -5.0

    /// The vocal track's name ("Guide vocal").
    public static var trackName: String { NSLocalizedString("Guide vocal", tableName: "Voice", comment: "Guide vocal: the track the sketch voice sings") }

    /// The neutral syllable a role sings when there are no words. Each starts with a consonant, so repeated
    /// notes are heard as notes; the app's lexicon sings "la" as in "lah".
    public static func syllable(for role: Role) -> String {
        switch role {
        case .verse: "loo"
        case .preChorus: "na"
        case .chorus: "la"
        case .bridge: "doo"
        }
    }

    // MARK: Parts and range

    /// The parts of a song that sing, by their names (`ArrangementDynamics.role`): verses, pre-choruses, choruses
    /// (a "Hook" too) and bridges; intros, outros and solos rest. A song with none of those sings every part.
    public static func parts(_ project: Project) -> [Part] {
        let count = project.sections.count
        var result: [Part] = []
        for (index, section) in project.sections.enumerated() where section.length >= barTicks {
            let name = section.name.lowercased()
            if ["solo", "соло", "instrumental", "инструментал"].contains(where: name.contains) { continue }
            switch ArrangementDynamics.role(of: section, index: index, count: count) {
            case .verse: result.append(Part(section: index, role: .verse))
            case .preChorus: result.append(Part(section: index, role: .preChorus))
            case .chorus: result.append(Part(section: index, role: .chorus))
            case .bridge: result.append(Part(section: index, role: .bridge))
            case .intro, .outro, .keep: continue
            }
        }
        if result.isEmpty {
            result = project.sections.indices.filter { project.sections[$0].length >= barTicks }.map { Part(section: $0, role: .verse) }
        }
        return result
    }

    /// Whole Song's sung parts with their roles (an intro, solo or outro the plan marks as sung sings as a verse).
    public static func parts(roles: [String], sings: [Bool]) -> [Part] {
        roles.indices.filter { sings.indices.contains($0) && sings[$0] }.map { Part(section: $0, role: role(named: roles[$0]) ?? .verse) }
    }

    /// A Whole Song role ("verse", "prechorus", "chorus", "bridge"); nil for parts that do not sing a topline.
    public static func role(named name: String) -> Role? {
        switch name {
        case "verse": .verse
        case "prechorus": .preChorus
        case "chorus": .chorus
        case "bridge": .bridge
        default: nil
        }
    }

    /// The singer's range: a ninth from the key's tonic (or its fifth) around C4, moved inside `limit` (Whole
    /// Song's vocal range); a narrower limit is used whole.
    public static func range(_ project: Project, within limit: ClosedRange<Int> = MelodyWriting.range) -> ClosedRange<Int> {
        let tonic = ((project.keyRoot % 12) + 12) % 12, dominant = (tonic + 7) % 12
        let low = (56...62).first { $0 % 12 == tonic } ?? (56...62).first { $0 % 12 == dominant } ?? 57
        guard limit.count > span else { return limit }
        let start = min(max(low, limit.lowerBound), limit.upperBound - span)
        return start...(start + span)
    }

    // MARK: Writing

    /// The topline of each part (ticks from the part's start), keyed by section index. Parts of the same role over
    /// the same chords sing the same line.
    public static func write(_ project: Project, parts: [Part], range: ClosedRange<Int>, seed: UInt64) -> [Int: [NoteEvent]] {
        var result: [Int: [NoteEvent]] = [:]
        var written: [(role: Role, length: Int, harmony: [[Int]], notes: [NoteEvent])] = []
        for part in parts where project.sections.indices.contains(part.section) {
            let section = project.sections[part.section]
            let chords = Arrangement.harmony(project, section: section)
            let harmony = signature(chords, length: section.length, project: project)
            if let same = written.first(where: { $0.role == part.role && $0.length == section.length && $0.harmony == harmony }) {
                result[part.section] = same.notes.map { note in var copy = note; copy.id = UUID(); return copy }
                continue
            }
            let notes = line(project, chords: chords, length: section.length, role: part.role, range: range,
                             seed: seed &* 0x9E37_79B9 &+ UInt64(written.count + 1) &* 7_919)
            written.append((part.role, section.length, harmony, notes))
            result[part.section] = notes
        }
        return result
    }

    /// Rhythms of a two-bar phrase in eighths (onset, length); every one ends by the second bar's third beat.
    static let verseRhythms: [[(Int, Int)]] = [
        [(1, 1), (2, 1), (3, 1), (4, 2), (6, 1), (7, 1), (8, 4)],
        [(0, 2), (2, 1), (3, 1), (4, 2), (6, 2), (8, 3)],
        [(0, 1), (1, 1), (2, 2), (4, 1), (5, 1), (6, 2), (8, 4)],
        [(2, 1), (3, 1), (4, 2), (6, 1), (7, 1), (8, 2), (10, 2)],
    ]
    static let chorusRhythms: [[(Int, Int)]] = [
        [(0, 2), (2, 2), (4, 3), (7, 1), (8, 4)],
        [(0, 3), (3, 1), (4, 2), (6, 2), (8, 4)],
        [(0, 2), (2, 2), (4, 3), (7, 1), (8, 4)],
        [(0, 1), (1, 1), (2, 2), (4, 2), (6, 2), (8, 4)],
    ]
    static let bridgeRhythms: [[(Int, Int)]] = [
        [(0, 4), (4, 2), (6, 2), (8, 4)],
        [(2, 2), (4, 2), (6, 1), (7, 1), (8, 4)],
    ]

    static func rhythm(_ role: Role, phrase: Int, offset: Int, bars: Int) -> [(Int, Int)] {
        guard bars >= 2 else {
            switch role {
            case .chorus: return [(0, 2), (2, 2), (4, 2)]
            case .bridge: return [(0, 2), (2, 4)]
            case .verse, .preChorus: return [(1, 1), (2, 1), (3, 1), (4, 2)]
            }
        }
        switch role {
        case .verse: return verseRhythms[(phrase + offset) % verseRhythms.count]
        case .preChorus: return verseRhythms[[3, 0][phrase % 2]]
        case .chorus: return chorusRhythms[phrase % chorusRhythms.count]
        case .bridge: return bridgeRhythms[(phrase + offset) % bridgeRhythms.count]
        }
    }

    /// The contour a phrase follows: where it starts, peaks (and when) and ends, as fractions of the role's window.
    static func contour(_ role: Role, phrase: Int) -> (start: Double, peak: Double, at: Double, end: Double) {
        switch role {
        case .verse: return phrase % 2 == 0 ? (0.35, 0.75, 0.6, 0.5) : (0.6, 0.45, 0.4, 0.1)
        case .preChorus: let lift = min(0.3, 0.15 * Double(phrase)); return (0.2 + lift, 0.6 + lift, 0.8, 0.55 + lift)
        case .chorus:
            switch phrase % 4 {
            case 0, 2: return (0.55, 1.0, 0.4, 0.6)
            case 1: return (0.7, 0.85, 0.3, 0.45)
            default: return (0.8, 0.6, 0.3, 0.05)
            }
        case .bridge: return phrase % 2 == 0 ? (0.5, 0.65, 0.5, 0.3) : (0.4, 0.7, 0.7, 0.5)
        }
    }

    /// The window of the range a role sings in: the verse low, the chorus high, the rest in the middle.
    static func window(_ role: Role, range: ClosedRange<Int>) -> ClosedRange<Int> {
        let low = range.lowerBound, high = range.upperBound
        let window: ClosedRange<Int> = switch role {
        case .verse: low...(low + 9)
        case .preChorus, .bridge: (low + 2)...(low + 11)
        case .chorus: (low + 4)...(low + span)
        }
        let from = min(max(window.lowerBound, low), high), to = max(min(window.upperBound, high), from)
        return from...to
    }

    static func line(_ project: Project, chords: [ChordEvent], length: Int, role: Role, range: ClosedRange<Int>, seed: UInt64) -> [NoteEvent] {
        var random = SeededRandom(seed: seed)
        let scale = project.pitchClasses
        let window = window(role, range: range)
        let ladder = window.filter { scale.contains($0 % 12) }
        guard ladder.count >= 3, length >= barTicks else { return [] }
        let eighth = barTicks / 8, phraseTicks = 2 * barTicks
        let offset = Int(random.next() % 4)
        let tonic = ((project.keyRoot % 12) + 12) % 12
        var phrases: [[NoteEvent]] = []
        var start = 0
        var previous: Int?
        while length - start >= barTicks {
            let number = phrases.count
            let bars = length - start >= phraseTicks ? 2 : 1
            let lastPhrase = length - start - bars * barTicks < barTicks
            // The hook comes back (the chorus's third phrase), and a long part sings its first four phrases again.
            var repeatOf: Int?
            if bars == 2 { repeatOf = role == .chorus && number % 4 == 2 ? 0 : number >= 4 ? number % 4 : nil }
            if let source = repeatOf, phrases.indices.contains(source), !phrases[source].isEmpty {
                let moved = phrases[source].map { note -> NoteEvent in
                    var copy = note
                    copy.id = UUID()
                    copy.tick = note.tick - source * phraseTicks + start
                    return copy
                }
                let refit = moved.enumerated().map { index, note -> NoteEvent in
                    var copy = note
                    let strong = (note.tick - start) % (barTicks / 2) == 0 || index == moved.count - 1
                    copy.pitch = fit(note.pitch, at: note.tick, strong: strong, chords: chords, project: project, window: window, ladder: ladder)
                    return copy
                }
                phrases.append(refit)
                previous = refit.last?.pitch
                start += phraseTicks
                continue
            }
            let notes = rhythm(role, phrase: number, offset: offset, bars: bars)
            let shape = contour(role, phrase: number)
            var phrase: [NoteEvent] = []
            for (index, (onset, eighths)) in notes.enumerated() {
                let tick = start + onset * eighth
                guard tick < length else { break }
                let strong = onset % 4 == 0
                let last = index == notes.count - 1
                let x = notes.count > 1 ? Double(index) / Double(notes.count - 1) : 0
                let level = x <= shape.at ? shape.start + (shape.peak - shape.start) * (shape.at > 0 ? x / shape.at : 1)
                    : shape.peak + (shape.end - shape.peak) * ((x - shape.at) / max(0.001, 1 - shape.at))
                let target = Double(window.lowerBound) + level * Double(window.upperBound - window.lowerBound)
                let tones = chordTones(chords, at: tick, project: project)
                let root = chordRoot(chords, at: tick, project: project)
                var pool = (strong || last) ? window.filter { tones.contains($0 % 12) } : allowed(ladder, tones: tones, scale: scale)
                if pool.isEmpty { pool = ladder }
                let afterRest = index == 0
                var best = pool[0], bestCost = Double.infinity
                for pitch in pool {
                    var cost = abs(Double(pitch) - target)
                    if let previous {
                        let leap = abs(pitch - previous)
                        if afterRest { cost += leap > 9 ? Double(leap - 9) : 0 }
                        else { cost += leap > 7 ? 10 + Double(leap) : leap > 4 ? Double(leap - 4) * 0.8 : 0 }
                        if pitch == previous { cost += 0.7 }
                    }
                    if last && (lastPhrase || role == .chorus && number % 4 == 3) {
                        if pitch % 12 == tonic { cost -= 1.5 } else if pitch % 12 == root { cost -= 1 }
                    }
                    cost += Double(random.next() % 100) / 250
                    if cost < bestCost { bestCost = cost; best = pitch }
                }
                previous = best
                let velocity = (strong ? 96 : 84) + (role == .chorus ? 6 : 0)
                phrase.append(NoteEvent(tick: tick, duration: max(1, min(eighths * eighth, length - tick)), pitch: best, velocity: velocity))
            }
            phrases.append(phrase)
            start += bars * barTicks
        }
        return Array(phrases.joined())
    }

    /// A repeated note moved onto the chords under it: a strong note to the nearest chord tone in the window, a
    /// weak one off a semitone clash with a chord tone outside the scale.
    static func fit(_ pitch: Int, at tick: Int, strong: Bool, chords: [ChordEvent], project: Project, window: ClosedRange<Int>, ladder: [Int]) -> Int {
        let tones = chordTones(chords, at: tick, project: project)
        let pool = strong ? window.filter { tones.contains($0 % 12) } : allowed(ladder, tones: tones, scale: project.pitchClasses)
        guard !pool.isEmpty, !pool.contains(pitch) else { return pitch }
        return pool.min { abs($0 - pitch) == abs($1 - pitch) ? $0 > $1 : abs($0 - pitch) < abs($1 - pitch) } ?? pitch
    }

    /// Scale notes a weak note may take: not a semitone from a chord tone the scale lacks (a borrowed chord).
    static func allowed(_ ladder: [Int], tones: Set<Int>, scale: Set<Int>) -> [Int] {
        let outside = tones.subtracting(scale)
        guard !outside.isEmpty else { return ladder }
        return ladder.filter { pitch in !outside.contains { tone in [1, 11].contains(((pitch - tone) % 12 + 12) % 12) } }
    }

    /// The chord under a tick: the one sounding, else the one starting within a beat (a stab after the downbeat),
    /// else the last before it; the key's triad when there are no chords.
    static func chord(_ chords: [ChordEvent], at tick: Int) -> Chord? {
        (chords.first { $0.tick <= tick && tick < $0.tick + $0.duration }
            ?? chords.first { $0.tick > tick && $0.tick - tick <= ppq }
            ?? chords.last { $0.tick <= tick }
            ?? chords.first)?.chord
    }

    /// The triad's pitch classes (root, third and fifth; sevenths and tensions left to the band).
    static func chordTones(_ chords: [ChordEvent], at tick: Int, project: Project) -> Set<Int> {
        guard let chord = chord(chords, at: tick) else {
            let root = ((project.keyRoot % 12) + 12) % 12
            return [root, (root + (project.minor ? 3 : 4)) % 12, (root + 7) % 12]
        }
        return Set(chord.effectiveIntervals.prefix(3).map { ((chord.root + $0) % 12 + 12) % 12 })
    }

    static func chordRoot(_ chords: [ChordEvent], at tick: Int, project: Project) -> Int {
        ((chord(chords, at: tick)?.root ?? project.keyRoot) % 12 + 12) % 12
    }

    /// The chords of a part, beat by beat, so parts with the same chords sing the same line.
    static func signature(_ chords: [ChordEvent], length: Int, project: Project) -> [[Int]] {
        stride(from: 0, to: length, by: ppq).map { chordTones(chords, at: $0, project: project).sorted() }
    }

    // MARK: Syllables and the track

    /// Notes with a syllable each.
    public static func sung(_ notes: [NoteEvent], syllable: String) -> [NoteEvent] {
        notes.map { note in var copy = note; copy.syllable = syllable; return copy }
    }

    /// Neutral syllables on the parts of a melody track that have no words (each pattern once): a part with any
    /// syllable keeps its words as they are.
    public static func fillSyllables(_ project: inout Project, track index: Int, roles: [Int: Role]) {
        guard project.tracks.indices.contains(index) else { return }
        var seen = Set<UUID>()
        for clip in project.tracks[index].clips where seen.insert(clip.patternID).inserted {
            guard let pattern = project.patterns.firstIndex(where: { $0.id == clip.patternID }) else { continue }
            let notes = project.patterns[pattern].notes ?? []
            guard !notes.isEmpty, !notes.contains(where: { $0.syllable != nil }) else { continue }
            let section = project.sections.lastIndex { $0.start <= clip.start }
            project.patterns[pattern].notes = sung(notes, syllable: syllable(for: section.flatMap { roles[$0] } ?? .verse))
        }
    }

    /// Makes a melody track the song's guide vocal: the guide singer sings it in front (`leadVocal`), with
    /// neutral syllables where it has no words, at the vocal level, with a little room of its own when the song
    /// has no studio room.
    public static func dress(_ project: inout Project, track index: Int, roles: [Int: Role]) {
        guard project.tracks.indices.contains(index), project.tracks[index].role == .melody else { return }
        fillSyllables(&project, track: index, roles: roles)
        let preset = project.tracks[index].guideVoice?.preset ?? .soft
        project.tracks[index].guideVoice = GuideVoiceSettings(enabled: true, preset: preset, leadVocal: true)
        project.tracks[index].gain = gain
        project.tracks[index].mute = false
        if project.studioMix == nil, (project.tracks[index].dynamics?.reverbSend ?? 0) == 0 {
            var dynamics = project.tracks[index].dynamics ?? TrackDynamics()
            dynamics.reverbSend = StudioRoom.little.send(for: AudioTrackKind.vocal)
            project.tracks[index].dynamics = dynamics
        }
    }

    /// Adds the guide vocal to a generated song: a melody track named "Guide vocal" with the topline of every
    /// part that sings, played by `sound` (the "oo" choir pad) wherever the guide singer has not rendered it yet.
    /// Returns its index, or nil when the song has no room for a track or nothing to sing over.
    @discardableResult
    public static func add(to project: inout Project, seed: UInt64, sound: SampleAsset? = nil) -> Int? {
        guard project.tracks.count < 8 else { return nil }
        let parts = parts(project)
        let lines = write(project, parts: parts, range: range(project), seed: seed)
        guard lines.values.contains(where: { !$0.isEmpty }) else { return nil }
        var track = Track(role: .melody)
        track.name = trackName
        track.instrumentSample = sound
        for index in lines.keys.sorted() {
            guard let notes = lines[index], !notes.isEmpty else { continue }
            let section = project.sections[index]
            let pattern = Pattern(length: section.length, notes: notes)
            project.patterns.append(pattern)
            track.clips.append(Clip(patternID: pattern.id, start: section.start, length: section.length))
        }
        project.tracks.append(track)
        let index = project.tracks.count - 1
        dress(&project, track: index, roles: Dictionary(parts.map { ($0.section, $0.role) }, uniquingKeysWith: { first, _ in first }))
        return index
    }

    /// The "oo" choir pad the guide vocal plays before (and without) the guide singer, made once.
    public static func choirPad() throws -> (asset: SampleAsset, data: Data) {
        if let made = madePad { return made }
        throw SampleError.unavailable
    }
    private static let madePad: (asset: SampleAsset, data: Data)? = try? FactorySynth.choir.asset()
}
