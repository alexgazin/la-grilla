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
//
// 84: The check had never passed, for two reasons that were not the app's.
//  - It pressed Play in the first block its kernel ever rendered. A slot starts while the song is stopped (GrillaHosted.h),
//    so the built-in sound played note 1 and the plug-in the other seven. The export, where the plug-in plays all eight,
//    seemed 12 and 16 dB off. In the app the engine runs from the moment the studio opens. The song is now sent and played
//    as `AudioController` does it, and the notes that reach the plug-in are counted.
//  - The first DLSMusicDevice of a run was 0.712 dB away from the second and from the third, and later ones were equal, with
//    the same calls for each. That is Apple's instrument. The first one now plays without any of our code, and how far it is
//    from a later one is only reported.
// What is ours is measured against the same instrument played without our render function, and with an instrument of the
// check's own (`Tones`) that never varies: there every sample has to match. Each line says where the largest difference is.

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
    /// 84: the check's own tones, not a unit of Apple's.
    var own = false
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
    static let tones = Instrument(reference: PluginReference(kind: .instrument, type: PluginReference.fourCC("aumu"), subtype: PluginReference.fourCC("tone"),
                                                             manufacturer: PluginReference.fourCC("chck"), name: "Tones", maker: "AUHostCheck"), own: true)
    static let all = [tones, apple("dls ", "DLSMusicDevice"), apple("samp", "AUSampler")]

    /// A new instance behind the app's render function.
    func instance(offline: Bool) throws -> Instance {
        if own {
            let tones = Tones()
            let context = HostedUnitContext(renderBlock: tones.render, schedule: tones.schedule, channels: 2, sampleRate: AUHostCheck.rate,
                                            musical: HostedTransportBox(beatsPerBar: 4, sampleRate: AUHostCheck.rate))
            return Instance(context: context, latencyFrames: Int32(Tones.latency), tailFrames: 0, unit: nil)
        }
        let unit = try make()
        let prepared = try HostedUnitSetup.prepare(unit, sampleRate: AUHostCheck.rate, offline: offline)
        return Instance(context: prepared.context, latencyFrames: prepared.latencyFrames, tailFrames: prepared.tailFrames, unit: unit)
    }
}

/// One instance, ready for a slot; `unit` is nil for the check's own tones.
struct Instance {
    let context: HostedUnitContext
    let latencyFrames: Int32, tailFrames: Int32
    let unit: AUAudioUnit?
}

/// 84: an instrument of the check's own: decaying tones, 200 frames late as a plug-in may be. Every instance is the same,
/// so a difference here is ours.
final class Tones: @unchecked Sendable {
    static let latency = 200
    private struct Voice { var phase = 0.0, step = 0.0, level = 0.0, fall = 1.0, pitch: UInt8 = 0 }
    private struct Event { var frame: Int, status: UInt8, pitch: UInt8, velocity: UInt8 }
    private var voices: [Voice] = [], events: [Event] = []
    private var late = [Float](repeating: 0, count: Tones.latency), position = 0

    var schedule: AUScheduleMIDIEventBlock {
        return { time, _, length, bytes in
            guard length == 3 else { return }
            self.events.append(Event(frame: Int(time - AUEventSampleTimeImmediate), status: bytes[0], pitch: bytes[1], velocity: bytes[2]))
        }
    }

    var render: AURenderBlock {
        return { _, _, frames, _, list, _ in
            let output = UnsafeMutableAudioBufferListPointer(list)
            for frame in 0..<Int(frames) {
                let value = self.next(frame)
                for channel in 0..<output.count { output[channel].mData?.assumingMemoryBound(to: Float.self)[frame] = channel == 0 ? value : value * 0.6 }
            }
            self.events.removeAll()
            return noErr
        }
    }

    private func next(_ frame: Int) -> Float {
        while let due = events.firstIndex(where: { event in event.frame <= frame }) { play(events.remove(at: due)) }
        var sum = 0.0
        for index in voices.indices {
            sum += sin(voices[index].phase) * voices[index].level
            voices[index].phase += voices[index].step
            voices[index].level *= voices[index].fall
        }
        voices.removeAll { voice in voice.level < 1e-7 }
        let value = late[position]
        late[position] = Float(sum)
        position = (position + 1) % late.count
        return value
    }

    /// A note falls by 60 dB in 1.5 s, and in 0.15 s once it is let go.
    private func play(_ event: Event) {
        let frames = AUHostCheck.rate
        if event.status & 0xF0 == 0x90, event.velocity > 0 {
            let hertz = 440 * pow(2, (Double(event.pitch) - 69) / 12)
            voices.append(Voice(step: 2 * Double.pi * hertz / frames, level: 0.25 * Double(event.velocity) / 127, fall: pow(0.001, 1 / (1.5 * frames)), pitch: event.pitch))
        } else if event.status & 0xF0 == 0x80 {
            for index in voices.indices where voices[index].pitch == event.pitch { voices[index].fall = pow(0.001, 1 / (0.15 * frames)) }
        }
    }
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
    let offline: Bool
    private var instance: Instance?
    private var attachment: HostedSlotAttachment?
    private(set) var latencyFrames: Int32 = 0
    private(set) var refused = false
    /// 84: what the kernel counted for the slot until it was let go.
    private(set) var counted = LGHostedStats()
    init(_ instrument: Instrument, offline: Bool) { self.instrument = instrument; self.offline = offline }

    func attach(_ project: Project, kernel: OpaquePointer, sampleRate: Double) async throws -> [String] {
        guard let track = project.tracks.first(where: { $0.instrumentPlugin != nil }) else { return [] }
        let made = try instrument.instance(offline: offline)
        guard let slot = HostedSlotAttachment(kernel: kernel, slot: 0, identity: PluginInstrumentEditing.kernelIdentity(of: track.id),
                                              latencyFrames: made.latencyFrames, tailFrames: made.tailFrames, context: made.context) else {
            refused = true
            made.unit?.deallocateRenderResources()
            return []
        }
        instance = made; attachment = slot; latencyFrames = made.latencyFrames
        return [instrument.title]
    }

    func detach(kernel: OpaquePointer) {
        _ = lg_hosted_stats(kernel, 0, &counted)
        attachment?.detach()
        attachment?.release()          // the render has finished: the kernel renders no more block
        instance?.unit?.deallocateRenderResources()
        attachment = nil; instance = nil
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
        let made = try instrument.instance(offline: offline)
        defer { made.unit?.deallocateRenderResources() }
        let opaque = Unmanaged.passRetained(made.context).toOpaque()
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
        return (left, right, made.context.meter.snapshot(), failures)
    }

    /// 84: the phrase by the instrument itself: its own two blocks, called here as any host calls them, without our render function.
    static func renderAlone(_ instrument: Instrument) throws -> (left: [Float], right: [Float]) {
        let tones = Tones(), unit = try instrument.own ? nil : instrument.make()
        if let unit {
            guard let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { throw HostedUnitError.format }
            try unit.outputBusses[0].setFormat(stereo)
            unit.maximumFramesToRender = AUAudioFrameCount(HostedUnitContext.maximumFrames)
            try unit.allocateRenderResources()
        }
        defer { unit?.deallocateRenderResources() }
        let render = unit?.renderBlock ?? tones.render
        guard let schedule = unit == nil ? tones.schedule : unit?.scheduleMIDIEventBlock else { throw HostedUnitError.format }
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        let storage = UnsafeMutablePointer<Float>.allocate(capacity: 2 * subBlock)
        storage.initialize(repeating: 0, count: 2 * subBlock)
        defer { free(list.unsafeMutablePointer); storage.deallocate() }
        var left = [Float](repeating: 0, count: Phrase.frames), right = left
        var events = [LGHostedEvent](repeating: LGHostedEvent(), count: Int(LG_HOSTED_EVENTS))
        for start in stride(from: 0, to: Phrase.frames, by: subBlock) {
            let count = Phrase.fill(&events, from: start, frames: subBlock)
            for event in events.prefix(count) {
                let bytes = [event.status, event.data1, event.data2]
                bytes.withUnsafeBufferPointer { pointer in schedule(AUEventSampleTimeImmediate + AUEventSampleTime(event.frame), 0, 3, pointer.baseAddress!) }
            }
            for channel in 0..<2 {
                list[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(subBlock * MemoryLayout<Float>.size), mData: UnsafeMutableRawPointer(storage + channel * subBlock))
            }
            var flags = AudioUnitRenderActionFlags(), stamp = AudioTimeStamp()
            stamp.mSampleTime = Float64(start)
            stamp.mFlags = .sampleTimeValid
            let status = render(&flags, &stamp, AUAudioFrameCount(subBlock), 0, list.unsafeMutablePointer, nil)
            guard status == noErr, let l = list[0].mData, let r = list[1].mData else { throw HostedUnitError.resources(Int(status)) }
            for frame in 0..<subBlock {
                left[start + frame] = l.assumingMemoryBound(to: Float.self)[frame]
                right[start + frame] = r.assumingMemoryBound(to: Float.self)[frame]
            }
        }
        return (left, right)
    }

    static func direct(_ instrument: Instrument, _ report: inout Report) {
        do {
            let opening = try renderAlone(instrument)       // the first instance of the process, without our code
            let first = try renderDirect(instrument, offline: false)
            let second = try renderDirect(instrument, offline: false)
            let alone = try renderAlone(instrument)
            report.check(first.failures == 0 && first.meter.failures == 0, "A · \(instrument.title): every call rendered (\(first.meter.calls) calls, \(first.failures) failed)")
            report.check(first.meter.calls == UInt64(Phrase.frames / subBlock), "A · \(instrument.title): one call per 128-frame sub-block")
            let level = peak(first.left, first.right)
            report.check(level > 0.001, "A · \(instrument.title): the phrase sounds (peak \(String(format: "%.4f", level)))")
            let instances = compare((first.left, first.right), (second.left, second.right))
            report.check(instances.holds(instrument), "A · \(instrument.title): two instances match within \(limit(instrument)) (\(instances.text))")
            let ours = compare((first.left, first.right), alone)
            report.check(ours.holds(instrument), "A · \(instrument.title): our render function matches the instrument by itself within \(limit(instrument)) (\(ours.text))")
            if instrument.own { return }          // its call time and its first instance say nothing about a plug-in
            let p99 = HostedSlotHealth.percentile(first.meter.histogram, 0.99) ?? 0
            report.check(p99 <= 2_000, "A · \(instrument.title): p99 per call \(fmt(p99)) µs, worst \(fmt(first.meter.worstMicroseconds)) µs (CI bound 2 ms)")
            if p99 > HostedSlotHealth.gateP99Microseconds { report.note("p99 is above the in-app call check's 0.5 ms; on a phone this unit would move to the engine-level mix (F1)") }
            let offline = try renderDirect(instrument, offline: true)
            report.note("offline instance against live instance: \(compare((offline.left, offline.right), (first.left, first.right)).text)")
            report.note("the first instance of this process against a later one, both without our code: \(compare(opening, alone).text)")
        } catch {
            report.check(false, "A · \(instrument.title): could not prepare the unit (\(error))")
        }
    }

    // MARK: B · Through the kernel's hosted slots

    static let melody = [60, 64, 67, 72, 67, 64, 60, 55]

    static func song(_ instrument: Instrument) throws -> Project {
        var project = Project.demo()
        try project.addMelody(name: "Check")
        let index = project.tracks.count - 1
        guard let patternID = project.tracks[index].clips.first?.patternID, let pattern = project.patterns.firstIndex(where: { $0.id == patternID }) else {
            throw MusicError.invalidProject
        }
        project.patterns[pattern].notes = melody.enumerated().map { step, pitch in
            NoteEvent(tick: step * ppq / 2, duration: ppq / 2 - 40, pitch: pitch, velocity: 100)
        }
        try PluginInstrumentEditing.assign(instrument.reference, to: project.tracks[index].id, in: &project)
        project.tracks[index].solo = true
        try project.validate()
        return project
    }

    /// 84: the song on its way to a live kernel, as `AudioController.submit` sends it.
    static func submit(_ project: Project, to kernel: OpaquePointer) throws {
        let library = SampleLibrary(), trims = project.voiceTrims(library), gains = project.playingGains(trims: trims)
        let audible = AudioTrackEditing.audibleTracks(in: project), fx = project.masterFX ?? MasterFX()
        let compiled = PlaybackFeel.performed(project, range: 0..<project.length)
        let notes = compiled.map { note in
            LGNote(tick: Int32(note.tick), duration: Int32(note.duration), pitch: Int32(note.pitch), velocity: Int32(note.velocity), track: Int32(note.track),
                   pad: Int32(note.pad), instrument: Int32(note.instrument))
        }
        let tracks = project.tracks.enumerated().map { index, track in
            LGProjectTrack(mix: LGTrackMix(gainDB: Float(gains[index]), pan: Float(track.pan), audible: audible[index] ? 1 : 0), presetVersion: Int32(track.presetVersion),
                           instrument: Int32(track.role.instrument), midiChannel: Int32(index), identity: PluginInstrumentEditing.kernelIdentity(of: track.id))
        }
        let submitted = try library.withRoutes(for: project) { instruments, pads in
            notes.withUnsafeBufferPointer { note in
                tracks.withUnsafeBufferPointer { track in
                    lg_submit_project_eq(kernel, note.baseAddress, Int32(note.count), project.bpm, 0, Int32(project.length), 0, 1, 1, track.baseAddress, Int32(track.count),
                                         Float(project.master), Float(fx.filter), Float(fx.delayWet), instruments, pads, project.equalizerBands())
                }
            }
        }
        guard submitted != 0 else { throw ExportError.renderUnavailable }
        _ = project.applyDynamics(to: kernel); _ = project.applyFeel(to: kernel, seedOrigin: 0); _ = project.applyAutomation(to: kernel, trims: trims)
        project.applySynths(to: kernel)
        _ = project.applyHosted(to: kernel); _ = project.applyMastering(to: kernel, revision: 1)
        _ = project.applyExpression(to: kernel); _ = project.applyNoteCurves(to: kernel, notes: compiled, revision: 1); _ = project.applyAudioTune(to: kernel, revision: 1)
        lg_metronome(kernel, 0)
    }

    /// The song through a kernel in `block`-frame renders, played as the app plays it. 84: the studio is open for a moment before
    /// the plug-in is ready and a moment longer before Play, so the plug-in's slot has started when note 1 comes.
    static func renderKernel(_ project: Project, _ renderer: CheckRenderer, block: Int, seconds: Double) async throws -> (left: [Float], right: [Float], compensation: Int, played: [String]) {
        guard let kernel = lg_create(rate) else { throw ExportError.renderUnavailable }
        defer { lg_destroy(kernel) }
        var scratchL = [Float](repeating: 0, count: block), scratchR = scratchL
        func skip(_ frames: Int) {
            var rest = frames
            while rest > 0 {
                let count = min(block, rest)
                scratchL.withUnsafeMutableBufferPointer { l in scratchR.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress, r.baseAddress, Int32(count)) } }
                rest -= count
            }
        }
        try submit(project, to: kernel)
        skip(Int(rate / 10))
        let played = try await renderer.attach(project, kernel: kernel, sampleRate: rate)
        defer { renderer.detach(kernel: kernel) }
        // A slot waits for 8,320 frames at most and then fades in over 10 ms (GrillaHosted.h): 183 ms.
        skip(Int(rate / 4))
        let compensation = Int(lg_hosted_compensation(kernel))
        lg_seek(kernel, 0); lg_play(kernel, 1)
        // As in the export, what the master and the plug-in need in advance is dropped, so both start on the beat.
        skip(Int(lg_master_latency(kernel)) + compensation)
        let total = Int(seconds * rate)
        var left = [Float](repeating: 0, count: total), right = left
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
            let liveRenderer = CheckRenderer(instrument, offline: false)
            let live = try await renderKernel(project, liveRenderer, block: 256, seconds: seconds)
            if liveRenderer.refused || live.played.isEmpty {
                if requireKernel { report.check(false, "B · \(instrument.title): the kernel refused the hosted slot (still the step-0 stub?)") }
                else { report.note("B · the kernel's hosted slots are the step-0 stub: kernel paths skipped (run with --require-kernel once group A lands)") }
                return
            }
            report.check(live.compensation == Int(LG_HOSTED_SUBBLOCK) + Int(liveRenderer.latencyFrames),
                         "B · \(instrument.title): compensation D = 128 + latency (\(live.compensation) frames)")
            let offlineRenderer = CheckRenderer(instrument, offline: true)
            let offline = try await renderKernel(project, offlineRenderer, block: 4_096, seconds: seconds)
            report.check(peak(live.left, live.right) > 0.001, "B · \(instrument.title): the hosted track sounds through the kernel")
            report.check(everyNote(liveRenderer) && everyNote(offlineRenderer), "B · \(instrument.title): every note of the live song goes to the plug-in (\(liveRenderer.counted.events) and \(offlineRenderer.counted.events) events for \(melody.count) notes)")
            let blocks = compare((live.left, live.right), (offline.left, offline.right))
            report.check(blocks.holds(instrument), "B · \(instrument.title): live-style 256-frame blocks match offline 4,096-frame blocks within \(limit(instrument)) (\(blocks.text))")
            if blocks.samples > 1e-6 { report.note("live-style and offline renders are not bit-equal") }
            try await export(project, instrument, against: live, seconds: seconds, &report)
        } catch {
            report.check(false, "B · \(instrument.title): \(error)")
        }
    }

    /// 84: an on and an off for each note, and no failed call.
    static func everyNote(_ renderer: CheckRenderer) -> Bool { renderer.counted.events >= UInt64(2 * melody.count) && renderer.counted.failures == 0 }

    /// The export path: `OfflineRenderer` with the renderer, read back from its WAV, against what is heard live.
    static func export(_ project: Project, _ instrument: Instrument, against reference: (left: [Float], right: [Float], compensation: Int, played: [String]),
                       seconds: Double, _ report: inout Report) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("auhostcheck-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = CheckRenderer(instrument, offline: true)
        let receipt = try await OfflineRenderer.render(project, to: url, settings: WAVSettings(sampleRate: 48_000, bitDepth: 24, tailSeconds: 1, dither: false), hosted: renderer)
        report.check(receipt.plugins == [instrument.title], "B · \(instrument.title): the export lists the plug-in that played (\(receipt.plugins))")
        report.check(everyNote(renderer), "B · \(instrument.title): every note of the export goes to the plug-in (\(renderer.counted.events) events for \(melody.count) notes)")
        let (left, right) = try readWAV24(url)
        let file = compare((left, right), (reference.left, reference.right))
        report.check(left.count >= reference.left.count && file.holds(instrument), "B · \(instrument.title): the export matches what is heard live within \(limit(instrument)) (\(file.text))")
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

    static func peak(_ left: [Float], _ right: [Float]) -> Float { max(left.map(abs).max() ?? 0, right.map(abs).max() ?? 0) }
    /// 84: two renders of the same notes: how far they are apart, and where the furthest 10 ms are.
    struct Comparison {
        var decibels = 0.0, windows = 0, seconds = 0.0, first = 0.0, second = 0.0, samples = 0.0
        /// Half a decibel in every window; for the check's own tones also every sample, up to −100 dBFS (a 24-bit file rounds, and
        /// the gain ramps settle to −110).
        func holds(_ instrument: Instrument) -> Bool { windows > 10 && decibels <= 0.5 && (!instrument.own || samples <= 1e-5) }
        var text: String {
            "\(fmt(decibels)) dB over \(windows) windows, the most at \(fmt(seconds)) s: \(fmt(first)) against \(fmt(second)) dB; samples up to \(String(format: "%.7f", samples)) apart"
        }
    }
    static func limit(_ instrument: Instrument) -> String { instrument.own ? "0.00001 in every sample" : "±0.5 dB" }
    /// The middle of both channels in windows of 10 ms where either render is above −50 dBFS: a note that only one of them plays counts.
    static func compare(_ a: (left: [Float], right: [Float]), _ b: (left: [Float], right: [Float])) -> Comparison {
        let window = 480, count = min(a.left.count, b.left.count)
        var result = Comparison()
        for start in stride(from: 0, to: count - window + 1, by: window) {
            var powerA = 0.0, powerB = 0.0
            for index in start..<start + window {
                let middleA = Double(a.left[index] + a.right[index]) / 2, middleB = Double(b.left[index] + b.right[index]) / 2
                powerA += middleA * middleA; powerB += middleB * middleB
                result.samples = max(result.samples, Double(max(abs(a.left[index] - b.left[index]), abs(a.right[index] - b.right[index]))))
            }
            powerA /= Double(window); powerB /= Double(window)
            guard max(powerA, powerB) > 1e-5 else { continue }
            result.windows += 1
            let levelA = 10 * log10(max(powerA, 1e-10)), levelB = 10 * log10(max(powerB, 1e-10)), decibels = abs(levelA - levelB)
            if decibels > result.decibels || result.windows == 1 {
                result.decibels = decibels; result.seconds = Double(start) / rate; result.first = levelA; result.second = levelB
            }
        }
        return result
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
