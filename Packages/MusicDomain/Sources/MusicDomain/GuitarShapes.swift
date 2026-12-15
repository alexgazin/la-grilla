import Foundation

// MARK: - 58 · Р2 Guitar shapes (A6)

/// Guitar chord shapes for the strum texture: one note per string in standard tuning (EADGBE),
/// at most six, the lowest note between E2 and E4. Common chords take an open shape, then an
/// E- or A-form barre; other chords are searched on frets 0–9 within a four-fret stretch, first
/// with every tone, then without the fifth, then without the ninth. A chord with no playable shape
/// returns nil and keeps its written notes.
public enum GuitarShapes {
    /// Open strings, low E to high e.
    public static let tuning = [40, 45, 50, 55, 59, 64]
    public static let lowest = 40, highestBass = 64
    public static let maxFret = 9
    /// Fretted notes span at most four frets (lowest to highest fret ≤ 3 apart).
    public static let stretch = 3

    /// A playable shape: a fret per string (nil = muted), low E first.
    public struct Shape: Equatable, Sendable {
        public var frets: [Int?]
        /// Sounding pitches, low to high, one per sounding string.
        public var pitches: [Int] { zip(tuning, frets).compactMap { open, fret in fret.map { open + $0 } } }
        /// (string index, pitch) of every sounding string, low to high.
        public var strings: [(string: Int, pitch: Int)] {
            frets.enumerated().compactMap { index, fret in fret.map { (index, tuning[index] + $0) } }
        }
    }

    /// The written-out shape families the table covers.
    enum Family: CaseIterable { case major, minor, seventh, maj7, m7, sus2, sus4, add9 }

    static func family(_ chord: Chord) -> Family? {
        guard chord.customIntervals == nil else { return nil }
        switch chord.quality {
        case .major: return .major
        case .minor: return .minor
        case .seventh: return .seventh
        case .maj7: return .maj7
        case .m7: return .m7
        case .sus2: return .sus2
        case .sus4: return .sus4
        case .add9, .add2: return .add9
        default: return nil
        }
    }

    /// Open shapes by family and root (frets low E → high e, -1 muted).
    static let open: [Family: [Int: [Int]]] = [
        .major: [0: [-1, 3, 2, 0, 1, 0], 2: [-1, -1, 0, 2, 3, 2], 4: [0, 2, 2, 1, 0, 0], 7: [3, 2, 0, 0, 0, 3], 9: [-1, 0, 2, 2, 2, 0]],
        .minor: [2: [-1, -1, 0, 2, 3, 1], 4: [0, 2, 2, 0, 0, 0], 9: [-1, 0, 2, 2, 1, 0]],
        .seventh: [0: [-1, 3, 2, 3, 1, 0], 2: [-1, -1, 0, 2, 1, 2], 4: [0, 2, 0, 1, 0, 0], 7: [3, 2, 0, 0, 0, 1], 9: [-1, 0, 2, 0, 2, 0], 11: [-1, 2, 1, 2, 0, 2]],
        .maj7: [0: [-1, 3, 2, 0, 0, 0], 2: [-1, -1, 0, 2, 2, 2], 4: [0, 2, 1, 1, 0, 0], 5: [-1, -1, 3, 2, 1, 0], 7: [3, 2, 0, 0, 0, 2], 9: [-1, 0, 2, 1, 2, 0]],
        .m7: [2: [-1, -1, 0, 2, 1, 1], 4: [0, 2, 0, 0, 0, 0], 9: [-1, 0, 2, 0, 1, 0], 11: [-1, 2, 0, 2, 0, 2]],
        .sus2: [0: [-1, 3, 0, 0, 1, 3], 2: [-1, -1, 0, 2, 3, 0], 4: [0, 2, 4, 4, 0, 0], 7: [3, -1, 0, 2, 3, 3], 9: [-1, 0, 2, 2, 0, 0]],
        .sus4: [0: [-1, 3, 3, 0, 1, 1], 2: [-1, -1, 0, 2, 3, 3], 4: [0, 2, 2, 2, 0, 0], 7: [3, 3, 0, 0, 1, 3], 9: [-1, 0, 2, 2, 3, 0]],
        .add9: [0: [-1, 3, 2, 0, 3, 0], 4: [0, 2, 4, 1, 0, 0], 7: [3, 2, 0, 2, 0, 3], 9: [-1, 0, 2, 4, 2, 0]],
    ]

    /// E-form barre (root on the low E string) by family, frets above the barre.
    static let eForm: [Family: [Int]] = [
        .major: [0, 2, 2, 1, 0, 0], .minor: [0, 2, 2, 0, 0, 0], .seventh: [0, 2, 0, 1, 0, 0], .maj7: [0, -1, 1, 1, 0, -1],
        .m7: [0, 2, 0, 0, 0, 0], .sus2: [0, 2, 4, 4, 0, 0], .sus4: [0, 2, 2, 2, 0, 0], .add9: [0, 2, 4, 1, 0, 0],
    ]
    /// A-form barre (root on the A string).
    static let aForm: [Family: [Int]] = [
        .major: [-1, 0, 2, 2, 2, 0], .minor: [-1, 0, 2, 2, 1, 0], .seventh: [-1, 0, 2, 0, 2, 0], .maj7: [-1, 0, 2, 1, 2, 0],
        .m7: [-1, 0, 2, 0, 1, 0], .sus2: [-1, 0, 2, 2, 0, 0], .sus4: [-1, 0, 2, 2, 3, 0], .add9: [-1, 0, 2, 4, 2, 0],
    ]

    static func shape(_ frets: [Int], above barre: Int = 0) -> Shape {
        Shape(frets: frets.map { $0 < 0 ? nil : $0 + barre })
    }

    /// Searched shapes are kept: a song strums the same few chords on every bar and compile.
    private final class Memo: @unchecked Sendable {
        let lock = NSLock()
        var shapes: [String: Shape?] = [:]
    }
    private static let memo = Memo()

    /// The shape a guitarist would strum for `chord`, or nil when no playable shape exists (the
    /// texture then plays the written notes). Chords with their own `voicedNotes` never get here.
    public static func shape(for chord: Chord) -> Shape? {
        guard (0..<12).contains(chord.root), Chord.validIntervals(chord.effectiveIntervals) else { return nil }
        let key = "\(chord.root):\(chord.effectiveIntervals):\(chord.bassPitchClass):\(family(chord).map { "\($0)" } ?? "-")"
        memo.lock.lock()
        let known = memo.shapes[key]
        memo.lock.unlock()
        if let known { return known }
        let found = find(chord)
        memo.lock.lock()
        if memo.shapes.count > 512 { memo.shapes.removeAll() }
        memo.shapes[key] = .some(found)
        memo.lock.unlock()
        return found
    }

    static func find(_ chord: Chord) -> Shape? {
        let bass = chord.bassPitchClass
        let classes = Set(chord.effectiveIntervals.map { ($0 + chord.root) % 12 })
        if let family = family(chord) {
            let written = written(family, root: chord.root)
            if bass == chord.root { return written }
            // A slash or inversion bass the shape can take: search with that bass first.
            if let slash = search(classes.union([bass]), required: required(chord).union([bass]), bass: bass) { return slash }
            return written
        }
        let all = classes.union([bass])
        var attempts: [Set<Int>] = [required(chord, dropFifth: false, dropNinth: false), required(chord, dropFifth: true, dropNinth: false), required(chord, dropFifth: true, dropNinth: true)]
        attempts = attempts.map { $0.union([bass]) }
        for needed in attempts {
            if let found = search(all, required: needed, bass: bass) { return found }
        }
        // An unplayable bass: the chord over its own root.
        if bass != chord.root, let found = search(classes, required: required(chord, dropFifth: true, dropNinth: true), bass: chord.root) { return found }
        return nil
    }

    /// The pitches of `shape(for:)`, or nil.
    public static func pitches(for chord: Chord) -> [Int]? { shape(for: chord)?.pitches }

    static func written(_ family: Family, root: Int) -> Shape {
        if let frets = open[family]?[root] { return shape(frets) }
        let eBarre = (root - 4 + 12) % 12, aBarre = (root - 9 + 12) % 12
        // The lower barre is easier to reach; both stay within frets 1–9 or open.
        if eBarre <= aBarre, let frets = eForm[family] { return shape(frets, above: eBarre) }
        return shape(aForm[family] ?? [-1, 0, 2, 2, 2, 0], above: aBarre)
    }

    /// The pitch classes a shape must hold: root, third or suspension, sevenths and altered
    /// tones; the fifth (and then the ninth) may go.
    static func required(_ chord: Chord, dropFifth: Bool = false, dropNinth: Bool = false) -> Set<Int> {
        var intervals = chord.effectiveIntervals
        if dropFifth { intervals.removeAll { $0 == 7 } }
        if dropNinth { intervals.removeAll { $0 == 14 } }
        if intervals.count > 5 { intervals = Array(chord.requiredVoicingIntervals.prefix(5)) }
        return Set(intervals.map { ($0 + chord.root) % 12 })
    }

    /// Depth-first search over the strings: each string mutes or frets a chord tone (frets 0–9),
    /// fretted notes within the stretch, sounding strings contiguous up to high e, the lowest note
    /// on `bass` and between E2 and E4, every `required` tone present. Lowest position wins, then
    /// more strings, then more open strings.
    static func search(_ allowed: Set<Int>, required: Set<Int>, bass: Int) -> Shape? {
        var best: (score: Int, frets: [Int?])?
        var frets = [Int?](repeating: nil, count: 6)
        func finish() {
            let sounding = frets.enumerated().filter { $0.element != nil }
            guard sounding.count >= 4, let low = sounding.first else { return }
            // Contiguous from the lowest sounding string to the high e.
            guard sounding.count == 6 - low.offset else { return }
            let lowPitch = tuning[low.offset] + (low.element ?? 0)
            guard lowPitch % 12 == bass, (lowest...highestBass).contains(lowPitch) else { return }
            // 74: the lowest string must also be the lowest sound (an open D under an E♭ on the A string made E♭maj9 a D bass).
            guard sounding.allSatisfy({ tuning[$0.offset] + ($0.element ?? 0) >= lowPitch }) else { return }
            let classes = Set(sounding.map { (tuning[$0.offset] + ($0.element ?? 0)) % 12 })
            guard required.isSubset(of: classes) else { return }
            let fretted = sounding.compactMap(\.element).filter { $0 > 0 }
            let position = fretted.min() ?? 0
            let opens = sounding.count - fretted.count
            let score = position * 100 - sounding.count * 10 - opens
            if best == nil || score < best!.score { best = (score, frets) }
        }
        func visit(_ string: Int, low: Int?, high: Int?) {
            if string == 6 { finish(); return }
            // Muted only below the first sounding string.
            if frets[..<string].allSatisfy({ $0 == nil }) { frets[string] = nil; visit(string + 1, low: low, high: high) }
            for fret in 0...maxFret where allowed.contains((tuning[string] + fret) % 12) {
                var newLow = low, newHigh = high
                if fret > 0 {
                    newLow = min(low ?? fret, fret); newHigh = max(high ?? fret, fret)
                    if newHigh! - newLow! > stretch { continue }
                }
                frets[string] = fret
                visit(string + 1, low: newLow, high: newHigh)
                frets[string] = nil
            }
        }
        visit(0, low: nil, high: nil)
        return best.map { Shape(frets: $0.frets) }
    }
}
