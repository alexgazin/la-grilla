import AudioDSP
import Foundation

// MARK: - 59 · Beatbox → drums (architect B4)
//
// Each onset is described over its first 40–60 ms (low-band and high-band shares, spectral
// centroid, flatness, loudness) plus how long it rings (decay). Rules tell kick, snare, closed and
// open hat apart by default; three examples of each sound from the musician ("Teach me your
// sounds") switch to nearest-centroid on z-scored features. The calibration stays on this iPhone
// (`UserDefaults`). The result is a `DrumTake(label: "Beatbox")` on the drum track.

/// What a beatbox hit sounds like, measured on the analyzer frames after its onset.
public struct BeatboxFeatures: Codable, Equatable, Sendable {
    public var centroid: Double
    public var lowRatio: Double
    public var highRatio: Double
    public var flatness: Double
    /// Seconds until the level falls 12 dB under the hit's peak (at most 0.5).
    public var decay: Double
    /// Peak level in dBFS.
    public var level: Double
    public init(centroid: Double, lowRatio: Double, highRatio: Double, flatness: Double, decay: Double, level: Double) {
        self.centroid = centroid; self.lowRatio = lowRatio; self.highRatio = highRatio; self.flatness = flatness
        self.decay = decay; self.level = level
    }
    /// The features compared between sounds (the level is not: a quiet kick is still a kick).
    var vector: [Double] {
        [log2(max(50, centroid)), lowRatio * 4, highRatio * 4, flatness * 3, log2(max(0.01, decay))]
    }
}

/// The musician's own sounds: up to three examples per class, stored on this iPhone.
public struct BeatboxCalibration: Codable, Equatable, Sendable {
    public static let examplesPerClass = 3
    public static let defaultsKey = "voice.beatbox.calibration.v1"
    /// The classes a calibration teaches (open hat is optional).
    public static let required: [BeatboxClass] = [.kick, .snare, .closedHat]
    public var examples: [BeatboxClass: [BeatboxFeatures]]

    public init(examples: [BeatboxClass: [BeatboxFeatures]] = [:]) { self.examples = examples }

    /// Every required class has its three examples.
    public var isComplete: Bool { Self.required.allSatisfy { (examples[$0]?.count ?? 0) >= Self.examplesPerClass } }
    public func count(_ kind: BeatboxClass) -> Int { examples[kind]?.count ?? 0 }

    /// The outcome of offering one more example.
    public enum Verdict: Equatable, Sendable {
        case accepted
        /// Too close to another taught sound ("That sounds like the kick").
        case soundsLike(BeatboxClass)
        /// This class already has its three examples.
        case full
    }

    /// Adds `features` as an example of `kind` unless it is closer to another taught sound.
    public mutating func add(_ features: BeatboxFeatures, as kind: BeatboxClass) -> Verdict {
        guard count(kind) < Self.examplesPerClass else { return .full }
        if let other = closestOther(features, than: kind) { return .soundsLike(other) }
        examples[kind, default: []].append(features)
        return .accepted
    }

    /// Another taught class this sound is too close to (nil when it is distinct enough).
    func closestOther(_ features: BeatboxFeatures, than kind: BeatboxClass) -> BeatboxClass? {
        let taught = examples.filter { $0.key != kind && !$0.value.isEmpty }
        guard !taught.isEmpty else { return nil }
        let scale = scaling(including: [features])
        let point = scale.normalize(features.vector)
        let own = (examples[kind] ?? []).map { scale.normalize($0.vector) }
        let ownDistance = own.isEmpty ? Double.infinity : distance(point, centroid(own))
        var nearest: (BeatboxClass, Double)?
        for (other, list) in taught {
            let d = distance(point, centroid(list.map { scale.normalize($0.vector) }))
            if nearest == nil || d < nearest!.1 { nearest = (other, d) }
        }
        guard let found = nearest, found.1 < 1.1, found.1 < ownDistance else { return nil }
        return found.0
    }

    /// Nearest centroid on z-scored features: the class, its confidence and the runner-up.
    public func classify(_ features: BeatboxFeatures) -> (kind: BeatboxClass, confidence: Double, runnerUp: BeatboxClass?)? {
        let taught = examples.filter { !$0.value.isEmpty }
        guard taught.count >= 2 else { return nil }
        let scale = scaling(including: [])
        let point = scale.normalize(features.vector)
        let ranked = taught.map { kind, list in (kind, distance(point, centroid(list.map { scale.normalize($0.vector) }))) }
            .sorted { $0.1 < $1.1 }
        let first = ranked[0], second = ranked[1]
        let confidence = (second.1 - first.1) / max(1e-9, second.1 + first.1)
        // An open hat that was not taught: a closed hat that rings is open.
        var kind = first.0
        if kind == .closedHat, examples[.openHat]?.isEmpty != false, features.decay >= 0.18 { kind = .openHat }
        return (kind, min(1, max(0, confidence * 2)), second.0)
    }

    /// Weights after z-scoring: ringing matters less than colour (it only tells the hats apart).
    static let weights = [1.0, 1, 1, 1, 0.5]

    struct Scaling {
        var mean: [Double]
        var deviation: [Double]
        func normalize(_ vector: [Double]) -> [Double] {
            vector.indices.map { index in (vector[index] - mean[index]) / deviation[index] * (index < BeatboxCalibration.weights.count ? BeatboxCalibration.weights[index] : 1) }
        }
    }

    func scaling(including extra: [BeatboxFeatures]) -> Scaling {
        let vectors = (examples.values.flatMap { $0 } + extra).map(\.vector)
        let size = BeatboxFeatures(centroid: 1, lowRatio: 0, highRatio: 0, flatness: 0, decay: 0.1, level: 0).vector.count
        guard !vectors.isEmpty else { return Scaling(mean: [Double](repeating: 0, count: size), deviation: [Double](repeating: 1, count: size)) }
        let mean = (0..<size).map { index in vectors.reduce(0) { $0 + $1[index] } / Double(vectors.count) }
        let deviation = (0..<size).map { index in
            max(0.25, sqrt(vectors.reduce(0) { $0 + pow($1[index] - mean[index], 2) } / Double(vectors.count)))
        }
        return Scaling(mean: mean, deviation: deviation)
    }

    func centroid(_ points: [[Double]]) -> [Double] {
        guard let first = points.first else { return [] }
        return first.indices.map { index in points.reduce(0) { $0 + $1[index] } / Double(points.count) }
    }

    func distance(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count else { return .infinity }
        return sqrt(zip(a, b).reduce(0) { $0 + pow($1.0 - $1.1, 2) })
    }

    // MARK: Storage (this iPhone only)

    public static func load(_ defaults: UserDefaults = .standard) -> BeatboxCalibration? {
        guard let data = defaults.data(forKey: defaultsKey), let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        var examples: [BeatboxClass: [BeatboxFeatures]] = [:]
        for (key, value) in stored.examples { if let kind = BeatboxClass(rawValue: key) { examples[kind] = Array(value.prefix(examplesPerClass)) } }
        let calibration = BeatboxCalibration(examples: examples)
        return calibration.isComplete ? calibration : nil
    }
    public func save(_ defaults: UserDefaults = .standard) {
        let stored = Stored(examples: Dictionary(uniqueKeysWithValues: examples.map { ($0.key.rawValue, $0.value) }))
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Self.defaultsKey) }
    }
    public static func reset(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: defaultsKey) }
    private struct Stored: Codable { var examples: [String: [BeatboxFeatures]] }
}

public enum BeatboxTranscriber {
    /// The hits of a beatbox take: one per onset, classified by the calibration when there is one,
    /// else by the rules; velocity from the hit's loudness.
    public static func hits(_ signal: VoiceSignal, calibration: BeatboxCalibration? = nil) -> [TranscribedHit] {
        let frames = signal.frames
        guard !frames.isEmpty else { return [] }
        let onsets = hitOnsets(signal)
        var measured: [(time: Double, features: BeatboxFeatures)] = []
        for (index, onset) in onsets.enumerated() {
            let next = index + 1 < onsets.count ? onsets[index + 1] : signal.duration
            if let features = features(at: onset, until: next, frames: frames) { measured.append((onset, features)) }
        }
        let levels = measured.map(\.features.level).sorted()
        let low = VoiceTranscriber.percentile(levels, 0.1) ?? -30, high = max(low + 6, VoiceTranscriber.percentile(levels, 0.95) ?? -10)
        return measured.map { hit in
            let decision = calibration?.classify(hit.features) ?? classify(hit.features)
            let fraction = min(1, max(0, (hit.features.level - low) / (high - low)))
            return TranscribedHit(onset: hit.time, kind: decision.kind, velocity: Int((40 + fraction * 87).rounded()),
                                  confidence: decision.confidence, runnerUp: decision.runnerUp)
        }
    }

    /// Onsets of the take: the analyzer's (with a lower threshold than melody), else level rises.
    static func hitOnsets(_ signal: VoiceSignal) -> [Double] {
        let frames = signal.frames
        let floor = VoiceTranscriber.percentile(frames.map(\.decibels).sorted(), 0.2) ?? -60
        let loudEnough: (Double) -> Bool = { time in
            let index = VoiceTranscriber.frameIndex(time, frames: frames)
            let peak = frames[index..<min(frames.count, index + 5)].map(\.decibels).max() ?? -120
            return peak - floor >= 10 && peak > -55
        }
        var times = signal.onsets.map(\.time).filter { $0 >= 0 && $0 < signal.duration && loudEnough($0) }.sorted()
        if times.isEmpty {
            let levels = frames.map(\.decibels)
            var last = -1_000
            for index in 1..<max(1, frames.count) {
                let before = levels[max(0, index - 4)..<index].min() ?? levels[index]
                if levels[index] - before >= 10, index - last >= 6, loudEnough(Double(frames[index].time)) {
                    times.append(Double(frames[index].time)); last = index
                }
            }
        }
        var spaced: [Double] = []
        for time in times where spaced.last.map({ time - $0 >= 0.05 }) ?? true { spaced.append(time) }
        return spaced
    }

    /// The features of a hit from the frames of its first 50 ms, and its decay before the next hit.
    public static func features(at onset: Double, until next: Double, frames: [LGVoiceFrame]) -> BeatboxFeatures? {
        let start = VoiceTranscriber.frameIndex(onset, frames: frames)
        let end = min(frames.count, start + 6)
        guard end > start else { return nil }
        let head = frames[start..<end]
        let weights = head.map { Double($0.rms) }
        let total = max(1e-12, weights.reduce(0, +))
        func mean(_ value: (LGVoiceFrame) -> Float) -> Double { zip(head, weights).reduce(0) { $0 + Double(value($1.0)) * $1.1 } / total }
        let peakIndex = (start..<end).max { frames[$0].rms < frames[$1].rms } ?? start
        let peak = frames[peakIndex].decibels
        let stop = min(frames.count, VoiceTranscriber.frameIndex(min(next, onset + 0.5), frames: frames) + 1)
        var decay = Double(stop - peakIndex) * VoiceSignal.hop
        if stop > peakIndex {
            for index in peakIndex..<stop where frames[index].decibels <= peak - 12 { decay = Double(frames[index].time - frames[peakIndex].time); break }
        }
        return BeatboxFeatures(centroid: mean(\.centroid), lowRatio: mean(\.lowRatio), highRatio: mean(\.highRatio), flatness: mean(\.flatness),
                               decay: min(0.5, max(0.01, decay)), level: peak)
    }

    /// Default rules: a low, dark hit is a kick; a bright, noisy mid hit a snare; a high hiss a hat
    /// (open when it rings ≥ 180 ms).
    public static func classify(_ features: BeatboxFeatures) -> (kind: BeatboxClass, confidence: Double, runnerUp: BeatboxClass?) {
        func sigmoid(_ x: Double) -> Double { 1 / (1 + exp(-x)) }
        let logCentroid = log2(max(50, features.centroid))
        let kick = sigmoid((features.lowRatio - 0.25) / 0.08) * sigmoid((log2(900) - logCentroid) / 0.4)
        let hat = max(sigmoid((features.highRatio - 0.3) / 0.08), sigmoid((logCentroid - log2(5_000)) / 0.3)) * sigmoid((0.2 - features.lowRatio) / 0.06)
        let snare = sigmoid((logCentroid - log2(1_000)) / 0.4) * sigmoid((log2(5_500) - logCentroid) / 0.4) * sigmoid((features.flatness - 0.2) / 0.08)
            * sigmoid((0.3 - features.lowRatio) / 0.08)
        var ranked: [(BeatboxClass, Double)] = [(.kick, kick), (.snare, snare), (.closedHat, hat)].sorted { $0.1 > $1.1 }
        if ranked[0].0 == .closedHat, features.decay >= 0.18 { ranked[0].0 = .openHat }
        let total = max(1e-9, ranked[0].1 + ranked[1].1)
        let confidence = ranked[0].1 < 0.05 ? 0.1 : (ranked[0].1 - ranked[1].1) / total
        return (ranked[0].0, min(1, max(0, confidence)), ranked[1].0)
    }

    /// Kick and snare are hard to tell apart: a third of them came out unsure against each other.
    public static func confused(_ hits: [TranscribedHit]) -> Bool {
        let pair = hits.filter { [.kick, .snare].contains($0.kind) }
        guard pair.count >= 4 else { return false }
        let unsure = pair.filter { $0.isUnsure && [.kick, .snare].contains($0.runnerUp ?? .rim) }.count
        return Double(unsure) / Double(pair.count) >= 0.34
    }

    /// "32 hits · kick 12 · snare 8 · hat 12" counts.
    public static func counts(_ hits: [TranscribedHit]) -> (total: Int, kick: Int, snare: Int, hat: Int) {
        (hits.count, hits.filter { $0.kind == .kick }.count, hits.filter { $0.kind == .snare }.count,
         hits.filter { $0.kind == .closedHat || $0.kind == .openHat }.count)
    }
}
