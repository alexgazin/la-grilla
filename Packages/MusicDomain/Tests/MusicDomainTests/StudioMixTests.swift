import Foundation
import Testing
import AudioDSP
@testable import MusicDomain

/// 58 · Р6 "Studio mix": the room sends, the genre tables, new songs, words and actions, the
/// limiter path (true peak ≤ −1 dBTP) and the loudness-matched A/B. Off (`studioMix == nil`) keeps
/// the build-57 kernel configuration; `SoundRealismCompatibilityTests` prove the WAVs stay identical.
@Suite(.serialized) struct StudioMixTests {
    private static let allGenres = BeatPreset.Genre.allCases

    private func bytes(_ values: [LGTrackDynamics]) -> [UInt8] {
        values.flatMap { value in withUnsafeBytes(of: value) { Array($0) } }
    }

    private func render(_ project: Project, range: Range<Int>? = nil, settings: WAVSettings = WAVSettings(sampleRate: 48_000, bitDepth: 24, tailSeconds: 1, dither: false)) async throws -> (data: Data, channels: [[Float]]) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("studio-mix-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await OfflineRenderer.render(project, to: url, settings: settings, range: range)
        return (try Data(contentsOf: url), try LoudnessMeter.readWAV(url).channels)
    }

    /// The loud fixture of the limiter tests: every hit at 127, tracks and master at +6 dB.
    private func loudProject() -> Project {
        var project = Project(name: "Loud", bars: 2)
        project.patterns[1].drums = (0..<8).flatMap { q in [DrumEvent(tick: q * ppq, pad: 0, velocity: 127), DrumEvent(tick: q * ppq, pad: 1, velocity: 127), DrumEvent(tick: q * ppq, pad: 9, velocity: 127)] }
        project.patterns[0].chords = [ChordEvent(tick: 0, chord: Chord(root: 0), velocity: 127), ChordEvent(tick: barTicks, chord: Chord(root: 7, quality: .seventh), velocity: 127)]
        for index in project.tracks.indices { project.tracks[index].gain = 6 }
        project.master = 6
        return project
    }

    // MARK: Off is build 57

    @Test func offKeepsTheBuild57KernelConfiguration() throws {
        let songs: [Project] = [Project.demo(), try GoldenSongs.handpan(), loudProject()] + (try GoldenSongs.templates().map(\.1))
        for song in songs {
            #expect(song.studioMix == nil)
            let classic = song.tracks.prefix(masterBus).map { ($0.dynamics ?? TrackDynamics()).kernel }
            #expect(bytes(song.kernelDynamics) == bytes(classic), "\(song.name): the tracks' own sends, nothing else")
            #expect(song.limiterCeiling == Project.limiterCeilingDB && song.limiterCeiling == -1)
            #expect(!song.gluesMaster)
            #expect(song.isClassicSound)
        }
        // The handpan golden has its own reverb send, the hall and the limiter: turning the studio
        // on and off again gives back the same song and the same bytes.
        let handpan = try GoldenSongs.handpan()
        let back = handpan.withStudioMix(.preset(for: .world)).withStudioMix(nil)
        #expect(back == handpan)
    }

    @Test func offRendersTheSameBytesOnAReusedKernel() throws {
        // A live kernel that played a studio song must be classic again for an older song.
        let classic = Project.demo()
        func run(_ songs: [Project]) -> [Float] {
            guard let kernel = lg_create(48_000) else { return [] }
            defer { lg_destroy(kernel) }
            for song in songs { _ = song.applyDynamics(to: kernel) }
            let notes = Compiler.notes(classic).map { LGNote(tick: Int32($0.tick), duration: Int32($0.duration), pitch: Int32($0.pitch), velocity: Int32($0.velocity), track: Int32($0.track), pad: Int32($0.pad), instrument: Int32($0.instrument)) }
            _ = notes.withUnsafeBufferPointer { lg_submit(kernel, $0.baseAddress, Int32($0.count), classic.bpm, 0, Int32(classic.length), 0, 1) }
            lg_play(kernel, 1)
            var left = [Float](repeating: 0, count: 48_000), right = left
            left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress, r.baseAddress, 48_000) } }
            return left + right
        }
        let fresh = run([classic])
        let reused = run([classic.withStudioMix(.preset(for: .lofi)), classic])
        #expect(!fresh.isEmpty && fresh == reused)
    }

    // MARK: Tables

    @Test func roomSendsFollowThePlanTable() {
        let table: [(StudioRoom, Double, Double, Double)] = [(.dry, 0.08, 0.06, 0.04), (.little, 0.18, 0.15, 0.10), (.spacious, 0.30, 0.25, 0.15)]
        for (room, chords, melody, drums) in table {
            #expect(room.send(for: .harmony) == chords && room.send(for: .melody) == melody && room.send(for: .drums) == drums)
            #expect(room.send(for: .bass) == 0, "Bass is always dry")
        }
        #expect(StudioRoom.dry.drier == .dry && StudioRoom.spacious.drier == .little && StudioRoom.little.drier == .dry)
        #expect(StudioRoom.spacious.roomier == .spacious && StudioRoom.dry.roomier == .little && StudioRoom.little.roomier == .spacious)
        // The task's band for a new song's room: chords and melody 0.15–0.3 in the usual rooms.
        for genre in Self.allGenres where StudioRoom.preset(for: genre) != .dry {
            let room = StudioRoom.preset(for: genre)
            #expect((0.15...0.3).contains(room.send(for: .harmony)) && (0.15...0.3).contains(room.send(for: .melody)))
        }
    }

    @Test func aTracksOwnSendWinsAndTheBassStaysDry() throws {
        var project = Project.demo()
        try project.addMelody(name: "Lead")
        project.tracks[0].dynamics = TrackDynamics(reverbSend: 0.5)
        project.setStudioMix(StudioMix(room: .spacious, glue: true))
        try project.validate()
        #expect(project.roomSend(track: 0) == 0.5, "The chords' own send is kept")
        #expect(project.roomSend(track: 1) == 0.15, "Drums get the room's drum send")
        #expect(project.roomSend(track: 2) == 0, "The bass stays dry")
        #expect(project.roomSend(track: 3) == 0.25, "The melody gets the room's melody send")
        #expect(project.tracks[0].dynamics?.reverbSend == 0.5 && project.tracks[1].dynamics == nil, "Stored sends are never written")
        let sends = project.kernelDynamics.map { Double($0.reverbSend) }
        #expect(sends.map { ($0 * 100).rounded() } == [50, 15, 0, 25])
        #expect(project.limiterCeiling == StudioMix.limiterCeilingDB && project.gluesMaster)
        project.studioMix?.glue = false
        #expect(!project.gluesMaster)
        // The beat machine's 808 is a melody track named for the bass: dry too.
        var beat = Project.demo()
        try beat.addMelody(name: BeatMachine.bassTrackName)
        beat.setStudioMix(.preset(for: .trap))
        #expect(beat.roomSend(track: 3) == 0)
    }

    @Test func genrePresetsCoverEveryGenre() {
        let dry: Set<BeatPreset.Genre> = [.trap, .drill, .phonk, .techno, .dnb, .bass, .electro, .chiptune]
        // 65: acoustic and world in a little room (the handpan and the flute stay articulate).
        let spacious: Set<BeatPreset.Genre> = [.lofi, .jazz]
        #expect(Self.allGenres.count == 24)
        for genre in Self.allGenres {
            let expected: StudioRoom = dry.contains(genre) ? .dry : spacious.contains(genre) ? .spacious : .little
            #expect(StudioRoom.preset(for: genre) == expected, "\(genre)")
            #expect(StudioMix.preset(for: genre) == StudioMix(room: expected, glue: true))
        }
        #expect(StudioRoom.preset(for: nil) == .little)
        let feels: [FeelLevel: Set<BeatPreset.Genre>] = [
            .none: [.techno, .chiptune],
            .light: [.trap, .drill, .house, .garage, .dnb, .phonk, .synthwave, .bass, .electro],
            .natural: [.pop, .rnb, .rock, .funk, .reggaeton, .afro, .boomBap, .westCoast, .jersey],
            .loose: [.lofi, .jazz, .acoustic, .world],
        ]
        #expect(feels.values.reduce(0) { $0 + $1.count } == 24)
        for (level, genres) in feels { for genre in genres { #expect(SoundDefaults.feel(of: genre) == level, "\(genre)") } }
    }

    @Test func aSongsGenreComesFromItsBeats() throws {
        var project = Project.demo()
        #expect(project.studioGenre == nil && project.proposedStudioMix == StudioMix(room: .little, glue: true))
        guard let lofi = BeatPreset.presets(.lofi).first, let trap = BeatPreset.presets(.trap).first else { Issue.record("No presets"); return }
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        try SectionEditing.append(name: "Outro", bars: 4, to: &project)
        try BackingEditor.placeRhythm(lofi, at: .init(sectionID: project.sections[0].id), in: &project)
        try BackingEditor.placeRhythm(trap, at: .init(sectionID: project.sections[1].id), in: &project)
        try BackingEditor.placeRhythm(lofi, at: .init(sectionID: project.sections[2].id), in: &project)
        #expect(project.studioGenre == .lofi)
        #expect(project.proposedStudioMix.room == .spacious)
        project.setStudioMix(StudioMix(room: .dry, glue: false))
        #expect(project.proposedStudioMix == StudioMix(room: .dry, glue: false), "A song's own studio mix is what the sheet shows")
    }

    // MARK: New songs

    @Test func newSongsStartWithTheGenresStudioMixAndFeel() throws {
        let defaults = SoundDefaults()
        #expect(defaults.studioMix && defaults.feel == .natural && defaults.touchStrength)
        var lofi = try ProjectTemplates.make(name: "New", bpm: 80, root: 0, minor: true, bars: 4, template: .empty)
        defaults.apply(to: &lofi, genre: .lofi)
        #expect(lofi.studioMix == StudioMix(room: .spacious, glue: true) && lofi.masterFX?.limiter == true && lofi.feel == .loose)
        var plain = try ProjectTemplates.make(name: "New", bpm: 120, root: 0, minor: false, bars: 4, template: .starter)
        defaults.apply(to: &plain, genre: nil)
        #expect(plain.studioMix == StudioMix(room: .little, glue: true) && plain.feel == .natural)
        var techno = plain
        defaults.apply(to: &techno, genre: .techno)
        #expect(techno.studioMix?.room == .dry && techno.feel == nil, "Techno stays on the grid; a song never stores .none")
        try lofi.validate(); try plain.validate()
        // Settings off: the studio stays off and the limiter untouched; "On the grid" opts out of feel.
        var off = try ProjectTemplates.make(name: "New", bpm: 80, root: 0, minor: true, bars: 4, template: .empty)
        SoundDefaults(studioMix: false, feel: .none, touchStrength: false).apply(to: &off, genre: .lofi)
        #expect(off.studioMix == nil && off.masterFX?.limiter != true && off.feel == nil)
        // The choices persist under the documented keys.
        let suite = "studio-mix-tests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        #expect(SoundDefaults.load(from: store) == SoundDefaults())
        let chosen = SoundDefaults(studioMix: false, feel: .loose, touchStrength: false)
        chosen.save(to: store)
        #expect(SoundDefaults.load(from: store) == chosen)
        #expect(store.object(forKey: SoundDefaults.Key.studioMix) as? Bool == false && store.string(forKey: SoundDefaults.Key.feel) == "loose")
    }

    // MARK: Words and actions

    @Test func theStudioActionIsOneMixChange() throws {
        var project = Project.demo()
        let on = SongAction(kind: "setStudioMix", value: "spacious")
        #expect(on.isMix && SongAction.kinds.contains("setStudioMix"))
        try SongActionResolver.apply(on, to: &project)
        #expect(project.studioMix == StudioMix(room: .spacious, glue: true) && project.masterFX?.limiter == true)
        project.studioMix?.glue = false
        try SongActionResolver.apply(SongAction(kind: "setStudioMix", value: "dry"), to: &project)
        #expect(project.studioMix == StudioMix(room: .dry, glue: false), "A new room keeps the glue choice")
        try SongActionResolver.apply(SongAction(kind: "setStudioMix", value: "off"), to: &project)
        #expect(project.studioMix == nil && project.masterFX?.limiter == true, "Off leaves the limiter")
        #expect(throws: MusicError.self) { try SongActionResolver.apply(SongAction(kind: "setStudioMix", value: "huge"), to: &project) }
        #expect(on.describe(in: project) == "Studio mix: Spacious")
        #expect(SongAction(kind: "setStudioMix", value: "off").describe(in: project) == "Studio mix off")
        // The mixer's fast path accepts it as a mix edit.
        let base = Project.demo()
        try MixEditValidation.validateChange(from: base, to: base.withStudioMix(.preset(for: .pop)))
    }

    @Test func wordsTurnTheStudioOnAndMoveItsRoom() throws {
        let song = Project.demo()
        let little = [SongAction(kind: "setStudioMix", value: "little")]
        #expect(MixWords.parse("как в студии", project: song) == little)
        #expect(MixWords.parse("сделай студийно", project: song) == little)
        #expect(MixWords.parse("studio mix", project: song) == little)
        #expect(MixWords.parse("make it sound like a studio", project: song) == little)
        #expect(MixWords.parse("студийно и просторно", project: song) == [SongAction(kind: "setStudioMix", value: "little"), SongAction(kind: "masterTweak", value: "moreSpace")],
                "Separate clauses: the studio first, then the echo (the song had no studio when parsed)")
        #expect(MixWords.parse("studio, but drier", project: song).first == SongAction(kind: "setStudioMix", value: "little"))
        #expect(MixWords.parse("просторная студия", project: song) == [SongAction(kind: "setStudioMix", value: "spacious")])
        #expect(MixWords.parse("выключи студию", project: song) == [SongAction(kind: "setStudioMix", value: "off")])
        // Without the studio «суше» and «просторнее» stay the master echo (build 57).
        #expect(MixWords.parse("суше", project: song) == [SongAction(kind: "masterTweak", value: "drier")])
        // With it they move the room a step, two for "much"; at the end the echo moves.
        var studio = song
        studio.setStudioMix(StudioMix(room: .little, glue: true))
        #expect(MixWords.parse("суше", project: studio) == [SongAction(kind: "setStudioMix", value: "dry")])
        #expect(MixWords.parse("просторнее", project: studio) == [SongAction(kind: "setStudioMix", value: "spacious")])
        #expect(MixWords.parse("more space", project: studio) == [SongAction(kind: "setStudioMix", value: "spacious")])
        studio.studioMix?.room = .dry
        #expect(MixWords.parse("гораздо просторнее", project: studio) == [SongAction(kind: "setStudioMix", value: "spacious")])
        #expect(MixWords.parse("суше", project: studio) == [SongAction(kind: "masterTweak", value: "drier")])
        // A genre's song gets the genre's room.
        var lofi = song
        if let beat = BeatPreset.presets(.lofi).first { try BackingEditor.placeRhythm(beat, at: .init(sectionID: lofi.sections[0].id), in: &lofi) }
        #expect(MixWords.parse("как в студии", project: lofi) == [SongAction(kind: "setStudioMix", value: "spacious")])
        var applied = song
        #expect(SongActionResolver.apply(MixWords.parse("как в студии", project: song), to: &applied).isEmpty)
        #expect(applied.studioMix == StudioMix(room: .little, glue: true) && applied.masterFX?.limiter == true)
        #expect(applied.tracks.map(\.gain) == song.tracks.map(\.gain) && applied.sections == song.sections, "Notes and levels stay as they are")
    }

    @Test func claudesUnknownRoomIsRepaired() throws {
        let song = Project.demo()
        let input = MixWordsTask.Input(text: "make it huge", project: song, language: "en")
        let answer = #"{"explanation":"A huge room.","actions":[{"kind":"setStudioMix","part":0,"fromBar":0,"toBar":0,"value":"huge","amount":0}]}"#
        let plan = try JSONDecoder().decode(MixWordsPlan.self, from: Data(answer.utf8))
        let result = try WordsFixture.decode(MixWordsTask.self, plan, input)
        #expect(result.output.project.studioMix == StudioMix(room: .little, glue: true))
        #expect(result.output.actions == [SongAction(kind: "setStudioMix", value: "little")])
        #expect(result.repairs.count == 1 && result.repairs[0].contains("huge"), "\(result.repairs)")
        let spacious = MixWordsPlan(explanation: "More room.", actions: [SongAction(kind: "setStudioMix", value: "spacious")])
        #expect(try WordsFixture.decode(MixWordsTask.self, spacious, input).repairs.isEmpty)
        let prompt = try MixWordsTask.content(input).map { content -> String in if case .text(let text) = content { return text }; return "" }.joined()
        #expect(prompt.contains("Studio: off"))
        #expect(MixWordsTask.instructions.contains("setStudioMix"))
    }

    @Test func thePaletteFindsTheStudioMix() {
        #expect(CommandMatcher.rank("как в студии").first?.command == .studioMix)
        #expect(CommandMatcher.rank("studio mix").first?.command == .studioMix)
        #expect(CommandMatcher.rank("гуманизация").first?.command == .backingFeel)
        #expect(CommandMatcher.rank("микшер").first?.command == .mixer)
        // 59: What's New moved on to build 59 (Build59ContractTests); the palette still finds the studio mix.
    }

    // MARK: True peak and the limiter path

    @Test func truePeakSeesThePeakBetweenSamples() {
        let rate = 48_000
        // Fades in and out over 10 ms, so only the wave itself is measured, not a cut.
        func faded(_ value: (Int) -> Double) -> [Float] {
            (0..<rate).map { index in Float(value(index) * min(1, Double(min(index, rate - 1 - index)) / 480)) }
        }
        // A sine at a quarter of the rate, 45° off: every sample is ±0.707, the wave reaches 1.
        let quarter = faded { sin(Double.pi / 2 * Double($0) + Double.pi / 4) }
        let measured = LoudnessMeter.measure(channels: [quarter], rate: rate)
        #expect(abs(measured.samplePeakDBFS - -3.01) < 0.05)
        #expect(abs(LoudnessMeter.truePeakDBTP(channels: [quarter, quarter])) < 0.05)
        // A low sine: true peak and sample peak agree.
        let low = faded { 0.5 * sin(2 * Double.pi * 997 * Double($0) / Double(rate)) }
        #expect(abs(LoudnessMeter.truePeak(channels: [low]) - 0.5) < 0.002)
        // A full-scale step that starts without a fade overshoots between samples, as it would on a DAC.
        #expect(LoudnessMeter.truePeak(channels: [[Float](repeating: 0.9, count: 64)]) > 0.9)
        #expect(LoudnessMeter.truePeak(channels: [[0, 0, 0]]) == 0 && LoudnessMeter.truePeakDBTP(channels: [[]]) == -200)
    }

    /// Exports with the studio on keep their true peak at or under −1 dBTP, at 48 kHz/24 bit and at
    /// 44.1 kHz/16 bit with dither: songs as people make them (the demo, the starter template, the
    /// build-57 handpan song), and tracks in a minute pushed into the limiter (master and every
    /// track at +6 dB: up to 3 dB of limiting at about −9 LUFS).
    ///
    /// 59: the rock and acoustic tracks bring a recorded kit, so their drum track gets the kernel's
    /// per-hit spread, seeded by the track id (`TrackFeel.identity`): with a fresh `UUID()` every run
    /// was a different mix (rock measured −1.47 to −1.56 dBTP across runs), so the ids are pinned as
    /// in the 58 goldens. The export's true-peak ceiling (`TruePeakCeiling`) guarantees the rest.
    ///
    /// 65: a quick track's synths and built-in voice play at a recording's loudness (`VoiceLevel`,
    /// 6–16 dB under their own). Pushed, the acoustic one (the quietest beat) now peaks at −2.9 dBFS,
    /// under the limiter; the other pushed tracks still reach it, the rock one on the 16-bit path.
    @Test func studioExportsStayUnderMinusOneDBTP() async throws {
        let mix = StudioMix(room: .spacious, glue: true)
        // The handpan song's chorus (dense, with its hall: the convolution is slow in debug builds).
        let handpan = try GoldenSongs.handpan()
        let chorus = handpan.sections[2].start..<(handpan.sections[2].start + 2 * barTicks)
        var songs: [(String, Project, Range<Int>?, SampleLibrary)] = [("demo", Project.demo().withStudioMix(mix), nil, SampleLibrary()),
                                                                     ("handpan-57", handpan.withStudioMix(mix), chorus, SampleLibrary())]
        songs += try GoldenSongs.templates().filter { $0.0.hasPrefix("starter") }.map { ($0.0, $0.1.withStudioMix(mix), 0..<(4 * barTicks), SampleLibrary()) }
        for genre in [BeatPreset.Genre.trap, .house, .lofi, .rock, .dnb, .acoustic] {
            let base = try ProjectTemplates.make(name: "Quick", bpm: QuickTrack.tempo(for: genre, seed: 0), root: 2, minor: true, bars: QuickTrack.sectionBars, template: .empty)
            let quick = try QuickTrack.make(from: base, genre: genre, seed: 0)
            var pushed = quick.project.withStudioMix(.preset(for: genre))
            pushed.master = 6
            for index in pushed.tracks.indices { pushed.tracks[index].gain = min(6, pushed.tracks[index].gain + 6) }
            Golden58.pin(&pushed, salt: 0x59)
            let chorus = QuickTrack.sectionBars * barTicks..<(2 * QuickTrack.sectionBars * barTicks)
            songs.append(("pushed-\(genre.rawValue)", pushed, chorus, try PaletteAudition.library(SampleLibrary(), kit: quick.sounds)))
        }
        for (name, song, range, samples) in songs {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("studio-peak-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            let cd = name.hasSuffix("rock") || name.hasSuffix("acoustic") || name == "demo"
            let settings = cd ? WAVSettings(sampleRate: 44_100, bitDepth: 16, tailSeconds: 1, dither: true) : WAVSettings(sampleRate: 48_000, bitDepth: 24, tailSeconds: 1, dither: false)
            _ = try await OfflineRenderer.render(song, to: url, settings: settings, range: range, samples: samples)
            let channels = try LoudnessMeter.readWAV(url).channels
            let peak = LoudnessMeter.truePeakDBTP(channels: channels)
            #expect(peak <= -1.0, "\(name): true peak \(peak) dBTP")
            if name.hasPrefix("pushed"), !name.hasSuffix("acoustic") {
                let sample = LoudnessMeter.measure(channels: channels, rate: settings.sampleRate).samplePeakDBFS
                #expect(sample > Double(StudioMix.limiterCeilingDB) - 0.1, "\(name) reaches the limiter (\(sample) dBFS)")
            }
        }
    }

    /// The limiter path on an overdriven synthetic song (every hit at 127 with the noise crash,
    /// tracks and master at +6 dB, about −7 LUFS): without the studio it clips as in 57; with it no
    /// sample passes the studio ceiling. Noise squeezed by 12 dB keeps overshoots between samples
    /// that the kernel's sample-peak limiter cannot see (they measured just under 0 dBTP in 58); 59's
    /// export ceiling (`TruePeakCeiling`) takes them to −1 dBTP.
    @Test func anOverdrivenSongHoldsTheSampleCeiling() async throws {
        let plain = try await render(loudProject())
        #expect(LoudnessMeter.truePeakDBTP(channels: plain.channels) > 3, "57 clips it")
        let studio = try await render(loudProject().withStudioMix(.preset(for: .rock)))
        let ceiling = Double(StudioMix.limiterCeilingDB) + 0.01
        #expect(LoudnessMeter.measure(channels: studio.channels, rate: 48_000).samplePeakDBFS <= ceiling)
        #expect(LoudnessMeter.truePeakDBTP(channels: studio.channels) < LoudnessMeter.truePeakDBTP(channels: plain.channels) - 3)
        #expect(LoudnessMeter.truePeakDBTP(channels: studio.channels) <= TruePeakCeiling.ceilingDBTP, "The export ceiling holds")
    }

    /// 59 · The export's true-peak ceiling: under it the samples pass bit for bit (only delayed);
    /// over it — a sine at a quarter of the rate whose peaks fall between samples (+3 dBTP), full-
    /// scale noise, a hard square wave — the result measures at or under −1 dBTP at 44.1 and 48 kHz.
    @Test func theTruePeakCeilingPassesQuietAudioAndHoldsLoudAudio() {
        func run(_ input: [Float], rate: Int) -> (out: [Float], engaged: Bool) {
            var stage = TruePeakCeiling(sampleRate: rate)
            var out: [Float] = []
            var block = input + [Float](repeating: 0, count: stage.latency), other = block
            let ready = stage.process(left: &block, right: &other, count: block.count)
            out = Array(block.prefix(ready))
            #expect(ready == input.count, "Every frame comes out once")
            return (out, stage.engaged)
        }
        var seed: UInt32 = 0x5EED_0059
        func noise() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: seed)) / Float(Int32.max) }
        for rate in [44_100, 48_000] {
            let quiet = (0..<rate / 4).map { index in Float(0.5 * sin(2 * Double.pi * 440 * Double(index) / Double(rate))) }
            let passed = run(quiet, rate: rate)
            #expect(passed.out == quiet && !passed.engaged, "Under the ceiling nothing changes")
            let quarter = (0..<rate / 4).map { index in Float(sin(Double.pi / 2 * Double(index) + Double.pi / 4)) }
            let loudNoise = (0..<rate / 4).map { _ in noise() }
            let square = (0..<rate / 4).map { index in Float(index % 37 < 18 ? 0.99 : -0.99) }
            for (name, signal) in [("quarter", quarter), ("noise", loudNoise), ("square", square)] {
                #expect(LoudnessMeter.truePeakDBTP(channels: [signal]) > -0.2, "\(name) starts over the ceiling")
                let held = run(signal, rate: rate)
                let peak = LoudnessMeter.truePeakDBTP(channels: [held.out])
                #expect(held.engaged && peak <= TruePeakCeiling.ceilingDBTP, "\(name) at \(rate): \(peak) dBTP")
                #expect(peak > TruePeakCeiling.ceilingDBTP - 1.5, "\(name): turned down, not silenced (\(peak) dBTP)")
            }
        }
    }

    // MARK: A/B at equal loudness

    @Test func theComparisonIsLoudnessMatched() async throws {
        let song = Project.demo()
        let mix = StudioMix(room: .spacious, glue: true)
        let range = StudioMixAudition.range(of: song.sections[0], in: song)
        #expect(range == 0..<song.sections[0].length)
        let result = try await StudioMixAudition.matched(song, mix: mix, range: range)
        #expect(result.isMatched(), "difference \(result.differenceLU) LU")
        #expect(abs(result.differenceLU) <= 0.5)
        #expect(result.without.studioMix == nil && result.studio.studioMix == mix && result.studio.masterFX?.limiter == true)
        #expect(result.without.master <= song.master && result.studio.master <= song.master, "Nothing is raised")
        #expect(result.levelLUFS.isFinite && !result.isSilent)
        #expect(result.without.sections == song.sections && result.studio.tracks.map(\.gain) == song.tracks.map(\.gain))
        // A song with nothing in it has nothing to compare.
        let empty = Project(name: "Empty")
        let silent = try await StudioMixAudition.matched(empty, mix: mix, range: 0..<barTicks)
        #expect(silent.isSilent && !silent.isMatched())
        // Long parts compare their first 8 bars.
        var long = Project(name: "Long", bars: 16)
        long.sections[0].length = 16 * barTicks
        #expect(StudioMixAudition.range(of: long.sections[0], in: long) == 0..<(8 * barTicks))
    }
}
