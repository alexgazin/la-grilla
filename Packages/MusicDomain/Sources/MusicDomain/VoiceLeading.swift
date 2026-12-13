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
    /// A4), unless that leaves less than an octave and a fifth.
    static func register(for entry: InstrumentEntry?, hasBass: Bool) -> ClosedRange<Int> {
        let family = register(family: entry?.family, hasBass: hasBass)
        guard let entry else { return family }
        let reach = entry.comfortable ?? entry.range
        let low = max(family.lowerBound, reach.lowerBound), high = min(family.upperBound, reach.upperBound)
        return high - low >= 19 ? low...high : family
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
        let altered: Set<Quality> = [.dim, .aug, .diminished7, .m7b5, .augmented7, .augmentedMajor7]
        let plain = chord.customIntervals == nil && !altered.contains(chord.quality) && !has(1) && !(has(3) && has(4))
        let third: Int? = has(4) ? 4 : has(3) ? 3 : has(5) ? 5 : has(2) ? 2 : nil
        let fifth = has(7) ? 7 : has(6) ? 6 : has(8) ? 8 : 7
        let seventh: Int? = has(10) ? 10 : has(11) ? 11 : has(9) && !has(2) ? 9 : nil
        let ninth: Int? = has(2) ? 2 : plain && third != 2 && allowed(2) ? 2 : nil
        guard let third else { return [] }
        switch style {
        case .close:
            return []
        case .drop2:
            // Four voices: rootless 3-5-7-9 over a seventh chord, else the triad with its ninth or octave.
            let four = seventh.map { [third, fifth, $0, ninth ?? 0] } ?? [0, third, fifth, ninth ?? 12]
            return closeRotations(four, third: third).map { close in
                var notes = close
                notes[close.count - 2] -= 12
                return notes.sorted()
            }
        case .spread:
            // Root and fifth (or seventh) low with the third an octave up, then the drop-2-and-4 inversions.
            let open = [0, seventh ?? fifth, third + 12, fifth + 12]
            let four = seventh.map { [0, third, fifth, $0] } ?? [0, third, fifth, 12]
            return [open] + closeRotations(four, third: third).map { close in [close[0] - 12, close[2] - 12, close[1], close[3]].sorted() }
        case .quartal:
            if chord.quality == .m7b5 { return [[0, 6, 10, 15], [3, 6, 10, 12]] }
            guard plain else { return shapes(chord, style: .drop2, scale: scale) }
            switch (third, seventh) {
            case (3, nil) where allowed(5) && allowed(10), (3, 10?) where allowed(5):
                return [[5, 10, 15, 19], [0, 5, 10, 15]]                    // So What: 11 b7 b3 5
            case (4, 10?) where allowed(2) && allowed(9):
                return [[10, 16, 21, 26], [4, 10, 14, 21]]                  // b7 3 13 9, 3 b7 9 13
            case (4, 11?) where allowed(2) && allowed(9):
                return [[11, 16, 21, 26], [7, 11, 16, 21]]                  // 7 3 6 9, 5 7 3 6
            case (4, nil) where allowed(2) && allowed(9), (4, 9?) where allowed(2):
                return [[4, 9, 14, 19], [9, 14, 19, 24]]                    // 3 6 9 5, 6 9 5 1
            case (5, _) where allowed(10):
                return ninth == nil ? [[7, 12, 17, 22]] : [[0, 5, 10, 14], [7, 12, 17, 22]]
            case (2, _):
                return [[0, 7, 14, 19]]
            default:
                return shapes(chord, style: .drop2, scale: scale)
            }
        case .cluster:
            if chord.quality == .m7b5 { return [[3, 6, 10, 12], [0, 6, 10, 15]] }
            guard plain, let ninth else { return shapes(chord, style: .spread, scale: scale) }
            if third == 5 || third == 2 { return [[0, 5, 7, ninth + 12]] }
            return [[0, seventh ?? 7, ninth + 12, third + 12], [7, 12, ninth + 12, third + 12]]
        }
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
