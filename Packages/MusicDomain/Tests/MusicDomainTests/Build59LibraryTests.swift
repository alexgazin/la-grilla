import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Group D: the library's memory budget, the tier badges, ids from a newer La Grilla and the
/// in-place LGS3 bank (the genre and the version notice are group C's, tested there).
struct Build59LibraryTests {
    private static func entry(_ id: String, core: Bool = true, full: Bool = true, family: InstrumentFamily = .strings) -> InstrumentEntry {
        InstrumentEntry(id: id, family: family, roles: [.melody], gmProgram: 40, range: 55...100, articulations: [.sustain],
                        bendPolicy: .full, expression: .none,
                        core: core ? CoreAsset(folder: "Instruments", file: id + ".m4a", manifest: id + ".json", format: "LGS3",
                                               sha256: String(repeating: "0", count: 64), bytes: 1_400_000, ramBytes: 7_000_000,
                                               layers: 3, roundRobin: 1, rate: 32_000) : nil,
                        full: full ? PackRef(packID: "orchestra-full", file: id + ".lgs3", layers: 5, roundRobin: 2, releaseSamples: true,
                                             installBytes: 90_000_000) : nil,
                        fallback: "flute", source: SourceCredit(collection: "VCSL", url: "https://example.org", version: "1", license: "CC0-1.0"),
                        title: id.capitalized, genres: [.lofi], tier: .standard)
    }

    private static let pack = SoundPack(id: "orchestra-full", version: 3, instruments: ["violin", "alto-flute"], downloadBytes: 900_000_000,
                                        installBytes: 1_800_000_000, manifestSha256: String(repeating: "a", count: 64), minAppBuild: 59)

    // MARK: Memory

    @Test func evictionDropsTheLeastRecentlyUsedUnpinnedBanksOnly() {
        let banks = [BankUsage(id: "piano", bytes: 14, lastUse: 5, pinned: true),
                     BankUsage(id: "violin", bytes: 8, lastUse: 1, pinned: false),
                     BankUsage(id: "cello", bytes: 8, lastUse: 3, pinned: false),
                     BankUsage(id: "harp", bytes: 4, lastUse: 2, pinned: false)]
        #expect(InstrumentEviction.plan(banks, incoming: 6, budget: 40) == [])
        #expect(InstrumentEviction.plan(banks, incoming: 10, budget: 40) == ["violin"])
        #expect(InstrumentEviction.plan(banks, incoming: 16, budget: 40) == ["violin", "harp"])
        // The pinned piano never goes: 14 + 26 does not fit 32.
        #expect(InstrumentEviction.plan(banks, incoming: 26, budget: 32) == nil)
    }

    @Test func budgetsFollowTheDeviceMemory() {
        #expect(InstrumentMemory.budget(physicalMemory: 3_000_000_000) == 160_000_000)
        #expect(InstrumentMemory.budget(physicalMemory: 6_000_000_000) == 256_000_000)
        #expect(InstrumentMemory.budget(physicalMemory: 8_000_000_000) == 384_000_000)
        let tight = InstrumentMemory(budgetBytes: 160_000_000, usedBytes: 150_000_000, availableBytes: 400_000_000)
        #expect(tight.allows(8_000_000) && !tight.allows(12_000_000))
        #expect(!InstrumentMemory(budgetBytes: 160_000_000, availableBytes: 355_000_000).allows(8_000_000), "350 MB of headroom stay free")
    }

    @Test func liteVariantsDropRoundRobinThenTheSoftestLayer() {
        let zones = [(pitch: 60, top: 64, variant: 0), (pitch: 60, top: 64, variant: 1), (pitch: 60, top: 127, variant: 0),
                     (pitch: 63, top: 64, variant: 0), (pitch: 63, top: 127, variant: 0), (pitch: 63, top: 127, variant: 1)]
        #expect(InstrumentEviction.liteZones(zones, step: 1) == [0, 2, 3, 4])
        #expect(InstrumentEviction.liteZones(zones, step: 2) == [2, 4])
        let oneLayer = [(pitch: 60, top: 127, variant: 0), (pitch: 64, top: 127, variant: 1)]
        #expect(InstrumentEviction.liteZones(oneLayer, step: 2) == [0], "The last layer always stays")
    }

    // MARK: Tier badges

    @Test func badgesFollowThePackAndTheTierThatPlays() {
        let violin = Self.entry("violin")
        #expect(TierBadgeState.make(violin, downloadBytes: nil, state: nil, tier: .core) == .recording(layers: 3, bytes: 1_400_000),
                "Without a pack source a light version is just a recording")
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .available, tier: .core) == .lightFullAvailable(downloadBytes: 900_000_000))
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .downloading(fraction: 0.42), tier: .core) == .downloading(fraction: 0.42))
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .queued, tier: .core) == .queued)
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .waitingForNetwork(reason: .cellular), tier: .core) == .waitingForWiFi)
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .installing(done: 2, total: 9), tier: .core) == .gettingReady)
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .installed(version: 3), tier: .full) == .full(layers: 5))
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .installed(version: 3), tier: .core) == .lightFullAvailable(downloadBytes: 900_000_000),
                "Installed but not streaming: the badge never claims the full version")
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .updateAvailable(installed: 2, latest: 3), tier: .full) == .updateAvailable)
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .damaged, tier: .core) == .damaged)
        #expect(TierBadgeState.make(violin, downloadBytes: Self.pack.downloadBytes, state: .failed(.network, retryable: true), tier: .core).isError)
        let altoFlute = Self.entry("alto-flute", core: false)
        #expect(TierBadgeState.make(altoFlute, downloadBytes: Self.pack.downloadBytes, state: .available, tier: .fallback) == .downloadToPlay(bytes: 900_000_000))
        #expect(TierBadgeState.make(altoFlute, downloadBytes: Self.pack.downloadBytes, state: .available, tier: .fallback).needsDownload)
        let piano = try! #require(InstrumentCatalog.entry("piano-v2"))
        #expect(TierBadgeState.make(piano, downloadBytes: nil, state: nil, tier: .core) == .recording(layers: 3, bytes: 2_553_179), "The 58 badge: 3 layers")
    }

    @Test func everyBadgeStateHasASymbolOrText() {
        let states: [TierBadgeState] = [.recording(layers: 3, bytes: 1), .lightFullAvailable(downloadBytes: 1), .full(layers: 5),
                                        .downloading(fraction: 0.5), .queued, .waitingForWiFi, .gettingReady, .downloadToPlay(bytes: 1),
                                        .failed, .damaged, .updateAvailable, .model, .synth]
        #expect(states.count == 13)
        #expect(states.filter(\.isError) == [.failed], "Only a failed download is coral")
        #expect(TierBadgeState.lightFullAvailable(downloadBytes: 0).symbol == "circle.lefthalf.filled")
        #expect(TierBadgeState.downloadToPlay(bytes: 0).symbol == "arrow.down.circle")
    }

    @Test func badgesReadTheAvailabilityGroupCBuilds() {
        let violin = Self.entry("violin")
        let fixtures = InstrumentCatalog.Entries(InstrumentCatalog.legacy + [violin])
        InstrumentCatalog.$current.withValue(fixtures) {
            let downloading = InstrumentAvailability(states: ["orchestra-full": .downloading(fraction: 0.5)],
                                                     downloadBytes: ["orchestra-full": 900_000_000], streaming: false)
            #expect(TierBadgeState.make(violin, availability: downloading) == .downloading(fraction: 0.5))
            let installed = InstrumentAvailability(states: ["orchestra-full": .installed(version: 3)], downloadBytes: [:], streaming: true)
            #expect(TierBadgeState.make(violin, availability: installed) == .full(layers: 5), "The resolver answers the tier")
            #expect(TierBadgeState.make(violin, availability: .coreOnly) == .recording(layers: 3, bytes: 1_400_000))
            let known = InstrumentAvailability(states: ["orchestra-full": .available], downloadBytes: ["orchestra-full": 900_000_000], streaming: true)
            #expect(TierBadgeState.make(violin, availability: known) == .lightFullAvailable(downloadBytes: 900_000_000))
        }
    }

    // MARK: Genre (group C's SongGenre, as the browser shelf uses it)

    @Test func theSongGenreComesFromItsBuiltInKit() throws {
        var project = Project.demo()
        let drums = try #require(project.tracks.firstIndex { $0.role == .drums })
        var pads: [Int: SampleAsset] = [:]
        for (pad, asset, _) in try PaletteEngine.kit(.lofi).prefix(4) { pads[pad] = asset }
        project.tracks[drums].padSamples = pads
        #expect(SongGenre.infer(project) == .lofi)
    }

    // MARK: Songs from a newer La Grilla

    @Test func unknownIdsAreNamedOnceForTheNewerVersionBanner() {
        var project = Project.demo()
        #expect(LibraryIDs.unknown(project).isEmpty, "A classic song has nothing to say")
        project.tracks[0].studioSound = "theremin-2031"
        project.tracks[2].studioSound = "piano-v2"
        project.tracks.append(Track(role: .melody))
        project.tracks[3].studioSound = "theremin-2031"
        #expect(LibraryIDs.unknown(project) == ["theremin-2031"])
    }

    // MARK: In-place banks

    @Test func anInPlaceBankIsSealedOrRefusedWithoutTouchingTheBuffer() throws {
        let zone = LGSampleZone3(pitch: 60, velocityTop: 127, variant: 0, kind: 0, offset: 0, frames: 2_048, residentFrames: 2_048,
                                 loopStart: 0, loopEnd: 0, tuneCents: 0, gainDB: 0, fileOffset: 0)
        var filled = 0
        // Group A's kernel (`InstrumentBankBuilder`): the bank is filled in place and sealed.
        let bank = try #require(try PreparedStudioBank.makeInPlace(id: "test-tone", rate: 32_000, zones: [zone], residentFrames: 2_048, flags: 0, layerCount: 1) { pcm in
            for index in pcm.indices { pcm[index] = Int16(truncatingIfNeeded: index * 7) }
            filled = pcm.count
        })
        #expect(filled == 2_048 && bank.frameCount == 2_048 && bank.memoryBytes >= 4_096 && bank.tier == .core)
        // A table the kernel refuses (a lone layer that is not the hardest) builds nothing and writes nothing.
        var soft = zone; soft.velocityTop = 64; filled = 0
        #expect(try PreparedStudioBank.makeInPlace(id: "test-tone", rate: 32_000, zones: [soft], residentFrames: 2_048, flags: 0, layerCount: 1) { pcm in filled = pcm.count } == nil)
        #expect(filled == 0)
        #expect(throws: SampleError.self) {
            _ = try PreparedStudioBank.makeInPlace(id: "Bad Id", rate: 32_000, zones: [zone], residentFrames: 2_048, flags: 0, layerCount: 1) { _ in }
        }
    }
}
