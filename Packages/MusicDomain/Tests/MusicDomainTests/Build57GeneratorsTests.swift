import Foundation
import Testing
@testable import MusicDomain

/// Build 57 generators: the melody / ostinato writer (F2), a backing under a phrase (F3),
/// new variants of one part (F5) and continuing the idea (F7). Claude's answers are canned
/// envelopes, so every path runs through the same decode → repair → validate pipeline.
enum Build57GeneratorFixtures {
    /// A D Kurd handpan song (Verse 4 bars, Chorus 4 bars) with chords, a beat in the verse, a
    /// bass track and a melody in the verse; or the same in C major without a scale.
    static func song(scale: String? = "kurd", melody: Bool = true) throws -> Project {
        var project = Project(name: "Generators", bars: 4)
        project.bpm = 96
        project.tracks.append(Track(role: .bass))
        if let scale, let kind = ScaleCatalog.kind(scale) { try ScaleEditing.setScale(kind, root: 2, in: &project) }
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        let symbols = scale != nil ? ["Dm", "Bb", "F", "C"] : ["C", "Am", "F", "G"]
        let slots = try symbols.map { BackingEditor.ChordSlot(try Chord.parse($0), beats: 4) }
        try BackingEditor.writeChords(slots, sectionID: project.sections[0].id, fill: true, in: &project)
        try BackingEditor.writeChords(Array(slots.reversed()), sectionID: project.sections[1].id, fill: true, in: &project)
        let beat = try #require(BeatPreset.library.first { $0.genre == .acoustic })
        try BackingEditor.placeRhythm(beat, at: .init(sectionID: project.sections[0].id), in: &project)
        if melody {
            try project.addMelody(name: "Lead")
            let pitches = scale != nil ? [62, 65, 69, 67, 65, 64, 62, 60] : [60, 64, 67, 65, 64, 62, 60, 59]
            let notes = (0..<16).map { NoteEvent(tick: $0 * (barTicks / 4), duration: barTicks / 4, pitch: pitches[$0 % pitches.count]) }
            MelodyWriting.write(notes, track: project.tracks.count - 1, bars: 0...3, in: &project)
        }
        try project.validate()
        return project
    }

    static var melodyTrack: Int { 3 }

    static func notes(_ project: Project, track: Int) -> [CompiledNote] { Compiler.notes(project).filter { $0.track == track } }
    static func others(_ project: Project, except tracks: Set<Int>) -> [CompiledNote] { Compiler.notes(project).filter { !tracks.contains($0.track) } }

    static func decode<T: ClaudeTask>(_ task: T.Type, _ plan: T.Plan, input: T.Input) throws -> ClaudeTaskResult<T.Output> {
        try ClaudePipeline.decode(task, data: try ClaudePipeline.envelope(plan), input: input).0
    }
}

struct Build57MelodyWriterTests {
    @Test func offlineMelodyGivesThreeVariantsOnTheHandpan() throws {
        let project = try Build57GeneratorFixtures.song()
        let input = MelodyTask.Input(project: project, bars: 4...7, kind: .melody, character: .flowing)
        let plan = try #require(MelodyTask.offlinePlan(input))
        #expect(plan.variants.count == 3)
        let result = try MelodyTask.result(plan, input: input)
        let pitches = Set(try #require(project.instrumentPitches))
        #expect(result.output.candidates.count == 3)
        for candidate in result.output.candidates {
            try candidate.project.validate()
            #expect(candidate.project.tracks.count == project.tracks.count + 1, "A new melody track")
            #expect(candidate.project.tracks[candidate.track].name == "Melody (AI)")
            let written = Build57GeneratorFixtures.notes(candidate.project, track: candidate.track)
            #expect(!written.isEmpty)
            #expect(written.allSatisfy { pitches.contains($0.pitch) }, "Only the handpan's notes")
            #expect(written.allSatisfy { $0.tick >= 4 * barTicks && $0.tick + $0.duration <= 8 * barTicks }, "Only the chosen bars")
            #expect(Build57GeneratorFixtures.others(candidate.project, except: [candidate.track]) == Compiler.notes(project), "Nothing else changes")
        }
        // The variants differ from each other.
        let lines = Set(result.output.candidates.map { Build57GeneratorFixtures.notes($0.project, track: $0.track).map(\.pitch) })
        #expect(lines.count >= 2)
    }

    @Test func ostinatoFollowsTheFigureAndTheInstrument() throws {
        let project = try Build57GeneratorFixtures.song()
        let input = MelodyTask.Input(project: project, bars: 0...1, kind: .ostinato, character: .rhythmic)
        let result = try MelodyTask.result(try #require(MelodyTask.offlinePlan(input)), input: input)
        let pitches = Set(try #require(project.instrumentPitches))
        let first = try #require(result.output.candidates.first)
        let notes = Build57GeneratorFixtures.notes(first.project, track: first.track)
        let steps = Set(notes.map { ($0.tick % barTicks) / (barTicks / 16) })
        #expect(steps.isSubset(of: [0, 3, 6, 8, 11, 14]), "3-3-2 in each half bar")
        #expect(notes.allSatisfy { pitches.contains($0.pitch) })
        // Bar 2 repeats bar 1's rhythm (an ostinato).
        #expect(notes.filter { $0.tick < barTicks }.map(\.tick) == notes.filter { $0.tick >= barTicks }.map { $0.tick - barTicks })
        let dumTak = OstinatoWriter.write(chords: MelodyWriting.chords(project, bars: 0...0), length: barTicks, project: project, figure: .dumTak, seed: 3)
        #expect(dumTak.map(\.tick) == [0, 2, 6, 8, 12].map { $0 * barTicks / 16 })
        #expect(dumTak[0].pitch == dumTak[3].pitch, "Dum on 1 and on 3 is the same low note")
    }

    @Test func aBadMelodyAnswerIsRepairedNoteByNote() throws {
        let project = try Build57GeneratorFixtures.song()
        let lead = project.tracks[Build57GeneratorFixtures.melodyTrack].id
        let input = MelodyTask.Input(project: project, bars: 2...3, trackID: lead, kind: .melody, character: .calm)
        let bad = MelodyTask.Plan(explanation: "x", variants: [
            .init(label: "A", character: "spicy", bars: [.init(bar: 3, notes: "C#4:1 D4:1 X9:1 F4:1"), .init(bar: 9, notes: "D4:4"), .init(bar: 4, notes: "D4:4 E4:4")]),
            .init(label: "B", character: "calm", bars: [.init(bar: 3, notes: "r:4")]),
            .init(label: "C", character: "bright", bars: [.init(bar: 3, notes: "D7:2 A4:2")]),
            .init(label: "D", character: "calm", bars: [.init(bar: 3, notes: "D4:4")]),
        ])
        let result = try Build57GeneratorFixtures.decode(MelodyTask.self, bad, input: input)
        let repairs = result.repairs.joined(separator: "\n")
        #expect(repairs.contains("Only the first 3 variants"))
        #expect(repairs.contains("unknown character"))
        #expect(repairs.contains("C#4 is outside the scale"))
        #expect(repairs.contains("X9:1"))
        #expect(repairs.contains("Bar 9 is outside"))
        #expect(repairs.contains("past the end of a bar"))
        #expect(repairs.contains("Variant B had no usable notes"))
        #expect(repairs.contains("moved by an octave"))
        #expect(result.output.candidates.map(\.label) == ["A", "C"])
        let pitches = Set(try #require(project.instrumentPitches))
        for candidate in result.output.candidates {
            try candidate.project.validate()
            #expect(candidate.track == Build57GeneratorFixtures.melodyTrack, "Written into the chosen track")
            let notes = Build57GeneratorFixtures.notes(candidate.project, track: candidate.track)
            #expect(notes.allSatisfy { pitches.contains($0.pitch) })
            // Bars 1–2 and 5–8 of the lead are untouched.
            let before = Build57GeneratorFixtures.notes(project, track: candidate.track).filter { $0.tick < 2 * barTicks }
            #expect(notes.filter { $0.tick < 2 * barTicks } == before)
            #expect(notes.allSatisfy { $0.tick < 4 * barTicks })
        }
        // A wrong shape is an error, not a crash.
        let broken = try JSONSerialization.data(withJSONObject: ["model": "x", "stop_reason": "end_turn", "content": [["type": "text", "text": "{\"variants\": 3}"]],
                                                                  "usage": ["input_tokens": 1, "output_tokens": 1]])
        #expect(throws: (any Error).self) { _ = try ClaudePipeline.decode(MelodyTask.self, data: broken, input: input) }
    }

    @Test func fixtureAndRequestAreWellFormed() throws {
        let project = try Build57GeneratorFixtures.song()
        let input = MelodyTask.Input(project: project, bars: 0...3, kind: .melody, character: .bright, styleMemory: "tempo: 90–99 BPM")
        let result = try Build57GeneratorFixtures.decode(MelodyTask.self, MelodyTask.fixturePlan(input), input: input)
        for candidate in result.output.candidates { try candidate.project.validate() }
        let body = try ClaudePipeline.body(MelodyTask.self, input: input, model: .best)
        let text = String(decoding: body, as: UTF8.self)
        #expect(text.contains("Musician usually: tempo"))
        #expect(text.contains("Handpan notes"))
        #expect(!text.contains("Generators"), "Never the project name")
        #expect(throws: GeneratorError.outsideSong) { _ = try MelodyTask.content(MelodyTask.Input(project: project, bars: 7...9)) }
    }

    @Test func inScaleSketcherStaysInTheScale() throws {
        var project = try Build57GeneratorFixtures.song(scale: "hijaz", melody: false)
        project.scale?.layout = nil; project.scale?.dingOctave = nil
        let notes = MelodySketcher.inScale(chords: MelodyWriting.chords(project, bars: 0...3), length: 4 * barTicks, project: project, density: 0.6, seed: 9)
        #expect(!notes.isEmpty)
        #expect(notes.allSatisfy { project.pitchClasses.contains($0.pitch % 12) })
        let again = MelodySketcher.inScale(chords: MelodyWriting.chords(project, bars: 0...3), length: 4 * barTicks, project: project, density: 0.6, seed: 9)
        #expect(again.map(\.pitch) == notes.map(\.pitch) && again.map(\.tick) == notes.map(\.tick), "Deterministic for a seed")
    }
}

struct Build57PhraseBackingTests {
    /// A C major phrase outlining C | F | G | C, on a song with no chords.
    static func phraseSong() throws -> Project {
        var project = Project(name: "Phrase", bars: 4)
        project.keyRoot = 9; project.minor = true
        try project.addMelody(name: "Voice")
        let bars: [[Int]] = [[60, 64, 67, 64], [65, 69, 72, 69], [67, 71, 74, 71], [72, 67, 64, 60]]
        let notes = bars.enumerated().flatMap { bar, pitches in
            pitches.enumerated().map { NoteEvent(tick: bar * barTicks + $0.offset * (barTicks / 4), duration: barTicks / 4, pitch: $0.element) }
        }
        MelodyWriting.write(notes, track: 2, bars: 0...3, in: &project)
        try project.validate()
        return project
    }

    @Test func keyFinderAndHarmonizerHearThePhrase() throws {
        let project = try Self.phraseSong()
        let notes = PhraseHarmonizer.phrase(project, track: 2, bars: 0...3)
        let key = try #require(PhraseKeyFinder.detect(notes))
        #expect(key.root == 0 && !key.minor, "C major")
        let minor = [57, 60, 64, 60, 62, 65, 69, 65, 64, 68, 71, 68, 69, 64, 60, 57].enumerated().map { NoteEvent(tick: $0.offset * 960, duration: 960, pitch: $0.element) }
        let found = try #require(PhraseKeyFinder.detect(minor))
        #expect(found.root == 9 && found.minor, "A minor")
        let chords = PhraseHarmonizer.harmonize(notes, bars: 4, keyed: PhraseHarmonizer.keyed(project, key: key))
        #expect(chords.map { $0.map(\.chord.symbol) } == [["C"], ["F"], ["G"], ["C"]])
        #expect(PhraseHarmonizer.coverage(notes, chords: chords) > 0.95)
        // The song's scale decides when it has one.
        let handpan = try Build57GeneratorFixtures.song()
        let fixed = PhraseKeyFinder.key(for: notes, project: handpan)
        #expect(fixed.root == 2 && fixed.scaleKind == "kurd" && fixed.confidence == 1)
    }

    @Test func offlineBackingWritesChordsUnderThePhrase() throws {
        let project = try Self.phraseSong()
        let input = PhraseBackingTask.Input(project: project, trackID: project.tracks[2].id, bars: 0...3)
        let result = try PhraseBackingTask.result(try #require(PhraseBackingTask.offlinePlan(input)), input: input)
        #expect(result.output.variants.count == 1)
        let candidate = result.output.variants[0].project
        try candidate.validate()
        #expect(BackingEditor.chordSlots(candidate, sectionID: candidate.sections[0].id).map(\.chord.symbol) == ["C", "F", "G", "C"])
        #expect(candidate.keyRoot == 0 && !candidate.minor, "A song without chords takes the phrase's key")
        #expect(Build57GeneratorFixtures.notes(candidate, track: 2) == Build57GeneratorFixtures.notes(project, track: 2), "The phrase stays")
        #expect(result.output.rulesCoverage > 0.95)
    }

    @Test func aBadBackingAnswerIsRepairedAndTheRulesAreOffered() throws {
        let project = try Self.phraseSong()
        let input = PhraseBackingTask.Input(project: project, trackID: project.tracks[2].id, bars: 0...3)
        let bad = PhraseBackingTask.Plan(explanation: "x", bars: [
            .init(bar: 1, chords: [.init(symbol: "H7", beats: 4)]),
            .init(bar: 2, chords: [.init(symbol: "F#", beats: 3)]),
            .init(bar: 3, chords: [.init(symbol: "F#", beats: 2), .init(symbol: "C#m", beats: 4)]),
            .init(bar: 9, chords: [.init(symbol: "C", beats: 4)]),
        ], rhythm: "polka-99", bass: "tuba", texture: "glass", energy: "loud")
        let result = try Build57GeneratorFixtures.decode(PhraseBackingTask.self, bad, input: input)
        let repairs = result.repairs.joined(separator: "\n")
        #expect(repairs.contains("H7 was not understood"))
        #expect(repairs.contains("Bar 2: the chords were fitted to 4 beats"))
        #expect(repairs.contains("Bar 3: the chords were fitted"))
        #expect(repairs.contains("Bar 9 is outside the phrase"))
        #expect(repairs.contains("1 bars had no chords"))
        #expect(repairs.contains("Unknown beat"))
        #expect(repairs.contains("Unknown texture"))
        #expect(repairs.contains("compare B"))
        #expect(result.output.variants.map(\.label) == ["A", "B"])
        #expect(result.output.variants[1].fromRules)
        #expect(result.output.planCoverage + PhraseBacking.margin < result.output.rulesCoverage)
        for variant in result.output.variants { try variant.project.validate() }
    }

    @Test func scaleChordsAndPartialBarsOnAHandpanSong() throws {
        let project = try Build57GeneratorFixtures.song()
        let lead = project.tracks[Build57GeneratorFixtures.melodyTrack].id
        let input = PhraseBackingTask.Input(project: project, trackID: lead, bars: 1...2, halfBars: true)
        let plan = PhraseBackingTask.Plan(explanation: "x", bars: [.init(bar: 2, chords: [.init(symbol: "E", beats: 4)]), .init(bar: 3, chords: [.init(symbol: "Dm", beats: 4)])],
                                          rhythm: "none", bass: "ostinato", texture: "handpan", energy: "calm")
        let result = try Build57GeneratorFixtures.decode(PhraseBackingTask.self, plan, input: input)
        #expect(result.repairs.contains { $0.contains("E is outside the scale") })
        let candidate = result.output.variants[0].project
        try candidate.validate()
        #expect(candidate.sections[0].backing?.texture == .handpan, "The phrase covers half the verse")
        #expect(Compiler.notes(candidate, range: 4 * barTicks..<8 * barTicks) == Compiler.notes(project, range: 4 * barTicks..<8 * barTicks), "The chorus is untouched")
        let fixture = try Build57GeneratorFixtures.decode(PhraseBackingTask.self, PhraseBackingTask.fixturePlan(input), input: input)
        for variant in fixture.output.variants { try variant.project.validate() }
        #expect(throws: GeneratorError.noMelody) { _ = try PhraseBackingTask.content(PhraseBackingTask.Input(project: project, trackID: lead, bars: 5...6)) }
        _ = try ClaudePipeline.body(PhraseBackingTask.self, input: input, model: .best)
    }
}

struct Build57PartVariantsTests {
    @Test func chordVariantsTouchOnlyThePartAndKeepTheEnds() throws {
        let project = try Build57GeneratorFixtures.song()
        let input = PartVariantsTask.Input(project: project, partIndex: 1, role: .chords)
        let result = try PartVariantsTask.result(try #require(PartVariantsTask.offlinePlan(input)), input: input)
        #expect(result.output.variants.count == 3)
        let original = BackingEditor.chordSlots(project, sectionID: project.sections[1].id)
        for variant in result.output.variants {
            try variant.project.validate()
            #expect(PartRegeneration.untouched(base: project, candidate: variant.project, partIndex: 1, role: .chords, track: 0))
            let slots = BackingEditor.chordSlots(variant.project, sectionID: project.sections[1].id)
            #expect(PartRegeneration.function(slots[0].chord, key: 2) == PartRegeneration.function(original[0].chord, key: 2))
            #expect(PartRegeneration.function(slots[slots.count - 1].chord, key: 2) == PartRegeneration.function(original[original.count - 1].chord, key: 2))
            #expect(slots.allSatisfy { ScaleFit.contains($0.chord, in: project) })
            #expect(Compiler.notes(variant.project, range: 0..<4 * barTicks) == Compiler.notes(project, range: 0..<4 * barTicks))
        }
        // Keep all three as clip variants of the chorus's chord clip.
        let kept = try PartRegeneration.keepAll(result.output, base: project)
        let clip = try #require(kept.tracks[0].clips.first { $0.start == 4 * barTicks })
        #expect(clip.variants?.count == 3, "As it was, B and C")
    }

    @Test func backingVariantsKeepChordsAndMelody() throws {
        let project = try Build57GeneratorFixtures.song()
        let input = PartVariantsTask.Input(project: project, partIndex: 0, role: .backing, variation: 1)
        let result = try PartVariantsTask.result(try #require(PartVariantsTask.offlinePlan(input)), input: input)
        #expect(result.output.variants.count == 3)
        #expect(!PartRegeneration.canKeepAll(result.output))
        for variant in result.output.variants {
            try variant.project.validate()
            #expect(PartRegeneration.untouched(base: project, candidate: variant.project, partIndex: 0, role: .backing, track: nil))
            #expect(Build57GeneratorFixtures.notes(variant.project, track: Build57GeneratorFixtures.melodyTrack) == Build57GeneratorFixtures.notes(project, track: Build57GeneratorFixtures.melodyTrack))
        }
        #expect(Set(result.output.variants.map { $0.project.sections[0].backing }).count == 3, "Three different backings")
    }

    @Test func melodyVariantsAndKeepingThemAsClipVariants() throws {
        let project = try Build57GeneratorFixtures.song()
        let input = PartVariantsTask.Input(project: project, partIndex: 0, role: .melody)
        let result = try PartMelodyVariantsTask.result(try #require(PartMelodyVariantsTask.offlinePlan(input)), input: input)
        #expect(result.output.track == Build57GeneratorFixtures.melodyTrack)
        let pitches = Set(try #require(project.instrumentPitches))
        for variant in result.output.variants {
            try variant.project.validate()
            #expect(PartRegeneration.untouched(base: project, candidate: variant.project, partIndex: 0, role: .melody, track: Build57GeneratorFixtures.melodyTrack))
            #expect(Build57GeneratorFixtures.notes(variant.project, track: Build57GeneratorFixtures.melodyTrack).allSatisfy { pitches.contains($0.pitch) })
        }
        let kept = try PartRegeneration.keepAll(result.output, base: project)
        let clip = try #require(kept.tracks[Build57GeneratorFixtures.melodyTrack].clips.first { $0.start == 0 && $0.length == 4 * barTicks })
        #expect(clip.variants?.count == 3)
        // The variants can be played: switching to each one validates.
        var switched = kept
        for id in clip.variants ?? [] { try ClipVariants.select(id, track: kept.tracks[Build57GeneratorFixtures.melodyTrack].id, clip: clip.id, in: &switched) }
        let text = String(decoding: try ClaudePipeline.body(PartMelodyVariantsTask.self, input: input, model: .best), as: UTF8.self)
        #expect(text.contains("Melody track"))
        let chordsOnly = String(decoding: try ClaudePipeline.body(PartVariantsTask.self, input: PartVariantsTask.Input(project: project, partIndex: 0, role: .chords), model: .best), as: UTF8.self)
        #expect(!chordsOnly.contains("Melody track"), "Notes are not sent without the notes scope")
    }

    @Test func aBadPartAnswerIsRepairedAndOtherPartsAreGuarded() throws {
        let project = try Build57GeneratorFixtures.song()
        let input = PartVariantsTask.Input(project: project, partIndex: 1, role: .chords)
        func variant(_ chords: [(String, Int)]) -> PartVariantsTask.Plan.Variant {
            .init(label: "v", chords: chords.map { .init(symbol: $0.0, beats: $0.1) }, rhythm: "none", bass: "held", texture: "pad", energy: "calm", drums: "none", melody: [])
        }
        let bad = PartVariantsTask.Plan(explanation: "x", variants: [
            variant([("H7", 4), ("Dm", 4), ("E", 4), ("C", 4)]), variant([]), variant([("Dm", 3)]), variant([("C", 4)]),
        ])
        let result = try Build57GeneratorFixtures.decode(PartVariantsTask.self, bad, input: input)
        let repairs = result.repairs.joined(separator: "\n")
        #expect(repairs.contains("Only the first 3 variants"))
        #expect(repairs.contains("H7 was not understood"))
        #expect(repairs.contains("E is outside the scale"))
        #expect(repairs.contains("Variant B had nothing"))
        #expect(repairs.contains("cut at the end of the part"))
        #expect(result.output.variants.map(\.label) == ["A", "C"])
        // A candidate that changed another part fails the check.
        var other = result.output.variants[0].project
        try BackingEditor.writeChords([.init(try Chord.parse("Gm"), beats: 4)], sectionID: other.sections[0].id, fill: true, in: &other)
        #expect(!PartRegeneration.untouched(base: project, candidate: other, partIndex: 1, role: .chords, track: 0))
        // Backing answers with unknown templates.
        let backing = PartVariantsTask.Input(project: project, partIndex: 0, role: .backing)
        let weird = PartVariantsTask.Plan(explanation: "x", variants: [.init(label: "v", chords: [], rhythm: "polka", bass: "tuba", texture: "glass", energy: "dense", drums: "explode", melody: [])])
        let repaired = try Build57GeneratorFixtures.decode(PartVariantsTask.self, weird, input: backing)
        #expect(repaired.repairs.contains { $0.contains("Unknown beat") } && repaired.repairs.contains { $0.contains("drum variation") } && repaired.repairs.contains { $0.contains("Unknown texture") })
        #expect(repaired.output.variants[0].project.sections[0].backing?.energy == .dense)
        // A locked chords track can't be regenerated.
        var locked = project; locked.tracks[0].locked = true
        #expect(throws: BackingEditor.BackingError.harmonyLocked) { _ = try PartVariantsTask.result(bad, input: PartVariantsTask.Input(project: locked, partIndex: 1, role: .chords)) }
        let fixture = try Build57GeneratorFixtures.decode(PartVariantsTask.self, PartVariantsTask.fixturePlan(input), input: input)
        for variant in fixture.output.variants { try variant.project.validate() }
    }
}

struct Build57ContinueIdeaTests {
    @Test func motifEngineTransformsInTheScale() throws {
        var project = Project(name: "Motif", bars: 4)
        project.keyRoot = 2; project.minor = true
        let motif = Motif(id: "A", notes: [62, 64, 65, 67].enumerated().map { NoteEvent(tick: $0.offset * 960, duration: 960, pitch: $0.element) }, length: barTicks)
        let pitches = { (transform: MotifTransform, steps: Int) in MotifEngine.transformed(motif, transform: transform, steps: steps, project: project).map(\.pitch) }
        #expect(pitches(.repeating, 0) == [62, 64, 65, 67])
        #expect(pitches(.sequence, 2) == [65, 67, 69, 70], "Two scale steps up in D minor")
        #expect(pitches(.invert, 0) == [62, 60, 58, 57])
        #expect(pitches(.retrograde, 0) == [67, 65, 64, 62])
        #expect(pitches(.answer, 0).last.map { $0 % 12 } == 2, "The answer comes home")
        #expect(MotifEngine.transformed(motif, transform: .rhythm, steps: 0, project: project).map(\.tick) == [0, 3, 6, 8, 11, 14].map { $0 * barTicks / 16 })
        let rendered = MotifEngine.render(motif, transform: .repeating, steps: 0, bars: 2, chords: [], project: project)
        #expect(rendered.count == 8 && rendered[4].tick == barTicks)
        #expect(rendered.allSatisfy { project.pitchClasses.contains($0.pitch % 12) })
        // Strong beats lean to the chord's tones.
        let chords = [ChordEvent(tick: 0, duration: barTicks, chord: Chord(root: 10))]
        let fitted = MotifEngine.fit([NoteEvent(tick: 0, duration: 960, pitch: 64)], chords: chords, project: project)
        #expect([10, 2, 5].contains(fitted[0].pitch % 12), "E moves to a tone of Bb")
    }

    @Test func offlineContinuationAppendsWithoutTouchingTheSong() throws {
        let project = try Build57GeneratorFixtures.song()
        let input = ContinueTask.Input(project: project, length: .fullSong)
        let plan = try #require(ContinueTask.offlinePlan(input))
        #expect(plan.sections.map(\.role) == ["verse", "chorus", "bridge", "chorus", "outro"])
        #expect(plan.motifs.first?.fromBar == 1)
        let result = try ContinueTask.result(plan, input: input)
        let song = result.output.project
        try song.validate()
        #expect(song.sections.count == 7 && song.length / barTicks <= 64)
        #expect(Compiler.notes(song, range: 0..<project.length) == Compiler.notes(project, range: 0..<project.length), "The song itself is unchanged")
        #expect(Array(song.sections.prefix(2)) == project.sections)
        #expect(result.output.firstBar == 8)
        let melody = Build57GeneratorFixtures.notes(song, track: Build57GeneratorFixtures.melodyTrack).filter { $0.tick >= project.length }
        #expect(!melody.isEmpty, "The new parts reuse the motif")
        let pitches = Set(try #require(project.instrumentPitches))
        #expect(melody.allSatisfy { pitches.contains($0.pitch) })
        #expect(song.sections[2].transition != nil, "A fill into the chorus")
        let one = try ContinueTask.result(try #require(ContinueTask.offlinePlan(ContinueTask.Input(project: project, length: .onePart, keepMotifs: false))), input: ContinueTask.Input(project: project, length: .onePart, keepMotifs: false))
        #expect(one.output.newSections.count == 1)
        #expect(Build57GeneratorFixtures.notes(one.output.project, track: Build57GeneratorFixtures.melodyTrack).filter { $0.tick >= project.length }.isEmpty, "No motifs: no melody")
    }

    @Test func aBadContinuationIsTrimmedAndRepaired() throws {
        var project = try Build57GeneratorFixtures.song()
        for _ in 0..<6 { try SectionEditing.append(name: "Jam", bars: 8, to: &project) }   // 56 bars
        let input = ContinueTask.Input(project: project, length: .fullSong)
        let segments: [ContinueTask.Plan.Segment] = [
            .init(bars: 4, source: "A", transform: "twist", steps: 0, notes: ""),
            .init(bars: 1, source: "Q", transform: "repeat", steps: 0, notes: ""),
            .init(bars: 2, source: "new", transform: "repeat", steps: 0, notes: "D4:1 C#4:1 r:2|E4:4"),
            .init(bars: 4, source: "rest", transform: "repeat", steps: 0, notes: ""),
        ]
        let bad = ContinueTask.Plan(explanation: "x", motifs: [.init(id: "Z", fromBar: 1, toBar: 2), .init(id: "A", fromBar: 1, toBar: 9), .init(id: "B", fromBar: 99, toBar: 100)], sections: [
            .init(name: "Chorus", role: "chorus", bars: 40, chords: [.init(symbol: "H7", beats: 4), .init(symbol: "Dm", beats: 4)], rhythm: "polka",
                  bass: "held", texture: "pad", energy: "dense", transition: "explode", melody: segments),
            .init(name: "Coda", role: "finale", bars: 4, chords: [], rhythm: "none", bass: "held", texture: "pad", energy: "calm", transition: "none", melody: []),
        ])
        let result = try Build57GeneratorFixtures.decode(ContinueTask.self, bad, input: input)
        let repairs = result.repairs.joined(separator: "\n")
        for expected in ["Motif \"Z\"", "Motif A was shortened", "Motif B: bars 99–100", "Chorus was given 16 bars", "Chorus was shortened to fit 64 bars",
                         "Unknown part role", "Coda did not fit", "H7 was not understood", "Unknown beat", "Unknown transition", "Unknown motif change",
                         "unknown melody source", "C#4 is outside the scale", "longer than the part"] {
            #expect(repairs.contains(expected), "\(expected)")
        }
        let song = result.output.project
        try song.validate()
        #expect(song.length / barTicks == 64)
        #expect(Compiler.notes(song, range: 0..<project.length) == Compiler.notes(project, range: 0..<project.length))
        let added = Build57GeneratorFixtures.notes(song, track: Build57GeneratorFixtures.melodyTrack).filter { $0.tick >= project.length }
        #expect(!added.isEmpty)
    }

    @Test func aFullSongCannotGrowAndFixturesValidate() throws {
        var full = Project(name: "Full", bars: 16)
        for _ in 0..<3 { try SectionEditing.append(name: "More", bars: 16, to: &full) }
        #expect(throws: GeneratorError.songFull) { _ = try ContinueTask.content(ContinueTask.Input(project: full)) }
        #expect(ContinueTask.offlinePlan(ContinueTask.Input(project: full)) == nil)
        let project = try Build57GeneratorFixtures.song()
        let input = ContinueTask.Input(project: project, length: .verseChorus)
        let result = try Build57GeneratorFixtures.decode(ContinueTask.self, ContinueTask.fixturePlan(input), input: input)
        try result.output.project.validate()
        #expect(result.output.newSections.count == 2)
        let text = String(decoding: try ClaudePipeline.body(ContinueTask.self, input: input, model: .best), as: UTF8.self)
        #expect(text.contains("Melody bars with notes"))
        #expect(text.contains("Room: at most 56 more bars"))
    }
}
