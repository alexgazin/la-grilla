import AVFoundation
import AudioToolbox
import AudioDSP
import Darwin
import Foundation
import MusicDomain

// MARK: - 61 · AUHostCheck (group U; BUILD61_ARCHITECT §A3.6, §A3.7, §B4; BUILD61 §3 D10)
//
// The device gate is replaced by CI plus in-app self-measurement. This check runs on the macOS runner and drives
// Apple's built-in instruments (DLSMusicDevice `aumu/dls /appl` and AUSampler `aumu/samp/appl`) through the app's own
// hosted-instrument render function (`Shared/HostedUnitRender.swift`, copied from AudioRuntime by run.sh):
//
//  A. directly, sub-block by sub-block as the kernel calls it: the unit sounds, two instances render the same phrase
//     identically (deterministic units), the call time stays low (p99 per 128-frame call), and nothing is lost;
//  B. through the kernel's hosted slots (`lg_hosted_attach`): live-style 256-frame blocks against offline 4,096-frame
//     blocks within ±0.5 dB envelope (design test 7; they should be bit-equal), the compensation D = 128 + latency, and
//     the export path (`OfflineRenderer.render(…, hosted:)`, `RenderReceipt.plugins`) against the kernel path;
//  C. the failure path (a render block that fails: silence and a counted failure) and no heap allocation in 20,000
//     calls of the render function.
//
// Until group A's slots land the kernel refuses to attach (the step-0 stub): part B is skipped with a notice, or fails
// with `--require-kernel` (the CI job passes it once the kernel is merged).

struct Report {
    var failures: [String] = []
    mutating func check(_ ok: Bool, _ message: String) {
        print((ok ? "  PASS " : "  FAIL ") + message)
        if !ok { failures.append(message) }
    }
    func note(_ message: String) { print("  NOTE " + message) }
}

struct Instrument: Sendable {
    let reference: PluginReference
    var title: String { reference.title }
    var description: AudioComponentDescription {
        AudioComponentDescription(componentType: reference.type, componentSubType: reference.subtype, componentManufacturer: reference.manufacturer,
                                  componentFlags: 0, componentFlagsMask: 0)
    }
    func make() throws -> AUAudioUnit { try AUAudioUnit(componentDescription: description, options: []) }

    static func apple(_ subtype: String, _ name: String) -> Instrument {
        Instrument(reference: PluginReference(kind: .instrument, type: PluginReference.fourCC("aumu"), subtype: PluginReference.fourCC(subtype),
                                              manufacturer: PluginReference.fourCC("appl"), name: name, maker: "Apple"))
    }
    static let all = [apple("dls ", "DLSMusicDevice"), apple("samp", "AUSampler")]
}

/// The phrase of part A: an arpeggio of eight notes and a closing chord, in absolute frames at 48 kHz.
enum Phrase {
    struct Note: Sendable { let on: Int, off: Int; let pitch: UInt8 }
    static let notes: [Note] = [60, 64, 67, 72, 76, 72, 67, 64].enumerated().map { index, pitch in
        Note(on: 2_400 + index * 9_000 + index % 3 * 37, off: 2_400 + index * 9_000 + 7_500, pitch: UInt8(pitch))
    } + [48, 55, 64].map { pitch in Note(on: 76_843, off: 100_000, pitch: UInt8(pitch)) }
    /// 938 sub-blocks (about 2.5 s).
    static let frames = 938 * Int(LG_HOSTED_SUBBLOCK)

    /// The events of the sub-block that starts at `start`, frames relative to it (offs before ons at one frame).
    static func fill(_ events: inout [LGHostedEvent], from start: Int, frames: Int) -> Int {
        var count = 0
        for note in notes where note.off >= start && note.off < start + frames && count < events.count {
            events[count] = LGHostedEvent(frame: Int32(note.off - start), status: 0x80, data1: note.pitch, data2: 0, cable: 0); count += 1
        }
        for note in notes where note.on >= start && note.on < start + frames && count < events.count {
            events[count] = LGHostedEvent(frame: Int32(note.on - start), status: 0x90, data1: note.pitch, data2: 100, cable: 0); count += 1
        }
        return count
    }
}

/// The export side of part B: the instrument as the song's plug-in, attached through the same render function.
final class CheckRenderer: HostedInstrumentRendering, @unchecked Sendable {
    let instrument: Instrument
    private var unit: AUAudioUnit?
    private var attachment: HostedSlotAttachment?
    private(set) var latencyFrames: Int32 = 0
    private(set) var refused = false
    init(_ instrument: Instrument) { self.instrument = instrument }

    func attach(_ project: Project, kernel: OpaquePointer, sampleRate: Double) async throws -> [String] {
        guard let track = project.tracks.first(where: { $0.instrumentPlugin != nil }) else { return [] }
        let made = try instrument.make()
        let prepared = try HostedUnitSetup.prepare(made, sampleRate: sampleRate, offline: true)
        guard let slot = HostedSlotAttachment(kernel: kernel, slot: 0, identity: PluginInstrumentEditing.kernelIdentity(of: track.id),
                                              latencyFrames: prepared.latencyFrames, tailFrames: prepared.tailFrames, context: prepared.context) else {
            refused = true
            made.deallocateRenderResources()
            return []
        }
        unit = made; attachment = slot; latencyFrames = prepared.latencyFrames
        return [instrument.title]
    }

    func detach(kernel: OpaquePointer) {
        attachment?.detach()
        attachment?.release()          // the render has finished: the kernel renders no more block
        unit?.deallocateRenderResources()
        attachment = nil; unit = nil
    }
}

@main
enum AUHostCheck {
    static let rate = 48_000.0
    static let subBlock = Int(LG_HOSTED_SUBBLOCK)

    static func main() async {
        var report = Report()
        let requireKernel = CommandLine.arguments.contains("--require-kernel") || ProcessInfo.processInfo.environment["AUHOSTCHECK_REQUIRE_KERNEL"] == "1"
        for instrument in Instrument.all {
            print("== \(instrument.title)")
            direct(instrument, &report)
            await throughKernel(instrument, requireKernel: requireKernel, &report)
        }
        print("== The render function")
        failurePath(&report)
        allocations(&report)
        print(report.failures.isEmpty ? "AUHostCheck passed." : "AUHostCheck failed: \(report.failures.count) check(s).")
        exit(report.failures.isEmpty ? 0 : 1)
    }

    // MARK: A · Directly, as the kernel calls it

    static func renderDirect(_ instrument: Instrument, offline: Bool) throws -> (left: [Float], right: [Float], meter: HostedCallMeter.Snapshot, failures: Int) {
        let unit = try instrument.make()
        let prepared = try HostedUnitSetup.prepare(unit, sampleRate: rate, offline: offline)
        defer { unit.deallocateRenderResources() }
        let opaque = Unmanaged.passRetained(prepared.context).toOpaque()
        defer { Unmanaged<HostedUnitContext>.fromOpaque(opaque).release() }
        let render = HostedUnitTrampoline.function
        var left = [Float](repeating: 0, count: Phrase.frames), right = left
        var events = [LGHostedEvent](repeating: LGHostedEvent(), count: Int(LG_HOSTED_EVENTS))
        var transport = LGHostedTransport(bpm: 120, beat: 0, loopStartBeat: 0, loopEndBeat: 0, sampleTime: 0, playing: 1, looping: 0, changed: 1)
        var failures = 0
        for start in stride(from: 0, to: Phrase.frames, by: subBlock) {
            let count = Phrase.fill(&events, from: start, frames: subBlock)
            transport.sampleTime = Int64(start)
            transport.beat = Double(start) / (rate * 60 / 120)
            transport.changed = start == 0 ? 1 : 0
            let ok = left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    events.withUnsafeBufferPointer { e in
                        withUnsafePointer(to: &transport) { t in
                            render(opaque, 0, t, e.baseAddress, Int32(count), l.baseAddress! + start, r.baseAddress! + start, Int32(subBlock))
                        }
                    }
                }
            }
            if ok != 1 { failures += 1 }
        }
        return (left, right, prepared.context.meter.snapshot(), failures)
    }

    static func direct(_ instrument: Instrument, _ report: inout Report) {
        do {
            let first = try renderDirect(instrument, offline: false)
            let second = try renderDirect(instrument, offline: false)
            report.check(first.failures == 0 && first.meter.failures == 0, "A · \(instrument.title): every call rendered (\(first.meter.calls) calls, \(first.failures) failed)")
            report.check(first.meter.calls == UInt64(Phrase.frames / subBlock), "A · \(instrument.title): one call per 128-frame sub-block")
            let level = peak(first.left, first.right)
            report.check(level > 0.001, "A · \(instrument.title): the phrase sounds (peak \(String(format: "%.4f", level)))")
            let difference = maximumDifference(first.left, second.left) + maximumDifference(first.right, second.right)
            let envelope = envelopeDifference(mono(first.left, first.right), mono(second.left, second.right))
            report.check(envelope.maximum <= 0.5, "A · \(instrument.title): two instances match within ±0.5 dB (\(fmt(envelope.maximum)) dB over \(envelope.windows) windows; max sample difference \(fmt(difference)))")
            let p99 = HostedSlotHealth.percentile(first.meter.histogram, 0.99) ?? 0
            report.check(p99 <= 2_000, "A · \(instrument.title): p99 per call \(fmt(p99)) µs, worst \(fmt(first.meter.worstMicroseconds)) µs (CI bound 2 ms)")
            if p99 > HostedSlotHealth.gateP99Microseconds { report.note("p99 is above the in-app call check's 0.5 ms; on a phone this unit would move to the engine-level mix (F1)") }
            let offline = try renderDirect(instrument, offline: true)
            report.note("offline instance against live instance: \(fmt(envelopeDifference(mono(first.left, first.right), mono(offline.left, offline.right)).maximum)) dB")
        } catch {
            report.check(false, "A · \(instrument.title): could not prepare the unit (\(error))")
        }
    }

    // MARK: B · Through the kernel's hosted slots

    static func song(_ instrument: Instrument) throws -> Project {
        var project = Project.demo()
        try project.addMelody(name: "Check")
        let index = project.tracks.count - 1
        guard let patternID = project.tracks[index].clips.first?.patternID, let pattern = project.patterns.firstIndex(where: { $0.id == patternID }) else {
            throw MusicError.invalidProject
        }
        project.patterns[pattern].notes = [60, 64, 67, 72, 67, 64, 60, 55].enumerated().map { step, pitch in
            NoteEvent(tick: step * ppq / 2, duration: ppq / 2 - 40, pitch: pitch, velocity: 100)
        }
        try PluginInstrumentEditing.assign(instrument.reference, to: project.tracks[index].id, in: &project)
        project.tracks[index].solo = true
        try project.validate()
        return project
    }

    /// The song through a kernel with `block`-frame renders, as live playback sends it (the parts that matter here).
    static func renderKernel(_ project: Project, _ renderer: CheckRenderer, block: Int, seconds: Double) async throws -> (left: [Float], right: [Float], compensation: Int, played: [String]) {
        guard let kernel = lg_create(rate) else { throw ExportError.renderUnavailable }
        defer { lg_destroy(kernel) }
        let compiled = PlaybackFeel.performed(project, range: 0..<project.length)
        let notes = compiled.map { note in
            LGNote(tick: Int32(note.tick), duration: Int32(note.duration), pitch: Int32(note.pitch), velocity: Int32(note.velocity), track: Int32(note.track),
                   pad: Int32(note.pad), instrument: Int32(note.instrument))
        }
        let submitted = try SampleLibrary().withRoutes(for: project) { instruments, pads in
            notes.withUnsafeBufferPointer { pointer in
                lg_submit_samples_eq(kernel, pointer.baseAddress, Int32(pointer.count), project.bpm, 0, Int32(project.length), 0, Int32(project.revision),
                                     instruments, pads, project.equalizerBands())
            }
        }
        guard submitted != 0 else { throw ExportError.renderUnavailable }
        let anySolo = project.tracks.contains(where: \.solo)
        for (index, track) in project.tracks.enumerated() { lg_mix(kernel, Int32(index), Float(track.gain), Float(track.pan), !track.mute && (!anySolo || track.solo) ? 1 : 0) }
        lg_master(kernel, Float(project.master)); lg_metronome(kernel, 0)
        _ = project.applyDynamics(to: kernel)
        _ = project.applyHosted(to: kernel)
        let played = try await renderer.attach(project, kernel: kernel, sampleRate: rate)
        defer { renderer.detach(kernel: kernel) }
        let compensation = Int(lg_hosted_compensation(kernel))
        lg_seek(kernel, 0); lg_play(kernel, 1)
        let total = Int(seconds * rate)
        var left = [Float](repeating: 0, count: total), right = left
        var scratchL = [Float](repeating: 0, count: max(block, 4_096)), scratchR = scratchL
        var latency = Int(lg_master_latency(kernel)) + compensation
        while latency > 0 {
            let count = min(block, latency)
            scratchL.withUnsafeMutableBufferPointer { l in scratchR.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress, r.baseAddress, Int32(count)) } }
            latency -= count
        }
        var position = 0
        while position < total {
            let count = min(block, total - position)
            left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress! + position, r.baseAddress! + position, Int32(count)) } }
            position += count
        }
        return (left, right, compensation, played)
    }

    static func throughKernel(_ instrument: Instrument, requireKernel: Bool, _ report: inout Report) async {
        do {
            let project = try song(instrument)
            let seconds = 2.5
            let liveRenderer = CheckRenderer(instrument)
            let live = try await renderKernel(project, liveRenderer, block: 256, seconds: seconds)
            if liveRenderer.refused || live.played.isEmpty {
                if requireKernel { report.check(false, "B · \(instrument.title): the kernel refused the hosted slot (still the step-0 stub?)") }
                else { report.note("B · the kernel's hosted slots are the step-0 stub: kernel paths skipped (run with --require-kernel once group A lands)") }
                return
            }
            report.check(live.compensation == Int(LG_HOSTED_SUBBLOCK) + Int(liveRenderer.latencyFrames),
                         "B · \(instrument.title): compensation D = 128 + latency (\(live.compensation) frames)")
            let offlineRenderer = CheckRenderer(instrument)
            let offline = try await renderKernel(project, offlineRenderer, block: 4_096, seconds: seconds)
            report.check(peak(live.left, live.right) > 0.001, "B · \(instrument.title): the hosted track sounds through the kernel")
            let envelope = envelopeDifference(mono(live.left, live.right), mono(offline.left, offline.right))
            let difference = maximumDifference(live.left, offline.left) + maximumDifference(live.right, offline.right)
            report.check(envelope.maximum <= 0.5, "B · \(instrument.title): live-style 256-frame blocks match offline 4,096-frame blocks within ±0.5 dB (\(fmt(envelope.maximum)) dB; max sample difference \(fmt(difference)))")
            if difference > 1e-6 { report.note("live-style and offline renders are not bit-equal (max difference \(fmt(difference)))") }
            try await export(project, instrument, against: offline, seconds: seconds, &report)
        } catch {
            report.check(false, "B · \(instrument.title): \(error)")
        }
    }

    /// The export path: `OfflineRenderer` with the renderer, read back from its WAV.
    static func export(_ project: Project, _ instrument: Instrument, against reference: (left: [Float], right: [Float], compensation: Int, played: [String]),
                       seconds: Double, _ report: inout Report) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("auhostcheck-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = CheckRenderer(instrument)
        let receipt = try await OfflineRenderer.render(project, to: url, settings: WAVSettings(sampleRate: 48_000, bitDepth: 24, tailSeconds: 1, dither: false), hosted: renderer)
        report.check(receipt.plugins == [instrument.title], "B · \(instrument.title): the export lists the plug-in that played (\(receipt.plugins))")
        let (left, right) = try readWAV24(url)
        let count = min(left.count, Int(seconds * rate), reference.left.count)
        let envelope = envelopeDifference(mono(Array(left.prefix(count)), Array(right.prefix(count))), mono(Array(reference.left.prefix(count)), Array(reference.right.prefix(count))))
        report.check(envelope.windows > 10 && envelope.maximum <= 0.5, "B · \(instrument.title): the export matches the kernel path within ±0.5 dB (\(fmt(envelope.maximum)) dB over \(envelope.windows) windows)")
    }

    // MARK: C · The render function itself

    static func failurePath(_ report: inout Report) {
        let failing: AURenderBlock = { _, _, _, _, _, _ in -10_863 }
        let context = HostedUnitContext(renderBlock: failing, schedule: nil, channels: 2, sampleRate: rate, musical: HostedTransportBox(beatsPerBar: 4, sampleRate: rate))
        let opaque = Unmanaged.passRetained(context).toOpaque()
        defer { Unmanaged<HostedUnitContext>.fromOpaque(opaque).release() }
        var left = [Float](repeating: 1, count: subBlock), right = left
        var transport = LGHostedTransport(bpm: 120, beat: 0, loopStartBeat: 0, loopEndBeat: 0, sampleTime: 0, playing: 1, looping: 0, changed: 0)
        let render = HostedUnitTrampoline.function
        let result = left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in
            withUnsafePointer(to: &transport) { t in render(opaque, 0, t, nil, 0, l.baseAddress, r.baseAddress, Int32(subBlock)) }
        } }
        let meter = context.meter.snapshot()
        report.check(result == 0 && left.allSatisfy { $0 == 0 } && right.allSatisfy { $0 == 0 }, "C · a failing render block leaves silence and returns 0")
        report.check(meter.failures == 1 && meter.consecutiveFailures == 1 && meter.lastStatus == -10_863, "C · the failure is counted with its status")
        let nothing = render(nil, 0, nil, nil, 0, nil, nil, Int32(subBlock))
        report.check(nothing == 0, "C · missing pointers are refused")
    }

    static func allocations(_ report: inout Report) {
        let silent: AURenderBlock = { _, _, frames, _, list, _ in
            for buffer in UnsafeMutableAudioBufferListPointer(list) { if let data = buffer.mData { memset(data, 0, Int(frames) * MemoryLayout<Float>.size) } }
            return noErr
        }
        let schedule: AUScheduleMIDIEventBlock = { _, _, _, _ in }
        let context = HostedUnitContext(renderBlock: silent, schedule: schedule, channels: 2, sampleRate: rate, musical: HostedTransportBox(beatsPerBar: 4, sampleRate: rate))
        let opaque = Unmanaged.passRetained(context).toOpaque()
        defer { Unmanaged<HostedUnitContext>.fromOpaque(opaque).release() }
        let left = UnsafeMutablePointer<Float>.allocate(capacity: subBlock), right = UnsafeMutablePointer<Float>.allocate(capacity: subBlock)
        let events = UnsafeMutablePointer<LGHostedEvent>.allocate(capacity: 4)
        let transport = UnsafeMutablePointer<LGHostedTransport>.allocate(capacity: 1)
        defer { left.deallocate(); right.deallocate(); events.deallocate(); transport.deallocate() }
        for index in 0..<4 { events[index] = LGHostedEvent(frame: Int32(index * 30), status: index % 2 == 0 ? 0x90 : 0x80, data1: 60, data2: 90, cable: 0) }
        transport.initialize(to: LGHostedTransport(bpm: 120, beat: 0, loopStartBeat: 0, loopEndBeat: 0, sampleTime: 0, playing: 1, looping: 0, changed: 0))
        let render = HostedUnitTrampoline.function
        func burst(_ calls: Int) { for call in 0..<calls { transport.pointee.sampleTime = Int64(call * subBlock); _ = render(opaque, 0, transport, events, 4, left, right, Int32(subBlock)) } }
        burst(200)
        var grew: [Int] = []
        for _ in 0..<3 {
            var before = malloc_statistics_t(), after = malloc_statistics_t()
            malloc_zone_statistics(nil, &before)
            burst(20_000)
            malloc_zone_statistics(nil, &after)
            grew.append(Int(after.blocks_in_use) - Int(before.blocks_in_use))
            if grew.last == 0 { break }
        }
        report.check(grew.contains(0), "C · 20,000 calls allocate nothing (heap blocks in use changed by \(grew))")
    }

    // MARK: Measures

    static func mono(_ left: [Float], _ right: [Float]) -> [Float] { zip(left, right).map { pair in (pair.0 + pair.1) * 0.5 } }
    static func peak(_ left: [Float], _ right: [Float]) -> Float { max(left.map(abs).max() ?? 0, right.map(abs).max() ?? 0) }
    static func maximumDifference(_ a: [Float], _ b: [Float]) -> Double {
        Double(zip(a, b).map { pair in abs(pair.0 - pair.1) }.max() ?? 0)
    }
    /// The largest level difference of 10 ms windows where both signals are above −50 dBFS.
    static func envelopeDifference(_ a: [Float], _ b: [Float]) -> (maximum: Double, windows: Int) {
        let window = 480, count = min(a.count, b.count)
        var worst = 0.0, compared = 0
        for start in stride(from: 0, to: count - window + 1, by: window) {
            var powerA = 0.0, powerB = 0.0
            for index in start..<start + window { powerA += Double(a[index] * a[index]); powerB += Double(b[index] * b[index]) }
            powerA /= Double(window); powerB /= Double(window)
            guard powerA > 1e-5, powerB > 1e-5 else { continue }
            worst = max(worst, abs(10 * log10(powerA / powerB))); compared += 1
        }
        return (worst, compared)
    }
    static func fmt(_ value: Double) -> String { String(format: "%.3f", value) }

    /// A 24-bit stereo WAV as written by `OfflineRenderer` (44-byte header).
    static func readWAV24(_ url: URL) throws -> ([Float], [Float]) {
        let data = try Data(contentsOf: url)
        guard data.count > 44 else { throw ExportError.invalidArchive }
        let bytes = [UInt8](data.dropFirst(44))
        let frames = bytes.count / 6
        var left = [Float](repeating: 0, count: frames), right = left
        for frame in 0..<frames {
            for channel in 0..<2 {
                let at = frame * 6 + channel * 3
                var value = Int32(bytes[at]) | Int32(bytes[at + 1]) << 8 | Int32(bytes[at + 2]) << 16
                if value & 0x80_0000 != 0 { value -= 0x100_0000 }
                let sample = Float(value) / 8_388_607
                if channel == 0 { left[frame] = sample } else { right[frame] = sample }
            }
        }
        return (left, right)
    }
}
