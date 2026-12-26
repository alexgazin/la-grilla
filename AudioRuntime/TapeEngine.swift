import AVFoundation
import Foundation
import MusicDomain
import Synchronization

// MARK: - 71/72 · «Лента»: the tape's own audio graph
//
// The microphone (mono or stereo) goes through a sink node into a lock-free ring; the source node pulls it (resampled
// to the tape's 48 kHz when the route runs at another rate) and plays every tape on the song's grid: up to three
// tapes, the song itself underneath when asked, the click, the latency test. What comes out can be written to a file
// for as long as the performance lasts. The studio's transport is stopped while the tape screen is open; closing it
// puts the session back to playback and wakes the studio's graph.

/// Samples from the input callback to the output callback (single producer, single consumer), both channels.
final class TapeInputRing: @unchecked Sendable {
    static let size = 1 << 15
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private let write = Atomic<Int>(0)
    private let read = Atomic<Int>(0)
    private var fraction = 0.0
    private var lastL: Float = 0, lastR: Float = 0

    init() {
        left = .allocate(capacity: Self.size); left.initialize(repeating: 0, count: Self.size)
        right = .allocate(capacity: Self.size); right.initialize(repeating: 0, count: Self.size)
    }
    deinit { left.deallocate(); right.deallocate() }

    /// Input thread: the first two planar channels (more are folded into them; one is copied to both).
    func push(_ list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        guard frames > 0, let first = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
        let second = list.count > 1 ? list[1].mData?.assumingMemoryBound(to: Float.self) : nil
        let start = write.load(ordering: .relaxed)
        for i in 0..<frames {
            let l = first[i], r = second?[i] ?? l
            left[(start + i) & (Self.size - 1)] = l
            right[(start + i) & (Self.size - 1)] = r
        }
        write.store(start + frames, ordering: .releasing)
    }

    /// Output thread: `count` frames at `ratio` input frames per output frame (zeros while the input catches up).
    /// `stereo` false folds both channels to the middle.
    func pull(left outL: UnsafeMutablePointer<Float>, right outR: UnsafeMutablePointer<Float>, count: Int, ratio: Double, stereo: Bool) {
        var position = read.load(ordering: .relaxed)
        let available = write.load(ordering: .acquiring)
        // Keep the delay small: when the input ran far ahead (a hiccup), jump to its last few milliseconds.
        if available - position > 4_096 { position = available - 1_024; fraction = 0 }
        for i in 0..<count {
            if position + 1 >= available {
                lastL *= 0.98; lastR *= 0.98; outL[i] = lastL; outR[i] = lastR
                continue
            }
            let a = position & (Self.size - 1), b = (position + 1) & (Self.size - 1)
            let f = Float(fraction)
            var l = left[a] + (left[b] - left[a]) * f
            var r = right[a] + (right[b] - right[a]) * f
            if !stereo { let middle = (l + r) * 0.5; l = middle; r = middle }
            outL[i] = l; outR[i] = r; lastL = l; lastR = r
            fraction += ratio
            let whole = Int(fraction)
            position += whole; fraction -= Double(whole)
        }
        read.store(position, ordering: .releasing)
    }

    func reset() { read.store(write.load(ordering: .acquiring), ordering: .releasing); fraction = 0; lastL = 0; lastR = 0 }
}

/// What comes out, from the output thread to a file on the main thread (single producer, single consumer).
final class TapeOutputRing: @unchecked Sendable {
    static let size = 1 << 17
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    private let write = Atomic<Int>(0)
    private let read = Atomic<Int>(0)
    private let droppedValue = Atomic<Int>(0)

    init() {
        left = .allocate(capacity: Self.size); left.initialize(repeating: 0, count: Self.size)
        right = .allocate(capacity: Self.size); right.initialize(repeating: 0, count: Self.size)
    }
    deinit { left.deallocate(); right.deallocate() }

    /// Output thread.
    func push(left l: UnsafePointer<Float>, right r: UnsafePointer<Float>, frames: Int) {
        let start = write.load(ordering: .relaxed), done = read.load(ordering: .acquiring)
        let room = Self.size - (start - done)
        let count = min(frames, room)
        if count < frames { droppedValue.add(frames - count, ordering: .relaxed) }
        for i in 0..<count { left[(start + i) & (Self.size - 1)] = l[i]; right[(start + i) & (Self.size - 1)] = r[i] }
        write.store(start + count, ordering: .releasing)
    }

    /// Main thread: hands every waiting frame to `body` (in at most two pieces, as the ring wraps).
    func drain(_ body: (UnsafePointer<Float>, UnsafePointer<Float>, Int) throws -> Void) rethrows {
        let start = read.load(ordering: .relaxed), end = write.load(ordering: .acquiring)
        var at = start
        while at < end {
            let index = at & (Self.size - 1)
            let count = min(end - at, Self.size - index)
            try body(UnsafePointer(left + index), UnsafePointer(right + index), count)
            at += count
        }
        read.store(end, ordering: .releasing)
    }

    var dropped: Int { droppedValue.load(ordering: .relaxed) }
    func reset() { read.store(write.load(ordering: .acquiring), ordering: .releasing); droppedValue.store(0, ordering: .relaxed) }
}

/// Errors the tape screen shows.
enum TapeEngineError: LocalizedError {
    case output, input
    var errorDescription: String? {
        switch self {
        case .output: NSLocalizedString("The tape could not start the sound. Close other audio apps and try again.", tableName: "Tape", comment: "Tape")
        case .input: NSLocalizedString("The microphone is not available right now. You can still load a phrase from a file or the demo.", tableName: "Tape", comment: "Tape")
        }
    }
}

/// A float the main thread sets and the audio thread reads.
final class TapeAtomicFloat: @unchecked Sendable {
    private let bits: Atomic<UInt32>
    init(_ value: Float) { bits = Atomic(value.bitPattern) }
    var value: Float {
        get { Float(bitPattern: bits.load(ordering: .relaxed)) }
        set { bits.store(newValue.bitPattern, ordering: .relaxed) }
    }
}

/// What all the audio callbacks share: the tapes, the grid, the rings, scratch buffers and switches.
final class TapeRenderState: @unchecked Sendable {
    static let scratchFrames = 4_096
    static let tapeCount = TapeDeck.maximumTapes
    let clock: TapeClock
    let loopers: [TapeLooper]
    let ring = TapeInputRing()
    let output = TapeOutputRing()
    let inputL: UnsafeMutablePointer<Float>, inputR: UnsafeMutablePointer<Float>
    let mixL: UnsafeMutablePointer<Float>, mixR: UnsafeMutablePointer<Float>
    let listening = Atomic<Bool>(false)
    let stereoInput = Atomic<Bool>(false)
    let inputRatio = Atomic<UInt64>(1.0.bitPattern)
    let selected = Atomic<Int>(0)
    let activeTapes = Atomic<Int>(1)
    let levels: [TapeAtomicFloat]
    let recording = Atomic<Bool>(false)
    let clickAlways = Atomic<Bool>(false)

    // The song under the tapes: buffers swapped only while `backingOn` is false and the audio thread has let go.
    let backingOn = Atomic<Bool>(false)
    let backingLevel = TapeAtomicFloat(0.8)
    var backingL: UnsafeMutablePointer<Float>?
    var backingR: UnsafeMutablePointer<Float>?
    var backingFrames = 0
    /// Where in the song the buffer starts (frames from the song's bar 1), so the grid shows the song's bars.
    var backingOrigin = 0
    private var backingPosition = 0
    private var backingWasOn = false

    // The latency test: clicks out, the microphone in.
    let calibrating = Atomic<Bool>(false)
    let calibrationFrames: Int
    let calibrationIn: UnsafeMutablePointer<Float>
    var calibrationClick: [Float] = []
    var calibrationTimes: [Int] = []
    let calibrationWritten = Atomic<Int>(0)

    init(rate: Double) {
        let grid = TapeClock(rate: rate)
        clock = grid
        loopers = (0..<Self.tapeCount).map { index in
            TapeLooper(rate: rate, maximumSeconds: index == 0 ? 45 : 30, clock: grid, leadsClock: index == 0)
        }
        levels = (0..<Self.tapeCount).map { _ in TapeAtomicFloat(1) }
        func buffer(_ count: Int) -> UnsafeMutablePointer<Float> {
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count); pointer.initialize(repeating: 0, count: count); return pointer
        }
        inputL = buffer(Self.scratchFrames); inputR = buffer(Self.scratchFrames)
        mixL = buffer(Self.scratchFrames); mixR = buffer(Self.scratchFrames)
        calibrationFrames = Int(rate * 5)
        calibrationIn = buffer(calibrationFrames)
    }
    deinit {
        inputL.deallocate(); inputR.deallocate(); mixL.deallocate(); mixR.deallocate(); calibrationIn.deallocate()
        backingL?.deallocate(); backingR?.deallocate()
    }

    /// Output thread.
    func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames total: Int) {
        let hearing = listening.load(ordering: .relaxed)
        let ratio = Double(bitPattern: inputRatio.load(ordering: .relaxed))
        let stereo = stereoInput.load(ordering: .relaxed)
        let chosen = selected.load(ordering: .relaxed)
        let count = min(Self.tapeCount, max(1, activeTapes.load(ordering: .relaxed)))
        let calibrate = calibrating.load(ordering: .acquiring)
        let backing = backingOn.load(ordering: .acquiring)
        var at = 0
        while at < total {
            let frames = min(Self.scratchFrames, total - at)
            let outL = left + at, outR = right + at
            if hearing || calibrate { ring.pull(left: inputL, right: inputR, count: frames, ratio: ratio, stereo: stereo) }
            outL.update(repeating: 0, count: frames); outR.update(repeating: 0, count: frames)
            if calibrate {
                renderCalibration(outL: outL, outR: outR, frames: frames)
            } else {
                var clickNeeded = clickAlways.load(ordering: .relaxed)
                var playing = backing
                for index in 0..<count {
                    let looper = loopers[index]
                    // Only the chosen tape hears the microphone; the others play what they have.
                    let input = hearing && index == chosen
                    looper.process(input: input ? UnsafePointer(inputL) : nil, inputRight: input ? UnsafePointer(inputR) : nil,
                                   left: mixL, right: mixR, frames: frames)
                    let level = levels[index].value
                    if level > 0 {
                        for i in 0..<frames { outL[i] += mixL[i] * level; outR[i] += mixR[i] * level }
                    }
                    switch looper.audioMode {
                    case .counting, .recording, .overdubbing: clickNeeded = true
                    case .playing: playing = true
                    default: break
                    }
                    if looper.audioMode == .overdubbing { playing = true }
                }
                if backing { mixBacking(outL: outL, outR: outR, frames: frames) } else { backingWasOn = false }
                clock.setLocked(playing)
                clock.advance(left: outL, right: outR, frames: frames, active: clickNeeded)
            }
            if recording.load(ordering: .relaxed) { output.push(left: outL, right: outR, frames: frames) }
            at += frames
        }
    }

    private func mixBacking(outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>, frames: Int) {
        guard let l = backingL, let r = backingR, backingFrames > 0 else { return }
        if !backingWasOn {
            // The song starts again from its top, and the grid follows it.
            backingPosition = 0
            clock.seek(frames: backingOrigin)
            backingWasOn = true
        }
        let level = backingLevel.value
        for i in 0..<frames {
            outL[i] += l[backingPosition] * level; outR[i] += r[backingPosition] * level
            backingPosition += 1
            if backingPosition >= backingFrames { backingPosition = 0; clock.seek(frames: backingOrigin - i - 1) }
        }
    }

    private func renderCalibration(outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>, frames: Int) {
        var written = calibrationWritten.load(ordering: .relaxed)
        for i in 0..<frames {
            guard written < calibrationFrames else { break }
            for time in calibrationTimes where written >= time && written < time + calibrationClick.count {
                let value = calibrationClick[written - time]
                outL[i] += value; outR[i] += value
            }
            calibrationIn[written] = (inputL[i] + inputR[i]) * 0.5
            written += 1
        }
        calibrationWritten.store(written, ordering: .releasing)
    }
}

/// The tape's engine: one per screen.
@MainActor final class TapeEngine {
    nonisolated static let rate = 48_000.0
    private let state: TapeRenderState
    var loopers: [TapeLooper] { state.loopers }
    /// The tape the screen works on.
    var looper: TapeLooper { state.loopers[min(state.loopers.count - 1, max(0, selected))] }
    var clock: TapeClock { state.clock }
    private(set) var selected = 0
    private var engine: AVAudioEngine?
    private(set) var microphone = false
    private(set) var inputChannels = 1
    private(set) var running = false
    /// The round trip the system reports (output + input + buffers), in frames.
    private(set) var reportedLatency = 0
    // Recording the performance to a file.
    private var writer: CAFInt24Writer?
    private(set) var recordingURL: URL?
    private(set) var recordedFrames = 0
    private(set) var hasBacking = false
    /// 79 · The session's interruption and the engine's configuration change (a call, Siri, a route change) stop an AVAudioEngine
    /// without telling its owner; these observers start it again so a tape does not stay silent after one.
    private var restartObservers: [NSObjectProtocol] = []

    init() {
        state = TapeRenderState(rate: Self.rate)
    }

    /// Starts the graph; with `microphone` the input is opened as well (permission must already be granted).
    func start(microphone wanted: Bool) throws {
        stopGraph()
        let session = AVAudioSession.sharedInstance()
        do {
            if wanted {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            } else {
                try session.setCategory(.playback, mode: .default, options: [])
            }
            try? session.setPreferredSampleRate(Self.rate)
            try? session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
        } catch { throw TapeEngineError.output }
        let engine = AVAudioEngine()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2) else { throw TapeEngineError.output }
        let state = self.state
        let source = Self.makeSource(format: format, state: state)
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        var opened = false
        if wanted, session.isInputAvailable {
            let input = engine.inputNode
            let hardware = input.outputFormat(forBus: 0)
            if hardware.sampleRate.isFinite, hardware.sampleRate >= 8_000, hardware.channelCount > 0, hardware.commonFormat == .pcmFormatFloat32 {
                let sink = Self.makeSink(state: state)
                engine.attach(sink)
                engine.connect(input, to: sink, format: hardware)
                state.inputRatio.store((hardware.sampleRate / Self.rate).bitPattern, ordering: .relaxed)
                inputChannels = Int(hardware.channelCount)
                opened = true
            }
        }
        engine.prepare()
        do { try engine.start() } catch {
            engine.stop()
            throw TapeEngineError.output
        }
        state.ring.reset()
        state.listening.store(opened, ordering: .relaxed)
        self.engine = engine
        observeRestarts()
        microphone = opened
        running = true
        let seconds = session.outputLatency + (opened ? session.inputLatency : 0) + session.ioBufferDuration * 2
        reportedLatency = Int((seconds * Self.rate).rounded())
        if wanted && !opened { throw TapeEngineError.input }
    }

    /// The render callbacks are made outside the main actor: they run on the audio threads.
    nonisolated private static func makeSource(format: AVAudioFormat, state: TapeRenderState) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2, let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            state.render(left: left, right: right, frames: Int(frameCount))
            return noErr
        }
    }
    nonisolated private static func makeSink(state: TapeRenderState) -> AVAudioSinkNode {
        AVAudioSinkNode { _, frames, list -> OSStatus in
            state.ring.push(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)), frames: Int(frames))
            return noErr
        }
    }

    // MARK: Tapes

    /// How many tapes play (1…3) and which one hears the microphone.
    func configure(tapes count: Int, selected index: Int, levels: [Double], muted: [Bool]) {
        state.activeTapes.store(min(TapeRenderState.tapeCount, max(1, count)), ordering: .relaxed)
        selected = min(count - 1, max(0, index))
        state.selected.store(selected, ordering: .relaxed)
        for i in 0..<TapeRenderState.tapeCount {
            let level = i < levels.count ? levels[i] : 1
            let off = i < muted.count ? muted[i] : false
            state.levels[i].value = off ? 0 : Float(min(1.5, max(0, level)))
        }
    }

    /// Mutes the input (the tapes keep playing).
    func setListening(_ on: Bool) { state.listening.store(on && microphone, ordering: .relaxed) }
    /// Both channels of a stereo input (a stereo mic or an interface) instead of one folded to the middle.
    func setStereoInput(_ on: Bool) { state.stereoInput.store(on, ordering: .relaxed) }
    /// The round trip every tape writes sound on sound ahead by.
    func setLatency(frames: Int) { for looper in loopers { looper.setLatency(frames: frames) } }
    /// The click: how loud, and whether it plays all the time (not only while recording).
    func setClick(_ level: Double, always: Bool) { clock.setClick(level); state.clickAlways.store(always && level > 0, ordering: .relaxed) }

    // MARK: The song underneath

    /// The song's mix plays under the tapes, looped, and the grid follows its bars. Nil takes it away.
    func setBacking(left: [Float]?, right: [Float]?, originFrames: Int, level: Double) async {
        state.backingOn.store(false, ordering: .releasing)
        // Let the audio thread finish the buffer it may be reading.
        try? await Task.sleep(for: .milliseconds(60))
        state.backingL?.deallocate(); state.backingR?.deallocate()
        state.backingL = nil; state.backingR = nil; state.backingFrames = 0
        hasBacking = false
        guard let left, let right, !left.isEmpty else { return }
        let count = min(left.count, right.count)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: count), r = UnsafeMutablePointer<Float>.allocate(capacity: count)
        left.withUnsafeBufferPointer { l.initialize(from: $0.baseAddress!, count: count) }
        right.withUnsafeBufferPointer { r.initialize(from: $0.baseAddress!, count: count) }
        state.backingL = l; state.backingR = r; state.backingFrames = count; state.backingOrigin = max(0, originFrames)
        state.backingLevel.value = Float(min(1.5, max(0, level)))
        hasBacking = true
    }
    func playBacking(_ on: Bool) { state.backingOn.store(on && hasBacking, ordering: .releasing) }
    var backingPlaying: Bool { state.backingOn.load(ordering: .relaxed) }
    func setBackingLevel(_ level: Double) { state.backingLevel.value = Float(min(1.5, max(0, level))) }

    // MARK: The latency test

    /// Plays clicks and listens for them; returns what the microphone heard (or nil without a microphone).
    func measureLatency(clicks: [Float], times: [Int]) async -> [Float]? {
        guard microphone else { return nil }
        state.calibrationClick = clicks
        state.calibrationTimes = times
        state.calibrationWritten.store(0, ordering: .relaxed)
        state.calibrating.store(true, ordering: .releasing)
        let wanted = min(state.calibrationFrames, (times.last ?? 0) + Int(Self.rate * 0.6))
        let deadline = Date().addingTimeInterval(8)
        while state.calibrationWritten.load(ordering: .acquiring) < wanted, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        state.calibrating.store(false, ordering: .releasing)
        try? await Task.sleep(for: .milliseconds(40))
        let count = min(wanted, state.calibrationWritten.load(ordering: .acquiring))
        return Array(UnsafeBufferPointer(start: state.calibrationIn, count: count))
    }

    // MARK: Recording the performance

    /// Everything that comes out goes into a file until `stopRecording` (up to `minutes`).
    func startRecording(minutes: Double) throws {
        guard writer == nil else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tape-performance-\(UUID().uuidString).caf")
        writer = try CAFInt24Writer(url: url, rate: Int(Self.rate), channels: 2, maximumFrames: Int64(minutes * 60 * Self.rate))
        recordingURL = url
        recordedFrames = 0
        state.output.reset()
        state.recording.store(true, ordering: .releasing)
    }

    /// Moves what the audio thread wrote into the file (the screen calls it 30 times a second).
    func drainRecording() {
        guard let writer else { return }
        do {
            try state.output.drain { l, r, count in
                try writer.append(planar: [l, r], count: count)
                recordedFrames += count
            }
        } catch {
            state.recording.store(false, ordering: .releasing)
        }
    }
    var isRecording: Bool { writer != nil }
    var recordingFull: Bool { guard let writer else { return false }; return Int64(recordedFrames) >= writer.maximumFrames }

    /// Ends the file and hands it over.
    func stopRecording() async -> TakeFileInfo? {
        guard let writer else { return nil }
        state.recording.store(false, ordering: .releasing)
        try? await Task.sleep(for: .milliseconds(60))
        drainRecording()
        self.writer = nil
        return try? writer.finish()
    }

    // MARK: Lifecycle

    private func observeRestarts() {
        removeRestartObservers()
        let center = NotificationCenter.default
        restartObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                if type == AVAudioSession.InterruptionType.ended.rawValue { self?.restartIfStopped() }
            }
        })
        restartObservers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartIfStopped() }
        })
    }

    private func removeRestartObservers() {
        for token in restartObservers { NotificationCenter.default.removeObserver(token) }
        restartObservers = []
    }

    /// 84 · The app was left with nothing sounding on the tape: the graph pauses, so the phone can sleep.
    func rest() {
        guard running, let engine, engine.isRunning else { return }
        engine.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    /// 84 · The app is back.
    func wake() { restartIfStopped() }

    /// The graph was stopped by the system while the tape screen is open: wake the session and start it again.
    private func restartIfStopped() {
        guard running, let engine, !engine.isRunning else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        engine.prepare()
        try? engine.start()
    }

    private func stopGraph() {
        removeRestartObservers()
        state.listening.store(false, ordering: .relaxed)
        state.backingOn.store(false, ordering: .relaxed)
        state.calibrating.store(false, ordering: .relaxed)
        engine?.stop()
        engine = nil
        running = false
        microphone = false
    }

    /// The screen closed: the tapes stop, the session plays again (the studio's graph wakes up).
    func shutdown(restoring audio: AudioController) {
        stopGraph()
        if let writer { state.recording.store(false, ordering: .relaxed); _ = try? writer.finish(); self.writer = nil }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        try? audio.prepare()
    }
}
