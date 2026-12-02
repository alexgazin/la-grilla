import Foundation

// MARK: - 59 · Key and tempo of a take (architect B3)
//
// Key: Krumhansl–Kessler and Albrecht–Shanahan profiles correlated with the duration-weighted
// pitch-class histogram of the notes (plus the chroma of an instrument take); the top three with
// their scores. A song with chords keeps its own key; a song with a scale (including the nine
// handpan scales) snaps to that scale. Tempo of a free take: an onset-strength tempogram over
// 60–180 BPM with a preference for 80–140, then dynamic-programming beat tracking for the phase.

public enum KeyTempoEstimator {
    static let krumhanslMajor = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let krumhanslMinor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
    static let albrechtMajor = [0.238, 0.006, 0.111, 0.006, 0.137, 0.094, 0.016, 0.214, 0.009, 0.080, 0.008, 0.081]
    static let albrechtMinor = [0.220, 0.006, 0.104, 0.123, 0.019, 0.103, 0.012, 0.214, 0.062, 0.022, 0.061, 0.052]

    // MARK: Key

    /// The duration-weighted pitch-class histogram of notes (longer and louder notes count more).
    public static func histogram(_ notes: [TranscribedNote]) -> [Double] {
        var bins = [Double](repeating: 0, count: 12)
        for note in notes where note.duration > 0 {
            bins[((note.pitch % 12) + 12) % 12] += note.duration * (0.5 + Double(note.velocity) / 254) * (0.5 + 0.5 * note.confidence)
        }
        return bins
    }

    /// Major and minor keys ranked by fit, best first (at most `limit`); `chroma` (12 values) adds
    /// an instrument take's harmony.
    public static func keys(notes: [TranscribedNote], chroma: [Double]? = nil, limit: Int = 3) -> [KeyCandidate] {
        var bins = histogram(notes)
        if let chroma, chroma.count == 12 {
            let total = max(1e-9, chroma.reduce(0, +)), noteTotal = bins.reduce(0, +)
            let weight = noteTotal > 0 ? noteTotal : 1
            for index in 0..<12 { bins[index] += chroma[index] / total * weight }
        }
        return keys(histogram: bins, limit: limit)
    }

    public static func keys(histogram bins: [Double], limit: Int = 3) -> [KeyCandidate] {
        guard bins.count == 12, bins.reduce(0, +) > 0 else { return [] }
        var candidates: [KeyCandidate] = []
        for root in 0..<12 {
            let major = (correlation(bins, rotated(krumhanslMajor, root)) + correlation(bins, rotated(albrechtMajor, root))) / 2
            let minor = (correlation(bins, rotated(krumhanslMinor, root)) + correlation(bins, rotated(albrechtMinor, root))) / 2
            candidates.append(KeyCandidate(root: root, scale: "major", score: major))
            candidates.append(KeyCandidate(root: root, scale: "minor", score: minor))
        }
        return Array(candidates.sorted { $0.score > $1.score }.prefix(max(1, limit)))
    }

    /// How well notes fit a scale above `root` (0…1, the weighted share of in-scale notes); for the
    /// song's scale, handpans included.
    public static func fit(_ notes: [TranscribedNote], root: Int, intervals: [Int]) -> Double {
        let bins = histogram(notes), total = bins.reduce(0, +)
        guard total > 0 else { return 0 }
        let inside = Set(intervals.map { (($0 + root) % 12 + 12) % 12 })
        // In pitch-class order, as `total` was summed: a Set's order changes from launch to launch
        // and the sum's last bit with it (a take made of the scale must fit it exactly, every run).
        return (0..<12).filter(inside.contains).reduce(0) { $0 + bins[$1] } / total
    }

    /// The scale a take snaps to: the song's own scale (handpan layouts included) when the song has
    /// one or has chords, else the chosen candidate, else the song's key.
    public static func snapKey(project: Project, chosen: KeyCandidate?) -> (root: Int, intervals: [Int], handpan: [Int]?) {
        let hasChords = project.patterns.contains { !$0.chords.isEmpty }
        if project.scale != nil || hasChords || chosen == nil {
            return (project.keyRoot, project.scaleIntervals, project.instrumentPitches)
        }
        let key = chosen!
        return (key.root, key.intervals, nil)
    }

    static func rotated(_ profile: [Double], _ root: Int) -> [Double] {
        (0..<12).map { profile[((($0 - root) % 12) + 12) % 12] }
    }

    static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let meanA = a.reduce(0, +) / Double(a.count), meanB = b.reduce(0, +) / Double(b.count)
        var cross = 0.0, left = 0.0, right = 0.0
        for index in a.indices {
            let x = a[index] - meanA, y = b[index] - meanB
            cross += x * y; left += x * x; right += y * y
        }
        return cross / max(1e-12, sqrt(left * right))
    }

    // MARK: Tempo

    /// The tempo and beats of a free take from its onsets, or nil with too few of them.
    public static func tempo(onsets: [VoiceOnset], duration: Double, range: ClosedRange<Double> = 60...180) -> TempoEstimate? {
        let hop = VoiceSignal.hop
        let usable = onsets.filter { $0.time.isFinite && $0.time >= 0 && $0.time < duration && $0.strength.isFinite }
        guard usable.count >= 4, duration >= 2 else { return nil }
        let count = Int(duration / hop) + 1
        var envelope = [Double](repeating: 0, count: count)
        let peak = max(1e-9, usable.map(\.strength).max() ?? 1)
        for onset in usable {
            let centre = Int((onset.time / hop).rounded()), weight = 0.3 + 0.7 * min(1, onset.strength / peak)
            for offset in -4...4 {
                let index = centre + offset
                guard index >= 0, index < count else { continue }
                envelope[index] += weight * exp(-Double(offset * offset) / 4.5)
            }
        }
        let minimumLag = Int((60 / range.upperBound / hop).rounded(.down)), maximumLag = Int((60 / range.lowerBound / hop).rounded(.up))
        guard maximumLag < count else { return nil }
        let mean = envelope.reduce(0, +) / Double(count)
        let centred = envelope.map { $0 - mean }
        let energy = max(1e-12, centred.reduce(0) { $0 + $1 * $1 })
        var scores: [Int: Double] = [:]
        for lag in max(1, minimumLag - 1)...(maximumLag + 1) where lag < count {
            var sum = 0.0
            for index in 0..<(count - lag) { sum += centred[index] * centred[index + lag] }
            scores[lag] = sum / energy
        }
        func weighted(_ lag: Int) -> Double {
            let bpm = 60 / (Double(lag) * hop)
            let prior = exp(-0.5 * pow(log2(bpm / 110) / 0.75, 2))
            return (scores[lag] ?? 0) * prior
        }
        guard let best = (minimumLag...maximumLag).max(by: { weighted($0) < weighted($1) }), (scores[best] ?? 0) > 0 else { return nil }
        var lag = Double(best)
        if let left = scores[best - 1], let centre = scores[best], let right = scores[best + 1] {
            let denominator = left - 2 * centre + right
            if abs(denominator) > 1e-12 { lag += min(0.5, max(-0.5, 0.5 * (left - right) / denominator)) }
        }
        let bpm = 60 / (lag * hop)
        let beats = track(envelope, period: lag)
        let first = beats.first ?? 0
        return TempoEstimate(bpm: bpm, firstBeat: first, confidence: min(1, max(0, scores[best] ?? 0)), beats: beats)
    }

    /// Dynamic-programming beat tracking (Ellis 2007) on the onset envelope; beat times in seconds.
    static func track(_ envelope: [Double], period: Double) -> [Double] {
        let count = envelope.count
        guard count > Int(period) * 2, period >= 2 else { return [] }
        let peak = max(1e-9, envelope.max() ?? 1)
        let local = envelope.map { $0 / peak }
        var score = local, previous = [Int](repeating: -1, count: count)
        let low = max(1, Int(period / 2)), high = Int(period * 2)
        let tightness = 6.0
        for index in 0..<count {
            var bestValue = -Double.infinity, bestIndex = -1
            let from = max(0, index - high), to = index - low
            guard to >= from else { continue }
            for candidate in from...to {
                let interval = Double(index - candidate)
                let penalty = tightness * pow(log(interval / period), 2)
                let value = score[candidate] - penalty
                if value > bestValue { bestValue = value; bestIndex = candidate }
            }
            if bestIndex >= 0, bestValue > 0 { score[index] = local[index] + bestValue; previous[index] = bestIndex }
        }
        let tail = max(0, count - Int(period.rounded()))
        guard var index = (tail..<count).max(by: { score[$0] < score[$1] }) else { return [] }
        var beats: [Int] = []
        while index >= 0 { beats.append(index); index = previous[index] }
        return beats.reversed().map { Double($0) * VoiceSignal.hop }
    }
}
