import Testing
import Foundation
@testable import MusicDomain

/// 61 · J: the shared clock (architect §A2.6, §B3 `RoomClockTests`).
struct RoomClockTests {
    /// Pings a host whose clock is `local × (1 + drift) + offset` over a link with a symmetric base one-way delay and
    /// non-negative queueing jitter per direction; returns the estimate and the true host time function.
    static func run(seed: UInt64, offset: Double, drift: Double, base: Double, jitter: Double, seconds: Double) -> (RoomClock, (Double) -> Double) {
        var random = RoomRandom(seed: seed)
        var clock = RoomClock()
        let hostTime: (Double) -> Double = { local in local * (1 + drift) + offset }
        var local = 0.0
        while local < seconds {
            let up = base + Double.random(in: 0...jitter, using: &random), down = base + Double.random(in: 0...jitter, using: &random)
            let t1 = local, t2 = hostTime(local + up), t3 = t2 + 0.000_05, t4 = local + up + 0.000_05 / (1 + drift) + down
            clock.add(RoomClockSample(t1: t1, t2: t2, t3: t3, t4: t4))
            local += clock.pingInterval
        }
        return (clock, hostTime)
    }

    @Test func offsetWithinOneAndAHalfMilliseconds() {
        for seed in UInt64(1)...40 {
            var random = RoomRandom(seed: seed * 977)
            let base = Double.random(in: 0.001...0.003, using: &random)       // round trips of 2–6 ms
            let offset = Double.random(in: -50_000...50_000, using: &random)
            let (clock, host) = Self.run(seed: seed, offset: offset, drift: 0, base: base, jitter: 0.002, seconds: 12)
            let error = abs(clock.hostTime(atLocal: 12) - host(12))
            #expect(error <= 0.001_5, "seed \(seed): \(error * 1000) ms")
            #expect(clock.isSynchronized && (clock.roundTrip ?? 1) < 0.01)
        }
    }

    @Test func driftRegressionWithinTwoPPM() {
        for (seed, drift) in [(UInt64(3), 0.000_05), (4, -0.000_05), (5, 0.000_012), (6, 0)] {
            // An idle Wi-Fi link (±0.5 ms of queueing): ±2 ppm. Busy (±2 ms): still within ±6 ppm.
            let busy = Self.run(seed: seed, offset: 123.456, drift: drift, base: 0.002, jitter: 0.002, seconds: 125).0
            #expect(abs(busy.drift - drift) <= 0.000_006, "busy: drift \(drift * 1e6) ppm estimated as \(busy.drift * 1e6) ppm")
            let (clock, host) = Self.run(seed: seed, offset: 123.456, drift: drift, base: 0.002, jitter: 0.000_5, seconds: 125)
            #expect(abs(clock.drift - drift) <= 0.000_002, "drift \(drift * 1e6) ppm estimated as \(clock.drift * 1e6) ppm")
            // With the drift known, the mapping stays within the offset bound between pings.
            #expect(abs(clock.hostTime(atLocal: 128) - host(128)) <= 0.001_5)
            #expect(abs(clock.localTime(atHost: host(130)) - 130) <= 0.001_5)
        }
    }

    @Test func slowPingsAreIgnored() {
        var clock = RoomClock()
        for index in 0..<5 { clock.add(RoomClockSample(t1: Double(index), t2: Double(index) + 10.002, t3: Double(index) + 10.002, t4: Double(index) + 0.004)) }
        let before = clock.offset
        // A ping that waited 40 ms behind a bulk chunk.
        clock.add(RoomClockSample(t1: 5, t2: 15.040, t3: 15.040, t4: 5.044))
        #expect(clock.offset == before && abs(clock.offset - 10) < 0.000_1)
        #expect(clock.pingInterval == 1)
        for index in 6..<12 { clock.add(RoomClockSample(t1: Double(index), t2: Double(index) + 10.002, t3: Double(index) + 10.002, t4: Double(index) + 0.004)) }
        #expect(clock.pingInterval == 5)
    }

    /// The kernel follows the timeline with a tempo trim: error(t + 1) = error(t) + (trim × (1 + e) − 1) × 1 s.
    static func simulateTrim(initial: Double, audioError: Double, seconds: Int, noise: Double, seed: UInt64) -> (afterTen: Double, worstAfter: Double, trims: [Double]) {
        var random = RoomRandom(seed: seed)
        var controller = RoomTrimController()
        var error = initial, trim = 1.0
        var afterTen = 0.0, worst = 0.0
        var trims: [Double] = []
        for second in 1...seconds {
            error += trim * (1 + audioError) - 1
            let measured = error + Double.random(in: -noise...noise, using: &random)
            if case .trim(let value) = controller.update(error: measured, dt: 1) { trim = value }
            trims.append(trim)
            if second == 10 { afterTen = abs(error) }
            if second > 10 { worst = max(worst, abs(error)) }
        }
        return (afterTen, worst, trims)
    }

    @Test func trimConvergesInTenSecondsAndHoldsThirtyMinutes() {
        for (initial, audioError) in [(0.015, 0.000_05), (-0.015, -0.000_05), (0.012, -0.000_05), (-0.019, 0.000_05)] {
            let run = Self.simulateTrim(initial: initial, audioError: audioError, seconds: 30 * 60, noise: 0.000_5, seed: 9)
            #expect(run.afterTen <= 0.005, "start \(initial * 1000) ms, audio clock \(audioError * 1e6) ppm: \(run.afterTen * 1000) ms after 10 s")
            #expect(run.worstAfter <= 0.005, "held within 5 ms for 30 minutes (worst \(run.worstAfter * 1000) ms)")
            #expect(run.trims.allSatisfy { abs($0 - 1) <= RoomTrimController.limit + 1e-12 }, "trim stays within ±0.2 %")
        }
        var controller = RoomTrimController()
        #expect(controller.update(error: 0.025, dt: 1) == .reanchor, "above 20 ms the device re-anchors with a seek")
    }

    @Test func timelineMapsTheAnchorToEveryDevice() {
        var state = RoomTransportState()
        state.playing = true; state.anchorHost = 100; state.anchorTick = 3840; state.bpm = 120
        state.loopStart = 0; state.loopEnd = 4 * barTicks
        // A device whose clock is 40 s behind the host's, 12 ms output latency, 3 ms measured extra.
        var clock = RoomClock()
        for index in 0..<8 { clock.add(RoomClockSample(t1: Double(index), t2: Double(index) + 40.001, t3: Double(index) + 40.001, t4: Double(index) + 0.002)) }
        let timeline = RoomTimeline(state: state, outputLatency: 0.012, calibration: 0.003)
        #expect(abs(timeline.renderStart(clock: clock) - (60 - 0.015)) < 0.000_01)
        // One second later the kernel should be two beats on.
        let expected = timeline.expectedTick(renderLocal: 61 - 0.015, clock: clock)
        #expect(abs(expected - (3840 + 2 * Double(ppq))) < 0.01)
        // A tick on the far side of the loop seam is a small error, not a whole loop.
        let seam = RoomTimeline(state: { var s = state; s.anchorTick = Double(4 * barTicks) - 10; return s }(), outputLatency: 0)
        let error = seam.error(kernelTick: 5, renderLocal: 60.0, clock: clock)
        #expect(abs(error - 15 / state.ticksPerSecond) < 0.000_1)
        let bar = timeline.nextBar(afterHost: 100.1)
        #expect(bar.tick == Double(2 * barTicks) && abs(bar.host - (100 + Double(barTicks) / state.ticksPerSecond)) < 0.000_01)
    }
}
