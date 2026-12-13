import Foundation
import Testing
@testable import MusicDomain

/// Build 57 · learning and documents: the rhythm trainer, the harmony teacher, chords from a
/// photo and the band sheet (with the MusicXML improvements).
private func song(_ symbols: [String], keyRoot: Int = 0, minor: Bool = false, name: String = "Secret title") throws -> Project {
    var project = Project(name: name, bars: max(1, symbols.count))
    project.keyRoot = keyRoot; project.minor = minor
    project.patterns[0].chords = try symbols.enumerated().map { ChordEvent(tick: $0.offset * barTicks, chord: try Chord.parse($0.element)) }
    try project.validate()
    return project
}

private func roundTrip<T: ClaudeTask>(_ task: T.Type, _ plan: T.Plan, _ input: T.Input) throws -> ClaudeTaskResult<T.Output> {
    try ClaudePipeline.decode(task, data: try ClaudePipeline.envelope(plan), input: input).0
}

struct Build57RhythmTrainerTests {
    @Test func theLibraryIsValidAndTheBellIsTwoTwoOneTwoTwoTwoOne() throws {
        #expect(RhythmLibrary.exercises.count >= 9)
        for exercise in RhythmLibrary.exercises { try exercise.validate() }
        #expect(Set(RhythmLibrary.exercises.map(\.id)).count == RhythmLibrary.exercises.count)
        let bell = try #require(RhythmLibrary.exercise("bell-12-8"))
        #expect(bell.grid == 12 && bell.stepTicks == 320)
        #expect(bell.strokes.map(\.step) == [0, 2, 4, 5, 7, 9, 11])
        let gaps = zip(bell.strokes.map(\.step), bell.strokes.map(\.step).dropFirst() + [12]).map { $1 - $0 }
        #expect(gaps == [2, 2, 1, 2, 2, 2, 1])
        #expect(RhythmLibrary.exercise("three-three-two")?.lane == "D··T··T·D··T··T·")
        #expect(RhythmLibrary.exercise("groove-a")?.lane.contains(" | ") == true)
        #expect(RhythmLibrary.exercise("groove-a")?.strokes.contains { $0.kind == .ghost } == true)
    }

    @Test func perfectTimingEarnsThreeStars() {
        let exercise = RhythmLibrary.exercise("maqsum")!
        let hits = RhythmScorer.expected(exercise, bpm: 90, passes: 2).map { RhythmHit(time: $0.time, kind: $0.stroke.kind.surface) }
        let score = RhythmScorer.score(exercise, hits: hits, bpm: 90, passes: 2)
        #expect(score.good == exercise.strokes.count * 2 && score.close == 0 && score.missed == 0 && score.extra == 0 && score.wrongStroke == 0)
        #expect(score.stars == 3 && score.percent == 100 && score.tendency == .steady)
        #expect(score.perStep.count == exercise.strokes.count * 2 && score.perStep.allSatisfy { $0 == 0 })
        #expect(RhythmCoach.tip(score) == "Steady and on time. Try it faster.")
    }

    @Test func lateTouchesShowATendencyAndLatencyIsTakenOff() {
        let exercise = RhythmLibrary.exercise("dum-tak")!
        let late = RhythmScorer.expected(exercise, bpm: 80, passes: 2).map { RhythmHit(time: $0.time + 0.030, kind: $0.stroke.kind) }
        let score = RhythmScorer.score(exercise, hits: late, bpm: 80, passes: 2)
        #expect(score.tendency == .late && abs(score.meanOffsetMs - 30) < 0.5 && score.good == 8)
        #expect(RhythmCoach.tip(score).hasPrefix("You are a little late (30 ms)"))
        let compensated = RhythmScorer.score(exercise, hits: late, bpm: 80, latencyMs: 30, passes: 2)
        #expect(compensated.tendency == .steady && abs(compensated.meanOffsetMs) < 0.5)
        let early = RhythmScorer.score(exercise, hits: late.map { RhythmHit(time: $0.time - 0.090, kind: $0.kind) }, bpm: 80, passes: 2)
        #expect(early.tendency == .early && early.close == 8 && early.stars < 3)
    }

    @Test func missedExtraAndSwappedStrokesAreCounted() {
        let exercise = RhythmLibrary.exercise("three-three-two")!
        let hits = RhythmScorer.fixtureHits(exercise, bpm: 84, passes: 2)
        let score = RhythmScorer.score(exercise, hits: hits, bpm: 84, passes: 2)
        #expect(score.missed == 1 && score.extra == 1 && score.wrongStroke == 1 && score.close == 1 && score.good == 10)
        #expect(score.perStep[2] == nil && score.extraTimes.count == 1)
        #expect(score.stars < 3)
        #expect(RhythmScorer.score(exercise, hits: hits, bpm: 84, passes: 2) == score, "Fixture hits are deterministic")
        // A hit far from every stroke is extra, never matched.
        let far = RhythmScorer.score(exercise, hits: [RhythmHit(time: 0.09 + exercise.stepSeconds(bpm: 84))], bpm: 84)
        #expect(far.hit == 0 && far.extra == 1 && far.missed == exercise.strokes.count && far.stars == 0)
        #expect(RhythmCoach.tip(RhythmScorer.score(exercise, hits: [], bpm: 84)).hasPrefix("Nothing was heard"))
    }

    @Test func ghostStrokesAreOptionalAndTicksWork() {
        let exercise = RhythmLibrary.exercise("groove-a")!
        let bpm = 80.0
        let hits = RhythmScorer.expected(exercise, bpm: bpm).filter { $0.stroke.kind != .ghost }
            .map { RhythmHit(tick: $0.stroke.step * exercise.stepTicks, bpm: bpm, kind: $0.stroke.kind.surface) }
        let score = RhythmScorer.score(exercise, hits: hits, bpm: bpm)
        #expect(score.missed == 0 && score.stars == 3, "Leaving out the ghost is fine")
        #expect(score.perStep.enumerated().filter { $0.element == nil }.allSatisfy { score.optional[$0.offset] })
        // Ticks and seconds agree.
        #expect(abs(RhythmHit(tick: ppq, bpm: 120).time - 0.5) < 1e-9)
    }

    @Test func progressKeepsTheBestStarsAndTheLastTempo() throws {
        let exercise = RhythmLibrary.exercise("saidi")!
        var progress = RhythmProgress()
        #expect(progress.tempo(for: exercise) == exercise.defaultTempo && progress.stars("saidi") == 0)
        let perfect = RhythmScorer.score(exercise, hits: RhythmScorer.expected(exercise, bpm: 80).map { RhythmHit(time: $0.time) }, bpm: 80)
        progress.record(perfect, exercise: exercise, bpm: 80)
        progress.record(RhythmScorer.score(exercise, hits: [], bpm: 92), exercise: exercise, bpm: 92)
        #expect(progress.stars("saidi") == 3 && progress.tempo(for: exercise) == 92)
        let decoded = try JSONDecoder().decode(RhythmProgress.self, from: JSONEncoder().encode(progress))
        #expect(decoded == progress)
    }

    @Test func theClickTakeCountsInAndGuides() throws {
        let exercise = RhythmLibrary.exercise("bell-12-8")!
        let plain = try RhythmClick.project(exercise, bpm: 70, passes: 3, guide: false)
        #expect(plain.length == (1 + 3 + 1) * barTicks && plain.bpm == 70)
        let countIn = plain.patterns[1].drums.filter { $0.tick < barTicks }
        #expect(countIn.count == 4 && countIn.allSatisfy { $0.pad == 5 } && countIn[0].velocity > countIn[1].velocity)
        let guided = try RhythmClick.project(exercise, bpm: 70, passes: 3, guide: true)
        #expect(guided.patterns[1].drums.count == plain.patterns[1].drums.count + exercise.strokes.count * 3)
        #expect(guided.patterns[1].drums.contains { $0.tick == barTicks + 5 * 320 }, "Step 5 of the 12-step grid")
        #expect(abs(RhythmClick.countInSeconds(bpm: 60) - 4) < 1e-9 && abs(RhythmClick.takeSeconds(exercise, bpm: 60, passes: 3) - 12) < 1e-9)
    }
}

struct Build57HarmonyTeacherTests {
    let degrees = HarmonyCourse.lesson("degrees")!

    @Test func levelsCoverTheCourse() {
        #expect(TeacherLevel.all.map(\.number) == [1, 2, 3, 4, 5])
        for level in TeacherLevel.all { #expect(level.lessons.count == level.lessonIDs.count && !level.lessons.isEmpty) }
        #expect(Set(TeacherLevel.all.flatMap(\.lessonIDs)) == Set(HarmonyCourse.lessons.map(\.id)))
        #expect(TeacherLevel.level(9).number == 5 && TeacherLevel.level(0).number == 1)
    }

    @Test func theRulesCheckDecidesTheVerdict() throws {
        let project = try song(["C", "F", "Am", "C"])
        let input = TeacherTask.Input(project: project, lesson: degrees, level: .level(1), language: "en")
        #expect(TeacherCheck.evaluate(project, rules: degrees.rules).verdict == .almost, "Three of four chords in place")
        let plan = TeacherPlan(verdict: "passed", praise: "Lovely!", feedback: [.init(bar: 3, text: "Am here is a soft vi."), .init(bar: 99, text: "Out of the song.")],
                               nextStep: "Make bar 3 a G.", hint: [SongAction(kind: "setChords", part: 1, value: "C 4, F 4, G 4, C 4"),
                                                                   SongAction(kind: "setChords", part: 1, value: "C 4, H7 4"),
                                                                   SongAction(kind: "setTempo", amount: 140)])
        let result = try roundTrip(TeacherTask.self, plan, input)
        let report = result.output
        #expect(report.verdict == .almost && report.answered == .passed)
        #expect(result.repairs.contains { $0.hasPrefix("The rules check decides the verdict") })
        #expect(report.feedback.map(\.bar) == [3] && report.feedback[0].part == 0)
        #expect(result.repairs.contains("A note about bar 99 was outside the song and was left out."))
        #expect(report.hints.count == 1, "H7 and a tempo change are refused")
        #expect(result.repairs.contains { $0.contains("setTempo") } && result.repairs.contains { $0.hasPrefix("Skipped:") })
        let candidate = report.hints[0].candidate
        try candidate.validate()
        #expect(TeacherCheck.evaluate(candidate, rules: degrees.rules).verdict == .passed)
        #expect(report.checks.count == 1 && !report.checks[0].met)
    }

    @Test func unknownVerdictsAndEmptyPraiseAreRepaired() throws {
        let project = try song(["C", "F", "G", "C"])
        let input = TeacherTask.Input(project: project, lesson: degrees, level: .level(1), language: "en")
        let result = try roundTrip(TeacherTask.self, TeacherPlan(verdict: "maybe", praise: "  ", feedback: [], nextStep: "", hint: []), input)
        #expect(result.output.verdict == .passed && result.output.answered == nil)
        #expect(result.repairs.contains("The verdict “maybe” is unknown; the rules check decides."))
        #expect(result.output.praise == "Every rule is met. Well done!")
    }

    @Test func theOfflineTeacherGivesOneTipPerFailedRuleAndAWorkingHint() throws {
        let empty = Project(name: "Blank", bars: 4)
        let input = TeacherTask.Input(project: empty, lesson: degrees, level: .level(1), language: "en")
        let plan = try #require(TeacherTask.offlinePlan(input))
        #expect(plan.verdict == "notYet" && plan.feedback.first?.bar == 1)
        #expect(plan.nextStep == "Write I – IV – V – I one after another, a bar each: C – F – G – C.")
        let result = try TeacherTask.result(plan, input: input)
        let hint = try #require(result.output.hints.first)
        #expect(hint.action.kind == "setChords" && hint.action.value == "C 4, F 4, G 4, C 4")
        #expect(degrees.rules.allSatisfy { $0.isMet(by: hint.candidate) })
        // A passed song points to the next lesson.
        let done = try TeacherTask.offlinePlan(.init(project: song(["C", "F", "G", "C"]), lesson: degrees, level: .level(1), language: "en"))
        #expect(done?.verdict == "passed" && done?.nextStep == "Next lesson: Home, away, tension." && done?.hint.isEmpty == true)
    }

    @Test func lessonChordsAreWrittenExactlyNotSnappedIntoTheKey() throws {
        // A major V in a minor key and a borrowed ♭VI in major are the point of these lessons.
        let minorLesson = HarmonyCourse.lesson("minor-key")!
        let cMinor = try song(["Cm", "Fm", "Gm", "Cm"], minor: true)
        let minorInput = TeacherTask.Input(project: cMinor, lesson: minorLesson, level: .level(3), language: "en")
        let minorResult = try TeacherTask.result(try #require(TeacherTask.offlinePlan(minorInput)), input: minorInput)
        let fix = try #require(minorResult.output.hints.first)
        #expect(minorLesson.rules.allSatisfy { $0.isMet(by: fix.candidate) })
        #expect(minorResult.output.feedback.contains { $0.bar == 3 && $0.text.contains("G") })
        let borrowed = HarmonyCourse.lesson("borrowed")!
        let cMajor = try song(["C", "F", "G", "C"])
        let borrowedInput = TeacherTask.Input(project: cMajor, lesson: borrowed, level: .level(4), language: "en")
        let borrowedResult = try TeacherTask.result(try #require(TeacherTask.offlinePlan(borrowedInput)), input: borrowedInput)
        let colour = try #require(borrowedResult.output.hints.first)
        #expect(borrowed.rules.allSatisfy { $0.isMet(by: colour.candidate) })
        // Inversions get a slash chord.
        let inversions = HarmonyCourse.lesson("inversions")!
        let inversionInput = TeacherTask.Input(project: cMajor, lesson: inversions, level: .level(5), language: "en")
        let inversion = try TeacherTask.result(try #require(TeacherTask.offlinePlan(inversionInput)), input: inversionInput)
        #expect(inversion.output.hints.first.map { inversions.rules.allSatisfy($0.candidate.validateRule) } == true)
    }

    @Test func lockedChordsRefuseHints() throws {
        var project = try song(["C", "F", "Am", "C"])
        project.tracks[0].locked = true
        let input = TeacherTask.Input(project: project, lesson: degrees, level: .level(1), language: "en")
        let result = try TeacherTask.result(try #require(TeacherTask.offlinePlan(input)), input: input)
        #expect(result.output.hints.isEmpty && result.repairs.contains { $0.hasPrefix("Skipped:") })
    }

    @Test func theFixtureAndTheRequestAreSound() throws {
        let project = try song(["C", "F", "Am", "C"])
        let input = TeacherTask.Input(project: project, lesson: degrees, level: .level(1), language: "ru", styleMemory: "Calm handpan")
        let result = try roundTrip(TeacherTask.self, TeacherTask.fixturePlan(input), input)
        #expect(result.output.verdict == .almost && result.repairs.contains { $0.hasPrefix("The rules check decides") })
        for hint in result.output.hints { try hint.candidate.validate() }
        guard case .text(let text) = try TeacherTask.content(input).first else { Issue.record("text expected"); return }
        #expect(text.contains("Answer language: Russian") && text.contains("Rules check: almost") && text.contains("bar 3 Am (vi)"))
        #expect(text.contains("Musician usually: Calm handpan") && !text.contains("Secret title"))
        let body = try JSONSerialization.jsonObject(with: ClaudePipeline.body(TeacherTask.self, input: input, model: .best)) as? [String: Any]
        #expect(body?["max_tokens"] as? Int == 3000)
        let assignment = HarmonyAssignment(lesson: degrees, keyRoot: 0, teacher: "Ms K")
        #expect(TeacherTask.Input(project: project, assignment: assignment, language: "en").level == 0)
    }
}

private extension Project {
    func validateRule(_ rule: ExerciseRule) -> Bool { rule.isMet(by: self) }
}

struct Build57ChordPhotoTests {
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])

    @Test func theFixtureReadingBecomesNewPartsAfterTheSong() throws {
        let project = Project.demo()
        let input = ChordPhotoTask.Input(image: jpeg, project: project, target: .append, language: "en")
        let result = try roundTrip(ChordPhotoTask.self, ChordPhotoTask.fixturePlan(input), input)
        let sheet = result.output.sheet
        try sheet.project.validate()
        #expect(sheet.project.sections.map(\.name) == ["Verse", "Verse", "Chorus"])
        #expect(sheet.placed.map(\.bars) == [8, 4])
        let chorus = sheet.project.sections[2]
        let chords = Arrangement.harmony(sheet.project, section: chorus)
        #expect(chords.map(\.chord.symbol).prefix(4) == ["B♭", "C", "F", "A7"] && chords[1].tick == barTicks / 2)
        #expect(result.output.key == ChordSheetImport.Key(root: 2, minor: true) && result.output.confidence == "medium")
        #expect(sheet.project.keyRoot == 0, "A song with chords keeps its key")
        #expect(result.output.text.hasPrefix("[Verse]\n| Dm | Bb | C | Dm |"))
        // The editable text parses back to the same bars.
        let reparsed = ChordSheetImport.sections(fromText: result.output.text, germanNaming: false)
        #expect(reparsed.map(\.name) == ["Verse", "Chorus"] && reparsed.map(\.bars) == result.output.sections.map(\.bars))
        #expect(result.output.unreadable == ["capo 2"])
    }

    @Test func badReadingsAreRepaired() throws {
        let project = try song(["C", "G"])
        let plan = ChordPhotoPlan(title: "", key: .init(root: "H", mode: "dorian"),
                                  sections: [.init(name: "[Verse]", lines: ["| Dm | H7 | C | Dm | Gm | A7 |", "capo 2", ""])],
                                  unreadable: [" smudge "], confidence: "certain")
        let input = ChordPhotoTask.Input(image: jpeg, project: project, target: .part(project.sections[0].id), language: "en")
        let result = try roundTrip(ChordPhotoTask.self, plan, input)
        let repairs = result.repairs
        #expect(repairs.contains("Verse: “H7” is not a chord the app knows and was skipped."))
        #expect(repairs.contains("Verse: a line without chords was skipped: “capo 2”."))
        #expect(repairs.contains("The key “H” was not understood.") && repairs.contains("Unknown confidence “certain”; treated as low."))
        #expect(repairs.contains("3 bars did not fit in Verse and were left out."))
        let written = Arrangement.harmony(result.output.sheet.project, section: result.output.sheet.project.sections[0])
        #expect(written.map(\.chord.symbol) == ["Dm", "C"], "H7 is skipped, not read as German B7")
        #expect(result.output.key == nil && result.output.unreadable == ["smudge"])
    }

    @Test func anEmptySongTakesTheChartsFormAndKey() throws {
        let empty = Project(name: "New", bars: 4)
        let plan = ChordPhotoPlan(title: "Song", key: .init(root: "Bb", mode: "major"),
                                  sections: [.init(name: "Intro", lines: ["Bb F Gm Eb"]), .init(name: "", lines: ["|: Bb | F :| x2"])], unreadable: [], confidence: "high")
        let result = try ChordPhotoTask.result(plan, input: .init(image: jpeg, project: empty, target: .append, language: "en"))
        let made = result.output.sheet.project
        try made.validate()
        #expect(made.sections.map(\.name) == ["Intro", "Part 2"] && made.sections.map { $0.length / barTicks } == [4, 4])
        #expect(made.keyRoot == 10 && !made.minor)
    }

    @Test func limitsLockedChordsAndNothingReadable() throws {
        var project = try song(["C"])
        for index in 0..<14 { try SectionEditing.append(name: "P\(index)", bars: 1, to: &project) }
        let three = (0..<3).map { ChordSheetImport.ParsedSection(name: "N\($0)", bars: [[Chord(root: 0)]]) }
        let sheet = try ChordSheetImport.candidate(project, sections: three, target: .append)
        #expect(sheet.project.sections.count == 16 && sheet.repairs.contains("Only 1 parts fit: a song has at most 16 parts."))
        let long = try song(Array(repeating: "C", count: 60))
        let tooLong = try ChordSheetImport.candidate(long, sections: [.init(name: "Coda", bars: Array(repeating: [Chord(root: 7)], count: 8))], target: .append)
        #expect(tooLong.project.length == 64 * barTicks && tooLong.repairs.contains("4 bars of Coda did not fit: a song has at most 64 bars."))
        var locked = project
        locked.tracks[0].locked = true
        #expect(throws: BackingEditor.BackingError.harmonyLocked) { try ChordSheetImport.candidate(locked, sections: three, target: .append) }
        let nothing = ChordPhotoPlan(title: "", key: .init(root: "", mode: "unknown"), sections: [.init(name: "Verse", lines: ["la la la"])], unreadable: ["all"], confidence: "low")
        #expect(throws: ChordSheetImport.ImportError.noChords) {
            try ChordPhotoTask.result(nothing, input: .init(image: self.jpeg, project: project, target: .append, language: "en"))
        }
    }

    @Test func textWithHeadersSplitsIntoParts() {
        let text = "Intro x2\n[Verse]\nDm    Bb\nlyrics go here\nC     Dm\n\n[Chorus]\n| F | C | Dm | Xq |\n"
        let parts = ChordSheetImport.sections(fromText: text)
        #expect(parts.map(\.name) == ["Verse", "Chorus"])
        #expect(parts[0].bars.count == 4 && parts[0].skippedLines.isEmpty)
        #expect(parts[1].unparsed == ["Xq"])
    }

    @Test func theRequestSendsTheImageFirstWithCachedSystemBlocks() throws {
        let project = Project.demo()
        let input = ChordPhotoTask.Input(image: jpeg, project: project, target: .part(project.sections[0].id), language: "en")
        let body = try JSONSerialization.jsonObject(with: ClaudePipeline.body(ChordPhotoTask.self, input: input, model: .best)) as? [String: Any]
        let system = body?["system"] as? [[String: Any]]
        // 66: the safety preamble first (cached with the primer after it), then primer and instructions.
        #expect(system?.count == 3 && system?.first?["text"] as? String == ClaudeSafety.preamble)
        #expect(system?.dropFirst().allSatisfy { ($0["cache_control"] as? [String: String])?["type"] == "ephemeral" } == true)
        let content = ((body?["messages"] as? [[String: Any]])?.last?["content"]) as? [[String: Any]]
        #expect(content?.first?["type"] as? String == "image")
        let source = content?.first?["source"] as? [String: String]
        #expect(source?["type"] == "base64" && source?["media_type"] == "image/jpeg" && source?["data"] == jpeg.base64EncodedString())
        #expect((content?.last?["text"] as? String)?.contains("Parts now: 1. Verse (4 bars)") == true)
        #expect(body?["max_tokens"] as? Int == 4000 && ChordPhotoTask.profile.scopes.contains(.image))
        #expect(ChordPhotoTask.offlinePlan(input) == nil)
    }
}

struct Build57BandSheetTests {
    @Test func theLayoutHasAHeaderFormAndRowsOfFourBars() throws {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 6, to: &project)
        let chorus = project.sections[1]
        try BackingEditor.writeChords([.init(try Chord.parse("F"), beats: 8), .init(try Chord.parse("G"), beats: 4)], sectionID: chorus.id, fill: false, in: &project)
        let layout = BandSheet.make(project)
        #expect(layout.header.title == "First light" && layout.header.tempo == 120 && layout.header.form == "Verse 4 · Chorus 6")
        #expect(layout.parts[0].rows.count == 1 && layout.parts[0].rows[0].bars.map(\.chords) == [["C"], ["Am"], ["F"], ["G"]])
        let chorusBars = layout.parts[1].rows.flatMap(\.bars)
        #expect(layout.parts[1].rows.map(\.bars.count) == [4, 2] && chorusBars.first?.number == 5)
        #expect(chorusBars.map(\.chords) == [["F"], ["%"], ["G"], [], [], []])
    }

    @Test func flatKeysSpellFlatsAndTransposedPartsMove() throws {
        var project = try song(["F", "Bb", "C7", "Bb"], keyRoot: 5)
        #expect(BandSheet.make(project).parts[0].rows[0].bars.map(\.chords) == [["F"], ["B♭"], ["C7"], ["B♭"]])
        project.sections[0].transpose = 2
        #expect(BandSheet.make(project).parts[0].rows[0].bars[1].chords == ["C"])
    }

    @Test func roleNotesComeFromTheBackingAndCanBeReplaced() throws {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .handpan; $0.bass = .rootFifth; $0.energy = .calm; $0.rhythm = "house-909" }
        project.sections[0].transition = SectionTransition(fill: .snare, beats: 2, crash: true)
        project.sections[0].lyrics = "Morning light\n\nOpen hands"
        let layout = BandSheet.make(project)
        let notes = Dictionary(uniqueKeysWithValues: layout.parts[0].notes.map { ($0.role, $0.text) })
        #expect(notes[.keys] == "Handpan ripple" && notes[.bass] == "Root and fifth")
        #expect(notes[.drums]?.hasSuffix(" · calmer") == true)
        #expect(layout.parts[1].notes.map(\.role) == [.drums] && layout.parts[1].notes[0].text == "Drums out")
        #expect(layout.parts[0].transition == "Into Chorus: Fill · Crash" && layout.parts[0].lyrics == ["Morning light", "Open hands"])
        let custom = BandSheet.make(project, notes: [0: [.bass: "Walk it", .keys: " "], 1: [.band: "All in"]], includeLyrics: false)
        #expect(custom.parts[0].notes.map(\.role) == [.bass, .drums] && custom.parts[0].notes[0].text == "Walk it")
        #expect(custom.parts[1].notes.contains { $0.role == .band } && custom.parts[0].lyrics.isEmpty)
        #expect(BandSheet.make(project, includeNotes: false).parts.allSatisfy { $0.notes.isEmpty })
    }

    @Test func bandNotesFromClaudeAreChecked() throws {
        let project = Project.demo()
        let input = BandNotesTask.Input(project: project, language: "en")
        let plan = BandNotesPlan(notes: [.init(part: 1, role: "bass", text: "Lock with the kick"), .init(part: 1, role: "bass", text: "Again"),
                                         .init(part: 0, role: "keys", text: "x"), .init(part: 9, role: "keys", text: "x"), .init(part: 1, role: "guitar", text: "x"),
                                         .init(part: 1, role: "drums", text: String(repeating: "a", count: 300))])
        let result = try roundTrip(BandNotesTask.self, plan, input)
        #expect(result.output[0]?[.bass] == "Lock with the kick" && result.output[0]?[.drums]?.count == BandSheet.maxNoteLength)
        #expect(result.repairs.contains("A note for part 0 was outside the song and was left out."))
        #expect(result.repairs.contains("A note for part 9 was outside the song and was left out."))
        #expect(result.repairs.contains("A note for the role “guitar” was left out.") && result.repairs.contains("Verse: only the first note for each role was kept."))
        let offline = try BandNotesTask.result(try #require(BandNotesTask.offlinePlan(input)), input: input)
        #expect(offline.output[0] == BandSheet.generatedNotes(project, part: 0) && offline.repairs.isEmpty)
        let fixture = try roundTrip(BandNotesTask.self, BandNotesTask.fixturePlan(input), input)
        #expect(fixture.output[0]?[.band]?.hasPrefix("Fixture") == true)
    }

    @Test func musicXMLSpellsFlatsNamesEveryKindAndWritesTransitions() throws {
        var project = try song(["F", "Bbadd9", "Cdim7", "Gm7b5"], keyRoot: 5)
        try project.addMelody(name: "Voice")
        let id = project.tracks.last!.clips[0].patternID
        let index = project.patterns.firstIndex { $0.id == id }!
        project.patterns[index].notes = [NoteEvent(tick: 0, duration: 960, pitch: 70, velocity: 90)]
        try SectionEditing.append(name: "Chorus", bars: 2, to: &project)
        project.sections[0].transition = SectionTransition(fill: .snare, beats: 2, crash: true)
        let xml = String(decoding: MusicXMLExporter.data(project), as: UTF8.self)
        #expect(xml.contains("<fifths>-1</fifths>"))
        #expect(xml.contains("<step>B</step><alter>-1</alter><octave>4</octave>"), "B♭4, not A♯4")
        #expect(xml.contains("<root-step>B</root-step><root-alter>-1</root-alter></root><kind text=\"add9\">other</kind>"))
        #expect(xml.contains("<kind text=\"dim7\">diminished-seventh</kind>") && xml.contains("<kind text=\"m7b5\">half-diminished</kind>"))
        #expect(xml.contains("<words>→ Fill · Crash</words>") && xml.contains("<rehearsal>Chorus</rehearsal>"))
        #expect(xml.contains("<bar-style>light-light</bar-style>") && xml.contains("<bar-style>light-heavy</bar-style>"))
        for measure in xml.components(separatedBy: "<measure ").dropFirst() {
            let durations = measure.components(separatedBy: "<duration>").dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
            #expect(durations.reduce(0, +) == barTicks)
        }
        // The words sit in bar 4, where the two-beat fill starts.
        let fourth = xml.components(separatedBy: "<measure number=\"4\">")[1].components(separatedBy: "</measure>")[0]
        #expect(fourth.contains("<words>"))
    }
}
