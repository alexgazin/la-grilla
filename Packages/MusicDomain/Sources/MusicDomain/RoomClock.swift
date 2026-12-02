import Foundation

// MARK: - 61 · The room's shared clock (BUILD61_ARCHITECT §A2.6; group J owns this file)
//
// Offset: NTP style. A guest pings every second for 10 s, then every 5 s; the host answers with its receive and send
// times. θ = ((t2 − t1) + (t3 − t4)) / 2 (host minus local) is taken from the sample with the smallest round trip of
// the last 8, and pings whose round trip is above 3 × the smallest are ignored (they waited behind a bulk chunk). On
// Wi-Fi (2–6 ms round trips) the error is ≤ 1.5 ms. Drift between the two clocks comes from a linear regression of θ
// over the last 60 s.
//
// Timeline: the host broadcasts (anchorHost, anchorTick, bpm). Every device, the host included, starts its render
// front at `anchorHost − θ − outputLatency − calibration` on its own clock, so the first frame is heard at the same
// instant everywhere. Once a second a PI controller compares where the kernel is (`lg_transport_sample`) with the
// timeline and sets the kernel's tempo trim within ±0.2 %; an error above 20 ms re-anchors with a seek at the next bar.

/// One ping's four times: t1 and t4 on the asker's clock, t2 and t3 on the host's.
public struct RoomClockSample: Equatable, Sendable {
    public var t1: Double, t2: Double, t3: Double, t4: Double
    public init(t1: Double, t2: Double, t3: Double, t4: Double) { self.t1 = t1; self.t2 = t2; self.t3 = t3; self.t4 = t4 }
    public var roundTrip: Double { max(0, (t4 - t1) - (t3 - t2)) }
    /// Host clock minus local clock.
    public var offset: Double { ((t2 - t1) + (t3 - t4)) / 2 }
}

/// The offset and drift estimate of one guest against the host.
public struct RoomClock: Sendable {
    public static let window = 8
    /// The drift regression looks this far back (long enough for ±2 ppm with pings every 5 s).
    public static let driftWindowSeconds = 120.0
    public static let fastPings = 10
    /// The last `window` samples (the offset comes from the one with the smallest round trip).
    public private(set) var samples: [RoomClockSample] = []
    /// Every sample of the drift window.
    public private(set) var history: [RoomClockSample] = []
    public private(set) var pings = 0
    public init() {}

    /// Seconds until the next ping: every second for the first ten, then every five.
    public var pingInterval: Double { pings < Self.fastPings ? 1 : 5 }

    public mutating func add(_ sample: RoomClockSample) {
        pings += 1
        guard sample.t4 >= sample.t1, sample.roundTrip.isFinite else { return }
        // A ping that waited behind a bulk chunk says little about the offset.
        if let best = samples.map(\.roundTrip).min(), samples.count >= 3, sample.roundTrip > 3 * max(best, 0.000_5) { return }
        samples.append(sample)
        if samples.count > Self.window { samples.removeFirst() }
        history.append(sample)
        history.removeAll { $0.t4 < sample.t4 - Self.driftWindowSeconds }
        drift = Self.regression(history)
    }

    /// The sample with the smallest round trip of the window.
    public var best: RoomClockSample? { samples.min { $0.roundTrip < $1.roundTrip } }
    /// Host minus local, in seconds, from the best sample (0 until the first answer).
    public var offset: Double { best?.offset ?? 0 }
    public var roundTrip: Double? { best?.roundTrip }
    public var isSynchronized: Bool { samples.count >= 3 }

    /// The host clock's rate against ours, as a fraction (+50 ppm = 0.000 05): the slope of θ over time, fitted to the
    /// samples whose round trip is within 1 ms of the smallest (the others carry queueing delay).
    public private(set) var drift = 0.0

    static func regression(_ history: [RoomClockSample]) -> Double {
        guard let fastest = history.map(\.roundTrip).min() else { return 0 }
        let points = history.filter { $0.roundTrip <= fastest + 0.001 }.map { (($0.t1 + $0.t4) / 2, $0.offset) }
        guard points.count >= 3, let first = points.first?.0, let last = points.last?.0, last - first >= 10 else { return 0 }
        let n = Double(points.count)
        let mx = points.reduce(0) { $0 + $1.0 } / n, my = points.reduce(0) { $0 + $1.1 } / n
        let sxy = points.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }, sxx = points.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }
        return sxx > 0 ? sxy / sxx : 0
    }

    /// Host time at local time `local` (drift-corrected from the best sample).
    public func hostTime(atLocal local: Double) -> Double {
        guard let best else { return local }
        let at = (best.t1 + best.t4) / 2
        return local + best.offset + drift * (local - at)
    }

    /// Local time at host time `host`.
    public func localTime(atHost host: Double) -> Double {
        guard let best else { return host }
        let at = (best.t1 + best.t4) / 2
        return (host - best.offset + drift * at) / (1 + drift)
    }
}

/// Where the shared transport should be, mapped to this device's render clock.
public struct RoomTimeline: Sendable {
    public var state: RoomTransportState
    /// Seconds from a render callback's host time to the sound leaving the device (`AVAudioSession.outputLatency`).
    public var outputLatency: Double
    /// The latency lab's measured extra output delay on this route (D60-4), 0 when not measured.
    public var calibration: Double
    public init(state: RoomTransportState, outputLatency: Double, calibration: Double = 0) {
        self.state = state; self.outputLatency = max(0, outputLatency); self.calibration = max(0, calibration)
    }

    /// The local render time at which the kernel must start (or stop) so the anchor is heard at `anchorHost`.
    public func renderStart(clock: RoomClock) -> Double {
        clock.localTime(atHost: state.anchorHost) - outputLatency - calibration
    }

    /// The tick the kernel should be at when it renders at local time `local` (that frame is heard later).
    public func expectedTick(renderLocal local: Double, clock: RoomClock) -> Double {
        state.tick(atHost: clock.hostTime(atLocal: local + outputLatency + calibration))
    }

    /// Signed error in seconds of the kernel's tick against the timeline (positive = ahead), unwrapped across the loop.
    public func error(kernelTick: Double, renderLocal local: Double, clock: RoomClock) -> Double {
        var difference = kernelTick - expectedTick(renderLocal: local, clock: clock)
        if let start = state.loopStart, let end = state.loopEnd, end > start {
            let length = Double(end - start)
            difference = difference.truncatingRemainder(dividingBy: length)
            if difference > length / 2 { difference -= length } else if difference < -length / 2 { difference += length }
        }
        return difference / state.ticksPerSecond
    }

    /// The next bar boundary after `host` (re-anchors and tempo changes land there).
    public func nextBar(afterHost host: Double) -> (host: Double, tick: Double) {
        let now = state.tick(atHost: host)
        let bar = (Double(Int(now) / barTicks) + 1) * Double(barTicks)
        return (host + (bar - now) / state.ticksPerSecond, bar)
    }
}

/// The PI controller that keeps the kernel on the shared timeline with a tempo trim within ±0.2 %.
public struct RoomTrimController: Sendable {
    public static let limit = 0.002
    /// Above this the device re-anchors (a seek at the next bar) instead of trimming.
    public static let reanchorSeconds = 0.020
    /// Proportional gain per second and integral gain per second².
    public var kp = 0.35
    public var ki = 0.03
    public private(set) var integral = 0.0
    public private(set) var trim = 1.0
    public init() {}

    public enum Action: Equatable, Sendable { case trim(Double), reanchor }

    /// One update with the measured error (seconds, positive = ahead) over `dt` seconds.
    public mutating func update(error: Double, dt: Double) -> Action {
        guard error.isFinite, dt > 0 else { return .trim(trim) }
        if abs(error) > Self.reanchorSeconds { integral = 0; trim = 1; return .reanchor }
        // Conditional integration: while the trim is at its limit the integral holds (no wind-up, no overshoot).
        let raw = 1 - kp * error - ki * (integral + error * dt)
        if raw >= 1 - Self.limit, raw <= 1 + Self.limit { integral += error * dt }
        trim = max(1 - Self.limit, min(1 + Self.limit, 1 - kp * error - ki * integral))
        return .trim(trim)
    }

    public mutating func reset() { integral = 0; trim = 1 }
}
