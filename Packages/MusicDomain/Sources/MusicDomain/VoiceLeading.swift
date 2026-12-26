import Foundation

// MARK: - 58 · Р3 Voice leading and pedal (A7, A8)

/// Smooth chord voicings for the keyboard textures (held, pad, pulse, offbeat, broken and
/// arpeggio) when a part plays with a feel: each chord takes the voicing nearest to the one
/// before it, between E3 and G5, using the Harmony lab's search (`HarmonyLab.voicing`). The chord
/// before the first one is the pattern's last chord, so a loop sounds the same on every pass.
/// Chords the musician shaped (an inversion, a slash bass, their own `voicedNotes` or an octave
/// shift) keep their notes exactly.
public enum VoiceLeading {
    /// E3–G5.
    public static let low = 52, high = 79
    /// No pedal below C3: low notes keep their length, so the bottom stays clear.
    public static let pedalFloor = 48
    /// At most this many pedalled notes sound at once on a track; the oldest let go first.
    public static let pedalVoices = 8

    /// True when a chord may be revoiced.
    public static func isFree(_ chord: Chord) -> Bool {
        chord.voicedNotes == nil && chord.inversion == 0 && chord.slashBass == nil && chord.octave == nil
    }

    /// Voice-led notes for a pattern's chords in order: nil keeps a chord's written notes.
    public static func voicings(_ chords: [Chord]) -> [[Int]?] {
        guard !chords.isEmpty else { return [] }
        // A first pass from no previous voicing finds where the loop ends; the second pass starts
        // from there, so the last chord leads back into the first.
        let first = pass(chords, previous: [])
        let end = first.last.flatMap { $0 } ?? chords[chords.count - 1].notes
        return pass(chords, previous: end)
    }

    static func pass(_ chords: [Chord], previous start: [Int]) -> [[Int]?] {
        var previous = start
        return chords.map { chord in
            guard isFree(chord), let notes = try? HarmonyLab.voicing(chord, previous: previous, low: low, high: high) else {
                previous = chord.notes
                return nil
            }
            previous = notes
            return notes
        }
    }

    /// Average movement per voice (semitones) across a chord loop, the last chord leading back to
    /// the first: each voice of the sorted chord moves to the same voice of the next.
    public static func movement(_ voicings: [[Int]]) -> Double {
        guard voicings.count >= 2 else { return 0 }
        var total = 0, count = 0
        for (index, chord) in voicings.enumerated() {
            let next = voicings[(index + 1) % voicings.count]
            let a = chord.sorted(), b = next.sorted()
            for (x, y) in zip(a, b) { total += abs(x - y); count += 1 }
        }
        return count == 0 ? 0 : Double(total) / Double(count)
    }

    /// Holds notes until the chord changes (`end`), as a sustain pedal would, except notes below
    /// C3. A repeated pitch lifts the earlier one, and no more than `pedalVoices` notes ring at
    /// once (the oldest is released when another starts).
    public static func pedal(_ notes: [CompiledNote], until end: Int) -> [CompiledNote] {
        var result = notes.map { note -> CompiledNote in
            guard note.pitch >= pedalFloor, end > note.tick else { return note }
            var held = note
            held.duration = max(note.duration, end - note.tick)
            return held
        }
        let order = result.indices.sorted { result[$0].tick == result[$1].tick ? result[$0].pitch < result[$1].pitch : result[$0].tick < result[$1].tick }
        var sounding: [Int] = []
        for index in order {
            let start = result[index].tick
            sounding.removeAll { result[$0].tick + result[$0].duration <= start }
            // The same pitch again lifts the earlier note.
            for other in sounding where result[other].pitch == result[index].pitch && result[other].tick < start {
                result[other].duration = max(1, start - result[other].tick)
            }
            sounding.removeAll { result[$0].tick + result[$0].duration <= start }
            while sounding.count >= pedalVoices, let oldest = sounding.first {
                if result[oldest].tick < start { result[oldest].duration = max(1, start - result[oldest].tick) }
                sounding.removeFirst()
            }
            sounding.append(index)
        }
        return result
    }
}

// MARK: - 65 · Style voicings (engineer R, `TextureSpec`)

/// How a part's chords are spread over its instrument: the voicing a style plays (Andrey on build
/// 64: the keys were "only distantly like keys"; every chord was a close triad inside one octave).
/// Nil on a part (`SectionBacking.voicing`) keeps the classic chord, so older songs compile the same
/// notes.
public enum ChordVoicing: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Close position, voice-led (the 58 feel's voicing, without needing a feel).
    case close
    /// Open position: root and fifth low, the third an octave up (ballads, strings, pop keys).
    case spread
    /// Four-way close with the second voice from the top an octave down, rootless over a seventh
    /// chord (jazz piano and guitar).
    case drop2
    /// Stacked fourths (modern, British and ECM jazz).
    case quartal
    /// An open cluster: root, fifth, ninth and third (minimalism).
    case cluster
    public var id: String { rawValue }
    /// English name; the app localizes it.
    public var title: String {
        switch self {
        case .close: "Close"
        case .spread: "Open"
        case .drop2: "Drop 2"
        case .quartal: "Fourths"
        case .cluster: "Cluster"
        }
    }
}

public extension VoiceLeading {
    /// The register an instrument family voices chords in. Over a bass track nothing sits below C3
    /// (A2 for strings), so the bottom stays clear; without one the left hand may reach down to E2.
    static func register(family: InstrumentFamily?, hasBass: Bool) -> ClosedRange<Int> {
        switch family {
        case .guitar?, .plucked?: return 40...79
        case .strings?: return (hasBass ? 45 : 40)...88
        case .brass?, .woodwinds?: return 50...81
        case .mallets?: return 53...89
        default: return (hasBass ? 48 : 40)...84
        }
    }

    /// The family's register inside the instrument's comfortable reach (a cello section voices below
    /// A4), unless that leaves less than an octave and a fifth. 84: then the instrument is a small one (a psaltery, a handpan, a
    /// glockenspiel, a didgeridoo) and voices its chords where it was recorded: a psaltery used to play from E2 up, two octaves under its strings.
    static func register(for entry: InstrumentEntry?, hasBass: Bool) -> ClosedRange<Int> {
        let family = register(family: entry?.family, hasBass: hasBass)
        guard let entry else { return family }
        if let common = common(entry, family) { return common }
        let range = entry.range
        return max(range.lowerBound, min(family.lowerBound, range.upperBound - 24))...min(range.upperBound, max(family.upperBound, range.lowerBound + 24))
    }

    private static func common(_ entry: InstrumentEntry, _ family: ClosedRange<Int>) -> ClosedRange<Int>? {
        let reach = entry.comfortable ?? entry.range
        let low = max(family.lowerBound, reach.lowerBound), high = min(family.upperBound, reach.upperBound, entry.range.upperBound)
        return high - low >= 19 ? low...high : nil
    }

    /// The voicings of a pattern's chords on one instrument. 84: a small one that has no room for the style's open shapes plays its chords close.
    static func voicings(_ chords: [Chord], style: ChordVoicing, for entry: InstrumentEntry?, hasBass: Bool, scale: Set<Int>) -> [[Int]?] {
        let register = register(for: entry, hasBass: hasBass), open = voicings(chords, style: style, register: register, scale: scale)
        guard let entry, common(entry, self.register(family: entry.family, hasBass: hasBass)) == nil, zip(chords, open).contains(where: { isFree($0) && $1 == nil }) else { return open }
        return voicings(chords, style: .close, register: register, scale: scale)
    }

    /// Style voicings for a pattern's chords in order, voice-led like `voicings(_:)` (the pattern's
    /// last chord leads back into its first); nil keeps a chord's written notes (a chord the musician
    /// shaped, or one the style has no shape for inside the register).
    static func voicings(_ chords: [Chord], style: ChordVoicing, register: ClosedRange<Int>, scale: Set<Int>) -> [[Int]?] {
        guard !chords.isEmpty else { return [] }
        let first = stylePass(chords, style: style, register: register, scale: scale, previous: [])
        let end = first.last.flatMap { $0 } ?? []
        return stylePass(chords, style: style, register: register, scale: scale, previous: end)
    }

    internal static func stylePass(_ chords: [Chord], style: ChordVoicing, register: ClosedRange<Int>, scale: Set<Int>, previous start: [Int]) -> [[Int]?] {
        var previous = start
        return chords.map { chord in
            guard isFree(chord), let notes = voicing(chord, style: style, register: register, scale: scale, previous: previous) else { return nil }
            previous = notes
            return notes
        }
    }

    /// One chord in `style` inside `register`, nearest to `previous` with the Harmony lab's score (the
    /// centre of the register pulls, each voice moves as little as it can) and no thick intervals low
    /// down (under E3, neighbouring voices stay a fifth apart).
    static func voicing(_ chord: Chord, style: ChordVoicing, register: ClosedRange<Int>, scale: Set<Int>, previous: [Int]) -> [Int]? {
        guard (0..<12).contains(chord.root), Chord.validIntervals(chord.effectiveIntervals) else { return nil }
        if style == .close { return try? HarmonyLab.voicing(chord, previous: previous, low: register.lowerBound, high: register.upperBound) }
        let center = Double(register.lowerBound + register.upperBound) / 2
        var best: [Int]?, bestScore = Double.infinity
        for (rank, shape) in shapes(chord, style: style, scale: scale).enumerated() {
            for octave in 1...8 {
                let notes = shape.map { octave * 12 + chord.root + $0 }.sorted()
                guard let low = notes.first, let high = notes.last, low >= register.lowerBound, high <= register.upperBound,
                      Set(notes).count == notes.count else { continue }
                var score = notes.reduce(0.0) { $0 + abs(Double($1) - center) * 0.08 } + Double(rank) * 0.75
                for (a, b) in zip(notes, notes.dropFirst()) where a < 52 && b - a < 7 { score += 6 }
                if previous.isEmpty { score += abs(Double(notes.reduce(0, +)) / Double(notes.count) - center) }
                else {
                    for n in notes { score += Double(previous.map { abs($0 - n) }.min() ?? 0) }
                    for n in previous { score += Double(notes.map { abs($0 - n) }.min() ?? 0) * 0.5 }
                }
                if score < bestScore { best = notes; bestScore = score }
            }
        }
        return best
    }

    /// The shapes a style offers for a chord: semitones above its root, low to high, first preferred.
    /// Colour tones (the ninth, a minor chord's eleventh, a major chord's sixth) come in only where
    /// the chord has them or the song's scale does, so a voicing never leaves the key; altered and
    /// custom chords keep their own tones.
    static func shapes(_ chord: Chord, style: ChordVoicing, scale: Set<Int>) -> [[Int]] {
        let root = ((chord.root % 12) + 12) % 12
        let classes = Set(chord.effectiveIntervals.map { $0 % 12 })
        func has(_ interval: Int) -> Bool { classes.contains(interval) }
        func allowed(_ interval: Int) -> Bool { has(interval) || scale.contains((root + interval) % 12) }
        // 74: every chord with a flattened or raised fifth, not only the first six (a 9♭5's cluster played a natural fifth).
        let altered: Set<Quality> = [.dim, .aug, .diminished7, .m7b5, .augmented7, .augmentedMajor7, .sevenFlat5, .nineFlat5, .nineSharp5,
                                     .major7Flat5, .minor7Sharp5, .minor9Flat5]
        let plain = chord.customIntervals == nil && !altered.contains(chord.quality) && !has(1) && !(has(3) && has(4))
        let third: Int? = has(4) ? 4 : has(3) ? 3 : has(5) ? 5 : has(2) ? 2 : nil
        let fifth = has(7) ? 7 : has(6) ? 6 : has(8) ? 8 : 7
        let seventh: Int? = has(10) ? 10 : has(11) ? 11 : has(9) && !has(2) ? 9 : nil
        let ninth: Int? = has(2) ? 2 : plain && third != 2 && allowed(2) ? 2 : nil
        guard let third else { return [] }
        // 74 · What a voicing may never leave out: the third (or suspension), the seventh and every altered or named
        // extension tone; the fifth too unless the chord has a seventh (or its quality marks it optional). A shape that
        // lacks one (a 7♭9 voiced as a plain 7, a 9 without its seventh) is dropped, and the style falls back to a shape
        // built from the chord's own essential tones.
        let need = essentialTones(chord)
        func complete(_ shapes: [[Int]]) -> [[Int]] { shapes.filter { need.isSubset(of: Set($0.map { (($0 % 12) + 12) % 12 })) } }
        switch style {
        case .close:
            return []
        case .drop2:
            // Four voices: rootless 3-5-7-9 over a seventh chord, else the triad with its ninth or octave.
            let four = seventh.map { [third, fifth, $0, ninth ?? 0] } ?? [0, third, fifth, ninth ?? 12]
            func dropped(_ tones: [Int]) -> [[Int]] {
                closeRotations(tones, third: third).map { close in
                    var notes = close
                    notes[close.count - 2] -= 12
                    return notes.sorted()
                }
            }
            let usual = complete(dropped(four))
            if !usual.isEmpty || need.count > 4 { return usual }
            // The chord's own tones: rootless over a seventh chord, the filler a ninth or the fifth.
            var tones = need.sorted()
            if seventh != nil {
                for filler in [ninth, fifth] where tones.count < 4 { if let filler, !tones.contains(filler % 12) { tones.append(filler % 12) } }
            } else {
                tones = [0] + tones
                for filler in [ninth, fifth] where tones.count < 4 { if let filler, !tones.contains(filler % 12) { tones.append(filler % 12) } }
            }
            return complete(dropped(tones))
        case .spread:
            // Root and fifth (or seventh) low with the third an octave up, then the drop-2-and-4 inversions.
            let open = [0, seventh ?? fifth, third + 12, fifth + 12]
            let four = seventh.map { [0, third, fifth, $0] } ?? [0, third, fifth, 12]
            func opened(_ tones: [Int]) -> [[Int]] {
                closeRotations(tones, third: third).map { close in
                    var notes = close
                    if notes.count >= 4 { notes[0] -= 12; notes[2] -= 12 }
                    return notes.sorted()
                }
            }
            let usual = complete([open] + opened(four))
            if !usual.isEmpty || need.count > 4 { return usual }
            // Root, the chord's essential tones and, when that is fewer than four voices, its fifth: open like every spread shape.
            var tones = [0] + need.sorted()
            if tones.count < 4, !tones.contains(fifth % 12) { tones.append(fifth % 12) }
            return complete(opened(tones))
        case .quartal:
            if chord.quality == .m7b5 { return [[0, 6, 10, 15], [3, 6, 10, 12]] }
            guard plain else { return shapes(chord, style: .drop2, scale: scale) }
            let fourths: [[Int]]
            switch (third, seventh) {
            case (3, nil) where allowed(5) && allowed(10), (3, 10?) where allowed(5):
                fourths = [[5, 10, 15, 19], [0, 5, 10, 15]]                 // So What: 11 b7 b3 5
            case (4, 10?) where allowed(2) && allowed(9):
                fourths = [[10, 16, 21, 26], [4, 10, 14, 21]]               // b7 3 13 9, 3 b7 9 13
            case (4, 11?) where allowed(2) && allowed(9):
                fourths = [[11, 16, 21, 26], [7, 11, 16, 21]]               // 7 3 6 9, 5 7 3 6
            case (4, nil) where allowed(2) && allowed(9), (4, 9?) where allowed(2):
                fourths = [[4, 9, 14, 19], [9, 14, 19, 24]]                 // 3 6 9 5, 6 9 5 1
            case (5, _) where allowed(10):
                fourths = ninth == nil ? [[7, 12, 17, 22]] : [[0, 5, 10, 14], [7, 12, 17, 22]]
            case (2, _):
                fourths = [[0, 7, 14, 19]]
            default:
                fourths = []
            }
            // 74: a stack of fourths that lacks a tone the chord is named by (7#11's #11, 13's 13th) is not that chord.
            let kept = complete(fourths)
            return kept.isEmpty ? shapes(chord, style: .drop2, scale: scale) : kept
        case .cluster:
            if chord.quality == .m7b5 { return [[3, 6, 10, 12], [0, 6, 10, 15]] }
            guard plain, let ninth else { return shapes(chord, style: .spread, scale: scale) }
            // A suspension's own tone (the 4th of sus4, the 2nd of sus2) stands in for the third; the other is never added.
            let clusters: [[Int]]
            if third == 2 { clusters = [[0, seventh ?? fifth, 12 + ninth, 12 + fifth]] }
            else if third == 5 { clusters = [[0, 5, fifth, ninth + 12]] }
            else { clusters = [[0, seventh ?? fifth, ninth + 12, third + 12], [fifth, 12, ninth + 12, third + 12]] }
            // 74: the second shape of a ninth chord had no seventh at all (a C9 cluster was a Cadd9).
            let kept = complete(clusters)
            return kept.isEmpty ? shapes(chord, style: .spread, scale: scale) : kept
        }
    }

    /// 74 · The tones (semitones above the root, inside an octave) a style voicing must keep: the third or suspension,
    /// the seventh, every altered tone and the named extension (the quality's `requiredVoicingIntervals`), less the root
    /// (a rootless voicing is standard) and, when the chord has a seventh or its quality allows it, the perfect fifth.
    /// Custom formulas keep whatever shapes they get, as before.
    static func essentialTones(_ chord: Chord) -> Set<Int> {
        guard chord.customIntervals == nil else { return [] }
        var need = Set(chord.quality.requiredVoicingIntervals.map { $0 % 12 }).subtracting([0])
        let classes = Set(chord.quality.intervals.map { $0 % 12 })
        if classes.contains(10) || classes.contains(11) || chord.quality.optionalVoicingIntervals.contains(7) { need.remove(7) }
        return need
    }

    /// The close-position rotations of a chord's tones (semitones above the root), each rising from
    /// its lowest voice. A tone doubled to make four voices is the root or the fifth, never the third.
    internal static func closeRotations(_ tones: [Int], third: Int) -> [[Int]] {
        let classes = Array(Set(tones.map { (($0 % 12) + 12) % 12 })).sorted()
        guard !classes.isEmpty else { return [] }
        return classes.indices.compactMap { start in
            var notes: [Int] = []
            for offset in 0..<tones.count {
                var pitch = classes[(start + offset) % classes.count]
                while let last = notes.last, pitch <= last { pitch += 12 }
                notes.append(pitch)
            }
            if tones.count > classes.count, let top = notes.last, top % 12 == third % 12 { return nil }
            return notes
        }
    }

    /// A voicing for a part's energy: calm leaves out the second voice from the bottom (four voices
    /// become three), dense adds the top voice an octave up (no higher than `ceiling`, C7 at most),
    /// normal keeps it.
    static func density(_ notes: [Int], energy: SectionEnergy, ceiling: Int = 96) -> [Int] {
        let sorted = notes.sorted()
        switch energy {
        case .calm: return sorted.count >= 4 ? [sorted[0]] + sorted.dropFirst(2) : sorted
        case .normal: return sorted
        case .dense:
            guard let top = sorted.last, top + 12 <= min(96, ceiling), !sorted.contains(top + 12) else { return sorted }
            return sorted + [top + 12]
        }
    }
}

// MARK: - 84 · Inside the recordings

/// A recording sounds like its instrument only near the notes it was made at. Whole chords and lines move by octaves into the instrument's range
/// (`InstrumentEntry.range`); a note that is still outside goes alone.
enum RecordedRange {
    static func fold(_ pitch: Int, into range: ClosedRange<Int>) -> Int {
        var value = pitch
        while value < range.lowerBound { value += 12 }
        while value > range.upperBound, value - 12 >= range.lowerBound { value -= 12 }
        return value
    }

    /// The octaves these notes move by together: the fewest left outside, then the shortest way; 0 while all of them are inside.
    static func shift(_ pitches: [Int], into range: ClosedRange<Int>) -> Int {
        guard pitches.contains(where: { !range.contains($0) }) else { return 0 }
        func outside(_ shift: Int) -> Int { pitches.reduce(0) { $0 + (range.contains($1 + shift) ? 0 : 1) } }
        return stride(from: -60, through: 60, by: 12).map { (outside($0), abs($0), $0) }.min { ($0.0, $0.1) < ($1.0, $1.1) }?.2 ?? 0
    }

    static func fitted(_ notes: [NoteEvent], into range: ClosedRange<Int>) -> [NoteEvent] {
        guard notes.contains(where: { !range.contains($0.pitch) }) else { return notes }
        let shift = shift(notes.map(\.pitch), into: range)
        var moved: [NoteEvent] = [], taken: [Int: Set<Int>] = [:]
        for note in notes {
            var note = note
            note.pitch = fold(note.pitch + shift, into: range)
            if taken[note.tick, default: []].insert(note.pitch).inserted { moved.append(note) }
        }
        return moved
    }

    /// The chord notes of one part, each inside `range`. Two strings that meet on one pitch are one note.
    static func fitted(_ notes: [CompiledNote], into range: ClosedRange<Int>) -> [CompiledNote] {
        guard notes.contains(where: { !range.contains($0.pitch) }) else { return notes }
        let shift = shift(notes.map(\.pitch), into: range)
        var moved: [CompiledNote] = [], started: [Int: Int] = [:]
        for note in notes {
            var note = note
            note.pitch = fold(note.pitch + shift, into: range)
            if let last = started[note.pitch], abs(note.tick - last) < barTicks / 32 { continue }
            started[note.pitch] = note.tick
            moved.append(note)
        }
        return moved
    }

    /// The lines this backing wrote (patterns `old` does not know), on the instruments they ended up with: an answer's riff is written between E3
    /// and D6 whatever plays it. A distorted guitar has a range of its own (`DistortedGuitar`). `changed`: the tracks of a song you keep whose own
    /// line, the app's, went to another instrument.
    static func fit(_ project: inout Project, since old: Set<UUID>, changed: Set<UUID> = []) {
        for track in project.tracks where track.role == .melody && track.locked != true {
            // A handpan with a layout plays the notes it has.
            guard let entry = InstrumentCatalog.entry(track.studioSound), !entry.isKit, entry.family != .guitar, entry.id != "hang" || project.instrumentPitches == nil else { continue }
            let ids = Set(track.clips.map(\.patternID)).subtracting(changed.contains(track.id) ? [] : old)
            let places = project.patterns.indices.filter { ids.contains(project.patterns[$0].id) }, pitches = places.flatMap { (project.patterns[$0].notes ?? []).map(\.pitch) }
            let shift = shift(pitches, into: entry.range)
            guard pitches.contains(where: { !entry.range.contains($0) }) else { continue }
            for place in places {
                project.patterns[place].notes = project.patterns[place].notes.map { notes in
                    fitted(notes.map { note in var note = note; note.pitch += shift; return note }, into: entry.range)
                }
            }
        }
    }
}
