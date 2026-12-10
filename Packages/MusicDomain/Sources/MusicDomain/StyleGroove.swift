import Foundation

// MARK: - 66 · The track builder plays a style profile

/// The track builder's drums, bass and lead the way a `MusicStyleProfile` asks, where its three
/// grooves (house, hip-hop, jazz swing) do not: London jazz's straight eighths with a cross-stick
/// under the jazz style, a broken beat, half-time, an afro or bossa clave; a bowed bass in long notes
/// or a plucked ostinato; a lead in long tones. Deterministic per seed and bar, as the grooves are.
extension GrooveArrangement {
    /// Whether the builder's own groove already plays the feel (no profile drums then).
    static func plays(_ feel: MusicStyleProfile.Feel, style: SketchStyle, hipHop: HipHopFeel) -> Bool {
        switch style {
        case .house: feel == .straight8 || feel == .straight16
        case .hipHop: hipHop == .westCoast ? feel == .straight16 || feel == .straight8 : feel == .swing || feel == .shuffle
        case .jazz: feel == .swing || feel == .shuffle
        }
    }

    /// One bar of drums in the profile's feel (pads as `Compiler.padNames`: kick 0, snare 1, closed
    /// hat 2, open hat 3, rim 5, ride 10, clave 13, shaker 14). Sparse plays a kick, a cross-stick
    /// and quarter-note cymbals; dense adds ghost notes; the hook (`lift`) plays fuller.
    static func styledPercussion(_ feel: MusicStyleProfile.Feel, density: MusicStyleProfile.Density, seed: UInt32, bar: Int, lift: Bool) -> [DrumEvent] {
        let variation = Int(seed % 4)
        let answer = bar % 2 == 1
        let sparse = density == .sparse && !lift
        let dense = density == .dense || (lift && density == .medium)
        var hits: [DrumEvent] = []
        func hit(_ tick: Int, _ pad: Int, _ velocity: Int) { hits.append(DrumEvent(tick: tick, pad: pad, velocity: min(127, max(1, velocity)))) }
        func cymbals(every step: Int, pad: Int, swing: Int = 0) {
            for (n, tick) in stride(from: 0, to: barTicks, by: step).enumerated() {
                let off = tick % ppq != 0
                hit(tick + (off ? swing : 0), pad, (tick % ppq == 0 ? 72 : 54) + (bar + n + variation) % 7)
            }
        }
        switch feel {
        case .straight8, .straight16:
            let kicks = sparse ? (answer ? [0, 2400] : [0])
                : [[0, 1440, 1920], [0, 1920, 2400], [0, 720, 1920], [0, 1440, 2880]][(variation + (answer ? 1 : 0)) % 4]
            for (n, tick) in kicks.enumerated() { hit(tick, 0, n == 0 ? 104 : 86) }
            for tick in [ppq, 3 * ppq] { hit(tick, sparse ? 5 : 1, sparse ? 72 : 94) }
            cymbals(every: sparse ? ppq : (feel == .straight16 ? ppq / 4 : ppq / 2), pad: 2)
            if dense { hit(7 * ppq / 4, 1, 36); hit(15 * ppq / 4, 1, 40) }
        case .broken:
            let kicks = answer ? [0, 1200, 2640] : [0, 720, 2160]
            for (n, tick) in kicks.enumerated() { hit(tick, 0, n == 0 ? 106 : 90) }
            let snares = answer ? [ppq, 2400] : [ppq, 2640]
            for tick in snares { hit(tick, 1, 96) }
            if !sparse { hit(answer ? 3360 : 3600, 1, 42) }
            cymbals(every: sparse ? ppq / 2 : ppq / 4, pad: 2, swing: 20)
        case .halfTime:
            let kicks = answer ? [0, 2160] : [0, 1680]
            for (n, tick) in kicks.enumerated() { hit(tick, 0, n == 0 ? 106 : 84) }
            hit(2 * ppq, sparse ? 5 : 1, sparse ? 74 : 98)
            cymbals(every: sparse ? ppq : ppq / 2, pad: 2)
            if dense { hit(3 * ppq + ppq / 2, 1, 38) }
        case .afro:
            for (n, tick) in [0, 1440, 2400].enumerated() { hit(tick, 0, n == 0 ? 100 : 84) }
            for tick in [0, 720, 1440, 2400, 2880] { hit(tick, 13, 82) }
            cymbals(every: ppq / 2, pad: 14)
        case .latin:
            for (n, tick) in [0, 1440, 1920, 3360].enumerated() { hit(tick, 0, n == 0 ? 96 : 78) }
            let clave = answer ? [480, 1440, 2880] : [0, 720, 1680, 2400]
            for tick in clave { hit(tick, 5, 78) }
            cymbals(every: ppq / 2, pad: 2)
        case .swing, .shuffle:
            let off = ppq * 2 / 3
            for beat in 0..<4 { hit(beat * ppq, 10, beat % 2 == 0 ? 76 : 70) }
            for beat in [1, 3] { hit(beat * ppq + off, 10, 58) }
            hit(0, 0, 92)
            if !sparse { hit(answer ? 2 * ppq + off : 2 * ppq, 0, 74) }
            for tick in [ppq, 3 * ppq] { hit(tick, feel == .shuffle ? 1 : 2, feel == .shuffle ? 92 : 60) }
        }
        if lift, !sparse, bar % 4 == 3 { hit(3 * ppq + ppq / 4, 1, 47); hit(3 * ppq + 3 * ppq / 4, 1, 61) }
        return hits.sorted { ($0.tick, $0.pad) < ($1.tick, $1.pad) }
    }

    /// One bar of bass for a technique: arco and long tones a bowed whole note (root and fifth in the
    /// hook's second bars), pizzicato and picking a plucked ostinato (root, fifth, octave), stabs
    /// short syncopated notes; nil leaves the groove's own line.
    static func styledBass(_ chord: Chord, next: Chord, technique: MusicStyleProfile.Technique, density: MusicStyleProfile.Density, seed: UInt32,
                           bar: Int, lift: Bool, end: Int, at: Int) -> [NoteEvent]? {
        let root = 36 + (chord.slashBass ?? chord.root)
        let fifth = 36 + chord.root + (chord.effectiveIntervals.first(where: { (6...8).contains($0) }) ?? 7)
        let v = Int(seed % 3)
        func note(_ tick: Int, _ length: Int, _ pitch: Int, _ velocity: Int) -> NoteEvent? {
            guard tick < end else { return nil }
            return NoteEvent(tick: at + tick, duration: max(60, min(end - tick, length)), pitch: pitch, velocity: velocity)
        }
        switch technique {
        case .arco, .longTones:
            if lift && bar % 2 == 1 { return [note(0, 2 * ppq - 40, root, 86), note(2 * ppq, 2 * ppq - 40, fifth, 80)].compactMap { $0 } }
            return [note(0, barTicks - 40, root, 84)].compactMap { $0 }
        case .pizzicato, .picking:
            let figures = density == .sparse && !lift ? [[0, 1440], [0, 2880], [0, 1440]] : [[0, 1440, 2880], [0, 960, 1440, 2880], [0, 720, 1440, 2160, 2880]]
            let ticks = figures[v]
            let pitches = [root, fifth, root + 12, fifth, root]
            return ticks.enumerated().compactMap { i, tick in
                let following = i + 1 < ticks.count ? ticks[i + 1] : barTicks
                return note(tick, (following - tick) * 9 / 10, pitches[i % pitches.count], i == 0 ? 100 : 84 + (i + bar) % 8)
            }
        case .stabs:
            return [0, 1440, 2160].compactMap { note($0, ppq / 3, $0 == 0 ? root : fifth, 96) }
        case .brushes:
            return nil
        }
    }

    /// One bar of a lead in long tones: a chord tone held for most of the bar (two in the hook); a
    /// sparse profile rests every other bar of its first part.
    static func longTones(_ chord: Chord, seed: UInt32, bar: Int, lift: Bool, sparse: Bool, end: Int, at: Int) -> [NoteEvent] {
        if sparse && !lift && bar % 2 == 1 { return [] }
        let tones = Array(Set(chord.notes.map { 60 + ($0 % 12) })).sorted()
        guard !tones.isEmpty else { return [] }
        let start = Int(seed % UInt32(tones.count))
        let onsets = lift ? [0, 2 * ppq] : [ppq / 2]
        return onsets.enumerated().compactMap { i, tick in
            guard tick < end else { return nil }
            let pitch = tones[(start + bar + i * 2) % tones.count] + (lift && bar % 4 == 3 && i == 1 ? 12 : 0)
            let length = lift ? 2 * ppq - 80 : 3 * ppq
            return NoteEvent(tick: at + tick, duration: min(end - tick, length), pitch: pitch, velocity: i == 0 ? 76 : 70)
        }
    }
}
