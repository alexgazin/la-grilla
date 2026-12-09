import Foundation
import Testing
@testable import MusicDomain

/// 58 · Р7: the modeled handpan (partials, ring time, determinism, size) and the touch curve.
/// Everything is measured on the rendered PCM, the bytes the kernel plays.
struct HandpanVoiceTests {
    private static let rendered: SamplePCM = { (try? HandpanVoice.pcm()) ?? SamplePCM(rate: 32_000, zones: []) }()

    private static func frequency(_ pitch: Int) -> Double { 440 * pow(2.0, Double(pitch - 69) / 12) }

    /// Magnitude of `samples[start..<start+count]` at `frequency` (Goertzel, Hann window).
    private static func magnitude(_ samples: [Int16], start: Int, count: Int, frequency: Double, rate: Int) -> Double {
        let omega = 2 * Double.pi * frequency / Double(rate)
        let coefficient = 2 * cos(omega)
        var s1 = 0.0, s2 = 0.0
        for index in 0..<count {
            let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(index) / Double(count - 1))
            let s0 = Double(samples[start + index]) * window + coefficient * s1 - s2
            s2 = s1; s1 = s0
        }
        return (s1 * s1 + s2 * s2 - coefficient * s1 * s2).squareRoot()
    }

    /// The strongest frequency within ±50 cents of `target`, in cents from it (coarse scan, then a
    /// fine one and a parabola through the three best points).
    private static func peakCents(_ samples: [Int16], target: Double, rate: Int) -> Double {
        let start = Int(0.06 * Double(rate)), count = Int(0.25 * Double(rate))
        func level(_ cents: Double) -> Double {
            magnitude(samples, start: start, count: count, frequency: target * pow(2, cents / 1200), rate: rate)
        }
        var best = stride(from: -50.0, through: 50.0, by: 2).max { level($0) < level($1) } ?? 0
        best = stride(from: best - 2, through: best + 2, by: 0.25).max { level($0) < level($1) } ?? best
        let (a, b, c) = (log(level(best - 0.25)), log(level(best)), log(level(best + 0.25)))
        let denominator = a - 2 * b + c
        return denominator == 0 ? best : best + 0.25 * 0.5 * (a - c) / denominator
    }

    /// T60 of the fundamental: the level at f in 100 ms frames, Schroeder-integrated backwards,
    /// fitted between −3 and −18 dB and extrapolated to 60 dB.
    private static func t60(_ samples: [Int16], frequency: Double, rate: Int) -> Double {
        let frame = rate / 10
        let energies = stride(from: Int(0.05 * Double(rate)), to: samples.count - frame, by: frame).map { start in
            pow(magnitude(samples, start: start, count: frame, frequency: frequency, rate: rate), 2)
        }
        var tail = 0.0
        let integral = energies.reversed().map { value -> Double in tail += value; return tail }.reversed()
        let total = integral.first ?? 1
        let points = integral.enumerated().compactMap { index, value -> (Double, Double)? in
            let db = 10 * log10(value / total)
            return (-18.0 ... -3.0).contains(db) ? (Double(index) * 0.1, db) : nil
        }
        guard points.count >= 3 else { return 0 }
        let n = Double(points.count)
        let mx = points.map(\.0).reduce(0, +) / n, my = points.map(\.1).reduce(0, +) / n
        let slope = points.map { ($0.0 - mx) * ($0.1 - my) }.reduce(0, +) / points.map { pow($0.0 - mx, 2) }.reduce(0, +)
        return slope < 0 ? -60 / slope : .infinity
    }

    @Test func thirteenZonesFromC3ToC6Every3Semitones() throws {
        let pcm = Self.rendered
        #expect(pcm.zones.map(\.pitch) == Array(stride(from: 48, through: 84, by: 3)))
        #expect(pcm.zones.count == 13 && pcm.rate == 32_000)
        for zone in pcm.zones {
            let seconds = Double(zone.samples.count) / Double(pcm.rate)
            #expect((3.0...4.0).contains(seconds), "zone \(zone.pitch) lasts 3–4 s")
            #expect(zone.loopStart == 0, "a handpan note rings out, it never loops")
        }
    }

    @Test func partialsSitAtF2fAnd3fWithinFiveCents() {
        let pcm = Self.rendered
        #expect(!pcm.zones.isEmpty)
        for zone in pcm.zones {
            let f = Self.frequency(zone.pitch)
            for ratio in [1.0, 2.0, 3.0] {
                let cents = Self.peakCents(zone.samples, target: f * ratio, rate: pcm.rate)
                #expect(abs(cents) <= 5, "zone \(zone.pitch), partial \(Int(ratio))f is off by \(cents) cents")
            }
        }
    }

    @Test func fundamentalRingsThreeToSixSeconds() {
        let pcm = Self.rendered
        #expect(!pcm.zones.isEmpty)
        for zone in pcm.zones {
            let value = Self.t60(zone.samples, frequency: Self.frequency(zone.pitch), rate: pcm.rate)
            #expect((3.0...6.0).contains(value), "zone \(zone.pitch): fundamental T60 \(value) s")
        }
    }

    @Test func beatingAndPartialTableStayInTheModel() {
        for pitch in HandpanVoice.zonePitches {
            let partials = HandpanVoice.partials(pitch: pitch)
            #expect(partials.map(\.ratio) == [1, 2, 3])
            #expect(partials.allSatisfy { (0.5...2.0).contains($0.beat) && (0...1).contains($0.depth) })
            #expect(partials[0].t60 > partials[1].t60 && partials[1].t60 > partials[2].t60, "higher partials die first")
        }
        // The ding register has a stronger octave than the upper fields.
        #expect(HandpanVoice.partials(pitch: 48)[1].amplitude > HandpanVoice.partials(pitch: 72)[1].amplitude)
    }

    @Test func strikeIsShortAndTheAttackHasNoClick() {
        for zone in Self.rendered.zones {
            // The first frame starts from silence (a raised-cosine fade-in), so the attack does not click.
            #expect(abs(Int(zone.samples[0])) < 200 && abs(Int(zone.samples[1]) - Int(zone.samples[0])) < 2_000)
            #expect(zone.samples.last == 0, "the faded tail ends at zero")
        }
        #expect(HandpanVoice.strikeSeconds == 0.004)
    }

    @Test func renderingIsDeterministicAndFitsThreeMegabytes() throws {
        let first = try HandpanVoice.instrumentData()
        let second = try HandpanVoice.instrumentData()
        #expect(first == second, "the same bytes on every render")
        #expect(first.count <= 3_000_000, "\(first.count) bytes")
        let (asset, data) = try HandpanVoice.asset()
        #expect(asset.ringsOut == true && asset.kind == .instrument && data == first)
        let decoded = try SamplePCM.decode(data, asset: asset)
        #expect(decoded.zones.count == 13)
        _ = try PreparedSampleBank(asset: asset, data: data)
    }

    @Test func touchCurveRunsFromRimToCentreMonotonically() {
        #expect(HandpanTouch.velocity(distance: 0) == 112)
        #expect(HandpanTouch.velocity(distance: 1) == 44)
        #expect(HandpanTouch.velocity(distance: 3) == 44 && HandpanTouch.velocity(distance: .nan) == 44)
        // Quadratic: the sweet-spot ring at 55 % still plays about 91.
        #expect(HandpanTouch.velocity(distance: HandpanTouch.sweetSpot) == 91)
        let curve = stride(from: 0.0, through: 1.0, by: 0.01).map(HandpanTouch.velocity(distance:))
        #expect(zip(curve, curve.dropFirst()).allSatisfy { $0 >= $1 }, "never louder further out")
        #expect(curve.allSatisfy { (44...112).contains($0) })
        // A field 60 × 50: the centre, the rim and a corner (outside the ellipse).
        #expect(HandpanTouch.velocity(x: 30, y: 25, width: 60, height: 50) == 112)
        #expect(HandpanTouch.velocity(x: 60, y: 25, width: 60, height: 50) == 44)
        #expect(HandpanTouch.velocity(x: 0, y: 0, width: 60, height: 50) == 44)
        #expect(HandpanTouch.fill(velocity: 44) == 0.35 && HandpanTouch.fill(velocity: 112) == 1)
    }

    @Test func touchStrengthOffKeepsTheFixedVelocity() {
        #expect(KeyboardPerformance.velocity(touch: 60, touchStrength: false) == 100)
        #expect(KeyboardPerformance.velocity(touch: nil, touchStrength: true) == 100)
        #expect(KeyboardPerformance.velocity(touch: 60, touchStrength: true) == 60)
        #expect(KeyboardPerformance.velocity(touch: 400, touchStrength: true) == 127)
    }
}
