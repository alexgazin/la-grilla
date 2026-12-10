import Foundation
import Testing
@testable import MusicDomain

/// Build 56: a backing from ready templates — chord texture, bass style, calmer or denser
/// parts, a rhythm for the needed bars, chords by bars, repeat the first bar, the next part.
struct BackingRenderTests {
    private func harmony(_ project: Project) -> [CompiledNote] { Compiler.notes(project).filter { $0.track == 0 } }
    private func bass(_ project: Project) -> [CompiledNote] {
        let index = project.tracks.firstIndex { $0.role == .bass }!
        return Compiler.notes(project).filter { $0.track == index }
    }

    @Test func classicSectionsPlayAsBefore() throws {
        var project = Project.demo()
        let before = Compiler.notes(project)
        #expect(harmony(project).count == 12, "Four held triads")
        #expect(bass(project).count == 4, "One root per chord")
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .pulse }
        #expect(Compiler.notes(project) != before)
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = nil }
        #expect(project.sections[0].backing == nil, "Nothing chosen stores nothing")
        #expect(Compiler.notes(project) == before, "Back to classic is exactly the old playback")
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.rhythm = "house-909" }
        #expect(Compiler.notes(project) == before, "A rhythm label alone does not change the sound")
    }

    @Test func pulsePlaysEveryEighthAndFollowsChordChanges() throws {
        var project = Project.demo()
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .pulse }
        let notes = harmony(project)
        #expect(notes.count == 4 * 8 * 3, "Eight hits of a triad in each of four bars")
        #expect(Set(notes.map(\.tick)).count == 32 && notes.allSatisfy { $0.tick % 480 == 0 })
        let secondBar = Set(notes.filter { $0.tick >= barTicks && $0.tick < 2 * barTicks }.map { $0.pitch % 12 })
        #expect(secondBar == [9, 0, 4], "Bar 2 plays A minor")
        // A new chord in bar 2 is followed without touching the texture.
        project.patterns[0].chords[1].chord = Chord(root: 2, quality: .minor)
        let changed = Set(harmony(project).filter { $0.tick >= barTicks && $0.tick < 2 * barTicks }.map { $0.pitch % 12 })
        #expect(changed == [2, 5, 9])
    }

    @Test func calmAndDenseVersionsOfEachTexture() throws {
        for texture in ChordTexture.allCases {
            var project = Project.demo()
            let id = project.sections[0].id
            try BackingEditor.update([id], in: &project) { $0.texture = texture; $0.energy = .calm }
            let calm = harmony(project)
            try BackingEditor.update([id], in: &project) { $0.energy = nil }
            let normal = harmony(project)
            try BackingEditor.update([id], in: &project) { $0.energy = .dense }
            let dense = harmony(project)
            #expect(!calm.isEmpty && !normal.isEmpty && !dense.isEmpty, "\(texture)")
            #expect(Set(calm.map(\.tick)).count <= Set(normal.map(\.tick)).count, "\(texture): calmer is never busier")
            #expect(Set(dense.map(\.tick)).count >= Set(normal.map(\.tick)).count, "\(texture): denser is never sparser")
            #expect((calm.map(\.velocity).max() ?? 0) <= (dense.map(\.velocity).max() ?? 0), "\(texture)")
            #expect(normal.allSatisfy { $0.tick >= 0 && $0.duration > 0 && $0.tick + $0.duration <= project.length })
        }
    }

    @Test func aChordStartingBetweenHitsIsStillHeard() throws {
        var project = Project.demo()
        project.patterns[0].chords = [ChordEvent(tick: 0, duration: 1440, chord: Chord(root: 0)), ChordEvent(tick: 1440, duration: 2400, chord: Chord(root: 7))]
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .arpeggio; $0.energy = .calm }
        let atChange = harmony(project).filter { $0.tick == 1440 }
        #expect(!atChange.isEmpty, "G is played when it starts, even off the quarter grid")
    }

    @Test func bassStylesTakeTheirNotesFromTheChord() throws {
        var project = Project.demo()
        let id = project.sections[0].id
        try BackingEditor.update([id], in: &project) { $0.bass = .rootFifth }
        let firstBar = bass(project).filter { $0.tick < barTicks }
        #expect(firstBar.map(\.tick) == [0, 1920])
        #expect(firstBar[1].pitch - firstBar[0].pitch == 7, "Root then fifth")
        try BackingEditor.update([id], in: &project) { $0.bass = .walking }
        let walk = bass(project).filter { $0.tick < barTicks }
        #expect(walk.count == 4)
        #expect(walk[1].pitch - walk[0].pitch == 4, "Major third over C")
        let nextRoot = bass(project).first { $0.tick == barTicks }!.pitch
        #expect(walk[3].pitch == nextRoot - 1, "Beat 4 steps into the next chord from below")
        try BackingEditor.update([id], in: &project) { $0.bass = .eighths; $0.energy = .calm }
        #expect(bass(project).filter { $0.tick < barTicks }.count == 4, "Calmer eighths are quarters")
    }

    @Test func aBassStyleAddsTheBassTrackWhenMissing() throws {
        var project = Project(name: "No bass")
        #expect(!project.tracks.contains { $0.role == .bass })
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.bass = .octaves }
        #expect(project.tracks.filter { $0.role == .bass }.count == 1)
        try project.validate()
    }

    @Test func calmerDrumsThinOutAndDenserDrumsFillIn() throws {
        var project = Project.demo()
        let id = project.sections[0].id
        project.patterns[1].drums.append(DrumEvent(tick: 240, pad: 1, velocity: 30))   // a ghost snare
        let drums = { (p: Project) in Compiler.notes(p).filter { $0.pad >= 0 } }
        let written = drums(project)
        try BackingEditor.update([id], in: &project) { $0.energy = .calm }
        let calm = drums(project)
        #expect(calm.count == written.count - 1, "The ghost note goes; the eighth hats stay")
        #expect(calm.allSatisfy { note in note.velocity <= (written.first { $0.tick == note.tick && $0.pad == note.pad }?.velocity ?? 127) })
        try BackingEditor.update([id], in: &project) { $0.energy = .dense }
        let dense = drums(project)
        #expect(dense.filter { $0.pad == 2 }.count == 2 * written.filter { $0.pad == 2 }.count, "Sixteenth hats")
        #expect(dense.contains { $0.pad == 9 && $0.tick == 0 }, "A crash on the first beat")
        #expect(project.patterns[1].drums.count == written.count, "The pattern itself is not changed")
    }

    @Test func compilationCacheNoticesBackingChanges() throws {
        var project = Project.demo()
        var cache = MusicCompilationCache()
        let first = cache.notes(project)
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .strum }
        #expect(cache.notes(project) != first)
        #expect(cache.notes(project) == Compiler.notes(project))
    }

    /// 57: the handpan ripple follows the scale, so a new scale or key recompiles it.
    @Test func compilationCacheNoticesAHandpanScaleChange() throws {
        var project = Project.demo()
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .handpan }
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &project)
        var cache = MusicCompilationCache()
        let kurd = cache.notes(project)
        try ScaleEditing.setScale(ScaleCatalog.kind("pygmy"), root: 2, in: &project)
        #expect(cache.notes(project) == Compiler.notes(project), "The cache follows the new scale")
        #expect(cache.notes(project) != kurd)
        try ScaleEditing.setScale(ScaleCatalog.kind("pygmy"), root: 4, in: &project)
        #expect(cache.notes(project) == Compiler.notes(project), "…and a new key")
    }

    @Test func backingSurvivesSavingAndOlderFilesStillOpen() throws {
        var project = Project.demo()
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .handpan; $0.bass = .ostinato; $0.energy = .dense; $0.rhythm = "lofi-dusty" }
        let data = try JSONEncoder().encode(project)
        let loaded = try JSONDecoder().decode(Project.self, from: data)
        #expect(loaded.sections[0].backing == SectionBacking(texture: .handpan, bass: .ostinato, energy: .dense, rhythm: "lofi-dusty"))
        let old = try JSONEncoder().encode(Project.demo())
        #expect(try JSONDecoder().decode(Project.self, from: old).sections[0].backing == nil)
    }
}

struct BackingEditingTests {
    private func eightBars() -> Project {
        var project = Project(name: "Song", bars: 8)
        project.tracks.append(Track(role: .bass))
        return project
    }

    @Test func aRhythmGoesOnlyToTheChosenBars() throws {
        var project = eightBars()
        let id = project.sections[0].id
        let preset = BeatPreset.library.first { $0.id == "house-909" } ?? BeatPreset.library[0]
        try BackingEditor.placeRhythm(preset, at: .init(sectionID: id, bars: 2..<4), in: &project)
        let hits = Compiler.notes(project).filter { $0.pad >= 0 }
        #expect(!hits.isEmpty && hits.allSatisfy { $0.tick >= 2 * barTicks && $0.tick < 4 * barTicks })
        #expect(project.sections[0].backing?.rhythm == nil, "Part of a section is not labelled")
        try BackingEditor.placeRhythm(preset, at: .init(sectionID: id), in: &project)
        #expect(Set(Compiler.notes(project).filter { $0.pad >= 0 }.map { $0.tick / barTicks }) == Set(0..<8), "The whole part loops the beat")
        #expect(project.sections[0].backing?.rhythm == preset.id)
        #expect(project.bpm == 120, "The song keeps its tempo")
    }

    @Test func rhythmTableFiltersByGenreNameOrTempo() {
        let all = BackingEditor.rhythmTable()
        #expect(all.reduce(0) { $0 + $1.presets.count } == BeatPreset.library.count)
        let house = BackingEditor.rhythmTable(matching: "house")
        #expect(!house.isEmpty && house.allSatisfy { group in group.genre == .house || group.presets.allSatisfy { $0.title.lowercased().contains("house") } })
    }

    @Test func chordsByBarsWithQuickLengthsAndFill() throws {
        var project = eightBars()
        let id = project.sections[0].id
        #expect(BackingEditor.quickBeats == [2, 4, 8, 16])
        let am = Chord(root: 9, quality: .minor), f = Chord(root: 5), c = Chord(root: 0), g = Chord(root: 7)
        try BackingEditor.writeChords([.init(am, beats: 8), .init(f, beats: 4), .init(c, beats: 2), .init(g, beats: 2)], sectionID: id, fill: false, in: &project)
        var slots = BackingEditor.chordSlots(project, sectionID: id)
        #expect(slots.map(\.beats) == [8, 4, 2, 2] && slots.map(\.chord.root) == [9, 5, 0, 7])
        #expect(Arrangement.harmony(project, section: project.sections[0]).last.map { $0.tick + $0.duration } == 4 * barTicks, "The rest stays silent")
        try BackingEditor.writeChords([.init(am, beats: 8), .init(f, beats: 4), .init(c, beats: 2), .init(g, beats: 2)], sectionID: id, fill: true, in: &project)
        slots = BackingEditor.chordSlots(project, sectionID: id)
        #expect(slots.count == 8 && BackingEditor.beats(slots) == 32, "Repeated to the end of the eight bars")
        #expect(throws: BackingEditor.BackingError.noChords) { try BackingEditor.writeChords([], sectionID: id, fill: true, in: &project) }
    }

    @Test func repeatTheFirstBarToFourOrEightBars() throws {
        var project = Project(name: "Idea", bars: 1)
        project.patterns[0].chords = [ChordEvent(tick: 0, duration: 1920, chord: Chord(root: 9, quality: .minor)), ChordEvent(tick: 1920, duration: 1920, chord: Chord(root: 5))]
        project.patterns[1].drums = [DrumEvent(tick: 0, pad: 0), DrumEvent(tick: 960, pad: 1), DrumEvent(tick: 2880, pad: 1)]
        let id = project.sections[0].id
        #expect(BackingEditor.firstBarOnlyTracks(project, sectionID: id) == [0, 1])
        try BackingEditor.repeatFirstBar(sectionID: id, toBars: 4, in: &project)
        #expect(project.sections[0].length == 4 * barTicks)
        let notes = Compiler.notes(project)
        for bar in 1..<4 {
            let inBar = notes.filter { $0.tick >= bar * barTicks && $0.tick < (bar + 1) * barTicks }.map { NoteKey(tick: $0.tick - bar * barTicks, pitch: $0.pitch) }
            let first = notes.filter { $0.tick < barTicks }.map { NoteKey(tick: $0.tick, pitch: $0.pitch) }
            #expect(Set(inBar) == Set(first), "Bar \(bar + 1) repeats bar 1")
        }
        #expect(BackingEditor.firstBarOnlyTracks(project, sectionID: id).isEmpty, "No more suggestion once filled")
        #expect(throws: BackingEditor.BackingError.noFirstBar) { try BackingEditor.repeatFirstBar(sectionID: id, toBars: 8, in: &project) }
    }

    @Test func repeatingGrowsAPartInTheMiddleAndMovesTheRest() throws {
        var project = Project(name: "Two", bars: 4)
        try SectionEditing.append(name: "Chorus", bars: 1, to: &project)
        let chorus = project.sections[1].id
        let chorusClip = project.tracks[1].clips.first { $0.start == 4 * barTicks }!
        let index = project.patterns.firstIndex { $0.id == chorusClip.patternID }!
        project.patterns[index].drums = [DrumEvent(tick: 0, pad: 0)]
        try SectionEditing.append(name: "Outro", bars: 2, to: &project)
        try BackingEditor.repeatFirstBar(sectionID: chorus, toBars: 8, in: &project)
        #expect(project.sections.map { $0.length / barTicks } == [4, 8, 2])
        #expect(project.sections[2].start == 12 * barTicks)
        #expect(Compiler.notes(project).filter { $0.pad == 0 }.count == 8)
    }

    @Test func afterAFinishedVerseComesAChorusWithLiftedChordsAndMoreEnergy() throws {
        var project = Project.demo()
        let verse = project.sections[0].id
        try BackingEditor.update([verse], in: &project) { $0.texture = .broken; $0.bass = .eighths }
        let next = try #require(BackingEditor.nextPart(project, after: verse))
        #expect(next.name == "Chorus" && next.energy == .dense)
        let chorus = try BackingEditor.makeNextPart(next, localizedName: "Chorus", in: &project)
        #expect(project.sections.map(\.name) == ["Verse", "Chorus"])
        let slots = BackingEditor.chordSlots(project, sectionID: chorus)
        #expect(slots.map(\.chord.root) == [5, 7, 0, 9], "Starts on IV: F G C Am")
        #expect(project.sections[1].backing == SectionBacking(texture: .broken, bass: .eighths, energy: .dense))
        #expect(!Arrangement.materialize(project, track: project.tracks[1], section: project.sections[1]).drums.isEmpty, "The beat comes along")
        #expect(BackingEditor.nextPart(project, after: verse) == nil, "Only after the last part")
        #expect(BackingEditor.nextPart(project, after: chorus)?.name == "Bridge")
    }

    @Test func anUnfinishedPartGetsNoNextStep() {
        let project = Project(name: "Empty")
        #expect(BackingEditor.nextPart(project, after: project.sections[0].id) == nil)
    }

    @Test func liftedChordsForASingleChordPartUseTheKey() {
        let slots = BackingEditor.liftedChords([.init(Chord(root: 2, quality: .minor), beats: 8)], keyRoot: 2, minor: true)
        #expect(slots.map(\.chord.root) == [10, 5, 0, 9], "D minor: B♭ F C Am")
        #expect(slots.allSatisfy { $0.beats == 8 })
    }
}

private struct NoteKey: Hashable { let tick: Int; let pitch: Int }

struct ClaudeBackingTests {
    private func answer(_ plan: [String: Any], stop: String = "end_turn") throws -> Data {
        let text = String(data: try JSONSerialization.data(withJSONObject: plan), encoding: .utf8)!
        return try JSONSerialization.data(withJSONObject: [
            "model": "claude-opus-5-5", "stop_reason": stop,
            "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]],
            "usage": ["input_tokens": 3000, "output_tokens": 1500, "cache_read_input_tokens": 0],
        ])
    }
    private func part(_ name: String, bars: Int, chords: [(String, Int)], rhythm: String = "acoustic-handpan-pulse", bass: String = "ostinato", texture: String = "handpan", energy: String = "normal") -> [String: Any] {
        ["name": name, "bars": bars, "chords": chords.map { ["symbol": $0.0, "beats": $0.1] }, "rhythm": rhythm, "bass": bass, "texture": texture, "energy": energy]
    }

    @Test func theRequestAsksForJSONInTheSchemaWithFallbacksAndNoLyrics() throws {
        var project = Project.demo()
        project.sections[0].lyrics = "secret words"
        let brief = BackingBrief(style: "handpan", mood: "спокойно", form: .keep, lockedSections: BackingBrief.lockingWrittenChords(project))
        let body = try JSONSerialization.jsonObject(with: try ClaudeBacking.requestBody(brief, project: project, model: .best)) as! [String: Any]
        #expect(body["model"] as? String == "claude-opus-5-5")
        #expect(body["fallbacks"] as? String == "default")
        let format = (body["output_config"] as? [String: Any])?["format"] as? [String: Any]
        #expect(format?["type"] as? String == "json_schema")
        let user = (((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        #expect(user.contains("keep chords exactly: C 4, Am 4, F 4, G 4"))
        #expect(!user.contains("secret") && !user.contains("First light"), "Lyrics and the project name stay on the device")
        let blocks = body["system"] as? [[String: Any]] ?? []
        // 66: the safety preamble first; it is cached with the primer, whose mark follows it.
        #expect(blocks.count == 3 && blocks.dropFirst().allSatisfy { ($0["cache_control"] as? [String: Any])?["type"] as? String == "ephemeral" }, "Primer and task instructions are cached")
        #expect(blocks.first?["text"] as? String == ClaudeSafety.preamble && blocks.first?["cache_control"] == nil)
        let system = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        #expect(blocks[1]["text"] as? String == ClaudePrimer.text, "The primer is the same for every task")
        #expect(system.contains("acoustic-frame-dumtak") && system.contains("handpan: ") && system.contains("TASK: ARRANGE A BACKING"))
        let schema = format?["schema"] as? [String: Any]
        let sections = ((schema?["properties"] as? [String: Any])?["sections"] as? [String: Any])?["items"] as? [String: Any]
        #expect((sections?["additionalProperties"] as? Bool) == false)
    }

    @Test func lockedChordsSurviveAnAnswerThatChangesThem() throws {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        let brief = BackingBrief(style: "handpan", form: .keep, lockedSections: BackingBrief.lockingWrittenChords(project))
        #expect(brief.lockedSections == [project.sections[0].id])
        let data = try answer(["title": "x", "tempo": 300, "key": ["root": "D", "mode": "minor"], "explanation": "Спокойный фон.",
                               "sections": [part("Verse", bars: 4, chords: [("Bm", 16)]), part("Hook", bars: 12, chords: [("Bb", 8), ("Xyz", 4), ("F", 4)], energy: "dense"), part("Extra", bars: 4, chords: [])]])
        let (plan, usage) = try ClaudeBacking.plan(from: data)
        #expect(usage.outputTokens == 1500 && abs(usage.dollars - (3000 * 4 + 1500 * 20) / 1_000_000) < 1e-9)
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: project)
        let verse = BackingEditor.chordSlots(result.project, sectionID: project.sections[0].id)
        #expect(verse.map(\.chord.root) == [0, 9, 5, 7], "The verse keeps C Am F G")
        #expect(result.project.sections.map(\.name) == ["Verse", "Chorus"] && result.project.sections[1].length == 4 * barTicks, "Parts and bars kept")
        let chorus = BackingEditor.chordSlots(result.project, sectionID: project.sections[1].id)
        #expect(chorus.map(\.chord.root) == [10, 10, 5].prefix(chorus.count).map { $0 } || chorus.first?.chord.root == 10)
        #expect(result.repairs.contains { $0.contains("Xyz") }, "The unknown chord is reported")
        #expect(result.project.bpm == project.bpm && result.project.keyRoot == 0, "Key and tempo kept")
        #expect(result.project.sections[1].backing?.energy == .dense && result.project.sections[0].backing?.texture == .handpan)
        #expect(result.changes.count == 2 && result.changes[0].keptChords && !result.changes[1].keptChords)
        #expect(result.project.tracks.map(\.id) == project.tracks.map(\.id), "Tracks and their sounds stay")
    }

    @Test func aFreeFormBuildsNewPartsWithinTheLimits() throws {
        let project = Project.demo()
        let brief = BackingBrief(style: "lofi", keepKeyAndTempo: false, form: .free)
        let parts = (0..<10).map { part("Part \($0)", bars: 20, chords: [("Am7", 4), ("D9", 4)], rhythm: "lofi-dusty", bass: "nope", texture: "pad", energy: "calm") }
        let data = try answer(["title": "x", "tempo": 72, "key": ["root": "A", "mode": "minor"], "explanation": "Chill.", "sections": parts])
        let result = try ClaudeBacking.candidate(try ClaudeBacking.plan(from: data).plan, brief: brief, project: project)
        #expect(result.project.sections.count == 4, "Four parts of 16 bars fill the 64-bar limit")
        #expect(result.project.length == 64 * barTicks)
        #expect(result.project.bpm == 72 && result.project.keyRoot == 9 && result.project.minor)
        #expect(result.project.sections.allSatisfy { $0.backing?.bass == .held }, "An unknown bass falls back to held")
        #expect(result.repairs.contains { $0.contains("16") })
        try result.project.validate()
    }

    @Test func appendAddsPartsAfterTheSongAndLeavesItAlone() throws {
        let project = Project.demo()
        let data = try answer(["title": "x", "tempo": 120, "key": ["root": "C", "mode": "major"], "explanation": "Chorus.",
                               "sections": [part("Chorus", bars: 8, chords: [("F", 4), ("G", 4), ("C", 4), ("Am", 4)], rhythm: "none", energy: "dense")]])
        let result = try ClaudeBacking.candidate(try ClaudeBacking.plan(from: data).plan, brief: BackingBrief(form: .append), project: project)
        #expect(result.project.sections.map(\.name) == ["Verse", "Chorus"])
        #expect(Compiler.notes(result.project, range: 0..<project.length) == Compiler.notes(project), "The verse sounds the same")
        #expect(BackingEditor.chordSlots(result.project, sectionID: result.project.sections[1].id).count == 8)
    }

    @Test func refusalsTruncationAndBrokenJSONAreErrors() throws {
        #expect(throws: ClaudeComposerError.refused) { try ClaudeBacking.plan(from: try answer([:], stop: "refusal")) }
        #expect(throws: ClaudeComposerError.truncated) { try ClaudeBacking.plan(from: try answer([:], stop: "max_tokens")) }
        #expect(throws: ClaudeComposerError.self) { try ClaudeBacking.plan(from: try answer(["title": "only"])) }
        #expect(ClaudeComposerResponse.errorMessage(Data(#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#.utf8)) == "Overloaded")
    }
}

struct OfflineComposerAndHintTests {
    @Test func styleWordsInEnglishOrRussianPickAGenre() {
        #expect(RulesBackingComposer.genre(for: "спокойный фон под хэндпан") == .acoustic)
        #expect(RulesBackingComposer.genre(for: "Lo-fi beat") == .lofi)
        #expect(RulesBackingComposer.genre(for: "джаз") == .jazz)
        #expect(RulesBackingComposer.genre(for: "") == nil)
        #expect(RulesBackingComposer.fit(140, 70) == 0, "Double time fits")
    }

    @Test func theOfflinePlanUsesTheSameTemplatesAndApplies() throws {
        let project = Project.demo()
        // 61: a style word brings the beat ("handpan" alone names only an instrument: no drums).
        let plan = RulesBackingComposer.plan(BackingBrief(style: "acoustic handpan", form: .free), project: project)
        // 65: one of ambient music's forms (`StyleForms`, a handpan is ambient), calm at its start.
        #expect(StyleForms.templates(.ambient, sub: nil).map(\.signature).contains(StyleForms.signature(plan.sections.map { ($0.name, $0.bars) })), "\(plan.sections.map(\.name))")
        #expect(plan.sections.allSatisfy { BeatPreset.preset($0.rhythm)?.genre == .acoustic })
        #expect(plan.sections[0].energy == "calm" && plan.sections.contains { $0.energy != "calm" })
        #expect(plan.instruments?.chords == "hang")
        let result = try ClaudeBacking.candidate(plan, brief: BackingBrief(style: "acoustic handpan", form: .free), project: project)
        #expect(result.repairs.isEmpty, "\(result.repairs)")
        #expect(result.project.length == plan.sections.reduce(0) { $0 + $1.bars } * barTicks)
        let verse = try #require(result.project.sections.first { StyleForms.letter($0.name) == "v" })
        #expect(verse.backing?.texture == .handpan && verse.backing?.bass == .ostinato)
    }

    @Test func anEmptySongSuggestsComposing() {
        let chip = HintEngine.next(Project(name: "New"), sectionID: nil)
        #expect(chip?.kind == "compose")
    }

    @Test func barOneOnlySuggestsRepeatingAndThenNextSteps() throws {
        var project = Project(name: "Idea", bars: 1)
        project.patterns[0].chords = [ChordEvent(tick: 0, chord: Chord(root: 9, quality: .minor))]
        project.patterns[1].drums = [DrumEvent(tick: 0, pad: 0), DrumEvent(tick: 1920, pad: 1)]
        let id = project.sections[0].id
        let chip = try #require(HintEngine.next(project, sectionID: id))
        #expect(chip.kind == "repeat-bar" && chip.options.count == 2)
        guard case .repeatBars(_, 1, 8) = chip.options[1].action else { Issue.record("8 bars"); return }
        try BackingEditor.repeatBars(sectionID: id, source: 1, toBars: 8, in: &project)
        let after = HintEngine.candidates(project, sectionID: id).map(\.kind)
        #expect(!after.contains("repeat-bar"))
        #expect(after.contains("move") && after.contains("next-part"))
        #expect(HintEngine.next(project, sectionID: id, dismissed: ["move"])?.kind == "next-part", "A dismissed kind is skipped")
    }

    @Test func chordsWithoutBeatAndBeatWithoutChords() throws {
        var project = Project.demo()
        project.patterns[1].drums = []
        #expect(HintEngine.candidates(project, sectionID: project.sections[0].id).contains { $0.kind == "add-rhythm" })
        project = Project.demo()
        project.patterns[0].chords = []
        let chip = HintEngine.candidates(project, sectionID: project.sections[0].id).first { $0.kind == "add-chords" }
        #expect(chip?.text.contains("C G Am F") == true, "\(chip?.text ?? "")")
    }

    @Test func outroAndExportOnceTheSongHasAShape() throws {
        var project = Project(name: "Song", bars: 8)
        project.patterns[0].chords = [ChordEvent(tick: 0, duration: 8 * barTicks, chord: Chord(root: 0))]
        try SectionEditing.append(name: "Chorus", bars: 8, to: &project)
        try SectionEditing.append(name: "Verse 2", bars: 8, to: &project)
        let kinds = HintEngine.candidates(project, sectionID: project.sections[0].id).map(\.kind)
        #expect(kinds.contains("outro") && kinds.contains("export"))
        #expect(!HintEngine.candidates(project, sectionID: project.sections[0].id, exported: true).map(\.kind).contains("export"))
        try HintEngine.addOutro("Outro", in: &project)
        #expect(project.sections.last?.name == "Outro" && project.sections.last?.backing?.energy == .calm)
        #expect(!HintEngine.candidates(project, sectionID: project.sections[0].id).map(\.kind).contains("outro"))
    }

    @Test func splitKeepsTheBackingOnBothHalves() throws {
        var project = Project(name: "Song", bars: 8)
        let id = project.sections[0].id
        try BackingEditor.update([id], in: &project) { $0.texture = .strum; $0.energy = .dense }
        let second = try BackingEditor.split(sectionID: id, atBar: 4, secondName: "Verse 2", in: &project)
        #expect(project.sections.map { $0.length / barTicks } == [4, 4])
        #expect(project.sections[1].id == second && project.sections[1].backing == project.sections[0].backing)
        try SectionEditing.duplicate(id, name: "Copy", in: &project)
        #expect(project.sections[1].backing?.texture == .strum, "Duplicating keeps the backing")
    }

    @Test func acousticBeatsArePlainHandDrumsWithoutAn808() {
        let acoustic = BeatPreset.presets(.acoustic)
        #expect(acoustic.count == 8)
        #expect(acoustic.allSatisfy { $0.bass == nil && BeatDraft($0).hitCount > 0 })
        #expect(acoustic.filter { RulesBackingComposer.fit($0.bpm, 90) <= 12 }.count >= 5)
    }
}

struct ChordEntryTests {
    @Test func dmForTwoBarsThenBbAndFFillAFourBarPart() throws {
        var project = Project(name: "Entry", bars: 4)
        let id = project.sections[0].id
        var beat = try BackingEditor.setChord(Chord(root: 2, quality: .minor), atBeat: 0, beats: 8, sectionID: id, in: &project)
        #expect(beat == 8)
        for root in [10, 5] { beat = try BackingEditor.setChord(Chord(root: root), atBeat: beat, beats: 4, sectionID: id, in: &project) }
        #expect(beat == 16, "The part is full")
        let timeline = BackingEditor.chordTimeline(project, sectionID: id)
        #expect(timeline.map(\.beats) == [8, 4, 4] && timeline.compactMap(\.chord).map(\.root) == [2, 10, 5])
        #expect(throws: MusicError.self) { try BackingEditor.setChord(Chord(root: 0), atBeat: 16, beats: 4, sectionID: id, in: &project) }
        // Overwriting bar 2 with G splits the held Dm.
        try BackingEditor.setChord(Chord(root: 7), atBeat: 4, beats: 4, sectionID: id, in: &project)
        #expect(BackingEditor.chordTimeline(project, sectionID: id).compactMap(\.chord).map(\.root) == [2, 7, 10, 5])
        try BackingEditor.removeChord(atBeat: 4, sectionID: id, in: &project)
        let gap = BackingEditor.chordTimeline(project, sectionID: id)
        #expect(gap.count == 4 && gap[1].chord == nil && gap[1].beats == 4, "A removed chord leaves a silent bar")
        // A long chord at the end is cut at the part's end.
        #expect(try BackingEditor.setChord(Chord(root: 0), atBeat: 12, beats: 16, sectionID: id, in: &project) == 16)
    }
}

struct BarRangeTests {
    @Test func selectedBarsRepeatAcrossPartsUpToTheSongEnd() throws {
        var project = Project(name: "Song", bars: 4)
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        project.patterns[0].chords = [ChordEvent(tick: barTicks, duration: barTicks, chord: Chord(root: 5))]
        project.patterns[1].drums = [DrumEvent(tick: barTicks, pad: 0), DrumEvent(tick: barTicks + 1920, pad: 1)]
        #expect(try BackingEditor.repeatRange(startBar: 1, bars: 1, times: 4, in: &project) == 4)
        let notes = Compiler.notes(project)
        #expect(Set(notes.filter { $0.pad == 0 }.map { $0.tick / barTicks }) == [1, 2, 3, 4], "Bars 2–5, across into the chorus")
        #expect(Set(notes.filter { $0.track == 0 }.map { $0.tick / barTicks }) == [1, 2, 3, 4])
        #expect(try BackingEditor.repeatRange(startBar: 4, bars: 1, times: 8, in: &project) == 4, "Stops at the song end")
        #expect(throws: BackingEditor.BackingError.self) { try BackingEditor.repeatRange(startBar: 0, bars: 1, times: 2, in: &project) }
    }
}

struct NextPartVariantTests {
    @Test func chorusWithNewChordsAndAHalfLengthBridge() throws {
        var project = Project(name: "Song", bars: 8)
        project.patterns[0].chords = [ChordEvent(tick: 0, duration: 4 * barTicks, chord: Chord(root: 0)), ChordEvent(tick: 4 * barTicks, duration: 4 * barTicks, chord: Chord(root: 7))]
        project.patterns[1].drums = [DrumEvent(tick: 0, pad: 0)]
        let verse = project.sections[0].id
        let next = try #require(BackingEditor.nextPart(project, after: verse))
        let chip = try #require(HintEngine.candidates(project, sectionID: verse).first { $0.kind == "next-part" })
        #expect(chip.options.count == 4, "Chorus ↑, New chords, Bridge ↓, Stay")
        var withChorus = project
        let chorus = try BackingEditor.makeNextPart(next.with(.newChords), localizedName: "Chorus", in: &withChorus)
        #expect(BackingEditor.chordSlots(withChorus, sectionID: chorus).prefix(4).map(\.chord.root) == [5, 7, 9, 0], "IV V vi I")
        #expect(withChorus.sections[1].backing?.energy == .dense && withChorus.sections[1].backing?.texture == .pulse)
        var withBridge = project
        let bridge = try BackingEditor.makeNextPart(next.with(.bridge), localizedName: "Bridge", in: &withBridge)
        #expect(withBridge.sections[1].length == 4 * barTicks, "Half as long")
        #expect(withBridge.sections[1].backing == SectionBacking(texture: .pad, bass: .held, energy: .calm))
        #expect(BackingEditor.chordSlots(withBridge, sectionID: bridge).first?.chord.root == 9, "Starts on vi")
    }
}
