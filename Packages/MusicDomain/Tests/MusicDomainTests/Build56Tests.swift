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
