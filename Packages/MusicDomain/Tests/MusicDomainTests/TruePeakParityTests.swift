import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 61 · The last stage of mastering 2.0 is a C++ port of the Swift `TruePeakCeiling` (BUILD61_ARCHITECT §A5.2, §B3):
/// on the same signals both give the same gain for every frame (≤ 1e-6) and the same samples, at 44.1 and 48 kHz,
/// whether nothing reaches the aim, a sine puts its peaks between samples, or full-scale noise and a square wave
/// push far over it. The C++ loudness analysis the measurement uses agrees with the Swift `LoudnessMeter`.
struct TruePeakParityTests {
    private static func signals(rate: Int) -> [(String, [Float], [Float])] {
        var seed: UInt32 = 0x5EED_0061
        func noise() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) }
        let count = rate / 3
        let quiet = (0..<count).map { Float(0.4 * sin(2 * Double.pi * 440 * Double($0) / Double(rate))) }
        let between = (0..<count).map { Float(1.0 * sin(2 * Double.pi * Double($0) / 4 + Double.pi / 4)) }
        let loudNoise = (0..<count).map { _ in noise() }
        let otherNoise = (0..<count).map { _ in noise() * 0.8 }
        let square = (0..<count).map { Float(($0 / 37) % 2 == 0 ? 0.99 : -0.99) }
        let bursts = (0..<count).map { index -> Float in
            let t = Double(index) / Double(rate), envelope = (index / (rate / 10)) % 2 == 0 ? 1.0 : 0.2
            return Float(envelope * (0.7 * sin(2 * Double.pi * 3_000 * t) + 0.5 * sin(2 * Double.pi * 11_000 * t)))
        }
        return [("quiet sine", quiet, quiet), ("peaks between samples", between, quiet), ("full-scale noise", loudNoise, otherNoise),
                ("square", square, square.map { -$0 }), ("bright bursts", bursts, loudNoise.map { $0 * 0.3 })]
    }

    @Test func theCppCeilingMatchesTheSwiftStage() throws {
        for rate in [44_100, 48_000] {
            for (name, left, right) in Self.signals(rate: rate) {
                // Swift: the export stage.
                var swift = TruePeakCeiling(sampleRate: rate)
                var sl = left + [Float](repeating: 0, count: swift.latency), sr = right + [Float](repeating: 0, count: swift.latency)
                let swiftReady = swift.process(left: &sl, right: &sr, count: sl.count)
                // C++: the kernel's ceiling, aiming where the Swift stage aims.
                let stage = try #require(lg_true_peak_create(Int32(rate), TruePeakCeiling.aimDBTP))
                defer { lg_true_peak_destroy(stage) }
                #expect(Int(lg_true_peak_latency(stage)) == swift.latency)
                var cl = left + [Float](repeating: 0, count: swift.latency), cr = right + [Float](repeating: 0, count: swift.latency)
                var gains = [Double](repeating: 1, count: cl.count)
                let cReady = cl.withUnsafeMutableBufferPointer { l in cr.withUnsafeMutableBufferPointer { r in gains.withUnsafeMutableBufferPointer { g in
                    Int(lg_true_peak_process(stage, l.baseAddress, r.baseAddress, Int32(l.count), g.baseAddress))
                } } }
                #expect(cReady == swiftReady && cReady == left.count, "\(name) at \(rate): every frame comes out once")
                var worstSample: Float = 0, worstGain = 0.0, turnedDown = 0
                for index in 0..<cReady {
                    worstSample = max(worstSample, abs(cl[index] - sl[index]), abs(cr[index] - sr[index]))
                    if gains[index] < 1 { turnedDown += 1 }
                    let source = max(abs(left[index]), abs(right[index]))
                    if source > 1e-3 {
                        let swiftGain = Double(max(abs(sl[index]), abs(sr[index]))) / Double(source)
                        worstGain = max(worstGain, abs(swiftGain - gains[index]))
                    }
                }
                #expect(worstSample <= 1e-6, "\(name) at \(rate): samples differ by \(worstSample)")
                #expect(worstGain <= 1e-6, "\(name) at \(rate): gains differ by \(worstGain)")
                #expect((turnedDown > 0) == swift.engaged, "\(name) at \(rate): both engage or neither")
                if name == "quiet sine" { #expect(turnedDown == 0 && lg_true_peak_max_reduction(stage) == 0) }
                else { #expect(turnedDown > 0 && lg_true_peak_max_reduction(stage) > 0.5) }
                let held = LoudnessMeter.truePeakDBTP(channels: [Array(cl.prefix(cReady)), Array(cr.prefix(cReady))])
                #expect(held <= TruePeakCeiling.ceilingDBTP, "\(name) at \(rate): \(held) dBTP")
            }
        }
    }

    /// The C++ analysis behind "Measure the whole song" equals the Swift meter: integrated loudness and true peak
    /// within 0.01, the loudness range and the correlation too.
    @Test func theCppAnalysisMatchesTheSwiftMeter() throws {
        let rate = 48_000
        var seed: UInt32 = 0xA11_0061
        func noise() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) }
        let frames = rate * 16
        var left = [Float](repeating: 0, count: frames), right = left
        for index in 0..<frames {
            let t = Double(index) / Double(rate), level = Int(t / 4) % 2 == 0 ? 0.3 : 0.06
            left[index] = Float(level * sin(2 * Double.pi * 220 * t)) + noise() * 0.01
            right[index] = Float(level * sin(2 * Double.pi * 330 * t)) + noise() * 0.01
        }
        let analysis = try #require(LoudnessAnalysis(rate: Double(rate)))
        analysis.push(left: Array(left[0..<100_000]), right: Array(right[0..<100_000]), count: 100_000)
        analysis.push(left: Array(left[100_000...]), right: Array(right[100_000...]), count: frames - 100_000)
        let c = analysis.result
        let swift = LoudnessMeter.measure(channels: [left, right], rate: rate)
        #expect(abs(c.integratedLUFS - swift.integratedLUFS) < 0.01)
        #expect(abs(c.truePeakDBTP - LoudnessMeter.truePeakDBTP(channels: [left, right])) < 0.01)
        #expect(abs(c.samplePeakDBFS - swift.samplePeakDBFS) < 0.001)
        #expect(abs(c.loudnessRange - LoudnessMeter.loudnessRange(channels: [left, right], rate: rate)) < 0.01)
        #expect(abs(c.correlation - LoudnessMeter.correlation(channels: [left, right])) < 1e-6)
        #expect(c.loudnessRange > 5, "Two levels 14 dB apart make a wide range: \(c.loudnessRange)")
        #expect(LoudnessMeter.correlation(channels: [left, left.map { -$0 }]) < -0.999)
        #expect(LoudnessMeter.loudnessRange(channels: [Array(left.prefix(rate)), Array(right.prefix(rate))], rate: rate) == 0, "Under 3 s")
    }
}
