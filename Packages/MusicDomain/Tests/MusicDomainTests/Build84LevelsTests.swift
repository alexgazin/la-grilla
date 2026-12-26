import Foundation
import Testing
@testable import MusicDomain

/// 84 · A generated song has its levels before anybody hears it (`AutoLevels`): a few seconds of rendering decide what about six
/// renders of the whole song decided before, and the bass that follows the chords is a part like the others.
@Suite struct Build84LevelsTests {
    /// Chords, drums, the bass that follows the chords and a melody that enters in the second half: 16 bars at 120 BPM.
    static func song() throws -> Project {
        var song = try ProjectTemplates.make(name: "Levels", bpm: 120, root: 0, minor: false, bars: 16, template: .starter)
        for index in song.tracks.indices { song.tracks[index].gain = -14 }
        try song.addMelody()
        let lead = song.tracks.count - 1
        song.tracks[lead].gain = -14
        let pattern = try #require(song.patterns.firstIndex { $0.id == song.tracks[lead].clips.first?.patternID })
        song.patterns[pattern].notes = (32..<64).map { NoteEvent(tick: $0 * ppq, duration: ppq, pitch: 72 + $0 % 5) }.filter { $0.tick < song.patterns[pattern].length }
        return song
    }

    static func full(_ song: Project) async throws -> LoudnessReport {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("levels-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await OfflineRenderer.render(song, to: url, settings: WAVSettings(sampleRate: 48_000, bitDepth: 24, dither: false))
        return try MasteringMeasure.analyse(url, gain: 1, bpm: song.bpm, lengthTicks: song.length)
    }

    // MARK: The songs the app begins with

    /// A first launch has no packs: every sound of a starter is recorded and inside the app, the bass included.
    @Test(arguments: SongStarter.allCases) func aStarterPlaysRecordingsThatNeedNoDownload(_ starter: SongStarter) throws {
        var song = try SongStarters.make(starter)
        SoundDefaults().apply(to: &song, genre: starter.genre)
        #expect(song.tracks.map(\.role) == [.harmony, .drums, .bass])
        for track in song.tracks {
            let id = try #require(track.studioSound, "the \(track.role.rawValue) of \(starter) is synthesized")
            #expect(InstrumentCatalog.shipped.entry(id)?.core != nil, "\(id) of \(starter) needs a download")
        }
        try song.validate()

        // Its levels are known in advance: the first sound anybody hears does not wait for a measurement.
        AppMusic.record(&song)
        let written = song
        #expect(starter.levels.apply(to: &song, revision: song.revision))
        try song.validate()
        #expect(!AutoMaster.wants(song) && AutoMaster.isAutomatic(song.mastering) && song.mastering?.measured?.revision == song.revision)
        #expect(!AppMusic.hasOwn(song), "with its levels it is still the app's own music")
        #expect(starter.levels.measured.integratedLUFS > -18 && starter.levels.measured.matchDB > 12, "the master lifts it")
        var other = written
        other.tracks[2].studioSound = "bass-pick"
        let kept = other
        #expect(!starter.levels.apply(to: &other, revision: 0) && other == kept, "another sound is measured, not guessed")
        var moved = written
        moved.tracks[0].gain = -3
        #expect(!starter.levels.apply(to: &moved, revision: 0), "a fader somebody moved stays")
    }

    @Test func theExampleOfAFirstLaunchHasItsLevels() throws {
        var song = Project.demo()
        SoundDefaults().apply(to: &song, genre: .pop)
        #expect(KnownLevels.example.apply(to: &song, revision: song.revision))
        try song.validate()
        #expect(song.tracks.allSatisfy { InstrumentCatalog.shipped.entry($0.studioSound ?? "")?.core != nil })
    }

    // MARK: The result, checked on the whole song

    @Test func theLevelledSongLandsOnTheTargetAsAWhole() async throws {
        let song = try Self.song()
        let levelled = try #require(try await AutoLevels.levelled(song, words: "pop"))
        let heard = try await Self.full(levelled)
        #expect(heard.integratedLUFS > -14 && heard.integratedLUFS < AutoMaster.targetLUFS + 1, "\(heard.integratedLUFS) LUFS")
        #expect(heard.truePeakDBTP <= -0.9, "\(heard.truePeakDBTP) dBTP")
        // The number on the Master screen is the song's.
        let shown = try #require(levelled.mastering?.measured?.integratedLUFS)
        #expect(abs(shown - heard.integratedLUFS) < 1.5, "shown \(shown), heard \(heard.integratedLUFS)")
        #expect(levelled.mastering?.measured?.revision == song.revision + 1, "current once it is applied as one edit")
        try levelled.validate()
        #expect(!AutoMaster.wants(levelled), "levelled once")
    }

    @Test func thePartsSitWhereTheWholeRendersPutThem() async throws {
        let song = try Self.song()
        let levels = try #require(try await AutoLevels.measure(song, words: "pop"))
        var quick = song, slow = song
        #expect(AutoLevels.apply(levels, measured: song, to: &quick))
        AutoMix.apply(try await AutoMix.balance(song, words: "pop"), to: &slow)
        // The balance between the parts, not the common lift.
        let drums = try #require(song.tracks.firstIndex { $0.role == .drums })
        for index in song.tracks.indices where index != drums {
            let one = quick.tracks[index].gain - quick.tracks[drums].gain, other = slow.tracks[index].gain - slow.tracks[drums].gain
            #expect(abs(one - other) < 2.5, "\(song.tracks[index].role): \(one) dB against the drums, \(other) by whole renders")
        }
    }

    // MARK: Which parts count

    @Test func theBassThatFollowsTheChordsIsAPart() async throws {
        let song = try Self.song()
        let bass = try #require(song.tracks.first { $0.role == .bass })
        #expect(bass.clips.isEmpty && AutoMaster.sounding(song).contains(bass.id))
        var lifted = song
        AutoMaster.applyLift(3, to: &lifted)
        #expect(lifted.tracks.allSatisfy { $0.gain == -11 }, "it comes up with the others: \(lifted.tracks.map(\.gain))")
        let parts = try await AutoLevels.loudness(of: song, activity: .init(song), samples: SampleLibrary(), takes: AudioTakeLibrary())
        #expect(parts[bass.id] != nil)
        // Without chords it plays nothing.
        var empty = song
        empty.tracks[0].clips = []
        #expect(!AutoMaster.sounding(empty).contains(bass.id))
    }

    @Test func thePartIsMeasuredWhereItPlays() throws {
        let song = try Self.song(), activity = AutoLevels.Activity(song)
        let lead = song.tracks.count - 1
        #expect(activity.bars == 16)
        #expect(activity.energy[lead][0..<8].allSatisfy { $0 == 0 } && activity.energy[lead][8] > 0)
        #expect(activity.busiest(activity.energy[lead], seconds: 8).lowerBound >= 8, "eight seconds are four bars, inside the second half")
        #expect(activity.busiest(activity.energy[lead], seconds: 1_000) == 0..<16, "a window longer than the song is the song")
    }

    @Test func aLoudWindowIsBroughtBackToTheSong() {
        // Eight quiet bars and eight 6 dB louder ones: the song sits under its loud half.
        let power = [Double](repeating: pow(10, -2.6), count: 8) + [Double](repeating: pow(10, -2), count: 8)
        let whole = AutoLevels.Shape.gated(power), loud = AutoLevels.Shape.gated(Array(power[8...]))
        #expect(abs(loud + 20) < 0.01)
        #expect(whole < loud - 1.5 && whole > loud - 3)
        // Silence between the parts does not count, as in BS.1770.
        #expect(abs(AutoLevels.Shape.gated(power + [Double](repeating: 0, count: 8)) - whole) < 0.01)
    }

    // MARK: What it leaves alone

    @Test func theLevelsGoOnlyOnTheSongThatWasMeasured() throws {
        let song = try Self.song()
        let levels = AutoLevels.Levels(faders: [song.tracks[0].id: -3], master: 0, mastering: Mastering(target: .custom, customLUFS: -11, glue: .medium, gainDB: 9))
        var renamed = song
        renamed.name = "Another name"; renamed.revision += 1
        #expect(AutoLevels.apply(levels, measured: song, to: &renamed))
        #expect(renamed.tracks[0].gain == -3 && renamed.master == 0 && renamed.mastering?.gainDB == 9)
        var edited = song
        edited.tracks[1].gain += 1
        let before = edited
        #expect(!AutoLevels.apply(levels, measured: song, to: &edited) && edited == before)
        // A song that a voice is recorded over next takes the balance only.
        var sung = song
        #expect(AutoLevels.apply(levels, measured: song, to: &sung, mastered: false))
        #expect(sung.tracks[0].gain == -3 && sung.master == song.master && sung.mastering == nil)
    }

    /// An instrument that comes from its pack later is measured again, but only while the mix is still the one that was applied.
    @Test func aLateInstrumentIsMeasuredAgainOnlyInTheSameMix() throws {
        let song = try Self.song(), chords = song.tracks[0].id
        var mastering = Mastering(target: .custom, customLUFS: AutoMaster.targetLUFS, glue: .medium, gainDB: 9)
        mastering.measured = KnownLevels.example.measured
        var levelled = song
        #expect(AutoLevels.apply(.init(faders: [chords: -3], master: 0, mastering: mastering), measured: song, to: &levelled))
        var arrived = levelled
        arrived.tracks[2].studioSound = "bass-pick"
        let written = try #require(AutoLevels.written(arrived, levelled: levelled, before: song))
        #expect(written.tracks.map(\.gain) == song.tracks.map(\.gain) && written.master == song.master && written.mastering == nil)
        #expect(written.tracks[2].studioSound == "bass-pick", "the instrument that came stays")
        func again(_ change: (inout Project) -> Void) -> Project? {
            var now = arrived
            change(&now)
            return AutoLevels.written(now, levelled: levelled, before: song)
        }
        #expect(again { $0.tracks[1].gain -= 2 } == nil, "a fader the musician moved")
        #expect(again { $0.master = -4 } == nil, "their master")
        #expect(again { $0.tracks[1].solo = true } == nil, "one part alone is not the song")
        #expect(again { $0.tracks[1].mute = true } == nil)
        #expect(again { $0.tracks[1].locked = true } == nil, "a locked part stays exactly as it is")
        #expect(again { $0.name = "Another name" } != nil)
    }

    @Test func aMasterFaderTheMusicianMovedStays() async throws {
        var song = try Self.song()
        for index in song.tracks.indices { song.tracks[index].gain = -30 }
        #expect(try await AutoLevels.measure(song, words: "pop")?.master != nil, "a quiet song needs the master fader too")
        song.master = -9
        #expect(try await AutoLevels.measure(song, words: "pop")?.master == nil)
    }

    @Test func aSilentSongAndASongWithATakeGetNone() async throws {
        #expect(try await AutoLevels.levelled(Project(name: "Empty")) == nil)
        var sung = try Self.song()
        _ = try AudioTrackEditing.addTrack(named: "Voice", to: &sung)
        #expect(try await AutoLevels.levelled(sung) == nil)
    }
}
