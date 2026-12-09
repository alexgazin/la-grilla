import Foundation

// MARK: - 59 · The true-peak ceiling of studio exports
//
// The kernel's limiter holds samples at −2 dBFS (`StudioMix.limiterCeilingDB`), not the peaks
// between them, so a hot song could still measure just over −1 dBTP. Studio exports therefore end
// with this stage: a stereo-linked look-ahead gain whose detector is exactly the meter's
// (`LoudnessMeter.truePeak`, 4× oversampled, BS.1770-4 Annex 2). It holds the gain flat across
// the interpolation window of every sample it has to turn down, ramps into it over 2 ms and back
// out over 80 ms, and aims 0.15 dB under the promise for the ramps and the 16/24-bit rounding.
// While nothing reaches the ceiling the gain is exactly 1: the samples pass unchanged, only
// delayed by `latency`, which the renderer drops, so a song under the ceiling writes the same
// bytes as before. The mix and master settings are untouched; live playback does not use it.

struct TruePeakCeiling {
    /// What a studio export promises (the sheet's "Limiter −1 dBFS").
    static let ceilingDBTP = -1.0
    /// Where the stage aims once it engages.
    static let aimDBTP = -1.15
    /// Future samples the 4× interpolation needs (the meter's window is 7 behind, 8 ahead).
    static let lookahead = 8
    /// The gain stays at its minimum this far either side of a sample it turns down: wider than
    /// the interpolation window, so every interpolated point near a peak sees one gain.
    static let hold = 16

    let attack: Int
    /// Frames the output trails the input: the renderer drops this many and flushes with zeros.
    let latency: Int
    private let limit = pow(10, TruePeakCeiling.aimDBTP / 20)
    private let releaseStep: Double
    private let phases: [Double] = LoudnessMeter.truePeakPhases.flatMap { $0 }
    private let mask: Int
    private var left: [Float]
    private var right: [Float]
    /// The gain each sample allows (1 when it is under the ceiling), by frame.
    private var allowed: [Double]
    private var pushed = 0
    private var lastBinding = Int.min / 2
    private var gain = 1.0
    /// True once any sample had to be turned down (for the receipt and tests).
    private(set) var engaged = false

    init(sampleRate: Int) {
        attack = max(16, sampleRate / 500)
        latency = Self.lookahead + Self.hold + attack
        releaseStep = 1 - exp(-1 / (0.08 * Double(max(8_000, sampleRate))))
        var size = 64
        while size < latency + Self.hold + 32 { size *= 2 }
        mask = size - 1
        left = [Float](repeating: 0, count: size)
        right = left
        allowed = [Double](repeating: 1, count: size)
    }

    /// Takes `count` frames from `left`/`right` and writes the frames that leave the stage over
    /// their start; returns how many (fewer than `count` only while the look-ahead fills).
    mutating func process(left inputLeft: inout [Float], right inputRight: inout [Float], count: Int) -> Int {
        var written = 0
        for index in 0..<count {
            if let out = push(inputLeft[index], inputRight[index]) {
                inputLeft[written] = out.0; inputRight[written] = out.1
                written += 1
            }
        }
        return written
    }

    /// One frame in; the frame `latency` earlier out once there is one.
    mutating func push(_ l: Float, _ r: Float) -> (Float, Float)? {
        let n = pushed
        left[n & mask] = l; right[n & mask] = r
        pushed += 1
        let detected = n - Self.lookahead
        if detected >= 0 {
            let peak = max(truePeak(left, around: detected), truePeak(right, around: detected))
            let value = peak > limit ? limit / peak : 1
            allowed[detected & mask] = value
            if value < 1 { lastBinding = detected; engaged = true }
        }
        let frame = n - latency
        guard frame >= 0 else { return nil }
        let g = nextGain(frame)
        let sourceLeft = left[frame & mask], sourceRight = right[frame & mask]
        if g == 1 { return (sourceLeft, sourceRight) }
        return (sourceLeft * Float(g), sourceRight * Float(g))
    }

    /// The meter's value at `index`: the sample and the three points after it, 4× oversampled.
    private func truePeak(_ channel: [Float], around index: Int) -> Double {
        var top = abs(Double(channel[index & mask]))
        for phase in 0..<3 {
            var sum = 0.0
            for tap in 0..<16 {
                let at = index - 7 + tap
                sum += phases[phase * 16 + tap] * Double(at < 0 ? 0 : channel[at & mask])
            }
            top = max(top, abs(sum))
        }
        return top
    }

    /// The gain of `frame`: at most what every sample within `hold` allows, ramping down over
    /// `attack` before a peak, and rising back no faster than the release.
    private mutating func nextGain(_ frame: Int) -> Double {
        if gain == 1, lastBinding < frame - Self.hold { return 1 }
        var target = 1.0
        for offset in -Self.hold...Self.hold where frame + offset >= 0 {
            target = min(target, allowed[(frame + offset) & mask])
        }
        for step in 1...attack {
            let value = allowed[(frame + Self.hold + step) & mask]
            guard value < 1 else { continue }
            target = min(target, value + (1 - value) * Double(step) / Double(attack + 1))
        }
        gain = min(target, gain + (1 - gain) * releaseStep)
        if gain > 0.999_999, lastBinding < frame - Self.hold { gain = 1 }
        return gain
    }
}
