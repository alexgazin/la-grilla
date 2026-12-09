import Foundation
import AudioDSP

// MARK: - 60 · Latency lab (architect A4; group L)
//
// The kernel plays a known chirp and stamps its host time, the input ring stamps capture time and a
// C++ GCC-PHAT finds the lag (`GrillaLatency.h`); the result goes into the existing per-route
// calibration (`Session.routeLatency`, written through `RouteLatencyCalibration.write`). Touch → sound
// uses the acoustic tap method plus `lg_pad_at` stamps. A 64/128-frame mode has a render-load
// monitor and an automatic fallback (`LowLatencyGuard`). Everything here is pure: the app's
// `LatencyLabController` records, plays and stores; these rules decide.

public enum LatencyLab {
    /// Probes played per measurement, found probes needed, the confidence a probe needs and the
    /// largest spread accepted (architect A4.1).
    public static let probes = 8
    public static let probesNeeded = 6
    public static let minimumConfidence = 0.5
    public static let maximumSpreadMilliseconds = 2.0
    /// The probes: chirps (`LG_PROBE_CHIRP`) at −12 dBFS, 300 ms apart; the recording starts this long
    /// before the first and keeps listening this long after the last (round trips up to ~400 ms fit).
    public static let probeKind: Int32 = 0
    public static let probeLevelDB: Float = -12
    public static let probeIntervalSeconds = 0.300
    public static let leadSeconds = 0.35
    public static let tailSeconds = 0.6
    /// The verify step: three short clicks (`LG_PROBE_CLICK`) through the take path, within ±5 ms.
    public static let verifyKind: Int32 = 1
    public static let verifyClicks = 3
    public static let verifyIntervalSeconds = 0.4
    public static let verifyToleranceMilliseconds = 5.0
    /// The touch test: 16 taps; a tap's sound is looked for up to 120 ms after it.
    public static let touchTaps = 16
    public static let touchTapsNeeded = 8
    public static let touchWindowMilliseconds: Float = 120
    /// Touch → sound feels like an instrument under 20 ms and is noticeable up to 40 ms (design §4.2).
    public static let instrumentMilliseconds = 20.0
    public static let noticeableMilliseconds = 40.0
    /// Above this level (dBFS RMS) a failed measurement is "noisy"; below it, "silent".
    public static let noisyLevelDB = -45.0

    public static func intervalFrames(rate: Double) -> Int { Int((probeIntervalSeconds * rate).rounded()) }

    /// How long the microphone listens for one measurement.
    public static func recordingSeconds(probes count: Int = probes, interval: Double = probeIntervalSeconds) -> Double {
        leadSeconds + Double(max(0, count - 1)) * interval + 0.05 + tailSeconds
    }

    /// While true, pads call `lg_pad_at` with the touch's host time so the kernel stamps when the hit
    /// sounds (`lg_touch_stamps`, the software touch → engine measure). Off by default; the lab turns
    /// it on for its touch test. Scheduling is the same either way.
    public static var stampTouches: Bool {
        get { switchboard.stampTouches }
        set { switchboard.stampTouches = newValue }
    }

    private static let switchboard = Switchboard()

    private final class Switchboard: @unchecked Sendable {
        private let lock = NSLock()
        private var stamping = false
        var stampTouches: Bool {
            get { lock.lock(); defer { lock.unlock() }; return stamping }
            set { lock.lock(); stamping = newValue; lock.unlock() }
        }
    }
}

// MARK: Analysis (worker thread)

/// One probe located in a recording: where it starts (fractional frames from the first recorded
/// frame) and how much to trust it (0…1; under `LatencyLab.minimumConfidence` it is not used).
public struct LatencyProbeHit: Equatable, Sendable {
    public var lagFrames: Double
    public var confidence: Double
    public init(lagFrames: Double, confidence: Double) { self.lagFrames = lagFrames; self.confidence = confidence }
}

/// A finger tap on the glass and the pad sound it caused, in seconds from the first recorded frame.
public struct LatencyTapPair: Equatable, Sendable {
    public var contactSeconds: Double
    public var soundSeconds: Double
    public var confidence: Double
    public init(contactSeconds: Double, soundSeconds: Double, confidence: Double) {
        self.contactSeconds = contactSeconds; self.soundSeconds = soundSeconds; self.confidence = confidence
    }
}

extension LatencyLab {
    /// The probe's samples (`LatencyProbe.hpp`, the same the kernel plays).
    public static func probeSignal(kind: Int32 = probeKind, rate: Double) -> [Float] {
        let length = Int(lg_latency_probe_shape(kind, rate, nil, 0))
        guard length > 0 else { return [] }
        var samples = [Float](repeating: 0, count: length)
        let written = samples.withUnsafeMutableBufferPointer { Int(lg_latency_probe_shape(kind, rate, $0.baseAddress, Int32(length))) }
        return written == length ? samples : []
    }

    /// GCC-PHAT search for `repeats` probes `intervalFrames` apart (`lg_latency_find`). Worker thread.
    public static func find(_ recording: [Float], rate: Double, kind: Int32 = probeKind, repeats: Int = probes, intervalFrames: Int) -> [LatencyProbeHit] {
        guard !recording.isEmpty, repeats > 0, repeats <= 32, recording.count < Int(Int32.max) else { return [] }
        var hits = [LGLatencyHit](repeating: LGLatencyHit(), count: repeats)
        let count = recording.withUnsafeBufferPointer { samples in
            hits.withUnsafeMutableBufferPointer { out in
                Int(lg_latency_find(samples.baseAddress, Int32(samples.count), rate, kind, Int32(repeats), Int32(intervalFrames), out.baseAddress, Int32(repeats)))
            }
        }
        return hits.prefix(count).map { hit in LatencyProbeHit(lagFrames: Double(hit.lagFrames), confidence: Double(hit.confidence)) }
    }

    /// Finger taps and the sounds that follow them (`lg_latency_tap_pairs`). Worker thread.
    public static func tapPairs(_ recording: [Float], rate: Double, windowMilliseconds: Float = touchWindowMilliseconds) -> [LatencyTapPair] {
        guard !recording.isEmpty, recording.count < Int(Int32.max) else { return [] }
        var pairs = [LGTapPair](repeating: LGTapPair(), count: 64)
        let count = recording.withUnsafeBufferPointer { samples in
            pairs.withUnsafeMutableBufferPointer { out in
                Int(lg_latency_tap_pairs(samples.baseAddress, Int32(samples.count), rate, windowMilliseconds, out.baseAddress, Int32(out.count)))
            }
        }
        return pairs.prefix(count).map { pair in
            LatencyTapPair(contactSeconds: Double(pair.contactSeconds), soundSeconds: Double(pair.soundSeconds), confidence: Double(pair.confidence))
        }
    }

    /// Round trips in milliseconds, one per probe: the input host time of the matched sample minus the
    /// probe's output host time (architect A4.1). nil where the probe was not found or not trusted.
    public static func roundTrips(hits: [LatencyProbeHit], probeHostTimes: [UInt64], inputFirstHostTime: UInt64,
                                  rate: Double, hostTicksPerSecond: Double) -> [Double?] {
        guard rate > 0, hostTicksPerSecond > 0 else { return [] }
        return hits.enumerated().map { index, hit -> Double? in
            guard hit.confidence >= minimumConfidence, hit.lagFrames >= 0, probeHostTimes.indices.contains(index), probeHostTimes[index] > 0 else { return nil }
            let offset = Double(Int64(bitPattern: inputFirstHostTime &- probeHostTimes[index])) / hostTicksPerSecond
            let milliseconds = (offset + hit.lagFrames / rate) * 1000
            return milliseconds.isFinite ? milliseconds : nil
        }
    }

    /// RMS level of a recording in dBFS (−120 for silence).
    public static func levelDB(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return -120 }
        let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)
        return power > 1e-12 ? max(-120, 10 * log10(power)) : -120
    }

    /// What iOS itself says the round trip is: input + output latency + two I/O buffers (ms).
    public static func systemMilliseconds(inputLatency: Double, outputLatency: Double, ioBuffer: Double) -> Double? {
        let total = (inputLatency + outputLatency + 2 * ioBuffer) * 1000
        return total.isFinite && total >= 0 && total < 2000 ? total : nil
    }
}

// MARK: Acceptance

/// Why a measurement was not saved (the lab's `latency.error.<identifier>` notices).
public enum LatencyLabFailure: Equatable, Sendable {
    case microphoneDenied, noisy, silent, spread(milliseconds: Double), busy, interrupted, bluetooth, airPlay

    public var identifier: String {
        switch self {
        case .microphoneDenied: "mic"
        case .noisy: "noisy"
        case .silent: "silent"
        case .spread: "spread"
        case .busy: "busy"
        case .interrupted: "interrupted"
        case .bluetooth: "bluetooth"
        case .airPlay: "airplay"
        }
    }
}

/// An accepted loopback measurement.
public struct LoopbackResult: Equatable, Sendable, Codable {
    /// The median round trip of the agreeing probes (0.1 ms).
    public var milliseconds: Double
    /// Largest minus smallest of those probes' round trips.
    public var spreadMilliseconds: Double
    /// How many probes agreed, of how many played.
    public var found: Int
    public var probes: Int
    /// What iOS reports for this route, shown next to the measurement.
    public var systemMilliseconds: Double?

    public init(milliseconds: Double, spreadMilliseconds: Double, found: Int, probes: Int = LatencyLab.probes, systemMilliseconds: Double? = nil) {
        self.milliseconds = milliseconds; self.spreadMilliseconds = spreadMilliseconds; self.found = found
        self.probes = probes; self.systemMilliseconds = systemMilliseconds
    }

    /// How far the measurement is from what iOS says (ms), when iOS says something.
    public var systemDifference: Double? { systemMilliseconds.map { milliseconds - $0 } }
}

public enum LoopbackOutcome: Equatable, Sendable {
    case accepted(LoopbackResult)
    case failed(LatencyLabFailure)
}

extension LatencyLab {
    /// The acceptance rule: at least 6 of the 8 probes found with confidence ≥ 0.5 whose round trips
    /// agree within 2 ms. The largest group of agreeing probes wins, so one stray probe (a cough, a
    /// knock) does not spoil a good measurement; fewer than 6 found is "noisy" when the room was loud
    /// and "silent" when it was quiet; 6 or more that disagree is "spread".
    public static func evaluate(roundTrips: [Double?], probes count: Int = probes, levelDB: Double?, systemMilliseconds: Double? = nil) -> LoopbackOutcome {
        let found = roundTrips.compactMap { $0 }.filter { $0.isFinite && $0 >= 0 && $0 < 1000 }.sorted()
        guard found.count >= probesNeeded else { return .failed((levelDB ?? -120) > noisyLevelDB ? .noisy : .silent) }
        var best = 0..<1
        var low = 0
        for high in found.indices {
            while found[high] - found[low] > maximumSpreadMilliseconds { low += 1 }
            if high - low + 1 > best.count { best = low..<(high + 1) }
        }
        guard best.count >= probesNeeded else {
            return .failed(.spread(milliseconds: ((found.last! - found.first!) * 10).rounded() / 10))
        }
        let group = Array(found[best])
        let middle = group.count % 2 == 1 ? group[group.count / 2] : (group[group.count / 2 - 1] + group[group.count / 2]) / 2
        return .accepted(LoopbackResult(milliseconds: (middle * 10).rounded() / 10,
                                        spreadMilliseconds: ((group.last! - group.first!) * 100).rounded() / 100,
                                        found: group.count, probes: count, systemMilliseconds: systemMilliseconds.map { ($0 * 10).rounded() / 10 }))
    }
}

// MARK: Routes: policy, saved results

/// Whether a route can be measured. Bluetooth and AirPlay are refused (manager decision, design 7):
/// the delay changes with the codec and the radio, so a number would mislead. The lab explains why
/// and keeps the typical value until the route changes.
public enum LatencyMeasurePolicy: Equatable, Sendable {
    case measure
    case refused(LatencyLabFailure, typicalMilliseconds: Int)
}

extension LatencyLab {
    public static func policy(for kind: AudioRouteKind) -> LatencyMeasurePolicy {
        switch kind {
        case .bluetooth: .refused(.bluetooth, typicalMilliseconds: AudioRouteAdvice.typicalLatency(.bluetooth))
        case .airPlay: .refused(.airPlay, typicalMilliseconds: AudioRouteAdvice.typicalLatency(.airPlay))
        default: .measure
        }
    }

    /// Hearing yourself (monitoring, live tune on the monitor) is off on Bluetooth and AirPlay;
    /// playback-only tuning stays on (architect A4.4).
    public static func monitoringAllowed(_ kind: AudioRouteKind) -> Bool { kind != .bluetooth && kind != .airPlay }

    /// The route the first step talks about: the speaker on a table, an earbud on the mic, or an
    /// interface listening to itself.
    public enum Setup: String, Sendable { case table, earbud, interface }
    public static func setup(for kind: AudioRouteKind) -> Setup {
        switch kind {
        case .wired: .earbud
        case .usb: .interface
        default: .table
        }
    }
}

/// How a route's value was found.
public enum LatencyMethod: String, Codable, Sendable { case loopback, taps }

/// What the lab knows about one output beyond the calibration value itself: when and how it was
/// measured, its spread, what iOS said and the last verify. Stored by the app next to
/// `studio.routeLatency` (`storageKey`); the value that compensates takes stays in the calibration.
public struct LatencyRouteRecord: Codable, Equatable, Sendable {
    public var milliseconds: Double
    public var spreadMilliseconds: Double?
    public var method: LatencyMethod
    public var measuredAt: Date
    public var systemMilliseconds: Double?
    public var verifiedResidualMilliseconds: Double?
    /// The I/O buffer the measurement ran at (ms): a round trip holds about two of them, so a value
    /// measured with the low-latency mode on differs from one measured with it off.
    public var ioBufferMilliseconds: Double?

    public init(milliseconds: Double, spreadMilliseconds: Double? = nil, method: LatencyMethod, measuredAt: Date,
                systemMilliseconds: Double? = nil, verifiedResidualMilliseconds: Double? = nil, ioBufferMilliseconds: Double? = nil) {
        self.milliseconds = milliseconds; self.spreadMilliseconds = spreadMilliseconds; self.method = method
        self.measuredAt = measuredAt; self.systemMilliseconds = systemMilliseconds; self.verifiedResidualMilliseconds = verifiedResidualMilliseconds
        self.ioBufferMilliseconds = ioBufferMilliseconds
    }
}

public struct LatencyRouteBook: Codable, Equatable, Sendable {
    public static let storageKey = "studio.latencyLab.routes"
    /// By output port type raw value, the key `Session.routeLatency` uses.
    public var records: [String: LatencyRouteRecord] = [:]
    public init(records: [String: LatencyRouteRecord] = [:]) { self.records = records }

    public static func decode(_ data: Data?) -> LatencyRouteBook {
        guard let data, let book = try? JSONDecoder().decode(LatencyRouteBook.self, from: data) else { return LatencyRouteBook() }
        return book
    }
    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
}

/// One row of the lab's "Saved" list.
public struct LatencySavedRoute: Equatable, Sendable, Identifiable {
    public var routeKey: String
    public var kind: AudioRouteKind
    public var milliseconds: Double
    public var record: LatencyRouteRecord?
    public var id: String { routeKey }
    /// `latency.saved.<route>`: the kind (speaker, wired, usb…); a second port of the same kind adds
    /// its port name.
    public var identifier: String
}

extension LatencyLab {
    /// Saves an accepted measurement for `routeKey`: the calibration value (what takes and recorded
    /// hits are compensated by) and the record.
    public static func save(_ result: LoopbackResult, routeKey: String, at date: Date,
                            calibration: inout [String: Double], book: inout LatencyRouteBook) {
        guard RouteLatencyCalibration.write(result.milliseconds, routeKey: routeKey, into: &calibration) else { return }
        book.records[routeKey] = LatencyRouteRecord(milliseconds: calibration[routeKey] ?? result.milliseconds,
                                                    spreadMilliseconds: result.spreadMilliseconds, method: .loopback,
                                                    measuredAt: date, systemMilliseconds: result.systemMilliseconds)
    }

    /// Saves a tap calibration (the old "Calibrate recording timing", kept as the fallback).
    public static func saveTaps(_ milliseconds: Double, spread: Double?, routeKey: String, at date: Date,
                                calibration: inout [String: Double], book: inout LatencyRouteBook) {
        guard RouteLatencyCalibration.write(milliseconds, routeKey: routeKey, into: &calibration) else { return }
        book.records[routeKey] = LatencyRouteRecord(milliseconds: calibration[routeKey] ?? milliseconds, spreadMilliseconds: spread,
                                                    method: .taps, measuredAt: date)
    }

    public static func reset(routeKey: String, calibration: inout [String: Double], book: inout LatencyRouteBook) {
        _ = RouteLatencyCalibration.write(nil, routeKey: routeKey, into: &calibration)
        book.records[routeKey] = nil
    }

    /// The saved outputs, speaker first; a calibration without a record (tapped in before 60) shows too.
    public static func savedRoutes(calibration: [String: Double], book: LatencyRouteBook) -> [LatencySavedRoute] {
        let order = AudioRouteKind.allCases
        let keys = calibration.keys.filter { key in calibration[key].map { $0.isFinite && $0 >= 0 } ?? false }
        let sorted = keys.sorted { a, b in
            let ka = AudioRouteAdvice.kind(portTypes: [a]), kb = AudioRouteAdvice.kind(portTypes: [b])
            let ia = order.firstIndex(of: ka) ?? order.count, ib = order.firstIndex(of: kb) ?? order.count
            return ia == ib ? a < b : ia < ib
        }
        var used: Set<String> = []
        return sorted.map { key in
            let kind = AudioRouteAdvice.kind(portTypes: [key])
            var identifier = "latency.saved." + kind.rawValue
            if used.contains(identifier) { identifier += "." + key.lowercased().filter { $0.isLetter || $0.isNumber } }
            used.insert(identifier)
            return LatencySavedRoute(routeKey: key, kind: kind, milliseconds: calibration[key] ?? 0, record: book.records[key], identifier: identifier)
        }
    }
}

// MARK: Verify

public struct LatencyVerifyResult: Equatable, Sendable {
    /// Where the clicks landed against where the saved value puts them (ms; + is late).
    public var residualMilliseconds: Double
    public var clicks: Int
    public var passed: Bool { abs(residualMilliseconds) <= LatencyLab.verifyToleranceMilliseconds }
    public init(residualMilliseconds: Double, clicks: Int) { self.residualMilliseconds = residualMilliseconds; self.clicks = clicks }
}

extension LatencyLab {
    /// The verify step: the clicks' round trips through the take path against the saved value. Needs
    /// at least two clicks found; nil otherwise (the lab says the clicks were not heard).
    public static func verify(roundTrips: [Double?], saved: Double) -> LatencyVerifyResult? {
        let found = roundTrips.compactMap { $0 }.filter(\.isFinite).sorted()
        guard found.count >= 2, saved.isFinite else { return nil }
        let middle = found.count % 2 == 1 ? found[found.count / 2] : (found[found.count / 2 - 1] + found[found.count / 2]) / 2
        return LatencyVerifyResult(residualMilliseconds: ((middle - saved) * 10).rounded() / 10, clicks: found.count)
    }
}

// MARK: Touch → sound

public struct TouchToSoundResult: Equatable, Sendable {
    public var medianMilliseconds: Double
    /// 95 % of the hits sounded sooner than this.
    public var p95Milliseconds: Double
    public var taps: Int
    /// Touch → engine from the kernel's stamps (queue and block quantization), when stamped.
    public var engineMilliseconds: Double?
    public init(medianMilliseconds: Double, p95Milliseconds: Double, taps: Int, engineMilliseconds: Double? = nil) {
        self.medianMilliseconds = medianMilliseconds; self.p95Milliseconds = p95Milliseconds; self.taps = taps; self.engineMilliseconds = engineMilliseconds
    }

    public enum Feel: String, Sendable { case instrument, noticeable, slow }
    public var feel: Feel {
        medianMilliseconds < LatencyLab.instrumentMilliseconds ? .instrument : medianMilliseconds <= LatencyLab.noticeableMilliseconds ? .noticeable : .slow
    }
}

extension LatencyLab {
    /// Percentile with linear interpolation, as `scripts/device/pad_latency.py` reports it.
    public static func percentile(_ values: [Double], _ p: Double) -> Double? {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return nil }
        let rank = Double(sorted.count - 1) * min(100, max(0, p)) / 100
        let low = Int(rank.rounded(.down)), high = Int(rank.rounded(.up))
        return sorted[low] + (sorted[high] - sorted[low]) * (rank - Double(low))
    }

    /// Touch → sound from the trusted tap pairs (2–300 ms apart); at least 8 are needed.
    public static func touchToSound(_ pairs: [LatencyTapPair], engineMilliseconds: Double? = nil) -> TouchToSoundResult? {
        var latencies: [Double] = []
        for pair in pairs where pair.confidence >= minimumConfidence {
            let milliseconds: Double = (pair.soundSeconds - pair.contactSeconds) * 1000
            if milliseconds.isFinite, milliseconds >= 2, milliseconds <= 300 { latencies.append(milliseconds) }
        }
        guard latencies.count >= touchTapsNeeded, let median = percentile(latencies, 50), let p95 = percentile(latencies, 95) else { return nil }
        return TouchToSoundResult(medianMilliseconds: (median * 10).rounded() / 10, p95Milliseconds: (p95 * 10).rounded() / 10,
                                  taps: latencies.count, engineMilliseconds: engineMilliseconds)
    }

    /// Touch → engine: the median of trigger minus touch host times from `lg_touch_stamps` (ms).
    public static func engineMilliseconds(touchHostTimes: [UInt64], triggerHostTimes: [UInt64], hostTicksPerSecond: Double) -> Double? {
        guard hostTicksPerSecond > 0 else { return nil }
        let values = zip(touchHostTimes, triggerHostTimes).compactMap { touch, trigger -> Double? in
            guard touch > 0, trigger >= touch else { return nil }
            let milliseconds = Double(trigger - touch) / hostTicksPerSecond * 1000
            return milliseconds < 500 ? milliseconds : nil
        }
        return percentile(values, 50).map { ($0 * 10).rounded() / 10 }
    }
}

// MARK: Fixture (UI tests)

/// `--latency-fixture=<speaker-23|wired-9|noisy|silent|spread|mic-denied|xruns>` or a number of
/// milliseconds: what the lab shows without a microphone or a loop (design §16).
public struct LatencyFixture: Equatable, Sendable {
    public var outcome: LoopbackOutcome
    /// The route the fixture's name gives ("speaker-23" → speaker), if any.
    public var route: AudioRouteKind?
    /// `xruns`: the low-latency mode cannot keep up and falls back as soon as it is turned on.
    public var renderOverload: Bool
    public var touch: TouchToSoundResult
    public var verify: LatencyVerifyResult

    public init?(_ value: String?) {
        guard let value, !value.isEmpty else { return nil }
        let parts = value.split(separator: "-").map(String.init)
        route = parts.count == 2 ? AudioRouteKind(rawValue: parts[0]) : nil
        renderOverload = value == "xruns"
        touch = TouchToSoundResult(medianMilliseconds: 31, p95Milliseconds: 38, taps: LatencyLab.touchTaps, engineMilliseconds: 6.2)
        verify = LatencyVerifyResult(residualMilliseconds: 0.8, clicks: LatencyLab.verifyClicks)
        switch value {
        case "noisy": outcome = .failed(.noisy)
        case "silent": outcome = .failed(.silent)
        case "spread": outcome = .failed(.spread(milliseconds: 14))
        case "mic-denied": outcome = .failed(.microphoneDenied)
        case "xruns": outcome = .accepted(LoopbackResult(milliseconds: 23, spreadMilliseconds: 0.8, found: 8, systemMilliseconds: 19))
        default:
            guard let number = Double(parts.last ?? value), number.isFinite, number >= 0, number < 1000 else { return nil }
            outcome = .accepted(LoopbackResult(milliseconds: (number * 10).rounded() / 10, spreadMilliseconds: 0.8, found: 8,
                                               systemMilliseconds: max(0, ((number - 4) * 10).rounded() / 10)))
        }
    }
}

// MARK: - Low-latency mode (architect A4, manager decision D10)

public enum LowLatency {
    /// The I/O buffer the app asks for when the mode is off (5.3 ms, as before 60).
    public static let normalBuffer = 0.0053
    /// Frames after a fallback: back to a comfortable 256.
    public static let fallbackFrames = 256

    /// 64 frames on iPhone 13 and newer (A15: `iPhone14,x` and later, the SE 3 included); 128 is the
    /// floor on the iPhone 11 family, the SE 2 and the iPhone 12 family (`iPhone12,x`, `iPhone13,x`).
    /// The simulator reports the model it runs as (`SIMULATOR_MODEL_IDENTIFIER`); anything unknown
    /// gets the safe 128.
    public static func frames(modelIdentifier: String) -> Int {
        guard modelIdentifier.hasPrefix("iPhone") else { return 128 }
        let digits = modelIdentifier.dropFirst("iPhone".count).prefix { $0.isNumber }
        guard let major = Int(digits) else { return 128 }
        return major >= 14 ? 64 : 128
    }

    /// The buffer duration to ask the audio session for.
    public static func bufferSeconds(frames: Int, rate: Double) -> Double {
        guard frames > 0, rate.isFinite, rate >= 8000 else { return normalBuffer }
        return Double(frames) / rate
    }
}

/// The render-load monitor's decision (architect A4): more than 3 over-budget blocks within 10 s, or
/// a callback gap over half a buffer twice, while the mode is engaged, means the iPhone cannot keep
/// up. The mode then falls back to 256 frames and stays off until the musician turns it on again.
public struct LowLatencyGuard: Equatable, Sendable {
    public enum State: Equatable, Sendable { case off, engaged(frames: Int), fellBack }
    public static let window = 10.0
    public static let maximumOverBudget = 3
    public static let maximumGaps = 2

    public private(set) var state: State = .off
    private var overBudget: [Double] = []
    private var gaps = 0

    public init() {}

    public var engaged: Bool { if case .engaged = state { true } else { false } }

    public mutating func engage(frames: Int) {
        guard state != .fellBack else { return }
        state = .engaged(frames: frames); overBudget = []; gaps = 0
    }

    /// The screen no longer wants the mode (a fallback stays recorded).
    public mutating func disengage() { if engaged { state = .off }; overBudget = []; gaps = 0 }

    /// The musician turns the mode on again after a fallback.
    public mutating func rearm() { state = .off; overBudget = []; gaps = 0 }

    /// One reading of the monitor: blocks over budget and gaps over half a buffer since the previous
    /// reading, at `time` seconds. Returns true when this reading made the mode fall back.
    @discardableResult
    public mutating func observe(overBudget count: Int, gaps gapCount: Int, at time: Double) -> Bool {
        guard engaged, time.isFinite else { return false }
        overBudget.append(contentsOf: Array(repeating: time, count: max(0, min(count, 64))))
        overBudget.removeAll { $0 < time - Self.window }
        gaps += max(0, gapCount)
        guard overBudget.count > Self.maximumOverBudget || gaps >= Self.maximumGaps else { return false }
        state = .fellBack; overBudget = []; gaps = 0
        return true
    }
}
