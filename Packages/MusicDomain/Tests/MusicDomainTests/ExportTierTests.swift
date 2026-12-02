import Testing
import Foundation
@testable import MusicDomain

/// 59 · Export never waits silently and never downgrades silently (architect A2, design 4.4): the
/// notice names the light tracks, offers "Download full / Wait / Export now" with Export now as the
/// default, and the receipt records every track's tier.
struct ExportTierTests {
    /// Chords on strings (P07), drums on brushes (P16), a melody on the pack-only didgeridoo (P11).
    static func song() throws -> Project {
        var project = Project.demo()
        try project.addMelody(name: "Lead")
        try project.setInstrument("strings-ensemble", track: 0)
        try project.setKit("kit-brushes")
        try project.setInstrument("didgeridoo", track: 3)
        return project
    }

    @Test func withoutAPackSourceNothingIsSaid() throws {
        try InstrumentFixtures.with {
            let project = try Self.song()
            let notice = ExportTier.plan(project, availability: .coreOnly)
            #expect(!notice.isNeeded && !notice.canDownload && !notice.canWait, "UI tests (--pack-source=none) see nothing new")
            #expect(notice.tiers == [project.tracks[0].id: .core, project.tracks[1].id: .core, project.tracks[3].id: .fallback])
            #expect(ExportTier.choices(notice) == [.exportNow])
            #expect(ExportTier.plan(Project.demo(), availability: .coreOnly) == TierNotice(), "A classic song: nothing at all")
        }
    }

    @Test func lightVersionsOfferTheDownloadAndExportNowStaysTheDefault() throws {
        try InstrumentFixtures.with {
            let project = try Self.song()
            let states: [String: PackState] = ["P07": .available, "P16": .available, "P11": .failed(.network, retryable: true)]
            let availability = InstrumentAvailability(states: states, downloadBytes: ["P07": 129_000_000, "P16": 131_000_000, "P11": 111_000_000], streaming: true)
            let notice = ExportTier.plan(project, availability: availability)
            #expect(notice.lightTracks == [project.tracks[0].id, project.tracks[1].id] && notice.lightInstruments == ["strings-ensemble", "kit-brushes"])
            #expect(notice.standInTracks == [project.tracks[3].id] && notice.standInInstruments == ["didgeridoo"])
            #expect(notice.packsToDownload == ["P07", "P16", "P11"] && notice.downloadBytes == 371_000_000)
            #expect(notice.canDownload && !notice.canWait && notice.progress == nil)
            #expect(ExportTier.choices(notice) == [.downloadFull, .exportNow] && ExportTier.defaultChoice == .exportNow)
            #expect(notice.instruments == ["strings-ensemble", "kit-brushes", "didgeridoo"])
            // The same notice drives the studio banner.
            #expect(InstrumentResolver.notice(project, availability: availability) == notice)
        }
    }

    @Test func waitIsOfferedOnlyWhileAPackIsUnderWay() throws {
        try InstrumentFixtures.with {
            let project = try Self.song()
            let states: [String: PackState] = ["P07": .downloading(fraction: 0.5), "P16": .installing(done: 1, total: 2), "P11": .installed(version: 1)]
            let availability = InstrumentAvailability(states: states, downloadBytes: ["P07": 1, "P16": 2], streaming: true)
            let notice = ExportTier.plan(project, availability: availability)
            #expect(notice.tiers[project.tracks[3].id] == .full, "An installed pack streams the full version")
            #expect(notice.packsInProgress == ["P07", "P16"] && notice.packsToDownload.isEmpty && notice.downloadBytes == 0)
            #expect(notice.canWait && !notice.canDownload && ExportTier.choices(notice) == [.wait, .exportNow])
            // Download 80 %, check 10 %, install 10 %: (0.4 + 0.95) / 2.
            #expect(abs((notice.progress ?? 0) - 0.675) < 1e-9)
            #expect(abs(ExportTier.fraction(.verifying(fraction: 0.5)) - 0.85) < 1e-9 && ExportTier.fraction(.queued) == 0 && ExportTier.fraction(.installed(version: 1)) == 1)
            #expect(ExportTier.fraction(.downloading(fraction: .nan)) == 0 && ExportTier.fraction(.installing(done: 0, total: 0)) == 0.9)
        }
    }

    @Test func installedAndStreamingMeansFullAndNoNotice() throws {
        try InstrumentFixtures.with {
            let project = try Self.song()
            let states: [String: PackState] = ["P07": .installed(version: 1), "P16": .updateAvailable(installed: 1, latest: 2), "P11": .installed(version: 1)]
            let notice = ExportTier.plan(project, availability: InstrumentAvailability(states: states, streaming: true))
            #expect(!notice.isNeeded && Set(notice.tiers.values) == [.full])
            // Installed but no stream engine (or too little memory): core, and downloading cannot help.
            let held = ExportTier.plan(project, availability: InstrumentAvailability(states: states, streaming: false))
            #expect(!held.isNeeded && held.tiers[project.tracks[0].id] == .core && held.tiers[project.tracks[3].id] == .fallback)
        }
    }

    @Test func midiAndTheProjectGetNoNoticeButTheTiersStay() throws {
        try InstrumentFixtures.with {
            let project = try Self.song()
            let availability = InstrumentAvailability(states: ["P07": .available], streaming: true)
            let midi = ExportTier.plan(project, availability: availability, audio: false)
            #expect(!midi.isNeeded && midi.packsToDownload.isEmpty && midi.tiers.count == 3)
        }
    }

    @Test func exportAfterDownloadStartsWhenEveryPackPlays() {
        let waiting = InstrumentAvailability(states: ["P07": .downloading(fraction: 0.25), "P16": .installed(version: 1)], streaming: true)
        guard case .waiting(let progress) = ExportTier.wait(for: ["P07", "P16"], availability: waiting) else { Issue.record("Not waiting"); return }
        #expect(abs(progress - 0.6) < 1e-9)
        let ready = InstrumentAvailability(states: ["P07": .installed(version: 1), "P16": .installed(version: 1)], streaming: true)
        #expect(ExportTier.wait(for: ["P07", "P16"], availability: ready) == .ready)
        let offline = InstrumentAvailability(states: ["P07": .waitingForNetwork(reason: .offline)], streaming: true)
        #expect(ExportTier.wait(for: ["P07"], availability: offline) == .waiting(progress: 0), "Offline: it resumes on its own")
        let systemPaused = InstrumentAvailability(states: ["P07": .paused(byUser: false)], streaming: true)
        #expect(ExportTier.wait(for: ["P07"], availability: systemPaused) == .waiting(progress: 0))
        for stop in [PackState.failed(.integrity, retryable: true), .damaged, .available, .needsStorage(bytes: 9), .paused(byUser: true)] {
            let stopped = InstrumentAvailability(states: ["P07": stop, "P16": .installed(version: 1)], streaming: true)
            #expect(ExportTier.wait(for: ["P07", "P16"], availability: stopped) == .stopped(packs: ["P07"]), "\(stop)")
        }
        #expect(ExportTier.wait(for: ["P99"], availability: ready) == .stopped(packs: ["P99"]), "A pack no source knows cannot arrive")
        #expect(ExportTier.wait(for: [], availability: ready) == .ready)
    }
}
