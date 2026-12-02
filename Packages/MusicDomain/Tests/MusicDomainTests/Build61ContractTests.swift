import Testing
import Foundation
import AudioDSP
import StemsDSP
@testable import MusicDomain

/// 61 · Step 0: the contract every build-61 group builds on. New fields are nil by default and write no key, so songs
/// made before 61 save, open and play exactly as before; a song that uses a build-61 feature (stems, plug-in
/// instruments, mastering 2.0, more than 128 bars) is schema 18; the kernel's new C APIs leave the classic path
/// untouched; the stems model pack, the layout decision, the launch options, the room seam and the string tables are
/// in place. These tests pin the contract, not the stubs: they hold once the groups fill their parts.
struct Build61ContractTests {
    /// The build-61 keys a song writes, wherever they sit in its JSON (none for a song made before 61).
    static func keys61(_ project: Project) throws -> [String] {
        let text = String(decoding: try Build60ContractTests.sortedJSON(project), as: UTF8.self)
        return ["instrumentPlugin", "pluginFreeze", "stem", "mastering"].filter { text.contains("\"\($0)\":") }
    }

    static func songsBefore61() throws -> [Project] {
        try Build60ContractTests.classicSongs() + (try Golden60.songs().map(\.project))
    }

    static let source = String(repeating: "ab", count: 32)
    static func stemRef(_ kind: StemKind = .vocals) -> StemRef { StemRef(set: "\(source)/htdemucs-4s/0.000-180.000", kind: kind) }
    static func plugin(_ kind: PluginReference.Kind = .instrument) -> PluginReference {
        PluginReference(kind: kind, type: PluginReference.fourCC("aumu"), subtype: PluginReference.fourCC("samp"), manufacturer: PluginReference.fourCC("appl"),
                        name: "AUSampler", maker: "Apple")
    }

    // MARK: Schema 18

    @Test func songsMadeBefore61WriteNo61KeyAndKeepTheirSchema() throws {
        for project in try Self.songsBefore61() {
            #expect(try Self.keys61(project).isEmpty, "a song made before 61 writes no 61 key")
            #expect(!project.uses61 && project.requiredSchemaVersion == project.schemaVersion && project.schemaVersion <= 17)
            #expect(try ProjectDocument.decode(try JSONEncoder().encode(project)) == project)
        }
        #expect(Project.build61SchemaVersion == 18 && Project.newestSchemaVersion == 18)
    }

    @Test func every61FieldMakesTheSongSchema18AndBack() throws {
        let base = try Golden59.audio()
        let baseBytes = try Build60ContractTests.sortedJSON(base)
        var frozen = base.audioAssets![0]; frozen.id = UUID(); frozen.origin = .plugin
        var stemRecord = base.audioAssets![0]; stemRecord.id = UUID(); stemRecord.origin = .stem; stemRecord.stem = Self.stemRef(); stemRecord.channels = 2; stemRecord.encoding = .pcm16
        let changes: [(String, (inout Project) -> Void)] = [
            ("mastering", { $0.mastering = Mastering() }),
            ("instrumentPlugin", { $0.tracks[2].instrumentPlugin = Self.plugin() }),
            ("pluginFreeze", { project in project.audioAssets!.append(frozen); project.tracks[2].pluginFreeze = FrozenSound(assetID: frozen.id, stamp: "notes|state") }),
            ("stem", { $0.audioTracks![0].stem = Self.stemRef() }),
            ("stem", { project in project.audioAssets!.append(stemRecord); project.audioTracks![1].clips[0].assetID = stemRecord.id }),
        ]
        for (key, change) in changes {
            var project = base
            change(&project)
            #expect(throws: MusicError.self) { try project.validate() }   // still labelled 16
            project.normalizeSchema()
            #expect(project.schemaVersion == 18 && project.uses61, "\(key) makes the song 18")
            try project.validate()
            #expect(try Self.keys61(project) == [key])
            let reopened = try ProjectDocument.decode(try JSONEncoder().encode(project))
            #expect(reopened == project && reopened.schemaVersion == 18)
        }
        // Without them the song is 16 again and saves its old bytes.
        var labelled = base; labelled.schemaVersion = 18
        let opened = try ProjectDocument.decode(try JSONEncoder().encode(labelled))
        let openedBytes = try Build60ContractTests.sortedJSON(opened)
        #expect(opened.schemaVersion == 16 && openedBytes == baseBytes)
        var empty = Project.demo(); empty.schemaVersion = 18
        #expect(try ProjectDocument.decode(JSONEncoder().encode(empty)).schemaVersion == 15)
        var sixty = try Golden60.vocalChain(); sixty.schemaVersion = 18
        #expect(try ProjectDocument.decode(JSONEncoder().encode(sixty)).schemaVersion == 17)
        var future = base; future.schemaVersion = 19
        #expect(throws: MusicError.self) { try ProjectDocument.decode(JSONEncoder().encode(future)) }
    }

    /// 256 bars (manager decision); the 128 bars of builds 38–60 decide the schema.
    @Test func songsPast128BarsAreSchema18() throws {
        #expect(maximumSongBars == 256 && songTickLimit == 256 * barTicks && classicMaximumSongBars == 128 && classicSongTickLimit == 491_520)
        var long = Project(name: "Long", bars: 129)
        #expect(long.uses61 && long.requiredSchemaVersion == 18)
        long.normalizeSchema()
        try long.validate()
        var classic = Project(name: "Classic", bars: 128)
        #expect(!classic.uses61 && classic.requiredSchemaVersion == 15)
        try classic.validate()
        classic.schemaVersion = 18
        #expect(try ProjectDocument.decode(JSONEncoder().encode(classic)).schemaVersion == 15)
        #expect(MusicError.limit.errorDescription?.contains("256") == true)
    }

    @Test func the61FieldsAreValidated() throws {
        var project = try Golden59.audio()
        project.tracks[2].instrumentPlugin = Self.plugin(.effect)
        project.normalizeSchema()
        #expect(throws: MusicError.self) { try project.validate() }   // an effect is not an instrument
        project.tracks[2].instrumentPlugin = Self.plugin()
        try project.validate()
        for _ in 0..<3 { try project.addMelody() }
        for index in 2..<project.tracks.count { project.tracks[index].instrumentPlugin = Self.plugin() }
        #expect(project.hostedTrackIndices.count == 4 && PluginInstrumentEditing.maximumTracks == 4)
        try project.validate()
        try project.addMelody(); project.tracks[project.tracks.count - 1].instrumentPlugin = Self.plugin()
        #expect(throws: MusicError.self) { try project.validate() }   // a fifth plug-in track
        var frozen = try Golden59.audio()
        frozen.tracks[2].pluginFreeze = FrozenSound(assetID: UUID(), stamp: "x")
        frozen.normalizeSchema()
        #expect(throws: MusicError.self) { try frozen.validate() }   // its recording is not in the song
        var mastered = try Golden59.audio()
        mastered.mastering = Mastering(width: 2)
        mastered.normalizeSchema()
        #expect(throws: MusicError.self) { try mastered.validate() }
        mastered.mastering = Mastering(target: .custom)
        #expect(throws: MusicError.self) { try mastered.validate() }   // custom needs its LUFS
        mastered.mastering = Mastering(target: .custom, customLUFS: -12)
        try mastered.validate()
        #expect(throws: MusicError.self) { try StemRef(set: "nope", kind: .bass).validate() }
        var record = try Golden59.audio().audioAssets![0]
        record.stem = Self.stemRef()
        #expect(throws: MusicError.self) { try record.validate() }   // only a .stem record names a stem
        record.origin = .stem
        try record.validate()
        record.stem = nil
        #expect(throws: MusicError.self) { try record.validate() }
    }

    @Test func cleaningUpTakesKeepsAFrozenPluginSound() throws {
        var project = try Golden59.audio()
        var frozen = project.audioAssets![0]; frozen.id = UUID(); frozen.origin = .plugin
        project.audioAssets!.append(frozen)
        project.tracks[2].pluginFreeze = FrozenSound(assetID: frozen.id, stamp: "notes|state")
        AudioTrackEditing.removeUnusedTakes(&project)
        #expect(project.audioAssets?.contains { $0.id == frozen.id } == true)
    }

    // MARK: Stems

    @Test func theStemsPlanAndTheModelPack() throws {
        #expect(StemSeparation.segments(seconds: 180) == 31 && StemSeparation.segments(seconds: 5) == 1 && StemSeparation.segments(seconds: 0) == 0)
        #expect(StemSeparation.stemBytes(seconds: 60) == 60 * 192_000 + 4_096)
        #expect(StemKind.modelOrder == [.drums, .bass, .other, .vocals] && StemLayout.vocalsAndBacking.kinds == [.vocals, .backing])
        let record = StemSetRecord(sourceSha256: Self.source, title: "Song", sourceExtension: "mp3", sourceBytes: 7_800_000, sourceDuration: 180,
                                   range: StemRange(start: 0, end: 180), layout: .four)
        #expect(record.id == Self.stemRef().set && StemLibrary.path(of: Self.stemRef()) == record.id + "/vocals.caf")
        #expect(try JSONDecoder().decode(StemSetRecord.self, from: JSONEncoder().encode(record)) == record)
        #expect(StemProject.needsRange(seconds: 601, bpm: nil) && StemProject.needsRange(seconds: 520, bpm: 120) && !StemProject.needsRange(seconds: 500, bpm: 120))
        #expect(throws: StemProjectError.self) { try StemProject.make(record: record, layout: .four, analysis: nil) }
        // One `kind: "model"` entry in packs.json (integrator decision), never offered to build 60.
        let pack = StemsModel.defaultPack
        #expect(pack.id == "stems-model" && pack.kind == "model" && ModelPacks.isModel(pack) && pack.minAppBuild == 61 && pack.instruments.isEmpty)
        #expect(pack.model?.file == "htdemucs-4s.lgdm" && pack.licences == ["MIT"] && pack.model?.sha256.count == 64)
        let catalog = PackCatalog(packs: [pack])
        let decoded = try JSONDecoder().decode(PackCatalog.self, from: JSONEncoder().encode(catalog))
        #expect(decoded.packs == [pack])
        // The engine refuses every file until group S ports it; a missing file is refused for good.
        #expect(lg_stems_open("/nonexistent/htdemucs-4s.lgdm", 0) == nil)
    }

    // MARK: Kernel

    /// The kernel's build-61 APIs answer with the classic path while nothing is attached or enabled.
    @Test func theKernelsNewAPIsKeepTheClassicPath() throws {
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        #expect(lg_hosted_compensation(kernel) == 0 && lg_hosted_released(kernel, 0) == 1)
        #expect(lg_master_latency(kernel) == lg_limiter_latency(kernel))
        var off = LGMaster2(); off.enabled = 0
        #expect(lg_master2(kernel, &off) == 1 && lg_tempo_trim(kernel, 1) == 1)
        var sample = LGTransportSample()
        #expect(lg_transport_sample(kernel, &sample) == 1 && sample.playing == 0)
        let front = try #require(lg_render_front_create(48_000, 4096))
        #expect(lg_render_front_practice(front, 1, 0, 0, 0) == 1 && lg_render_front_position(front, kernel) == lg_tick(kernel))
        lg_render_front_destroy(front)
        #expect(Int(LG_HOSTED_SUBBLOCK) == 128 && Int(LG_HOSTED_SLOTS) == 4)
        // A song without plug-ins or mastering sends nothing.
        let song = Project.demo()
        #expect(song.hostedTrackIndices.isEmpty && song.applyHosted(to: kernel) && song.applyMastering(to: kernel))
    }

    // MARK: iPad, launch options, practice, room

    @Test func everyIPhoneKeepsTheIPhoneLayout() {
        let phones: [(Double, Double)] = [(375, 667), (667, 375), (393, 852), (852, 393), (440, 956), (956, 440), (932, 430)]
        for (width, height) in phones { #expect(TabletLayout.decide(idiom: .phone, width: width, height: height) == .phone) }
        #expect(TabletLayout.decide(idiom: .pad, width: 699, height: 1000) == .phone)
        #expect(TabletLayout.decide(idiom: .pad, width: 700, height: 1000) == .regular && TabletLayout.decide(idiom: .pad, width: 1099, height: 800) == .regular)
        #expect(TabletLayout.decide(idiom: .pad, width: 1100, height: 800) == .wide && TabletLayout.decide(idiom: .pad, width: 1376, height: 1032) == .wide)
        #expect(!TabletLayout.inspectorIsColumn(layout: .regular, width: 999) && TabletLayout.inspectorIsColumn(layout: .regular, width: 1000))
        #expect(!TabletLayout.inspectorIsColumn(layout: .phone, width: 1200))
    }

    @Test func build61LaunchOptions() {
        let quiet = Build61Launch(arguments: ["app", "--uitesting"])
        #expect(quiet.uiTesting && quiet.stemsModel == nil && quiet.stemsFixture == nil && quiet.roomTransport == nil && quiet.roomFixture == nil
                && quiet.auv3Fixture == nil && quiet.masterFixture == nil && !quiet.reduceMotion && quiet.featureLevel == nil && !quiet.roomIsLoopback)
        let all = Build61Launch(arguments: ["app", "--uitesting", "--stems-model=installed", "--stems-fixture=long-140-bars", "--room-transport=loopback",
                                            "--room-fixture=peer-bot-join", "--auv3-fixture=latency-42ms", "--master-fixture=quiet", "--reduce-motion",
                                            "--feature-level=simple"])
        #expect(all.stemsModel == "installed" && all.stemsFixtureBars == 140 && all.roomIsLoopback && all.roomFixture == "peer-bot-join")
        #expect(all.auv3LatencyMilliseconds == 42 && all.masterFixture == "quiet" && all.reduceMotion && all.featureLevel == "simple")
        #expect(Build61Launch(arguments: ["--auv3-fixture=crash"]).auv3LatencyMilliseconds == nil)
    }

    @Test func practiceGainsChangeOnlyACopy() throws {
        let song = try Golden59.audio()
        #expect(PracticeOverlay().applied(to: song) == song)
        let vocals = song.audioTracks![0].id, guitar = song.audioTracks![1].id, bass = song.tracks[2].id
        let overlay = PracticeOverlay(audioTracks: [vocals: nil, guitar: PracticeOverlay.quietDB], tracks: [bass: nil])
        let playing = overlay.applied(to: song)
        #expect(playing.audioTracks![0].mute && playing.audioTracks![1].gain == song.audioTracks![1].gain - 15 && playing.tracks[2].mute)
        #expect(song.audioTracks![0].mute == false, "the song itself never changes")
    }

    @Test func theRoomSeam() throws {
        #expect(RoomProtocol.version == 1 && RoomProtocol.maximumParticipants == 4 && RoomProtocol.bonjourType == "_lagrilla-room._tcp")
        #expect(RoomProtocol.isRoomLink(URL(string: "lagrilla://room#abc.def.123")!) && !RoomProtocol.isRoomLink(URL(string: "lagrilla://remix#x")!))
        let (host, guest) = RoomLoopback.pair()
        var heard: [(Data, RoomStream)] = []
        guest.onReceive = { data, stream in heard.append((data, stream)) }
        host.send(Data([1, 2, 3]), on: .control)
        #expect(heard.count == 1 && heard[0].0 == Data([1, 2, 3]) && heard[0].1 == .control)
        var closed = false
        guest.onClose = { closed = true }
        host.close()
        #expect(closed && guest.isClosed)
        let ops: [RoomOp] = [.set(.bpm, .double(96.5)), .upsert(.clip(track: UUID(), UUID()), .object(["length": .int(3840), "muted": .bool(true)])),
                             .delete(.section(UUID())), .order(.tracks, [UUID()]), .replaceChildren(.pattern(UUID()), .patternNotes, [.null, .string("x")])]
        #expect(try JSONDecoder().decode([RoomOp].self, from: JSONEncoder().encode(ops)) == ops)
        #expect(RoomDiff.fieldsSince59.contains("Project.mastering") && RoomDiff.fieldsSince59.contains("AudioTrack.takeGroups"))
    }

    // MARK: Strings and commands

    static let tables61 = ["Stems", "Room", "Plugins", "Tablet", "Master"]

    static func table(_ name: String, _ language: String) throws -> [String: String] {
        let url = SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/\(language).lproj/\(name).strings")
        let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try #require(value as? [String: String], "\(name) \(language) parses")
    }

    /// Each table exists in RU and EN with the same keys and the same placeholders (%@ and %% in the same order).
    @Test func theBuild61StringTablesMatch() throws {
        let placeholder = try NSRegularExpression(pattern: "%(?:@|%)")
        func formats(_ text: String) -> [String] {
            placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
        }
        for name in Self.tables61 {
            let en = try Self.table(name, "en"), ru = try Self.table(name, "ru")
            #expect(en.count >= 40 && Set(en.keys) == Set(ru.keys), "\(name): the same keys in RU and EN")
            for (key, value) in en { #expect(value == key, "\(name): English values are their keys") }
            for (key, value) in ru { #expect(formats(key) == formats(value), "\(name): placeholders of \(key)") }
        }
    }

    /// Every literal the app reads through `StemsCopy`, `RoomCopy`, `PluginCopy`, `TabletCopy` or `MasterCopy` is in
    /// its table (the presentation audit cannot see through the helpers).
    @Test func everyKeyTheAppReadsIsInItsTable() throws {
        let root = SoundRealismCompatibilityTests.repository
        let helpers = ["StemsCopy": "Stems", "RoomCopy": "Room", "PluginCopy": "Plugins", "TabletCopy": "Tablet", "MasterCopy": "Master"]
        let pattern = try NSRegularExpression(pattern: #"\b(StemsCopy|RoomCopy|PluginCopy|TabletCopy|MasterCopy)\.(?:text|key|format)\(\s*"((?:[^"\\]|\\.)*)""#)
        var tables: [String: [String: String]] = [:]
        for name in Self.tables61 { tables[name] = try Self.table(name, "en") }
        var checked = 0
        for folder in ["App", "App/Tablet", "Features", "AudioRuntime"] {
            let directory = root.appendingPathComponent(folder)
            for file in try FileManager.default.contentsOfDirectory(atPath: directory.path) where file.hasSuffix(".swift") {
                let source = try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8)
                for match in pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    let helper = (source as NSString).substring(with: match.range(at: 1)), literal = (source as NSString).substring(with: match.range(at: 2))
                    let key = try JSONDecoder().decode(String.self, from: Data("\"\(literal)\"".utf8))
                    #expect(tables[helpers[helper]!]?[key] != nil, "\(file): “\(key)” is not in \(helpers[helper]!).strings")
                    checked += 1
                }
            }
        }
        #expect(checked >= 10)
        // The 61 commands' titles live in their tables.
        for id in [CommandID.stems, .karaoke, .room] {
            let descriptor = CommandCatalog.descriptor(id)
            #expect(tables[descriptor.table ?? ""]?[descriptor.title] != nil, "the title of \(id) is in its table")
        }
    }
}
