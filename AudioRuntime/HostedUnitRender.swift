import AVFoundation
import AudioToolbox
import AudioDSP
import Darwin
import MusicDomain

// MARK: - 61 · The real-time half of a hosted AUv3 instrument (BUILD61_ARCHITECT §A3.3; group U owns this file)
//
// The kernel (group A's `GrillaHosted.h`) calls `HostedUnitTrampoline.function` once per 128-frame sub-block for every
// attached slot, on the render thread, with that sub-block's MIDI events and the transport. The trampoline:
//   1. schedules each event at `AUEventSampleTimeImmediate + frame` (the scheme the 54 bounce uses);
//   2. calls the unit's `renderBlock` with `mSampleTime` = the transport's sample time, into buffers allocated here
//      once (2 × 4,096 frames);
//   3. copies the output out (non-finite samples become 0); on any error it writes silence and returns 0.
// It never allocates, locks, logs or touches Swift objects' reference counts: the context is reached through
// `Unmanaged._withUnsafeGuaranteedRef`, its blocks are captured before the slot attaches, and the call meter is plain
// memory written by the render thread only. The time of every call goes into a histogram (the in-app call check,
// `HostedSlotHealth`).
//
// The engine-level mix (fallback F1, manager decision D5) uses the same function in `.forward` mode: the kernel still
// sequences the track, the events go to a unit the AVAudioEngine renders on the main mixer, and the slot outputs
// silence.
//
// This file is also compiled by `Tools/AUHostCheck` (macOS CI), which drives Apple's DLS synth and AUSampler through
// exactly this code, through the kernel when its slots are available. Keep it free of app types (MusicDomain only).

enum HostedUnitError: Error, Equatable {
    /// The unit offers no stereo or mono float output at the session rate.
    case format
    /// `allocateRenderResources` failed.
    case resources(Int)
}

/// The call meter of one slot: written by the render thread only, read (approximately, aligned 64-bit words) by the
/// control thread a few times a second.
final class HostedCallMeter: @unchecked Sendable {
    struct Snapshot: Equatable, Sendable {
        var calls: UInt64 = 0, failures: UInt64 = 0, consecutiveFailures: UInt64 = 0, slowCalls: UInt64 = 0
        var worstMicroseconds: Double = 0
        var lastStatus: Int32 = 0
        var histogram: [UInt64] = []
    }
    private enum Word { static let calls = 0, failures = 1, consecutive = 2, slow = 3, worst = 4, status = 5, histogram = 6 }
    static let buckets = HostedSlotHealth.buckets
    private let words: UnsafeMutablePointer<UInt64>
    private let ticksPerMicrosecond: Double
    private let slowTicks: UInt64

    /// `slowMicroseconds`: a call slower than this counts as slow (half a sub-block).
    init(slowMicroseconds: Double) {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        ticksPerMicrosecond = 1_000 * Double(timebase.denom) / Double(max(1, timebase.numer))
        slowTicks = UInt64(max(1, slowMicroseconds * ticksPerMicrosecond))
        words = .allocate(capacity: Word.histogram + Self.buckets)
        words.initialize(repeating: 0, count: Word.histogram + Self.buckets)
    }
    deinit { words.deallocate() }

    /// Render thread.
    @inline(__always) func record(ticks: UInt64, ok: Bool, status: Int32) {
        words[Word.calls] &+= 1
        if ok { words[Word.consecutive] = 0; words[Word.status] = 0 }
        else { words[Word.failures] &+= 1; words[Word.consecutive] &+= 1; words[Word.status] = UInt64(UInt32(bitPattern: status)) }
        if ticks > words[Word.worst] { words[Word.worst] = ticks }
        if ticks > slowTicks { words[Word.slow] &+= 1 }
        let microseconds = Double(ticks) / ticksPerMicrosecond
        let bucket = microseconds >= Double(Self.buckets - 1) * HostedSlotHealth.bucketMicroseconds ? Self.buckets - 1 : Int(microseconds / HostedSlotHealth.bucketMicroseconds)
        words[Word.histogram + max(0, bucket)] &+= 1
    }

    /// Control thread.
    func snapshot() -> Snapshot {
        var result = Snapshot()
        result.calls = words[Word.calls]; result.failures = words[Word.failures]; result.consecutiveFailures = words[Word.consecutive]
        result.slowCalls = words[Word.slow]; result.worstMicroseconds = Double(words[Word.worst]) / ticksPerMicrosecond
        result.lastStatus = Int32(bitPattern: UInt32(truncatingIfNeeded: words[Word.status]))
        result.histogram = (0..<Self.buckets).map { words[Word.histogram + $0] }
        return result
    }
}

/// The transport the unit's musical-context and transport-state blocks read during its render (the render thread
/// writes it just before calling `renderBlock`, on the same thread).
final class HostedTransportBox: @unchecked Sendable {
    let transport: UnsafeMutablePointer<LGHostedTransport>
    let beatsPerBar: Double
    let sampleRate: Double

    init(beatsPerBar: Int, sampleRate: Double) {
        transport = .allocate(capacity: 1)
        transport.initialize(to: LGHostedTransport(bpm: 120, beat: 0, loopStartBeat: 0, loopEndBeat: 0, sampleTime: 0, playing: 0, looping: 0, changed: 0))
        self.beatsPerBar = Double(max(1, min(16, beatsPerBar)))
        self.sampleRate = sampleRate
    }
    deinit { transport.deallocate() }

    func musicalContext(_ tempo: UnsafeMutablePointer<Double>?, _ numerator: UnsafeMutablePointer<Double>?, _ denominator: UnsafeMutablePointer<Int>?,
                        _ beat: UnsafeMutablePointer<Double>?, _ offset: UnsafeMutablePointer<Int>?, _ downbeat: UnsafeMutablePointer<Double>?) -> Bool {
        let now = transport.pointee
        let bpm = now.bpm.isFinite && now.bpm > 0 ? now.bpm : 120
        let position = now.beat.isFinite ? now.beat : 0
        tempo?.pointee = bpm
        numerator?.pointee = beatsPerBar
        denominator?.pointee = 4
        beat?.pointee = position
        let samplesPerBeat = sampleRate * 60 / bpm
        let fraction = position - position.rounded(.down)
        offset?.pointee = fraction == 0 ? 0 : Int(((1 - fraction) * samplesPerBeat).rounded())
        downbeat?.pointee = (position / beatsPerBar).rounded(.down) * beatsPerBar
        return true
    }

    func transportState(_ flags: UnsafeMutablePointer<AUHostTransportStateFlags>?, _ position: UnsafeMutablePointer<Double>?,
                        _ cycleStart: UnsafeMutablePointer<Double>?, _ cycleEnd: UnsafeMutablePointer<Double>?) -> Bool {
        let now = transport.pointee
        var state: AUHostTransportStateFlags = []
        if now.changed != 0 { state.insert(.changed) }
        if now.playing != 0 { state.insert(.moving) }
        if now.looping != 0 { state.insert(.cycling) }
        flags?.pointee = state
        position?.pointee = Double(now.sampleTime)
        cycleStart?.pointee = now.loopStartBeat
        cycleEnd?.pointee = now.loopEndBeat
        return true
    }
}

/// Everything the render thread needs for one unit, allocated on the control thread before the slot attaches.
final class HostedUnitContext: @unchecked Sendable {
    static let maximumFrames = 4_096
    static let maximumEvents = Int(LG_HOSTED_EVENTS)
    enum Mode: Equatable, Sendable {
        /// The kernel path: the unit renders inside the slot.
        case render
        /// Fallback F1: events go to a unit the engine renders; the slot is silent.
        case forward
    }
    let mode: Mode
    let channels: Int
    let sampleRate: Double
    let musical: HostedTransportBox
    let meter: HostedCallMeter
    private let renderBlock: AURenderBlock?
    private let schedule: AUScheduleMIDIEventBlock?
    private let list: UnsafeMutableAudioBufferListPointer
    private let storage: UnsafeMutablePointer<Float>
    private let stamp: UnsafeMutablePointer<AudioTimeStamp>
    private let flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>
    private let bytes: UnsafeMutablePointer<UInt8>
    /// F1: where the current I/O cycle started (sub-blocks rendered since a gap in host time), and the gap.
    private var cycleBlocks: Int64 = 0
    private var lastCall: UInt64 = 0
    private let cycleGapTicks: UInt64

    init(renderBlock: AURenderBlock?, schedule: AUScheduleMIDIEventBlock?, channels: Int, sampleRate: Double, musical: HostedTransportBox, mode: Mode = .render) {
        self.mode = mode
        self.renderBlock = renderBlock
        self.schedule = schedule
        self.channels = max(1, min(2, channels))
        self.sampleRate = sampleRate
        self.musical = musical
        // A call slower than half a sub-block is slow (§A3.5 overload).
        let subBlock = Double(LG_HOSTED_SUBBLOCK) / max(8_000, sampleRate) * 1_000_000
        meter = HostedCallMeter(slowMicroseconds: subBlock / 2)
        list = AudioBufferList.allocate(maximumBuffers: self.channels)
        storage = .allocate(capacity: self.channels * Self.maximumFrames)
        storage.initialize(repeating: 0, count: self.channels * Self.maximumFrames)
        stamp = .allocate(capacity: 1); stamp.initialize(to: AudioTimeStamp())
        flags = .allocate(capacity: 1); flags.initialize(to: [])
        bytes = .allocate(capacity: 3 * Self.maximumEvents); bytes.initialize(repeating: 0, count: 3 * Self.maximumEvents)
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        cycleGapTicks = UInt64(1_000_000 * Double(timebase.denom) / Double(max(1, timebase.numer)))   // 1 ms
        for channel in 0..<self.channels {
            list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(Self.maximumFrames * 4), mData: UnsafeMutableRawPointer(storage + channel * Self.maximumFrames))
        }
    }

    deinit {
        free(list.unsafeMutablePointer)
        storage.deallocate(); stamp.deallocate(); flags.deallocate(); bytes.deallocate()
    }

    /// Bytes of a channel message (system messages are not sent to instruments here).
    @inline(__always) static func length(_ status: UInt8) -> Int {
        switch status & 0xF0 {
        case 0x80, 0x90, 0xA0, 0xB0, 0xE0: return 3
        case 0xC0, 0xD0: return 2
        default: return 0
        }
    }

    /// Render thread: one sub-block. Returns 1, or 0 after writing silence.
    func perform(_ transport: UnsafePointer<LGHostedTransport>, _ events: UnsafePointer<LGHostedEvent>?, _ count: Int32,
                 _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ frames: Int32) -> Int32 {
        let started = mach_absolute_time()
        let total = Int(max(0, frames))
        guard total > 0, total <= Self.maximumFrames else {
            left.update(repeating: 0, count: total); right.update(repeating: 0, count: total)
            meter.record(ticks: mach_absolute_time() &- started, ok: false, status: -50)
            return 0
        }
        musical.transport.pointee = transport.pointee
        // F1: the offset of this sub-block inside the engine's I/O cycle (calls inside one cycle come microseconds apart).
        if mode == .forward {
            cycleBlocks = started &- lastCall > cycleGapTicks ? 0 : cycleBlocks + 1
            lastCall = started
        }
        if let schedule, let events, count > 0 {
            let lead = mode == .forward ? cycleBlocks * Int64(total) + Int64(LG_HOSTED_SUBBLOCK) : 0
            for index in 0..<min(Int(count), Self.maximumEvents) {
                let event = events[index]
                let length = Self.length(event.status)
                guard length > 0 else { continue }
                let slot = bytes + index * 3
                slot[0] = event.status; slot[1] = event.data1; slot[2] = event.data2
                let frame = Int64(max(0, min(Int32(total - 1), event.frame)))
                schedule(AUEventSampleTimeImmediate + AUEventSampleTime(frame + lead), event.cable, length, UnsafePointer(slot))
            }
        }
        guard mode == .render, let renderBlock else {
            left.update(repeating: 0, count: total); right.update(repeating: 0, count: total)
            meter.record(ticks: mach_absolute_time() &- started, ok: mode == .forward, status: mode == .forward ? 0 : -50)
            return mode == .forward ? 1 : 0
        }
        let bytesPerChannel = UInt32(total * MemoryLayout<Float>.size)
        for channel in 0..<channels {
            list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytesPerChannel, mData: UnsafeMutableRawPointer(storage + channel * Self.maximumFrames))
        }
        stamp.pointee = AudioTimeStamp()
        stamp.pointee.mSampleTime = Float64(transport.pointee.sampleTime)
        stamp.pointee.mHostTime = started
        stamp.pointee.mFlags = [.sampleTimeValid, .hostTimeValid]
        flags.pointee = []
        let status = renderBlock(flags, UnsafePointer(stamp), AUAudioFrameCount(total), 0, list.unsafeMutablePointer, nil)
        guard status == noErr, let first = list[0].mData else {
            left.update(repeating: 0, count: total); right.update(repeating: 0, count: total)
            meter.record(ticks: mach_absolute_time() &- started, ok: false, status: status == noErr ? -50 : status)
            return 0
        }
        let l = first.assumingMemoryBound(to: Float.self)
        let r = channels > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? l) : l
        for index in 0..<total {
            let a = l[index], b = r[index]
            left[index] = a.isFinite ? max(-8, min(8, a)) : 0
            right[index] = b.isFinite ? max(-8, min(8, b)) : 0
        }
        meter.record(ticks: mach_absolute_time() &- started, ok: true, status: 0)
        return 1
    }
}

/// The C function the kernel calls (`LGHostedRender`). The context is a retained `HostedUnitContext`.
enum HostedUnitTrampoline {
    static var function: LGHostedRender {
        return { context, _, transport, events, count, left, right, frames in
            guard let context, let transport, let left, let right else { return 0 }
            return Unmanaged<HostedUnitContext>.fromOpaque(UnsafeRawPointer(context))._withUnsafeGuaranteedRef { unit in
                unit.perform(transport, events, count, left, right, frames)
            }
        }
    }
}

/// Prepares a unit for slot rendering on the control thread: stereo (or mono) float output at the session rate,
/// 4,096 frames at most, the host's musical context and transport, render resources, then the context.
enum HostedUnitSetup {
    struct Prepared {
        let context: HostedUnitContext
        /// The unit's latency and tail in frames, clamped to what the kernel takes (0…LG_HOSTED_MAX_LATENCY).
        let latencyFrames: Int32
        let tailFrames: Int32
    }

    static func frames(_ seconds: TimeInterval, sampleRate: Double) -> Int32 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int32(min(Double(LG_HOSTED_MAX_LATENCY), (seconds * sampleRate).rounded()))
    }

    /// The host's musical context and transport state for the unit (set before its render resources are allocated).
    static func installMusicalContext(_ unit: AUAudioUnit, sampleRate: Double, beatsPerBar: Int) -> HostedTransportBox {
        let musical = HostedTransportBox(beatsPerBar: beatsPerBar, sampleRate: sampleRate)
        unit.musicalContextBlock = { tempo, numerator, denominator, beat, offset, downbeat in
            musical.musicalContext(tempo, numerator, denominator, beat, offset, downbeat)
        }
        unit.transportStateBlock = { flags, position, start, end in musical.transportState(flags, position, start, end) }
        return musical
    }

    /// Output format, musical context and frames (the unit must not be in an engine).
    static func configure(_ unit: AUAudioUnit, sampleRate: Double, beatsPerBar: Int, offline: Bool) throws -> (channels: Int, musical: HostedTransportBox) {
        var channels = 0
        if unit.outputBusses.count > 0 {
            let bus = unit.outputBusses[0]
            if let stereo = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2), (try? bus.setFormat(stereo)) != nil { channels = 2 }
            else if let mono = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1), (try? bus.setFormat(mono)) != nil { channels = 1 }
        }
        guard channels > 0 else { throw HostedUnitError.format }
        unit.maximumFramesToRender = AUAudioFrameCount(HostedUnitContext.maximumFrames)
        unit.isRenderingOffline = offline
        return (channels, installMusicalContext(unit, sampleRate: sampleRate, beatsPerBar: beatsPerBar))
    }

    /// The kernel path: the unit renders inside the slot.
    static func prepare(_ unit: AUAudioUnit, sampleRate: Double, beatsPerBar: Int = 4, offline: Bool) throws -> Prepared {
        let (channels, musical) = try configure(unit, sampleRate: sampleRate, beatsPerBar: beatsPerBar, offline: offline)
        if !unit.renderResourcesAllocated {
            do { try unit.allocateRenderResources() } catch { throw HostedUnitError.resources((error as NSError).code) }
        }
        let context = HostedUnitContext(renderBlock: unit.renderBlock, schedule: unit.scheduleMIDIEventBlock, channels: channels,
                                        sampleRate: sampleRate, musical: musical)
        return Prepared(context: context, latencyFrames: frames(unit.latency, sampleRate: sampleRate), tailFrames: frames(unit.tailTime, sampleRate: sampleRate))
    }

    /// Fallback F1: the engine renders the unit (`musical` was installed before it joined the engine, which then
    /// allocated its render resources); the slot forwards the kernel's events to it.
    static func forwarding(_ unit: AUAudioUnit, musical: HostedTransportBox) -> Prepared {
        let context = HostedUnitContext(renderBlock: nil, schedule: unit.scheduleMIDIEventBlock, channels: 2, sampleRate: musical.sampleRate,
                                        musical: musical, mode: .forward)
        return Prepared(context: context, latencyFrames: frames(unit.latency, sampleRate: musical.sampleRate), tailFrames: frames(unit.tailTime, sampleRate: musical.sampleRate))
    }
}

/// One context attached to one kernel slot (control thread). The context stays retained for the render thread until
/// `lg_hosted_released` says the kernel let go of it (or the kernel renders no more), then `release()` frees it.
final class HostedSlotAttachment: @unchecked Sendable {
    let kernel: OpaquePointer
    let slot: Int32
    let context: HostedUnitContext
    private var opaque: UnsafeMutableRawPointer?
    private(set) var detached = false

    /// Nil when the kernel refuses the slot (step 0's stub always does: no live plug-ins until group A's slots land).
    init?(kernel: OpaquePointer, slot: Int, identity: UInt64, latencyFrames: Int32, tailFrames: Int32, context: HostedUnitContext) {
        let retained = Unmanaged.passRetained(context).toOpaque()
        guard (0..<Int(LG_HOSTED_SLOTS)).contains(slot),
              lg_hosted_attach(kernel, Int32(slot), identity, latencyFrames, tailFrames, HostedUnitTrampoline.function, retained) == 1 else {
            Unmanaged<HostedUnitContext>.fromOpaque(retained).release()
            return nil
        }
        self.kernel = kernel; self.slot = Int32(slot); self.context = context; opaque = retained
    }

    /// Phase one: the kernel sends all-notes-off and lets go of the context at its next block.
    func detach() {
        guard !detached else { return }
        detached = true
        _ = lg_hosted_detach(kernel, slot)
    }

    /// True once the render thread no longer uses the context.
    var released: Bool { detached && lg_hosted_released(kernel, slot) == 1 }

    /// Phase two: frees the context (only after `released`, or when the kernel renders no more).
    func release() {
        guard let opaque else { return }
        self.opaque = nil
        Unmanaged<HostedUnitContext>.fromOpaque(opaque).release()
    }
    // No release in deinit: a context the kernel may still read is leaked rather than freed under it.
}
