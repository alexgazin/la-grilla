import Foundation
import Testing
@testable import MusicDomain

/// 70 · "Studio version": the request the server gets, and "Keep" on its own track.
@Suite struct Build70StudioTakeTests {
    static func record(_ origin: AudioAssetRecord.Origin = .studio) -> AudioAssetRecord {
        var record = AudioAssetRecord(sha256: String(repeating: "a", count: 64), byteCount: 48_000 * 6 * 10 + 68, sampleRate: 48_000, duration: 10, origin: origin)
        record.channels = 2
        record.encoding = .pcm24
        return record
    }

    @Test func theKeyAndTempoGoAsTheModelWritesThem() {
        var song = Project(name: "Dilla")
        song.keyRoot = 7; song.minor = true; song.bpm = 88.4
        #expect(StudioTake.keyScale(song) == "G minor")
        song.keyRoot = 3; song.minor = false
        #expect(StudioTake.keyScale(song) == "Eb major")
        let body = StudioTake.request(song, sourceURL: "https://v3b.fal.media/x.m4a", strength: .close)
        #expect(body["bpm"] as? Int == 88)
        #expect(body["key_scale"] as? String == "Eb major")
        #expect(body["cover_strength"] as? Double == 0.5)
        #expect(StudioTake.Strength.free.cover == 0.8)
        let prompt = body["prompt"] as? String ?? ""
        #expect(prompt.hasSuffix("instrumental"))
        #expect(prompt.count <= 600)
    }

    @Test func theGenreChoosesTheWords() {
        #expect(StudioTake.style(.boomBap).contains("boom bap"))
        #expect(StudioTake.style(.rock).contains("guitars"))
        #expect(StudioTake.style(nil) == "live band")
        let rock = StudioTake.prompt(Project(name: "x"), words: "a heavy rock song")
        #expect(rock.contains("rock band"))
    }

    @Test func anEmptySongIsNotSent() {
        #expect(!StudioTake.canSend(Project(name: "Empty")))
    }

    @Test func keepPutsItOnItsOwnTrackAndMutesTheRest() throws {
        var song = Project(name: "Song")
        song.tracks = [Track(role: .drums), Track(role: .harmony)]
        let first = try StudioTake.place(Self.record(), in: &song)
        #expect(song.audioTracks?.count == 1)
        #expect(song.audioTracks?.first?.name == StudioTake.trackName)
        #expect(song.audioTracks?.first?.kind == .instrument)
        #expect(song.tracks.allSatisfy { $0.mute })
        #expect(song.audioTracks?.first?.mute == false)
        #expect(StudioTake.track(in: song)?.id == first)
        // "Again" + "Keep" replaces the take on the same track; the old recording goes.
        let again = try StudioTake.place(Self.record(), in: &song)
        #expect(again == first)
        #expect(song.audioTracks?.first?.clips.count == 1)
        #expect(song.audioAssets?.count == 1)
    }

    @Test func onlyAStudioRecordingIsKeptThisWay() {
        var song = Project(name: "Song")
        #expect(throws: (any Error).self) { try StudioTake.place(Self.record(.microphone), in: &song) }
    }
}
