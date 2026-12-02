import AVFoundation
import AudioDSP
import Darwin
import Foundation
import MusicDomain

// MARK: - 60 · Live input through an AVAudioSinkNode (architect A1.4; group A)
//
// The 1,024-frame tap is gone: an `AVAudioSinkNode` on `engine.inputNode` receives every I/O buffer
// on the real-time input thread. Its block does bounded work only — it gathers the channel pointers
// into a preallocated array, pushes them to the record ring (`lg_input_push`, atomics and a bounded
// copy) and, while monitoring, to the kernel's monitor ring (`lg_monitor_push`, group K; a stub
// until then), so the armed lane's chain and live tune run inside the render callback. No
// allocation, locks, logging, Swift tasks or file I/O. The ring is drained by the microphone's
// worker (`LiveMicrophone`), which writes the take (`TakeSink`).
//
// Stereo: a track recording in stereo gets 2 channels only when the route gives 2 (a USB interface,
// or the built-in microphone's stereo polar pattern); otherwise it records mono, without a switch
// (manager decision). Monitoring runs only on wired or USB headphones: the speaker would feed back
// and Bluetooth lags 150–250 ms (the `VoiceLiveAvailability` rules of 59).

/// What the input block writes to. Kept alive by the block itself, so the ring outlives every call.
final class InputSinkTargets: @unchecked Sendable {
    static let maximumChannels = 32
    let ring: InputRingHandle
    /// The live kernel while monitoring (its monitor ring), else nil.
    let kernel: KernelHandle?
    /// One pointer per input channel, filled in place on every call.
    let pointers: UnsafeMutablePointer<UnsafePointer<Float>?>

    init(ring: InputRingHandle, kernel: KernelHandle?) {
        self.ring = ring; self.kernel = kernel
        pointers = .allocate(capacity: Self.maximumChannels)
        pointers.initialize(repeating: nil, count: Self.maximumChannels)
    }
    deinit { pointers.deinitialize(count: Self.maximumChannels); pointers.deallocate() }
}

enum MonitorInput {
    /// The sink node of one recording. Built outside the main actor: the block runs on the I/O thread.
    nonisolated static func makeSink(_ targets: InputSinkTargets) -> AVAudioSinkNode {
        AVAudioSinkNode { @Sendable [targets] stamp, frames, list in
            let host = stamp.pointee.mFlags.contains(.hostTimeValid) ? stamp.pointee.mHostTime : mach_absolute_time()
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
            let count = min(buffers.count, InputSinkTargets.maximumChannels)
            guard count > 0, frames > 0 else { return noErr }
            for index in 0..<count {
                targets.pointers[index] = buffers[index].mData.map { data in UnsafePointer(data.assumingMemoryBound(to: Float.self)) }
            }
            let interleaved = count == 1 && buffers[0].mNumberChannels > 1
            // A mono ring mixes every input channel down (as the 54 tap did); a stereo ring takes the first two.
            let channels = interleaved ? buffers[0].mNumberChannels : UInt32(targets.ring.channels == 2 ? min(count, 2) : count)
            _ = lg_input_push(targets.ring.pointer, UnsafeRawPointer(targets.pointers), channels, frames, interleaved ? 1 : 0, host)
            if let kernel = targets.kernel, !interleaved {
                _ = lg_monitor_push(kernel.pointer, UnsafePointer(targets.pointers), UInt32(min(count, 2)), frames, host)
            }
            // 60 · G (Voice 2.0): the microphone fan-out for listening joins here (step 0b hook).
            return noErr
        }
    }

    /// Attaches the sink to the input node. A running graph is paused first: only connections to a
    /// mixer may change while AVAudioEngine runs. The caller resumes it (`resumeOutputAfterInputChange`).
    @MainActor static func attach(_ sink: AVAudioSinkNode, to engine: AVAudioEngine, format: AVAudioFormat) {
        if engine.isRunning { engine.pause() }
        engine.attach(sink)
        engine.connect(engine.inputNode, to: sink, format: format)
    }

    /// Detaches the sink (the graph is paused first; the microphone's cleanup restores playback).
    @MainActor static func detach(_ sink: AVAudioSinkNode, from engine: AVAudioEngine) {
        guard sink.engine === engine else { return }
        if engine.isRunning { engine.pause() }
        engine.disconnectNodeInput(sink)
        engine.detach(sink)
    }

    // MARK: Route

    enum Listening: Equatable { case headphones, bluetooth, speaker }

    /// Where the musician hears the song: `--route-fixture=<wired|usb-stereo|bluetooth|speaker>` under
    /// UI tests, else the current output route.
    @MainActor static func listening(_ audio: AudioController) -> Listening {
        let kind: AudioRouteKind
        switch Build60Launch.current.routeFixture {
        case "bluetooth": kind = .bluetooth
        case "wired": kind = .wired
        case "usb-stereo": kind = .usb
        case "speaker": kind = .speaker
        default: kind = AudioRouteAdvice.kind(portTypes: audio.outputPortTypes)
        }
        switch kind {
        case .wired, .usb: return .headphones
        case .bluetooth, .airPlay: return .bluetooth
        case .speaker, .other: return .speaker
        }
    }

    /// Whether the input can record two channels (a 2-input interface or a stereo built-in mic).
    @MainActor static func stereoInputAvailable() -> Bool {
        if let fixture = Build60Launch.current.routeFixture { return fixture == "usb-stereo" }
        let session = AVAudioSession.sharedInstance()
        if session.currentRoute.inputs.contains(where: { ($0.channels?.count ?? 0) >= 2 }) || session.maximumInputNumberOfChannels >= 2 { return true }
        return (session.availableInputs ?? []).contains { port in
            (port.channels?.count ?? 0) >= 2 || (port.dataSources ?? []).contains { source in source.supportedPolarPatterns?.contains(.stereo) == true }
        }
    }

    /// Asks the built-in microphone for its stereo polar pattern (while the recording category is
    /// active). False when the route has no such source; the take then records mono.
    @MainActor static func preferStereoBuiltInMicrophone() -> Bool {
        let session = AVAudioSession.sharedInstance()
        guard let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }),
              let source = builtIn.dataSources?.first(where: { $0.supportedPolarPatterns?.contains(.stereo) == true }) else { return false }
        do {
            try source.setPreferredPolarPattern(.stereo)
            try builtIn.setPreferredDataSource(source)
            try session.setPreferredInput(builtIn)
            try session.setPreferredInputOrientation(.portrait)
            return true
        } catch { return false }
    }
}

/// 60 · The monitor route of one recording (`LGMonitorRoute`): the armed lane hears the input through
/// its chain; a punch crossfades the lane's playback to the input between `punchIn` and `punchOut`.
struct MonitorPlan: Equatable, Sendable {
    var lane: Int
    /// Whether the musician hears the input at all (wired headphones and "Hear yourself" on).
    var enabled: Bool
    var punchIn: Int?
    var punchOut: Int?
    /// The lane's own playback stays audible (punch-in, loop takes over an earlier pass).
    var hearLane: Bool

    var kernelRoute: LGMonitorRoute {
        LGMonitorRoute(lane: Int32(lane), enabled: enabled ? 1 : 0, gainDB: 0, punchIn: Int32(punchIn ?? -1), punchOut: Int32(punchOut ?? -1),
                       crossfadeMs: Float(TakeGroup.defaultCrossfadeMs), hearLane: hearLane ? 1 : 0)
    }
}
