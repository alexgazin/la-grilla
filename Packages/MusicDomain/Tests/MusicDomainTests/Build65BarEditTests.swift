import Testing
import Foundation
@testable import MusicDomain

/// 65 · Andrey's feedback on build 64: bar edits of a selected part (the Intro, bars 1–4, of a
/// 44-bar song) that add instruments were refused as "changed bars outside the selection", the
/// local planner read «4 такта» as bar 4 and offered a plan with no audible change.
struct Build65BarEditTests {
    static let ambient = "Тихий эмбиент без ударных: хэндпан и бансури, 4 такта"
    static let ambientEnglish = "Quiet ambient, no drums: handpan and bansuri flute, 4 bars"
    static let backing = "Подложка в до миноре: саксофон, бит, контрабас, маримба"
    static let backingEnglish = "A backing in C minor: sax, beat, double bass, marimba"
    static let strict = "Сделай фрагмент строго под эти 4 такта: саксофон и маримба"
    static let intro = 0...3

    /// Intro (4 bars, the demo's own drums) and five 8-bar parts with chords and a beat; every part
    /// but the last ends with a fill and a crash. 44 bars, tracks chords, drums, bass.
    static func song() throws -> Project {
        var project = Project.demo()
        project.sections[0].name = "Intro"
        for (name, bars) in [("Verse", 8), ("Chorus", 8), ("Verse 2", 8), ("Chorus 2", 8), ("Outro", 8)] {
            try SectionEditing.append(name: name, bars: bars, to: &project)
        }
        let chords = [Chord(root: 5), Chord(root: 7), Chord(root: 0), Chord(root: 9, quality: .minor)].map { BackingEditor.ChordSlot($0, beats: 4) }
        for index in 1..<project.sections.count {
            try BackingEditor.writeChords(chords, sectionID: project.sections[index].id, fill: true, in: &project)
            if let preset = BeatPreset.library.first { try BackingEditor.placeRhythm(preset, at: .init(sectionID: project.sections[index].id), in: &project, recordedKit: false) }
        }
        for index in 0..<(project.sections.count - 1) { project.sections[index].transition = SongActionResolver.transition("fill-crash") }
        try project.validate()
        return project
    }

    static func bars(_ project: Project, track: Int) -> Set<Int> { Set(Compiler.notes(project).filter { $0.track == track }.map { $0.tick / barTicks }) }
    static func input(_ project: Project, _ text: String = "", bars: ClosedRange<Int> = intro) -> BarEditTask.Input {
        BarEditTask.Input(project: project, bars: bars, text: text, language: "ru")
    }

    // MARK: Item 1 · instruments inside the selection

    @Test(arguments: ["melody 1 sax-alto", "melody 1 concert-flute", "melody 1 hang"])
    func aNewTrackPlaysOnlyInTheSelectedBars(_ value: String) throws {
        let project = try Self.song()
        #expect(project.length / barTicks == 44 && project.tracks.count == 3)
        let result = try BarEditTask.result(BarEditPlan(explanation: "", actions: [SongAction(kind: "setInstrument", value: value)]), input: Self.input(project))
        let edited = result.output.project
        #expect(edited.tracks.count == 4 && edited.tracks[3].role == .melody)
        #expect(!Self.bars(edited, track: 3).isEmpty && Self.bars(edited, track: 3).isSubset(of: Set(Self.intro)), "\(Self.bars(edited, track: 3).sorted())")
        #expect(Compiler.notes(edited).filter { $0.track < 3 } == Compiler.notes(project), "The song's own tracks keep every note")
        #expect(!result.repairs.contains { $0.contains("whole song") }, "A new track changes no other bar: \(result.repairs)")
        // Other callers still fill the whole song.
        var whole = project
        try SongActionResolver.apply(SongAction(kind: "setInstrument", value: value), to: &whole)
        #expect(Self.bars(whole, track: 3).contains { $0 > 3 })
    }

    @Test func aKitIsTheDrumTracksSoundAndIsNoLongerRefused() throws {
        let project = try Self.song()
        for action in [SongAction(kind: "setKit", value: "kit-brushes"), SongAction(kind: "setKit", value: "kit-cajon"), SongAction(kind: "setInstrument", value: "drums kit-cajon")] {
            let result = try BarEditTask.result(BarEditPlan(explanation: "", actions: [action]), input: Self.input(project))
            #expect(result.output.actions == [action])
            // A kit changes the drum track's sound in every bar, and the review says so.
            #expect(result.repairs.contains { $0.hasSuffix("the track's sound changes in the whole song.") }, "\(result.repairs)")
        }
        // A beat for some bars keeps the drum track's kit, so the other bars keep their sound.
        var kit = project
        try SongActionResolver.apply(SongAction(kind: "setKit", value: "kit-brushes"), to: &kit)
        let verse = BarEditTask.Input(project: kit, bars: 4...7, text: "", language: "en")
        let house = try #require(BeatPreset.library.first { $0.genre == .house })
        let beat = try BarEditTask.result(BarEditPlan(explanation: "", actions: [SongAction(kind: "setRhythm", part: 2, fromBar: 5, toBar: 8, value: house.id)]), input: verse)
        #expect(beat.output.project.tracks[1].studioSound == "kit-brushes")
        #expect(BarScope.verify(before: kit, after: beat.output.project, scope: 4..<8))
    }

    @Test func eachActionIsCheckedOnItsOwn() throws {
        let project = try Self.song()
        // A whole-part change for a part only partly selected is left out; the new track still plays.
        let plan = BarEditPlan(explanation: "", actions: [SongAction(kind: "setEnergy", part: 2, value: "dense"), SongAction(kind: "setInstrument", value: "melody 1 sax-alto")])
        let result = try BarEditTask.result(plan, input: Self.input(project, bars: 0...5))
        #expect(result.output.actions.map(\.kind) == ["setInstrument"] && result.repairs.count == 1, "\(result.repairs)")
        #expect(throws: (any Error).self) {
            try BarEditTask.result(BarEditPlan(explanation: "", actions: [SongAction(kind: "setEnergy", part: 2, value: "dense")]), input: Self.input(project))
        }
    }

    // MARK: Item 1 and 7 · Andrey's requests for the Intro

    @Test(arguments: [Build65BarEditTests.ambient, Build65BarEditTests.ambientEnglish])
    func theAmbientRequestPlaysHandpanAndBansuriInTheIntroWithoutDrums(_ text: String) throws {
        let project = try Self.song()
        guard case .ready(let edited, let rows, _, let repairs) = BarEditPlanner.local(text, project: project, bars: Self.intro) else {
            Issue.record("Not ready on this iPhone"); return
        }
        #expect(rows == ["Remove Drums in bars 1–4", "Melody 1 → Hang drum", "Melody 2 → Flute", "End of Intro: straight on"], "\(rows)")
        #expect(repairs == [InstrumentRequest.note("No bansuri in the library — the concert flute plays")], "\(repairs)")
        #expect(edited.tracks.count == 5 && edited.tracks[3].studioSound == "hang" && edited.tracks[4].studioSound == "concert-flute")
        #expect(edited.tracks[0].studioSound == project.tracks[0].studioSound, "The chords keep their sound in the rest of the song")
        for track in [3, 4] { #expect(!Self.bars(edited, track: track).isEmpty && Self.bars(edited, track: track).isSubset(of: Set(Self.intro))) }
        let lines = [3, 4].map { track in Compiler.notes(edited).filter { $0.track == track }.map(\.pitch) }
        #expect(lines[0] != lines[1], "Each instrument plays its own line")
        #expect(!Compiler.notes(edited, range: 0..<(4 * barTicks)).contains { $0.track == 1 }, "No drums in the Intro, its fill included")
        #expect(BarScope.verify(before: project, after: edited, scope: 0..<4), "The other 40 bars sound as before")
        #expect(SongEditDiff.audible(before: project, after: edited))
        // The words for Claude's bar edit read the same; Claude's answer in that form is applied too.
        let offline = try #require(BarEditTask.offlinePlan(Self.input(project, text)))
        #expect(offline.actions == [SongAction(kind: "setInstrument", value: "melody 1 hang"), SongAction(kind: "setInstrument", value: "melody 2 concert-flute"),
                                    SongAction(kind: "removeTransition", part: 1)])
        let answer = try BarEditTask.result(offline, input: Self.input(project, text))
        #expect(answer.output.project.tracks.count == 5 && BarScope.verify(before: project, after: answer.output.project, scope: 0..<4))
        #expect(AssistantRoute.route(text, project: project, selectedSectionID: project.sections[0].id) == .claudeEdit(Self.intro))
    }

    @Test(arguments: [Build65BarEditTests.backing, Build65BarEditTests.backingEnglish])
    func theCMinorBackingWritesItsChordsAndPartsInTheIntro(_ text: String) throws {
        let project = try Self.song()
        guard case .ready(let edited, let rows, _, let repairs) = BarEditPlanner.local(text, project: project, bars: Self.intro) else {
            Issue.record("Not ready on this iPhone"); return
        }
        #expect(rows == ["Bars 1–4: chords Cm 4, Ab 4, Eb 4, Bb 4", "Bass → Upright bass", "Melody 1 → Alto sax", "Melody 2 → Marimba"], "\(rows)")
        let chords = Arrangement.harmony(edited, section: Section(name: "Intro", start: 0, length: 4 * barTicks)).map(\.chord)
        #expect(chords.map(\.root) == [0, 8, 3, 10] && chords.map(\.quality) == [.minor, .major, .major, .major], "\(chords.map(\.symbol))")
        #expect(edited.keyRoot == project.keyRoot && edited.minor == project.minor, "The song keeps its key")
        #expect(edited.tracks[3].studioSound == "sax-alto" && edited.tracks[4].studioSound == "concert-marimba")
        #expect(repairs == ["Bass → Upright bass: the track's sound changes in the whole song."], "\(repairs)")
        // The Intro has its drums already, so the beat it names keeps them.
        #expect(Compiler.notes(edited, range: 0..<(4 * barTicks)).filter { $0.track == 1 } == Compiler.notes(project, range: 0..<(4 * barTicks)).filter { $0.track == 1 })
        #expect(BarScope.verify(before: project, after: edited, scope: 0..<4))
        #expect(AssistantRoute.route(text, project: project, selectedSectionID: project.sections[0].id) == .claudeEdit(Self.intro))
    }

    /// The Assistant's UI test asks this on the demo song (one part, the whole song selected).
    @Test func onTheDemoSongTheWholeSongTakesTheInstruments() throws {
        let demo = Project.demo()
        let bars = 0...(demo.length / barTicks - 1)
        #expect(AssistantRoute.route(Self.ambientEnglish, project: demo, selectedSectionID: demo.sections[0].id) == .claudeEdit(bars))
        guard case .ready(let edited, let rows, _, _) = BarEditPlanner.local(Self.ambientEnglish, project: demo, bars: bars) else {
            Issue.record("Not ready on this iPhone"); return
        }
        #expect(rows.contains("Harmony → Hang drum") && rows.contains("Melody 1 → Flute"), "\(rows)")
        #expect(!Compiler.notes(edited).contains { $0.track == 1 }, "No drums")
    }

    @Test func aFragmentStrictlyForTheseBarsAddsItsTracksThere() throws {
        let project = try Self.song()
        guard case .ready(let edited, let rows, _, let repairs) = BarEditPlanner.local(Self.strict, project: project, bars: Self.intro) else {
            Issue.record("Not ready on this iPhone"); return
        }
        #expect(rows == ["Melody 1 → Alto sax", "Melody 2 → Marimba"] && repairs.isEmpty, "\(rows) \(repairs)")
        #expect(Compiler.notes(edited).filter { $0.track < 3 } == Compiler.notes(project))
    }

    // MARK: Item 2 · «4 такта» is a length

    @Test func barCountsAreALengthAndBarNumbersAPlace() throws {
        let project = try Self.song()
        func bars(_ text: String) -> [Range<Int>] { SongEditParser.plan(text, project: project, bars: 0..<4).operations.map(\.bars) }
        #expect(bars("убери барабаны, 4 такта") == [0..<4])
        #expect(bars("убери барабаны на 4 тактах") == [0..<4])
        #expect(bars("remove the drums, 4 bars") == [0..<4])
        #expect(bars("убери барабаны в 4 такте") == [3..<4])
        #expect(bars("убери барабаны в такте 3") == [2..<3])
        #expect(bars("remove the drums in bar 4") == [3..<4])
    }

    @Test func aKeyInWordsIsNoMood() throws {
        func key(_ text: String) -> String? {
            SongEditParser.namedKey(SongEditParser.tokens(text).map(\.text)).map { "\($0.root) \($0.minor ? "minor" : "major")" }
        }
        #expect(key("в до миноре") == "0 minor" && key("ля минор") == "9 minor" && key("фа-диез мажор") == "6 major" && key("ми бемоль мажор") == "3 major")
        #expect(key("in C minor") == "0 minor" && key("F# major") == "6 major" && key("Eb major") == "3 major" && key("in a minor") == "9 minor")
        #expect(key("a minor change") == nil && key("сделай минорнее") == nil)
        let project = try Self.song()
        #expect(SongEditParser.plan("сделай мрачнее", project: project, bars: 0..<4).operations.map(\.kind) == [.darker])
        #expect(!SongEditParser.plan("сделай в до миноре", project: project, bars: 0..<4).operations.contains { $0.kind == .darker })
    }

    @Test func aNegationLeavesOutOnlyWhatItNames() throws {
        let project = try Self.song()
        let hang = SongAction(kind: "setInstrument", value: "chords hang"), flute = SongAction(kind: "setInstrument", value: "melody 1 concert-flute")
        #expect(SongEditParser.instrumentActions(Self.ambient, project: project) == [hang, flute])
        #expect(SongEditParser.instrumentActions(Self.ambientEnglish, project: project) == [hang, flute])
        #expect(SongEditParser.instrumentActions(Self.ambient, project: project, newTracks: true)
                == [SongAction(kind: "setInstrument", value: "melody 1 hang"), SongAction(kind: "setInstrument", value: "melody 2 concert-flute")])
        #expect(SongEditParser.instrumentActions("без флейты, хэндпан", project: project) == [hang])
        #expect(InstrumentRequest.instruments(in: "без ударных хэндпан").map(\.id) == ["hang"])
        #expect(InstrumentRequest.instruments(in: "without strings or brass, a flute").map(\.id) == ["concert-flute"], "\"or\" adds to what is left out")
        // A comma ends what a track word ties to: the sax is not the drums' sound.
        #expect(SongEditParser.instrumentActions(Self.backing, project: project)
                == [SongAction(kind: "setInstrument", value: "bass upright-pizz"), SongAction(kind: "setInstrument", value: "chords concert-marimba"),
                    SongAction(kind: "setInstrument", value: "melody 1 sax-alto")])
        // A remove verb still names a part, not a sound.
        #expect(SongEditParser.instrumentActions("убери флейту", project: project).isEmpty)
        #expect(BarWords.leavesOutDrums(Self.ambient) && BarWords.leavesOutDrums(Self.ambientEnglish) && BarWords.leavesOutDrums("тихий эмбиент"))
        #expect(!BarWords.leavesOutDrums(Self.backing) && !BarWords.leavesOutDrums("ambient beat") && !BarWords.leavesOutDrums("hang drum and flute"))
    }

    // MARK: Item 2 · no audible change, no plan

    @Test func aPlanThatChangesNothingYouCanHearIsNotOffered() throws {
        let project = try Self.song()
        #expect(!SongEditDiff.audible(before: project, after: project))
        var louder = project; louder.tracks[0].gain += 3
        var sound = project; sound.tracks[0].studioSound = "hang"
        #expect(SongEditDiff.audible(before: project, after: louder) && SongEditDiff.audible(before: project, after: sound))
        // An Intro whose written drums are gone still plays its fill in bar 4: removing the drums
        // there again changes nothing you can hear.
        let quiet = try SongEditor.apply(SongEditParser.plan("убери барабаны", project: project, bars: 0..<4), to: project)
        let text = "убери барабаны в 4 такте"
        let plan = SongEditParser.plan(text, project: quiet, selectedSectionID: quiet.sections[0].id)
        let candidate = try SongEditor.apply(plan, to: quiet)
        #expect(plan.isApplicable && !SongEditDiff.audible(before: quiet, after: candidate))
        #expect(AssistantRoute.route(text, project: quiet, selectedSectionID: quiet.sections[0].id) != .localEdit)
        guard case .needsClaude(let reasons) = BarEditPlanner.finish(plan, project: quiet) else { Issue.record("offered"); return }
        #expect(reasons == [BarEditPlanner.nothingChanges])
    }

    // MARK: Claude's instructions

    @Test func claudeIsToldHowToAddAnInstrumentForTheseBars() throws {
        let project = try Self.song()
        #expect(BarEditTask.instructions.contains("melody N <id>") && BarEditTask.instructions.contains("setInstrument, setKit"))
        #expect(BarEditTask.instructions.contains("never setScale"))
        guard case .text(let content)? = try BarEditTask.content(Self.input(project, Self.ambient)).first else { Issue.record("no text"); return }
        #expect(content.contains("new melody track: melody 1"), "\(content)")
    }
}
