import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 61 · Group P: practice and karaoke (BUILD61_ARCHITECT §A1.8, BUILD61_DESIGN §1.8–§1.9). The overlay changes only a
/// copy of the song; the loop sticks to bars and stays inside the song; the speed keeps to its steps; the karaoke lines
/// come from the parts' lyrics, timed by the syllables under the sung notes; the alignment of the vocal stem (the 59
/// melody analysis and build 60's words under notes) adds one muted "Vocals as notes" track in one edit.
struct PracticeKaraokeTests {
    /// The 59 audio golden with its first lane as the vocal stem and its second as the bass stem.
    static func stemSong() throws -> Project {
        var project = try Golden59.audio()
        project.audioTracks![0].stem = Build61ContractTests.stemRef(.vocals)
        project.audioTracks![1].stem = Build61ContractTests.stemRef(.bass)
        project.normalizeSchema()
        try project.validate()
        return project
    }

    /// A 16-bar song in two parts with lyrics (EN and RU), 120 BPM.
    static func lyricSong() throws -> Project {
        var project = Project.demo()
        project.sections = [MusicDomain.Section(name: "Verse", start: 0, length: 8 * barTicks), MusicDomain.Section(name: "Chorus", start: 8 * barTicks, length: 8 * barTicks)]
        project.sections[0].lyrics = "Hel-lo the morn-ing sun\nlight on the wa-ter"
        project.sections[1].lyrics = "пой со мной\nлю-бовь мо-я"
        for index in project.tracks.indices { project.tracks[index].clips = project.tracks[index].clips.map { var clip = $0; clip.length = 16 * barTicks; return clip } }
        for index in project.patterns.indices { project.patterns[index].length = 4 * barTicks }
        try project.validate()
        return project
    }

    // MARK: Overlay

    @Test func theOverlayChangesOnlyACopyAndCarriesTheLoop() throws {
        let song = try Self.stemSong()
        #expect(PracticeOverlay().isEmpty && PracticeOverlay().applied(to: song) == song)
        let overlay = PracticeOverlay.make(song, mine: .stem(.bass), level: .quiet, vocals: .off, loop: 0..<(2 * barTicks))
        let playing = overlay.applied(to: song)
        #expect(playing.audioTracks![1].gain == song.audioTracks![1].gain - 15, "my bass is 15 dB down")
        #expect(playing.audioTracks![0].mute && !song.audioTracks![0].mute, "the vocals are off in the copy only")
        #expect(overlay.loop == 0..<(2 * barTicks) && !overlay.isEmpty)
        #expect(PracticeOverlay.make(song, mine: .stem(.bass), level: .off).applied(to: song).audioTracks![1].mute)
        // The loop alone changes nothing in the song; a loop past the end is kept inside it.
        let loopOnly = PracticeOverlay(loop: 0..<barTicks)
        #expect(loopOnly.applied(to: song) == song && !loopOnly.isEmpty)
        #expect(PracticeOverlay.make(song, mine: nil, level: .off, loop: (song.length - 10)..<(song.length + barTicks)).loop == (song.length - barTicks)..<song.length)
        // Without stems, "I'm playing" is a MIDI track; karaoke's vocals go to the melody with words.
        var plain = try Self.lyricSong()
        let bass = plain.tracks[2].id
        #expect(PracticeOverlay.make(plain, mine: .track(bass), level: .off).applied(to: plain).tracks[2].mute)
        #expect(PracticeOverlay.make(plain, mine: .track(UUID()), level: .off).isEmpty, "an unknown track changes nothing")
        try plain.addMelody(name: "Lead")
        let lead = plain.tracks.count - 1
        plain.patterns[plain.patterns.firstIndex { $0.id == plain.tracks[lead].clips[0].patternID }!].notes = [NoteEvent(tick: 0, pitch: 64)].map { var n = $0; n.syllable = "Hel-"; return n }
        #expect(PracticeOverlay.make(plain, mine: nil, level: .off, vocals: .quiet).applied(to: plain).tracks[lead].gain == plain.tracks[lead].gain - 15)
    }

    @Test func theSourceAndItsParts() throws {
        let stems = try Self.stemSong(), plain = try Golden59.audio()
        #expect(PracticeSource.of(stems) == .stems([.vocals, .bass]) && stems.stemKinds == [.vocals, .bass])
        #expect(PracticeSource.of(stems).parts(stems) == [.stem(.vocals), .stem(.bass)])
        #expect(PracticeSource.of(plain) == .song && PracticeSource.song.parts(plain).count == plain.tracks.filter { !$0.clips.isEmpty }.count)
        #expect(PracticeSource.file.parts(stems).isEmpty)
        #expect(stems.stemLanes(.vocals).map(\.id) == [stems.audioTracks![0].id] && stems.stemLanes(.drums).isEmpty)
    }

    // MARK: Loop

    @Test func theLoopSticksToBarsAndStaysInTheSong() throws {
        let song = try Self.lyricSong()   // 16 bars
        #expect(PracticeLoop.bars(8, from: 3 * barTicks + 100, in: song) == (3 * barTicks)..<(11 * barTicks))
        #expect(PracticeLoop.bars(8, from: 14 * barTicks, in: song) == (8 * barTicks)..<(16 * barTicks), "moved back to end inside the song")
        #expect(PracticeLoop.bars(32, from: 0, in: song) == 0..<song.length)
        #expect(PracticeLoop.part(at: 9 * barTicks, in: song) == (8 * barTicks)..<(16 * barTicks) && PracticeLoop.whole(song) == 0..<song.length)
        let loop = (4 * barTicks)..<(8 * barTicks)
        #expect(PracticeLoop.shifted(loop, bars: -1, in: song) == (3 * barTicks)..<(7 * barTicks))
        #expect(PracticeLoop.shifted(loop, bars: 20, in: song) == (12 * barTicks)..<(16 * barTicks))
        #expect(PracticeLoop.shifted(0..<song.length, bars: 1, in: song) == 0..<song.length)
        #expect(PracticeLoop.movingStart(loop, to: 2 * barTicks + 1500, in: song) == (2 * barTicks)..<(8 * barTicks), "snapped to the nearest bar")
        #expect(PracticeLoop.movingStart(loop, to: 9 * barTicks, in: song) == (7 * barTicks)..<(8 * barTicks), "at least a bar")
        #expect(PracticeLoop.movingEnd(loop, to: 3 * barTicks, in: song) == (4 * barTicks)..<(5 * barTicks))
        #expect(PracticeLoop.movingEnd(loop, to: 40 * barTicks, in: song) == (4 * barTicks)..<song.length)
        let label = PracticeLoop.label((36 * barTicks)..<(44 * barTicks), bpm: 120)
        #expect(label.start == "1:12" && label.end == "1:28" && label.bars == "8", "the design's “Loop 1:12–1:28 · 8 bars”")
        #expect(PracticeLoop.barCount(0..<100) == 1 && PracticeLoop.bar(0) == 1 && PracticeLoop.bar(33 * barTicks) == 34)
        #expect(PracticeLoop.clamped(0..<0, in: song) == 0..<1)
    }

    // MARK: Speed

    @Test func theSpeedKeepsToItsStepsAndTheFrontSettings() {
        #expect(PracticeSpeed.clamped(0.73) == 0.75 && PracticeSpeed.clamped(0.2) == 0.5 && PracticeSpeed.clamped(3) == 1 && PracticeSpeed.clamped(.nan) == 1)
        #expect(PracticeSpeed.chips.map { PracticeSpeed.percent(Double($0) / 100) } == [50, 70, 85, 100])
        #expect(PracticeSpeed.ramped(from: 0.7, passes: 4) == 0.8 && PracticeSpeed.ramped(from: 0.95, passes: 8) == 1 && PracticeSpeed.ramped(from: 0.7, passes: 1) == 0.7)
        #expect(PracticeSpeed.cheaper(modelIdentifier: "iPhone12,8") && PracticeSpeed.cheaper(modelIdentifier: "iPhone12,1"))
        #expect(!PracticeSpeed.cheaper(modelIdentifier: "iPhone14,7") && !PracticeSpeed.cheaper(modelIdentifier: "arm64") && !PracticeSpeed.cheaper(modelIdentifier: "iPhone1"))
        #expect(PracticeFrontSettings().isOff && !PracticeFrontSettings().stretches)
        #expect(PracticeFrontSettings(rate: 0.7).stretches && PracticeFrontSettings(semitones: -2).stretches && PracticeFrontSettings(semitones: 9).semitones == 6)
        #expect(!PracticeFrontSettings(click: true).stretches && !PracticeFrontSettings(click: true).isOff)
    }

    @Test func theRenderFrontTakesPracticeSettings() throws {
        let front = try #require(lg_render_front_create(48_000, 4096))
        defer { lg_render_front_destroy(front) }
        #expect(lg_render_front_practice(front, 0.5, 0, 1, 0) == 1 && lg_render_front_practice(front, 0.45, 0, 0, 0) == 0)
        #expect(lg_render_front_transport(front, 120, 0, Double(8 * barTicks), 1) == 1 && lg_render_front_transport(front, 10, 0, 0, 0) == 0)
        #expect(lg_render_front_seek(front, 3840) == 1 && lg_render_front_gain(front, -6) == 1 && lg_render_front_gain(front, 3) == 0)
        #expect(lg_render_front_latency(front) == 0, "nothing rendered yet")
        #expect(lg_render_front_schedule(front, 1_000, 0, 1) == 1 && lg_render_front_schedule(front, 0, 0, 1) == 0)
    }

    // MARK: Karaoke lyrics

    @Test func untimedLyricsShareTheirParts() throws {
        var song = try Self.lyricSong()
        let lines = KaraokeLyrics.lines(song)
        #expect(lines.map(\.text) == ["Hel-lo the morn-ing sun", "light on the wa-ter", "пой со мной", "лю-бовь мо-я"])
        #expect(lines.map(\.start) == [0, 4 * barTicks, 8 * barTicks, 12 * barTicks] && lines.map(\.section) == ["Verse", "Verse", "Chorus", "Chorus"])
        #expect(lines.last?.end == 16 * barTicks && lines.map(\.id) == [0, 1, 2, 3])
        #expect(KaraokeLyrics.state(lines) == .untimed)
        #expect(KaraokeLyrics.current(lines, at: -1) == nil && KaraokeLyrics.current(lines, at: Double(5 * barTicks)) == 1)
        for index in song.sections.indices { song.sections[index].lyrics = nil }
        #expect(KaraokeLyrics.state(KaraokeLyrics.lines(song)) == .empty)
    }

    @Test func wordsUnderTheMelodyTimeTheLines() throws {
        var song = try Self.lyricSong()
        try song.addMelody(name: "Lead")
        let lead = song.tracks.count - 1
        // "Hel- lo the morn- ing sun" on beats of bar 1 and 2, then "light on the wa- ter" from bar 3.
        let words = ["Hel-", "lo", "the", "morn-", "ing", "sun", "light", "on", "the", "wa-", "ter"]
        let notes = words.enumerated().map { index, text -> NoteEvent in
            var note = NoteEvent(tick: index * 960 + (index >= 6 ? 2 * barTicks : 0), duration: 480, pitch: 64)
            note.syllable = text
            return note
        }
        let verse = song.tracks[lead].clips[0].patternID
        song.patterns[song.patterns.firstIndex { $0.id == verse }!].notes = notes
        #expect(KaraokeLyrics.timingTrack(song)?.id == song.tracks[lead].id)
        let lines = KaraokeLyrics.lines(song)
        #expect(KaraokeLyrics.state(lines) == .timed)
        #expect(lines[0].start == 0 && lines[0].syllables.count == 6 && lines[1].start == 6 * 960 + 2 * barTicks)
        #expect(lines[0].syllables.map(\.characters) == [0..<3, 4..<6, 7..<10, 11..<15, 16..<19, 20..<23], "each syllable found in the line")
        #expect(!lines[0].unsure && lines[2].syllables.isEmpty, "the chorus has no words under notes: spread over its part")
        #expect(KaraokeLyrics.syllable(lines[0], at: 2500) == 2 && KaraokeLyrics.syllable(lines[0], at: -5) == nil)
    }

    // MARK: Alignment

    @Test func fittingAddsOneMutedTrackInOneEdit() throws {
        let song = try Self.lyricSong()
        var aligned = song
        let notes = KaraokeAlignment.fixtureNotes(song)
        #expect(notes.count == Syllables.count(song.sections[0].lyrics!) + Syllables.count(song.sections[1].lyrics!))
        let report = try KaraokeAlignment.apply(notes: notes, frames: nil, origin: 0, name: "Vocals as notes", to: &aligned)
        #expect(report.total == notes.count && report.fitted == report.total, "\(report)")
        let track = try #require(aligned.tracks.last)
        #expect(track.id == report.trackID && track.mute && track.role == .melody && track.name == "Vocals as notes" && aligned.tracks.count == song.tracks.count + 1)
        #expect(aligned.schemaVersion == song.schemaVersion && aligned.audioTracks == song.audioTracks, "nothing else changes")
        try aligned.validate()
        let lines = KaraokeLyrics.lines(aligned)
        #expect(KaraokeLyrics.state(lines) == .timed && lines.count == 4)
        #expect(lines.allSatisfy { line in line.syllables.allSatisfy { $0.characters != nil } })
        #expect(lines.contains { line in line.unsure }, "the fixture's unsure notes mark their lines")
        // Fitting again replaces the track; removing it (one Undo) gives back the song.
        var again = aligned
        let second = try KaraokeAlignment.apply(notes: notes, frames: nil, origin: 0, name: "Голос нотами", to: &again)
        #expect(again.tracks.count == aligned.tracks.count && again.tracks.last?.id == second.trackID && KaraokeAlignment.existingTrack(again)?.name == "Голос нотами")
        var undone = aligned
        try undone.deleteTrack(report.trackID)
        #expect(undone.tracks == song.tracks && undone.patterns.map(\.id) == song.patterns.map(\.id))
        // No lyrics, no voice, no room for a track.
        var silent = song
        for index in silent.sections.indices { silent.sections[index].lyrics = nil }
        #expect(throws: KaraokeAlignment.Failure.noLyrics) { try KaraokeAlignment.apply(notes: notes, frames: nil, origin: 0, name: "Vocals as notes", to: &silent) }
        var nothing = song
        #expect(throws: KaraokeAlignment.Failure.noVoice) { try KaraokeAlignment.apply(notes: [], frames: nil, origin: 0, name: "Vocals as notes", to: &nothing) }
        var full = song
        while full.tracks.count < 8 { try full.addMelody() }
        #expect(throws: KaraokeAlignment.Failure.tooManyTracks) { try KaraokeAlignment.apply(notes: notes, frames: nil, origin: 0, name: "Vocals as notes", to: &full) }
        #expect(full.tracks.count == 8)
    }

    /// The real path on a synthetic sung take: the 59 analyser finds the notes of the vocal stem, the words land on
    /// them, and every line starts within 80 ms of its first sung note.
    @Test func theVocalStemsSungNotesTimeTheWords() throws {
        var song = try Self.lyricSong()
        song.sections[1].lyrics = nil
        // One sung note per syllable of the verse: 11 syllables, each 0.4 s with a 0.1 s gap; the second line after a rest.
        let pitches: [Double] = [60, 62, 64, 65, 67, 64, 62, 64, 65, 67, 69]
        var sung: [VoiceSynth.Note] = []
        var time = 0.5
        for (index, pitch) in pitches.enumerated() {
            if index == 6 { time += 0.6 }
            sung.append(VoiceSynth.Note(onset: time, duration: 0.4, pitch: pitch, loudness: -16))
            time += 0.5
        }
        let audio = VoiceFixtures.render(VoiceSynth.melody(sung, duration: time + 0.5))
        let analysis = try #require(VoiceTakeAnalyzer.analyze(audio, rate: 48_000, assetID: UUID()))
        #expect(analysis.notes.count >= 10, "\(analysis.notes.count) notes")
        let origin = 0.0
        let report = try KaraokeAlignment.apply(notes: analysis.notes, frames: analysis.frames, origin: origin, name: "Vocals as notes", to: &song)
        #expect(report.total == 11 && report.fitted >= 10, "\(report)")
        let lines = KaraokeLyrics.lines(song)
        #expect(KaraokeLyrics.state(lines) == .timed)
        let firstLine = AudioTrackEditing.seconds(ticks: lines[0].start, bpm: song.bpm), secondLine = AudioTrackEditing.seconds(ticks: lines[1].start, bpm: song.bpm)
        #expect(abs(firstLine - sung[0].onset) <= 0.08 && abs(secondLine - sung[6].onset) <= 0.08, "lines at \(firstLine) and \(secondLine)")
    }

    @Test func theVocalTakeIsTheVocalStemsFirstClip() throws {
        var song = try Self.stemSong()
        let take = try #require(KaraokeAlignment.vocalTake(song))
        let clip = song.audioTracks![0].clips.min { $0.start < $1.start }!
        #expect(take.lane.id == song.audioTracks![0].id && take.assetID == clip.assetID)
        #expect(abs(take.origin - (AudioTrackEditing.seconds(ticks: clip.start, bpm: song.bpm) - clip.offset)) < 1e-9)
        #expect(KaraokeLyrics.vocalLanes(song).map(\.id) == [song.audioTracks![0].id])
        song.audioTracks![0].stem = nil
        #expect(KaraokeAlignment.vocalTake(song) == nil)
    }
}
