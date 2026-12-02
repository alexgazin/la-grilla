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
