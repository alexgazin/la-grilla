import AVFoundation
import Foundation
import MusicDomain
import Synchronization

// MARK: - 71 · «Лента»: the tape's own audio graph
//
// The microphone goes through a sink node into a lock-free ring; the source node pulls it (resampled to the tape's
// 48 kHz when the route runs at another rate), runs the four heads and plays the result. The studio's transport is
// stopped while the tape screen is open; closing it puts the session back to playback and wakes the studio's graph.

/// Mono samples from the input callback to the output callback (single producer, single consumer).
final class TapeInputRing: @unchecked Sendable {
    static let size = 1 << 15
    private let buffer: UnsafeMutablePointer<Float>
    private let write = Atomic<Int>(0)
    private let read = Atomic<Int>(0)
    private var fraction = 0.0
    private var last: Float = 0

    init() { buffer = .allocate(capacity: Self.size); buffer.initialize(repeating: 0, count: Self.size) }
    deinit { buffer.deallocate() }

    /// Input thread: folds `channels` planar channels to mono.
    func push(_ list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        guard frames > 0, let first = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
        let channels = list.count
        let start = write.load(ordering: .relaxed)
        for i in 0..<frames {
            var value = first[i]
            if channels > 1 {
                for c in 1..<channels { if let data = list[c].mData?.assumingMemoryBound(to: Float.self) { value += data[i] } }
                value /= Float(channels)
            }
            buffer[(start + i) & (Self.size - 1)] = value
        }
        write.store(start + frames, ordering: .releasing)
    }

    /// Output thread: `count` samples at `ratio` input frames per output frame (zeros while the input catches up).
    func pull(into out: UnsafeMutablePointer<Float>, count: Int, ratio: Double) {
        var position = read.load(ordering: .relaxed)
        let available = write.load(ordering: .acquiring)
        // Keep the delay small: when the input ran far ahead (a hiccup), jump to its last few milliseconds.
        if available - position > 4_096 { position = available - 1_024; fraction = 0 }
        for i in 0..<count {
            if position + 1 >= available { out[i] = last * 0.98; last = out[i]; continue }
            let a = buffer[position & (Self.size - 1)], b = buffer[(position + 1) & (Self.size - 1)]
            let value = a + (b - a) * Float(fraction)
            out[i] = value; last = value
            fraction += ratio
            let whole = Int(fraction)
            position += whole; fraction -= Double(whole)
        }
        read.store(position, ordering: .releasing)
    }

    func reset() { read.store(write.load(ordering: .acquiring), ordering: .releasing); fraction = 0; last = 0 }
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

/// What both audio callbacks share: the looper, the input ring, a scratch buffer and two switches.
final class TapeRenderState: @unchecked Sendable {
    static let scratchFrames = 8_192
    let looper: TapeLooper
    let ring = TapeInputRing()
    let scratch: UnsafeMutablePointer<Float>
    let listening = Atomic<Bool>(false)
    let inputRatio = Atomic<UInt64>(1.0.bitPattern)

    init(looper: TapeLooper) {
        self.looper = looper
        scratch = .allocate(capacity: Self.scratchFrames); scratch.initialize(repeating: 0, count: Self.scratchFrames)
    }
    deinit { scratch.deallocate() }

    /// Output thread.
    func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames total: Int) {
        let hearing = listening.load(ordering: .relaxed)
        let ratio = Double(bitPattern: inputRatio.load(ordering: .relaxed))
        var at = 0
        while at < total {
            let count = min(Self.scratchFrames, total - at)
            if hearing { ring.pull(into: scratch, count: count, ratio: ratio) }
            looper.process(input: hearing ? UnsafePointer(scratch) : nil, left: left + at, right: right + at, frames: count)
            at += count
        }
    }
}

/// The tape's engine: one per screen.
@MainActor final class TapeEngine {
    nonisolated static let rate = 48_000.0
    let looper = TapeLooper(rate: TapeEngine.rate, maximumSeconds: 45)
    private let state: TapeRenderState
    private var engine: AVAudioEngine?
    private(set) var microphone = false
    private(set) var running = false

    init() { state = TapeRenderState(looper: looper) }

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
        microphone = opened
        running = true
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

    /// Mutes the input (the tape keeps playing).
    func setListening(_ on: Bool) { state.listening.store(on && microphone, ordering: .relaxed) }

    private func stopGraph() {
        state.listening.store(false, ordering: .relaxed)
        engine?.stop()
        engine = nil
        running = false
        microphone = false
    }

    /// The screen closed: the tape stops, the session plays again (the studio's graph wakes up).
    func shutdown(restoring audio: AudioController) {
        stopGraph()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        try? audio.prepare()
    }
}
