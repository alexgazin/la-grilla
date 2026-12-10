import Foundation
import AVFoundation
import Observation
import UIKit
import AudioDSP
import MusicDomain

/// 60 · The latency lab's copy (`Latency.strings` and `Latency.stringsdict`, group L). Keys are the
/// English text; `LatencyLabTests` checks that every key used here and in the lab's views is in both
/// languages.
enum LatencyCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Latency", comment: "") }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: Locale.current, arguments: arguments)
    }

    /// A counted phrase from `Latency.stringsdict` (plural rules per language); the count is the
    /// last argument (`%lld`).
    static func count(_ key: String, _ arguments: CVarArg...) -> String {
        withVaList(arguments) { list in NSString(format: text(key), locale: Locale.current, arguments: list) as String }
    }

    /// "23 ms", "12.7 ms" (one decimal only when there is one).
    static func milliseconds(_ value: Double) -> String { LatencyCopy.format("%@ ms", number(value)) }

    static func number(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal; formatter.minimumFractionDigits = 0; formatter.maximumFractionDigits = value.magnitude < 100 ? 1 : 0
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func percent(_ fraction: Double) -> String {
        let formatter = NumberFormatter(); formatter.numberStyle = .percent; formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: fraction)) ?? String(Int(fraction * 100))
    }

    /// "Dec 2" / "2 дек."
    static func day(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: date)
    }

    /// The output's short name ("Speaker", "Wired").
    static func routeName(_ kind: AudioRouteKind) -> String {
        switch kind {
        case .speaker: LatencyCopy.text("Speaker"); case .wired: LatencyCopy.text("Wired"); case .usb: LatencyCopy.text("USB audio")
        case .bluetooth: LatencyCopy.text("Bluetooth"); case .airPlay: LatencyCopy.text("AirPlay"); case .other: LatencyCopy.text("Other output")
        }
    }

    /// "Now: iPhone speaker".
    static func routeNow(_ kind: AudioRouteKind) -> String {
        switch kind {
        case .speaker: LatencyCopy.text("Now: iPhone speaker"); case .wired: LatencyCopy.text("Now: wired headphones"); case .usb: LatencyCopy.text("Now: USB audio")
        case .bluetooth: LatencyCopy.text("Now: Bluetooth headphones"); case .airPlay: LatencyCopy.text("Now: AirPlay"); case .other: LatencyCopy.text("Now: another output")
        }
    }

    /// "≈ 23 ms · measured Dec 2", "≈ 9 ms · tapped in Dec 2" or "~12 ms · typical, not measured".
    static func routeValue(milliseconds: Double?, record: LatencyRouteRecord?, typical: Int) -> String {
        guard let milliseconds else { return LatencyCopy.format("%@ · typical, not measured", "~" + Self.milliseconds(Double(typical))) }
        let value = "≈ " + Self.milliseconds(milliseconds)
        guard let record else { return value }
        if record.method == .taps { return LatencyCopy.format("%@ · tapped in %@", value, day(record.measuredAt)) }
        return LatencyCopy.format("%@ · measured %@", value, day(record.measuredAt))
    }
}

/// 60 · Opening the lab from outside Settings (the route alert's "Check latency", Jam's route badge):
/// Settings opens and pushes the lab (design §0: one sheet, everything inside it is a push).
@MainActor @Observable final class LatencyLabRoute {
    static let shared = LatencyLabRoute()
    private(set) var requests = 0
    @ObservationIgnored private var pending = false

    static func open(_ session: Session) {
        shared.pending = true; shared.requests += 1
        session.presentEditor(.settings)
    }

    /// Settings asks once when it appears or when a request arrives.
    func consume() -> Bool { defer { pending = false }; return pending }
}

/// The microphone's samples for one measurement, filled on the input worker queue (never the
/// real-time callback: `LiveMicrophone` drains its ring there).
final class LatencySampleCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Float] = []
    private let limit: Int

    init(limit: Int) { self.limit = max(1, limit); stored.reserveCapacity(min(self.limit, 1 << 21)) }

    func receiver() -> LiveInputReceiver {
        LiveInputReceiver(receive: { [self] buffer in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            lock.lock(); defer { lock.unlock() }
            let room = max(0, limit - stored.count)
            stored.append(contentsOf: UnsafeBufferPointer(start: channel, count: min(count, room)))
        }, finish: {})
    }

    var samples: [Float] { lock.lock(); defer { lock.unlock() }; return stored }
}

/// 60 · The latency lab's runtime (architect A4, design §4): the phone-on-table loopback saved per
/// output, the verify step, the touch → sound test and the saved outputs. `--latency-fixture` runs
/// the same screens without a microphone or a loop.
///
/// The loopback: `LiveMicrophone` (the same capture and host-time stamping as a take) records, the
/// kernel plays eight chirps (`lg_latency_probe`, group K) and stamps their output host times, and a
/// worker finds them (`LatencyLab.find`) and applies the acceptance rule. An accepted result is
/// written into `Session.routeLatency` for this output, which `recordingLatency` and recorded pad
/// hits already read.
@MainActor @Observable final class LatencyLabController {
    enum Phase: Equatable { case idle, measuring(done: Int), analysing, result(LoopbackResult), failed(LatencyLabFailure) }
    enum VerifyPhase: Equatable { case idle, running, result(LatencyVerifyResult), unheard }
    enum TouchPhase: Equatable { case idle, starting, listening(taps: Int), analysing, result(TouchToSoundResult), unheard }

    /// The pad the touch test plays: the snare, a sharp attack the microphone hears clearly.
    static let pad = 1

    private(set) var phase: Phase = .idle
    private(set) var verifyPhase: VerifyPhase = .idle
    private(set) var touchPhase: TouchPhase = .idle
    /// The microphone's level while listening (dBFS, −60…0) and whether the room is too loud.
    private(set) var level = -60.0
    private(set) var loudRoom = false
    private(set) var book: LatencyRouteBook
    /// Changes whenever a calibration is written, so views re-read `Session.routeLatency`.
    private(set) var revision = 0
    let fixture: LatencyFixture?

    @ObservationIgnored private var microphone: LiveMicrophone?
    @ObservationIgnored private var collector: LatencySampleCollector?
    @ObservationIgnored private var owner: UUID?
    @ObservationIgnored private var poll: Timer?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var holding = false
    @ObservationIgnored private weak var session: Session?
    @ObservationIgnored private let uiTesting = ProcessInfo.processInfo.arguments.contains("--uitesting")

    init() {
        fixture = LatencyFixture(Build60Launch.current.latencyFixture)
        book = ProcessInfo.processInfo.arguments.contains("--uitesting") ? LatencyRouteBook()
            : LatencyRouteBook.decode(UserDefaults.standard.data(forKey: LatencyRouteBook.storageKey))
    }

    static var hostTicksPerSecond: Double {
        var info = mach_timebase_info_data_t(); mach_timebase_info(&info)
        return 1_000_000_000 * Double(info.denom) / Double(info.numer)
    }

    // MARK: Route

    /// Under UI tests a fixture may name the output: `--route-bluetooth` (59), `--route-fixture`
    /// (59/60) or the latency fixture's own route ("speaker-23").
    private var fixtureRoute: AudioRouteKind? {
        guard uiTesting else { return nil }
        if ProcessInfo.processInfo.arguments.contains("--route-bluetooth") { return .bluetooth }
        if let route = Build59Launch.current.routeFixture { return route == "usb-stereo" ? .usb : AudioRouteKind(rawValue: route) }
        return fixture?.route
    }

    func routeKind(_ session: Session) -> AudioRouteKind { fixtureRoute ?? session.routeKind }
    func routeKey(_ session: Session) -> String { fixtureRoute.map(AudioRouteAdvice.portKey) ?? session.currentRouteKey }
    func saved(_ session: Session) -> Double? { _ = revision; return session.routeLatency[routeKey(session)] }
    func record(_ session: Session) -> LatencyRouteRecord? { book.records[routeKey(session)] }
    func policy(_ session: Session) -> LatencyMeasurePolicy { LatencyLab.policy(for: routeKind(session)) }
    func savedRoutes(_ session: Session) -> [LatencySavedRoute] { _ = revision; return LatencyLab.savedRoutes(calibration: session.routeLatency, book: book) }

    /// The song plays or records: nothing is measured over it.
    func busy(_ session: Session) -> Bool {
        session.audio.playing || session.recording || session.armed || session.performance.contextActive
    }

    var listening: Bool {
        if case .measuring = phase { return true }
        if verifyPhase == .running { return true }
        switch touchPhase { case .starting, .listening: return true; default: return false }
    }

    // MARK: Calibration

    private func persist(_ session: Session, calibration: [String: Double]) {
        session.routeLatency = calibration
        if !uiTesting {
            // The key `Session.saveRouteLatency` writes; the lab may also reset another output's value.
            UserDefaults.standard.set(calibration, forKey: "studio.routeLatency")
            UserDefaults.standard.set(book.encoded(), forKey: LatencyRouteBook.storageKey)
        }
        revision += 1
    }

    private func save(_ result: LoopbackResult, ioBuffer: Double?, session: Session) {
        var calibration = session.routeLatency
        var keys = [routeKey(session)]
        // A fixture's named route stands in for the current output, so the rest of the studio (Jam's
        // route badge, takes) reads the same value.
        if fixture != nil, !keys.contains(session.currentRouteKey) { keys.append(session.currentRouteKey) }
        for key in keys {
            LatencyLab.save(result, routeKey: key, at: Date(), calibration: &calibration, book: &book)
            book.records[key]?.ioBufferMilliseconds = ioBuffer.map { ($0 * 10_000).rounded() / 10 }
        }
        persist(session, calibration: calibration)
    }

    /// The old tap calibration saved through the lab: its record says "tapped in".
    func savedTaps(_ estimate: RouteLatencyCalibration, session: Session) {
        var calibration = session.routeLatency
        LatencyLab.saveTaps(estimate.medianMilliseconds, spread: estimate.spreadMilliseconds, routeKey: routeKey(session), at: Date(), calibration: &calibration, book: &book)
        persist(session, calibration: calibration)
    }

    func reset(routeKey: String, session: Session) {
        var calibration = session.routeLatency
        LatencyLab.reset(routeKey: routeKey, calibration: &calibration, book: &book)
        persist(session, calibration: calibration)
        if routeKey == self.routeKey(session) { phase = .idle; verifyPhase = .idle }
    }

    /// The saved value was measured at another I/O buffer than recording uses now (low-latency mode
    /// changed since): takes would be off by about two buffers' difference.
    func bufferChanged(_ session: Session) -> Bool {
        guard let measured = record(session)?.ioBufferMilliseconds else { return false }
        let now = LowLatencyController.shared.enabled ? LowLatencyController.shared.targetBuffer : LowLatency.normalBuffer
        return abs(measured - now * 1000) > 1
    }

    // MARK: Loopback

    func measure(_ session: Session) {
        guard !listening else { return }
        self.session = session
        verifyPhase = .idle
        if busy(session) { phase = .failed(.busy); return }
        if case .refused(let failure, _) = policy(session) { phase = .failed(failure); return }
        generation += 1
        let attempt = generation
        if let fixture { runFixture(fixture, session: session, attempt: attempt); return }
        phase = .measuring(done: 0); loudRoom = false
        Task { await runLoopback(session, attempt: attempt) }
    }

    func cancel() {
        generation += 1
        stopListening()
        if case .measuring = phase { phase = .idle }
        if phase == .analysing { phase = .idle }
        if verifyPhase == .running { verifyPhase = .idle }
        switch touchPhase { case .starting, .listening, .analysing: touchPhase = .idle; default: break }
    }

    /// Another feature took the microphone, a call came in, or the input failed.
    private func interrupt() {
        guard listening || phase == .analysing else { return }
        generation += 1
        stopListening()
        if case .measuring = phase { phase = .failed(.interrupted) }
        if verifyPhase == .running { verifyPhase = .unheard }
        switch touchPhase { case .starting, .listening: touchPhase = .unheard; default: break }
    }

    private func runFixture(_ fixture: LatencyFixture, session: Session, attempt: Int) {
        if case .failed(.microphoneDenied) = fixture.outcome { phase = .failed(.microphoneDenied); return }
        phase = .measuring(done: 0)
        Task { @MainActor in
            for done in 1...LatencyLab.probes {
                try? await Task.sleep(for: .milliseconds(110))
                guard attempt == generation else { return }
                phase = .measuring(done: done)
            }
            try? await Task.sleep(for: .milliseconds(150))
            guard attempt == generation else { return }
            finish(fixture.outcome, ioBuffer: LowLatency.normalBuffer, session: session)
        }
    }

    private func finish(_ outcome: LoopbackOutcome, ioBuffer: Double?, session: Session) {
        switch outcome {
        case .accepted(let result):
            save(result, ioBuffer: ioBuffer, session: session)
            phase = .result(result)
            let sentence = LatencyCopy.format("Latency %@, saved for %@", LatencyCopy.milliseconds(result.milliseconds), LatencyCopy.routeName(routeKind(session)))
            UIAccessibility.post(notification: .announcement, argument: sentence)
        case .failed(let failure):
            phase = .failed(failure)
        }
    }

    private enum Listening { case ready(LiveMicrophone), denied, failed, cancelled }

    /// Starts the microphone for `seconds` and holds the low-latency mode, so the measurement uses
    /// the buffer recording uses.
    private func listen(_ session: Session, seconds: Double, attempt: Int) async -> Listening {
        let permitted = await MicrophoneAccess.request() // 66 · K: after the one-button primer, the first time
        guard attempt == generation else { return .cancelled }
        guard permitted else { return .denied }
        guard let owner = session.beginMicrophone(stop: { [weak self] in self?.interrupt() }) else { return .failed }
        self.owner = owner
        guard session.ensureAudio() else { releaseMicrophone(); return .failed }
        LowLatencyController.shared.beginRecording(); holding = true
        let collector = LatencySampleCollector(limit: Int(seconds * 192_000))
        do {
            let microphone = try LiveMicrophone(audio: session.audio, delay: 0.1, duration: seconds, maximum: max(1, ceil(seconds)),
                                                receiver: { _ in collector.receiver() },
                                                onFailure: { [weak self] _ in self?.interrupt() })
            self.microphone = microphone; self.collector = collector
            startPolling()
            return .ready(microphone)
        } catch {
            releaseMicrophone()
            return .failed
        }
    }

    /// Waits until the microphone has recorded `seconds` (or finished). False when cancelled.
    private func wait(until seconds: Double, attempt: Int) async -> Bool {
        while let microphone, attempt == generation, !microphone.complete, microphone.secondsSinceStart < seconds {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return attempt == generation && microphone != nil
    }

    private func probeHostTimes(_ session: Session) -> [UInt64] {
        var stamps = LGProbeStamps()
        let read = session.audio.withKernel { kernel in lg_latency_probe_read(kernel, &stamps) } ?? 0
        guard read != 0 || stamps.count > 0 else { return [] }
        let count = Int(max(0, min(32, stamps.count)))
        return withUnsafeBytes(of: &stamps.hostTime) { raw in Array(raw.bindMemory(to: UInt64.self).prefix(count)) }
    }

    private func runLoopback(_ session: Session, attempt: Int) async {
        let seconds = LatencyLab.recordingSeconds()
        let microphone: LiveMicrophone
        switch await listen(session, seconds: seconds, attempt: attempt) {
        case .ready(let ready): microphone = ready
        case .denied: phase = .failed(.microphoneDenied); return
        case .failed: phase = .failed(.interrupted); return
        case .cancelled: return
        }
        guard await wait(until: LatencyLab.leadSeconds, attempt: attempt) else { return }
        let outputRate = session.audio.sampleRate
        let interval = LatencyLab.intervalFrames(rate: outputRate)
        let played = session.audio.withKernel { kernel in
            lg_latency_probe(kernel, LatencyLab.probeKind, LatencyLab.probeLevelDB, Int32(LatencyLab.probes), Int32(interval))
        } ?? 0
        // The kernel refused the probe (it is busy, or this build has no probe yet).
        guard played != 0 else { stopListening(); phase = .failed(.interrupted); return }
        let audioSession = AVAudioSession.sharedInstance()
        let system = LatencyLab.systemMilliseconds(inputLatency: audioSession.inputLatency, outputLatency: audioSession.outputLatency, ioBuffer: audioSession.ioBufferDuration)
        let ioBuffer = audioSession.ioBufferDuration
        guard await wait(until: seconds + 1, attempt: attempt) else { return }
        let rate = microphone.sampleRate, start = microphone.startHostTime
        let hosts = probeHostTimes(session)
        let samples = collector?.samples ?? []
        stopListening()
        phase = .analysing
        let ticks = Self.hostTicksPerSecond
        let inputInterval = Int((Double(interval) / outputRate * rate).rounded())
        let outcome = await Task.detached(priority: .userInitiated) {
            let hits = LatencyLab.find(samples, rate: rate, kind: LatencyLab.probeKind, repeats: LatencyLab.probes, intervalFrames: inputInterval)
            let trips = LatencyLab.roundTrips(hits: hits, probeHostTimes: hosts, inputFirstHostTime: start, rate: rate, hostTicksPerSecond: ticks)
            return LatencyLab.evaluate(roundTrips: trips, levelDB: LatencyLab.levelDB(samples), systemMilliseconds: system)
        }.value
        guard attempt == generation else { return }
        finish(outcome, ioBuffer: ioBuffer, session: session)
    }

    // MARK: Verify

    /// Three short clicks through the take path (the same capture and host-time stamps a take uses),
    /// checked against the saved value: within ±5 ms, takes land on the grid.
    func verify(_ session: Session) {
        guard !listening, let saved = saved(session) else { return }
        self.session = session
        if busy(session) { phase = .failed(.busy); return }
        generation += 1
        let attempt = generation
        verifyPhase = .running
        if let fixture {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                guard attempt == generation else { return }
                storeVerify(fixture.verify, session: session)
            }
            return
        }
        Task { await runVerify(session, saved: saved, attempt: attempt) }
    }

    private func runVerify(_ session: Session, saved: Double, attempt: Int) async {
        let seconds = LatencyLab.recordingSeconds(probes: LatencyLab.verifyClicks, interval: LatencyLab.verifyIntervalSeconds)
        guard case .ready(let microphone) = await listen(session, seconds: seconds, attempt: attempt) else {
            if attempt == generation { verifyPhase = .unheard }
            return
        }
        guard await wait(until: LatencyLab.leadSeconds, attempt: attempt) else { return }
        let outputRate = session.audio.sampleRate
        let interval = Int((LatencyLab.verifyIntervalSeconds * outputRate).rounded())
        let played = session.audio.withKernel { kernel in
            lg_latency_probe(kernel, LatencyLab.verifyKind, LatencyLab.probeLevelDB, Int32(LatencyLab.verifyClicks), Int32(interval))
        } ?? 0
        guard played != 0 else { stopListening(); verifyPhase = .unheard; return }
        guard await wait(until: seconds + 1, attempt: attempt) else { return }
        let rate = microphone.sampleRate, start = microphone.startHostTime
        let hosts = probeHostTimes(session)
        let samples = collector?.samples ?? []
        stopListening()
        let ticks = Self.hostTicksPerSecond
        let inputInterval = Int((Double(interval) / outputRate * rate).rounded())
        let result = await Task.detached(priority: .userInitiated) {
            let hits = LatencyLab.find(samples, rate: rate, kind: LatencyLab.verifyKind, repeats: LatencyLab.verifyClicks, intervalFrames: inputInterval)
            let trips = LatencyLab.roundTrips(hits: hits, probeHostTimes: hosts, inputFirstHostTime: start, rate: rate, hostTicksPerSecond: ticks)
            return LatencyLab.verify(roundTrips: trips, saved: saved)
        }.value
        guard attempt == generation else { return }
        if let result { storeVerify(result, session: session) } else { verifyPhase = .unheard }
    }

    private func storeVerify(_ result: LatencyVerifyResult, session: Session) {
        verifyPhase = .result(result)
        let key = routeKey(session)
        if book.records[key] != nil {
            book.records[key]?.verifiedResidualMilliseconds = result.residualMilliseconds
            persist(session, calibration: session.routeLatency)
        }
    }

    // MARK: Touch → sound

    /// A touch on the lab's pad (its `UITouch` timestamp, system uptime). The pad always sounds; the
    /// first touch starts listening, then 16 are counted.
    func padTouched(_ session: Session, uptime: TimeInterval) {
        self.session = session
        if session.ensureAudio() { session.audio.pad(Self.pad, velocity: 110, touchTime: uptime) }
        switch touchPhase {
        case .idle, .result, .unheard:
            guard !listening, !busy(session) else { return }
            generation += 1
            let attempt = generation
            if fixture != nil { touchPhase = .listening(taps: 1); return }
            touchPhase = .starting
            Task { await startTouch(session, attempt: attempt) }
        case .listening(let taps):
            let count = taps + 1
            touchPhase = .listening(taps: min(count, LatencyLab.touchTaps))
            if count >= LatencyLab.touchTaps { finishTouch(session, attempt: generation) }
        case .starting, .analysing:
            break
        }
    }

    private func startTouch(_ session: Session, attempt: Int) async {
        LatencyLab.stampTouches = true
        guard case .ready(let microphone) = await listen(session, seconds: 15, attempt: attempt) else {
            LatencyLab.stampTouches = false
            if attempt == generation { touchPhase = .unheard }
            return
        }
        while attempt == generation, microphone.secondsUntilStart > 0 { try? await Task.sleep(for: .milliseconds(10)) }
        guard attempt == generation else { return }
        touchPhase = .listening(taps: 0)
        // Fewer than 16 taps in 15 s: whatever was heard is analysed.
        _ = await wait(until: 15, attempt: attempt)
        if attempt == generation, case .listening = touchPhase { finishTouch(session, attempt: attempt) }
    }

    private func finishTouch(_ session: Session, attempt: Int) {
        touchPhase = .analysing
        if let fixture {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard attempt == generation else { return }
                touchPhase = .result(fixture.touch)
                UIAccessibility.post(notification: .announcement, argument: touchSentence(fixture.touch))
            }
            return
        }
        Task { @MainActor in
            // Let the last hit sound before the microphone stops.
            try? await Task.sleep(for: .milliseconds(500))
            guard attempt == generation, let microphone else { return }
            let rate = microphone.sampleRate
            let samples = collector?.samples ?? []
            let engine = engineMilliseconds(session)
            stopListening()
            let result = await Task.detached(priority: .userInitiated) {
                LatencyLab.touchToSound(LatencyLab.tapPairs(samples, rate: rate), engineMilliseconds: engine)
            }.value
            guard attempt == generation else { return }
            if let result {
                touchPhase = .result(result)
                UIAccessibility.post(notification: .announcement, argument: touchSentence(result))
            } else { touchPhase = .unheard }
        }
    }

    func touchSentence(_ result: TouchToSoundResult) -> String {
        LatencyCopy.format("Touch to sound: %@; %@ of hits under %@", LatencyCopy.milliseconds(result.medianMilliseconds),
                           LatencyCopy.percent(0.95), LatencyCopy.milliseconds(result.p95Milliseconds))
    }

    private func engineMilliseconds(_ session: Session) -> Double? {
        var stamps = [LGTouchStamp](repeating: LGTouchStamp(), count: 32)
        let count = session.audio.withKernel { kernel in
            stamps.withUnsafeMutableBufferPointer { buffer in Int(lg_touch_stamps(kernel, buffer.baseAddress, Int32(buffer.count))) }
        } ?? 0
        let used = stamps.prefix(max(0, min(count, stamps.count)))
        return LatencyLab.engineMilliseconds(touchHostTimes: used.map(\.touchHostTime), triggerHostTimes: used.map(\.triggerHostTime),
                                             hostTicksPerSecond: Self.hostTicksPerSecond)
    }

    // MARK: Microphone

    private func startPolling() {
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollMicrophone() }
        }
    }

    private func pollMicrophone() {
        guard let microphone else { return }
        let peak = microphone.level
        level = peak > 0 ? max(-60, min(0, 20 * log10(peak))) : -60
        guard case .measuring = phase, let session else { return }
        // Before the first chirp the microphone hears only the room.
        if microphone.secondsSinceStart < LatencyLab.leadSeconds, level > -35 { loudRoom = true }
        var stamps = LGProbeStamps()
        if session.audio.withKernel({ kernel in lg_latency_probe_read(kernel, &stamps) }) != nil, stamps.done > 0 {
            phase = .measuring(done: Int(min(Int32(LatencyLab.probes), stamps.done)))
        }
    }

    private func stopListening() {
        poll?.invalidate(); poll = nil
        try? microphone?.stop()
        microphone = nil
        LatencyLab.stampTouches = false
        releaseMicrophone()
    }

    private func releaseMicrophone() {
        if let owner, let session { session.endMicrophone(owner) }
        owner = nil
        if holding { holding = false; LowLatencyController.shared.endRecording() }
    }

    /// Leaving the lab stops everything it started.
    func leave() {
        cancel()
        collector = nil
    }
}
