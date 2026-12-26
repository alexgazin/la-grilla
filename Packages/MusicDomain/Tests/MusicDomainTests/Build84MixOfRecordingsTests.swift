import Foundation
import Testing
@testable import MusicDomain

/// 84 · Every control of a mix works on a recorded track, on a stem and from a MIDI controller.
///
/// The mixer writes through `History.applyMix`, which checks only what a mix may change. Its list knew the note tracks and the master:
/// mute, solo, level, pan, room, echo and the chain of a recorded track or a stem, the synth knobs and sends learned from a MIDI
/// controller, and "louder" with mastering on all ended as "The project contains invalid musical data", and nothing changed. The
/// closures below are the ones the app's screens pass.
struct Build84MixOfRecordingsTests {
    typealias Change = (inout Project) throws -> Void

    /// A voice take on a recorded track and two stems.
    private func song() throws -> Project {
        var song = try AudioTrack2Tests.song()
        try song.addMelody()
        let take = try AudioTrack2Tests.take()
        _ = try AudioTrackEditing.addTrack(named: "Voice", to: &song)
        song.audioAssets = [take.record]
        song.audioTracks![0].clips = [AudioClip(assetID: take.record.id, start: 0, offset: 0, duration: take.record.duration)]
        AudioTrackEditing.normalize(&song)
        try song.validate()
        return song
    }

    private func songWithStems() throws -> Project {
        var song = try song()
        for kind in [StemKind.vocals, .drums, .bass] {
            _ = try AudioTrackEditing.addTrack(named: kind.rawValue, to: &song)
            song.audioTracks![song.audioTracks!.count - 1].stem = StemRef(set: String(repeating: "a", count: 64) + "/model/1", kind: kind)
        }
        song.normalizeSchema()
        try song.validate()
        return song
    }

    /// The fast path gives what the full one gives, in one Undo.
    private func check(_ name: String, _ song: Project, _ change: Change) throws {
        var fast = song, full = song, fastHistory = History(), fullHistory = History()
        try fullHistory.apply(&full, change)
        do { try fastHistory.applyMix(&fast, change) } catch { Issue.record("\(name): \(error)"); return }
        var compared = fast; compared.modified = full.modified
        #expect(compared == full, "\(name)")
        #expect(compared != song, "\(name) changes something")
        try fast.validate()
        fastHistory.undo(&fast)
        fast.modified = song.modified; fast.revision = song.revision
        #expect(fast == song, "\(name): one Undo takes it back")
        #expect(!fastHistory.canUndo, "\(name): one edit")
    }

    private func recorded(_ change: @escaping (inout AudioTrack) -> Void) -> Change {
        { project in change(&project.audioTracks![0]); AudioTrackEditing.normalize(&project) }
    }

    @Test func everyControlOfARecordedTrack() throws {
        let song = try song(), id = song.audioTracks![0].id
        try check("mute", song) { AudioTrackEditing.setMix(id, mute: true, in: &$0) }
        try check("solo", song) { AudioTrackEditing.setMix(id, solo: true, in: &$0) }
        try check("level", song) { AudioTrackEditing.setMix(id, gain: -13.5, in: &$0) }
        try check("pan", song) { AudioTrackEditing.setMix(id, pan: 0.4, in: &$0) }
        try check("room", song, recorded { $0.sends = AudioSends(room: 0.5) })
        try check("echo", song, recorded { $0.sends = AudioSends(delay: 0.2) })
        try check("chain", song, recorded { $0.inserts = VocalChainPreset.pop.chain; $0.sends = VocalChainPreset.pop.sends })
        try check("vocoder", song, recorded { $0.vocoder = VocoderSettings(mix: 0.6) })
        try check("a voice chain in words", song) { project in
            #expect(SongActionResolver.apply([SongAction(kind: "setVocalChain", value: "pop")], to: &project).isEmpty)
        }
        var soloed = song; soloed.audioTracks![0].solo = true; soloed.tracks[0].solo = true
        try check("clear solo", soloed) { MixSolo.unsoloAll(in: &$0) }
    }

    /// The slider under a song that already has sends, a chain and stems: the schema stays, the rest of the track too.
    @Test func theSameControlsOnStemsAndNewerSongs() throws {
        let song = try songWithStems()
        for lane in song.audioTracks!.indices {
            let id = song.audioTracks![lane].id
            try check("mute \(lane)", song) { AudioTrackEditing.setMix(id, mute: true, in: &$0) }
            try check("level \(lane)", song) { AudioTrackEditing.setMix(id, gain: 3, in: &$0) }
            try check("room \(lane)", song) { $0.audioTracks![lane].sends = AudioSends(room: 1); AudioTrackEditing.normalize(&$0) }
        }
        let lanes = StemLibrary.stemLanes(song)
        #expect(lanes == [1, 2, 3])
        try check("mute vocals", song) { for lane in lanes where $0.audioTracks![lane].stem?.kind == .vocals { $0.audioTracks![lane].mute = true } }
        try check("vocals only", song) { for lane in lanes { $0.audioTracks![lane].solo = $0.audioTracks![lane].stem?.kind == .vocals } }
    }

    /// A whole drag of a slider is one Undo, also when its first step makes the song a newer schema.
    @Test func aDragIsOneUndo() throws {
        let original = try song()
        var song = original, history = History()
        #expect(song.schemaVersion == Project.audioSchemaVersion)
        for step in 1...20 {
            try history.applyMix(&song, coalescing: step > 1, recorded { $0.sends = AudioSends(room: Double(step) / 20) })
        }
        #expect(song.audioTracks![0].sends?.room == 1 && song.schemaVersion == Project.audio2SchemaVersion && history.commits == 1)
        history.undo(&song)
        #expect(song.audioTracks![0].sends == nil && song.schemaVersion == Project.audioSchemaVersion && !history.canUndo)
        try song.validate()
    }

    /// I52: each control a MIDI controller can learn, on a melody and on the drums.
    @Test func everyLearnedMIDIControl() throws {
        let song = try song()
        let melody = try #require(song.tracks.first { $0.role == .melody }), drums = song.tracks[1]
        for target in MIDIMapping.Target.allCases {
            for track in [melody, drums] {
                let mapping = MIDIMapping(sourceID: 1, channel: 0, controller: 21, target: target, trackID: target.needsTrack ? track.id : nil)
                var probe = song
                guard mapping.apply(mapping.value(90), to: &probe) else { continue }   // drums have no synth
                try check("\(target) on \(track.role)", song) { mapping.apply(mapping.value(90), to: &$0) }
            }
        }
    }

    /// The assistant's mix words, with mastering off and on.
    @Test func everyMixActionOfTheAssistant() throws {
        var mastered = try song(); mastered.mastering = Mastering(); mastered.normalizeSchema(); try mastered.validate()
        let actions = MasterTweak.allCases.map { SongAction(kind: "masterTweak", value: $0.rawValue) }
            + SongAction.studioMixValues.map { SongAction(kind: "setStudioMix", value: $0) }
            + ["none", "room", "hall", "plate", "spring"].map { SongAction(kind: "setSpace", value: $0) }
            + VocalChainPreset.allCases.map { SongAction(kind: "setVocalChain", value: $0.rawValue) }
            + [SongAction(kind: "setLimiter", value: "on"), SongAction(kind: "trackGain", value: "drums", amount: -2), SongAction(kind: "trackPan", value: "melody", amount: 0.3)]
        #expect(Set(actions.map(\.kind)) == SongAction.mixKinds, "A new mix action belongs in this list")
        for song in [try song(), mastered] {
            for action in actions {
                // `Session.applyActions` and `applyMixCandidate`: the finished candidate goes through the mixer path.
                var trial = song
                #expect(SongActionResolver.apply([action], to: &trial).isEmpty, "\(action)")
                guard trial != song else { continue }
                try check("\(action.kind) \(action.value), mastering \(song.mastering != nil)", song) { $0 = trial }
            }
        }
    }

    /// S on a voice or a stem leaves the band out in the app as in the file (the live mix asked only the note tracks for a solo).
    @Test func aRecordingHeardAloneSilencesTheBand() throws {
        var song = try songWithStems()
        song.tracks[2].mute = true
        #expect(AudioTrackEditing.audibleTracks(in: song) == song.tracks.indices.map { $0 != 2 })
        song.audioTracks![1].solo = true
        #expect(!AudioTrackEditing.audibleTracks(in: song).contains(true), "the voice alone")
        #expect(song.audioTracks!.map { AudioTrackEditing.audible($0, in: song) } == [false, true, false, false])
        song.tracks[0].solo = true
        #expect(AudioTrackEditing.audibleTracks(in: song) == song.tracks.indices.map { $0 == 0 }, "the chords with it")
        song.audioTracks![1].solo = false
        #expect(!song.audioTracks!.contains { AudioTrackEditing.audible($0, in: song) }, "the chords alone leave out the recordings")
        MixSolo.unsoloAll(in: &song)
        #expect(AudioTrackEditing.audibleTracks(in: song) == song.tracks.indices.map { $0 != 2 })
    }

    /// The file of a take holds the instruments: with a recording heard alone it was silent.
    @Test func aPerformanceOfASongWithASoloedRecordingSounds() async throws {
        var song = try songWithStems()
        song.audioTracks![0].solo = true
        let source = PerformanceTake.source(of: song)
        #expect(!MixSolo.any(source) && AudioTrackEditing.audibleTracks(in: source) == song.tracks.map { !$0.mute }, "the band plays")
        var drums = song; drums.audioTracks![0].solo = false; drums.tracks[1].solo = true
        let alone = PerformanceTake.source(of: drums)
        #expect(!MixSolo.any(alone) && AudioTrackEditing.audibleTracks(in: alone) == song.tracks.indices.map { $0 == 1 }, "the drums alone stay alone")
        #expect(!alone.audioTracks!.contains { AudioTrackEditing.audible($0, in: alone) }, "without the recordings")

        song.sections = [Section(name: "Part", start: 0, length: song.length)]
        let chords = try #require(song.tracks[0].clips.first?.patternID), place = try #require(song.patterns.firstIndex { $0.id == chords })
        song.patterns[place].chords = [ChordEvent(tick: 0, duration: barTicks, chord: Chord(root: 0))]
        // A take kept before the repair still has the solo in its song.
        for kept in [PerformanceTake.source(of: song), song] {
            try kept.validate()
            let take = PerformanceTake(source: kept, sampleRate: 48_000, durationFrames: 96_000,
                                       events: [PerformanceEvent(frame: 0, kind: .section, sectionID: kept.sections[0].id)])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            defer { try? FileManager.default.removeItem(at: url) }
            let receipt = try await OfflineRenderer.renderPerformance(take, to: url)
            #expect(receipt.peak > 0.001, "the export of the take was silent")
        }
    }

    /// What is not a mix still needs an ordinary edit, and a value no control can have is refused.
    @Test func musicAndRecordingsAreNotAMix() throws {
        let song = try songWithStems()
        let changes: [(String, Change)] = [
            ("a clip moved", { $0.audioTracks![0].clips[0].start = 960 }),
            ("a clip's level", { $0.audioTracks![0].clips[0].gain = -3 }),
            ("a clip removed", { $0.audioTracks![0].clips = [] }),
            ("a name", { $0.audioTracks![0].name = "Other" }),
            ("a track removed", { $0.audioTracks!.removeLast() }),
            ("a track added", { $0.audioTracks!.append(AudioTrack(name: "New")) }),
            ("the order", { $0.audioTracks!.swapAt(0, 1) }),
            ("no recorded tracks", { $0.audioTracks = nil }),
            ("a stem's kind", { $0.audioTracks![1].stem?.kind = .other }),
            ("live tuning", { $0.audioTracks![0].tune = LiveTuneSettings() }),
            ("choke groups", { $0.tracks[1].dynamics = TrackDynamics(chokeGroups: [[2, 3]]) }),
            ("a synth on drums", { $0.tracks[1].synth = SynthPatch() }),
            ("a level over the top", { $0.audioTracks![0].gain = 7 }),
            ("a level that is no number", { $0.audioTracks![0].gain = .nan }),
            ("a pan outside", { $0.audioTracks![0].pan = -1.2 }),
            ("a send over 100 %", { $0.audioTracks![0].sends = AudioSends(room: 1.5) }),
            ("an older schema", { $0.schemaVersion = Project.audioSchemaVersion }),
        ]
        for (name, change) in changes {
            var project = song, history = History()
            #expect(throws: MusicError.self, "\(name)") { try history.applyMix(&project, change) }
            #expect(project == song && !history.canUndo, "\(name)")
        }
        // A send without its schema (the vocoder's switch did this through the ordinary path).
        var plain = try self.song(), history = History()
        #expect(throws: MusicError.self) { try history.applyMix(&plain) { $0.audioTracks![0].sends = AudioSends(room: 0.5) } }
    }
}
