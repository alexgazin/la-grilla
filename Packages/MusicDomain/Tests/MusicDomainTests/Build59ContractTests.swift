import Testing
import Foundation
import AudioDSP
import VoiceCorpus
@testable import MusicDomain

/// 59 · The step-0 contract: new fields are absent for classic songs and validated when present,
/// the catalog keeps the 58 ids, the resolver and pack-source rules, and the kernel entry points
/// every group builds on (step 0's no-op stubs, now groups A, S and E's real ones: a classic call
/// still changes nothing).
struct Build59ContractTests {
    static let keys59 = ["\"expression\"", "\"studioKitOwnPads\"", "\"instruments\""]

    @Test func classicSongsSaveWithoutBuild59Keys() throws {
        for project in [Project.demo(), try GoldenSongs.handpan(), try Golden58.melodyDemo()] {
            let json = String(decoding: try JSONEncoder().encode(project), as: UTF8.self)
            #expect(Self.keys59.allSatisfy { !json.contains($0) }, "A song without 59 fields has no 59 keys")
            let reopened = try PortableProject.decode(try PortableProject.data(project), asCopy: false)
            #expect(reopened == project && reopened.schemaVersion == 15)
        }
    }

    @Test func noteExpressionRoundTripsAndIsValidated() throws {
        var project = try Golden58.melodyDemo()
        let melody = project.tracks.count - 1
        let pattern = try #require(project.patterns.firstIndex { $0.id == project.tracks[melody].clips[0].patternID })
        project.patterns[pattern].notes?[0].expression = NoteExpression(bend: [BendPoint(tick: 0, cents: -80), BendPoint(tick: 120, cents: 0)],
                                                                         vibrato: Vibrato(rateHz: 5.5, depthCents: 40, delayTicks: 240))
        try project.validate()
        let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(decoded == project)
        // The compiled note carries it (live playback, export and MIDI see the same expression).
        let compiled = Compiler.notes(project).filter { $0.track == melody }
        #expect(compiled.contains { $0.expression?.vibrato?.rateHz == 5.5 })
        #expect(Compiler.notes(try Golden58.melodyDemo()).allSatisfy { $0.expression == nil })
        let bad: [NoteExpression] = [
            NoteExpression(bend: [BendPoint(tick: 10, cents: 0), BendPoint(tick: 10, cents: 5)]),
            NoteExpression(bend: [BendPoint(tick: 0, cents: 2_401)]),
            NoteExpression(bend: (0..<17).map { BendPoint(tick: $0, cents: 0) }),
            NoteExpression(vibrato: Vibrato(rateHz: 12, depthCents: 40)),
            NoteExpression(vibrato: Vibrato(rateHz: 5, depthCents: 300)),
            NoteExpression(vibrato: Vibrato(rateHz: 5, depthCents: 30, delayTicks: -1)),
        ]
        for expression in bad {
            project.patterns[pattern].notes?[0].expression = expression
            #expect(throws: MusicError.self) { try project.validate() }
        }
    }

    @Test func kitOwnPadsBelongToTheDrumTrack() throws {
        var project = Project.demo()
        project.tracks[1].studioKitOwnPads = [0, 3]
        try project.validate()
        for bad in [[0, 0], [16], [-1]] {
            project.tracks[1].studioKitOwnPads = bad
            #expect(throws: MusicError.self) { try project.validate() }
        }
        project.tracks[1].studioKitOwnPads = nil
        project.tracks[0].studioKitOwnPads = [1]
        #expect(throws: MusicError.self) { try project.validate() }
    }

    @Test func theCatalogKeepsTheBuild58Ids() throws {
        let piano = try #require(InstrumentCatalog.entry("piano-v2"))
        let steel = try #require(InstrumentCatalog.entry("steel-guitar"))
        #expect(Float(piano.expression.releaseSeconds) == TrackFeel.pianoRelease && Float(steel.expression.releaseSeconds) == TrackFeel.guitarRelease)
        #expect(piano.fallback == StudioSound.pianoV2.fallbackInstrument && steel.fallback == StudioSound.steelGuitar.fallbackInstrument)
        #expect(piano.core?.format == "LGS2" && piano.core?.folder == "FactoryInstruments" && piano.titleKey == "instrument.piano-v2")
        #expect(InstrumentCatalog.entry(nil) == nil && InstrumentCatalog.entry("nylon-v3") == nil)
        #expect(Set(InstrumentCatalog.all.map(\.id)).count == InstrumentCatalog.all.count)
        // 65: the owner also allows CC BY 3.0 (Accurate-Salamander, credited) and the Unlicense (jSteelDrum, counted as CC0).
        #expect(InstrumentCatalog.all.allSatisfy { StudioSoundID.isValid($0.id) && ["CC0-1.0", "CC-BY-4.0", "CC-BY-3.0", "Unlicense"].contains($0.source.license) })
        #expect(InstrumentCatalog.search("рояль").map(\.id).first == "piano-v2")
        #expect(InstrumentFamily.drumKit.artwork == "family-drum-kit" && InstrumentFamily.brass.titleKey == "family.brass")
        // The 58 manifest still agrees with the catalog's copy of its file facts.
        let manifest = try StudioSoundManifest.catalog(from: Data(contentsOf: SoundRealismCompatibilityTests.repository
            .appendingPathComponent("Resources/FactoryInstruments/manifest.json")))
        for entry in [piano, steel] {
            let shipped = try #require(manifest[entry.id]), core = try #require(entry.core)
            #expect(shipped.sha256 == core.sha256 && Int64(shipped.bytes) == core.bytes && Int64(shipped.frames * 2) == core.ramBytes)
        }
    }

    /// Settings › About shows the voice chords engine's notice (Apache 2.0 with nnAudio's MIT) from
    /// the app bundle: the bundled copy is group E's text, byte for byte.
    @Test func theBasicPitchNoticeShipsInTheApp() throws {
        let root = SoundRealismCompatibilityTests.repository
        let source = try Data(contentsOf: root.appendingPathComponent("scripts/voice/BASIC_PITCH_NOTICE.txt"))
        let bundled = try Data(contentsOf: root.appendingPathComponent("Resources/Acknowledgements/BasicPitch-NOTICE.txt"))
        #expect(bundled == source, "Copy scripts/voice/BASIC_PITCH_NOTICE.txt to Resources/Acknowledgements/BasicPitch-NOTICE.txt")
        let text = String(decoding: bundled, as: UTF8.self)
        #expect(text.contains("\nBasic Pitch\n") && text.contains("Apache License") && text.contains("nnAudio — MIT License"))
    }

    @Test func theResolverPrefersFullThenCoreThenFallback() throws {
        #expect(InstrumentResolver.resolve("piano-v2", availability: .coreOnly)?.tier == .core)
        #expect(InstrumentResolver.resolve("unknown-id", availability: .coreOnly) == nil)
        #expect(InstrumentResolver.resolve(nil, availability: .coreOnly) == nil)
        var project = Project.demo()
        project.tracks[0].studioSound = "piano-v2"
        #expect(InstrumentResolver.tiers(project, availability: .coreOnly) == [project.tracks[0].id: .core])
        #expect(InstrumentMemory.budget(physicalMemory: 4_000_000_000) == 160_000_000)
        #expect(InstrumentMemory.budget(physicalMemory: 6_000_000_000) == 256_000_000)
        #expect(InstrumentMemory.budget(physicalMemory: 8_000_000_000) == 384_000_000)
        #expect(!InstrumentMemory(budgetBytes: 100, usedBytes: 90).allows(20))
        #expect(!InstrumentMemory(budgetBytes: .max, availableBytes: 400_000_000).allows(60_000_000))
    }

    @Test func thePackSourceIsOurServerAndUITestsNeverUseTheNetwork() {
        let server = PackSourceChoice.defaultBaseURL
        #expect(server == "https://packs-production-6306167c.up.railway.app/v1/")
        #expect(PackSourceChoice.parse(arguments: []) == .url(server))
        #expect(PackSourceChoice.parse(arguments: [], baseURL: "$(GRILLA_PACK_BASE_URL)") == .url(server), "An unexpanded setting falls back")
        #expect(PackSourceChoice.parse(arguments: [], baseURL: "https://example.org/packs") == .url("https://example.org/packs/"))
        #expect(PackSourceChoice.parse(arguments: [], assetPacks: true) == .apple)
        #expect(PackSourceChoice.parse(arguments: ["--pack-source=apple"]) == .url(server), "Apple needs GRILLA_ASSET_PACKS")
        #expect(PackSourceChoice.parse(arguments: ["--uitesting"]) == PackSourceChoice.none)
        #expect(PackSourceChoice.parse(arguments: ["--uitesting", "--pack-source=local:/tmp/packs"]) == .local("/tmp/packs"))
        #expect(PackSourceChoice.parse(arguments: ["--uitesting", "--pack-source", "fixture-pause"]) == .fixture(pausable: true))
        #expect(PackSourceChoice.parse(arguments: ["--uitesting", "--pack-source=url:https://example.org/"]) == PackSourceChoice.none)
        #expect(PackSourceChoice.parse(arguments: ["--uitesting", "--pack-source=apple"], assetPacks: true) == PackSourceChoice.none)
        #expect(PackFixtureScript.parse(arguments: ["--pack-fixture=low-storage"]) == .lowStorage)
        let tests = Build59Launch(arguments: ["--uitesting"]), opted = Build59Launch(arguments: ["--uitesting", "--sound-defaults=59"])
        #expect(!tests.genreInstruments && opted.genreInstruments && Build59Launch(arguments: []).genreInstruments)
        #expect(SoundPack(id: "keys-full", version: 1, instruments: [], downloadBytes: 1, installBytes: 2, manifestSha256: "", minAppBuild: 59).titleKey == "pack.keys-full")
        var machine = PackMachine()
        let pack = SoundPack(id: "keys-full", version: 1, instruments: ["piano-v2"], downloadBytes: 1, installBytes: 2, manifestSha256: "", minAppBuild: 59)
        let effects = machine.send(.download, to: pack, context: PackContext(freeBytes: 0))
        #expect(machine.state(of: "keys-full") == .needsStorage(bytes: pack.requiredFreeBytes) && effects.isEmpty, "No room: the pack waits for space (group P)")
    }

    /// What's New of the final build (61): Claude first, then stems, karaoke and practice, the room, mastering and
    /// Whole song; the 60/61 rows read their feature tables.
    @Test func whatsNewListsTheFinalBuildsHighlights() {
        #expect(WhatsNew.items.count == 6 && WhatsNew.items[0].command == .aiComposer && WhatsNew.items[0].table == nil)
        #expect(WhatsNew.items.map(\.command) == [.aiComposer, .stems, .karaoke, .room, .master, nil])
        #expect(WhatsNew.items.dropFirst().allSatisfy { $0.table != nil })
    }

    @Test func soundDefaultsRememberRecordedInstrumentsByGenre() throws {
        let suite = "grilla.sound-defaults-59.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(SoundDefaults.load(from: defaults).instruments)
        SoundDefaults(instruments: false).save(to: defaults)
        #expect(!SoundDefaults.load(from: defaults).instruments)
    }

    @Test func plansWithAndWithoutInstrumentsRead() throws {
        let old = #"{"title":"T","tempo":90,"key":{"root":"C","mode":"major"},"sections":[],"explanation":"x"}"#
        #expect(try JSONDecoder().decode(BackingPlan.self, from: Data(old.utf8)).instruments == nil)
        let new = old.replacingOccurrences(of: #""explanation":"x""#, with: #""explanation":"x","instruments":{"chords":"strings-section","drums":"brush-kit"}"#)
        let plan = try JSONDecoder().decode(BackingPlan.self, from: Data(new.utf8))
        #expect(plan.instruments == BackingPlan.Instruments(chords: "strings-section", drums: "brush-kit"))
    }

    @Test func takesUpTo120SecondsValidate() throws {
        func record(_ seconds: Double) -> AudioAssetRecord {
            AudioAssetRecord(sha256: String(repeating: "a", count: 64), byteCount: 1_000, sampleRate: 48_000, duration: seconds)
        }
        try record(118).validate()
        try record(120.25).validate()
        #expect(throws: MusicError.self) { try record(121).validate() }
    }

    @Test func classicMIDIFilesGetNoExtras() throws {
        for project in [Project.demo(), try GoldenSongs.handpan()] {
            let notes = Compiler.notes(project)
            #expect(MIDIExtras.events(project, notes: notes, range: 0..<project.length).isEmpty)
            #expect(MIDIExtras.noteChannels(project, notes: notes).isEmpty)
            #expect(try MIDIExporter.data(project) == MIDIExporter.sequence(project, notes: notes, duration: project.length,
                                                                            markers: project.sections.map { MIDIMarker(tick: $0.start, text: $0.name) }))
        }
        let project = Project.demo()
        let notes = Compiler.notes(project)
        let program = MIDIExtraEvent(tick: 0, track: 0, priority: 0, status: 0xC0, data: [25])
        let data = try MIDIExporter.sequence(project, notes: notes, duration: project.length, extras: [program])
        #expect(data.count == (try MIDIExporter.sequence(project, notes: notes, duration: project.length)).count + 3)
        #expect(throws: MusicError.self) { try MIDIExporter.sequence(project, notes: notes, duration: project.length, extras: [MIDIExtraEvent(tick: 0, track: 0, status: 0xC3, data: [1])]) }
    }

    @Test func theRoutesTokenFollowsTheLoadedStudioBanks() throws {
        var project = Project.demo()
        project.tracks[0].studioSound = "piano-v2"
        var library = SampleLibrary()
        let empty = library.routesToken(for: project)
        #expect(empty == SampleLibrary().routesToken(for: project))
        let bank = try #require(try PreparedStudioBank.make(id: "piano-v2", pcm: Golden58.piano()))
        library.insertStudio(bank)
        #expect(library.routesToken(for: project) != empty, "A bank that finishes loading changes the token")
        project.tracks[0].studioSound = nil
        #expect(library.routesToken(for: project) == empty, "A classic track ignores studio banks")
    }

    @Test func theKernelEntryPointsAreLiveAndClassicCallsChangeNothing() throws {
        var pcm: UnsafeMutablePointer<Int16>? = UnsafeMutablePointer(bitPattern: 1)
        var zone = LGSampleZone3()
        zone.pitch = 60; zone.velocityTop = 127; zone.frames = 1_024; zone.residentFrames = 1_024
        // Group A landed: LGS3 banks are allocated in place and sealed (InstrumentKernelTests).
        let v3 = try #require(lg_sample_alloc_v3(32_000, &zone, 1, 1_024, 0, &pcm))
        #expect(pcm != nil && lg_sample_seal(v3) == 1)
        lg_sample_release(v3)
        #expect(lg_sample_seal(nil) == 0 && lg_sample_bytes(nil) == 0)
        let bank = try #require(try PreparedStudioBank.make(id: "piano-v2", pcm: Golden58.piano()))
        #expect(lg_sample_bytes(bank.pointer) >= Int64(bank.frameCount * 2))
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        #expect(lg_track_expression(kernel, nil, 0) == 1 && lg_track_expression(kernel, nil, 9) == 0)
        #expect(Project.demo().applyExpression(to: kernel) && Project.demo().applyNoteCurves(to: kernel, notes: [], revision: 3))
        #expect(lg_note_curves(kernel, nil, 0, nil, 0, 1) == 1 && lg_note_curves(kernel, nil, 4_097, nil, 0, 1) == 0)
        var stats = LGStreamStats(underruns: 9, requests: 9, bytesRead: 9, active: 9, peak: 9, worstMarginMs: 9)
        #expect(lg_stream_stats(kernel, &stats) == 1 && stats.underruns == 0 && stats.active == 0)
        #expect(lg_stream_config(kernel, 48, 32_768, 8_192) == 1 && lg_stream_start(kernel, 0) == 1 && lg_stream_open("/nonexistent") == nil)
        var info = LGPackInfo()
        #expect(lg_pack_check("/nonexistent", &info) == 0 && lg_pack_load("/nonexistent", 0) == nil)
        #expect(lg_pack_write_begin("/nonexistent-folder/pack.lgs3", 48_000, 2, 1, 200, 0) == nil)
        // 59 · group E landed: the voice analyzer, the live follower and the corpus exist
        // (behaviour is tested in Tests/voice_*_test.cpp).
        let voice = lg_voice_create(48_000, Int32(LG_VOICE_MELODY), 120), follower = lg_voice_follow_create(48_000)
        #expect(voice != nil && follower != nil)
        lg_voice_destroy(voice)
        lg_voice_follow_destroy(follower)
        #expect(lg_corpus_version() >= 1)
    }
}
