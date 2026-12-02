import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 60 · Step 0: the contract every build-60 group builds on. New fields are nil by default and write
/// no key, so songs made before 60 save, open and play exactly as before; a song that uses an
/// audio-2.0 feature is schema 17; the stubs change nothing; the tables, notices and launch options
/// are in place.
struct Build60ContractTests {
    /// The build-60 keys a song writes, wherever they sit in its JSON (none for a song made before 60).
    static func keys60(_ project: Project) throws -> [String] {
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        func keys(_ value: Any?, _ names: [String]) -> [String] {
            ((value as? [[String: Any]]) ?? []).flatMap { item in names.filter { item[$0] != nil } }
        }
        var found = json["voiceTakes"] == nil ? [] : ["voiceTakes"]
        let tracks = json["audioTracks"] as? [[String: Any]] ?? []
        found += keys(json["audioTracks"], ["kind", "input", "inserts", "sends", "tune", "takeGroups", "harmonies", "double"])
        found += tracks.flatMap { keys($0["clips"], ["pan", "fadeShape"]) }
        found += keys(json["audioAssets"], ["channels", "encoding"])
        found += (json["sections"] as? [[String: Any]] ?? []).compactMap { ($0["backing"] as? [String: Any])?["players"] == nil ? nil : "players" }
        found += (json["tracks"] as? [[String: Any]] ?? []).flatMap { keys($0["clips"], ["loopID"]) }
        return found
    }
    static func sortedJSON(_ project: Project) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(project)
    }

    static func classicSongs() throws -> [Project] {
        try InstrumentFixtures.with { [Project.demo(), try GoldenSongs.handpan(), try Golden58.melodyDemo()] + (try Golden59.songs().map(\.project)) }
    }

    /// A song with an audio track, ready for 60 fields.
    static func audioSong() throws -> Project { try Golden59.audio() }

    @Test func classicSongsSaveWithoutBuild60KeysAndKeepTheirSchema() throws {
        for project in try Self.classicSongs() {
            #expect(try Self.keys60(project).isEmpty, "A song made before 60 writes no 60 key")
            #expect(!project.usesAudio2 && project.requiredSchemaVersion == (project.hasAudioTracks ? 16 : 15))
            #expect(try ProjectDocument.decode(try JSONEncoder().encode(project)) == project)
        }
        // 61: the newest schema is 18 (stems, plug-in instruments, mastering, past 128 bars); 17 and 16 keep their meaning.
        #expect(Project.newestSchemaVersion == 18 && Project.audio2SchemaVersion == 17 && Project.audioSchemaVersion == 16)
    }

    @Test func everyAudio2FieldMakesTheSongSchema17() throws {
        let base = try Self.audioSong()
        let take = try #require(base.audioAssets?.first)
        let changes: [(String, (inout Project) -> Void)] = [
            ("kind", { $0.audioTracks![0].kind = .vocal }),
            ("input", { $0.audioTracks![0].input = .stereo }),
            ("inserts", { $0.audioTracks![0].inserts = VocalChainPreset.pop.chain }),
            ("sends", { $0.audioTracks![0].sends = AudioSends() }),
            ("tune", { $0.audioTracks![0].tune = LiveTuneSettings(enabled: true) }),
            ("takeGroups", { $0.audioTracks![0].takeGroups = [TakeGroup(start: 0, length: barTicks, takes: [TakeRef(assetID: take.id, offset: 0, number: 1)])] }),
            ("harmonies", { $0.audioTracks![0].harmonies = [HarmonyLine(interval: .thirdAbove, notes: [HarmonyNote(tick: 0, duration: 480, pitch: 64)])] }),
            ("double", { $0.audioTracks![0].double = DoubleSettings(mode: .artificial, cents: 10, delayMs: 20) }),
            ("clip pan", { $0.audioTracks![0].clips[0].pan = 0.3 }),
            ("fade shape", { $0.audioTracks![0].clips[0].fadeShape = .equalPower }),
            ("stereo take", { $0.audioAssets![0].channels = 2 }),
            ("Int24 take", { $0.audioAssets![0].encoding = .pcm24 }),
            ("voice takes", { $0.voiceTakes = [VoiceTakeData(assetID: take.id, analysisVersion: 1, notes: [SungNote(onset: 0.1, duration: 0.5, pitch: 64.2, confidence: 0.9)])] }),
            ("fifth track", { project in for name in ["4", "5"] { var track = AudioTrack(name: name); track.clips = []; project.audioTracks!.append(track) } }),
        ]
        for (name, change) in changes {
            var project = base
            change(&project)
            #expect(project.usesAudio2 && project.requiredSchemaVersion == 17, "\(name) needs schema 17")
            AudioTrackEditing.normalize(&project)
            #expect(project.schemaVersion == 17)
            try project.validate()
            let data = try JSONEncoder().encode(project)
            let reopened = try ProjectDocument.decode(data)
            #expect(reopened == project, "\(name) round-trips")
            // Without the feature the song is 16 again and writes the 59 bytes.
            var plain = reopened
            plain.audioTracks = base.audioTracks; plain.audioAssets = base.audioAssets; plain.voiceTakes = nil
            AudioTrackEditing.normalize(&plain)
            let plainBytes = try Self.sortedJSON(plain), baseBytes = try Self.sortedJSON(base)
            #expect(try Self.keys60(project).count == (name == "fifth track" ? 0 : 1) && (try Self.keys60(plain)).isEmpty)
            #expect(plain.schemaVersion == 16 && plainBytes == baseBytes)
        }
        // A file that says 17 without a 60 feature opens as 16 (or 15 without audio tracks).
        var labelled = base; labelled.schemaVersion = 17
        #expect(try ProjectDocument.decode(JSONEncoder().encode(labelled)).schemaVersion == 16)
        var empty = Project.demo(); empty.schemaVersion = 17
        #expect(try ProjectDocument.decode(JSONEncoder().encode(empty)).schemaVersion == 15)
        // 61: a file that says 18 without a 61 feature opens as 16 too; a newer schema is still refused.
        var eighteen = base; eighteen.schemaVersion = 18
        #expect(try ProjectDocument.decode(JSONEncoder().encode(eighteen)).schemaVersion == 16)
        var future = base; future.schemaVersion = 19
        #expect(throws: MusicError.self) { try ProjectDocument.decode(JSONEncoder().encode(future)) }
    }

    @Test func schema17BudgetsAndLimits() throws {
        var project = try Self.audioSong()
        let record = try #require(project.audioAssets?.first)
        // 25 recordings: more than a 16 song may keep, so the song is 17 and keeps up to 96.
        var extra = (0..<23).map { index -> AudioAssetRecord in var copy = record; copy.id = UUID(uuid: (0x60, UInt8(index), 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 9)); return copy }
        project.audioAssets! += extra
        #expect(project.audioAssets!.count == 25 && project.usesAudio2)
        AudioTrackEditing.normalize(&project)
        try project.validate()
        extra = (0..<72).map { index -> AudioAssetRecord in var copy = record; copy.id = UUID(uuid: (0x60, UInt8(index), 1, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 9)); return copy }
        project.audioAssets! += extra
        #expect(project.audioAssets!.count == 97)
        #expect(throws: MusicError.self) { try project.validate() }
        // A build-60 take may be 10 minutes and 180 MB; a 54 take keeps 120 s and 32 MB.
        var long = record; long.encoding = .pcm24; long.channels = 2; long.duration = 600; long.byteCount = 172_800_100
        try long.validate()
        long.duration = 601
        #expect(throws: MusicError.self) { try long.validate() }
        var old = record; old.duration = 121
        #expect(throws: MusicError.self) { try old.validate() }
        long.duration = 600; long.channels = 3
        #expect(throws: MusicError.self) { try long.validate() }
        #expect(AudioTrackEditing.audio2MaximumTakes == 96 && AudioTrackEditing.audio2MaximumTracks == 8 && AudioTrackEditing.kernelLanes == 8)
        // 60 (group V): the editing gestures take the schema-17 limits; the schema-16 limits decide 17.
        #expect(AudioTrackEditing.maximumTracks == 8 && AudioTrackEditing.maximumTakes == 96 && AudioTrackEditing.maximumClips == 128)
        #expect(AudioTrackEditing.classicMaximumTracks == 4 && AudioTrackEditing.classicMaximumTakes == 24 && AudioTrackEditing.classicMaximumClips == 64)
    }

    @Test func newFieldsAreValidated() throws {
        let base = try Self.audioSong()
        let take = try #require(base.audioAssets?.first)
        let bad: [(String, (inout Project) -> Void)] = [
            ("high-pass", { $0.audioTracks![0].inserts = AudioInsertChain(highPassHz: 900) }),
            ("ratio", { $0.audioTracks![0].inserts = AudioInsertChain(compressor: Compressor(thresholdDB: -20, ratio: 40, attackMs: 5, releaseMs: 100, makeupDB: 0)) }),
            ("send", { $0.audioTracks![0].sends = AudioSends(room: 1.5) }),
            ("tune speed", { $0.audioTracks![0].tune = LiveTuneSettings(enabled: true, speed: 2) }),
            ("clip pan", { $0.audioTracks![0].clips[0].pan = -3 }),
            ("take of another song", { $0.audioTracks![0].takeGroups = [TakeGroup(start: 0, length: barTicks, takes: [TakeRef(assetID: UUID(), offset: 0, number: 1)])] }),
            ("comp outside its group", { $0.audioTracks![0].takeGroups = [TakeGroup(start: 0, length: barTicks, comp: [CompSegment(start: 0, end: 2 * barTicks, take: nil)])] }),
            ("four harmony lines", { $0.audioTracks![0].harmonies = (0..<4).map { _ in HarmonyLine(interval: .fifthAbove) } }),
            ("harmony past the song", { $0.audioTracks![0].harmonies = [HarmonyLine(interval: .octaveBelow, notes: [HarmonyNote(tick: 0, duration: 99 * barTicks, pitch: 50)])] }),
            ("real double without its mode", { $0.audioTracks![0].double = DoubleSettings(mode: .artificial, take: UUID()) }),
            ("voice take of a missing recording", { $0.voiceTakes = [VoiceTakeData(assetID: UUID(), analysisVersion: 1, notes: [])] }),
            ("edit of a missing note", { $0.voiceTakes = [VoiceTakeData(assetID: take.id, analysisVersion: 1, notes: [], edits: [PitchEdit(note: UUID(), center: 60)])] }),
            ("player axes", { $0.sections[0].backing = SectionBacking(players: SessionPlayers(drums: PlayerAxes(complexity: 2))) }),
            ("kit pieces", { $0.sections[0].backing = SectionBacking(players: SessionPlayers(kitPieces: [3, 3])) }),
            ("loop id", { $0.tracks[0].clips[0].loopID = "loop with spaces" }),
        ]
        for (name, change) in bad {
            var project = base
            change(&project)
            AudioTrackEditing.normalize(&project)
            #expect(throws: (any Error).self, "\(name) is refused") { try project.validate() }
        }
        // Players and loop credits ride along without a schema change, like 58's feel.
        var players = base
        players.sections[0].backing = SectionBacking(players: SessionPlayers(drums: PlayerAxes(complexity: 0.8, intensity: 0.3), fills: FillSettings(amount: .some, beats: 2), vocalSpace: .gentle))
        players.tracks[0].clips[0].loopID = "drums.boom-bap.042"
        try players.validate()
        #expect(players.requiredSchemaVersion == 16 && players.sections[0].backing?.stored != nil)
        #expect(SectionBacking(players: SessionPlayers()).stored != nil && SectionBacking().stored == nil)
        #expect(try ProjectDocument.decode(JSONEncoder().encode(players)) == players)
    }

    @Test func theStubsChangeNothing() throws {
        let song = try GoldenSongs.handpan()
        var played = song
        for index in played.sections.indices { played.sections[index].backing = (played.sections[index].backing ?? SectionBacking()).with(players: SessionPlayers(vocalSpace: .strong)) }
        #expect(Compiler.notes(played) == Compiler.notes(song), "Session players are a stub until group R")
        #expect(AudioTrackEditing.vocalSpans(song).isEmpty && MIDIExtras.extraTracks(song, range: 0..<song.length).isEmpty)
        #expect(SessionPlayers.apply(Compiler.notes(song), project: song) == Compiler.notes(song))
        // 60 (group V): mix by words names the vocal presets.
        #expect(VocalChainPreset.named("как на радио") == .radio)
        let kernel = try #require(lg_create(48000))
        defer { lg_destroy(kernel) }
        #expect(song.applyAudioTune(to: kernel, revision: 1))
        #expect(AudioTrackKernel.startTakeStreaming(kernel, live: false), "Take streams are available (group K)")
        // Group T: PSOLA renders; WORLD stays off (it missed its build-60 gate, tune_render_test).
        #expect(lg_tune_available(Int32(LG_TUNE_PSOLA)) == 1 && lg_tune_available(Int32(LG_TUNE_WORLD)) == 0)
        #expect(lg_tune_latency(kernel, 0) == 0 && lg_low_latency(kernel, 1) == 1 && lg_low_latency(kernel, 0) == 1)
        // A MIDI file grows by the extra tracks a feature adds, and only then.
        let notes = Compiler.notes(song)
        let plain = try MIDIExporter.sequence(song, notes: notes, duration: song.length)
        let sung = MIDIExtraTrack(name: "Sung line", channel: 15, notes: [CompiledNote(tick: 0, duration: 480, pitch: 64, velocity: 90, track: 0, lyric: "la")])
        let extended = try MIDIExporter.sequence(song, notes: notes, duration: song.length, extraTracks: [sung])
        #expect(extended.count > plain.count && extended[11] == plain[11] + 1 && extended.prefix(11) == plain.prefix(11))
    }

    @Test func theAudioTrackKernelSendsWhat59Sent() async throws {
        let project = try Self.audioSong()
        let takes = try Golden59.takes()
        let plan = AudioTrackKernel.plan(project)
        #expect(plan.lanes.count == 3 && plan.clips == AudioTrackEditing.kernelClips(project))
        #expect(plan.lanes[2].audible == false && plan.lanes[0].gainDB == -4)
        let kernel = try #require(lg_create(48000))
        defer { lg_destroy(kernel) }
        #expect(AudioTrackKernel.submit(project, kernel: kernel, takes: takes, live: false))
        #expect(!AudioTrackKernel.submit(project, kernel: kernel, takes: AudioTakeLibrary(), live: false), "An export fails on a missing take")
        #expect(AudioTrackKernel.submit(project, kernel: kernel, takes: AudioTakeLibrary(), live: true), "Live playback waits for it")
        #expect(AudioTakeLibrary.submit(project, range: 0..<project.length, kernel: kernel, takes: takes, isolated: nil))
    }

    @Test func theVocalPresetTable() throws {
        #expect(VocalChainPreset.allCases.map(\.rawValue) == ["clean", "pop", "rap", "warm", "radio", "lofi"])
        for preset in VocalChainPreset.allCases {
            try preset.chain.validate()
            try preset.sends.validate()
            #expect(preset.chain.preset == preset && preset.chain.compressor != nil)
        }
        #expect(VocalChainPreset.clean.parameters.highPassHz == 80 && VocalChainPreset.clean.parameters.eq == nil)
        #expect(VocalChainPreset.radio.parameters.compressor.ratio == 8 && VocalChainPreset.radio.sends.room == 0.05)
        #expect(VocalChainPreset.lofi.parameters.deesser == nil && VocalChainPreset.lofi.parameters.saturation == 0.45)
        #expect(VocalChainPreset.pop.parameters.eq?.bands.filter(\.enabled).count == 3)
    }

    @Test func loopsLaunchOptionsAndLatencyRules() throws {
        let root = SoundRealismCompatibilityTests.repository
        let shipped = try LoopLibrary.decode(Data(contentsOf: root.appendingPathComponent("Resources/Loops/loops.json")))
        #expect(shipped.loops.count >= 1_900 && shipped.license == "CC0-1.0", "Group R ships the LoopForge library")
        let entry = LoopEntry(id: "keys.lofi.001", family: .chords, genre: .lofi, instrument: "rhodes", bars: 4, bpm: 70...95, mode: "minor",
                              degrees: [[0, 960, 1, 0, 90]], chords: ["i", "VI"], tags: ["lofi"], energy: 1, complexity: 2)
        let library = LoopLibrary(loops: [entry])
        #expect(try LoopLibrary.decode(JSONEncoder().encode(library)) == library)
        #expect(LoopLibrary.isValidID(entry.id) && !LoopLibrary.isValidID("") && !LoopLibrary.isValidID("a b"))
        let launch = Build60Launch(arguments: ["--uitesting", "--mic-fixture=sung-a", "--latency-fixture=speaker-23", "--claude-fixture",
                                               "--claude-stub-fail=lyrics", "--network-fixture=offline", "--loops-fixture=small", "--players-defaults=60",
                                               "--audio-fixture=takes-loop-4", "--vocal-fixture", "off-key", "--route-fixture=usb-stereo"])
        #expect(launch.micFixture == "sung-a" && launch.latencyMilliseconds == 23 && launch.claudeFixture && launch.claudeFailure == "lyrics")
        #expect(launch.offline && launch.loopsFixture == "small" && launch.playersOnNewSongs && launch.audioFixture == "takes-loop-4")
        #expect(launch.vocalFixture == "off-key" && launch.routeFixture == "usb-stereo")
        #expect(Build60Launch(arguments: ["--latency-fixture=12.7"]).latencyMilliseconds == 12.7 && Build60Launch(arguments: ["--latency-fixture=noisy"]).latencyMilliseconds == nil)
        let plain = Build60Launch(arguments: ["--uitesting"])
        #expect(!plain.playersOnNewSongs && !plain.offline && plain.micFixture == nil && !plain.claudeFixture)
        #expect(LatencyLab.probes == 8 && LatencyLab.probesNeeded == 6 && !LatencyLab.stampTouches)
        LatencyLab.stampTouches = true
        #expect(LatencyLab.stampTouches)
        LatencyLab.stampTouches = false
    }

    /// Each feature's table exists in RU and EN with the same keys and the same placeholders.
    @Test func theBuild60StringTablesMatch() throws {
        let root = SoundRealismCompatibilityTests.repository
        for table in ["Vocal", "Latency", "WholeSong", "Players", "Loops"] {
            func read(_ language: String) throws -> [String: String] {
                let url = root.appendingPathComponent("Resources/\(language).lproj/\(table).strings")
                let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
                return try #require(value as? [String: String], "\(table) \(language) parses")
            }
            let en = try read("en"), ru = try read("ru")
            #expect(!en.isEmpty && Set(en.keys) == Set(ru.keys), "\(table): the same keys in RU and EN")
            for (key, value) in ru {
                let count = { (text: String) in text.components(separatedBy: "%@").count }
                #expect(count(key) == count(value) && count(key) == count(en[key] ?? ""), "\(table): placeholders of \(key)")
                #expect(!value.contains("%") || value.replacingOccurrences(of: "%@", with: "").contains("%") == false, "\(table): stray % in \(key)")
            }
        }
    }

    /// The vendored renderers' licences ship in the app (Settings › About opens them).
    @Test func theWorldAndSignalsmithNoticesShipInTheApp() throws {
        let root = SoundRealismCompatibilityTests.repository
        let third = root.appendingPathComponent("Packages/MusicDomain/Sources/AudioDSP/ThirdParty")
        func text(_ path: URL) throws -> String { try String(contentsOf: path, encoding: .utf8) }
        let world = try text(root.appendingPathComponent("Resources/Acknowledgements/WORLD-NOTICE.txt"))
        let worldLicence = try text(third.appendingPathComponent("world/LICENSE.txt"))
        #expect(world.contains("\nWORLD\n") && world.contains(worldLicence))
        let stretch = try text(root.appendingPathComponent("Resources/Acknowledgements/SignalsmithStretch-NOTICE.txt"))
        let stretchLicence = try text(third.appendingPathComponent("signalsmith/LICENSE.txt"))
        let linearLicence = try text(third.appendingPathComponent("signalsmith/signalsmith-linear/LICENSE.txt"))
        #expect(stretch.contains("\nSignalsmith Stretch\n") && stretch.contains(stretchLicence) && stretch.contains(linearLicence))
    }

    /// 60 integration: speech recognition's notice (whisper.cpp and ggml, the Whisper weights, CMUdict) opens on the same page.
    @Test func theSpeechNoticeShipsInTheApp() throws {
        let root = SoundRealismCompatibilityTests.repository
        let speech = try String(contentsOf: root.appendingPathComponent("Resources/Acknowledgements/SpeechRecognition-NOTICE.txt"), encoding: .utf8)
        #expect(speech.contains("\nwhisper.cpp and ggml\n") && speech.contains("OpenAI Whisper") && speech.contains("MIT License"))
        let page = try String(contentsOf: root.appendingPathComponent("Features/ThirdPartyNotices.swift"), encoding: .utf8)
        #expect(page.contains("notice(\"SpeechRecognition-NOTICE\", heading: \"whisper.cpp and ggml\""))
    }
}

private extension SectionBacking {
    func with(players: SessionPlayers) -> SectionBacking { var copy = self; copy.players = players; return copy }
}
