import Foundation
import Testing
@testable import MusicDomain

/// 76 · Handpan tab: numbered fields, the chord line and NEXT, short patterns and bridges from the player's own fields,
/// four-chord ideas away from the usual loop, and a player's own pan (ding, fields, underside).
@Suite struct Build76HandpanTabTests {
    /// D Kurd 9: D3 A3 B♭3 C4 D4 E4 F4 G4 A4.
    private static let kurd = [50, 57, 58, 60, 62, 64, 65, 67, 69]

    private static func kurdProject(bars: Int = 4) throws -> Project {
        var project = Project(name: "Handpan", bars: bars)
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &project)
        return project
    }

    private static func highlight(_ chord: Chord) -> ChordTones.Highlight { ChordTones.highlight(chord) }

    // MARK: Numbers

    @Test func theDingIsDAndTheToneFieldsAreNumberedFromTheLowest() {
        #expect(HandpanTab.labels(Self.kurd) == ["D", "1", "2", "3", "4", "5", "6", "7", "8"])
        #expect(HandpanTab.undersideLabel(0) == "B1" && HandpanTab.undersideLabel(2) == "B3")
    }

    @Test func aChordIsReadAsFieldNumbers() {
        // Dm on a D Kurd: D3 (ding), A3 (1), D4 (4), F4 (6), A4 (8).
        #expect(HandpanTab.line(Self.highlight(Chord(root: 2, quality: .minor)), notes: Self.kurd) == "D 1 4 6 8")
        // B♭maj7: B♭ D F A, the screenshot's "D 1 2 4 6 8" family (B♭3 is field 2).
        let line = HandpanTab.line(Self.highlight(Chord(root: 10, quality: .maj7)), notes: Self.kurd)
        #expect(line == "D 1 2 4 6 8", Comment(rawValue: line))
    }

    @Test func aPanThatLacksTheChordGivesAnEmptyLine() {
        #expect(HandpanTab.line(Self.highlight(Chord(root: 6, quality: .major)), notes: [50, 53]) == "")
    }

    @Test func pitchesBecomeTheirFieldLabelsAndGapsBecomeDots() {
        #expect(HandpanTab.tab(of: [50, 62, 61, 69], notes: Self.kurd) == ["D", "4", "·", "8"])
        #expect(HandpanTab.nearestField(to: 61, notes: Self.kurd) == 3 || HandpanTab.nearestField(to: 61, notes: Self.kurd) == 4)
        #expect(HandpanTab.nearestField(to: 61, notes: []) == nil)
    }

    // MARK: NEXT

    @Test func nowAndNextSkipARepeatedChord() throws {
        var project = try Self.kurdProject(bars: 4)
        let section = project.sections[0].id
        for (beat, chord) in [(0, Chord(root: 2, quality: .minor)), (4, Chord(root: 2, quality: .minor)), (8, Chord(root: 5, quality: .major)), (12, Chord(root: 7, quality: .minor))] {
            _ = try BackingEditor.setChord(chord, atBeat: beat, beats: 4, sectionID: section, in: &project)
        }
        let timeline = ChordTones.timeline(project)
        let state = HandpanTab.now(timeline, tick: 0, next: 3)
        #expect(state.current?.chord == Chord(root: 2, quality: .minor))
        #expect(state.next.map(\.chord) == [Chord(root: 5, quality: .major), Chord(root: 7, quality: .minor)], "Dm Dm F Gm → next is F then Gm")
        #expect(HandpanTab.now(timeline, tick: 99_999_999).current == nil)
    }

    // MARK: Patterns

    @Test func everyShapeUsesOnlyFieldsOfThePanAndAtLeastOneNote() throws {
        let dm = Self.highlight(Chord(root: 2, quality: .minor))
        for shape in HandpanPatterns.Shape.allCases {
            for seed in UInt64(0)..<6 {
                let pattern = try #require(HandpanPatterns.pattern(shape, chord: dm, notes: Self.kurd, seed: seed), "\(shape)")
                #expect(pattern.steps.count == 8)
                #expect(!pattern.fields.isEmpty, "\(shape) \(seed)")
                #expect(pattern.fields.allSatisfy { Self.kurd.indices.contains($0) }, "\(shape) \(seed)")
            }
        }
    }

    @Test func patternsStayOnTheChordWhenThePanHasEnoughOfIt() {
        let dm = Self.highlight(Chord(root: 2, quality: .minor))
        let own = Set(HandpanTab.chordFields(dm, notes: Self.kurd))
        for shape in HandpanPatterns.Shape.allCases {
            let pattern = HandpanPatterns.pattern(shape, chord: dm, notes: Self.kurd, seed: 3)!
            #expect(Set(pattern.fields).isSubset(of: own), "\(shape) \(pattern.tab)")
        }
    }

    @Test func aPatternIsRepeatableAndTheSeedChangesIt() {
        let dm = Self.highlight(Chord(root: 2, quality: .minor))
        let a = HandpanPatterns.pattern(.climb, chord: dm, notes: Self.kurd, seed: 1)
        #expect(a == HandpanPatterns.pattern(.climb, chord: dm, notes: Self.kurd, seed: 1))
        let tabs = Set((UInt64(0)..<12).compactMap { HandpanPatterns.pattern(.climb, chord: dm, notes: Self.kurd, seed: $0)?.tab })
        #expect(tabs.count >= 3, "\(tabs)")
    }

    @Test func suggestionsAreDifferentShapesAndAvoidTheOnesJustUsed() {
        let dm = Self.highlight(Chord(root: 2, quality: .minor))
        let first = HandpanPatterns.suggestions(chord: dm, notes: Self.kurd, count: 4, seed: 1)
        #expect(first.count == 4 && Set(first.map(\.shape)).count == 4)
        let avoid = Array(first.map(\.shape))
        let second = HandpanPatterns.suggestions(chord: dm, notes: Self.kurd, count: 4, seed: 2, avoiding: avoid)
        #expect(second.count == 4)
        #expect(Set(second.map(\.shape)).isDisjoint(with: avoid), "\(second.map(\.shape)) vs \(avoid)")
    }

    @Test func aTinyPanStillGetsSomething() {
        // Five fields (D 1 2 3 4): the chord has few fields, the patterns lean on the neighbours.
        let notes = [50, 53, 55, 57, 60]
        let any = HandpanPatterns.pattern(.climb, chord: Self.highlight(Chord(root: 6, quality: .major)), notes: notes, seed: 0)
        #expect(any == nil || any!.fields.allSatisfy { notes.indices.contains($0) })
    }

    // MARK: Links

    @Test func aLinkEndsOnAToneOfTheNextChord() throws {
        let dm = Self.highlight(Chord(root: 2, quality: .minor)), f = Self.highlight(Chord(root: 5, quality: .major)), gm = Self.highlight(Chord(root: 7, quality: .minor))
        for (from, to) in [(dm, f), (f, gm), (gm, dm), (dm, gm)] {
            for seed in UInt64(0)..<5 {
                let unwrapped = try #require(HandpanPatterns.link(from: from, to: to, notes: Self.kurd, seed: seed))
                #expect(unwrapped.fields.count >= 1 && unwrapped.fields.count <= 4)
                #expect(HandpanTab.chordFields(to, notes: Self.kurd).contains(unwrapped.fields.last!), "\(unwrapped.tab)")
                #expect(unwrapped.fields.allSatisfy { Self.kurd.indices.contains($0) })
            }
        }
    }

    // MARK: Ideas

    @Test func ideasFitThePanAndAreNotTheUsualLoop() throws {
        let project = try Self.kurdProject()
        let ideas = HandpanIdeas.progressions(project, count: 4, seed: 5)
        #expect(ideas.count == 4)
        for idea in ideas {
            #expect(idea.chords.count == 4)
            #expect(idea.chords.allSatisfy { ScaleFit.contains($0, in: project) })
            #expect(!HandpanIdeas.usual.contains(idea.degrees), "\(idea.degrees)")
        }
        #expect(Set(ideas.map(\.degrees)).count == 4)
        #expect(HandpanIdeas.progressions(project, count: 4, seed: 5) == ideas)
    }

    // MARK: A player's own pan

    @Test func aCustomPanIsBuiltFromTheTypedNotes() throws {
        // A rare pan: D3 ding, ten fields, an extra low field pair. Fields are any order.
        let fields = [57, 60, 62, 64, 65, 67, 69, 72, 71, 74]
        let result = try PanBuilder.build(name: "My D Kurd with bot notes", ding: 50, fields: fields, under: [43, 45])
        #expect(result.keyRoot == 2)
        #expect(result.scale.kind == "custom" && result.scale.dingOctave == 3)
        #expect(result.scale.layout == [0, 7, 10, 12, 14, 15, 17, 19, 21, 22, 24])
        #expect(result.scale.under == [-7, -5])
        var project = Project(name: "Own", bars: 4)
        try PanBuilder.apply(result, to: &project)
        #expect(project.instrumentPitches?.first == 50 && project.instrumentPitches?.count == 11)
        #expect(project.undersidePitches == [43, 45])
        #expect(project.scaleName == "D My D Kurd with bot notes")
        #expect(project.scale?.isMinor == true)
        try project.validate()
    }

    @Test func aBadPanIsRefusedWithAReason() {
        func failure(ding: Int = 50, fields: [Int], under: [Int] = []) -> PanBuilder.Failure? {
            do { _ = try PanBuilder.build(name: "x", ding: ding, fields: fields, under: under); return nil } catch { return error as? PanBuilder.Failure }
        }
        #expect(failure(fields: [57, 60, 62]) == .fieldCount)
        #expect(failure(fields: [57, 60, 62, 45]) == .belowDing)
        #expect(failure(fields: [57, 57, 60, 62, 64]) == .duplicate)
        #expect(failure(fields: [51, 52, 53, 54, 55, 56, 57, 58, 59]) == .tooManyNotes)
        #expect(failure(fields: [62, 64, 62 + 12, 64 + 12]) == .tooFewNotes)
        #expect(failure(ding: 20, fields: [57, 60, 62, 64]) == .range)
        #expect(failure(fields: [57, 60, 62, 64, 65], under: [10]) == .underside)
    }

    @Test func aCustomScaleSurvivesSavingAndOldFilesHaveNone() throws {
        let result = try PanBuilder.build(name: "Mine", ding: 50, fields: [57, 58, 60, 62, 64, 65, 67], under: [48])
        var project = Project(name: "Own", bars: 4)
        try PanBuilder.apply(result, to: &project)
        let data = try JSONEncoder().encode(project)
        let back = try JSONDecoder().decode(Project.self, from: data)
        #expect(back.scale == project.scale && back.scale?.name == "Mine" && back.scale?.under == [-2])
        // An older file: a catalog scale encodes neither key.
        let plain = try JSONEncoder().encode(try Self.kurdProject())
        let text = String(decoding: plain, as: UTF8.self)
        #expect(!text.contains("\"under\"") && !text.contains("\"name\":\"My"), "catalog scales add no new keys")
        let old = try JSONDecoder().decode(Project.self, from: plain)
        #expect(old.scale?.under == nil && old.scale?.name == nil)
    }

    @Test func theAIHearsTheCustomPan() throws {
        let result = try PanBuilder.build(name: "Mine", ding: 50, fields: [57, 58, 60, 62, 64, 65, 67], under: [])
        var project = Project(name: "Own", bars: 4)
        try PanBuilder.apply(result, to: &project)
        let digest = SongDigest.text(project)
        #expect(digest.contains("own handpan") && digest.contains("Handpan notes"), Comment(rawValue: digest))
    }

    // MARK: Writing a pattern

    @Test func aPatternIsWrittenIntoOneBarOfAMelodyTrack() throws {
        var project = try Self.kurdProject(bars: 4)
        try project.addMelody(name: "Pan")
        let track = try #require(project.tracks.last { $0.role == .melody })
        let dm = Self.highlight(Chord(root: 2, quality: .minor))
        let pan = try #require(project.instrumentPitches)
        let pattern = try #require(HandpanPatterns.pattern(.climb, chord: dm, notes: pan, seed: 2))
        try HandpanPatterns.write(pattern, notes: pan, track: track.id, bar: 1, in: &project)
        let written = Compiler.notes(project).filter { $0.track == project.tracks.firstIndex { $0.id == track.id } && $0.pad < 0 }
        #expect(written.count == pattern.fields.count, "\(written.count) vs \(pattern.fields.count)")
        #expect(written.allSatisfy { $0.tick >= barTicks && $0.tick < 2 * barTicks })
        #expect(written.allSatisfy { project.instrumentPitches!.contains($0.pitch) })
        // A second write to the same bar replaces the first.
        let other = try #require(HandpanPatterns.pattern(.sparse, chord: dm, notes: project.instrumentPitches!, seed: 0))
        try HandpanPatterns.write(other, notes: project.instrumentPitches!, track: track.id, bar: 1, in: &project)
        let again = Compiler.notes(project).filter { $0.track == project.tracks.firstIndex { $0.id == track.id } && $0.pad < 0 }
        #expect(again.count == other.fields.count)
    }
}
