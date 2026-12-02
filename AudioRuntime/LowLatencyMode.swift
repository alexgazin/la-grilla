import Foundation
import AVFoundation
import Observation
import AudioDSP
import MusicDomain

/// 60 · Low-latency mode (architect A4, group L): 64 frames on iPhone 13 and newer, 128 as the floor on
/// SE 2 and 11 (manager decision D10), in Jam, Perform and while recording (design 5), with the
/// render-load monitor (`lg_render_load`, `lg_output_timing_read`) falling back to the normal buffer
/// when blocks run over budget. The actual `ioBufferDuration` is read back after the preference is
/// set, and `lg_low_latency(1)` tells the kernel (only its stream poll and meters change, so exports
/// still equal live).
///
/// `AudioController` reads `preferredBuffer` where it sets the session's preferences.
enum LowLatencyMode {
    /// The I/O buffer duration to ask the audio session for, in seconds: 5.3 ms unless the mode is
    /// engaged right now.
    @MainActor static var preferredBuffer: TimeInterval { LowLatencyController.shared.preferredBuffer }
}

/// The mode's state for the whole app: the musician's switch (Settings › Audio and the latency lab
/// share it), where it applies, and the guard that turns it off when the iPhone cannot keep up.
///
/// Where it applies: Jam (the studio's tab 1 with no sheet), Perform, and any capture that holds it
/// with `beginRecording()` / `endRecording()` before its microphone starts (the latency lab does; the
/// audio-track and voice takes of group A are to call it). The buffer never changes in the middle of
/// a take: the controller only switches when the context changes.
@MainActor @Observable final class LowLatencyController {
    static let shared = LowLatencyController()
    static let enabledKey = "studio.lowLatency"

    /// The musician's choice. Off by default; under `--uitesting` it is never read from or written to
    /// the defaults, so older UI tests always run at the normal buffer.
    private(set) var enabled: Bool
    /// The frames this iPhone asks for (64 or 128).
    let frames: Int
    /// What iOS actually gave after the last change (seconds), read back from the session.
    private(set) var actualBuffer: TimeInterval?
    /// The mode just fell back: the lab shows `latency.fallback`, and a toast told the place that played.
    private(set) var fellBack = false
    private(set) var state = LowLatencyGuard()
    var engaged: Bool { state.engaged }

    @ObservationIgnored private weak var session: Session?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var holds = 0
    @ObservationIgnored private var lastOverBudget: UInt64 = 0
    @ObservationIgnored private var timingEpoch: UInt64 = 0
    @ObservationIgnored private var started = Date()
    @ObservationIgnored private var engagedAt = Date.distantPast
    @ObservationIgnored private let uiTesting: Bool
    @ObservationIgnored private let fixtureOverload: Bool

    private init() {
        let arguments = ProcessInfo.processInfo.arguments
        uiTesting = arguments.contains("--uitesting")
        fixtureOverload = LatencyFixture(Build60Launch.current.latencyFixture)?.renderOverload == true
        enabled = uiTesting ? false : UserDefaults.standard.bool(forKey: Self.enabledKey)
        frames = LowLatency.frames(modelIdentifier: Self.modelIdentifier)
    }

    /// The hardware model (`iPhone14,5`), or the one the simulator runs as.
    static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix(while: { byte in byte != 0 }), as: UTF8.self)
        }
    }

    var sampleRate: Double { session?.audio.sampleRate ?? 48000 }
    /// The buffer the mode asks for on this iPhone (shown in the lab before it is engaged).
    var targetBuffer: TimeInterval { LowLatency.bufferSeconds(frames: frames, rate: sampleRate) }
    var preferredBuffer: TimeInterval { engaged ? targetBuffer : LowLatency.normalBuffer }

    /// Starts watching the studio (once, from the studio's root view).
    func attach(_ session: Session) {
        guard self.session !== session else { return }
        self.session = session
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// The switch in Settings and the lab. Turning it on again clears an earlier fallback.
    func setEnabled(_ on: Bool) {
        if on { state.rearm(); fellBack = false; started = Date() }
        enabled = on
        if !uiTesting { UserDefaults.standard.set(on, forKey: Self.enabledKey) }
        tick()
    }

    /// A capture that wants the mode (the lab's measurement and touch test; group A's takes) holds it
    /// before its microphone starts and releases it after.
    func beginRecording() { holds += 1; tick() }
    func endRecording() { holds = max(0, holds - 1); tick() }

    private func wanted(_ session: Session) -> Bool {
        guard enabled else { return false }
        let jam = session.tab == 1 && session.sheet == nil
        return jam || session.sheet == .perform || session.performance.contextActive || holds > 0
    }

    private func tick() {
        guard let session else { return }
        // The fixture's iPhone cannot keep up: the mode falls back a second after it is turned on.
        if fixtureOverload, enabled, Date().timeIntervalSince(started) > 1 {
            if !engaged { state.engage(frames: frames) }
            if state.observe(overBudget: LowLatencyGuard.maximumOverBudget + 1, gaps: 0, at: Date().timeIntervalSince1970) { fallBack(session) }
            return
        }
        let wants = wanted(session)
        if wants, !engaged, state.state != .fellBack { engage(session) }
        else if !wants, engaged { disengage(session) }
        else if engaged { watch(session) }
    }

    private func applyBuffer(_ seconds: TimeInterval) {
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setPreferredIOBufferDuration(seconds)
        actualBuffer = audioSession.ioBufferDuration
    }

    private func engage(_ session: Session) {
        guard session.audio.isPrepared else { return }
        state.engage(frames: frames)
        applyBuffer(targetBuffer)
        _ = session.audio.withKernel { kernel in
            _ = lg_low_latency(kernel, 1)
            var load = LGRenderLoad()
            _ = lg_render_load(kernel, &load, 1)
        }
        // Gaps are counted from a second after the switch: the I/O reconfiguration itself may leave one.
        timingEpoch = 0
        lastOverBudget = 0
        engagedAt = Date()
    }

    private func disengage(_ session: Session) {
        state.disengage()
        applyBuffer(LowLatency.normalBuffer)
        _ = session.audio.withKernel { kernel in lg_low_latency(kernel, 0) }
    }

    /// One reading of the render-load monitor while engaged.
    private func watch(_ session: Session) {
        actualBuffer = AVAudioSession.sharedInstance().ioBufferDuration
        let buffer = actualBuffer ?? targetBuffer
        let reading: (over: Int, gaps: Int)? = session.audio.withKernel { kernel in
            var load = LGRenderLoad()
            var over = 0
            if lg_render_load(kernel, &load, 0) != 0 {
                over = load.overBudget >= lastOverBudget ? Int(load.overBudget - lastOverBudget) : Int(load.overBudget)
                lastOverBudget = load.overBudget
            }
            var timing = LGOutputTiming()
            var gaps = 0
            if timingEpoch == 0, Date().timeIntervalSince(engagedAt) > 1 { timingEpoch = lg_output_timing_begin(kernel) }
            else if timingEpoch != 0, lg_output_timing_read(kernel, &timing) != 0, timing.epoch == timingEpoch {
                if Double(timing.maxExcessNanoseconds) > buffer * 0.5 * 1_000_000_000 {
                    gaps = 1
                    timingEpoch = lg_output_timing_begin(kernel)
                }
            }
            return (over: over, gaps: gaps)
        }
        guard let reading else { return }
        if state.observe(overBudget: reading.over, gaps: reading.gaps, at: Date().timeIntervalSince1970) { fallBack(session) }
    }

    private func fallBack(_ session: Session) {
        applyBuffer(LowLatency.normalBuffer)
        _ = session.audio.withKernel { kernel in lg_low_latency(kernel, 0) }
        enabled = false
        if !uiTesting { UserDefaults.standard.set(false, forKey: Self.enabledKey) }
        fellBack = true
        session.showToast(LatencyCopy.text("The iPhone couldn't keep up, so I switched back to normal."))
    }
}
