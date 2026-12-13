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
        let mastering = try #require(try await AutoMaster.mastering(for: song))
        #expect(mastering.target == .streaming && mastering.gainDB >= AutoMaster.minimumGainDB, "gain \(mastering.gainDB)")
        var applied = song
        #expect(AutoMaster.apply(mastering, measured: song, to: &applied))
        #expect(applied.mastering != nil && applied.schemaVersion == applied.requiredSchemaVersion)
        #expect(throws: Never.self) { try applied.validate() }
        // Mastered already, or changed while it was measured: nothing happens.
        #expect(!AutoMaster.wants(applied))
        var edited = song
        edited.bpm += 4
        #expect(!AutoMaster.apply(mastering, measured: song, to: &edited) && edited.mastering == nil)
    }
}
