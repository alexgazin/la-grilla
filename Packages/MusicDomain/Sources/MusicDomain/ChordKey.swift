import Foundation

/// 84 · The key of written chords. A description that writes its chords and names no key ("chords C, Bb, G, Ab") got a key picked
/// by the words themselves: G major in English, E♭ in Russian. The header showed it, a flute intro played in it, and every later
/// line was written in it. The chords know better: which key holds their notes, where the progression starts, and which chord leads home.
public enum ChordKeyFinder {
    static let majorScale: Set<Int> = [0, 2, 4, 5, 7, 9, 11], minorScale: Set<Int> = [0, 2, 3, 5, 7, 8, 10]

    /// The major or minor key a progression is in, or nil without chords. Between two keys with the same notes the first chord decides.
    /// `mode`: the words name it without a note ("a song in minor"): true for minor, false for major; only those keys are asked, and of them
    /// first the ones whose own chord is played: "in minor; Am D Am D" is in A minor, not in the E minor that holds the same notes.
    ///
    /// A song knows major and the natural minor, not Dorian: "Am D" round and round is G major here. A minor would hold an F under
    /// the F♯ of the D chord, and every line the app writes would rub against it.
    public static func key(of chords: [Chord], mode: Bool? = nil) -> (root: Int, minor: Bool)? {
        guard !chords.isEmpty else { return nil }
        let homes = mode.map { mode in Set(chords.filter { isMinor($0) == mode }.map { (($0.root % 12) + 12) % 12 }) } ?? []
        var best: (root: Int, minor: Bool, score: Double)?
        // From the first chord upwards, so that a tie is broken the same way in every key.
        for root in (0..<12).map({ step in (chords[0].root % 12 + 12 + step) % 12 }) where homes.isEmpty || homes.contains(root) {
            for minor in mode.map({ [$0] }) ?? [false, true] {
                let value = score(chords, root: root, minor: minor)
                if value > (best?.score ?? -.infinity) + 1e-9 { best = (root, minor, value) }
            }
        }
        return best.map { ($0.root, $0.minor) }
    }

    /// The key of chord symbols ("Am F C G"), or nil when one of them is no chord.
    public static func key(ofSymbols symbols: [String], mode: Bool? = nil) -> (root: Int, minor: Bool)? {
        let chords = symbols.compactMap { try? Chord.parse($0) }
        return chords.count == symbols.count ? key(of: chords, mode: mode) : nil
    }

    /// The mode words name without a note: "in minor" and «в миноре» are true, "a major tune" false. A kind of chord says nothing
    /// about the key ("with major sevenths", «на минорных септаккордах»), and neither does a big change ("a major drop") or the mode of one part
    /// ("a minor bridge", "the bridge is in minor").
    static func mode(in text: String) -> Bool? {
        let pattern = #"(?<![\p{L}\d])(minor|major|минор|мажор)(?:е|а|у|ом|ный|ная|ное|ную|ной|ном)?(?![\p{L}\d])"# + NamedKey.noChordKind
        let source = text as NSString
        let match = SongFormBrief.matches(pattern, text).first { match in
            SongFormBrief.matches(#"^[\s-]+(?:(?:big|huge|sudden|small)\s+)?(?:drops?|breaks?|breakdowns?|build|buildups?|energy|changes?|lifts?|impact|moments?|hits?|city|role|climax|finale|transitions?|variations?|details?|differences?|edits?|twists?|boosts?|crescendos?|"# + parts + ")", source.substring(from: NSMaxRange(match.range))).isEmpty
                && SongFormBrief.matches("(?:" + parts + #")[а-яё]*\s+(?:(?:is|are|goes|moves|turns|written|all|звучит|идет|идёт|уходит|to|into)\s+){0,2}(?:in|to|into|в)\s+(?:a\s+)?$"#, source.substring(to: match.range.location)).isEmpty
        }
        return match.map { ["minor", "минор"].contains(source.substring(with: $0.range(at: 1)).lowercased()) }
    }

    private static let parts = #"(?:pre-?)?chorus(?:es)?|bridges?|drops?|intro|outro|solo|coda|ending|break|second half|last part|припев|бридж|дроп|интро|аутро|вступлени|соло|концовк|кода|финал"#

    private static func degree(_ chord: Chord, _ root: Int) -> Int { ((chord.root - root) % 12 + 12) % 12 }

    /// The third of a chord: true minor, false major, nil for a power chord or a suspended one.
    static func isMinor(_ chord: Chord) -> Bool? {
        let tones = Set(chord.effectiveIntervals.map { $0 % 12 })
        return tones.contains(3) && !tones.contains(4) ? true : tones.contains(4) ? false : nil
    }

    private static func hasSeventh(_ chord: Chord) -> Bool { chord.effectiveIntervals.contains { $0 % 12 == 10 } }

    /// A chord that can lead a fourth up: a major third and no major seventh ("G", "G7", not "Gmaj7").
    private static func isDominant(_ chord: Chord) -> Bool { isMinor(chord) == false && !chord.effectiveIntervals.contains { $0 % 12 == 11 } }

    /// How well a key fits. Notes outside the scale count most: a line in that key would rub against the chord. Between keys that hold
    /// all the notes the place of the tonic decides: the first chord, the last one, and what the dominant leads to.
    static func score(_ chords: [Chord], root: Int, minor: Bool) -> Double {
        let scale = minor ? minorScale : majorScale
        // One chord held over several bars is one step of the progression, which goes round.
        var steps: [Chord] = []
        for chord in chords where steps.last.map({ $0.root != chord.root || isMinor($0) != isMinor(chord) }) ?? true { steps.append(chord) }
        func tones(_ chord: Chord) -> Set<Int> { Set(chord.effectiveIntervals.map { (degree(chord, root) + $0) % 12 }) }
        func share(_ chord: Chord, _ notes: Set<Int>) -> Double {
            let all = tones(chord)
            return Double(all.intersection(notes).count) / Double(max(1, all.count))
        }
        /// A dominant seventh that goes a fourth up to a chord without one leads on (D7 before G); in a blues A7 goes to D7 and stays home.
        func leadsOn(_ chord: Chord, _ next: Chord) -> Bool {
            isDominant(chord) && hasSeventh(chord) && (chord.root + 5) % 12 == ((next.root % 12) + 12) % 12 && !(isDominant(next) && hasSeventh(next))
        }
        /// Home: a chord on the key's note with the key's third. A major chord there speaks against the minor key and the other way round.
        func home(_ chord: Chord, _ next: Chord) -> Double {
            guard degree(chord, root) == 0, !leadsOn(chord, next) else { return 0 }
            return isMinor(chord).map { $0 == minor ? 1 : -1 } ?? 0.6
        }
        /// The dominant of this key. In a blues or a funk vamp E7 goes to A7 and back and stays home: a seventh that goes to another seventh
        /// leads there only when the fourth step of that home is played too ("A7 D7 G7 D7").
        func leads(_ index: Int) -> Bool {
            let chord = steps[index], next = after(index, 1)
            guard degree(chord, root) == 7, isDominant(chord) else { return false }
            return !(hasSeventh(chord) && degree(next, root) == 0 && isDominant(next) && hasSeventh(next)) || steps.contains { step in degree(step, root) == 5 }
        }
        // One dominant seventh that comes to rest on the chord a fourth up ("G7 Am7 Cmaj7") is that chord's dominant and no blues of its own.
        let sevenths = Set(steps.filter { isDominant($0) && hasSeventh($0) }.map { degree($0, root) })
        let vamps = sevenths != [0] || steps.contains { step in degree(step, root) == 0 && !hasSeventh(step) } || !steps.contains { step in degree(step, root) == 5 && isMinor(step) != nil }
        func fit(_ chord: Chord, next: Chord) -> Double {
            let place = degree(chord, root)
            // The dominant of a minor key has the raised seventh; a major key borrows chords from the minor key on the same note.
            var best = share(chord, minor && (place == 7 || place == 11) ? scale.union([11]) : scale)
            if !minor { best = max(best, 0.75 * share(chord, minorScale)) }
            guard isDominant(chord), best < 0.9 else { return best }
            // The blue notes of a blues on the first and the fourth step; the dominant of the chord that follows (A7 before Dm in C).
            if !minor, (place == 0 && vamps) || place == 5, !leadsOn(chord, next), share(chord, scale.union([3, 10])) == 1 { return 0.94 }
            if place != 7, place != 11, (chord.root + 5) % 12 == ((next.root % 12) + 12) % 12, share(next, scale) == 1 { return max(best, 0.85) }
            return best
        }
        func after(_ index: Int, _ offset: Int) -> Chord { steps[(index + offset) % steps.count] }
        var fits = 0.0, homes: [Double] = []
        var step = -1
        for (index, chord) in chords.enumerated() {
            if index == 0 || chords[index - 1].root != chord.root || isMinor(chords[index - 1]) != isMinor(chord) { step += 1 }
            fits += fit(chord, next: after(step, 1))
            homes.append(home(chord, after(step, 1)))
        }
        var total = 1 - 5 * (1 - fits / Double(chords.count))
        total += 0.35 * homes[0] + 0.12 * homes[homes.count - 1] + 0.2 * (homes.max() ?? 0)
        guard steps.indices.contains(where: leads) else { return total }
        total += 0.08
        let homeward = steps.indices.filter { leads($0) && home(after($0, 1), after($0, 2)) > 0 }
        if !homeward.isEmpty { total += 0.12 }
        // The full cadence: the second step (with a minor third) or the fourth before that dominant.
        if steps.count > 2, homeward.contains(where: { index in
            let before = after(index, steps.count - 1), place = degree(before, root)
            return place == 5 || (place == 2 && isMinor(before) == true)
        }) { total += 0.15 }
        return total
    }
}
