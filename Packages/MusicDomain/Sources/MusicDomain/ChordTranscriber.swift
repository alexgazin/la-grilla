import AudioDSP
import Foundation

// MARK: - 59 · Chords from an instrument take (architect B4)
//
// Beat-synchronous chroma (the analyzer's CQT chroma, averaged per beat of the song's tempo or of
// the free take's own beats) against templates for major, minor, 7, maj7, m7, sus4, dim and "no
// chord"; an HMM (self-transition 0.9) and Viterbi pick the sequence, the per-beat posteriors give
// each chord its confidence and two runners-up. The lowest stable pitch, when it is another chord
// tone, makes a slash chord. Always available: no neural network.

public enum ChordTranscriber {
    /// The chord kinds the templates know, with their `Quality`.
    static let kinds: [(quality: Quality, intervals: [Int], weights: [Double])] = [
        (.major, [0, 4, 7], [1, 0.85, 0.9]),
        (.minor, [0, 3, 7], [1, 0.85, 0.9]),
        (.seventh, [0, 4, 7, 10], [1, 0.8, 0.85, 0.7]),
        (.maj7, [0, 4, 7, 11], [1, 0.8, 0.85, 0.7]),
        (.m7, [0, 3, 7, 10], [1, 0.8, 0.85, 0.7]),
        (.sus4, [0, 5, 7], [1, 0.85, 0.9]),
        (.dim, [0, 3, 6], [1, 0.85, 0.85]),
    ]
    static let selfTransition = 0.9
    static let sharpness = 18.0
    static let noChordScore = 0.55

    /// Beat times (seconds) at `bpm` from `firstBeat` to the end of the take.
    public static func beats(duration: Double, bpm: Double, firstBeat: Double = 0) -> [Double] {
        guard duration > 0, bpm.isFinite, bpm > 0 else { return [] }
        let period = 60 / bpm
        var start = firstBeat.truncatingRemainder(dividingBy: period)
        if start < 0 { start += period }
        return Array(stride(from: start, to: duration, by: period))
    }

    /// The chroma of the whole take (12 values) for the key.
    public static func totalChroma(_ signal: VoiceSignal) -> [Double] {
        var total = [Double](repeating: 0, count: 12)
        let frames = signal.chroma.count / 12
        for frame in 0..<frames { for pc in 0..<12 { total[pc] += Double(signal.chroma[frame * 12 + pc]) } }
        return total
    }

    /// The states: one per root and kind, plus "no chord" last.
    static var stateCount: Int { 12 * kinds.count + 1 }

    static func template(_ state: Int) -> [Double]? {
        guard state < 12 * kinds.count else { return nil }
        let root = state / kinds.count, kind = kinds[state % kinds.count]
        var vector = [Double](repeating: 0, count: 12)
        for (interval, weight) in zip(kind.intervals, kind.weights) { vector[(root + interval) % 12] = weight }
        let norm = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        return vector.map { $0 / norm }
    }

    static func chord(_ state: Int) -> Chord? {
        guard state < 12 * kinds.count else { return nil }
        return Chord(root: state / kinds.count, quality: kinds[state % kinds.count].quality)
    }

    /// The chords of a take on the given beats, and whether it sounded one note at a time.
    public static func chords(_ signal: VoiceSignal, beats: [Double]) -> (chords: [TranscribedChord], monophonic: Bool) {
        let frameCount = min(signal.frames.count, signal.chroma.count / 12)
        guard frameCount > 0, !beats.isEmpty else { return ([], false) }
        let edges = beats + [signal.duration]
        var vectors: [[Double]?] = []
        var loudness: [Double] = []
        var richness: [Double] = []
        let templates = (0..<(12 * kinds.count)).compactMap(template)
        for index in 0..<beats.count {
            let first = VoiceTranscriber.frameIndex(edges[index], frames: signal.frames)
            let last = max(first + 1, VoiceTranscriber.frameIndex(edges[index + 1], frames: signal.frames))
            var sum = [Double](repeating: 0, count: 12), level = 0.0, counted = 0
            for frame in first..<min(last, frameCount) {
                for pc in 0..<12 { sum[pc] += Double(signal.chroma[frame * 12 + pc]) }
                level += Double(signal.frames[frame].rms); counted += 1
            }
            let norm = sqrt(sum.reduce(0) { $0 + $1 * $1 })
            loudness.append(counted > 0 ? 20 * log10(max(1e-6, level / Double(counted))) : -120)
            if norm > 1e-9 {
                let unit = sum.map { $0 / norm }
                vectors.append(unit)
                let peak = unit.max() ?? 1
                richness.append(Double(unit.filter { $0 >= 0.6 * peak }.count))
            } else { vectors.append(nil) }
        }
        let floor = VoiceTranscriber.percentile(loudness.sorted(), 0.9).map { $0 - 30 } ?? -60
        // Emission probabilities per beat (softmax of template similarity).
        var emissions: [[Double]] = []
        for (index, vector) in vectors.enumerated() {
            var scores = [Double](repeating: 0, count: stateCount)
            if let vector, loudness[index] > max(-60, floor) {
                for (state, template) in templates.enumerated() { scores[state] = zip(vector, template).reduce(0) { $0 + $1.0 * $1.1 } }
                scores[stateCount - 1] = noChordScore
            } else {
                scores[stateCount - 1] = 1
            }
            let peak = scores.max() ?? 0
            let raised = scores.map { exp(sharpness * ($0 - peak)) }
            let total = raised.reduce(0, +)
            emissions.append(raised.map { $0 / total })
        }
        let path = viterbi(emissions)
        // Monophonic: the voiced beats rarely hold more than one strong pitch class.
        let voicedRichness = zip(richness.indices, richness).filter { vectors[$0.0] != nil && loudness[$0.0] > max(-60, floor) }.map(\.1)
        let monophonic = !voicedRichness.isEmpty && voicedRichness.reduce(0, +) / Double(voicedRichness.count) < 1.5
        guard !monophonic else { return ([], true) }
        var result: [TranscribedChord] = []
        var start = 0
        while start < path.count {
            var end = start + 1
            while end < path.count, path[end] == path[start] { end += 1 }
            if let base = chord(path[start]) {
                var posterior = [Double](repeating: 0, count: stateCount)
                for beat in start..<end { for state in 0..<stateCount { posterior[state] += emissions[beat][state] } }
                posterior = posterior.map { $0 / Double(end - start) }
                let ranked = (0..<(12 * kinds.count)).sorted { posterior[$0] > posterior[$1] }
                let alternatives = ranked.filter { $0 != path[start] }.prefix(2).compactMap { state in chord(state).map { (chord: $0, confidence: posterior[state]) } }
                var found = base
                if let bass = bassPitchClass(signal, from: edges[start], to: edges[end]), bass != base.root,
                   base.effectiveIntervals.map({ (base.root + $0) % 12 }).contains(bass) { found.slashBass = bass }
                result.append(TranscribedChord(onset: edges[start], duration: edges[end] - edges[start], chord: found,
                                               confidence: min(1, posterior[path[start]]), alternatives: alternatives))
            }
            start = end
        }
        return (result, false)
    }

    /// Viterbi over beats with a sticky transition matrix.
    static func viterbi(_ emissions: [[Double]]) -> [Int] {
        let states = stateCount
        guard !emissions.isEmpty else { return [] }
        let stay = log(selfTransition), move = log((1 - selfTransition) / Double(states - 1))
        var score = emissions[0].map { log(max(1e-300, $0)) - log(Double(states)) }
        var back: [[Int]] = []
        for beat in 1..<max(1, emissions.count) where beat < emissions.count {
            let best = score.indices.max { score[$0] < score[$1] } ?? 0
            var next = [Double](repeating: 0, count: states), pointers = [Int](repeating: 0, count: states)
            for state in 0..<states {
                let fromSelf = score[state] + stay, fromBest = score[best] + move
                if fromSelf >= fromBest { next[state] = fromSelf; pointers[state] = state } else { next[state] = fromBest; pointers[state] = best }
                next[state] += log(max(1e-300, emissions[beat][state]))
            }
            back.append(pointers); score = next
        }
        var state = score.indices.max { score[$0] < score[$1] } ?? 0
        var path = [state]
        for pointers in back.reversed() { state = pointers[state]; path.append(state) }
        return path.reversed()
    }

    /// The pitch class of the lowest steady pitch (the bass) in a stretch, when there is one.
    static func bassPitchClass(_ signal: VoiceSignal, from start: Double, to end: Double) -> Int? {
        let first = VoiceTranscriber.frameIndex(start, frames: signal.frames), last = VoiceTranscriber.frameIndex(end, frames: signal.frames)
        guard last > first else { return nil }
        var counts = [Int](repeating: 0, count: 12), voiced = 0
        for frame in signal.frames[first..<last] where frame.voicedProb >= 0.3 && frame.f0 >= 38 && frame.f0 <= 262 {
            guard let midi = frame.midi else { continue }
            counts[((Int(midi.rounded()) % 12) + 12) % 12] += 1; voiced += 1
        }
        guard voiced >= max(3, (last - first) / 3), let best = counts.indices.max(by: { counts[$0] < counts[$1] }), Double(counts[best]) >= 0.6 * Double(voiced) else { return nil }
        return best
    }

    /// The chords as `ChordEvent`s of a part: seconds → ticks at `bpm`, snapped to beats, no
    /// overlaps, inside `length`.
    public static func events(_ chords: [TranscribedChord], bpm: Double, length: Int, offsetSeconds: Double = 0) -> [ChordEvent] {
        guard bpm.isFinite, bpm > 0, length > 0 else { return [] }
        let ticksPerSecond = bpm / 60 * Double(ppq)
        var result: [ChordEvent] = []
        for chord in chords {
            let start = Int(((chord.onset - offsetSeconds) * ticksPerSecond / Double(ppq)).rounded()) * ppq
            let end = Int(((chord.onset + chord.duration - offsetSeconds) * ticksPerSecond / Double(ppq)).rounded()) * ppq
            let tick = max(result.last.map { $0.tick + $0.duration } ?? 0, max(0, start))
            let stop = min(length, end)
            guard stop > tick else { continue }
            if let last = result.last, last.chord == chord.chord, last.tick + last.duration == tick {
                result[result.count - 1].duration = stop - last.tick
            } else { result.append(ChordEvent(tick: tick, duration: stop - tick, chord: chord.chord)) }
        }
        return result
    }
}
