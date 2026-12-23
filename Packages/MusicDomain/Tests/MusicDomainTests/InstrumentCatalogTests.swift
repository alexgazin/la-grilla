import Testing
import Foundation
@testable import MusicDomain

/// 59 · The instrument catalog: the 58 entries frozen, B's table mapped, RU/EN search, the genre
/// table, repairs for Claude and typed edits, credits, and the song's genre.
struct InstrumentCatalogTests {
    @Test func theBuild58EntriesStayAsTheyWereAndTakeTheirFullPack() throws {
        let merged = InstrumentFixtures.entries
        let piano = try #require(merged.first { $0.id == "piano-v2" })
        let legacy = try #require(InstrumentCatalog.legacy.first { $0.id == "piano-v2" })
        // The core (LGS2 in FactoryInstruments, flags 0) and every frozen fact stay the 58 ones.
        #expect(piano.core == legacy.core && piano.expression == legacy.expression && piano.title == legacy.title && piano.tags == legacy.tags)
        #expect(piano.fallback == "piano" && piano.bendPolicy == .none && piano.gmProgram == 0)
        #expect(piano.full?.packID == "P02", "B lists the 58 piano as a pack-only full version")
        #expect(merged.filter { $0.id == "piano-v2" }.count == 1 && merged.first?.id == "piano-v2" && merged[1].id == "steel-guitar")
        #expect(Set(merged.map(\.id)).count == merged.count)
        // The shipped catalog: the two 58 entries first, unchanged except the full version B's
        // table hands them, then B's instruments.
        #expect(Array(InstrumentCatalog.all.prefix(2).map(\.id)) == ["piano-v2", "steel-guitar"])
        #expect(zip(InstrumentCatalog.all.prefix(2), InstrumentCatalog.legacy).allSatisfy { shipped, frozen in shipped.withFull(nil) == frozen.withFull(nil) })
        #expect(InstrumentCatalog.all[0].full?.packID == "pianos-full" && InstrumentCatalog.all[1].full?.packID == "acoustic-guitars-full")
        #expect(StudioSound.pianoV2.entry?.id == "piano-v2" && StudioSound.steelGuitar.title == "Acoustic guitar" && StudioSound.pianoV2.file == "piano-v2.m4a")
    }

    @Test func generatedRowsMapEveryField() throws {
        try InstrumentFixtures.with {
            let kit = try #require(InstrumentCatalog.entry("kit-brushes"))
            #expect(kit.isKit && kit.family == .drumKit && kit.tier == .kit && kit.roles == [.drums])
            #expect(kit.expression.chokeGroups == [[2, 3]] && kit.expression.chokeFadeMs == 25)
            #expect(kit.kitPads == [0, 1, 2, 3, 5, 9, 10] && kit.padLabels?[0] == "instrument.kit.pad.0")
            #expect(kit.fits(.drums) && !kit.fits(.harmony))
            let glasses = try #require(InstrumentCatalog.entry("tex-wine-glasses"))
            #expect(glasses.family == .mallets && glasses.tags.contains("texture"), "Textures join Mallets & bells")
            let grand = try #require(InstrumentCatalog.entry("grand-steinway"))
            #expect(grand.articulations == [.sustain, .release] && grand.tier == .hero && grand.titleKey == "instrument.grand-steinway")
            #expect(grand.genres == [.pop, .jazz, .rnb, .acoustic] && grand.roles == [.harmony, .melody] && !grand.fits(.drums))
            let didgeridoo = try #require(InstrumentCatalog.entry("didgeridoo"))
            #expect(didgeridoo.isPackOnly && didgeridoo.packID == "P11")
            let odd = InstrumentEntry.generated(id: "x-1", kind: "melodic", family: "nonsense", tier: "nonsense", roles: ["harmony", "lead"], gmProgram: nil,
                                                range: 40...80, comfortable: nil, articulations: ["sustain", "growl"], bendPolicy: "wobble", releaseSeconds: 0.3,
                                                chokeGroups: nil, fallback: "piano", titleKey: "instrument.x-1", title: "X", tags: [], genres: ["jazz", "polka"],
                                                claudeVisible: false, padLabelKeys: nil, core: nil, full: nil, source: InstrumentFixtures.cc0)
            #expect(odd.family == .mallets && odd.tier == .standard && odd.roles == [.harmony] && odd.articulations == [.sustain])
            #expect(odd.bendPolicy == .full && odd.genres == [.jazz] && !odd.claudeVisible && odd.expression.chokeFadeMs == nil)
        }
    }

    /// 82 · With an English interface only the tags carry Russian: the instrument's Russian name is one of them.
    @Test(arguments: [("скрипка", "violins"), ("скрипка", "violin-solo"), ("виолончель", "cello-solo"), ("труба", "trumpet"),
                      ("тромбон", "trombone"), ("туба", "tuba"), ("валторна", "french-horn"), ("кларнет", "clarinet"),
                      ("гобой", "oboe"), ("фагот", "bassoon"), ("саксофон", "sax-tenor"), ("флейта", "concert-flute")])
    func aRussianNameFindsTheInstrument(query: String, id: String) {
        #expect(InstrumentCatalog.search(query).map(\.id).contains(id))
    }

    @Test func searchFindsRussianAndEnglishWordsFamiliesAndGenres() throws {
        let grands = InstrumentCatalog.search("рояль").map(\.id)
        #expect(grands.first == "piano-v2" && grands.contains("grand-steinway"), "The shipped catalog")
        #expect(InstrumentCatalog.search("  ").isEmpty)
        InstrumentFixtures.with {
            #expect(InstrumentCatalog.search("Trumpet").first?.id == "trumpet", "A name match comes first")
            #expect(InstrumentCatalog.search("струнные").map(\.id).contains("strings-ensemble"))
            #expect(InstrumentCatalog.search("медь").map(\.id).contains("brass-section"))
            #expect(InstrumentCatalog.search("щётки").map(\.id) == ["kit-brushes"])
            let lofi = InstrumentCatalog.search("лоу-фай").map(\.id)
            #expect(lofi.contains("kit-lofi") && lofi.contains("rhodes") && !lofi.contains("trumpet"), "Genres in Russian")
            #expect(InstrumentCatalog.search("lo-fi").map(\.id).contains("upright-pizz"))
            #expect(InstrumentCatalog.search("vibrato").map(\.id).contains("violins"), "Instruments that follow vibrato")
            #expect(InstrumentCatalog.search("drums").filter(\.isKit).count == 4)
            let grand = InstrumentCatalog.search("piano").map(\.id)
            #expect(grand.first == "piano-v2" || grand.first == "grand-steinway")
            #expect(SoundIndex.matches(name: "Concert grand", id: "grand-steinway", query: "steinway"), "SoundIndex knows catalog ids")
            #expect(SoundIndex.matches(name: "Pocket", id: "piano", query: "фортепиано"), "Built-in tags stay")
        }
    }

    @Test func theGenreTableUsesOnlyInstrumentsTheCatalogHas() throws {
        let shipped = InstrumentCatalog.defaults(for: .jazz)
        #expect([shipped.chords, shipped.bass, shipped.lead, shipped.kit].compactMap { $0 }.allSatisfy { InstrumentCatalog.entry($0) != nil },
                "Only ids the shipped catalog has")
        InstrumentFixtures.with {
            let jazz = InstrumentCatalog.defaults(for: .jazz)
            #expect(jazz.kit == "kit-brushes" && jazz.bass == "upright-pizz" && jazz.lead == "sax-tenor" && jazz.chords == nil)
            #expect(InstrumentCatalog.defaults(for: .rock) == GenreInstruments(kit: "kit-rock"), "Ids the fixture lacks stay nil")
            #expect(InstrumentCatalog.defaults(for: .lofi) == GenreInstruments(chords: "rhodes", bass: "upright-pizz", kit: "kit-lofi"))
            for genre in [BeatPreset.Genre.trap, .techno, .house, .drill, .chiptune] {
                #expect(InstrumentCatalog.defaults(for: genre) == GenreInstruments(), "\(genre): electronic styles keep their machines")
            }
            for genre in BeatPreset.Genre.allCases {
                let picks = InstrumentCatalog.defaults(for: genre)
                #expect(picks.kit.map { InstrumentCatalog.entry($0)?.isKit == true } ?? true)
                #expect([picks.chords, picks.bass, picks.lead].compactMap { $0 }.allSatisfy { InstrumentCatalog.entry($0)?.isKit == false })
            }
        }
    }

    @Test func forThisGenreSuggestsWhatTheTrackCanPlay() throws {
        InstrumentFixtures.with {
            let drums = InstrumentCatalog.suggestions(for: .lofi, role: .drums)
            #expect(drums.map(\.id) == ["kit-brushes", "kit-lofi"])
            let chords = InstrumentCatalog.suggestions(for: .pop, role: .harmony)
            #expect(chords.prefix(2).map(\.id) == ["piano-v2", "grand-steinway"], "Hero first, then catalog order")
            #expect(chords.allSatisfy { $0.genres.contains(.pop) && !$0.isKit } && chords.count <= 6)
            let noGenre = InstrumentCatalog.suggestions(for: nil, role: .bass, limit: 10)
            #expect(noGenre.map(\.id).contains("bass-finger") && noGenre.allSatisfy { $0.roles.contains(.bass) }, "Good for “Bass”")
            let sorted = InstrumentCatalog.current.sorted(for: .jazz, InstrumentCatalog.family(.woodwinds) + InstrumentCatalog.family(.brass))
            #expect(sorted.prefix(2).map(\.id) == ["sax-tenor", "concert-flute"])
        }
    }

    @Test func repairsNameTheClosestInstrumentTheTrackCanPlay() throws {
        try InstrumentFixtures.with {
            let strings = try #require(InstrumentCatalog.entry("strings-ensemble"))
            #expect(InstrumentCatalog.repair("strings-ensemble") == InstrumentRepair(entry: strings, asked: "strings-ensemble", repaired: false))
            #expect(InstrumentCatalog.repair(" Strings Ensemble ")?.repaired == false, "Only case and spacing differ")
            #expect(InstrumentCatalog.repair("celesta")?.entry.id == "glockenspiel" && InstrumentCatalog.repair("celesta")?.repaired == true)
            #expect(InstrumentCatalog.repair("strings-section")?.entry.id == "strings-ensemble")
            #expect(InstrumentCatalog.repair("brush-kit", role: .drums)?.entry.id == "kit-brushes")
            #expect(InstrumentCatalog.repair("jazz drums", role: .drums)?.entry.id == "kit-brushes")
            #expect(InstrumentCatalog.repair("kit-brushes", role: .harmony) == nil || InstrumentCatalog.repair("kit-brushes", role: .harmony)?.entry.isKit == false)
            #expect(InstrumentCatalog.repair("trumpet", role: .drums) == nil, "A kit only on drums, an instrument never")
            #expect(InstrumentCatalog.repair("theremin") == nil && InstrumentCatalog.repair("") == nil)
            #expect(InstrumentCatalog.repair("muted horn")?.entry.family == .brass)
        }
    }

    /// The licences are the samples' own (65: no licence is claimed for the music people make with them).
    @Test func onlyTheCCBYRecordingsNeedACredit() throws {
        // 65: the Accurate-Salamander grand (CC BY 3.0) joins the Rhodes; every other shipped recording is CC0 or public domain.
        let lines = InstrumentCatalog.acknowledgements
        // 84: GuitarSet joins the Groove MIDI Dataset on the screen; both are played notes, no recordings of an instrument.
        #expect(Set(lines) == Set(SoundSources.attributions.filter { !["groove-midi", "guitarset"].contains($0.collection) }.map(\.line)), "80: with the five research data sets")
        try InstrumentFixtures.with {
            #expect(InstrumentCatalog.acknowledgements == [SourceCredit.jRhodesCredit])
            let rhodes = try #require(InstrumentCatalog.entry("rhodes"))
            #expect(rhodes.source.requiresCredit && rhodes.source.license == SourceCredit.attribution)
            #expect(InstrumentCatalog.current.all.filter { $0.id != "rhodes" }.allSatisfy { !$0.source.requiresCredit && $0.source.creditLine == nil })
            #expect(SourceCredit.jRhodesCredit.contains("jRhodes3d") && SourceCredit.jRhodesCredit.contains("https://github.com/sfzinstruments/jlearman.jRhodes3d"))
            let uncredited = SourceCredit(collection: "a-collection", url: "https://example.org", version: "1", license: "CC-BY-4.0")
            #expect(uncredited.creditLine == "a-collection, https://example.org (CC-BY-4.0)")
            #expect(InstrumentCatalog.current.instrument(gmProgram: 0)?.id == "piano-v2" && InstrumentCatalog.current.instrument(gmProgram: 127) == nil)
        }
    }

    @Test func claudeSeesEveryInstrumentByIdInTheCachedPrimer() throws {
        #expect(InstrumentCatalog.shipped.claudeLine.hasPrefix("piano-v2 (Studio piano, keys); steel-guitar (Acoustic guitar, guitar); ")
                && InstrumentCatalog.shipped.claudeLine.contains("grand-steinway (Concert grand, keys)"))
        #expect(ClaudePrimer.text.contains("INSTRUMENTS") && ClaudePrimer.text.contains(InstrumentCatalog.shipped.claudeLine))
        #expect(ClaudePrimer.text.contains("setInstrument (value \"<track id> <instrument id>\"") && ClaudePrimer.text.contains("setKit"))
        let fixture = InstrumentFixtures.catalog.claudeLine
        #expect(fixture.contains("kit-brushes (Jazz brushes, drumKit)") && fixture.contains("strings-ensemble (String ensemble, strings)"))
    }

    // MARK: The song's genre

    static func song(drums template: String?, rhythm: String? = nil) throws -> Project {
        var project = Project.demo()
        if let template, let index = project.patterns.firstIndex(where: { $0.id == project.tracks[1].clips[0].patternID }) {
            project.patterns[index].template = template
        }
        if let rhythm { project.sections[0].backing = SectionBacking(rhythm: rhythm) }
        try project.validate()
        return project
    }

    @Test func theSongsGenreComesFromItsBeatsFirst() throws {
        let lofi = try #require(BeatPreset.presets(.lofi).first)
        let jazz = try #require(BeatPreset.library.first { $0.genre == .jazz })
        #expect(SongGenre.infer(try Self.song(drums: lofi.id)) == .lofi)
        #expect(SongGenre.infer(try Self.song(drums: nil, rhythm: jazz.id)) == .jazz, "The part's last beat")
        #expect(SongGenre.infer(try Self.song(drums: lofi.id, rhythm: jazz.id)) == .lofi, "The clips beat the part's label")
        #expect(SongGenre.infer(Project.demo()) == nil, "Nothing points to a genre: “Choose a genre…”")
        // The heavier genre wins; a tie goes to the first.
        #expect(SongGenre.heaviest([(.house, barTicks), (.lofi, 4 * barTicks)]) == .lofi)
        #expect(SongGenre.heaviest([(.house, barTicks), (.lofi, barTicks)]) == .house)
        #expect(SongGenre.heaviest([]) == nil)
    }

    @Test func withoutBeatsTheGenreComesFromKitsStyleOrName() throws {
        var kit = Project.demo()
        let pads = try PaletteEngine.kit(.lofi)
        kit.tracks[1].padSamples = Dictionary(uniqueKeysWithValues: pads.map { ($0.pad, $0.asset) })
        #expect(SongGenre.infer(kit) == .lofi, "The factory kit the pads came from")
        var style = Project.demo()
        style.sections[0].backing = SectionBacking(texture: .broken, bass: .walking)
        #expect(SongGenre.infer(style) == .jazz, "Broken chords over a walking bass: only jazz plays that")
        style.sections[0].backing = SectionBacking(texture: .pad, bass: .held)
        #expect(SongGenre.infer(style) == nil, "A pair four genres share says nothing")
        var named = Project.demo(); named.name = "Lo-fi night"
        #expect(SongGenre.infer(named) == .lofi)
        try InstrumentFixtures.with {
            var recorded = Project.demo()
            try recorded.setKit("kit-brushes")
            #expect(SongGenre.infer(recorded) == .jazz, "The recorded kit's first genre")
        }
    }
}
