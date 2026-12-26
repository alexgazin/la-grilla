import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Full → core → fallback, availability from the packs, the receipt's tiers, the kernel
/// expression from the catalog, the catalog release and MIDI program changes.
struct InstrumentResolverTests {
    static func installed(_ packs: [String: Int], streaming: Bool = true) -> InstrumentAvailability {
        InstrumentAvailability(states: packs.mapValues { PackState.installed(version: $0) }, streaming: streaming)
    }

    @Test func oneIdResolvesFullThenCoreThenFallback() throws {
        try InstrumentFixtures.with {
            let full = Self.installed(["P07": 3])
            #expect(InstrumentResolver.resolve("strings-ensemble", availability: full) == InstrumentResolution(id: "strings-ensemble", tier: .full, packID: "P07", packVersion: 3))
            #expect(InstrumentResolver.resolve("strings-ensemble", availability: Self.installed(["P07": 3], streaming: false))?.tier == .core, "No stream engine: core")
            #expect(InstrumentResolver.resolve("strings-ensemble", availability: .coreOnly)?.tier == .core)
            #expect(InstrumentResolver.resolve("strings-ensemble", availability: full, memory: InstrumentMemory(budgetBytes: 1_000_000))?.tier == .core, "Memory guard")
            #expect(InstrumentResolver.resolve("didgeridoo", availability: .coreOnly)?.tier == .fallback, "Pack only, not installed")
            #expect(InstrumentResolver.resolve("didgeridoo", availability: Self.installed(["P11": 5]))?.tier == .full, "Its first pack in tune (`tablesSince`)")
            #expect(InstrumentResolver.resolve("piano-v2", availability: Self.installed(["P02": 1]))?.tier == .full, "The 58 piano plays its full pack when installed")
            #expect(InstrumentResolver.resolve("piano-v2", availability: .coreOnly)?.tier == .core, "…and its 58 core otherwise")
            #expect(InstrumentResolver.resolve("nylon-v9", availability: full) == nil && InstrumentResolver.resolve(nil, availability: full) == nil)
        }
    }

    @Test func availabilityComesFromThePackStates() {
        let states: [String: PackState] = ["P01": .installed(version: 2), "P02": .updateAvailable(installed: 1, latest: 2), "P03": .damaged,
                                           "P04": .downloading(fraction: 0.3), "P05": .removing, "P06": .failed(.network, retryable: true)]
        let availability = InstrumentAvailability(states: states, downloadBytes: ["P04": 77], streaming: true)
        #expect(availability.installedPacks == ["P01": 2, "P02": 1], "Damaged, removing and failed packs play their core")
        #expect(availability.state(of: "P04") == .downloading(fraction: 0.3) && availability.downloadBytes["P04"] == 77 && availability.streaming)
        #expect(InstrumentAvailability.coreOnly.packStates.isEmpty && InstrumentAvailability.coreOnly.installedPacks.isEmpty)
    }

    /// Through `any InstrumentAvailabilitySource` the source's own answer wins over the extension's
    /// default: `PackManager` keeps the installed version of a pack playing while its update downloads.
    @MainActor @Test func aSourcesOwnAvailabilityWinsThroughTheProtocol() {
        let updating = UpdatingPackSource()
        let source: any InstrumentAvailabilitySource = updating
        #expect(source.instrumentAvailability.installedPacks == ["P07": 3], "The old version keeps playing")
        #expect(InstrumentAvailability(states: updating.packStates, streaming: true).installedPacks.isEmpty,
                "The default alone would drop the pack mid-update")
    }

    @Test func theResidentHeadsFollowTheZoneTable() {
        let mono = InstrumentFixtures.pack("P01", install: 900_000_000, zones: 352)
        // 352 zones × 0.2 s × 48 kHz × 2 bytes × 1.125.
        #expect(InstrumentResolver.fullResidentBytes(mono) == 7_603_200)
        var stereo = mono; stereo.stereo = true
        #expect(InstrumentResolver.fullResidentBytes(stereo) == 15_206_400)
        #expect(InstrumentResolver.fullResidentBytes(InstrumentFixtures.pack("P02", install: 900_000_000)) == 36_000_000, "No zone count: 4 %")
        #expect(InstrumentResolver.fullResidentBytes(InstrumentFixtures.pack("P03", install: 1_000, zones: 1)) == 2_000_000, "At least 2 MB")
    }

    @Test func theReceiptRecordsWhatTheLibraryPlayed() throws {
        var project = Project.demo()
        project.tracks[0].studioSound = "piano-v2"
        project.tracks[2].studioSound = "steel-guitar"
        var library = SampleLibrary()
        #expect(library.tiers(for: project) == [project.tracks[0].id: .fallback, project.tracks[2].id: .fallback], "Not loaded: a stand-in, never hidden")
        let bank = try #require(try PreparedStudioBank.make(id: "piano-v2", pcm: Golden58.piano()))
        #expect(bank.tier == .core && bank.kitPads == nil)
        library.insertStudio(bank)
        #expect(library.tiers(for: project) == [project.tracks[0].id: .core, project.tracks[2].id: .fallback])
        let receipt = RenderReceipt(url: URL(fileURLWithPath: "/tmp/x.wav"), sampleRate: 48_000, bitDepth: 24, frames: 1, peak: 0, clipped: false)
            .with(tiers: library.tiers(for: project))
        #expect(receipt.tiers[project.tracks[0].id] == .core)
        // A pack's streamed bank is adopted with its tier (group A builds it, group D adopts it).
        let raw = try #require(SoundKernel.sampleBankV2(rate: 32_000, zones: Golden58.piano().kernelTable().zones, pcm: Golden58.piano().kernelTable().pcm, ringsOut: false))
        let adopted = try #require(PreparedStudioBank.adopting(raw, id: "steel-guitar", frameCount: 10, layerCount: 3, tier: .full))
        library.insertStudio(adopted)
        #expect(library.tiers(for: project)[project.tracks[2].id] == .full)
        #expect(InstrumentResolver.tiers(Project.demo(), availability: .coreOnly).isEmpty, "A classic song records nothing")
    }

    @Test func theKernelExpressionComesFromTheCatalog() throws {
        #expect(Project.demo().kernelExpression().isEmpty, "Classic: count 0")
        var song58 = Project.demo()
        song58.tracks[0].studioSound = "piano-v2"; song58.tracks[2].studioSound = "steel-guitar"
        #expect(song58.kernelExpression().isEmpty, "The 58 recordings play with no expression: bit-identical")
        try InstrumentFixtures.with {
            var project = Project.demo()
            try project.setKit("kit-brushes")
            try project.setInstrument("grand-steinway", track: 0)
            let values = project.kernelExpression()
            #expect(values.count == 3)
            #expect(values[1].chokeFadeMs == 25 && values[1].mono == 0 && values[1].vibratoCents == 0, "The recorded hat closes like a pedal")
            #expect(values[0].releaseGainDB == InstrumentExpression.releaseGainDB && values[0].vibratoCents == 0, "Release samples; a piano never wobbles")
            #expect(InstrumentExpression.isNeutral(values[2]))
            let kernel = try #require(lg_create(48_000))
            defer { lg_destroy(kernel) }
            #expect(project.applyExpression(to: kernel), "The kernel accepts the values (all inside GrillaKernel.h ranges)")
        }
        // Vibrato and legato only where the data asks, and never for an instrument that does not bend.
        let singer = InstrumentFixtures.row("solo-voice", family: "voices", roles: ["melody"], gm: 53, title: "Voice", genres: [], full: nil)
        let wobbly = InstrumentEntry(id: "solo-voice", family: .voices, roles: [.melody], gmProgram: 53, range: 48...84, articulations: [.legato],
                                     bendPolicy: .full, expression: ExpressionDefaults(releaseSeconds: 0.3, vibratoRateHz: 5.5, vibratoCents: 20,
                                                                                       vibratoDelaySeconds: 0.3, legatoSeconds: 0.05, mono: true),
                                     core: singer.core, full: nil, fallback: "flute", source: singer.source, title: "Voice", tier: .standard)
        let still = InstrumentEntry(id: "solo-bells", family: .mallets, roles: [.melody], gmProgram: 9, range: 60...96, articulations: [],
                                    bendPolicy: .none, expression: ExpressionDefaults(vibratoRateHz: 5.5, vibratoCents: 20),
                                    core: singer.core, full: nil, fallback: "flute", source: singer.source, title: "Bells", tier: .standard)
        try InstrumentCatalog.$current.withValue(InstrumentCatalog.Entries([wobbly, still])) {
            var track = Track(role: .melody); track.studioSound = "solo-voice"
            let value = InstrumentExpression.kernelValue(for: track)
            #expect(value.vibratoRateHz == 5.5 && value.vibratoCents == 20 && Double(value.vibratoDelaySeconds) == Double(Float(0.3)))
            #expect(value.mono == 1 && Double(value.legatoSeconds) == Double(Float(0.05)) && value.attackSkipSeconds == InstrumentExpression.attackSkipSeconds)
            track.studioSound = "solo-bells"
            #expect(InstrumentExpression.isNeutral(InstrumentExpression.kernelValue(for: track)))
            var drums = Track(role: .drums); drums.studioSound = "solo-voice"
            #expect(InstrumentExpression.isNeutral(InstrumentExpression.kernelValue(for: drums)), "A melodic id on drums stays neutral")
        }
    }

    @Test func theReleaseComesFromTheCatalogAndTheNameRuleStaysForTheRest() throws {
        var piano = Track(role: .harmony); piano.studioSound = "piano-v2"
        var steel = Track(role: .harmony); steel.studioSound = "steel-guitar"
        #expect(TrackFeel.release(for: piano) == TrackFeel.pianoRelease && TrackFeel.release(for: steel) == TrackFeel.guitarRelease)
        var unknown = Track(role: .bass); unknown.studioSound = "mystery-guitar"
        #expect(TrackFeel.release(for: unknown) == TrackFeel.guitarRelease, "Unknown ids keep the name rule")
        try InstrumentFixtures.with {
            var bass = Track(role: .bass); bass.studioSound = "bass-finger"
            #expect(TrackFeel.release(for: bass) == Float(0.12), "The catalog's 0.12 s, not the generic 0.15 s")
            var glasses = Track(role: .harmony); glasses.studioSound = "tex-wine-glasses"
            #expect(TrackFeel.release(for: glasses) == Float(0.8))
        }
        // The 808 is found by its sample's name, its glide or (59) a catalog tag.
        var eightOhEight = Track(role: .melody)
        #expect(!BackingFeel.is808(eightOhEight))
        eightOhEight.glide = 0.07
        #expect(BackingFeel.is808(eightOhEight))
        let sub = InstrumentFixtures.row("sub-808", family: "bass", roles: ["bass"], gm: 38, title: "Sub", tags: ["808", "sub"], genres: ["trap"], full: nil)
        InstrumentCatalog.$current.withValue(InstrumentCatalog.Entries([sub])) {
            var tagged = Track(role: .melody); tagged.studioSound = "sub-808"
            #expect(BackingFeel.is808(tagged))
        }
    }

    @Test func midiProgramChangesOnlyForCatalogTracks() throws {
        #expect(MIDIProgramExport.events(Project.demo(), notes: Compiler.notes(Project.demo()), range: 0..<Project.demo().length).isEmpty)
        try InstrumentFixtures.with {
            var project = Project.demo()
            try project.addMelody(name: "Lead")
            try project.setInstrument("strings-ensemble", track: 0)
            try project.setInstrument("trumpet", track: 3)
            try project.setKit("kit-brushes")
            let notes = Compiler.notes(project)
            let events = MIDIProgramExport.events(project, notes: notes, range: 0..<project.length)
            #expect(events == [MIDIExtraEvent(tick: 0, track: 0, priority: 0, status: 0xC0, data: [48]),
                               MIDIExtraEvent(tick: 0, track: 1, priority: 0, status: 0xC0, data: [40]),
                               MIDIExtraEvent(tick: 0, track: 3, priority: 0, status: 0xC0, data: [56])])
            #expect(MIDIProgramExport.channel(of: 3, in: project) == 2 && MIDIProgramExport.channel(of: 1, in: project) == 9)
            let plain = try MIDIExporter.sequence(project, notes: notes, duration: project.length,
                                                 markers: project.sections.map { MIDIMarker(tick: $0.start, text: $0.name) })
            let exported = try MIDIExporter.data(project)
            #expect(exported.count == plain.count + 9, "Three program changes of three bytes")
            #expect(exported.range(of: Data([0xC0, 48])) != nil && exported.range(of: Data([0xC9, 40])) != nil && exported.range(of: Data([0xC2, 56])) != nil)
        }
        var legacy = Project.demo(); legacy.tracks[2].studioSound = "steel-guitar"
        let events = MIDIProgramExport.events(legacy, notes: Compiler.notes(legacy), range: 0..<legacy.length)
        #expect(events.map(\.data) == [[25]] && events.first?.track == 2, "The 58 guitar opens as a steel guitar in a DAW")
    }
}

/// A pack whose update is downloading, answered the way `PackManager` answers it.
@MainActor private final class UpdatingPackSource: InstrumentAvailabilitySource {
    let packStates: [String: PackState] = ["P07": .downloading(fraction: 0.4)]
    let packDownloadBytes: [String: Int64] = ["P07": 1_000]
    let streamsFromDisk = true
    var instrumentAvailability: InstrumentAvailability {
        var availability = InstrumentAvailability(states: packStates, downloadBytes: packDownloadBytes, streaming: streamsFromDisk)
        availability.installedPacks["P07"] = 3
        return availability
    }
}
