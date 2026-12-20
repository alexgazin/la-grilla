import Testing
import Foundation
@testable import MusicDomain

/// 67 · Generated songs measured −28 to −37 LUFS, 15–20 dB under the music they are compared with;
/// the app's own mastering brings a new song to the streaming target.
@Suite struct Build67AutoMasterTests {
    static func song() throws -> Project {
        let demo = Project.demo()
        let brief = BackingBrief(style: "lofi hip hop", form: .free)
        return try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: demo), brief: brief, project: demo).project
    }

    @Test func aNewSongIsMasteredLouderAndAnEditedOneKeepsItsMix() async throws {
        let song = try Self.song()
        #expect(AutoMaster.wants(song))
        let plan = try #require(try await AutoMaster.plan(for: song))
        let mastering = try #require(plan.mastering)
        #expect(mastering.target == .custom && mastering.customLUFS == AutoMaster.targetLUFS && mastering.gainDB >= AutoMaster.minimumGainDB, "gain \(mastering.gainDB)")
        // 77: the faders come up first (the packs render at about −32 LUFS, more than the master's +18 dB can lift).
        #expect(plan.liftDB >= 3 && plan.liftDB <= 12, "lift \(plan.liftDB)")
        var lifted = song
        AutoMaster.applyLift(plan.liftDB, to: &lifted)
        #expect(lifted.tracks.allSatisfy { $0.gain <= 6 })
        // …and the result sits at the phone level: well above streaming's −14, never at the ceiling's expense.
        let measured = try #require(mastering.measured)
        #expect(measured.integratedLUFS > -13.6 && measured.integratedLUFS <= AutoMaster.targetLUFS + 0.5, "reached \(measured.integratedLUFS) LUFS")
        #expect(measured.truePeakDBTP <= -0.9, "true peak \(measured.truePeakDBTP)")
        var applied = lifted
        #expect(AutoMaster.apply(mastering, measured: lifted, to: &applied))
        #expect(applied.mastering != nil && applied.schemaVersion == applied.requiredSchemaVersion)
        #expect(throws: Never.self) { try applied.validate() }
        // Mastered already, or changed while it was measured: nothing happens.
        #expect(!AutoMaster.wants(applied))
        var edited = lifted
        edited.bpm += 4
        #expect(!AutoMaster.apply(mastering, measured: lifted, to: &edited) && edited.mastering == nil)
    }

    @Test func theLiftStopsAtTheLoudestFaderAndNeverGoesNegative() throws {
        var song = try Self.song()
        // Already at the pre-master level: no lift.
        #expect(AutoMaster.lift(forLUFS: AutoMaster.preMasterLUFS + 3, in: song) == 0)
        // Very quiet: the lift is what the loudest fader still has to give.
        let loudest = song.tracks.filter { !$0.mute && !$0.clips.isEmpty }.map(\.gain).max() ?? -6
        #expect(AutoMaster.lift(forLUFS: -60, in: song) == (6 - loudest * 1.0).rounded(toPlaces: 1))
        for index in song.tracks.indices { song.tracks[index].gain = 6 }
        #expect(AutoMaster.lift(forLUFS: -40, in: song) == 0)
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double { let scale = pow(10.0, Double(places)); return (self * scale).rounded() / scale }
}
