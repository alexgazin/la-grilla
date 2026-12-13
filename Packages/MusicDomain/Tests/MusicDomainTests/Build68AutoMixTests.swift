import Foundation
import Testing
@testable import MusicDomain

/// 68 · Claude's songs are mixed like a record of their genre (`AutoMix`), and their lines may run a
/// whole 8-bar phrase.
@Suite struct Build68AutoMixTests {
    /// Drums, chords, bass and a lead, in that order.
    static func band() -> Project {
        var project = Project(name: "Mix")
        project.tracks = [Track(role: .drums), Track(role: .harmony), Track(role: .bass), Track(role: .melody)]
        return project
    }

    @Test func hipHopKeysGoUnderTheDrums() throws {
        let song = Self.band()
        let ids = song.tracks.map(\.id)
        // The Dilla song as measured: the keys 5 LU over the drums, the bass under them.
        let loudness = [ids[0]: -34.4, ids[1]: -29.7, ids[2]: -40.0, ids[3]: -33.0]
        let moves = AutoMix.moves(song, loudness: loudness, genre: .boomBap)
        #expect(moves[ids[0]] == nil, "the drums are the reference")
        let keys = try #require(moves[ids[1]])
        // Wanted −34.4 − 6 = −40.4: 10.7 dB down from −6.
        #expect(abs(keys - (-6 - 10.7)) < 0.01)
        let bass = try #require(moves[ids[2]])
        #expect(bass > song.tracks[2].gain, "the bass comes up toward the drums")
    }

    @Test func rockGuitarsSitWithTheDrums() throws {
        let song = Self.band()
        let ids = song.tracks.map(\.id)
        let loudness = [ids[0]: -20.0, ids[1]: -30.0]
        let moves = AutoMix.moves(song, loudness: loudness, genre: .rock)
        let guitars = try #require(moves[ids[1]])
        #expect(abs(guitars - (song.tracks[1].gain + 9)) < 0.01)
    }

    @Test func movesAreCappedAndSmallOnesSkipped() {
        let song = Self.band()
        let ids = song.tracks.map(\.id)
        let loudness = [ids[0]: -20.0, ids[1]: -60.0, ids[3]: -22.6]
        let moves = AutoMix.moves(song, loudness: loudness, genre: .pop)
        #expect(moves[ids[1]] == song.tracks[1].gain + AutoMix.maximumMoveDB)
        #expect(moves[ids[3]] == nil, "a lead 0.1 dB from its place keeps its fader")
    }

    @Test func lockedTracksAndUnmeasuredTracksKeepTheirFaders() {
        var song = Self.band()
        song.tracks[1].locked = true
        let ids = song.tracks.map(\.id)
        let moves = AutoMix.moves(song, loudness: [ids[0]: -20, ids[1]: -10, ids[2]: -40], genre: .pop, locked: [ids[2]])
        #expect(moves.isEmpty)
    }

    @Test func withoutDrumsTheChordsAreTheReference() throws {
        var song = Self.band()
        song.tracks.removeFirst()
        let ids = song.tracks.map(\.id)
        let moves = AutoMix.moves(song, loudness: [ids[0]: -24, ids[2]: -30], genre: .jazz)
        #expect(moves[ids[0]] == nil)
        // The lead 1 LU over the chords in jazz (3 against 2): from −30 to −23.
        let lead = try #require(moves[ids[2]])
        #expect(abs(lead - (song.tracks[2].gain + 7)) < 0.01)
    }

    @Test func aSilentSongGetsNoMoves() {
        #expect(AutoMix.moves(Self.band(), loudness: [:], genre: .pop).isEmpty)
    }

    @Test func anEightBarLineKeepsItsSecondHalf() throws {
        let notes = (0..<16).map { "C4:\($0 * 2):1.5" }.joined(separator: " ")
        let line = HookPlan(track: "lead", bars: 8, notes: notes, parts: ["Verse"])
        let events = try #require(line.events())
        #expect(events.count == 16)
        #expect(events.map(\.tick).max() == 30 * ppq)
    }
}

extension Build68AutoMixTests {
    /// The comping guitarist plays the chords where the chord track rests: it sits like the chords,
    /// not under them like a pad (it went 12–18 dB down as a layer).
    @Test func theRhythmGuitarSitsLikeTheChords() throws {
        var song = Self.band()
        var comp = Track(role: .melody)
        comp.name = GuitarPhrases.trackName
        song.tracks.append(comp)
        let ids = song.tracks.map(\.id)
        let moves = AutoMix.moves(song, loudness: [ids[0]: -20, ids[4]: -25], genre: .pop)
        #expect(moves[ids[4]] == nil, "the chords' place in pop is 5 LU under the drums")
    }

    /// A heavy song never keeps the unamped DI guitar Claude chose: the overdriven one plays it.
    @Test func metalPlaysTheOverdrivenGuitarNotTheDI() throws {
        let json = #"""
        {"title": "Metal", "tempo": 168, "key": {"root": "E", "mode": "minor"}, "explanation": "",
         "instruments": {"chords": "electric-di", "drums": "kit-rock"},
         "sections": [{"name": "Verse", "bars": 4, "chords": [{"symbol": "E5", "beats": 8}, {"symbol": "F5", "beats": 8}], "rhythm": "rock-punk", "bass": "rootFifth", "texture": "stabs", "energy": "dense"}]}
        """#
        let plan = try JSONDecoder().decode(BackingPlan.self, from: Data(json.utf8))
        var brief = BackingBrief(style: "metal", keepKeyAndTempo: false, form: .free)
        brief.installedPacks = Set(InstrumentCatalog.all.compactMap { $0.full?.packID })
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: .demo())
        #expect(!result.project.tracks.contains { $0.studioSound == "electric-di" })
        #expect(result.project.tracks.contains { $0.studioSound == "electric-overdrive" })
    }
}
