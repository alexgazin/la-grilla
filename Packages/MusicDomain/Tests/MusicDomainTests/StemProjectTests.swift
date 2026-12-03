import Testing
import Foundation
@testable import MusicDomain

/// 61 · Group T (architect B3 `StemProjectTests`): a song from a fixture set: tracks in role colours, tempo and key
/// from the analysis, the downbeat on a bar line, the 2-track layout, no tempo, ranges for long songs, schema 18.
struct StemProjectTests {
    @Test func aSongFromFourStems() throws {
        let record = StemFixtures.record(analysis: StemFixtures.analysis)
        let song = try StemProject.make(record: record, layout: .four, analysis: nil)
        try song.validate()
        #expect(song.schemaVersion == 18 && song.uses61 && song.name == "Song title" && song.sections.map(\.name) == ["Song"])
        #expect(song.bpm == 92 && song.keyRoot == 2 && song.minor)
        let tracks = try #require(song.audioTracks)
        #expect(tracks.map(\.name) == ["Vocals", "Drums", "Bass", "Other"] && tracks.map(\.color) == [3, 1, 2, 0])
        #expect(tracks.map { $0.stem?.kind } == StemKind.laneOrder && tracks.allSatisfy { $0.stem?.set == record.id && $0.gain == 0 })
        #expect(song.audioAssets?.count == 4 && song.audioAssets?.allSatisfy { $0.origin == .stem && $0.channels == 2 } == true)
        #expect(tracks.allSatisfy { AudioTrackEditing.isStereo($0, assets: Dictionary(uniqueKeysWithValues: (song.audioAssets ?? []).map { ($0.id, $0) })) })
        // The first downbeat (0.3 s into the stems) lands on bar 2; the pickup is kept.
        let clip = try #require(tracks.first?.clips.first)
        let downbeat = Double(clip.start) + AudioTrackEditing.exactTicks(seconds: 0.3, bpm: 92)
        #expect(clip.offset == 0 && abs(downbeat - Double(barTicks)) <= 1)
        #expect(song.length >= clip.end(bpm: 92) && song.length - clip.end(bpm: 92) < barTicks)
        // The chord draft is on the (muted) chord track, on beats.
        let chords = song.patterns[0].chords
        #expect(chords.count == 2 && chords[0].chord == Chord(root: 2, quality: .minor) && chords.allSatisfy { $0.tick % ppq == 0 } && song.tracks[0].mute)
        #expect(song.remixOf == nil && song.license == nil)
        // The same song saved and opened again.
        #expect(try ProjectDocument.decode(JSONEncoder().encode(song)) == song)
    }

    @Test func vocalsAndBackingMakeTwoTracks() throws {
        let song = try StemProject.make(record: StemFixtures.record(layout: .vocalsAndBacking), layout: .vocalsAndBacking, analysis: StemFixtures.analysis)
        try song.validate()
        #expect(song.audioTracks?.map(\.name) == ["Vocals", "Backing"] && song.audioTracks?.map(\.color) == [3, 0])
        #expect(song.audioTracks?.map { $0.stem?.kind } == [.vocals, .backing])
    }

    @Test func withoutATempoTheStemsPlayAsTheyAre() throws {
        let song = try StemProject.make(record: StemFixtures.record(), layout: .four, analysis: StemAnalysis(bpm: nil))
        try song.validate()
        #expect(song.bpm == 120 && song.audioTracks?.allSatisfy { $0.clips.first?.start == 0 } == true && song.patterns[0].chords.isEmpty && !song.tracks[0].mute)
        #expect(StemProject.nominalTempo(seconds: 180) == 120 && StemProject.nominalTempo(seconds: 590) == 104)
        let long = try StemProject.make(record: StemFixtures.record(seconds: 590), layout: .four, analysis: nil)
        try long.validate()
        #expect(long.bpm == 104 && long.length <= songTickLimit)
    }

    @Test func longSongsHalveADoubleTimeTempoOrAskForARange() throws {
        // 300 s at 240 BPM is 300 bars: halved to 120 it is 150 and fits.
        let fast = try StemProject.make(record: StemFixtures.record(seconds: 300), layout: .four, analysis: StemAnalysis(bpm: 240, firstBeat: 0))
        #expect(fast.bpm == 120 && fast.length / barTicks == 150)
        // 600 s at 220 BPM: 550 bars, and 275 at half time: take a range.
        #expect(throws: StemProjectError.tooLong(bars: 550)) {
            try StemProject.make(record: StemFixtures.record(seconds: 600), layout: .four, analysis: StemAnalysis(bpm: 220, firstBeat: 0))
        }
        #expect(StemProject.needsRange(seconds: 601, bpm: nil) && StemProject.needsRange(seconds: 520, bpm: 120) && !StemProject.needsRange(seconds: 510, bpm: 120))
        #expect(StemProject.longestRange(bpm: 120) == 512 && StemProject.longestRange(bpm: 60) == 600 && StemProject.longestRange(bpm: nil) == 600)
        #expect(StemProject.suggestedRange(seconds: 700, bpm: 120) == StemRange(start: 0, end: 512))
        #expect(StemProject.range(startingAt: 100, seconds: 600, bpm: 120) == StemRange(start: 88, end: 600))
        #expect(StemProject.range(startingAt: 10, seconds: 300, bpm: 120) == StemRange(start: 0, end: 300))
        // The UI fixture for the range test is longer than 256 bars (the design's 140 bars now fit).
        #expect(Build61Launch(arguments: ["--stems-fixture=long-300-bars"]).stemsFixtureBars == 300)
    }

    @Test func aSetThatIsNotFinishedBuildsNothing() {
        var running = StemFixtures.record(); running.state = .separating(done: 3, total: 31)
        #expect(throws: StemProjectError.notReady) { try StemProject.make(record: running, layout: .four, analysis: nil) }
        #expect(throws: StemProjectError.notReady) { try StemProject.make(record: StemFixtures.record(layout: .vocalsAndBacking), layout: .four, analysis: nil) }
    }

    @Test func placementKeepsThePickup() {
        #expect(StemProject.placement(firstBeat: nil, bpm: 120) == (0, 0))
        #expect(StemProject.placement(firstBeat: 2.0, bpm: 120) == (0, 0), "a downbeat on a bar of the stems' own time")
        let pickup = StemProject.placement(firstBeat: 0.5, bpm: 120)
        #expect(pickup.start == barTicks - ppq && pickup.offset == 0)
        #expect(StemProject.placement(firstBeat: 4.5, bpm: 120).start == barTicks - ppq)
    }
}
