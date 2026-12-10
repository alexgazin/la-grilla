import Foundation
import Testing
@testable import MusicDomain

/// Build 57 · words: bar edits in words (mood words), lyrics → form, rhymes and syllables,
/// explain my song, the arrangement doctor, mixing in words, words for sharing.
enum WordsFixture {
    /// Verse (C Am F G) + Chorus (F G C Am), 4 bars each, drums in the verse, a bass track.
    static func song() throws -> Project {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        let chords = [Chord(root: 5), Chord(root: 7), Chord(root: 0), Chord(root: 9, quality: .minor)].map { BackingEditor.ChordSlot($0, beats: 4) }
        try BackingEditor.writeChords(chords, sectionID: project.sections[1].id, fill: true, in: &project)
        try project.validate()
        return project
    }

    static func chords(_ project: Project, bars: Range<Int>) -> [String] {
        Arrangement.harmony(project, section: Section(name: "x", start: bars.lowerBound * barTicks, length: bars.count * barTicks)).map(\.chord.symbol)
    }

    static func decode<T: ClaudeTask>(_ task: T.Type, _ plan: T.Plan, _ input: T.Input) throws -> ClaudeTaskResult<T.Output> {
        try ClaudePipeline.decode(task, data: try ClaudePipeline.envelope(plan), input: input).0
    }
}

struct Build57WordsBarEditTests {
    @Test func moodChordsFollowTheParallelMinorAndBack() {
        let f = Chord(root: 5), am = Chord(root: 9, quality: .minor), g7 = Chord(root: 7, quality: .seventh), c = Chord(root: 0)
        #expect(MoodHarmony.mapped(f, mood: .darker, keyRoot: 0, minor: false)?.symbol == "Fm")
        #expect(MoodHarmony.mapped(am, mood: .darker, keyRoot: 0, minor: false)?.symbol == "A♭")
        #expect(MoodHarmony.mapped(g7, mood: .darker, keyRoot: 0, minor: false)?.symbol == "Gm7")
        #expect(MoodHarmony.mapped(c, mood: .darker, keyRoot: 0, minor: false) == nil, "The tonic stays")
        #expect(MoodHarmony.mapped(Chord(root: 5, quality: .minor), mood: .brighter, keyRoot: 0, minor: false)?.symbol == "F")
        #expect(MoodHarmony.mapped(Chord(root: 8), mood: .brighter, keyRoot: 0, minor: false)?.symbol == "Am")
        #expect(MoodHarmony.mapped(Chord(root: 7, quality: .m7), mood: .brighter, keyRoot: 0, minor: false)?.symbol == "G7")
        // A minor: the harmonic-minor V gets darker; VI is already the key's own chord.
        #expect(MoodHarmony.mapped(Chord(root: 4), mood: .darker, keyRoot: 9, minor: true)?.symbol == "Em")
        #expect(MoodHarmony.mapped(Chord(root: 5), mood: .brighter, keyRoot: 9, minor: true) == nil)
        // A slash bass that no longer fits is dropped; the chord stays valid.
        let slash = try! Chord.parse("F/A")
        let darker = MoodHarmony.mapped(slash, mood: .darker, keyRoot: 0, minor: false)
        #expect(darker?.symbol == "Fm" && (try? darker?.validate()) != nil)
    }

    @Test func darkerOnSelectedBarsChangesOnlyThem() throws {
        let project = try WordsFixture.song()
        for text in ["make it darker", "сделай мрачнее"] {
            let plan = SongEditParser.plan(text, project: project, bars: 0..<4)
            #expect(plan.isApplicable, "\(text): \(plan.problems)")
            #expect(plan.operations.map(\.kind) == [.darker] && plan.operations.first?.bars == 0..<4)
            let edited = try SongEditor.apply(plan, to: project)
            #expect(WordsFixture.chords(edited, bars: 0..<4) == ["C", "A♭", "Fm", "Gm"], "\(text)")
            #expect(WordsFixture.chords(edited, bars: 4..<8) == WordsFixture.chords(project, bars: 4..<8), "The chorus keeps its chords")
            let drums = project.tracks.firstIndex { $0.role == .drums }!
            #expect(Compiler.notes(edited).filter { $0.track == drums } == Compiler.notes(project).filter { $0.track == drums })
            // Brighter brings the verse back.
            let back = SongEditParser.plan("светлее", project: edited, bars: 0..<4)
            #expect(back.isApplicable)
            #expect(WordsFixture.chords(try SongEditor.apply(back, to: edited), bars: 0..<4) == ["C", "Am", "F", "G"])
        }
    }

    @Test func tensionWritesTheDominantAndARiser() throws {
        let project = try WordsFixture.song()
        let plan = SongEditParser.plan("больше напряжения", project: project, bars: 0..<4)
        #expect(plan.isApplicable && plan.operations.first?.kind == .tension && plan.operations.first?.bars == 3..<4)
        let edited = try SongEditor.apply(plan, to: project)
        #expect(WordsFixture.chords(edited, bars: 3..<4) == ["G7sus4", "G7"])
        #expect(WordsFixture.chords(edited, bars: 0..<3) == ["C", "Am", "F"])
        #expect(edited.sections[0].transition?.fill == .riser, "A riser into the chorus")
        #expect(edited.sections[1].transition == nil)
        let rows = MoodHarmony.rows(MoodHarmony.changes(.tension, bars: 0..<4, project: project))
        #expect(rows.count == 2)
        // English and a selection that ends inside a part: no riser.
        let inside = try SongEditor.apply(SongEditParser.plan("more tension", project: project, bars: 0..<2), to: project)
        #expect(WordsFixture.chords(inside, bars: 1..<2) == ["G7sus4", "G7"] && inside.sections[0].transition == nil)
    }

    @Test func theSelectionLimitsEveryEdit() throws {
        let project = try WordsFixture.song()
        let outside = SongEditParser.plan("remove the hats in bars 6-7", project: project, bars: 0..<4)
        #expect(!outside.isApplicable && outside.problems.contains { $0.reason == .missing })
        let sparser = SongEditParser.plan("sparser hats", project: project, bars: 1..<3)
        #expect(sparser.isApplicable && sparser.operations.allSatisfy { $0.bars == 1..<3 })
        let fill = SongEditParser.plan("add a fill", project: project, bars: 0..<4)
        #expect(fill.isApplicable && fill.operations.first?.bars == 3..<4, "A fill goes at the end of the selection")
        let locked: Project = { var p = project; p.tracks[0].locked = true; return p }()
        #expect(!SongEditParser.plan("darker", project: locked, bars: 0..<4).isApplicable, "Locked chords are kept")
        // Without a selection the parser behaves as before.
        #expect(SongEditParser.plan("remove the hats in bars 2-3", project: project).operations.first?.bars == 1..<3)
    }

    @Test func plannerTriesTheIPhoneFirst() throws {
        let project = try WordsFixture.song()
        guard case .ready(let candidate, let rows, _, _) = BarEditPlanner.local("darker", project: project, bars: 0...3) else { Issue.record("not ready"); return }
        #expect(!rows.isEmpty && rows[0].contains("→"))
        #expect(candidate.revision == project.revision && candidate.id == project.id)
        guard case .needsClaude = BarEditPlanner.local("make it sound like a sunset over the sea", project: project, bars: 0...3) else { Issue.record("expected Claude"); return }
    }

    @Test func claudeAnswersStayInsideTheSelection() throws {
        let project = try WordsFixture.song()
        let input = BarEditTask.Input(project: project, bars: 0...1, text: "jazzier", language: "en")
        let plan = BarEditPlan(explanation: "Jazzier chords.", actions: [
            SongAction(kind: "setChords", fromBar: 1, toBar: 2, value: "Dm7 4, H7 4, G7 4"),
            SongAction(kind: "setEnergy", part: 2, value: "dense"),
            SongAction(kind: "setTempo", amount: 140),
            SongAction(kind: "setEnergy", part: 1, value: "dense"),
            SongAction(kind: "explode"),
        ])
        let result = try WordsFixture.decode(BarEditTask.self, plan, input)
        #expect(WordsFixture.chords(result.output.project, bars: 0..<2) == ["Dm7", "G7"])
        #expect(WordsFixture.chords(result.output.project, bars: 2..<8) == WordsFixture.chords(project, bars: 2..<8))
        #expect(result.output.project.bpm == project.bpm && result.output.project.sections.allSatisfy { $0.backing?.energy == nil })
        #expect(result.repairs.contains { $0.contains("H7") })
        #expect(result.repairs.count >= 4, "\(result.repairs)")
        try result.output.project.validate()
        // Nothing usable is an error, not an empty preview.
        #expect(throws: (any Error).self) { try WordsFixture.decode(BarEditTask.self, BarEditPlan(explanation: "", actions: [SongAction(kind: "setTempo", amount: 90)]), input) }
        // A transition is allowed at the selection's end.
        let ending = try WordsFixture.decode(BarEditTask.self, BarEditPlan(explanation: "", actions: [SongAction(kind: "addTransition", part: 1, value: "fill-crash")]), BarEditTask.Input(project: project, bars: 2...3, text: "fill", language: "en"))
        #expect(ending.output.project.sections[0].transition != nil)
    }

    @Test func offlineAndFixturePlans() throws {
        let project = try WordsFixture.song()
        let input = BarEditTask.Input(project: project, bars: 0...3, text: "denser, fill at the end", language: "en")
        let offline = try #require(BarEditTask.offlinePlan(input))
        #expect(offline.actions.contains { $0.kind == "setEnergy" && $0.value == "dense" } && offline.actions.contains { $0.kind == "addTransition" })
        let applied = try BarEditTask.result(offline, input: input)
        #expect(applied.output.project.sections[0].backing?.energy == .dense)
        #expect(BarEditTask.offlinePlan(BarEditTask.Input(project: project, bars: 0...3, text: "zzz", language: "en")) == nil)
        let fixture = try WordsFixture.decode(BarEditTask.self, BarEditTask.fixturePlan(input), input)
        try fixture.output.project.validate()
        #expect(String(data: try ClaudePipeline.body(BarEditTask.self, input: input, model: .best), encoding: .utf8)?.contains("Selected bars: 1–4") == true)
    }
}

struct Build57WordsLyricsFormTests {
    static let lyrics = """
    Morning light on empty streets
    I keep the time with open hands

    Hold the line, hold the line
    We are the sound of the tide

    Paper boats along the river
    Carry every word I said

    Hold the line, hold the line
    We are the sound of the tide

    Silver rain and quiet thunder
    Nothing else but you and me
    One more night to find the answer
    One more song to set us free

    Hold the line, hold the line
    We are the sound of the tide
    """

    @Test func stanzasRepeatsAndSyllablesMakeTheForm() {
        let plan = LyricsForm.offline(Self.lyrics, project: Project.demo())
        #expect(plan.sections.map(\.role) == ["verse", "chorus", "verse", "chorus", "bridge", "chorus"])
        #expect(plan.sections[0].name == "Verse 1" && plan.sections[2].name == "Verse 2" && plan.sections[1].name == "Chorus")
        #expect(plan.sections.allSatisfy { [4, 8, 16].contains($0.bars) })
        #expect(plan.sections[4].bars >= plan.sections[0].bars, "The four-line bridge is longer")
        #expect(plan.sections[1].firstLine == 3 && plan.sections[1].lastLine == 4)
        #expect(plan.title == "Hold the line, hold the line")
        #expect(LyricsForm.bars(forSyllables: 7) == 4 && LyricsForm.bars(forSyllables: 30) == 8 && LyricsForm.bars(forSyllables: 60) == 16)
    }

    @Test func replacingTheFormKeepsTheWordsExactly() throws {
        let project = Project.demo()
        let input = LyricsFormTask.Input(text: Self.lyrics, project: project, mode: .replace, language: "en")
        let result = try LyricsFormTask.result(try #require(LyricsFormTask.offlinePlan(input)), input: input)
        let song = result.output.project
        try song.validate()
        #expect(song.sections.count == 6)
        let original = Set(LyricsForm.lines(Self.lyrics))
        #expect(song.sections.allSatisfy { ($0.lyrics ?? "").split(separator: "\n").allSatisfy { original.contains(String($0)) } })
        #expect(song.sections[1].lyrics == "Hold the line, hold the line\nWe are the sound of the tide")
        #expect(!BackingEditor.chordSlots(song, sectionID: song.sections[1].id).isEmpty)
        #expect(result.output.parts[3].repeats == false && result.output.parts.count == 6)
    }

    @Test func badPlansAreRepaired() throws {
        let project = Project.demo()
        let chords = [BackingPlan.ChordStep(symbol: "Am", beats: 4), BackingPlan.ChordStep(symbol: "H7", beats: 4)]
        func part(_ name: String, _ role: String, _ first: Int, _ last: Int, bars: Int) -> LyricsFormPlan.Part {
            LyricsFormPlan.Part(name: name, role: role, firstLine: first, lastLine: last, bars: bars, chords: chords, rhythm: "nope", bass: "held", texture: "pad", energy: "calm")
        }
        let plan = LyricsFormPlan(explanation: "x", title: "  Tide  ", sections: [
            part("Intro", "intro", 0, 0, bars: 4),
            part("Verse", "verse", 1, 2, bars: 20),
            part("Chorus", "refrain", 5, 6, bars: 8),     // lines 3–4 uncovered, unknown role
            part("Chorus", "chorus", 5, 6, bars: 8),      // the chorus again, same lines
            part("Verse 2", "verse", 6, 99, bars: 8),     // overlaps and runs past the end
        ])
        let result = try LyricsForm.candidate(plan, text: Self.lyrics, project: project, mode: .replace)
        try result.project.validate()
        #expect(result.repairs.contains { $0.contains("H7") })
        #expect(result.repairs.contains { $0.contains("20") || $0.contains("16") })
        #expect(result.repairs.count >= 4, "\(result.repairs)")
        #expect(result.parts[1].lines == 4, "Uncovered lines 3–4 joined the verse")
        #expect(result.parts[3].repeats)
        #expect(result.parts[4].firstLine == LyricsForm.lines(Self.lyrics)[6], "Overlap moved to the next free line")
        #expect(result.project.sections.last?.lyrics?.hasSuffix("We are the sound of the tide") == true, "Every line belongs to a part")
        #expect(result.title == "Tide")
    }

    @Test func attachingKeepsTheSongsParts() throws {
        let project = try WordsFixture.song()
        let input = LyricsFormTask.Input(text: Self.lyrics, project: project, mode: .attach, language: "en")
        let result = try LyricsFormTask.result(try #require(LyricsFormTask.offlinePlan(input)), input: input)
        #expect(result.output.project.sections.count == project.sections.count)
        #expect(result.output.project.sections[0].lyrics?.hasPrefix("Morning light") == true)
        #expect(result.output.project.sections[1].lyrics?.hasSuffix("We are the sound of the tide") == true, "Extra stanzas join the last part")
        #expect(result.repairs.contains { $0.contains("2") })
        #expect(WordsFixture.chords(result.output.project, bars: 0..<4) == WordsFixture.chords(project, bars: 0..<4), "Written chords stay")
        let fixture = try WordsFixture.decode(LyricsFormTask.self, LyricsFormTask.fixturePlan(input), input)
        try fixture.output.project.validate()
        #expect(LyricsFormTask.profile.scopes == [.music, .lyrics])
    }
}

struct Build57WordsRhymeTests {
    @Test func endingsRhymeInBothLanguages() {
        for (a, b) in [("streets", "beats"), ("night", "light"), ("time", "rhyme"), ("hands", "stands"), ("day", "away"), ("fire", "desire"),
                       ("любовь", "кровь"), ("мечты", "цветы"), ("окно", "давно"), ("глаза", "слеза"), ("я", "моя")] {
            #expect(RhymeCheck.rhymes(a, b), "\(a) / \(b): \(RhymeCheck.ending(a)) \(RhymeCheck.ending(b))")
        }
        for (a, b) in [("мама", "ручка"), ("night", "day"), ("streets", "hands"), ("love", "love")] {
            #expect(!RhymeCheck.rhymes(a, b), "\(a) / \(b)")
        }
        #expect(RhymeCheck.scheme(["Morning light on empty streets,", "I keep the time with open hands", "We dance along the beats", "", "Nobody stands"]) == ["A", "B", "A", "", "B"])
        #expect(RhymeCheck.offlineRhymes(for: "night").contains("light"))
        #expect(RhymeCheck.offlineRhymes(for: "любовь").contains("вновь"))
    }

    @Test func syllablesAgainstTheMelodyOrTheBars() throws {
        var project = Project.demo()
        try project.addMelody()
        let melody = project.tracks.count - 1
        let pattern = project.tracks[melody].clips[0].patternID
        let index = project.patterns.firstIndex { $0.id == pattern }!
        project.patterns[index].notes = (0..<16).map { NoteEvent(tick: $0 * 960, duration: 480, pitch: 64) }
        #expect(SyllableFit.target(project, sectionID: project.sections[0].id) == 16)
        project.patterns[index].notes = []
        #expect(SyllableFit.target(project, sectionID: project.sections[0].id) == 24, "4 bars × 6")
        let lines = SyllableFit.lines("Morning light on empty streets\nI keep the time with open hands\n\nWe dance", total: 17)
        #expect(lines.map(\.target) == [6, 6, 5])
        #expect(lines[0].syllables == 7 && lines[0].difference == 1 && !lines[0].fits)
        #expect(Syllables.count("лю-бовь моя") == 4)
    }

    @Test func claudesRhymesAreRecountedHere() throws {
        let input = RhymeTask.Input(stanza: ["Morning light on empty streets", "I keep the time with open hands"], line: 0, word: "streets", target: 8, language: "en")
        let plan = RhymePlan(rhymes: ["beats", "hands", "Beats", "two words", "streets", " sheets "], lines: [
            .init(text: "We dance along the quiet beats", note: "rhymes"),
            .init(text: "Morning light on empty streets", note: "copy"),
            .init(text: "And the sea goes on forever and ever and ever more", note: "long"),
        ])
        let result = try WordsFixture.decode(RhymeTask.self, plan, input)
        #expect(result.output.words.map(\.word) == ["beats", "sheets", "hands"], "Rhymes first, duplicates and the word itself dropped")
        #expect(result.output.words.last?.matches == false)
        #expect(result.output.lines.count == 2, "The stanza's own line is not a suggestion")
        #expect(result.output.lines[0].fits && result.output.lines[0].rhymes)
        #expect(!result.output.lines[1].fits)
        #expect(result.repairs.count == 2)
        #expect(RhymeTask.profile.scopes == [.lyrics] && RhymeTask.profile.tier == .light)
        let offline = try #require(RhymeTask.offlinePlan(input))
        #expect(offline.rhymes.contains("beats") && offline.lines.isEmpty)
        _ = try WordsFixture.decode(RhymeTask.self, RhymeTask.fixturePlan(input), input)
    }
}

struct Build57WordsExplainTests {
    @Test func theSongIsExplainedOnThisIPhone() throws {
        var project = try WordsFixture.song()
        project.patterns[0].chords[2].chord = Chord(root: 5, quality: .minor)   // Fm: borrowed in C major
        project.sections[0].transition = SongActionResolver.transition("fill-crash")
        for level in ExplainLevel.allCases {
            let plan = SongExplainer.offline(project, level: level)
            #expect(!plan.summary.isEmpty && plan.parts.count == 2)
            #expect(plan.moments.contains { $0.bar == 3 && $0.text.contains("Fm") })
            #expect(plan.moments.contains { $0.bar == 4 }, "The fill at the end of the verse")
        }
        #expect(SongExplainer.offline(project, level: .musician).parts[0].text.hasPrefix("I–vi–iv–V"))
        #expect(SongExplainer.borrowed(project).map(\.chord.symbol) == ["Fm"])
        let input = ExplainTask.Input(project: project, level: .musician, language: "en")
        let offline = try ExplainTask.result(try #require(ExplainTask.offlinePlan(input)), input: input)
        #expect(offline.output.parts.count == 2)
        let fixture = try WordsFixture.decode(ExplainTask.self, ExplainTask.fixturePlan(input), input)
        try fixture.output.suggestions.forEach { try $0.candidate.validate() }
    }

    @Test func badExplanationsAreFiltered() throws {
        let project = try WordsFixture.song()
        let input = ExplainTask.Input(project: project, level: .simple, language: "en")
        let plan = ExplainPlan(summary: " A calm song. ", parts: [.init(part: 1, text: "Home."), .init(part: 9, text: "No such part"), .init(part: 1, text: "Again")],
                               moments: [.init(bar: 5, text: "Chorus"), .init(bar: 99, text: "Past the end")],
                               suggestions: [.init(text: "Louder chorus", action: SongAction(kind: "setEnergy", part: 2, value: "loud")),
                                             .init(text: "", action: SongAction(kind: "addOutro")),
                                             .init(text: "Bogus", action: SongAction(kind: "teleport"))])
        let result = try WordsFixture.decode(ExplainTask.self, plan, input)
        #expect(result.output.summary == "A calm song.")
        #expect(result.output.parts.map(\.text) == ["Home."])
        #expect(result.output.moments.map(\.bar) == [5] && result.output.moments[0].part == 1)
        #expect(result.output.suggestions.count == 1 && result.output.suggestions[0].action.kind == "addOutro")
        #expect(result.output.suggestions[0].candidate.sections.count == 3)
        #expect(result.repairs.count == 4, "\(result.repairs)")
        #expect(throws: (any Error).self) { try WordsFixture.decode(ExplainTask.self, ExplainPlan(summary: " ", parts: [], moments: [], suggestions: []), input) }
    }
}

struct Build57WordsDoctorTests {
    @Test func formAnalysisFindsRepeatsFlatChorusesAndEndings() throws {
        var project = Project.demo()
        try SectionEditing.duplicate(project.sections[0].id, name: "Chorus", in: &project)
        try SectionEditing.duplicate(project.sections[1].id, name: "Verse 2", in: &project)
        let report = FormAnalysis.analyze(project)
        #expect(report.roles == ["verse", "chorus", "verse"] && report.energy.count == 3)
        let kinds = report.findings.map(\.kind)
        #expect(kinds.contains("repeat") && kinds.contains("noOutro") && kinds.contains("noLeadIn") && kinds.contains("sameEnergy"))
        let repeated = try #require(report.findings.first { $0.kind == "repeat" })
        #expect(repeated.part == 2 && repeated.actions.contains { $0.kind == "setEnergy" && $0.value == "dense" })
        // Every fix applies, and applying them all is one valid song.
        var fixed = project
        let all = report.findings.flatMap(\.actions)
        #expect(SongActionResolver.apply(all, to: &fixed).isEmpty)
        try fixed.validate()
        let after = FormAnalysis.analyze(fixed)
        #expect(!after.findings.contains { $0.kind == "noOutro" } && after.energy[1] > after.energy[0])
    }

    @Test func doctorAnswersAreChecked() throws {
        let project = try WordsFixture.song()
        let input = DoctorTask.Input(project: project, language: "en")
        let plan = DoctorPlan(verdict: "Solid.", energy: [.init(part: 1, level: 9), .init(part: 7, level: 3)], findings: [
            .init(part: 2, severity: "urgent", text: "The chorus needs a lift.", actions: [SongAction(kind: "setEnergy", part: 2, value: "dense"), SongAction(kind: "setEnergy", part: 2, value: "huge")]),
            .init(part: 5, severity: "tip", text: "No such part.", actions: []),
            .init(part: 0, severity: "important", text: "End it.", actions: [SongAction(kind: "addOutro")]),
        ])
        let result = try WordsFixture.decode(DoctorTask.self, plan, input)
        #expect(result.output.energy.count == 2 && result.output.energy[0] == 5)
        #expect(result.output.findings.map(\.text) == ["End it.", "The chorus needs a lift."])
        #expect(result.output.findings[1].severity == .tip && result.output.findings[1].actions.count == 1)
        #expect(result.repairs.count == 6, "\(result.repairs)")
        let offline = try DoctorTask.result(try #require(DoctorTask.offlinePlan(input)), input: input)
        #expect(offline.output.energy == FormAnalysis.analyze(project).energy)
        let fixture = try WordsFixture.decode(DoctorTask.self, DoctorTask.fixturePlan(input), input)
        var fixed = project
        #expect(SongActionResolver.apply(fixture.output.findings.flatMap(\.actions), to: &fixed).isEmpty)
        try fixed.validate()
    }
}

struct Build57WordsMixTests {
    @Test func mixWordsInEnglishAndRussian() throws {
        let project = Project.demo()
        #expect(MixWords.parse("drums quieter, more space", project: project) == [SongAction(kind: "trackGain", value: "drums", amount: -3), SongAction(kind: "masterTweak", value: "moreSpace")])
        #expect(MixWords.parse("бас громче, аккорды левее", project: project) == [SongAction(kind: "trackGain", value: "bass", amount: 3), SongAction(kind: "trackPan", value: "chords", amount: -0.3)])
        #expect(MixWords.parse("drums and bass much louder", project: project) == [SongAction(kind: "trackGain", value: "drums", amount: 6), SongAction(kind: "trackGain", value: "bass", amount: 6)])
        #expect(MixWords.parse("chords a bit quieter", project: project) == [SongAction(kind: "trackGain", value: "chords", amount: -1.5)])
        #expect(MixWords.parse("bass louder by 2 dB", project: project) == [SongAction(kind: "trackGain", value: "bass", amount: 2)])
        #expect(MixWords.parse("выключи лимитер", project: project) == [SongAction(kind: "setLimiter", value: "off")])
        #expect(MixWords.parse("теплее и суше", project: project) == [SongAction(kind: "masterTweak", value: "warmer"), SongAction(kind: "masterTweak", value: "drier")])
        #expect(MixWords.parse("ярче", project: project) == [SongAction(kind: "masterTweak", value: "brighter")])
        #expect(MixWords.parse("louder", project: project) == [SongAction(kind: "masterTweak", value: "louder")])
        #expect(MixWords.parse("hall reverb", project: project) == [SongAction(kind: "setSpace", value: "hall")])
        let unknown = MixWords.understand("melody louder, make it sparkle", project: project)
        #expect(unknown.actions.isEmpty && unknown.unknown.count == 2, "No melody track; 'sparkle' is not a mix word")
        var mixed = project
        #expect(SongActionResolver.apply(MixWords.parse("drums quieter, chords left, wider, limiter on, more space", project: project), to: &mixed).isEmpty)
        try mixed.validate()
        #expect(mixed.tracks[1].gain == project.tracks[1].gain - 3 && mixed.masterFX?.limiter == true)
    }

    @Test func claudesMixAnswerIsLimitedToTheMixer() throws {
        let project = Project.demo()
        let input = MixWordsTask.Input(text: "drums way down", project: project, language: "en")
        let plan = MixWordsPlan(explanation: "Drums down.", actions: [
            SongAction(kind: "trackGain", value: "drums", amount: -12), SongAction(kind: "setEnergy", part: 1, value: "calm"),
            SongAction(kind: "trackGain", value: "melody", amount: 2), SongAction(kind: "trackPan", value: "chords", amount: -3),
        ])
        let result = try WordsFixture.decode(MixWordsTask.self, plan, input)
        #expect(result.output.actions.map(\.kind) == ["trackGain", "trackPan"])
        #expect(result.output.project.tracks[1].gain == project.tracks[1].gain - 6 && result.output.project.tracks[0].pan == -1)
        #expect(result.output.project.sections == project.sections, "The music is untouched")
        #expect(result.repairs.count == 3, "\(result.repairs)")
        #expect(throws: (any Error).self) { try WordsFixture.decode(MixWordsTask.self, MixWordsPlan(explanation: "", actions: [SongAction(kind: "addOutro")]), input) }
        #expect(MixWordsTask.offlinePlan(input)?.actions == [SongAction(kind: "trackGain", value: "drums", amount: -3)])
        _ = try WordsFixture.decode(MixWordsTask.self, MixWordsTask.fixturePlan(input), input)
    }
}

struct Build57WordsPublishTests {
    @Test func hashtagsAreNormalized() {
        let tags = PublishWords.normalize(["handpan", "#ambient music", "#Handpan", "", "#123", "##lo-fi", "#" + String(repeating: "a", count: 40)] + (1...20).map { "tag\($0)" })
        #expect(Array(tags.prefix(3)) == ["#handpan", "#ambientmusic", "#lofi"])
        #expect(tags.count == 12 && tags.allSatisfy { $0.hasPrefix("#") && $0.count <= 30 && !$0.contains(" ") })
        #expect(Set(tags.map { $0.lowercased() }).count == tags.count)
    }

    @Test func wordsForSharingOnlineAndOffline() throws {
        var project = Project.demo()
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &project)
        for language in ["en", "ru"] {
            let plan = PublishWords.offline(project, language: language)
            #expect(plan.titles.count >= 3 && !plan.description.isEmpty && plan.hashtags.contains("#handpan"))
            #expect(plan.description.contains("La Grilla") && plan.description.contains("BPM"))
        }
        let input = PublishTask.Input(project: project, language: "en")
        let result = try WordsFixture.decode(PublishTask.self, PublishTask.fixturePlan(input), input)
        #expect(result.output.titles == ["Low Tide", "Open Hands"])
        #expect(result.output.hashtags == ["#handpan", "#ambientmusic", "#lagrilla"])
        #expect(!result.repairs.isEmpty)
        let saved = try PublishWords.apply(description: result.output.description, hashtags: result.output.hashtags, language: "en", title: "Low Tide", to: project)
        #expect(saved.name == "Low Tide" && saved.publishing?.hashtags.count == 3)
        try saved.validate()
        // Lyrics go only with the lyrics task.
        var withWords = project
        withWords.sections[0].lyrics = "Secret words"
        let plain = String(data: try ClaudePipeline.body(PublishTask.self, input: PublishTask.Input(project: withWords, language: "en"), model: .fast), encoding: .utf8) ?? ""
        let lyrical = String(data: try ClaudePipeline.body(PublishLyricsTask.self, input: PublishTask.Input(project: withWords, language: "en"), model: .fast), encoding: .utf8) ?? ""
        #expect(!plain.contains("Secret words") && lyrical.contains("Secret words"))
        #expect(PublishLyricsTask.profile.scopes.contains(.lyrics) && !PublishTask.profile.scopes.contains(.lyrics))
        let empty = PublishWords.result(PublishPlan(titles: [" ", "\"\""], description: String(repeating: "x", count: 700), hashtags: []), project: project, language: "ru")
        #expect(!empty.0.titles.isEmpty && empty.0.description.count == 500 && empty.1.count == 2)
        #expect(PublishWords.shareText(title: "Low Tide", description: "Calm.", hashtags: ["#a", "#b"]) == "Low Tide\n\nCalm.\n\n#a #b")
    }
}
