import Foundation
import Testing
@testable import MusicDomain

/// Build 57 core: scales and handpan layouts, transitions, note lines, the song digest, song
/// actions, the task pipeline and style memory.
struct ScaleTests {
    private func kurd() throws -> Project {
        var project = Project(name: "Handpan", bars: 4)
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &project)
        return project
    }

    @Test func dKurdIsANineNoteMinorHandpanInD() throws {
        let project = try kurd()
        #expect(project.keyRoot == 2 && project.minor)
        #expect(project.instrumentPitches == [50, 57, 58, 60, 62, 64, 65, 67, 69], "D3 A3 B♭3 C4 D4 E4 F4 G4 A4")
        #expect(project.pitchClasses == [2, 4, 5, 7, 9, 10, 0])
        let palette = ScaleChords.palette(project).map(\.symbol)
        for chord in ["Dm", "F", "Gm", "Am", "B♭", "C"] { #expect(palette.contains(chord), "\(chord) in \(palette)") }
        #expect(!palette.contains("D"), "No major D on a Kurd")
        for kind in ScaleCatalog.all { try kind.pitchSet().validate() }
    }

    @Test func celticMinorHasNoSixthAndPentatonicsMapDegrees() throws {
        var project = Project(name: "Celtic", bars: 4)
        try ScaleEditing.setScale(ScaleCatalog.kind("celtic"), root: 2, in: &project)
        #expect(!project.pitchClasses.contains(10), "Celtic minor has no B♭")
        #expect(ScaleChords.nearest(Chord(root: 10), in: project) != Chord(root: 10), "B♭ is replaced")
        try ScaleEditing.setScale(ScaleCatalog.kind("pygmy"), root: 2, in: &project)
        let degrees = (0..<7).map { ScaleChords.degree($0, in: project) }
        #expect(degrees.allSatisfy { ScaleFit.contains($0, in: project) }, "Every degree chord fits the 5-note scale")
    }

    @Test func snappingKeepsNotesOnTheInstrument() throws {
        let project = try kurd()
        #expect(ScaleFit.snap(61, in: project) == 60 || ScaleFit.snap(61, in: project) == 62)
        #expect(project.instrumentPitches!.contains(ScaleFit.snap(70, in: project)) || ScaleFit.contains(ScaleFit.snap(70, in: project), in: project))
        var plain = Project(name: "C", bars: 1)
        plain.keyRoot = 0
        #expect(ScaleFit.snap(61, in: plain) == 60, "C♯ goes down to C in C major")
    }

    @Test func handpanRipplePlaysTheInstrumentsOwnNotes() throws {
        var project = try kurd()
        project.patterns[0].chords = [ChordEvent(tick: 0, duration: 4 * barTicks, chord: Chord(root: 2, quality: .minor))]
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .handpan }
        let notes = Compiler.notes(project).filter { $0.track == 0 }
        #expect(!notes.isEmpty && notes.allSatisfy { project.instrumentPitches!.contains($0.pitch) }, "Only D3 A3 D4 F4 A4 from the instrument")
    }

    @Test func aiChordsOutsideTheScaleAreReplacedAndReported() throws {
        var project = try kurd()
        project.patterns[0].chords = []
        let plan = BackingPlan(title: "x", tempo: 90, key: .init(root: "D", mode: "minor"),
                               sections: [.init(name: "Verse", bars: 4, chords: [.init(symbol: "D", beats: 4), .init(symbol: "Gm", beats: 4)], rhythm: "none", bass: "held", texture: "handpan", energy: "calm")],
                               explanation: "")
        let result = try ClaudeBacking.candidate(plan, brief: BackingBrief(form: .keep), project: project)
        let chords = BackingEditor.chordSlots(result.project, sectionID: project.sections[0].id).map(\.chord)
        #expect(chords.allSatisfy { ScaleFit.contains($0, in: result.project) })
        #expect(result.repairs.contains { $0.contains("D") })
    }

    @Test func theOfflinePlanForAHandpanSongPicksAcousticBeats() throws {
        let project = try kurd()
        let plan = RulesBackingComposer.plan(BackingBrief(form: .free), project: project)
        #expect(plan.sections.allSatisfy { BeatPreset.preset($0.rhythm)?.genre == .acoustic })
        #expect(plan.sections.flatMap(\.chords).allSatisfy { (try? Chord.parse($0.symbol)).map { ScaleFit.contains($0, in: project) } ?? false })
    }

    @Test func aScaleSurvivesSavingAndBadScalesAreRejected() throws {
        let project = try kurd()
        let loaded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(loaded.scale == project.scale)
        var broken = project
        broken.scale?.intervals = [0, 2]
        #expect(throws: MusicError.self) { try broken.validate() }
    }
}

struct TransitionTests {
    private func song() throws -> Project {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        return project
    }

    @Test func aFillReplacesTheLastBeatsAndACrashLandsOnTheChorus() throws {
        var project = try song()
        project.sections[0].transition = SectionTransition(fill: .snare, beats: 2, crash: true)
        try project.validate()
        let notes = Compiler.notes(project).filter { $0.pad >= 0 }
        let window = notes.filter { $0.tick >= 4 * barTicks - 1920 && $0.tick < 4 * barTicks }
        #expect(window.filter { $0.pad == 1 }.count == 8, "Eight sixteenth snares")
        #expect(notes.contains { $0.pad == 9 && $0.tick == 4 * barTicks })
    }

    @Test func aStopSilencesTheBandButNotTheMelody() throws {
        var project = try song()
        try project.addMelody()
        let melody = project.tracks.count - 1
        let clip = project.tracks[melody].clips[0]
        let index = project.patterns.firstIndex { $0.id == clip.patternID }!
        project.patterns[index].notes = [NoteEvent(tick: 3 * barTicks + 2000, duration: 480, pitch: 72)]
        project.sections[0].transition = SectionTransition(beats: 2, stop: .band)
        let notes = Compiler.notes(project)
        let start = 4 * barTicks - 1920
        #expect(!notes.contains { $0.track == 0 && $0.tick >= start && $0.tick < 4 * barTicks }, "Chords stop")
        #expect(notes.contains { $0.track == melody && $0.pitch == 72 }, "The melody plays on")
        #expect(notes.filter { $0.track == 0 && $0.tick < start }.allSatisfy { $0.tick + $0.duration <= start }, "Held chords are cut at the stop")
    }

    @Test func theAdvisorPutsTransitionsAtEveryBoundary() throws {
        var project = try song()
        try SectionEditing.append(name: "Outro", bars: 4, to: &project)
        #expect(try TransitionAdvisor.addAll(in: &project) == 2)
        #expect(project.sections[0].transition?.crash == true, "Into the chorus: fill and crash")
        #expect(project.sections[1].transition?.sweep == .down, "Into the outro: a sweep down")
        #expect(project.sections[2].transition == nil, "Nothing after the last part")
    }
}

struct NoteLineAndDigestTests {
    @Test func noteLinesRoundTripAndRepairBadTokens() {
        let notes = [NoteEvent(tick: 0, duration: 960, pitch: 62), NoteEvent(tick: 960, duration: 480, pitch: 65), NoteEvent(tick: 1920, duration: 960, pitch: 69)]
        let line = NoteLine.format(notes)
        #expect(line == "D4:1 F4:0.5 r:0.5 A4:1")
        let parsed = NoteLine.parse(line, barStart: barTicks)
        #expect(parsed.notes.map(\.tick) == [barTicks, barTicks + 960, barTicks + 1920] && parsed.repairs.isEmpty)
        let bad = NoteLine.parse("H4:1 C4:1 D4:2 E4:2", barStart: 0)
        #expect(bad.notes.count == 2 && !bad.repairs.isEmpty, "An unknown note and the overflow are reported")
        #expect(NoteLine.pitch("Bb3") == 58 && NoteLine.pitch("F#5") == 78)
        #expect(NoteLine.parse("C4:t C4:t C4:t", barStart: 0).notes.count == 3)
    }

    @Test func notesOutsideAHandpanScaleAreSnapped() throws {
        var project = Project(name: "x", bars: 1)
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &project)
        let parsed = NoteLine.parse("C#4:1 D4:1", barStart: 0, project: project, snap: true)
        #expect(parsed.notes.allSatisfy { project.instrumentPitches!.contains($0.pitch) })
        #expect(!parsed.repairs.isEmpty)
    }

    @Test func theDigestNeverCarriesTheNameAndLyricsOnlyWhenAsked() {
        var project = Project.demo()
        project.name = "Secret title"
        project.sections[0].lyrics = "hidden words"
        let plain = SongDigest.text(project)
        #expect(!plain.contains("Secret") && !plain.contains("hidden"))
        #expect(plain.contains("chords: C 4, Am 4, F 4, G 4"))
        #expect(SongDigest.text(project, detail: [.harmony, .lyrics]).contains("hidden words"))
    }
}

struct SongActionTests {
    @Test func actionsChangeTheSongAndSkipWhatDoesNotFit() throws {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        let actions = [SongAction(kind: "setEnergy", part: 2, value: "dense"), SongAction(kind: "addTransition", part: 1, value: "fill-crash"),
                       SongAction(kind: "setChords", part: 2, value: "F 4, G 4, Am 8"), SongAction(kind: "trackGain", value: "drums", amount: -3),
                       SongAction(kind: "setEnergy", part: 9, value: "calm")]
        let skipped = SongActionResolver.apply(actions, to: &project)
        #expect(skipped.count == 1, "Part 9 doesn't exist")
        #expect(project.sections[1].backing?.energy == .dense && project.sections[0].transition?.crash == true)
        #expect(BackingEditor.chordSlots(project, sectionID: project.sections[1].id).map(\.beats) == [4, 4, 8])
        #expect(project.tracks[1].gain == -9)
        #expect(SongAction(kind: "masterTweak", value: "louder").isMix && !actions[0].isMix)
    }
}

struct TaskPipelineTests {
    @Test func everyTaskSharesTheCachedPrimerAndTheBackingTaskRoundTrips() throws {
        let project = Project.demo()
        let input = BackingTask.Input(brief: BackingBrief(style: "handpan", form: .keep), project: project, language: "ru")
        let body = try JSONSerialization.jsonObject(with: ClaudePipeline.body(BackingTask.self, input: input, model: .fast)) as! [String: Any]
        let blocks = body["system"] as! [[String: Any]]
        // 66: the safety preamble, then the shared primer, then the task's instructions.
        #expect(blocks.count == 3 && blocks[0]["text"] as? String == ClaudeSafety.preamble && blocks[1]["text"] as? String == ClaudePrimer.text)
        #expect(body["fallbacks"] == nil, "No refusal fallbacks on the fast model")
        let text = ((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        #expect(text.hasPrefix("Answer language: Russian"))
        let data = try ClaudePipeline.envelope(BackingTask.fixturePlan(input))
        let (result, usage) = try ClaudePipeline.decode(BackingTask.self, data: data, input: input)
        #expect(result.explanation.hasPrefix("Fixture") && usage.cacheReadTokens > 0)
        try result.output.project.validate()
    }

    @Test func cacheReadsAndWritesArePricedSeparately() {
        let usage = ClaudeUsage(inputTokens: 100, outputTokens: 1000, cacheReadTokens: 5000, cacheWriteTokens: 0, model: "claude-opus-5-5")
        let expected: Double = (100.0 * 4.0 + 5000.0 * 0.2 + 1000.0 * 20.0) / 1_000_000.0
        #expect(abs(usage.dollars - expected) < 1e-9)
    }
}

struct StyleMemoryTests {
    @Test func itLearnsTheUsualChoicesAndFadesOldOnes() throws {
        var memory = StyleMemoryProfile()
        var project = Project.demo()
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .handpan; $0.bass = .ostinato; $0.rhythm = "acoustic-handpan-pulse" }
        memory.observe(project)
        #expect(memory.summary == nil, "Two songs before it says anything")
        memory.observe(project)
        let summary = try #require(memory.summary)
        #expect(summary.contains("Handpan ripple") && summary.contains("Acoustic & handpan") && summary.count <= 500)
        #expect(memory.usualGenre == .acoustic)
        memory.remove(.texture, "Handpan ripple")
        #expect(!(memory.summary ?? "").contains("Handpan ripple"))
        let lofi = Project.demo()
        for _ in 0..<40 { memory.observe(lofi) }
        #expect(memory.top(.bass).isEmpty, "Old choices fade away")
    }
}

/// 57 · Live check: the request names tracks by id and by the musician's name, and actions
/// find the track either way (a "Bass" melody track and a "Flute" one, no bass role).
struct TrackNamesInRequestsTests {
    @Test func namedTracksReachTheRightTrack() throws {
        let p = try SongEditDemo.project(name: "Names")
        let digest = SongDigest.text(p, focus: .song, detail: [.mix])
        #expect(digest.contains("melody 2 (Flute)"), "\(digest)")
        #expect(digest.contains("melody 1 (Bass)"))
        let flute = try #require(p.tracks.firstIndex { $0.name == "Flute" })
        let bass = try #require(p.tracks.firstIndex { $0.name == "Bass" })
        #expect(SongActionResolver.track("melody 2", in: p) == flute)
        #expect(SongActionResolver.track("melody 2 (Flute)", in: p) == flute)
        #expect(SongActionResolver.track("Flute", in: p) == flute)
        #expect(SongActionResolver.track("bass", in: p) == bass, "A melody track named Bass stands in for the bass")
    }

    @Test func melodyNumbersCountOnlyMelodyTracks() throws {
        var p = Project(name: "Order", bars: 4)
        p.tracks.insert(Track(role: .bass), at: 2)
        try p.addMelody()
        let melody = try #require(p.tracks.lastIndex { $0.role == .melody })
        #expect(SongDigest.trackLabel(p, index: melody) == "melody \(p.tracks.filter { $0.role == .melody }.count)")
        #expect(SongActionResolver.track(SongDigest.trackLabel(p, index: melody), in: p) == melody)
    }
}

/// 57 · A remix link keeps the handpan scale and the transitions between parts.
struct RemixScaleAndTransitionTests {
    @Test func aRemixLinkKeepsTheScaleAndTransitions() throws {
        var project = Project.demo()
        project.license = SongLicense.attribution.rawValue
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &project)
        project.sections[0].transition = SongActionResolver.transition("riser")
        let payload = try RemixLink.payload(project, author: "Test")
        let opened = try RemixLink.project(from: payload)
        #expect(opened.scale == project.scale, "The handpan tuning travels in the link")
        #expect(opened.keyRoot == 2)
        #expect(opened.sections[0].transition == project.sections[0].transition, "So does the transition")
    }
}
