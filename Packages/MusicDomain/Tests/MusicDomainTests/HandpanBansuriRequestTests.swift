import Testing
import Foundation
@testable import MusicDomain

/// 61 · Tester feedback: "handpan and bansuri flute" gave a synthesized drum kit, a synth and no
/// flute. Every flow that reads a request (track builder, song form, offline composer, the
/// assistant's edit on this iPhone, Whole Song by rules) now puts the hang on a chord or melody
/// track and the concert flute on a melody track, plays no beat, and says that the concert flute
/// stands in for the bansuri. The shipped catalog (it has the hang, the recorder and the cajón kit).
struct HandpanBansuriRequestTests {
    static let english = "handpan and bansuri flute"
    static let russian = "хэндпан и флейта бансури"
    /// The stand-in note's key in `WholeSong.strings` and its text in the app's language.
    static let key = "No bansuri in the library — the concert flute plays"
    static let note = InstrumentRequest.note(key)

    /// The hang on the chords, the concert flute on the melody track, and not one drum hit.
    static func playsHandpanAndFlute(_ project: Project, melody: Int) -> Bool {
        project.tracks[0].role == .harmony && project.tracks[0].studioSound == "hang"
            && project.tracks.indices.contains(melody) && project.tracks[melody].role == .melody
            && project.tracks[melody].studioSound == "concert-flute"
            && !Compiler.notes(project).contains { $0.pad >= 0 }
    }

    // MARK: The five flows, in English and Russian

    @Test(arguments: [HandpanBansuriRequestTests.english, HandpanBansuriRequestTests.russian])
    func theTrackBuilderReadsThemOnThisIPhone(_ text: String) throws {
        let brief = try TrackBrief().suggesting(text)
        #expect(brief.songForm == nil)
        #expect(brief.instruments?.chords == "hang" && brief.instruments?.melody == "concert-flute" && brief.instruments?.drums == nil)
        #expect(brief.drums == false, "Only melodic instruments: no beat")
        #expect(brief.standIns == [Self.key] && brief.instrumentNotes == [Self.note])
        // The offline plan carries them (strict schema: "" for the tracks they leave alone) and the
        // result checks them against the catalog.
        let input = TrackBriefTask.Input(text: text, language: "en")
        let plan = try #require(TrackBriefTask.offlinePlan(input))
        #expect(plan.instruments == BackingPlan.Instruments(chords: "hang", bass: "", melody: "concert-flute", drums: ""))
        #expect(WholeSongTests.violations(try WholeSongTests.json(plan), TrackBriefTask.schema).isEmpty)
        let result = try TrackBriefTask.result(plan, input: input)
        #expect(result.output.instruments?.chords == "hang" && result.output.instruments?.melody == "concert-flute")
        #expect(result.output.drums == false && result.output.standIns == [Self.key])
        #expect(result.repairs == [Self.note], "\(result.repairs)")
        // The draft the builder previews and saves: the lead plays the flute, no drums.
        let draft = try PreparedTrackDraft.make(brief: result.output, name: "Handpan", factoryDirectory: nil, sourcePrompt: text)
        #expect(Self.playsHandpanAndFlute(draft.project, melody: 3), "\(draft.project.tracks.map(\.studioSound))")
        #expect(Compiler.notes(draft.project).contains { $0.track == 3 }, "The flute has notes to play")
    }

    @Test(arguments: [
        "Handpan and bansuri flute. Part A 4 bars chords Am, F, C, G. Part B 4 bars chords F, G, Am, E.",
        "Хэндпан и флейта бансури. Часть A 4 такта аккорды Am, F, C, G. Часть B 4 такта аккорды F, G, Am, E.",
    ])
    func aSongFormPlaysThemOnTheGrooveArrangersTracks(_ text: String) throws {
        #expect(SongFormBrief.recognizes(text))
        let brief = try TrackBrief().suggesting(text)
        let form = try #require(brief.songForm)
        #expect(form.arrangement == .groove)
        #expect(form.skipped == nil, "Both play, so neither is listed: \(form.skipped ?? [])")
        #expect(brief.instruments == BackingPlan.Instruments(chords: "hang", melody: "concert-flute"))
        #expect(brief.drums == false && brief.instrumentNotes == [Self.note])
        let draft = try PreparedTrackDraft.make(brief: brief, name: "Handpan", factoryDirectory: nil, sourcePrompt: text)
        #expect(Self.playsHandpanAndFlute(draft.project, melody: 3), "\(draft.project.tracks.map(\.studioSound))")
        #expect(draft.loops)
    }

    @Test(arguments: [HandpanBansuriRequestTests.english, HandpanBansuriRequestTests.russian])
    func theOfflineComposerPlaysThemWithoutABeat(_ text: String) throws {
        let project = Project.demo()
        #expect(InstrumentTargets.melodies(project).isEmpty, "Chords, drums and bass only")
        let brief = BackingBrief(style: text, form: .free)
        #expect(RulesBackingComposer.genre(for: text) == .acoustic, "The handpan still shapes the texture")
        #expect(!InstrumentRequest.wantsRhythm(text))
        let plan = RulesBackingComposer.plan(brief, project: project)
        #expect(plan.sections.allSatisfy { $0.rhythm == "none" }, "\(plan.sections.map(\.rhythm))")
        #expect(plan.instruments == BackingPlan.Instruments(chords: "hang", melody: "concert-flute"))
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: project)
        #expect(result.project.tracks.filter { !Texture.isBed($0) }.count == 4, "A melody track for the flute (65 · R: and a quiet bed under it)")
        #expect(Self.playsHandpanAndFlute(result.project, melody: 3), "\(result.project.tracks.map(\.studioSound))")
        // 63: the added track plays a calm line, so the flute is heard in the preview.
        #expect(Compiler.notes(result.project).contains { $0.track == 3 }, "The flute has notes to play")
        #expect(result.project.sections.allSatisfy { $0.backing?.rhythm == nil })
        #expect(result.repairs.contains(Self.note), "\(result.repairs)")
        #expect(!result.repairs.contains { $0.hasPrefix("Claude suggested") }, "\(result.repairs)")
    }

    @Test(arguments: [HandpanBansuriRequestTests.english, HandpanBansuriRequestTests.russian])
    func theAssistantsEditOnThisIPhoneAddsAFluteTrackAndNoBeat(_ text: String) throws {
        let project = Project.demo()
        let actions = [SongAction(kind: "setInstrument", value: "chords hang"), SongAction(kind: "setInstrument", value: "melody 1 concert-flute")]
        #expect(SongEditParser.instrumentActions(text, project: project) == actions)
        let input = BarEditTask.Input(project: project, bars: 0...(project.length / barTicks - 1), text: text, language: "en")
        let plan = try #require(BarEditTask.offlinePlan(input))
        #expect(plan.actions == actions, "No setRhythm: \(plan.actions.map(\.kind))")
        let result = try BarEditTask.result(plan, input: input)
        let edited = result.output.project
        #expect(edited.tracks.count == 4 && edited.tracks[0].studioSound == "hang")
        #expect(edited.tracks[3].role == .melody && edited.tracks[3].studioSound == "concert-flute")
        #expect(result.output.rows == ["Harmony → Hang drum", "Melody 1 → Flute"])
        // 63: the tracks already there keep every note (no beat is added); the new flute track plays a line.
        #expect(Compiler.notes(edited).filter { $0.track != 3 } == Compiler.notes(project), "No note moves and no beat is added")
        #expect(Compiler.notes(edited).contains { $0.track == 3 }, "The flute has notes to play")
        #expect(result.repairs == [Self.note], "\(result.repairs)")
    }

    @Test(arguments: [WholeSongLanguage.english, .russian])
    func wholeSongByRulesPlaysThemWithoutABeat(_ language: WholeSongLanguage) throws {
        let text = language == .russian ? Self.russian : Self.english
        let brief = WholeSongBrief(text: text, language: language)
        let plan = WholeSongPrompt.rulesPlan(brief, fixture: false)
        #expect(plan.parts.allSatisfy { $0.rhythm == "none" })
        #expect(plan.instruments == BackingPlan.Instruments(chords: "hang", bass: "", melody: "concert-flute", drums: ""))
        let run = try WholeSongPipeline.run(brief, mode: .rules)
        let draft = try #require(run.draft)
        #expect(run.isReady)
        let guide = try #require(draft.guideIndex)
        #expect(draft.melodyInstrument == "concert-flute")
        #expect(Self.playsHandpanAndFlute(draft.project, melody: guide), "\(draft.project.tracks.map(\.studioSound))")
        #expect(draft.project.tracks[guide].instrumentSample == nil && draft.sounds.isEmpty, "The flute plays the guide, not the choir pad")
        #expect(Compiler.notes(draft.project).contains { $0.track == guide })
        #expect(draft.repairs.contains(Self.note), "\(draft.repairs)")
        // A genre chip keeps its beat.
        let pop = try #require(try WholeSongPipeline.run(WholeSongBrief(text: text, genre: .pop, language: language), mode: .rules).draft)
        #expect(Compiler.notes(pop.project).contains { $0.pad >= 0 })
    }

    // MARK: Names, beats and kits

    @Test func namesResolveToTheCatalogOnWholeWords() throws {
        for name in ["bansuri", "бансури", "bamboo flute", "бамбуковая флейта", "флейта", "flute", "Bansuri flute", "флейта бансури"] {
            #expect(InstrumentCatalog.repair(name)?.entry.id == "concert-flute", "\(name)")
            #expect(InstrumentRequest.instruments(in: name).map(\.id) == ["concert-flute"], "\(name)")
        }
        for name in ["handpan", "hang", "хэндпан", "хендпан", "ханг", "hang drum"] {
            #expect(InstrumentCatalog.repair(name)?.entry.id == "hang", "\(name)")
            #expect(InstrumentRequest.instruments(in: name).map(\.id) == ["hang"], "\(name)")
        }
        // A recorder is no concert flute.
        #expect(InstrumentCatalog.repair("блокфлейта")?.entry.id == "recorder")
        #expect(InstrumentWords.match("блокфлейта", next: "")?.entry.id == "recorder")
        #expect(InstrumentRequest.instruments(in: "мелодия на блокфлейте").map(\.id) == ["recorder"])
        // "change" is no hang, anywhere.
        #expect(InstrumentRequest.instruments(in: "change the mood").isEmpty)
        #expect(RulesBackingComposer.genre(for: "change the mood") != .acoustic)
        let wish = try #require(SongFormBrief.instrumentWishes.first { $0.1 == "Handpan" }?.0)
        #expect(SongFormBrief.matches(wish, "Change the chords in part B").isEmpty)
        #expect(!SongFormBrief.matches(wish, "with a hang drum").isEmpty && !SongFormBrief.matches(wish, "с хэндпаном").isEmpty)
        // "No flute" leaves it out.
        #expect(InstrumentRequest.instruments(in: "handpan, no flute").map(\.id) == ["hang"])
    }

    @Test func onlyMelodicInstrumentsPlayWithoutABeat() {
        #expect(!InstrumentRequest.wantsRhythm("hang drum and flute"), "A hang drum is no drum kit")
        #expect(!InstrumentRequest.wantsRhythm("бамбуковая флейта и ханг"))
        #expect(InstrumentRequest.wantsRhythm("handpan and bansuri flute with drums"))
        #expect(InstrumentRequest.wantsRhythm("хэндпан и флейта бансури с барабанами"))
        #expect(InstrumentRequest.wantsRhythm("lo-fi handpan and flute"), "A style brings its beat")
        #expect(InstrumentRequest.wantsRhythm("handpan and cajon"), "A named kit plays")
        #expect(!InstrumentRequest.wantsRhythm("lo-fi with handpan, no drums"))
        #expect(InstrumentRequest.wantsRhythm("change the mood") && InstrumentRequest.wantsRhythm(""), "Naming nothing keeps the beat")
    }

    @Test func aBeatOnADrumTrackWithoutAKitBringsTheCatalogKit() throws {
        let beat = try #require(BeatPreset.preset("acoustic-handpan-pulse"))
        #expect(beat.recordedKit == "kit-cajon")
        var empty = Project.demo()
        empty.patterns[1].drums = []
        let part = BackingEditor.BarSpan(sectionID: empty.sections[0].id)
        var kit = empty
        try BackingEditor.placeRhythm(beat, at: part, in: &kit, recordedKit: true)
        #expect(kit.tracks[1].studioSound == "kit-cajon" && Compiler.notes(kit).contains { $0.pad >= 0 })
        var plain = empty
        try BackingEditor.placeRhythm(beat, at: part, in: &plain, recordedKit: false)
        #expect(plain.tracks[1].studioSound == nil, "Off under UI tests: the built-in kit as before")
        var chosen = empty
        chosen.tracks[1].studioSound = "kit-brushes"
        try BackingEditor.placeRhythm(beat, at: part, in: &chosen, recordedKit: true)
        #expect(chosen.tracks[1].studioSound == "kit-brushes", "A kit the musician chose stays")
    }

    @Test func claudesWordsForTheBansuriGetTheSameNote() throws {
        #expect(InstrumentRequest.standInNote(forAsked: "bansuri", id: "concert-flute") == Self.note)
        #expect(InstrumentRequest.standInNote(forAsked: "bamboo-flute", id: "concert-flute") == Self.note)
        #expect(InstrumentRequest.standInNote(forAsked: "concert-flute", id: "concert-flute") == nil)
        #expect(InstrumentRequest.standInNote(forAsked: "bansuri", id: "recorder") == nil)
        // The track builder's answer names a bansuri: the flute plays it, with the note once.
        let input = TrackBriefTask.Input(text: "a calm groove with a bansuri", language: "en")
        var plan = TrackBriefTask.fixturePlan(input)
        #expect(WholeSongTests.violations(try WholeSongTests.json(plan), TrackBriefTask.schema).isEmpty)
        plan.instruments = BackingPlan.Instruments(chords: "", bass: "", melody: "bansuri", drums: "")
        let result = try TrackBriefTask.result(plan, input: input)
        #expect(result.output.instruments?.melody == "concert-flute" && result.output.drums == nil, "A groove keeps its beat")
        #expect(result.repairs.filter { $0 == Self.note }.count == 1 && !result.repairs.contains { $0.hasPrefix("Claude suggested") }, "\(result.repairs)")
        // An answer the catalog can't play is listed, and the track keeps its sound. (84: a theremin has its nearest sound now, a kazoo has none.)
        plan.instruments = BackingPlan.Instruments(chords: "kazoo", bass: "", melody: "", drums: "")
        let unknown = try TrackBriefTask.result(plan, input: TrackBriefTask.Input(text: "a calm groove", language: "en"))
        #expect(unknown.output.instruments == nil)
        #expect(unknown.repairs.contains("Claude suggested “kazoo”; there isn’t one, so the track keeps its sound."))
        let schema = try #require(TrackBriefTask.schema.foundation as? [String: Any])
        #expect(Set(schema["required"] as? [String] ?? []).contains("instruments"))
        #expect(TrackBriefTask.instructions.contains("A bansuri or bamboo flute is played by concert-flute"))
    }
}
