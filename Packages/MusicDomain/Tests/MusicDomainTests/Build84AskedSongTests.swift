import Foundation
import Testing
@testable import MusicDomain

/// 84 · What `Build84WordsTests` reads, in whole songs: the composer without Claude (`offline`), the same form with an answer that picked
/// something else, the Track Builder and the Whole song.
@Suite struct Build84AskedSongTests {
    /// An answer that fills every role with the usual sounds, whatever the words say.
    static let usual = BackingPlan.Instruments(chords: "piano-v2", bass: "bass-finger", melody: "sax-alto", drums: "kit-studio")

    static func asked(_ words: String, _ variation: Int = 0, answer: BackingPlan.Instruments? = nil) throws -> ClaudeBacking.Result {
        try Build84BandTests.song(words, variation, offline: answer == nil, picks: answer)
    }
    /// The recordings heard, without the drums.
    static func sounds(_ project: Project) -> Set<String> {
        Set(Build84BandTests.heard(project).filter { $0.role != .drums && !$0.mute }.map { $0.studioSound ?? ($0.synth == nil ? "-" : "synth") })
    }
    static func kits(_ project: Project) -> Set<String> { Set(Build84BandTests.heard(project).filter { $0.role == .drums }.compactMap(\.studioSound)) }
    /// The parts (by number) with at least one hit.
    static func partsWithDrums(_ project: Project) -> [Int] {
        let drums = Set(project.tracks.indices.filter { project.tracks[$0].role == .drums }), hits = Compiler.notes(project).filter { drums.contains($0.track) }
        return project.sections.indices.filter { index in hits.contains { $0.tick >= project.sections[index].start && $0.tick < project.sections[index].start + project.sections[index].length } }
    }
    static func chords(_ project: Project, _ part: Int) -> [String] { BackingEditor.chordSlots(project, sectionID: project.sections[part].id).map(\.chord.symbol) }
    static func letters(_ project: Project) -> [String] { project.sections.map { StyleForms.letter($0.name) } }

    // MARK: The chords written out

    @Test(arguments: ["подложка под хэндпан, 75 BPM, C–D–Bm–Em", "Подложка под хэндпан (75 BPM, 4/4, аккорды C4-E4-G4 / D4-F#4-A4 / B3-D4-F#4 / E4-G4-B4)", "piano backing, 75 BPM, 4/4, C D Bm Em"])
    func thePlayedChordsAreTheWrittenOnes(_ words: String) throws {
        for project in [try Self.asked(words).project, try Self.asked(words, 3).project, try Self.asked(words, answer: Self.usual).project] {
            #expect(project.bpm == 75 && project.keyRoot == 4 && project.minor, "75 BPM in E minor, the key these chords spell")
            for part in project.sections.indices {
                let played = Self.chords(project, part)
                #expect(!played.isEmpty && played.enumerated().allSatisfy { $0.element == ["C", "D", "Bm", "Em"][$0.offset % 4] }, "\(project.sections[part].name): \(played)")
            }
        }
    }

    @Test func everyPartGetsItsOwnChords() throws {
        let project = try Self.asked("verse: Am F C G, chorus: F G Am Am, slow rock").project, letters = Self.letters(project)
        for part in letters.indices {
            let played = Self.chords(project, part)
            if letters[part] == "v" { #expect(Array(played.prefix(4)) == ["Am", "F", "C", "G"], "\(played)") }
            // Two bars of A minor are written as one chord.
            if letters[part] == "c" { #expect(Array(played.prefix(3)) == ["F", "G", "Am"], "\(played)") }
        }
        #expect(letters.contains("v") && letters.contains("c"))
    }

    @Test func twoBarsForEveryChord() throws {
        let project = try Self.asked("Em C G D по 2 такта на аккорд").project
        for section in project.sections where !["i", "o"].contains(StyleForms.letter(section.name)) {
            let slots = BackingEditor.chordSlots(project, sectionID: section.id)
            #expect(slots.prefix(2).map(\.chord.symbol) == ["Em", "C"] && slots.prefix(2).allSatisfy { $0.beats == 8 }, "\(section.name)")
        }
    }

    @Test func theTrackBuilderAndTheWholeSongPlayThemToo() throws {
        let sketch = try Build84BandTests.sketch("piano backing, 75 BPM, 4/4, C D Bm Em")
        #expect(sketch.bpm == 75 && Self.chords(sketch, 0).prefix(4) == ["C", "D", "Bm", "Em"])
        let song = try Build84BandTests.wholeSong("slow rock ballad, chords: Am F C G")
        #expect(song.sections.count >= 4 && song.sections.indices.allSatisfy { ["Am", "F", "C", "G"].contains(Self.chords(song, $0).last) && Set(Self.chords(song, $0)).isSubset(of: ["Am", "F", "C", "G"]) },
                "\(song.sections.indices.map { Self.chords(song, $0) })")
        #expect(song.keyRoot == 9 && song.minor && Self.chords(song, 1).prefix(4) == ["Am", "F", "C", "G"])
    }

    // MARK: Who plays

    @Test(arguments: [("подложка под мой хэндпан, спокойная", "hang"), ("backing track for saxophone practice, jazz", "sax-alto"), ("подложка, буду играть на флейте", "concert-flute"),
                      ("backing for guitar solo, blues", "steel-guitar")])
    func theAppLeavesTheMusiciansInstrumentToThem(_ words: String, _ own: String) throws {
        for result in [try Self.asked(words), try Self.asked(words, 2), try Self.asked(words, answer: .init(chords: own, bass: "bass-finger", melody: own, drums: "kit-studio"))] {
            let project = result.project, sounds = Self.sounds(project)
            #expect(!sounds.contains(own) && !sounds.isEmpty, "\(sounds)")
            #expect(!Build84BandTests.heard(project).contains { $0.role == .melody && !Texture.isBed($0) && $0.studioSound != TanpuraDrone.sound }, "the lead is the musician's")
            #expect(result.repairs.contains { $0.contains(InstrumentCatalog.entry(own)?.localizedTitle ?? "?") }, "the notes say whose instrument it is: \(result.repairs)")
        }
    }

    @Test(arguments: [("jazz trio with upright piano, double bass and brushes", Set(["upright-piano", "upright-pizz"]), "kit-brushes"),
                      ("джазовое трио: пианино, контрабас, щётки", Set(["piano-v2", "upright-pizz"]), "kit-brushes"),
                      ("GoGo Penguin, рояль, контрабас, живые барабаны", Set(["grand-steinway", "upright-pizz"]), "kit-studio")])
    func aNamedTrioIsATrio(_ words: String, _ band: Set<String>, _ kit: String) throws {
        for variation in 0..<3 {
            let project = try Self.asked(words, variation).project
            #expect(Self.sounds(project) == band && Self.kits(project) == [kit], "\(variation): \(Self.sounds(project)), \(Self.kits(project))")
        }
    }

    @Test func twoGuitarsAreTwoGuitars() throws {
        for words in ["Hermanos Gutiérrez, две гитары, пустыня", "two guitars, calm"] {
            for project in [try Self.asked(words).project, try Self.asked(words, answer: .init(chords: "electric-clean", bass: "bass-finger", melody: "rhodes", drums: "kit-studio")).project] {
                let guitars = Build84BandTests.heard(project).filter { InstrumentCatalog.entry($0.studioSound)?.family == .guitar }
                #expect(Set(guitars.map(\.role)).isSuperset(of: [.harmony, .melody]) && Set(guitars.compactMap(\.studioSound)).count >= 2, "\(words): \(Self.sounds(project))")
            }
        }
    }

    @Test func whatTheWordsRefusePlaysInNoVariation() throws {
        for (words, families, ids) in [
            ("chillhop, без клавиш и колокольчиков", [InstrumentFamily.keys], ["glockenspiel", "vibes", "tubular-bells", "hand-chimes"]), ("jazz, no strings and sax", [.strings], ["sax-alto", "sax-tenor", "sax-baritone"]),
            ("фанк без духовых", [.brass, .woodwinds], []), ("рок без гитар", [.guitar], []), ("ethno fusion, ни пианино, ни арфы", [], ["piano-v2", "grand-steinway", "concert-harp", "folk-harp"]),
        ] {
            for variation in 0..<4 {
                // A double bass on the bass line is no string section.
                let heard = Build84BandTests.heard(try Self.asked(words, variation).project).filter { $0.role != .drums && $0.role != .bass && !$0.mute }.compactMap(\.studioSound)
                #expect(!heard.contains { sound in ids.contains(sound) || InstrumentCatalog.entry(sound).map { families.contains($0.family) } ?? false }, "\(words), \(variation): \(heard)")
            }
        }
    }

    // MARK: Only the rhythm section

    @Test(arguments: ["Чистый грув, барабаны и бас", "только бас и барабаны с первого такта", "pure groove, only bass and drums"])
    func onlyBassAndDrumsAreHeard(_ words: String) throws {
        for result in [try Self.asked(words), try Self.asked(words, answer: Self.usual)] {
            let project = result.project
            #expect(Build84BandTests.heard(project).filter { !$0.mute }.allSatisfy { [.bass, .drums].contains($0.role) }, "\(Self.sounds(project))")
            #expect(Self.partsWithDrums(project).first == 0 && Self.sounds(project).count == 1, "the beat and the bass from the first bar")
            let harmony = try #require(project.tracks.first { $0.role == .harmony })
            #expect(harmony.mute && project.sections.indices.allSatisfy { !Self.chords(project, $0).isEmpty }, "the chords are written and one tap away")
            #expect(!result.repairs.isEmpty)
        }
    }

    @Test func aPureGrooveStartsAtOnceWithItsBand() throws {
        let project = try Self.asked("Чистый грув").project
        #expect(Self.partsWithDrums(project).first == 0 && Build84BandTests.heard(project).contains { $0.role == .bass })
        #expect(!Self.sounds(project).contains { InstrumentCatalog.entry($0)?.family == .keys }, "once it went into the keys: \(Self.sounds(project))")
    }

    // MARK: Where the drums play

    @Test func theBeatStandsWhereTheWordsPutIt() throws {
        for answer in [nil, Self.usual] {
            let intro = try Self.asked("no drums in the intro, lo-fi hip hop", answer: answer).project, parts = Self.partsWithDrums(intro)
            #expect(!parts.contains(0) && parts.contains(1), "\(parts)")
            let chorus = try Self.asked("drums only in the chorus, folk pop", answer: answer).project, letters = Self.letters(chorus)
            #expect(Self.partsWithDrums(chorus) == letters.indices.filter { letters[$0] == "c" }, "\(letters): \(Self.partsWithDrums(chorus))")
            let start = try Self.asked("GoGo Penguin, живые барабаны с первого такта", answer: answer).project
            #expect(Self.partsWithDrums(start).first == 0)
        }
    }

    @Test func aRefusedKickAndHatsStaySilent() throws {
        let project = try Self.asked("no kick, no hi-hats, jazz trio").project
        let drums = Set(project.tracks.indices.filter { project.tracks[$0].role == .drums }), pads = Set(Compiler.notes(project).filter { drums.contains($0.track) }.map(\.pitch))
        #expect(!pads.isEmpty && pads.isDisjoint(with: [0, 2, 3]), "\(pads)")
    }

    @Test(arguments: ["Fingerstyle guitar, body hits, no drums", "фингерстайл, удары по деке, без барабанов"]) func hitsOnTheGuitarsBodyAreNoDrumKit(_ words: String) throws {
        for project in [try Self.asked(words).project, try Self.asked(words, answer: .init(chords: "steel-guitar", bass: "", melody: "", drums: "kit-studio")).project] {
            #expect(Self.kits(project) == ["kit-guitar-body"], "\(Self.kits(project))")
        }
    }

    @Test func aBackingWithoutAStyleHasASoftBeat() throws {
        for (words, variations) in [("подложка, 75 BPM", 0..<4), ("piano backing, 75 BPM, 4/4", 0..<4)] {
            for variation in variations {
                let project = try Self.asked(words, variation).project, kits = Self.kits(project)
                #expect(!kits.isEmpty && kits.isSubset(of: ["kit-hand-percussion", "kit-brushes", "kit-cajon"]), "\(words), \(variation): \(kits)")
            }
        }
    }

    // MARK: The start of the song

    @Test(arguments: [("сначала только хэндпан, потом вся группа", "hang"), ("в начале только пианино, дальше трио", "piano-v2"), ("only the handpan in the intro, then trumpet, double bass and drums", "hang")])
    func oneInstrumentOpensTheSongAlone(_ words: String, _ id: String) throws {
        for project in [try Self.asked(words).project, try Self.asked(words, answer: Self.usual).project] {
            let end = project.sections[0].start + project.sections[0].length
            let opening = Set(Compiler.notes(project).filter { $0.tick < end - ppq && !project.tracks[$0.track].mute }.map { project.tracks[$0.track].studioSound ?? "-" })
            #expect(opening == [id], "\(project.sections[0].name): \(opening)")
            #expect(Compiler.notes(project).contains { $0.tick >= end && project.tracks[$0.track].studioSound == id }, "it goes on when the others come in")
        }
    }

    /// A violin, a trumpet or a cello named alone plays the line over the style's own chords, also in the plan written without Claude; a section of
    /// horns holds the chords and the style's lead plays over it.
    @Test(arguments: [("ballad with violin", "violins"), ("джаз с трубой", "trumpet"), ("British jazz with cello", "cellos"), ("harmonica blues", "harmonica")])
    func aLineInstrumentNamedAloneLeads(_ words: String, _ id: String) throws {
        for variation in 0..<3 {
            for offline in [true, false] {
                let project = try Build84BandTests.song(words, variation, offline: offline).project
                let chords = project.tracks.first { $0.role == .harmony }?.studioSound, lines = project.tracks.filter { $0.role == .melody }.map(\.studioSound)
                #expect(chords != id && lines.contains(id), "\(words) v\(variation) offline \(offline): \(chords ?? "-"), \(lines)")
            }
        }
        let horns = try Build84BandTests.song("jazz with brass").project
        #expect(horns.tracks.first { $0.role == .harmony }?.studioSound == "brass-section" && horns.tracks.contains { $0.role == .melody && $0.studioSound != "brass-section" })
    }

    /// "Change only the bass" asks for another bass, not for a song of nothing else.
    @Test(arguments: ["Change only the bass", "замени только ударные", "only change the drums", "Сохрани бас, замени только ударные", "replace just the bass, keep the rest", "поменяй только пианино"])
    func onlyAfterAVerbOfChangeLimitsNothing(_ words: String) { #expect(!RhythmOnly(words).only && !InstrumentRequest.namesOnly(words), "\(words)") }

    @Test(arguments: ["only bass and drums", "Чистый грув: только бас и барабаны", "leave only bass and drums", "оставь только бас и барабаны", "drums only", "only piano", "сделай только пианино"])
    func onlyLimitsTheSong(_ words: String) { #expect(InstrumentRequest.namesOnly(words), "\(words)") }
}
