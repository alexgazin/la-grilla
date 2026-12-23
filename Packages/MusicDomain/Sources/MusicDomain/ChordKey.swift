import Foundation

/// 84 · The key of written chords. A description that writes its chords and names no key ("chords C, Bb, G, Ab") got a key picked
/// by the words themselves: G major in English, E♭ in Russian. The header showed it, a flute intro played in it, and every later
/// line was written in it. The chords know better: which key holds their notes, where the progression starts, and which chord leads home.
public enum ChordKeyFinder {
    static let majorScale: Set<Int> = [0, 2, 4, 5, 7, 9, 11], minorScale: Set<Int> = [0, 2, 3, 5, 7, 8, 10]

    /// The major or minor key a progression is in, or nil without chords. Between two keys with the same notes the first chord decides.
    public static func key(of chords: [Chord]) -> (root: Int, minor: Bool)? {
        guard !chords.isEmpty else { return nil }
        var best: (root: Int, minor: Bool, score: Double)?
        for root in 0..<12 {
            for minor in [false, true] {
                let value = score(chords, root: root, minor: minor)
                if value > (best?.score ?? -.infinity) + 1e-9 { best = (root, minor, value) }
            }
        }
        return best.map { ($0.root, $0.minor) }
    }

    /// The key of chord symbols ("Am F C G"), or nil when one of them is no chord.
    public static func key(ofSymbols symbols: [String]) -> (root: Int, minor: Bool)? {
        let chords = symbols.compactMap { try? Chord.parse($0) }
        return chords.count == symbols.count ? key(of: chords) : nil
    }

    private static func degree(_ chord: Chord, _ root: Int) -> Int { ((chord.root - root) % 12 + 12) % 12 }

    /// The third of a chord: true minor, false major, nil for a power chord or a suspended one.
    private static func isMinor(_ chord: Chord) -> Bool? {
        let tones = Set(chord.effectiveIntervals.map { $0 % 12 })
        return tones.contains(3) && !tones.contains(4) ? true : tones.contains(4) ? false : nil
    }

    static func score(_ chords: [Chord], root: Int, minor: Bool) -> Double {
        let scale = minor ? minorScale : majorScale
        var total = 0.0
        for chord in chords {
            let tones = Set(chord.effectiveIntervals.map { (degree(chord, root) + $0) % 12 })
            // The dominant of a minor key has the raised seventh; a major key borrows chords from the minor key on the same note.
            let own = minor && [7, 11].contains(degree(chord, root)) ? scale.union([11]) : scale
            func share(_ notes: Set<Int>) -> Double { Double(tones.intersection(notes).count) / Double(max(1, tones.count)) }
            total += minor ? share(own) : max(share(own), 0.75 * share(minorScale))
        }
        total /= Double(chords.count)
        // Home: a chord on the key's note with the key's third. A major chord there speaks against the minor key and the other way round.
        func home(_ chord: Chord) -> Double {
            guard degree(chord, root) == 0 else { return 0 }
            return isMinor(chord).map { $0 == minor ? 1 : -1 } ?? 0.6
        }
        func leads(_ chord: Chord) -> Bool { degree(chord, root) == 7 && isMinor(chord) == false }
        total += 0.3 * home(chords[0]) + 0.12 * home(chords[chords.count - 1])
        total += 0.1 * (chords.map(home).max() ?? 0)
        if chords.contains(where: leads) { total += 0.08 }
        for (index, chord) in chords.enumerated() where leads(chord) {
            if home(chords[(index + 1) % chords.count]) > 0 { total += 0.12; break }
        }
        return total
    }
}
