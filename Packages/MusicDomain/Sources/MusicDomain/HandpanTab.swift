import Foundation

/// 76 · Handpan tab: the fields of a pan numbered the way players read them. The ding is "D",
/// the tone fields 1…N from the lowest note up (the notes of `Project.instrumentPitches`, ding
/// first), the underside notes "B1"…. The chord line and the generators below speak in these
/// numbers, so a tab is the same on the round map, in the chord strip and in the grid.
public enum HandpanTab {
    /// The label of field `index` of a pan whose ding is index 0.
    public static func label(_ index: Int) -> String { index == 0 ? "D" : String(index) }

    /// The label of underside note `index` (0-based): "B1", "B2"….
    public static func undersideLabel(_ index: Int) -> String { "B\(index + 1)" }

    /// The labels of every field of `notes` (ding first).
    public static func labels(_ notes: [Int]) -> [String] { notes.indices.map(label) }

    static func pc(_ value: Int) -> Int { (value % 12 + 12) % 12 }

    /// Field indexes (ascending) that carry a tone of the chord. The ding counts when its note is in the chord.
    public static func chordFields(_ highlight: ChordTones.Highlight, notes: [Int]) -> [Int] {
        notes.indices.filter { highlight.contains(notes[$0]) }
    }

    /// "D 1 2 4 6 8": the tab of a chord on this pan; empty when the pan has none of its notes.
    public static func line(_ highlight: ChordTones.Highlight, notes: [Int]) -> String {
        chordFields(highlight, notes: notes).map(label).joined(separator: " ")
    }

    /// The field whose note is `pitch` (the lowest one when the pan repeats a note); nil when the pan lacks it.
    public static func field(for pitch: Int, notes: [Int]) -> Int? { notes.firstIndex(of: pitch) }

    /// The field closest to `pitch` by pitch class, then by distance; nil only for an empty pan.
    public static func nearestField(to pitch: Int, notes: [Int]) -> Int? {
        guard !notes.isEmpty else { return nil }
        if let exact = notes.firstIndex(of: pitch) { return exact }
        return notes.indices.min { a, b in
            let da = abs(notes[a] - pitch), db = abs(notes[b] - pitch)
            return da == db ? a < b : da < db
        }
    }

    /// The tab of written notes: each pitch as its field label, "·" for a pitch the pan lacks.
    public static func tab(of pitches: [Int], notes: [Int]) -> [String] {
        pitches.map { pitch in field(for: pitch, notes: notes).map(label) ?? "·" }
    }

    /// The chord at `tick` and the next distinct chords that follow it (a repeated chord is one).
    public static func now(_ timeline: [ChordTones.Span], tick: Int, next count: Int = 3) -> (current: ChordTones.Span?, next: [ChordTones.Span]) {
        guard let current = ChordTones.span(at: tick, in: timeline) else { return (nil, []) }
        var upcoming: [ChordTones.Span] = []
        var previous = current
        for span in timeline where span.range.lowerBound >= current.range.upperBound {
            if span.chord == previous.chord && span.transpose == previous.transpose { previous = span; continue }
            upcoming.append(span); previous = span
            if upcoming.count == count { break }
        }
        return (current, upcoming)
    }

    /// The root of a chord as a pan field label ("D", "3"…), when the pan carries the root; else the first chord field.
    public static func rootField(_ highlight: ChordTones.Highlight, notes: [Int]) -> Int? {
        notes.indices.first { highlight.isRoot(notes[$0]) } ?? chordFields(highlight, notes: notes).first
    }
}

// MARK: - Patterns and links

/// 76 · Short ideas for a handpan: a bar of fields over one chord ("pattern") and a two to four
/// note bridge from one chord to the next ("link"). Everything is chosen from the fields of the
/// player's own pan, so every note is one that exists on the instrument. Deterministic for a seed.
public enum HandpanPatterns {
    /// The shapes a pattern can take. Each reads differently, so a player can leave the usual four-chord strum.
    public enum Shape: String, CaseIterable, Sendable {
        case climb, fall, pendulum, dingPulse, roll, answer, skip, sparse, wave

        public var title: String {
            switch self {
            case .climb: "Climb"
            case .fall: "Fall"
            case .pendulum: "Pendulum"
            case .dingPulse: "Ding pulse"
            case .roll: "Roll"
            case .answer: "Call and answer"
            case .skip: "Skip"
            case .sparse: "Sparse"
            case .wave: "Wave"
            }
        }
    }

    /// One step of an eighth-note bar: a field index (0 = ding), or nil for a rest.
    public struct Step: Equatable, Sendable {
        public let field: Int?
        public let accent: Bool
    }

    public struct Pattern: Equatable, Sendable {
        public let shape: Shape
        /// Eight eighth-note steps (one 4/4 bar).
        public let steps: [Step]
        /// The tab as a player reads it: "D 1 · 4 · 6 4 3" ("·" is a rest).
        public var tab: String { steps.map { $0.field.map(HandpanTab.label) ?? "·" }.joined(separator: " ") }
        /// The fields that sound, in order.
        public var fields: [Int] { steps.compactMap(\.field) }
    }

    /// A short bridge into the next chord: fields in order, the last one a chord tone of the target.
    public struct Link: Equatable, Sendable {
        public let fields: [Int]
        public var tab: String { fields.map(HandpanTab.label).joined(separator: " ") }
    }

    static func mix(_ seed: UInt64, _ salt: UInt64) -> UInt64 {
        var z = seed &+ salt &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// The fields the shapes draw from: the chord's own fields (lowest first), else the pan's scale fields near the root.
    static func palette(_ chord: ChordTones.Highlight, notes: [Int]) -> [Int] {
        let own = HandpanTab.chordFields(chord, notes: notes)
        if own.count >= 3 { return own }
        // A pan with almost none of this chord (an out-of-scale chord): lean on the root's neighbours.
        guard let root = HandpanTab.nearestField(to: notes.first(where: { chord.isRoot($0) }) ?? notes.first ?? 0, notes: notes) else { return own }
        return Array(Set(own + [root - 1, root, root + 1, root + 2].filter { notes.indices.contains($0) })).sorted()
    }

    /// One pattern of `shape` over `chord` on a pan with `notes` (ding first).
    public static func pattern(_ shape: Shape, chord: ChordTones.Highlight, notes: [Int], seed: UInt64 = 0) -> Pattern? {
        let pool = palette(chord, notes: notes)
        guard pool.count >= 2 else { return nil }
        let up = pool, down = Array(pool.reversed())
        let r = mix(seed, 0xA11)
        func at(_ list: [Int], _ i: Int) -> Int { list[((i % list.count) + list.count) % list.count] }
        let offset = Int(r % UInt64(pool.count))
        var steps: [Step?] = Array(repeating: nil, count: 8)
        func put(_ index: Int, _ field: Int?, accent: Bool = false) { steps[index] = field.map { Step(field: $0, accent: accent) } }

        switch shape {
        case .climb:
            for i in 0..<8 { put(i, at(up, i + offset), accent: i % 4 == 0) }
        case .fall:
            for i in 0..<8 { put(i, at(down, i + offset), accent: i % 4 == 0) }
        case .pendulum:
            // Low, high, low, high… the first and last tone of the chord, with the middle tones answering.
            let low = pool.first!, high = pool.last!, mid = at(pool, 1 + offset % max(1, pool.count - 2))
            for i in 0..<8 { put(i, i % 2 == 0 ? low : (i % 4 == 1 ? high : mid), accent: i % 4 == 0) }
        case .dingPulse:
            // The ding (or the lowest tone) on every beat, a chord tone answering between.
            let base = pool.contains(0) ? 0 : pool.first!
            let others = pool.filter { $0 != base }
            for i in 0..<8 { put(i, i % 2 == 0 ? base : at(others, i / 2 + offset), accent: i % 4 == 0) }
        case .roll:
            // Rapid hand-to-hand: pairs of neighbouring tones, rising by a chord tone each beat.
            for beat in 0..<4 {
                let a = at(up, beat + offset), b = at(up, beat + offset + 1)
                put(beat * 2, a, accent: beat % 2 == 0); put(beat * 2 + 1, b)
            }
        case .answer:
            // Two bars of conversation in one: three notes up, a rest, the same answered lower.
            put(0, at(up, offset), accent: true); put(1, at(up, offset + 1)); put(2, at(up, offset + 2))
            put(4, at(down, offset), accent: true); put(5, at(down, offset + 1)); put(6, at(down, offset + 2))
        case .skip:
            // Alternate tones with skips: 1 3 2 4 …, an arpeggio that does not run in a straight line.
            let order = [0, 2, 1, 3, 2, 4, 3, 5]
            for i in 0..<8 { put(i, at(up, order[i] + offset), accent: i % 4 == 0) }
        case .sparse:
            // Space: a deep note, a breath, one or two answers. Fits a quiet verse.
            put(0, pool.first!, accent: true); put(3, at(up, 1 + offset)); put(6, at(up, 2 + offset))
        case .wave:
            // Up two, down one: a slow wave through the chord's fields.
            let order = [0, 1, 2, 1, 2, 3, 2, 1]
            for i in 0..<8 { put(i, at(up, order[i] + offset), accent: i % 4 == 0) }
        }
        return Pattern(shape: shape, steps: steps.map { $0 ?? Step(field: nil, accent: false) })
    }

    /// `count` patterns of different shapes, none of the `avoiding` shapes while others remain.
    public static func suggestions(chord: ChordTones.Highlight, notes: [Int], count: Int = 4, seed: UInt64 = 0, avoiding: [Shape] = []) -> [Pattern] {
        let fresh = Shape.allCases.filter { !avoiding.contains($0) }
        // Rotate the fresh shapes by the seed so two requests differ; the shapes just used come last, only as filler.
        let start = fresh.isEmpty ? 0 : Int(mix(seed, 0xB22) % UInt64(fresh.count))
        let rotated = Array(fresh[start...]) + Array(fresh[..<start]) + Shape.allCases.filter { avoiding.contains($0) }
        var result: [Pattern] = []
        for shape in rotated {
            if let pattern = pattern(shape, chord: chord, notes: notes, seed: mix(seed, UInt64(result.count) &+ 3)) { result.append(pattern) }
            if result.count == count { break }
        }
        return result
    }

    /// A bridge from `from` into `to`: a scale-step walk over the pan's fields that lands on a tone of `to`.
    public static func link(from: ChordTones.Highlight, to: ChordTones.Highlight, notes: [Int], seed: UInt64 = 0) -> Link? {
        let fromFields = HandpanTab.chordFields(from, notes: notes)
        let toFields = HandpanTab.chordFields(to, notes: notes)
        guard let start = fromFields.last ?? fromFields.first, !toFields.isEmpty else { return nil }
        // Land on the target tone nearest the start (ties by seed), then walk there field by field.
        let candidates = toFields.sorted { abs($0 - start) < abs($1 - start) }
        let landing = candidates[Int(mix(seed, 0xC33) % UInt64(min(2, candidates.count)))]
        // The scale-step path from the start to the landing; the bridge is its last three fields (a longer way leaps in).
        let direction = landing >= start ? 1 : -1
        var path: [Int] = []
        var position = start
        while position != landing { position += direction; path.append(position) }
        var walk = Array(path.suffix(3))
        // Already next door (or the same field): add a pickup from the other side so the bridge is more than one note.
        if walk.count < 2 {
            let pickup = landing + (landing + 1 < notes.count && mix(seed, 0xD44) % 2 == 0 ? 1 : (landing > 0 ? -1 : 1))
            if notes.indices.contains(pickup), pickup != landing { walk = [pickup, landing] } else { walk = [landing] }
        }
        guard walk.last == landing else { return nil }
        return Link(fields: walk)
    }

    /// The eighth-note pitches of a pattern's sounding steps, for audition and writing.
    public static func pitches(_ pattern: Pattern, notes: [Int]) -> [(step: Int, pitch: Int, accent: Bool)] {
        pattern.steps.enumerated().compactMap { index, step in
            guard let field = step.field, notes.indices.contains(field) else { return nil }
            return (index, notes[field], step.accent)
        }
    }

    // MARK: Writing

    /// Writes `pattern` onto `track` at `bar`, one bar long, replacing what that bar held on the track.
    /// The caller wraps this in one history edit.
    public static func write(_ pattern: Pattern, notes pan: [Int], track trackID: UUID, bar: Int, in project: inout Project) throws {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }), project.tracks[index].role != .drums else { throw MusicError.invalidProject }
        let span = (bar * barTicks)..<((bar + 1) * barTicks)
        guard span.lowerBound >= 0, span.upperBound <= project.length else { throw MusicError.invalidProject }
        let range = SongEditor.isolationRange(project, track: index, requested: span)
        let patternIndex = try SongEditor.isolate(&project, track: index, range: range)
        var target = project.patterns[patternIndex]
        let base = range.lowerBound
        let eighth = ppq / 2
        var written: [NoteEvent] = []
        for hit in pitches(pattern, notes: pan) {
            var note = NoteEvent(tick: span.lowerBound + hit.step * eighth - base, duration: eighth, pitch: hit.pitch, velocity: hit.accent ? 104 : 86)
            note.duration = min(note.duration, target.length - note.tick)
            if note.duration > 0 { written.append(note) }
        }
        target.notes = (target.notes ?? []).filter { !span.contains($0.tick + base) } + written
        guard target.notes!.count <= 4096 else { throw MusicError.tooDense }
        target.notes!.sort { ($0.tick, $0.pitch) < ($1.tick, $1.pitch) }
        project.patterns[patternIndex] = target
        try project.validate()
    }
}

// MARK: - Chord ideas

/// 76 · Four-chord loops drawn from the chords a pan's scale really contains, away from the usual
/// I–V–vi–IV. A pan player who wants a new progression gets ones that fit the instrument.
public enum HandpanIdeas {
    public struct Idea: Equatable, Sendable {
        public let chords: [Chord]
        /// Scale-degree numbers of the roots ("1 4 6 5"), for a quick read.
        public let degrees: [Int]
    }

    /// The overused loop's degrees; ideas never repeat it when another loop is available.
    static let usual: [[Int]] = [[1, 5, 6, 4], [1, 4, 5, 1], [6, 4, 1, 5], [1, 6, 4, 5]]

    public static func progressions(_ project: Project, count: Int = 4, seed: UInt64 = 0) -> [Idea] {
        let palette = ScaleChords.palette(project)
        let roots = project.scaleIntervals.map { (project.keyRoot + $0) % 12 }
        guard roots.count >= 5 else { return [] }
        // One chord per scale degree (first quality that fits), as the chord strip does.
        let perDegree: [Chord?] = roots.map { root in palette.first { $0.root == root } }
        let degrees = roots.indices.filter { perDegree[$0] != nil }
        guard degrees.count >= 4 else { return [] }
        var ideas: [Idea] = []
        var seen: Set<[Int]> = Set(usual)
        var salt: UInt64 = 1
        var attempts = 0
        while ideas.count < count, attempts < 400 {
            attempts += 1
            let r = HandpanPatterns.mix(seed, salt); salt += 1
            // Start on the tonic or the degree a third above (the relative), then three other distinct degrees.
            var picks = [degrees[0]]
            if r % 3 == 0, degrees.count > 2 { picks = [degrees[2 % degrees.count]] }
            var state = r
            while picks.count < 4 {
                state = HandpanPatterns.mix(state, 7)
                let d = degrees[Int(state % UInt64(degrees.count))]
                if !picks.contains(d) { picks.append(d) }
            }
            let numbers = picks.map { $0 + 1 }
            guard seen.insert(numbers).inserted else { continue }
            ideas.append(Idea(chords: picks.compactMap { perDegree[$0] }, degrees: numbers))
        }
        return ideas
    }
}

// MARK: - A player's own pan

/// 76 · Builds the song's scale from the notes a player types in for their own pan: the ding,
/// the tone fields, and optionally the underside notes (the bottom hammered notes some pans have).
public enum PanBuilder {
    public enum Failure: Error, Equatable, Sendable {
        /// Fewer than 4 tone fields, or more than 17 (the ding makes 5…18).
        case fieldCount
        /// A tone field at or below the ding: the ding must be the lowest note.
        case belowDing
        /// The same note twice in one list.
        case duplicate
        /// More than eight different notes: the song's scale holds five to eight.
        case tooManyNotes
        /// Fewer than five different notes.
        case tooFewNotes
        /// The ding is outside D♯2…B4 or the top field more than three octaves above it.
        case range
        /// More than eight underside notes, or one outside two octaves around the ding.
        case underside
    }

    public struct Result: Equatable, Sendable {
        public let keyRoot: Int
        public let scale: PitchSet
    }

    /// `ding` and `fields` are MIDI pitches (fields above the ding, any order); `under` are MIDI pitches of the underside.
    public static func build(name: String, ding: Int, fields: [Int], under: [Int] = []) throws -> Result {
        let sorted = fields.sorted()
        guard (4...17).contains(sorted.count) else { throw Failure.fieldCount }
        guard sorted.first! > ding else { throw Failure.belowDing }
        guard Set(sorted).count == sorted.count else { throw Failure.duplicate }
        let octave = Int((Double(ding) / 12).rounded(.down)) - 1
        guard (2...4).contains(octave), sorted.last! - ding <= 36 else { throw Failure.range }
        let offsets = [0] + sorted.map { $0 - ding }
        let classes = Array(Set(offsets.map { $0 % 12 })).sorted()
        guard classes.count <= 8 else { throw Failure.tooManyNotes }
        guard classes.count >= 5 else { throw Failure.tooFewNotes }
        let bottom = under.sorted()
        guard bottom.count <= 8, bottom.allSatisfy({ abs($0 - ding) <= 24 }), Set(bottom).count == bottom.count else { throw Failure.underside }
        var scale = PitchSet(kind: "custom", intervals: classes, layout: offsets, dingOctave: octave)
        scale.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        scale.under = bottom.isEmpty ? nil : bottom.map { $0 - ding }
        try scale.validate()
        return Result(keyRoot: ((ding % 12) + 12) % 12, scale: scale)
    }

    /// Puts the player's pan in the song: its scale, the key at the ding, one history edit for the caller.
    public static func apply(_ result: Result, to project: inout Project) throws {
        project.keyRoot = result.keyRoot
        project.scale = result.scale
        project.minor = result.scale.isMinor
        try project.validate()
    }
}
