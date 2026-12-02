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
