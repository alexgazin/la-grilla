import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 61 · Mastering 2.0 (BUILD61_ARCHITECT §A5, §B3): the targets' numbers, one glue value with two entry points, the
/// measurement's stamp, the two-pass gain, the attenuate-only match, the settings the kernel receives, the advice,
/// the UI fixtures, and the whole path on real renders: "Measure the whole song" → a proposal per target → an export
/// that lands within ±0.5 LU of the target, under −1 dBTP, at the loudness the proposal predicted.
struct Mastering2Tests {
    @Test func targetsHaveTheirNumbers() {
        #expect(Mastering.Target.offered == [.streaming, .appleMusic, .club, .podcast])
        #expect(Mastering.Target.offered.map { $0.lufs } == [-14, -16, -9, -16])
        #expect(Mastering.Target.custom.lufs == nil)
        for classic in MasterTarget.allCases {
            #expect(Mastering.Target(classic).classic == classic && Mastering.Target(classic).lufs == classic.lufs)
        }
        #expect(MasterTarget.podcast.lufs == -16)
        #expect(Mastering(target: .custom, customLUFS: -11).targetLUFS == -11)
        #expect(Mastering.suggested(for: .club).glue == .medium && Mastering.suggested(for: .podcast).glue == .soft)
        #expect(Mastering.Target.offered.allSatisfy { Mastering.suggested(for: $0).ceilingDBTP == -1 && Mastering.suggested(for: $0).bassMono })
        #expect(throws: Never.self) { try Mastering.suggested(for: .club).validate() }
    }

    @Test func oneGlueValueTwoEntryPoints() {
        var song = Project.demo()
        song.studioMix = StudioMix(room: .little, glue: false)
        #expect(!song.masterGlueOn)
        song.setMasterGlue(true)
        #expect(song.studioMix?.glue == true && song.mastering == nil && song.masterGlueOn)
        song.mastering = Mastering(glue: .dense)
        #expect(song.masterGlueOn)
        song.setMasterGlue(false)
        #expect(song.mastering?.glue == .off && song.studioMix?.glue == true && !song.masterGlueOn, "With mastering the toggle edits mastering.glue")
        song.setMasterGlue(true)
        #expect(song.mastering?.glue == .soft)
        song.setMasterGlue(true)
        #expect(song.mastering?.glue == .soft, "Already on: unchanged")
    }

    @Test func theMeasurementIsStampedWithTheRevision() {
        var song = Project.demo()
        song.revision = 12
        var mastering = Mastering()
        #expect(mastering.needsMeasuring(in: song))
        mastering.measured = MasteringMeasurement(revision: 12, integratedLUFS: -14, truePeakDBTP: -1.4, loudnessRange: 5, correlation: 0.7, loudestTick: 0, matchDB: 4)
        #expect(!mastering.needsMeasuring(in: song))
        #expect(mastering.measured?.beforeLUFS == -18)
        song.revision = 13
        #expect(mastering.needsMeasuring(in: song), "An edit after the measurement: Measure again")
    }

    @Test func twoPassGainMath() {
        #expect(MasteringGain.first(target: -14, before: -20) == 6)
        #expect(MasteringGain.first(target: -9, before: -40) == 18, "Within the stage's range")
        #expect(MasteringGain.first(target: -14, before: 0) == -12)
        #expect(MasteringGain.first(target: -14, before: -.infinity) == 0)
        #expect(abs(MasteringGain.corrected(6, target: -14, measured: -14.8) - 6.8) < 1e-9)
        #expect(MasteringGain.corrected(6, target: -14, measured: .nan) == 6)
        #expect(MasteringGain.settled(target: -14, measured: -14.2) && !MasteringGain.settled(target: -14, measured: -14.4))
    }

    @Test func theMatchOnlyAttenuates() {
        let louderB = MasteringAudition.gains(matchDB: 6)
        #expect(louderB.a == 1 && abs(louderB.b - pow(10, -6.0 / 20)) < 1e-12)
        let louderA = MasteringAudition.gains(matchDB: -3)
        #expect(louderA.b == 1 && abs(louderA.a - pow(10, -3.0 / 20)) < 1e-12)
        for match in stride(from: -30.0, through: 30, by: 2.5) {
            let g = MasteringAudition.gains(matchDB: match)
            #expect(g.a <= 1 && g.b <= 1)
        }
        #expect(MasteringAudition.matchDB(after: -14, before: -20) == 6)
        #expect(MasteringAudition.matchDB(after: -14, before: -.infinity) == 0)
        #expect(MasteringAudition.matchDB(after: 0, before: -60) == 24)
    }

    @Test func theKernelReceivesTheSetting() throws {
        var mastering = Mastering(target: .club, glue: .dense, width: 1.2, bassMono: true, character: .warm, characterAmount: 0.5, gainDB: 7.5)
        let s = mastering.kernelSettings(faderDB: -3)
        #expect(s.enabled == 1 && s.lowHz == 120 && s.highHz == 4000 && s.bassMono == 1 && s.faderDB == -3 && s.ceilingDBTP == -1 && s.gainDB == 7.5)
        #expect(s.ratio.0 == 3 && s.ratio.2 == 3 && s.thresholdDB.1 == 6 && s.attackMs.2 == 5)
        #expect(abs(s.lowShelfDB - 1) < 1e-6 && s.midDB == 0 && abs(s.highShelfDB + 1.25) < 1e-6 && abs(s.width - 1.2) < 1e-6)
        mastering.glue = .off
        #expect(mastering.kernelSettings(faderDB: 0).ratio == (1, 1, 1))
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        var song = Project.demo()
        // A song without mastering sends a disabled setting: the limiter stays the master's look-ahead.
        #expect(song.applyMastering(to: kernel) && lg_master_latency(kernel) == lg_limiter_latency(kernel))
        song.mastering = mastering
        #expect(song.applyMastering(to: kernel))
        #expect(lg_master_latency(kernel) == 8 + 16 + 48_000 / 500, "The true-peak stage replaces the limiter")
        #expect(song.applyMastering(to: kernel, includeMaster: false) && lg_master_latency(kernel) == lg_limiter_latency(kernel), "Stems: no mastering")
        for target in Mastering.Target.offered {
            for glue in Mastering.Glue.allCases {
                for character in Mastering.Character.allCases {
                    var setting = Mastering.suggested(for: target)
                    setting.glue = glue; setting.character = character; setting.characterAmount = 1; setting.width = 1.5; setting.gainDB = 18
                    var settings = setting.kernelSettings(faderDB: 6)
                    #expect(lg_master2(kernel, &settings) == 1, "\(target) \(glue) \(character)")
                }
            }
        }
    }

    @Test func adviceInOrder() {
        func report(_ lufs: Double, correlation: Double = 0.5) -> LoudnessReport {
            LoudnessReport(integratedLUFS: lufs, truePeakDBTP: -1.4, loudnessRange: 6, correlation: correlation, samplePeakDBFS: -1.5, loudestTick: 0)
        }
        #expect(MasteringPlanner.advice(gain: 3, tooLoud: false, after: report(-.infinity)) == .silent)
        #expect(MasteringPlanner.advice(gain: 3, tooLoud: true, after: report(-10, correlation: -0.3)) == .tooLoud)
        #expect(MasteringPlanner.advice(gain: 12, tooLoud: false, after: report(-14, correlation: -0.3)) == .mono)
        #expect(MasteringPlanner.advice(gain: 12, tooLoud: false, after: report(-14)) == .quiet)
        #expect(MasteringPlanner.advice(gain: 0.3, tooLoud: false, after: report(-14)) == .ready)
        #expect(MasteringPlanner.advice(gain: 2.8, tooLoud: false, after: report(-14)) == .louder)
        #expect(MasteringPlanner.advice(gain: -2, tooLoud: false, after: report(-14)) == .quieter)
        #expect(report(-14).dynamics == .lively)
        #expect(LoudnessReport(integratedLUFS: -9, truePeakDBTP: -1, loudnessRange: 3, correlation: 1, samplePeakDBFS: -1, loudestTick: 0).dynamics == .dense)
        #expect(LoudnessReport(integratedLUFS: -20, truePeakDBTP: -1, loudnessRange: 12, correlation: 1, samplePeakDBFS: -1, loudestTick: 0).dynamics == .veryDynamic)
    }

    /// `--master-fixture`: the UI tests' songs give the design's advice without rendering (design §5.9).
    @Test func uiFixturesGiveTheDesignsAdvice() throws {
        func propose(_ fixture: MasteringFixture, _ target: Mastering.Target, change: (inout Mastering) -> Void = { _ in }) throws -> MasteringProposal {
            var setting = Mastering.suggested(for: target)
            change(&setting)
            return try MasteringPlanner.propose(setting, source: fixture.source(revision: 3, bpm: 120, lengthTicks: 32 * barTicks, faderDB: -3))
        }
        let quiet = try propose(.quiet, .podcast)
        #expect(quiet.advice == .quiet && abs(quiet.after.integratedLUFS + 16) <= 0.5 && quiet.mastering.measured?.revision == 3)
        let club = try propose(.loud, .club)
        #expect(club.advice == .tooLoud && club.squeezeDB <= 6.05 && club.after.integratedLUFS < -9.5 && club.wantedGainDB > club.mastering.gainDB)
        let streaming = try propose(.loud, .streaming)
        #expect(streaming.advice != .tooLoud)
        var wide = try propose(.widePhase, .streaming) { $0.bassMono = false }
        #expect(wide.advice == .mono)
        wide = try propose(.widePhase, .streaming) { $0.bassMono = true }
        #expect(wide.advice != .mono, "Bass always centred changes the advice")
        #expect(try propose(.silent, .streaming).advice == .silent)
        #expect(MasteringFixture(rawValue: "wide-phase") == .widePhase)
    }

    @Test func theLoudestEightBars() {
        // 120 BPM: a bar is 2 s, 20 blocks of 100 ms; bars 10…17 are 10× louder.
        var blocks = [Float](repeating: 0.001, count: 32 * 20)
        for bar in 10..<18 { for block in 0..<20 { blocks[bar * 20 + block] = 0.01 } }
        #expect(LoudnessAnalysis.loudestTick(blocks: blocks, blockSeconds: 0.1, bpm: 120, lengthTicks: 32 * barTicks) == 10 * barTicks)
        #expect(LoudnessAnalysis.loudestTick(blocks: blocks, blockSeconds: 0.1, bpm: 120, lengthTicks: 8 * barTicks) == 0, "A short song: the start")
    }

    @Test func tweaksSpeakToMasteringWhileItIsOn() {
        var song = Project.demo()
        song.mastering = Mastering(character: .neutral, characterAmount: 0.5, gainDB: 4)
        MasterTweak.brighter.apply(to: &song)
        #expect(song.mastering?.character == .bright && song.masterEQ == nil)
        MasterTweak.brighter.apply(to: &song)
        #expect(song.mastering?.characterAmount == 0.75)
        MasterTweak.warmer.apply(to: &song)
        #expect(song.mastering?.character == .warm && song.mastering?.characterAmount == 0.5)
        let master = song.master
        MasterTweak.louder.apply(to: &song)
        #expect(song.mastering?.gainDB == 5 && song.master == master)
        for _ in 0..<30 { MasterTweak.louder.apply(to: &song) }
        #expect(song.mastering?.gainDB == 18)
        MasterTweak.quieter.apply(to: &song)
        #expect(song.mastering?.gainDB == 17)
        var classic = Project.demo()
        MasterTweak.louder.apply(to: &classic)
        #expect(classic.mastering == nil && classic.master == Project.demo().master + 1.5, "Without mastering: the 61 words as before")
    }

    /// The whole path on real renders: measure once, propose per target, export. The export lands within ±0.5 LU of
    /// the target, under −1 dBTP, at the loudness the proposal predicted (the planner runs the kernel's own stage).
    @Test func measureProposeAndExportReachEachTarget() async throws {
        var song = Project.demo()
        song.master = -1
        song.revision = 5
        for index in song.tracks.indices { song.tracks[index].gain = 6 }
        let source = try await MasteringMeasure.measure(song)
        defer { source.discard() }
        #expect(source.before.integratedLUFS < -12 && source.before.integratedLUFS > -30 && source.revision == 5, "\(source.before.integratedLUFS)")
        #expect(source.masterInput.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        for target in [Mastering.Target.streaming, .club, .podcast] {
            let proposal = try MasteringPlanner.propose(.suggested(for: target), source: source)
            let lufs = proposal.after.integratedLUFS, goal = target.lufs!
            // A target the gain range or the squeeze limit cannot reach says so (too loud, or a quiet song lifted 18 dB).
            let reachable = proposal.advice != .tooLoud && proposal.mastering.gainDB < Mastering.gainRange.upperBound
            if reachable { #expect(abs(lufs - goal) <= 0.5, "\(target): \(lufs) LUFS, gain \(proposal.mastering.gainDB), before \(source.before.integratedLUFS)") }
            #expect(proposal.after.truePeakDBTP <= -1.0)
            var mastered = song
            mastered.mastering = proposal.mastering
            mastered.normalizeSchema()
            try mastered.validate()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("mastering-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            _ = try await OfflineRenderer.render(mastered, to: url, settings: WAVSettings(sampleRate: 48_000, bitDepth: 24, dither: false))
            let wav = try LoudnessMeter.readWAV(url)
            let exported = LoudnessMeter.measure(channels: wav.channels, rate: wav.rate).integratedLUFS
            #expect(abs(exported - lufs) <= 0.1, "\(target): the export measures \(exported), the proposal said \(lufs)")
            if reachable { #expect(abs(exported - goal) <= 0.5) }
            let exportedPeak = LoudnessMeter.truePeakDBTP(channels: wav.channels)
            #expect(exportedPeak <= -1.0)
            print(String(format: "mastering: %@ target %.0f: proposal %.2f LUFS, export %.2f LUFS, %.2f dBTP, gain %+.2f dB, squeeze %.1f dB, %@",
                         target.rawValue, goal, lufs, exported, exportedPeak, proposal.mastering.gainDB, proposal.squeezeDB, proposal.advice.rawValue))
            #expect(abs(proposal.matchDB - (lufs - source.before.integratedLUFS)) < 1e-9)
        }
        // Without mastering the song exports exactly as before (the stage never engages).
        let plainURL = FileManager.default.temporaryDirectory.appendingPathComponent("mastering-plain-\(UUID().uuidString).wav")
        let againURL = FileManager.default.temporaryDirectory.appendingPathComponent("mastering-again-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: plainURL); try? FileManager.default.removeItem(at: againURL) }
        _ = try await OfflineRenderer.render(song, to: plainURL)
        var undone = song
        undone.mastering = Mastering.suggested(for: .club)
        undone.mastering = nil
        _ = try await OfflineRenderer.render(undone, to: againURL)
        #expect(try Data(contentsOf: plainURL) == Data(contentsOf: againURL))
    }
}
