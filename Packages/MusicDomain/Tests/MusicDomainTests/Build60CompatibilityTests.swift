import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 60 · Songs made before 60 stay exactly as they were (architect B2 `Build60CompatibilityTests`, B3):
/// the 57/58/59 goldens keep their JSON and WAV bytes through the 60 audio path (`lg_audio_submit2`
/// with all-zero strips), schema 15/16 songs write no 60 key, the schema-17 rule, a build-59 reader
/// refusing a 60 vocal song, and 59 songs with the studio on keeping dry audio lanes.
struct Build60CompatibilityTests {
    static let folder59 = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Build59Golden")

    @Test func the59GoldenSongsSendDryLanesAndKeepTheirSavedBytes() throws {
        try InstrumentFixtures.with {
            for song in try Golden59.songs() {
                let plan = AudioTrackKernel.plan(song.project)
                #expect(!plan.usesAudio2, "\(song.name) sends only the 54 layout")
                #expect(plan.lanes.allSatisfy { $0.strip.isDry } && plan.clips.allSatisfy { !$0.usesAudio2 })
                #expect(!song.project.usesAudio2 && song.project.requiredSchemaVersion == song.project.schemaVersion)
                #expect(try Build60ContractTests.keys60(song.project).isEmpty)
            }
            // The saved songs are byte-identical to the stored 59 golden (the format of
            // `Build59GoldenTests.build59SongsSaveTheSameFile`).
            let stored = try String(contentsOf: Self.folder59.appendingPathComponent("projects.json"), encoding: .utf8)
            let songs = try Golden59.songs()
            var lines = ["{"]
            for (index, song) in songs.enumerated() {
                let name = String(decoding: try JSONEncoder().encode(song.name), as: UTF8.self)
                lines.append("\(name): " + (try Golden59.normalizedJSON(song.project)) + (index + 1 < songs.count ? "," : ""))
            }
            lines.append("}")
            #expect(stored == lines.joined(separator: "\n") + "\n", "the 59 golden songs save the same file")
        }
    }

    /// 59 songs with the studio on: the audio lanes never reached the room, so they stay dry, and the
    /// WAV equals the stored 59 golden on this platform through the 60 submit.
    @Test func a59SongWithTheStudioOnKeepsDryAudioLanesAndItsWAV() async throws {
        try await InstrumentFixtures.with {
            let project = try Golden59.audio()
            #expect(project.studioMix != nil && project.audioTracks?.count == 3)
            for index in project.audioTracks!.indices { #expect(project.roomSend(audioTrack: index) == 0) }
            let manifest = try GoldenAudio.Manifest.read(Self.folder59.appendingPathComponent("audio.json"))
            let library = try Golden59.library()
            let takes = try Golden59.takes()
            for (name, range) in [("audio-54-studio", 0..<4 * barTicks), ("audio-54-studio-range", barTicks + 480..<3 * barTicks)] {
                let result = try await Golden59.render(project, range: range, library: library, takes: takes)
                let entry = try #require(manifest.renders[name])
                #expect(entry.frames == result.frames)
                if let expected = entry.sha256[GoldenAudio.platform] { #expect(expected == result.sha256, "\(name): the 59 WAV through the 60 submit") }
                #expect(GoldenAudio.envelopesMatch(entry.envelope, result.envelope))
            }
            // The same song with a 60 track field turns its room on only for that track.
            var sixty = project
            sixty.audioTracks![0].sends = AudioSends()
            #expect(sixty.roomSend(audioTrack: 0) == 0.18 && sixty.roomSend(audioTrack: 1) == 0 && sixty.requiredSchemaVersion == 17)
        }
    }

    @Test func classicSongsKeepSchemas15And16AndTheRaisedLimitsOnlyMove17() throws {
        for project in try Build60ContractTests.classicSongs() {
            #expect(!project.usesAudio2 && project.requiredSchemaVersion == (project.hasAudioTracks ? 16 : 15))
            #expect(try Build60ContractTests.keys60(project).isEmpty)
            #expect(try ProjectDocument.decode(JSONEncoder().encode(project)) == project)
        }
        // The editing limits rose; the schema-16 limits still decide when a song needs 17.
        var project = try Golden59.audio()
        _ = try AudioTrackEditing.addTrack(named: "Fourth", to: &project)
        #expect(project.schemaVersion == 16 && project.audioTracks!.count == 4)
        _ = try AudioTrackEditing.addTrack(named: "Fifth", to: &project)
        #expect(project.schemaVersion == 17)
        // Merging and the trash leave a classic song classic.
        let base = try Golden59.audio()
        let merged = try ProjectMerge.merge(base: base, mine: base, theirs: base)
        #expect(merged.project == base && !merged.report.hasChanges)
        var trashed = base
        try trashed.addMelody(name: "Gone")
        try ProjectTrash.deleteTrack(trashed.tracks.last!.id, in: &trashed)
        #expect(trashed.schemaVersion == 16)
        try trashed.validate()
    }

    @Test func aBuild59ReaderRefusesA60VocalSong() throws {
        var project = try Golden59.audio()
        try AudioTrackEditing.setPreset(.clean, track: project.audioTracks![0].id, in: &project)
        let data = try JSONEncoder().encode(project)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["schemaVersion"] as? Int == 17)
        // Build 59 read schemas 1…16 (`newestSchemaVersion = 16`): 17 is outside, so it refuses the song
        // as "made with a newer version" instead of opening it without its chain.
        let build59Newest = 16
        #expect(!(1...build59Newest).contains(json["schemaVersion"] as! Int))
        #expect(try ProjectDocument.decode(data) == project)
        // Its project list reads the summary without decoding the 60 fields.
        let summary = try JSONDecoder().decode(ProjectSummaryProbe.self, from: data)
        #expect(summary.schemaVersion == 17)
    }

    private struct ProjectSummaryProbe: Decodable { let schemaVersion: Int }

    /// The 57 and 58 golden songs plan no audio at all through the 60 kernel path.
    @Test func the57And58GoldensHaveNoAudioLanes() throws {
        try InstrumentFixtures.with {
            for project in [try GoldenSongs.handpan(), try Golden58.melodyDemo()] {
                let plan = AudioTrackKernel.plan(project)
                #expect(plan.lanes.isEmpty && plan.clips.isEmpty)
                let kernel = try #require(lg_create(48_000))
                defer { lg_destroy(kernel) }
                #expect(AudioTrackKernel.submit(project, kernel: kernel, takes: AudioTakeLibrary(), live: false), "the empty layout")
                #expect(project.applyAudioTune(to: kernel, revision: 1))
            }
        }
    }
}
