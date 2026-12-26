import Foundation
import Testing
import AudioDSP
@testable import MusicDomain

/// 61 · Hosted slots from the song (group A): the identity a slot names its track by, `applyHosted` on both paths,
/// and an export through `OfflineRenderer(hosted:)` with a C "unit" behind the kernel's render callback: the plug-in
/// plays instead of the stand-in, on the beat (D is dropped), and a song without plug-ins renders exactly as before.
@Suite("61 · Hosted slots in the domain")
struct HostedKernelTests {
    @Test func theIdentityIsTheLiveLayoutKey() throws {
        // FNV-1a over the UUID's bytes, as MIDIController.trackIdentity computes the live layout's key.
        let id = try #require(UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F"))
        #expect(HostedKernel.identity(id) == 15_807_236_965_071_648_033)
        #expect(HostedKernel.identity(UUID()) != 0)
    }

    @Test func applyHostedSendsTheTableOnlyForPluginSongs() throws {
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        #expect(Project.demo().applyHosted(to: kernel) && lg_hosted_compensation(kernel) == 0)
        var song = Project.demo()
        song.tracks[1].instrumentPlugin = Self.plugin
        #expect(song.hostedTrackIndices == [1] && song.applyHosted(to: kernel))
        // The table maps the drum track: a slot attached with its identity owns the drum track's notes (export path).
        #expect(lg_hosted_attach(kernel, 0, HostedKernel.identity(song.tracks[1].id), 0, 0, clickRender, nil) == 1)
        #expect(lg_hosted_compensation(kernel) == 128 && HostedKernel.compensationSeconds(kernel, sampleRate: 48_000) == 128.0 / 48_000)
        #expect(lg_hosted_detach(kernel, 0) == 1 && lg_hosted_released(kernel, 0) == 1)
    }

    @Test func anExportPlaysThePluginOnTheBeat() async throws {
        var song = Project.demo()
        song.tracks[1].instrumentPlugin = Self.plugin
        song.normalizeSchema()
        try song.validate()
        let drums = song.tracks[1].id
        let host = ClickHost()
        let (plugin, receipt) = try await Self.render(song, isolated: drums, hosted: host)
        let (standIn, _) = try await Self.render(song, isolated: drums, hosted: nil)
        #expect(receipt.plugins == ["AUSampler"] && host.attached == 1)
        // The kick on tick 0 reaches the unit as GM note 36 on channel 10 and sounds from the file's first frame (D and
        // the limiter's look-ahead are dropped); the stand-in kit is something else.
        let first = plugin.firstIndex { abs($0) > 1e-4 }
        #expect(first != nil && first! <= 2, "the plug-in starts on the beat: \(String(describing: first))")
        #expect(plugin != standIn)
        let everything = try await Self.render(song, isolated: nil, hosted: host).samples
        #expect(everything.contains { abs($0) > 0.01 })
    }

    @Test func aSongWithoutPluginsRendersAsBefore() async throws {
        let song = Project.demo()
        let host = ClickHost()
        let (with, _) = try await Self.render(song, isolated: nil, hosted: host)
        let (without, _) = try await Self.render(song, isolated: nil, hosted: nil)
        #expect(with == without && host.attached == 0)
    }

    /// 84: the file holds what is heard, sample by sample, also of a plug-in that comes 200 frames late. In the app the engine runs while the
    /// song is stopped, so the plug-in's slot has started before Play. AUHostCheck pressed Play in the first block a kernel ever rendered: there
    /// the built-in sound plays note 1, and the export, which was right, seemed 12 dB off.
    @Test(arguments: [0, 1, 2]) func theFileHoldsWhatIsHeardLive(_ track: Int) async throws {
        var song = Project.demo()
        song.tracks[track].instrumentPlugin = Self.plugin
        song.normalizeSchema()
        try song.validate()
        let listener = ToneHost(), exporter = ToneHost()
        let heard = try await Self.live(song, hosted: listener, frames: 120_000)
        let file = try await Self.render(song, isolated: nil, hosted: exporter).samples
        #expect(listener.unit.notes >= 2 && exporter.unit.notes > listener.unit.notes, "The plug-in plays on both ways: \(listener.unit.notes), \(exporter.unit.notes)")
        #expect(file.count > heard.count && heard.contains { abs($0) > 0.01 })
        let apart = zip(heard, file).map { pair in abs(pair.0 - pair.1) }
        let most = apart.max() ?? 1
        // A 24-bit file rounds, and the gain ramps settle to −110 dBFS.
        #expect(most < 1e-5, "\(most) apart at frame \(apart.firstIndex(of: most) ?? -1)")
    }

    // MARK: Helpers

    static let plugin = PluginReference(kind: .instrument, type: PluginReference.fourCC("aumu"), subtype: PluginReference.fourCC("samp"),
                                        manufacturer: PluginReference.fourCC("appl"), name: "AUSampler", maker: "Apple")

    /// The left channel of a 24-bit export, as floats.
    static func render(_ song: Project, isolated: UUID?, hosted: (any HostedInstrumentRendering)?) async throws -> (samples: [Float], receipt: RenderReceipt) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosted-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let receipt = try await OfflineRenderer.render(song, to: url, settings: WAVSettings(tailSeconds: 0), isolatedTrack: isolated, hosted: hosted)
        let data = try Data(contentsOf: url)
        var samples: [Float] = []
        var at = 44
        while at + 6 <= data.count {
            let raw = Int32(data[at]) | Int32(data[at + 1]) << 8 | Int32(data[at + 2]) << 16
            samples.append(Float((raw << 8) >> 8) / 8_388_607)
            at += 6
        }
        return (samples, receipt)
    }

    /// 84: the left channel of a live kernel, sent the song as `AudioController.submit` sends it and played in blocks of 256 frames.
    static func live(_ song: Project, hosted: any HostedInstrumentRendering, frames: Int) async throws -> [Float] {
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        let library = SampleLibrary(), trims = song.voiceTrims(library), gains = song.playingGains(trims: trims)
        let audible = AudioTrackEditing.audibleTracks(in: song), fx = song.masterFX ?? MasterFX()
        let compiled = PlaybackFeel.performed(song, range: 0..<song.length)
        let notes = compiled.map { note in
            LGNote(tick: Int32(note.tick), duration: Int32(note.duration), pitch: Int32(note.pitch), velocity: Int32(note.velocity), track: Int32(note.track),
                   pad: Int32(note.pad), instrument: Int32(note.instrument))
        }
        let tracks = song.tracks.enumerated().map { index, track in
            LGProjectTrack(mix: LGTrackMix(gainDB: Float(gains[index]), pan: Float(track.pan), audible: audible[index] ? 1 : 0), presetVersion: Int32(track.presetVersion),
                           instrument: Int32(track.role.instrument), midiChannel: Int32(index), identity: HostedKernel.identity(track.id))
        }
        let sent = try library.withRoutes(for: song) { instruments, pads in
            notes.withUnsafeBufferPointer { note in
                tracks.withUnsafeBufferPointer { track in
                    lg_submit_project_eq(kernel, note.baseAddress, Int32(note.count), song.bpm, 0, Int32(song.length), 0, 1, 1, track.baseAddress, Int32(track.count),
                                         Float(song.master), Float(fx.filter), Float(fx.delayWet), instruments, pads, song.equalizerBands())
                }
            }
        }
        #expect(sent != 0)
        _ = song.applyDynamics(to: kernel); _ = song.applyFeel(to: kernel, seedOrigin: 0); _ = song.applyAutomation(to: kernel, trims: trims)
        song.applySynths(to: kernel)
        _ = song.applyHosted(to: kernel); _ = song.applyMastering(to: kernel, revision: 1)
        _ = song.applyExpression(to: kernel); _ = song.applyNoteCurves(to: kernel, notes: compiled, revision: 1); _ = song.applyAudioTune(to: kernel, revision: 1)
        lg_metronome(kernel, 0)
        var left = [Float](repeating: 0, count: 256), right = left, heard: [Float] = []
        for _ in 0..<20 { lg_render(kernel, &left, &right, 256) }          // the studio is open
        _ = try await hosted.attach(song, kernel: kernel, sampleRate: 48_000)
        defer { hosted.detach(kernel: kernel) }
        for _ in 0..<50 { lg_render(kernel, &left, &right, 256) }          // 267 ms; a slot starts after 183 at most
        lg_seek(kernel, 0); lg_play(kernel, 1)
        let early = Int(lg_master_latency(kernel)) + Int(lg_hosted_compensation(kernel))
        while heard.count < frames + early { lg_render(kernel, &left, &right, 256); heard += left }
        return Array(heard.dropFirst(early).prefix(frames))
    }
}

/// 84: a "unit" of decaying tones, one per note-on, 200 frames late and not the same on both sides.
private final class ToneUnit {
    static let latency = 200
    private var voices: [(phase: Double, step: Double, level: Double)] = []
    private var late = [Float](repeating: 0, count: latency), at = 0
    private(set) var notes = 0
    func render(_ events: UnsafeBufferPointer<LGHostedEvent>, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ frames: Int) {
        var next = 0
        for frame in 0..<frames {
            while next < events.count, Int(events[next].frame) <= frame {
                let event = events[next]
                next += 1
                guard event.status & 0xF0 == 0x90, event.data2 > 0 else { continue }
                notes += 1
                voices.append((0, 2 * .pi * 440 * pow(2, (Double(event.data1) - 69) / 12) / 48_000, 0.2 * Double(event.data2) / 127))
            }
            var sum = 0.0
            for index in voices.indices {
                sum += sin(voices[index].phase) * voices[index].level
                voices[index].phase += voices[index].step
                voices[index].level *= 0.9999
            }
            left[frame] = late[at]; right[frame] = late[at] * 0.6
            late[at] = Float(sum)
            at = (at + 1) % Self.latency
        }
        voices.removeAll { $0.level < 1e-7 }
    }
}
private let toneRender: LGHostedRender = { context, _, _, events, count, left, right, frames in
    guard let context, let left, let right else { return 0 }
    Unmanaged<ToneUnit>.fromOpaque(context).takeUnretainedValue().render(UnsafeBufferPointer(start: events, count: Int(count)), left, right, Int(frames))
    return 1
}
/// The tone unit on the song's one plug-in track.
private final class ToneHost: HostedInstrumentRendering, @unchecked Sendable {
    let unit = ToneUnit()
    func attach(_ project: Project, kernel: OpaquePointer, sampleRate: Double) async throws -> [String] {
        guard let index = project.hostedTrackIndices.first,
              lg_hosted_attach(kernel, 0, HostedKernel.identity(project.tracks[index].id), Int32(ToneUnit.latency), 0, toneRender, Unmanaged.passUnretained(unit).toOpaque()) == 1 else { throw ExportError.renderUnavailable }
        return [project.tracks[index].instrumentPlugin?.name ?? ""]
    }
    func detach(kernel: OpaquePointer) { _ = lg_hosted_detach(kernel, 0) }
}

/// An offline "unit": 0.25 from each note-on for 50 ms. Its context counts down the frames left.
private let clickRender: LGHostedRender = { context, _, _, events, count, left, right, frames in
    guard let left, let right else { return 0 }
    var remaining = context?.assumingMemoryBound(to: Int32.self).pointee ?? 0
    var next = 0
    for frame in 0..<Int(frames) {
        while next < Int(count), let event = events?[next], Int(event.frame) <= frame {
            if event.status & 0xF0 == 0x90 && event.data2 > 0 { remaining = 2_400 }
            next += 1
        }
        let value: Float = remaining > 0 ? 0.25 : 0
        if remaining > 0 { remaining -= 1 }
        left[frame] = value; right[frame] = value
    }
    context?.assumingMemoryBound(to: Int32.self).pointee = remaining
    return 1
}

/// `HostedInstrumentRendering` with the click unit on every plug-in track (one slot each, latency 0).
private final class ClickHost: HostedInstrumentRendering, @unchecked Sendable {
    private let state = UnsafeMutablePointer<Int32>.allocate(capacity: Int(LG_HOSTED_SLOTS))
    private(set) var attached = 0
    init() { state.initialize(repeating: 0, count: Int(LG_HOSTED_SLOTS)) }
    deinit { state.deallocate() }
    func attach(_ project: Project, kernel: OpaquePointer, sampleRate: Double) async throws -> [String] {
        var names: [String] = []
        for (slot, index) in project.hostedTrackIndices.enumerated() {
            let track = project.tracks[index]
            guard lg_hosted_attach(kernel, Int32(slot), HostedKernel.identity(track.id), 0, 0, clickRender, UnsafeMutableRawPointer(state + slot)) == 1 else { throw ExportError.renderUnavailable }
            names.append(track.instrumentPlugin?.name ?? "")
            attached += 1
        }
        return names
    }
    func detach(kernel: OpaquePointer) { for slot in 0..<Int32(LG_HOSTED_SLOTS) { _ = lg_hosted_detach(kernel, slot) } }
}
