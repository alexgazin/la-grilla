import Testing
import Foundation
@testable import MusicDomain

/// 65 · Tester feedback on build 64: the overdrive guitar still sounded like a bayan. Build 64 fixed
/// its tables in `electric-guitars-full` v2, but a musician with v1 installed kept playing v1 until
/// they found the Update button. Now an installed version too old for an instrument plays its core
/// (rebuilt with the fixed tables), the song says the full version needs the update, and an update
/// that fixes an instrument starts on its own on Wi-Fi with room for it. The shipped catalog.
struct Build65PackUpdateTests {
    static let guitars = SoundPack(id: "electric-guitars-full", version: 2,
                                   instruments: ["electric-clean", "electric-muted", "archtop-guitar", "hollowbody-guitar", "electric-di"],
                                   downloadBytes: 159_160_320, installBytes: 917_156_158, manifestSha256: "", minAppBuild: 59)
    static let world = SoundPack(id: "world-full", version: 2, instruments: ["concert-harp", "strumstick", "hang"],
                                 downloadBytes: 53_647_360, installBytes: 311_826_400, manifestSha256: "", minAppBuild: 59)
    /// An update that changes nothing about how its instruments play.
    static let keys = SoundPack(id: "keys-full", version: 2, instruments: ["rhodes"], downloadBytes: 240_000_000,
                                installBytes: 460_000_000, manifestSha256: "", minAppBuild: 59)
    static let wifi = PackContext(freeBytes: 50_000_000_000)

    static func availability(_ states: [String: PackState]) -> InstrumentAvailability {
        InstrumentAvailability(states: states, downloadBytes: [guitars.id: guitars.downloadBytes, world.id: world.downloadBytes], streaming: true)
    }

    static func song(_ ids: [String]) throws -> Project {
        var project = Project.demo()
        for (offset, id) in ids.enumerated() {
            if offset == 0 { try project.setInstrument(id, track: 0) } else { try project.addMelody(); try project.setInstrument(id, track: project.tracks.count - 1) }
        }
        return project
    }

    /// The machine after the launch check found `pack` installed at `version`.
    static func launched(_ pack: SoundPack, installed version: Int) -> PackMachine {
        var machine = PackMachine()
        _ = machine.send(.reconciled(installedVersion: version, healthy: true), to: pack, context: wifi)
        return machine
    }

    // MARK: What plays

    @Test func anOlderInstallPlaysTheFixedCoreOfTheInstrumentsItPlaysWrong() {
        for id in ["archtop-guitar", "hang", "strumstick"] {
            #expect(InstrumentCatalog.entry(id)?.core != nil && InstrumentCatalog.entry(id)?.full != nil, "\(id) has both versions")
        }
        let old = Self.availability([Self.guitars.id: .updateAvailable(installed: 1, latest: 2), Self.world.id: .installed(version: 1)])
        #expect(InstrumentResolver.resolve("archtop-guitar", availability: old)?.tier == .core, "The bayan of v1 is gone at once")
        #expect(InstrumentResolver.resolve("archtop-guitar", availability: old)?.tier == .core)
        #expect(InstrumentResolver.resolve("hang", availability: old)?.tier == .core)
        #expect(InstrumentResolver.resolve("hollowbody-guitar", availability: old)?.tier == .full, "The pack's other instruments keep their full version")
        #expect(InstrumentResolver.resolve("strumstick", availability: old)?.tier == .full)
        let new = Self.availability([Self.guitars.id: .installed(version: 2), Self.world.id: .installed(version: 2)])
        for id in ["archtop-guitar", "hang", "hollowbody-guitar"] {
            #expect(InstrumentResolver.resolve(id, availability: new) == InstrumentResolution(id: id, tier: .full, packID: InstrumentCatalog.entry(id)?.full?.packID, packVersion: 2))
        }
        #expect(InstrumentResolver.fixes(Self.guitars, installed: 1, latest: 2) && InstrumentResolver.fixes(Self.world, installed: 1, latest: 2))
        #expect(!InstrumentResolver.fixes(Self.guitars, installed: 2, latest: 3) && !InstrumentResolver.fixes(Self.keys, installed: 1, latest: 2))
    }

    @Test func theSongSaysTheFullVersionNeedsTheUpdate() throws {
        let project = try Self.song(["archtop-guitar", "hollowbody-guitar"])
        let archtop = project.tracks[0].id, hollowbody = project.tracks[project.tracks.count - 1].id
        let waiting = InstrumentResolver.notice(project, availability: Self.availability([Self.guitars.id: .updateAvailable(installed: 1, latest: 2)]))
        #expect(waiting.lightTracks == [archtop] && waiting.lightInstruments == ["archtop-guitar"])
        #expect(waiting.tiers[hollowbody] == .full)
        #expect(waiting.packsToDownload == [Self.guitars.id] && waiting.downloadBytes == Self.guitars.downloadBytes && waiting.canDownload)
        #expect(ExportTier.choices(waiting) == [.downloadFull, .exportNow])
        // While the update downloads, v1 keeps playing the hollowbody; the archtop waits for v2.
        var machine = Self.launched(Self.guitars, installed: 1)
        _ = machine.send(.download, to: Self.guitars, context: Self.wifi)
        let downloading = machine.instrumentAvailability(for: [Self.guitars], streaming: true)
        #expect(InstrumentResolver.resolve("hollowbody-guitar", availability: downloading)?.tier == .full)
        let during = InstrumentResolver.notice(project, availability: downloading)
        #expect(during.lightTracks == [archtop] && during.packsInProgress == [Self.guitars.id] && during.packsToDownload.isEmpty && during.canWait)
        // No newer version known (offline, no list): light, and nothing to download.
        let offline = InstrumentResolver.notice(project, availability: Self.availability([Self.guitars.id: .installed(version: 1)]))
        #expect(offline.lightTracks == [archtop] && offline.packsToDownload.isEmpty && offline.packsInProgress.isEmpty)
        // Up to date: nothing to say.
        #expect(!InstrumentResolver.notice(project, availability: Self.availability([Self.guitars.id: .installed(version: 2)])).isNeeded)
    }

    @Test func theBadgeSaysLightWithTheFullVersionToGet() throws {
        let entry = try #require(InstrumentCatalog.entry("archtop-guitar"))
        let old = Self.availability([Self.guitars.id: .updateAvailable(installed: 1, latest: 2)])
        #expect(TierBadgeState.make(entry, availability: old) == .lightFullAvailable(downloadBytes: Self.guitars.downloadBytes))
        let hollowbody = try #require(InstrumentCatalog.entry("hollowbody-guitar"))
        #expect(TierBadgeState.make(hollowbody, availability: old) == .updateAvailable, "Full v1 plays: the update is offered")
    }

    /// 84: twenty-four instruments more (the finger bass of `basses-full` v6 an octave too low, the solo cello of
    /// `strings-full` v3 an octave too high, a silent soft marimba). An instrument on the list needs a bundled recording to
    /// play meanwhile and an update to wait for: the version it names is in the pack list of the repository. The brush kit
    /// and the plucked solo violin are not on it: the bundled ones play most drums 8 to 14 dB louder than the installed pack
    /// and the violin's notes up to medium strength 16 dB, and a finished song would hear that more than what the updates
    /// mend. The violin's update still comes on its own: the solo cello is in the same pack.
    @Test func everyInstrumentOnTheListPlaysItsCoreUntilAnUpdateThatExists() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/Instruments/packs.json")
            .standardizedFileURL
        let packs = try PackCatalog.decode(Data(contentsOf: file)).packs
        #expect(InstrumentResolver.tablesSince.count >= 26)
        #expect(InstrumentResolver.tablesSince["kit-brushes"] == nil && packs.contains { $0.id == "kit-brushes-full" && $0.version >= 2 })
        #expect(InstrumentResolver.tablesSince["violin-solo-pizz"] == nil && packs.contains { $0.id == "strings-full" && $0.instruments.contains("violin-solo-pizz") })
        for (id, since) in InstrumentResolver.tablesSince {
            let entry = try #require(InstrumentCatalog.entry(id), "\(id)")
            let full = try #require(entry.full, "\(id) has a pack")
            #expect(entry.core != nil, "\(id): without a core it would play as another instrument")
            let pack = try #require(packs.first { $0.id == full.packID }, "\(id): \(full.packID)")
            #expect(pack.instruments.contains(id) && since > 1 && pack.version >= since, "\(id): \(pack.id) is at v\(pack.version)")
            #expect(InstrumentResolver.fixes(pack, installed: since - 1, latest: pack.version), "\(id): its update starts on its own")
            let old = InstrumentAvailability(states: [pack.id: .updateAvailable(installed: since - 1, latest: since)], streaming: true)
            let new = InstrumentAvailability(states: [pack.id: .installed(version: since)], streaming: true)
            #expect(InstrumentResolver.resolve(id, availability: old)?.tier == .core && InstrumentResolver.resolve(id, availability: new)?.tier == .full, "\(id)")
        }
    }

    // MARK: The update comes on its own

    @Test func aFixingUpdateStartsOnWiFiWithRoomForIt() {
        var machine = Self.launched(Self.guitars, installed: 1)
        #expect(machine.state(of: Self.guitars.id) == .updateAvailable(installed: 1, latest: 2))
        let effects = machine.send(.autoUpdate, to: Self.guitars, context: Self.wifi)
        #expect(effects.contains(.startDownload(Self.guitars.id)), "\(effects)")
        #expect(machine.state(of: Self.guitars.id) == .downloading(fraction: 0))
        #expect(machine.availability(streaming: true).installedPacks[Self.guitars.id] == 1, "v1 keeps playing while v2 downloads")
        // Through the usual path to installed v2, which plays full.
        _ = machine.send(.transfer(.finished(PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:]))), to: Self.guitars, context: Self.wifi)
        _ = machine.send(.verified(fraction: 1), to: Self.guitars, context: Self.wifi)
        let done = machine.send(.installed(done: 6, total: 6), to: Self.guitars, context: Self.wifi)
        #expect(done.contains(.notifyReady(Self.guitars.id)) && machine.state(of: Self.guitars.id) == .installed(version: 2))
        let availability = machine.instrumentAvailability(for: [Self.guitars], streaming: true)
        #expect(InstrumentResolver.resolve("archtop-guitar", availability: availability)?.tier == .full)
        // Again: nothing to do.
        #expect(machine.send(.autoUpdate, to: Self.guitars, context: Self.wifi).isEmpty)
    }

    @Test func itNeverAsksNeverUsesCellularUnasked() {
        let cellular = PackContext(freeBytes: Self.wifi.freeBytes, expensive: true)
        let lowData = PackContext(freeBytes: Self.wifi.freeBytes, constrained: true, cellular: .allow)
        let offline = PackContext(freeBytes: Self.wifi.freeBytes, online: false)
        let full = PackContext(freeBytes: 100_000_000)
        for context in [cellular, lowData, offline, full, PackContext(freeBytes: Self.wifi.freeBytes, appBuild: 58)] {
            var machine = Self.launched(Self.guitars, installed: 1)
            #expect(machine.send(.autoUpdate, to: Self.guitars, context: context).isEmpty, "\(context)")
            #expect(machine.state(of: Self.guitars.id) == .updateAvailable(installed: 1, latest: 2), "No prompt, no waiting state: \(context)")
        }
        // The musician allows cellular downloads: it goes.
        var allowed = Self.launched(Self.guitars, installed: 1)
        #expect(allowed.send(.autoUpdate, to: Self.guitars, context: PackContext(freeBytes: Self.wifi.freeBytes, expensive: true, cellular: .allow)).contains(.startDownload(Self.guitars.id)))
        // Back on Wi-Fi it starts.
        var later = Self.launched(Self.guitars, installed: 1)
        _ = later.send(.autoUpdate, to: Self.guitars, context: cellular)
        #expect(later.send(.networkChanged, to: Self.guitars, context: Self.wifi).contains(.startDownload(Self.guitars.id)))
    }

    @Test func onlyAFixingUpdateTheMusicianDidNotCancel() {
        // An update that fixes nothing waits for the Update button, as before.
        var keys = Self.launched(Self.keys, installed: 1)
        #expect(keys.state(of: Self.keys.id) == .updateAvailable(installed: 1, latest: 2))
        #expect(keys.send(.autoUpdate, to: Self.keys, context: Self.wifi).isEmpty && keys.send(.networkChanged, to: Self.keys, context: Self.wifi).isEmpty)
        // A cancelled update is the musician's to start; the button still does.
        var machine = Self.launched(Self.world, installed: 1)
        _ = machine.send(.autoUpdate, to: Self.world, context: Self.wifi)
        _ = machine.send(.cancel, to: Self.world, context: Self.wifi)
        #expect(machine.state(of: Self.world.id) == .updateAvailable(installed: 1, latest: 2) && machine.declinedUpdates == [Self.world.id: 2])
        #expect(machine.send(.autoUpdate, to: Self.world, context: Self.wifi).isEmpty)
        #expect(machine.send(.download, to: Self.world, context: Self.wifi).contains(.startDownload(Self.world.id)))
        // The app keeps the list across launches; a newer version is offered on its own again.
        var relaunched = Self.launched(Self.world, installed: 1)
        relaunched.remember(declined: [Self.world.id: 2])
        #expect(relaunched.send(.autoUpdate, to: Self.world, context: Self.wifi).isEmpty)
        let v3 = SoundPack(id: Self.world.id, version: 3, instruments: Self.world.instruments, downloadBytes: Self.world.downloadBytes,
                           installBytes: Self.world.installBytes, manifestSha256: "", minAppBuild: 59)
        var newer = Self.launched(v3, installed: 1)
        newer.remember(declined: [Self.world.id: 2])
        #expect(newer.send(.autoUpdate, to: v3, context: Self.wifi).contains(.startDownload(Self.world.id)))
    }
}
