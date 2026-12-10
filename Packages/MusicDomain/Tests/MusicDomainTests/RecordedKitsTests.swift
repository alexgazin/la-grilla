import Foundation
import Testing
@testable import MusicDomain

/// 64 · Musician feedback: "on different requests the drums sound childish" (the kernel's built-in
/// kit) and "I asked for handpan and bansuri flute, the preview played a kids' drum kit". Every
/// generator now gives its drums a recorded kit that suits the request (`RecordedKits`), or the
/// style's synthesized machine where it can stage its pads, keeps a kit the musician chose, and
/// fits its pattern to the pads the kit has. The shipped catalog: the cajón, the hand percussion
/// and the African drums are only there.
struct RecordedKitsTests {
    static func drumTrack(_ project: Project) throws -> Track {
        try #require(project.tracks.first { $0.role == .drums })
    }

    /// The pads the drum track's clips play.
    static func playedPads(_ project: Project) -> Set<Int> {
        guard let track = project.tracks.first(where: { $0.role == .drums }) else { return [] }
        let used = Set(track.clips.filter { $0.muted != true }.map(\.patternID))
        return Set(project.patterns.filter { used.contains($0.id) }.flatMap(\.drums).map(\.pad))
    }

    static func kitPads(_ id: String) throws -> Set<Int> {
        try #require(InstrumentCatalog.entry(id)?.kitPads)
    }

    static func recordedKit(_ preset: String) throws -> String? {
        try #require(BeatPreset.preset(preset)).recordedKit
    }

    /// Two empty parts: the drums take whatever the plan places.
    static func bareSong() throws -> Project {
        var project = Project(name: "Plan", bars: 4)
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        return project
    }

    static func machineNames(_ kit: FactoryDrumKit) throws -> Set<String> {
        Set(try PaletteEngine.kit(kit).map { $0.asset.name })
    }

    // MARK: The mapping

    @Test func everyGenreGetsAKitThatSuitsItAndElectronicStylesKeepTheirMachines() {
        for genre in [BeatPreset.Genre.pop, .funk, .rnb] { #expect(RecordedKits.kit(for: genre) == "kit-studio", "\(genre)") }
        for genre in [BeatPreset.Genre.rock, .synthwave] { #expect(RecordedKits.kit(for: genre) == "kit-rock", "\(genre)") }
        for genre in [BeatPreset.Genre.lofi, .boomBap] { #expect(RecordedKits.kit(for: genre) == "kit-lofi", "\(genre)") }
        #expect(RecordedKits.kit(for: .jazz) == "kit-brushes")
        #expect(RecordedKits.kit(for: .acoustic) == "kit-cajon")
        for genre in [BeatPreset.Genre.world, .afro, .reggaeton] { #expect(RecordedKits.kit(for: genre) == "kit-hand-percussion", "\(genre)") }
        for genre in [BeatPreset.Genre.trap, .drill, .house, .techno, .garage, .dnb, .electro, .chiptune, .westCoast, .phonk] {
            #expect(RecordedKits.kit(for: genre) == nil, "\(genre): its synthesized machine")
            #expect(RecordedKits.wish(for: genre) == .machine(BeatPreset.presets(genre).first?.kit), "\(genre)")
        }
        #expect(RecordedKits.wish(for: .acoustic) == .kit("kit-cajon"))
    }

    @Test func beatsForAClassicMachineKeepItAndEveryOtherBeatGetsItsGenresKit() throws {
        for id in ["electro-808-classic", "westcoast-808-roller", "house-909", "techno-909", "pop-707", "synthwave-707", "techno-606-acid", "electro-606-bleep"] {
            #expect(try Self.recordedKit(id) == nil, "\(id): the machine it was written for")
        }
        #expect(try Self.recordedKit("trap-classic") == nil)
        #expect(try Self.recordedKit("pop-four") == "kit-studio")
        #expect(try Self.recordedKit("lofi-chill") == "kit-lofi" && Self.recordedKit("boombap-dusty") == "kit-lofi")
        #expect(try Self.recordedKit("acoustic-handpan-pulse") == "kit-cajon")
        #expect(try Self.recordedKit("acoustic-ballad-brushes") == "kit-brushes", "A brush beat plays the brushes")
        #expect(try Self.recordedKit("afro-bounce") == "kit-hand-percussion" && Self.recordedKit("reggaeton-dembow") == "kit-hand-percussion")
        #expect(try Self.recordedKit("synthwave-drive") == "kit-rock")
        #expect(RecordedKits.previewKits.isSuperset(of: ["kit-studio", "kit-lofi", "kit-cajon", "kit-brushes", "kit-hand-percussion"]))
    }

    @Test func theWordsOfARequestPickTheKit() {
        #expect(RecordedKits.soundWish(in: "handpan with a cajon") == .kit("kit-cajon"))
        #expect(RecordedKits.soundWish(in: "хэндпан и кахон") == .kit("kit-cajon"))
        #expect(RecordedKits.soundWish(in: "handpan with percussion") == .kit("kit-hand-percussion"))
        #expect(RecordedKits.soundWish(in: "флейта и перкуссия") == .kit("kit-hand-percussion"))
        #expect(RecordedKits.soundWish(in: "soft congas under a kalimba") == .kit("kit-hand-percussion"))
        #expect(RecordedKits.soundWish(in: "a ballad with brushes") == .kit("kit-brushes"))
        #expect(RecordedKits.soundWish(in: "pop with live drums") == .kit("kit-studio"))
        #expect(RecordedKits.soundWish(in: "dark trap on an 808 kit") == .machine(.classic808))
        #expect(RecordedKits.soundWish(in: "909 house") == .machine(.punch909))
        #expect(RecordedKits.soundWish(in: "a drum machine groove") == .machine(nil))
        #expect(RecordedKits.soundWish(in: "драм-машина и бас") == .machine(nil))
        #expect(RecordedKits.soundWish(in: "electronic pop") == .machine(nil))
        #expect(RecordedKits.soundWish(in: "lo-fi with an 808 bass") == nil, "An 808 bass is a bass")
        #expect(RecordedKits.soundWish(in: "handpan and bansuri flute") == nil)
        // The genre, the first style word first.
        #expect(RecordedKits.genreWish(in: "lo-fi with an 808 bass") == .kit("kit-lofi"))
        #expect(RecordedKits.genreWish(in: "handpan with a soft beat") == .kit("kit-cajon"), "A handpan is acoustic")
        #expect(RecordedKits.genreWish(in: "dusty boom bap") == .kit("kit-lofi"))
        #expect(RecordedKits.genreWish(in: "реггетон") == .kit("kit-hand-percussion"))
        #expect(RecordedKits.genre(in: "Trap warm indie pop about summer") == .trap, "Whole song names its genre first")
        #expect(RecordedKits.genre(in: "handpan lo-fi") == .lofi, "A style word wins over an instrument")
        #expect(RecordedKits.genreWish(in: "change the mood") == nil)
    }

    @Test func theBackingComposerAsksOnlyForAKitItCanPlay() {
        #expect(RecordedKits.backingWish(plan: "kit-cajon", words: "dark trap") == .kit("kit-cajon"), "The plan's kit first")
        #expect(RecordedKits.backingWish(plan: "", words: "acoustic handpan") == .kit("kit-cajon"))
        #expect(RecordedKits.backingWish(plan: "none", words: "lo-fi study beats") == .kit("kit-lofi"))
        #expect(RecordedKits.backingWish(plan: nil, words: "pop with congas") == .kit("kit-hand-percussion"))
        #expect(RecordedKits.backingWish(plan: nil, words: "808 pop") == nil, "A machine it cannot stage: each beat keeps its own kit")
        #expect(RecordedKits.backingWish(plan: nil, words: "dark trap") == nil)
        #expect(RecordedKits.backingWish(plan: "trumpet", words: "") == nil, "A melodic id is no kit")
    }

    /// 65: the kit is the one of the groove the library wrote (`GrooveLibrary`): a kit of the feel's
    /// family, another one on another take. Before, each style and genre always got the same kit
    /// (house the house machine, rock the rock kit, jazz the brushes).
    @Test func theTrackBuildersWishFollowsTheDescriptionThenTheStyle() {
        func wishes(_ base: TrackBrief, _ prompt: String) -> Set<String> {
            Set((UInt32(1)...8).map { seed in
                var take = base; take.seed = seed
                switch RecordedKits.wish(for: take, prompt: prompt) {
                case .kit(let id): return id
                case .machine(let machine): return "m." + (machine?.rawValue ?? "")
                }
            })
        }
        var brief = TrackBrief()
        #expect(wishes(brief, "") == ["m.punch909", "m.house", "m.techno"])
        #expect(wishes(brief, "acoustic groove") == ["kit-cajon", "kit-hand-percussion"])
        #expect(wishes(brief, "rock anthem") == ["kit-rock", "kit-studio"])
        #expect(RecordedKits.wish(for: brief, prompt: "house with an 808") == .machine(.classic808), "A machine the words name")
        brief.style = .hipHop
        #expect(wishes(brief, "").contains("kit-lofi") && wishes(brief, "").count >= 2)
        #expect(wishes(brief, "trap").allSatisfy { $0.hasPrefix("m.") })
        brief.hipHopFeel = .westCoast
        #expect(wishes(brief, "").contains("m.coast"))
        brief.style = .jazz
        #expect(wishes(brief, "") == ["kit-brushes", "kit-studio"])
        #expect(RecordedKits.wish(for: brief, prompt: "handpan with a cajon") == .kit("kit-cajon"), "A kit the words name")
    }

    // MARK: Never over the musician's kit

    @Test func aKitTheMusicianChoseTheirOwnPadsOrALockAreNeverReplaced() throws {
        let clap = try #require(try PaletteEngine.kit(.house).first { $0.pad == 4 })
        var song = Project.demo()
        #expect(RecordedKits.takesKit(song.tracks[1]))
        var chosen = song
        try chosen.setKit("kit-brushes")
        #expect(!RecordedKits.takesKit(chosen.tracks[1]))
        let overChosen = RecordedKits.apply("kit-studio", to: &chosen)
        let machineOverChosen = try RecordedKits.addMachine(to: &chosen, fallback: .classic808)
        #expect(!overChosen && machineOverChosen.isEmpty && chosen.tracks[1].studioSound == "kit-brushes" && chosen.tracks[1].padSamples == nil)
        var own = song
        own.tracks[1].padSamples = [4: clap.asset]
        let overOwn = RecordedKits.apply("kit-studio", to: &own)
        let machineOverOwn = try RecordedKits.addMachine(to: &own, fallback: .classic808)
        #expect(!overOwn && machineOverOwn.isEmpty && own.tracks[1].studioSound == nil && own.tracks[1].padSamples == [4: clap.asset], "Own pads stay")
        var locked = song
        locked.tracks[1].locked = true
        let overLocked = RecordedKits.apply("kit-studio", to: &locked)
        #expect(!overLocked && locked.tracks[1].studioSound == nil)
        var melodic = song
        let notAKit = RecordedKits.apply("trumpet", to: &melodic)
        #expect(!notAKit && melodic.tracks[1].studioSound == nil, "Only a kit")
        let placed = RecordedKits.apply("kit-studio", to: &song)
        #expect(placed && song.tracks[1].studioSound == "kit-studio")
        var silent = Project(name: "Empty")
        let nothing = try RecordedKits.addMachine(to: &silent)
        #expect(nothing.isEmpty, "No hits, no machine")
    }

    // MARK: Fitting a pattern to the kit

    @Test func aPatternPlaysThePadsTheKitHas() throws {
        // Handpan Pulse on the cajón: the backbeat percussion is the slap; bass, edge and shaker stay.
        let pulse = BeatDraft(try #require(BeatPreset.preset("acoustic-handpan-pulse")), recordedKits: false).drumEvents()
        var cajon = Project.demo()
        try cajon.setKit("kit-cajon")
        let onCajon = RecordedKits.fit(pulse, to: cajon.tracks[1])
        #expect(Set(onCajon.map(\.pad)) == [0, 1, 5, 14] && onCajon.count == pulse.count)
        #expect(RecordedKits.padMap(for: cajon.tracks[1])[9] == 11 && RecordedKits.padMap(for: cajon.tracks[1])[7] == 5, "A crash is the tambourine, a tom the edge")
        // Pop Four on the studio kit: the clap joins the snare it doubles, the louder of the two;
        // ids and order are kept.
        let four = BeatDraft(try #require(BeatPreset.preset("pop-four")), recordedKits: false).drumEvents()
        var studio = Project.demo()
        try studio.setKit("kit-studio")
        let onStudio = RecordedKits.fit(four, to: studio.tracks[1])
        #expect(!onStudio.contains { $0.pad == 4 } && onStudio.filter { $0.pad == 1 }.count == four.filter { $0.pad == 1 }.count)
        #expect(onStudio.map(\.id) == four.filter { $0.pad != 4 }.map(\.id))
        for snare in onStudio where snare.pad == 1 {
            #expect(snare.velocity == four.filter { $0.tick == snare.tick && ($0.pad == 1 || $0.pad == 4) }.map(\.velocity).max())
        }
        // The African drums: hats and shakers are the short treble, the open hat the treble, a clap the tenor.
        var african = Project.demo()
        try african.setKit("kit-african")
        let hats = [DrumEvent(tick: 0, pad: 2), DrumEvent(tick: 240, pad: 3), DrumEvent(tick: 480, pad: 4), DrumEvent(tick: 720, pad: 14)]
        #expect(RecordedKits.fit(hats, to: african.tracks[1]).map(\.pad) == [8, 7, 1, 8])
        // A pad the musician kept plays as written; without a recorded kit nothing moves.
        let clap = try #require(try PaletteEngine.kit(.house).first { $0.pad == 4 })
        studio.tracks[1].padSamples = [4: clap.asset]
        studio.tracks[1].studioKitOwnPads = [4]
        #expect(RecordedKits.fit(four, to: studio.tracks[1]) == four && RecordedKits.padMap(for: studio.tracks[1])[4] == 4)
        #expect(RecordedKits.fit(four, to: Project.demo().tracks[1]) == four)
        #expect(RecordedKits.padMap(for: Project.demo().tracks[1]) == Array(0..<16))
    }

    // MARK: Every generator

    @Test func aBeatPlacedInASongBringsTheKitAskedForAndFitsItsPads() throws {
        var empty = Project.demo()
        empty.patterns[1].drums = []
        let part = BackingEditor.BarSpan(sectionID: empty.sections[0].id)
        let lofi = try #require(BeatPreset.preset("lofi-chill"))
        let pop = try #require(BeatPreset.preset("pop-four"))
        var song = empty
        try BackingEditor.placeRhythm(lofi, at: part, in: &song, recordedKit: true)
        #expect(song.tracks[1].studioSound == "kit-lofi", "Lo-fi was the built-in kit before")
        let lofiPads = try Self.kitPads("kit-lofi")
        #expect(!Self.playedPads(song).isEmpty && Self.playedPads(song).isSubset(of: lofiPads))
        var asked = empty
        try BackingEditor.placeRhythm(pop, at: part, in: &asked, recordedKit: true, wish: .kit("kit-cajon"))
        let cajonPads = try Self.kitPads("kit-cajon")
        #expect(asked.tracks[1].studioSound == "kit-cajon" && Self.playedPads(asked).isSubset(of: cajonPads))
        var machine = empty
        try BackingEditor.placeRhythm(pop, at: part, in: &machine, recordedKit: true, wish: .machine(nil))
        #expect(machine.tracks[1].studioSound == nil && Self.playedPads(machine).contains(4), "A drum machine: the beat as written")
        var chosen = empty
        try chosen.setKit("kit-brushes")
        try BackingEditor.placeRhythm(pop, at: part, in: &chosen, recordedKit: true, wish: .kit("kit-cajon"))
        #expect(chosen.tracks[1].studioSound == "kit-brushes", "The musician's kit stays")
        #expect(!Self.playedPads(chosen).contains(4), "and the clap plays its snare")
        var off = empty
        try BackingEditor.placeRhythm(pop, at: part, in: &off, recordedKit: false)
        #expect(off.tracks[1].studioSound == nil && Self.playedPads(off).contains(4), "Off under UI tests: as before")
        // A kit put on by a later beat plays the ready beat placed before it too.
        var two = try Self.bareSong()
        try BackingEditor.placeRhythm(pop, at: .init(sectionID: two.sections[0].id), in: &two, recordedKit: true, wish: .machine(nil))
        #expect(Self.playedPads(two).contains(4))
        try BackingEditor.placeRhythm(lofi, at: .init(sectionID: two.sections[1].id), in: &two, recordedKit: true)
        #expect(two.tracks[1].studioSound == "kit-lofi" && Self.playedPads(two).isSubset(of: lofiPads))
    }

    @Test func theBackingComposerPlaysTheKitTheRequestNames() throws {
        let plan = Build58ClaudeTests.plan(["Verse", "Chorus"].map { Build58ClaudeTests.part($0, rhythm: "pop-four") })
        let project = try Self.bareSong()
        let acoustic = try ClaudeBacking.candidate(plan, brief: BackingBrief(style: "acoustic", form: .keep), project: project)
        #expect(acoustic.project.tracks[1].studioSound == "kit-cajon")
        let cajonPads = try Self.kitPads("kit-cajon")
        #expect(!Self.playedPads(acoustic.project).isEmpty && Self.playedPads(acoustic.project).isSubset(of: cajonPads))
        // 65: the groove's kit (`GrooveLibrary`): a band kit of its family, varied between takes;
        // before, always the beat's own studio kit.
        let plain = try ClaudeBacking.candidate(plan, brief: BackingBrief(form: .keep), project: project)
        let band = try #require(plain.project.tracks[1].studioSound)
        #expect(["kit-studio", "kit-rock"].contains(band) && !Self.playedPads(plain.project).contains(4), "A band kit of the groove")
        #expect(Self.playedPads(plain.project).isSubset(of: try Self.kitPads(band)))
        let electronic = try ClaudeBacking.candidate(plan, brief: BackingBrief(style: "808 pop", form: .keep), project: project)
        #expect(electronic.project.tracks[1].studioSound == "kit-studio", "Never the built-in kit in place of the beat's kit")
        let named = try ClaudeBacking.candidate(plan, brief: BackingBrief(style: "pop with brushes", form: .keep), project: project)
        #expect(named.project.tracks[1].studioSound == "kit-brushes")
    }

    @Test func theTrackBuilderPlaysAKitOrTheStylesMachineNeverTheBuiltInKit() throws {
        var hipHop = TrackBrief()
        hipHop.style = .hipHop
        hipHop.tempo = 88
        // 65: the take whose groove plays the lo-fi kit (other takes play a synthesized hip-hop machine).
        hipHop.seed = try #require((UInt32(1)...16).first { seed in var take = hipHop; take.seed = seed; return RecordedKits.wish(for: take, prompt: "lo-fi hip-hop beat") == .kit("kit-lofi") })
        let lofi = try PreparedTrackDraft.make(brief: hipHop, name: "Lo-fi", factoryDirectory: nil, sourcePrompt: "lo-fi hip-hop beat")
        #expect(try Self.drumTrack(lofi.project).studioSound == "kit-lofi" && lofi.assets.isEmpty)
        let lofiPads = try Self.kitPads("kit-lofi")
        #expect(!Self.playedPads(lofi.project).isEmpty && Self.playedPads(lofi.project).isSubset(of: lofiPads))
        let acoustic = try PreparedTrackDraft.make(brief: TrackBrief(), name: "Acoustic", factoryDirectory: nil, sourcePrompt: "acoustic groove")
        let hand = try #require(Self.drumTrack(acoustic.project).studioSound)
        #expect(["kit-cajon", "kit-hand-percussion"].contains(hand))
        #expect(Self.playedPads(acoustic.project).isSubset(of: try Self.kitPads(hand)))
        // House: a synthesized machine, whose pads the draft carries for the preview and the save.
        let house = try PreparedTrackDraft.make(brief: TrackBrief(), name: "House", factoryDirectory: nil)
        let housePads = try Self.drumTrack(house.project).padSamples ?? [:]
        #expect(try Self.drumTrack(house.project).studioSound == nil && housePads.count == 16)
        guard case .machine(let machine?) = RecordedKits.wish(for: TrackBrief(), prompt: "") else { Issue.record("House plays a machine"); return }
        #expect(Set(housePads.values.map(\.name)) == (try Self.machineNames(machine)))
        #expect(Set(housePads.values.map(\.relativePath)) == Set(house.assets.keys))
        let named = try PreparedTrackDraft.make(brief: TrackBrief(), name: "808", factoryDirectory: nil, sourcePrompt: "house with an 808")
        let namedPads = try Self.drumTrack(named.project).padSamples ?? [:]
        #expect(Set(namedPads.values.map(\.name)) == (try Self.machineNames(.classic808)))
        // A kit the description named stays.
        var brushes = TrackBrief()
        brushes.instruments = BackingPlan.Instruments(drums: "kit-brushes")
        let chosen = try PreparedTrackDraft.make(brief: brushes, name: "Brushes", factoryDirectory: nil, sourcePrompt: "house with an 808")
        #expect(try Self.drumTrack(chosen.project).studioSound == "kit-brushes" && chosen.assets.isEmpty)
    }

    @Test func aTrackInAMinutePlaysItsBeatsKitOverItsSynthesizedPads() throws {
        #expect(QuickTrack.preset(for: .lofi, seed: 0)?.recordedKit == "kit-lofi")
        for genre in BeatPreset.Genre.allCases {
            let base = try ProjectTemplates.make(name: "Quick", bpm: QuickTrack.tempo(for: genre, seed: 0), root: 2, minor: true, bars: QuickTrack.sectionBars, template: .empty)
            let quick = try QuickTrack.make(from: base, genre: genre, seed: 0)
            let preset = try #require(QuickTrack.preset(for: genre, seed: 0))
            let drums = try Self.drumTrack(quick.project)
            #expect(drums.studioSound == preset.recordedKit, "\(genre)")
            #expect((drums.padSamples ?? [:]).count == 16, "\(genre): the synthesized pads stay under it")
            if let kit = preset.recordedKit { #expect(Self.playedPads(quick.project).isSubset(of: try Self.kitPads(kit)), "\(genre)") }
        }
    }

    @Test func theAssistantsSketchPlaysItsStylesKit() throws {
        let source = Project(name: "Blank")
        func sketch(_ style: SketchStyle) throws -> Project {
            try SketchComposer.compose(source, plan: SketchPlan(style: style, bpm: 100, root: 0, minor: true, bars: 4, seed: 42), scope: source.sections[0].id)
        }
        let hipHop = try sketch(.hipHop), jazz = try sketch(.jazz), house = try sketch(.house)
        let lofiPads = try Self.kitPads("kit-lofi")
        #expect(hipHop.tracks[1].studioSound == "kit-lofi" && Self.playedPads(hipHop).isSubset(of: lofiPads))
        let brushesPads = try Self.kitPads("kit-brushes")
        #expect(jazz.tracks[1].studioSound == "kit-brushes" && Self.playedPads(jazz).isSubset(of: brushesPads))
        #expect(house.tracks[1].studioSound == nil, "House keeps its machine")
    }

    @Test func aNewSongWithABeatAndItsHeldCardStartOnTheStudioKit() throws {
        var starter = try ProjectTemplates.make(name: "New", bpm: 120, root: 0, minor: false, bars: 4, template: .starter)
        #expect(RecordedKits.hasDrums(starter))
        var off = starter
        SoundDefaults().apply(to: &starter, genre: nil)
        if StudioSoundPCM.kernelSupportsLGS2 {
            #expect(try Self.drumTrack(starter).studioSound == "kit-studio")
            #expect(Self.playedPads(starter).isSubset(of: try Self.kitPads("kit-studio")))
        }
        SoundDefaults(instruments: false).apply(to: &off, genre: nil)
        #expect(try Self.drumTrack(off).studioSound == nil, "Recorded instruments off (and under UI tests)")
        var empty = try ProjectTemplates.make(name: "New", bpm: 120, root: 0, minor: false, bars: 4, template: .empty)
        SoundDefaults().apply(to: &empty, genre: nil)
        #expect(try Self.drumTrack(empty).studioSound == nil, "No beat, no kit")
        let held = try HoldPreview.template(.starter, bpm: 96, root: 2, minor: true)
        #expect(try Self.drumTrack(held).studioSound == "kit-studio", "The held card plays the kit the song will have")
        #expect(try Self.drumTrack(HoldPreview.template(.empty, bpm: 96, root: 2, minor: true)).studioSound == nil)
    }

    @Test func theBeatMachinePutsTheBeatOnThePadsOfItsRecordedKit() throws {
        let draft = BeatDraft(try #require(BeatPreset.preset("pop-four")), recordedKits: true)
        #expect(draft.recordedKit == "kit-studio")
        let pads = try PaletteEngine.kit(draft.kit)
        let kit = Dictionary(uniqueKeysWithValues: pads.map { ($0.pad, $0.asset) })
        let applied = try BeatMachine.candidate(Project.demo(), draft: draft, scope: .song, kit: kit, bass: nil)
        #expect(applied.tracks[1].studioSound == "kit-studio" && applied.tracks[1].padSamples == kit)
        #expect(!Self.playedPads(applied).contains(4) && Self.playedPads(applied).contains(1))
        var synth = draft
        synth.recordedKit = nil
        let machine = try BeatMachine.candidate(Project.demo(), draft: synth, scope: .song, kit: kit, bass: nil)
        #expect(machine.tracks[1].studioSound == nil && Self.playedPads(machine).contains(4), "On the synthesized pads the clap stays a clap")
    }

    @Test func wholeSongStagesAnElectronicBeatsMachineAndABandsKit() throws {
        let trap = try #require(try WholeSongPipeline.run(WholeSongTests.brief(.trap), mode: .fixture).draft)
        let machine = try Self.drumTrack(trap.project)
        let pads = Set((machine.padSamples ?? [:]).values)
        #expect(machine.studioSound == nil && pads.count == 16, "Trap plays its synthesized machine")
        #expect(Set(WholeSongRules.drumSounds(trap).map(\.asset)) == pads, "staged with the song")
        let pop = try #require(try WholeSongPipeline.run(WholeSongTests.brief(.pop), mode: .fixture).draft)
        let band = try Self.drumTrack(pop.project)
        // 65: a band kit of the pop groove's family (`GrooveLibrary`); before, always the studio kit.
        #expect(["kit-studio", "kit-rock"].contains(band.studioSound ?? "") && band.padSamples == nil && WholeSongRules.drumSounds(pop).isEmpty)
    }

    @Test func whatASongAddsAsItPlaysSoundsOnTheKit() throws {
        var song = Project.demo()
        try song.duplicateSection(song.sections[0].id, name: "Chorus")
        song.sections[0].transition = SectionTransition(fill: .toms, beats: 2, crash: true)
        try song.setKit("kit-cajon")
        try song.validate()
        let cajon = try Self.kitPads("kit-cajon")
        let notes = Compiler.notes(song).filter { $0.track == 1 && $0.pad >= 0 }
        let end = song.sections[0].start + song.sections[0].length
        #expect(notes.contains { $0.pad == 11 && $0.tick == end } && !notes.contains { $0.pad == 9 }, "The crash is the tambourine")
        #expect(notes.allSatisfy { cajon.contains($0.pad) }, "The tom fill plays the edge and the bass")
        // Without a recorded kit the song plays as before.
        var classic = Project.demo()
        try classic.duplicateSection(classic.sections[0].id, name: "Chorus")
        classic.sections[0].transition = SectionTransition(fill: .toms, beats: 2, crash: true)
        let before = Compiler.notes(classic).filter { $0.track == 1 && $0.pad >= 0 }
        #expect(before.contains { $0.pad == 9 } && before.contains { $0.pad == 8 })
    }
}
