import Foundation
import Testing
import AudioDSP
@testable import MusicDomain

/// 69 · Backing mode: a live musician plays over the song with their own tempo, key, minus-one part and click.
@Suite struct Build69BackingTests {
    /// The demo (chords, drums, bass) with a melody of four quarter notes per bar and a marker on bar 3.
    static func song() throws -> Project {
        var project = Project.demo()
        try project.addMelody(name: "Lead")
        let lead = project.tracks.count - 1
        let pattern = project.patterns.firstIndex { $0.id == project.tracks[lead].clips[0].patternID }!
        project.patterns[pattern].notes = (0..<16).map { NoteEvent(tick: $0 * ppq, duration: ppq / 2, pitch: 64 + $0 % 5) }
        project.markers = [Marker(tick: 2 * barTicks, text: "Solo")]
        try project.validate()
        return project
    }

    static func notes(_ project: Project, role: TrackRole) -> [CompiledNote] {
        Compiler.notes(project).filter { project.tracks[$0.track].role == role && project.tracks[$0.track].id != ClickTrack.id }
    }

    // MARK: The setup

    @Test func setupClampsAndRoundTrips() throws {
        let setup = BackingSetup(tempoPercent: 400, semitones: -30, mine: [UUID()], mineLevel: .quiet,
                                 click: ClickSetup(levelDB: 40, countInBars: 7, split: true), loopSection: UUID())
        #expect(setup.tempoPercent == 150 && setup.semitones == -12)
        #expect(setup.click?.levelDB == 6 && setup.click?.countInBars == 2)
        let decoded = try JSONDecoder().decode(BackingSetup.self, from: JSONEncoder().encode(setup))
        #expect(decoded == setup)
        #expect(BackingSetup().isNeutral)
        #expect(BackingSetup().steppingTempo(by: -1).tempoPercent == 95)
        #expect(BackingSetup(tempoPercent: 148).steppingTempo(by: 1).tempoPercent == 150)
        #expect(BackingSetup(semitones: 12).steppingKey(by: 1).semitones == 12)
        #expect(BackingSetup().steppingKey(by: -1).semitones == -1)
    }

    @Test func neutralSetupPlaysTheSongAsItIs() throws {
        let song = try Self.song()
        let played = BackingSetup().playing(song)
        #expect(played == song)
    }

    // MARK: Tempo

    @Test func tempoPlaysAtThePercentOfTheSongsBPM() throws {
        let song = try Self.song()
        let resolution = BackingSetup(tempoPercent: 85).resolve(song)
        #expect(abs(resolution.played.bpm - song.bpm * 0.85) < 1e-9)
        #expect(resolution.refusals.isEmpty)
        #expect(song.bpm == 120, "the saved song keeps its tempo")
        // 40…240 BPM is the song's range.
        var slow = song; slow.bpm = 60
        let refused = BackingSetup(tempoPercent: 50).resolve(slow)
        #expect(refused.refusals == [.tempoOutOfRange] && refused.played.bpm == 60)
    }

    @Test func recordedAudioRefusesTempoAndKey() throws {
        var song = try Self.song()
        var lane = AudioTrack(name: "Voice")
        lane.clips = [AudioClip(assetID: UUID(), start: 0, offset: 0, duration: 2)]
        song.audioTracks = [lane]
        #expect(song.hasRecordedAudio)
        let resolution = BackingSetup(tempoPercent: 110, semitones: 2).resolve(song)
        #expect(Set(resolution.refusals) == [.tempoWithRecordedAudio, .keyWithRecordedAudio])
        #expect(resolution.played.bpm == song.bpm && resolution.played.keyRoot == song.keyRoot)
        #expect(Self.notes(resolution.played, role: .melody) == Self.notes(song, role: .melody))
        // An empty lane plays nothing recorded.
        song.audioTracks = [AudioTrack(name: "Empty")]
        #expect(!song.hasRecordedAudio)
        #expect(BackingSetup(tempoPercent: 110).resolve(song).refusals.isEmpty)
    }

    // MARK: Key

    @Test func keyMovesChordsBassAndMelodyButNotDrums() throws {
        let song = try Self.song()
        let played = BackingSetup(semitones: 3).playing(song)
        #expect(played.keyRoot == (song.keyRoot + 3) % 12)
        #expect(Self.notes(played, role: .drums) == Self.notes(song, role: .drums))
        let before = Self.notes(song, role: .melody), after = Self.notes(played, role: .melody)
        #expect(before.count == after.count && !before.isEmpty)
        #expect(zip(before, after).allSatisfy { $1.pitch == $0.pitch + 3 && $1.tick == $0.tick })
        let chordsBefore = Self.notes(song, role: .harmony).map(\.pitch), chordsAfter = Self.notes(played, role: .harmony).map(\.pitch)
        #expect(chordsAfter == chordsBefore.map { $0 + 3 })
        let bassBefore = Self.notes(song, role: .bass).map(\.pitch), bassAfter = Self.notes(played, role: .bass).map(\.pitch)
        #expect(bassAfter == bassBefore.map { $0 + 3 })
        #expect(song.keyRoot == 0, "the saved song keeps its key")
    }

    @Test func handpanSongIsRefusedAnyShift() throws {
        var song = try Self.song()
        song.keyRoot = 2; song.minor = true
        song.scale = try #require(ScaleCatalog.kind("kurd")).pitchSet()
        #expect(song.instrumentPitches != nil)
        for shift in [-12, -1, 1, 5, 12] {
            let resolution = BackingSetup(semitones: shift).resolve(song)
            #expect(resolution.refusals == [.keyOnHandpan], "\(shift)")
            #expect(resolution.played.keyRoot == 2 && Self.notes(resolution.played, role: .melody) == Self.notes(song, role: .melody))
        }
        // The tempo still changes.
        #expect(BackingSetup(tempoPercent: 90, semitones: 2).resolve(song).played.bpm == 108)
    }

    @Test func aNoteOutsideMIDIIsRefused() throws {
        var song = try Self.song()
        let lead = song.tracks.last!
        let pattern = song.patterns.firstIndex { $0.id == lead.clips[0].patternID }!
        song.patterns[pattern].notes![0].pitch = 125
        let resolution = BackingSetup(semitones: 5).resolve(song)
        #expect(resolution.refusals == [.keyOutOfRange])
        #expect(resolution.played.keyRoot == song.keyRoot)
        #expect(BackingSetup(semitones: 2).resolve(song).refusals.isEmpty)
    }

    // MARK: My part

    @Test func myPartIsMutedOrFifteenDecibelsDown() throws {
        let song = try Self.song()
        let bass = song.tracks.first { $0.role == .bass }!, lead = song.tracks.last!
        let off = BackingSetup(mine: [bass.id, lead.id]).playing(song)
        #expect(off.tracks.first { $0.id == bass.id }!.mute && off.tracks.first { $0.id == lead.id }!.mute)
        #expect(!off.tracks[0].mute && !off.tracks[1].mute)
        let quiet = BackingSetup(mine: [lead.id], mineLevel: .quiet).playing(song)
        let track = quiet.tracks.first { $0.id == lead.id }!
        #expect(!track.mute && abs(track.gain - (lead.gain + PracticeOverlay.quietDB)) < 1e-9)
        #expect(PracticeOverlay.quietDB == -15)
        // A part that is not in the song is ignored.
        #expect(BackingSetup(mine: [UUID()]).playing(song) == song)
    }

    // MARK: The click

    @Test func clickFallsOnEveryBeatWithTheAccentOnBarStarts() throws {
        let song = try Self.song()
        let resolution = BackingSetup(click: ClickSetup(countInBars: 0)).resolve(song)
        #expect(resolution.clickPlaced && resolution.refusals.isEmpty)
        let clicks = ClickTrack.clicks(in: resolution.played)
        #expect(clicks.count == song.length / ppq)
        #expect(clicks.map(\.tick) == Array(stride(from: 0, to: song.length, by: ppq)))
        #expect(clicks.allSatisfy { $0.accent == ($0.tick % barTicks == 0) })
        let track = try #require(resolution.played.tracks.first { $0.id == ClickTrack.id })
        #expect(track.role == .melody && track.synth == ClickTrack.voice && track.gain == -6)
        // Accent pitches are the metronome's.
        let index = resolution.played.tracks.firstIndex { $0.id == ClickTrack.id }!
        let compiled = Compiler.notes(resolution.played).filter { $0.track == index }
        #expect(compiled.filter { $0.tick % barTicks == 0 }.allSatisfy { $0.pitch == 96 })
        #expect(compiled.filter { $0.tick % barTicks != 0 }.allSatisfy { $0.pitch == 84 })
        let high = Compiler.notes(BackingSetup(click: ClickSetup(accent: false, sound: .high, countInBars: 0)).playing(song)).filter { $0.track == index }
        #expect(high.allSatisfy { $0.pitch == 91 })
        #expect(ClickTrack.clicks(in: BackingSetup(click: ClickSetup(accent: false, countInBars: 0)).playing(song)).allSatisfy { !$0.accent })
        try resolution.played.validate()
    }

    @Test func countInMovesEverythingByTheSameBars() throws {
        let song = try Self.song()
        let resolution = BackingSetup(click: ClickSetup(countInBars: 2)).resolve(song)
        let played = resolution.played
        let shift = 2 * barTicks
        #expect(resolution.countInTicks == shift && resolution.playedTick(0) == shift && resolution.songTick(shift) == 0)
        #expect(played.sections.first?.id == BackingSetup.countInSectionID)
        #expect(played.sections.first?.length == shift && played.sections.first?.name == "Count-in")
        #expect(played.length == song.length + shift)
        for section in song.sections {
            #expect(played.sections.first { $0.id == section.id }?.start == section.start + shift)
        }
        #expect(played.markers?.first?.tick == song.markers!.first!.tick + shift)
        for role in [TrackRole.harmony, .drums, .bass, .melody] {
            let before = Self.notes(song, role: role), after = Self.notes(played, role: role)
            #expect(after.map(\.tick) == before.map { $0.tick + shift }, "\(role)")
            #expect(after.map(\.pitch) == before.map(\.pitch), "\(role)")
        }
        // The click counts in from the first tick, accented on each bar of the count-in.
        let clicks = ClickTrack.clicks(in: played)
        #expect(clicks.count == played.length / ppq)
        #expect(clicks.prefix(8).map(\.accent) == [true, false, false, false, true, false, false, false])
        try played.validate()
        // The saved song is untouched.
        #expect(song.sections.first?.id != BackingSetup.countInSectionID && song.markers?.first?.tick == 2 * barTicks)
    }

    @Test func countInOnASongOfSixteenPartsLengthensTheFirst() throws {
        var song = Project(name: "Long form", bars: 16)
        song.sections = (0..<16).map { Section(name: "Part \($0 + 1)", start: $0 * barTicks, length: barTicks) }
        song.tracks[0].clips = []; song.tracks[1].clips = []
        song.patterns = []
        try song.validate()
        let played = BackingSetup(click: ClickSetup(countInBars: 1)).playing(song)
        #expect(played.sections.count == 16)
        #expect(played.sections[0].id == song.sections[0].id && played.sections[0].length == 2 * barTicks)
        #expect(played.sections[1].start == 2 * barTicks)
        try played.validate()
    }

    @Test func eightTracksLeaveNoRoomForTheClick() throws {
        var song = try Self.song()
        while song.tracks.count < 8 { try song.addMelody() }
        let resolution = BackingSetup(click: ClickSetup(countInBars: 1)).resolve(song)
        #expect(resolution.refusals == [.clickNeedsFreeTrack] && !resolution.clickPlaced)
        #expect(!resolution.played.tracks.contains { $0.id == ClickTrack.id })
        #expect(resolution.countInTicks == barTicks, "the count-in bar is still there for the metronome")
        #expect(throws: BackingExportError.noRoomForClick) { try BackingExport.project(.clickStem, setup: BackingSetup(click: ClickSetup()), song: song) }
        #expect(throws: BackingExportError.noClick) { try BackingExport.project(.mixWithClick, setup: BackingSetup(), song: song) }
    }

    @Test func splitPutsTheMixLeftAndTheClickRight() throws {
        var song = try Self.song()
        song.studioMix = StudioMix()
        song.masterFX = MasterFX(delayWet: 0.3)
        let played = BackingSetup(click: ClickSetup(countInBars: 0, split: true)).playing(song)
        for track in played.tracks { #expect(track.pan == (track.id == ClickTrack.id ? 1 : -1), "\(track.displayName)") }
        #expect(played.studioMix == nil && played.masterFX?.delayWet == 0)
        let centred = BackingSetup(click: ClickSetup(countInBars: 0)).playing(song)
        #expect(centred.tracks.first { $0.id == ClickTrack.id }?.pan == 0 && centred.studioMix != nil)
        try played.validate()
    }

    @Test func theFeelLeavesTheClickOnTheGrid() throws {
        var song = try Self.song()
        song.feel = .loose
        let played = BackingSetup(click: ClickSetup(countInBars: 1)).playing(song)
        let index = played.tracks.firstIndex { $0.id == ClickTrack.id }!
        let performed = PlaybackFeel.performed(played, range: 0..<played.length).filter { $0.track == index }
        #expect(performed.count == played.length / ppq)
        #expect(performed.allSatisfy { $0.tick % ppq == 0 })
        #expect(performed.filter { $0.tick % barTicks == 0 }.allSatisfy { $0.velocity == ClickTrack.accentVelocity })
        let feel = played.kernelFeel()[index]
        #expect(withUnsafeBytes(of: feel) { Array($0) } == withUnsafeBytes(of: LGTrackFeel()) { Array($0) })
        // Other parts still move.
        let lead = played.tracks.firstIndex { $0.name == "Lead" }!
        #expect(PlaybackFeel.performed(played, range: 0..<played.length).contains { $0.track == lead && $0.tick % ppq != 0 })
    }

    @Test func theVampIsThePartInPlayedTicks() throws {
        var song = try Self.song()
        try song.duplicateSection(song.sections[0].id, name: "Chorus")
        let chorus = song.sections[1]
        let resolution = BackingSetup(click: ClickSetup(countInBars: 1), loopSection: chorus.id).resolve(song)
        #expect(resolution.loop == (chorus.start + barTicks)..<(chorus.start + chorus.length + barTicks))
        #expect(BackingSetup(loopSection: UUID()).resolve(song).loop == nil)
    }

    // MARK: Presets

    @Test func suggestionsComeFromTheSongsTracks() throws {
        let song = try Self.song()
        let suggestions = BackingPreset.suggestions(for: song)
        #expect(suggestions.map(\.name) == ["Without melody", "Without bass", "Without drums", "Just drums and bass"])
        let byName = Dictionary(uniqueKeysWithValues: suggestions.map { ($0.name, $0.setup.mine) })
        let id = { (role: TrackRole) in song.tracks.first { $0.role == role }!.id }
        #expect(byName["Without melody"] == [id(.melody)])
        #expect(byName["Without bass"] == [id(.bass)])
        #expect(byName["Without drums"] == [id(.drums)])
        #expect(byName["Just drums and bass"] == [id(.harmony), id(.melody)])
        // No melody: no "Without melody".
        #expect(!BackingPreset.suggestions(for: Project.demo()).map(\.name).contains("Without melody"))
        #expect(BackingPreset.named("Without bass", in: song)?.setup.mine == [id(.bass)])
    }

    @Test func presetsAreSavedWithTheSongAndOlderFilesStillOpen() throws {
        var song = try Self.song()
        let setup = BackingSetup(tempoPercent: 90, semitones: -2, mine: [song.tracks[2].id], mineLevel: .quiet,
                                 click: ClickSetup(levelDB: -3, sound: .low, countInBars: 2, split: true), loopSection: song.sections[0].id)
        try BackingPreset.save("  Gig in D  ", setup: setup, in: &song)
        try BackingPreset.save("Gig in D", setup: BackingSetup(tempoPercent: 95), in: &song)
        #expect(song.backingPresets?.count == 1 && song.backingPresets?.first?.setup.tempoPercent == 95)
        try BackingPreset.save("Rehearsal", setup: setup, in: &song)
        #expect(song.schemaVersion == song.requiredSchemaVersion, "presets do not change the schema")
        let reopened = try ProjectDocument.decode(JSONEncoder().encode(song))
        #expect(reopened.backingPresets == song.backingPresets)
        #expect(reopened.backingPresets?.last?.setup == setup)
        // A file written before 69 has no key.
        var older = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.song())) as! [String: Any]
        #expect(older["backingPresets"] == nil)
        older.removeValue(forKey: "backingPresets")
        #expect(try ProjectDocument.decode(JSONSerialization.data(withJSONObject: older)).backingPresets == nil)
        // Limits.
        #expect(throws: (any Error).self) { try BackingPreset.save("   ", setup: setup, in: &song) }
        var invalid = song
        let first = invalid.backingPresets![0]
        invalid.backingPresets?.append(first)
        #expect(throws: (any Error).self) { try invalid.validate() }
        var full = song
        for index in 0..<30 { try BackingPreset.save("Preset \(index)", setup: setup, in: &full) }
        #expect(full.backingPresets?.count == BackingPreset.limit)
        #expect(throws: (any Error).self) { try BackingPreset.save("One more", setup: setup, in: &full) }
        BackingPreset.delete("Rehearsal", in: &song); BackingPreset.delete("Gig in D", in: &song)
        #expect(song.backingPresets == nil)
    }

    @Test func aCoAuthorsPresetsMerge() throws {
        let base = try Self.song()
        var theirs = base
        try BackingPreset.save("Without bass", setup: BackingSetup(mine: [base.tracks[2].id]), in: &theirs)
        let merged = try ProjectMerge.merge(base: base, mine: base, theirs: theirs).project
        #expect(merged.backingPresets == theirs.backingPresets)
    }

    // MARK: Setlist

    @Test func setlistStepsThroughTheSongs() throws {
        let a = UUID(), b = UUID(), c = UUID()
        var list = Setlist(name: "Friday")
        list.append(a); list.append(b, preset: "Without bass"); list.append(c)
        #expect(list.currentEntry == nil && list.hasNext && !list.hasPrevious)
        #expect(list.next()?.projectID == a)
        #expect(list.next()?.preset == "Without bass")
        #expect(list.hasPrevious && list.hasNext)
        #expect(list.next()?.projectID == c)
        #expect(list.next() == nil && list.currentEntry?.projectID == c, "the set stays on the last song")
        #expect(list.previous()?.projectID == b)
        list.move(list.entries[1].id, by: -1)
        #expect(list.entries.map(\.projectID) == [b, a, c] && list.currentEntry?.projectID == b)
        list.remove(list.entries[0].id)
        #expect(list.currentEntry == nil && list.entries.count == 2)
        list.select(list.entries[1].id)
        list.keep([c])
        #expect(list.entries.map(\.projectID) == [c] && list.current == 0)
    }

    @Test func setlistIsKeptOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("setlist-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SetlistStore(folder: folder)
        #expect(store.load() == Setlist())
        var list = Setlist(name: "Rehearsal")
        list.append(UUID(), preset: "Just drums and bass"); list.append(UUID()); list.next()
        try store.save(list)
        #expect(store.load() == list)
        try Data("not json".utf8).write(to: store.url)
        #expect(store.load() == Setlist())
    }

    // MARK: Cues

    @Test func cuesLandOnTheNextBar() throws {
        #expect(BackingCue.nextBar(after: 0) == barTicks)
        #expect(BackingCue.nextBar(after: 100) == barTicks)
        #expect(BackingCue.nextBar(after: Double(barTicks) - 0.5) == barTicks)
        #expect(BackingCue.nextBar(after: Double(barTicks)) == 2 * barTicks)
        #expect(abs(BackingCue.seconds(from: 0, to: barTicks, bpm: 120) - 2) < 1e-9)
        var song = try Self.song()
        try song.duplicateSection(song.sections[0].id, name: "Chorus")
        let played = BackingSetup(click: ClickSetup(countInBars: 1)).playing(song)
        #expect(BackingCue.sectionIndex(at: 10, in: played) == 0)
        #expect(BackingCue.nextSection(at: 10, in: played)?.id == song.sections[0].id, "from the count-in the pedal cues the first part")
        #expect(BackingCue.nextSection(at: Double(barTicks * 2), in: played)?.id == song.sections[1].id)
        #expect(BackingCue.nextSection(at: Double(played.length - 1), in: played) == nil)
        #expect(BackingCue.section(after: song.sections[0].id, in: played)?.id == song.sections[1].id)
        #expect(BackingCue.section(after: song.sections[1].id, in: played) == nil)
        let position = try #require(BackingCue.position(at: Double(barTicks + barTicks * 2 + ppq * 2 + 10), in: played))
        #expect(position == BackingPosition(section: 1, bar: 3, beat: 3, bars: 4))
    }

    @Test func aPedalActsOnThePressNotTheRelease() {
        #expect(BackingPedal.pressed(previous: nil, value: 127))
        #expect(BackingPedal.pressed(previous: 0, value: 64))
        #expect(!BackingPedal.pressed(previous: 127, value: 127))
        #expect(!BackingPedal.pressed(previous: 127, value: 0))
        #expect(!BackingPedal.pressed(previous: nil, value: 10))
        let pedal = BackingPedal(action: .nextSection, channel: 0, controller: 64)
        #expect(pedal.matches(channel: 0, controller: 64) && !pedal.matches(channel: 1, controller: 64))
    }

    @Test func thePaletteOpensBackingMode() {
        #expect(CommandMatcher.rank("минусовка").first?.command == .backingMode)
        #expect(CommandMatcher.rank("backing track").first?.command == .backingMode)
        #expect(CommandMatcher.rank("сетлист").first?.command == .backingMode)
        #expect(CommandCatalog.all.first { $0.id == .backingMode }?.table == "BackingTrack")
    }

    // MARK: Rendering

    static func peaks(_ channel: [Float], rate: Int, at seconds: [Double], window: Double) -> [Float] {
        seconds.map { second in
            let start = Int(second * Double(rate)), end = min(channel.count, start + Int(window * Double(rate)))
            return start < end ? channel[start..<end].map { abs($0) }.max() ?? 0 : 0
        }
    }

    @Test func theClickStemSoundsOnTheBeatsAfterTheCountIn() async throws {
        let song = try Self.song()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("backing-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = WAVSettings(sampleRate: 48_000, bitDepth: 16, tailSeconds: 0, dither: false)
        let setup = BackingSetup(click: ClickSetup(levelDB: 0, countInBars: 1))
        let url = try await BackingExport.render(.clickStem, setup: setup, song: song, to: folder.appendingPathComponent("click.wav"), settings: settings)
        let wav = try LoudnessMeter.readWAV(url)
        let beats = (song.length + barTicks) / ppq
        #expect(abs(wav.channels[0].count - Int(Double(beats) * 0.5 * 48_000)) <= 2, "five bars at 120 BPM")
        let onBeat = Self.peaks(wav.channels[0], rate: wav.rate, at: (0..<beats).map { Double($0) * 0.5 }, window: 0.02)
        let between = Self.peaks(wav.channels[0], rate: wav.rate, at: (0..<beats).map { Double($0) * 0.5 + 0.25 }, window: 0.2)
        #expect(onBeat.allSatisfy { $0 > 0.02 }, "\(onBeat)")
        #expect(between.allSatisfy { $0 < 0.005 }, "\(between)")
        // The click alone: nothing of the song.
        let mix = try await BackingExport.render(.mix, setup: setup, song: song, to: folder.appendingPathComponent("mix.wav"), settings: settings)
        let music = try LoudnessMeter.readWAV(mix)
        #expect(music.channels[0].count == wav.channels[0].count, "the mix and the click stem share one timeline")
        #expect(Self.peaks(music.channels[0], rate: music.rate, at: [0], window: 1.9)[0] < 0.001, "the count-in bar is silent without the click")
        #expect(Self.peaks(music.channels[0], rate: music.rate, at: [2.0], window: 2)[0] > 0.01, "the song starts after it")
    }

    @Test func theSplitFileHasTheMixLeftAndTheClickRight() async throws {
        let song = try Self.song()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("backing-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = WAVSettings(sampleRate: 48_000, bitDepth: 24, tailSeconds: 0, dither: false)
        let setup = BackingSetup(mine: [song.tracks.last!.id], click: ClickSetup(levelDB: 0, countInBars: 0, split: true))
        let url = try await BackingExport.render(.mixWithClick, setup: setup, song: song, to: folder.appendingPathComponent("split.wav"), settings: settings)
        let wav = try LoudnessMeter.readWAV(url)
        let beats = song.length / ppq
        let rightOn = Self.peaks(wav.channels[1], rate: wav.rate, at: (0..<beats).map { Double($0) * 0.5 }, window: 0.02)
        let rightOff = Self.peaks(wav.channels[1], rate: wav.rate, at: (0..<beats).map { Double($0) * 0.5 + 0.25 }, window: 0.2)
        #expect(rightOn.allSatisfy { $0 > 0.02 } && rightOff.allSatisfy { $0 < 0.005 }, "the right ear hears the click only")
        let left = Self.peaks(wav.channels[0], rate: wav.rate, at: (0..<beats).map { Double($0) * 0.5 + 0.25 }, window: 0.2)
        #expect(left.filter { $0 > 0.005 }.count > beats / 2, "the left ear hears the music between the clicks")
        // The stems carry the click as its own aligned stem.
        let zip = try await BackingExport.render(.stems, setup: setup, song: song, to: folder.appendingPathComponent("stems.zip"), settings: settings)
        #expect(FileManager.default.fileExists(atPath: zip.path))
    }
}
