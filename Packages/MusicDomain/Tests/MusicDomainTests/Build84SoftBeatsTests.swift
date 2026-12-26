import Foundation
import Testing
@testable import MusicDomain

/// 84 · "Shaker Only", "Handpan Pulse", "Frame Drum Dum-Tak" and "Cajon Pop" all came out as the same drummer's kick, backbeat and hats (691
/// identical hits). Each beat now keeps its own strokes and sounds, with the drummer's timing, dynamics and fill (`SoftBeats`).
@Suite struct Build84SoftBeatsTests {
    static let handpan = ["Manu Delago, Parasol Peak, handpan, brass", "Portico Quartet, Ruins, handpan", "акустический хэндпан с мягким битом"]

    static func song(_ words: String, _ beat: String, variation: Int = 0, drums: String = "") throws -> Project {
        try Build84HandDrumsTests.song(words, variation: variation, packs: variation % 2 == 1 ? Build84HandDrumsTests.allPacks : [], plan: Build84HandDrumsTests.answer(beat, drums: drums)).project
    }
    /// The soft beats a song of an answer with `beat` plays as they are written.
    static func written(_ words: String, _ beat: String, handpan: Bool, drums: String = "") throws -> Set<String> {
        let base = try ProjectTemplates.make(name: "Blank", bpm: 120, root: 0, minor: false, bars: 4, template: .empty)
        return SoftBeats.written(in: Build84HandDrumsTests.answer(beat, drums: drums), words: words, handpan: handpan, brief: BackingBrief(style: words, mood: "", keepKeyAndTempo: false, form: .free), project: base)
    }
    static func pads(_ project: Project) -> Set<Int> { Set(Build84HandDrumsTests.bars(project).values.flatMap { $0 }.map(\.pad)) }
    /// A bar as places and pads.
    static func shape(_ bar: [CompiledNote]) -> String { bar.map { "\((($0.tick + 60) % barTicks) / 120):\($0.pad)" }.sorted().joined(separator: " ") }

    // MARK: The beat a part names is the one it plays

    @Test(arguments: SoftBeats.ids.sorted(), handpan)
    func aSoftBeatPlaysOnlyItsOwnSounds(_ beat: String, _ words: String) throws {
        let preset = try #require(BeatPreset.preset(beat))
        for variation in 0..<4 {
            let project = try Self.song(words, beat, variation: variation), kit = Build84HandDrumsTests.kit(project), pads = Self.pads(project)
            try project.validate()
            let hands = kit == HandDrums.kitID && beat == SoftBeats.dumtak
            let own = hands ? Set([0, 5, 6, 8, 11, 12, 13]) : SoftBeats.pads(preset, kit: kit, handpan: true)
            #expect(!pads.isEmpty && pads.isSubset(of: own), "\(beat) on \(kit ?? "-"): \(pads.sorted()), its own are \(own.sorted())")
            // No snare, slap or clap under a handpan but the cajón's own slap.
            #expect(beat == SoftBeats.cajon ? kit == "kit-cajon" && pads.contains(1) : pads.isDisjoint(with: [1, 4, 9]), "\(beat) on \(kit ?? "-"): \(pads.sorted())")
        }
    }

    @Test func aShakerIsAShaker() throws {
        for (variation, words) in Self.handpan.enumerated() {
            let project = try Self.song(words, SoftBeats.shaker, variation: variation), kit = try #require(Build84HandDrumsTests.kit(project))
            // The two kits whose shaker is recorded loud enough to play alone.
            #expect(["kit-hand-percussion", "kit-studio"].contains(kit) && Self.pads(project).isSubset(of: kit == "kit-studio" ? [11, 14] : [3, 14]), "\(kit): \(Self.pads(project).sorted())")
            let shakes = Build84HandDrumsTests.bars(project).values.flatMap { $0 }.filter { $0.pad == 14 }
            // Eighths to the last bar, which is one stroke since the songs have an end.
            #expect(shakes.count >= 8 * (project.length / barTicks - 1), "\(words): \(shakes.count) in \(project.length / barTicks) bars")
        }
        // A kit the answer picked for a beat it cannot play gives way; one the words name stays.
        #expect(Build84HandDrumsTests.kit(try Self.song("acoustic handpan, soft beat", SoftBeats.shaker, drums: "kit-brushes")) != "kit-brushes")
        #expect(Build84HandDrumsTests.kit(try Self.song("handpan and cajon", SoftBeats.shaker)) == "kit-cajon")
    }

    @Test(arguments: handpan) func theFourBeatsDifferAndMove(_ words: String) throws {
        for variation in [0, 1] {
            var heard: [String: Set<String>] = [:]
            for beat in SoftBeats.ids {
                // Without the song's last bar: every song ends on one stroke, the same for all beats.
                let project = try Self.song(words, beat, variation: variation), last = project.length / barTicks - 1
                let bars = Build84HandDrumsTests.bars(project).filter { $0.key != last }, notes = bars.values.flatMap { $0 }
                let shapes = Set(bars.values.map(Self.shape))
                heard[beat] = shapes
                #expect(bars.count >= 16 && shapes.count > bars.count / 4, "\(beat): \(shapes.count) different bars of \(bars.count)")
                #expect(Set(notes.map(\.velocity)).count > 15 && notes.filter { $0.tick % 240 != 0 }.count > 20, "\(beat): played, not stepped")
            }
            // Two beats on one kit may share the drummer's fill, never a bar of the beat.
            for (beat, shapes) in heard { for (other, others) in heard where other > beat { #expect(shapes.intersection(others).count <= 1, "\(beat) and \(other): \(shapes.intersection(others))") } }
        }
    }

    // MARK: Who plays what

    @Test func theDrummerKeepsTheOtherBeats() throws {
        // His name stays on the parts: his timing and his fill lead into the next part.
        for beat in [SoftBeats.shaker, SoftBeats.pulse, SoftBeats.cajon] {
            let templates = Build84HandDrumsTests.templates(try Self.song(Self.handpan[0], beat))
            #expect(!templates.isEmpty && templates.allSatisfy { $0.hasPrefix(DrumPhrases.templatePrefix) }, "\(beat): \(templates.sorted())")
        }
        // A jazz song names these beats for their feel: only one the answer itself names is played as written, a shaker always, the others
        // beside a handpan.
        #expect(try Self.written("acoustic handpan", "pop-four", handpan: true) == SoftBeats.ids)
        #expect(try Self.written("London jazz", SoftBeats.pulse, handpan: false).isEmpty && Self.written("London jazz", SoftBeats.pulse, handpan: true) == [SoftBeats.pulse])
        // The cajón's pop beat on a drum kit the answer picked would be the backbeat London jazz must not have.
        #expect(try Self.written("London jazz", SoftBeats.cajon, handpan: true) == [SoftBeats.cajon] && Self.written("London jazz", SoftBeats.cajon, handpan: true, drums: "kit-studio").isEmpty)
        #expect(try Self.written("London jazz", SoftBeats.shaker, handpan: false) == [SoftBeats.shaker] && Self.written("London jazz", "jazz-bossa", handpan: true).isEmpty)
        for variation in 0..<4 {
            let jazz = try Self.song("Portico Quartet, saxophone and double bass", SoftBeats.cajon, variation: variation), kit = Build84HandDrumsTests.kit(jazz)
            #expect(["kit-studio", "kit-brushes"].contains(kit) && Self.pads(jazz).isSuperset(of: [0, 1, 2]), "\(kit ?? "-"): \(Self.pads(jazz).sorted())")
        }
    }

    /// Where the app picks the beat of a jazz song, also with a handpan in it, the drummer plays his kit as before.
    @Test func jazzKeepsItsDrummer() throws {
        for words in ["London jazz with handpan", "Nordic jazz, piano trio", "Portico Quartet, Ruins, handpan, saxophone"] {
            for (variation, plan) in [(0, nil), (3, nil), (6, nil), (0, Build84HandDrumsTests.answer("pop-four")), (1, Build84HandDrumsTests.answer("jazz-bossa")), (2, Build84HandDrumsTests.answer(SoftBeats.cajon, drums: "kit-studio"))] {
                let project = try Build84HandDrumsTests.song(words, variation: variation, plan: plan).project, kit = Build84HandDrumsTests.kit(project)
                #expect(["kit-studio", "kit-brushes"].contains(kit) && Self.pads(project).isSuperset(of: [0, 2]) && !Self.pads(project).isDisjoint(with: [1, 5]), "\(words) v\(variation): \(kit ?? "-") \(Self.pads(project).sorted())")
            }
        }
    }

    /// The list of changes named the groove a soft beat had taken the place of ("Minimal beat").
    @Test(arguments: SoftBeats.ids.sorted()) func theListOfChangesNamesTheBeat(_ beat: String) throws {
        for words in [Self.handpan[0], "lo-fi handpan"] {
            let titles = try Build84HandDrumsTests.song(words, plan: Build84HandDrumsTests.answer(beat)).changes.map(\.rhythm).filter { !$0.isEmpty }
            #expect(!titles.isEmpty && Set(titles) == [BeatPreset.preset(beat)?.title], "\(words): \(titles)")
        }
    }

    /// No crash into a soft beat and no drum kit's fill out of it, and still every part leads into the next.
    @Test func everyBoundaryKeepsATransition() throws {
        for (words, beat) in [(Self.handpan[0], SoftBeats.shaker), (Self.handpan[2], SoftBeats.cajon), ("lo-fi handpan", SoftBeats.pulse), ("handpan and a bendir", SoftBeats.dumtak), ("solo tabla", "pop-four"), (Self.handpan[0], "")] {
            for variation in 0..<4 {
                let project = try Build84HandDrumsTests.song(words, variation: variation, plan: beat.isEmpty ? nil : Build84HandDrumsTests.answer(beat)).project
                for (index, section) in project.sections.enumerated().dropLast() {
                    let transition = try #require(section.transition, "\(words) v\(variation): nothing after \(section.name)"), next = project.sections[index + 1]
                    #expect(!transition.isEmpty && !(transition.crash == true && SoftBeats.plays(next, in: project)), "\(words) v\(variation): \(transition)")
                    if SoftBeats.plays(section, in: project) { #expect(transition.fill == nil && transition.swell != true, "\(words) v\(variation): \(transition)") }
                }
            }
        }
    }

    @Test func aBeatNoDrummerPlaysKeepsItsSoundsToo() throws {
        // A lo-fi song has no recorded drummer: the shaker is still a shaker, and no fill or crash of a drum kit comes between.
        for beat in [SoftBeats.shaker, SoftBeats.pulse, SoftBeats.cajon] {
            let preset = try #require(BeatPreset.preset(beat))
            for variation in 0..<4 {
                let project = try Self.song("lo-fi handpan", beat, variation: variation), own = SoftBeats.pads(preset, kit: Build84HandDrumsTests.kit(project), handpan: true)
                #expect(Build84HandDrumsTests.templates(project) == [beat] && !Self.pads(project).isEmpty && Self.pads(project).isSubset(of: own), "\(beat) v\(variation): \(Self.pads(project).sorted())")
            }
        }
    }

    @Test func theKitFitsTheBeats() {
        let kit = { (beats: [String], current: String?, picked: Bool, variation: Int) in SoftBeats.kit(for: beats, current: current, picked: picked, variation: variation) }
        #expect(kit([SoftBeats.shaker], "kit-cajon", true, 0) == "kit-hand-percussion")
        // A kit the beat is heard on stays the song's own, also through the band's turns ("Try again").
        #expect(kit([SoftBeats.shaker], "kit-studio", false, 0) == "kit-studio" && kit([SoftBeats.dumtak], "kit-hand-percussion", false, 2) == "kit-hand-percussion")
        #expect(kit([SoftBeats.dumtak], "kit-studio", false, 2) == HandDrums.kitID && kit([SoftBeats.cajon], nil, false, 3) == "kit-cajon")
        #expect(kit([SoftBeats.pulse], "kit-rock", true, 0) == nil, "the answer's own kit plays a beat it can play")
        #expect(kit(["pop-four"], "kit-rock", false, 0) == nil && kit(["none"], nil, false, 0) == nil)
        #expect(kit([SoftBeats.shaker, "pop-four"], "kit-rock", false, 0) == "kit-studio", "a drum kit with a shaker beside the other beats")
    }

    /// A kit is no band of the answer's own: with only the drums chosen the song keeps the lead the app gives it.
    @Test func aChosenKitTakesNoLeadAway() throws {
        func leads(_ project: Project) -> Int {
            let heard = Set(Compiler.notes(project).map(\.track))
            return project.tracks.indices.filter { project.tracks[$0].role == .melody && heard.contains($0) && !Texture.isBed(project.tracks[$0]) }.count
        }
        for variation in 0..<4 { #expect(leads(try Build84HandDrumsTests.song("handpan ambient", variation: variation).project) > 0, "v\(variation)") }
        #expect(leads(try Build84HandDrumsTests.song("bossa nova", plan: Build84HandDrumsTests.answer("bossa-nova", drums: "kit-cajon")).project) > 0)
    }

    // MARK: The offline composer

    @Test func underAHandpanHandsPlay() throws {
        var kits = Set<String>(), beats = Set<String>()
        for variation in 0..<8 {
            let project = try Build84HandDrumsTests.song("acoustic handpan with a soft beat", variation: variation).project
            #expect(!Build84HandDrumsTests.bars(project).isEmpty && Self.pads(project).isDisjoint(with: [1, 4]), "v\(variation): \(Self.pads(project).sorted())")
            kits.insert(Build84HandDrumsTests.kit(project) ?? "-")
            beats.formUnion(project.sections.compactMap { $0.backing?.rhythm }.filter { $0 != "none" })
        }
        #expect(kits.count >= 3 && beats.count >= 5, "\(kits.sorted()), \(beats.sorted())")
        #expect(Set(SoftBeats.underHandpan.map(\.verse)).count == 6 && SoftBeats.underHandpan.allSatisfy { BeatPreset.preset($0.verse) != nil && BeatPreset.preset($0.chorus) != nil && RecordedKits.valid($0.kit) != nil })
    }

    /// A rock or a soul ballad is no handpan piece: its drummer stays on his kit, without a hand's beats.
    @Test func aBalladKeepsItsDrummer() throws {
        for words in ["рок-баллада", "soul ballad, organ and brass"] {
            for variation in 0..<8 {
                let project = try Build84HandDrumsTests.song(words, variation: variation).project, kit = Build84HandDrumsTests.kit(project)
                #expect(kit.map(SoftBeats.hands.contains) == false && Self.pads(project).isSuperset(of: [0, 1]), "\(words) v\(variation): \(kit ?? "-") \(Self.pads(project).sorted())")
                #expect(!project.sections.contains { SoftBeats.ids.contains($0.backing?.rhythm ?? "") }, "\(words) v\(variation)")
            }
        }
    }

    /// The app's own pick is a beat the kit can play: no "Cajon Pop" on a rock kit, no shaker on a kit whose shaker nobody hears.
    @Test func theOfflineBeatsFitTheKit() throws {
        for words in ["Celtic music", "acoustic ballad, piano", "фолк, гитара и скрипка", "flamenco, nylon guitar", "tango, accordion"] {
            for variation in 0..<8 {
                let project = try Build84HandDrumsTests.song(words, variation: variation).project, kit = Build84HandDrumsTests.kit(project) ?? "-"
                for beat in Set(project.sections.compactMap { $0.backing?.rhythm }).intersection(SoftBeats.ids) {
                    #expect(SoftBeats.kits[beat]?.contains(kit) == true, "\(words) v\(variation): \(beat) on \(kit)")
                }
            }
        }
    }

    @Test func aCajonTheWordsNameIsHeard() throws {
        for words in ["handpan and cajon", "хэндпан и кахон"] {
            for variation in 0..<8 {
                let project = try Build84HandDrumsTests.song(words, variation: variation).project
                #expect(Build84HandDrumsTests.kit(project) == "kit-cajon" && Self.pads(project).contains(0), "\(words) v\(variation): \(Self.pads(project).sorted())")
                #expect(!project.sections.contains { $0.backing?.rhythm == SoftBeats.shaker }, "\(words) v\(variation)")
            }
        }
    }
}
