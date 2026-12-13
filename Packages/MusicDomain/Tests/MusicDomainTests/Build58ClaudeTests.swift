import Foundation
import Testing
@testable import MusicDomain

/// 58 · Claude and the offline composer pick a feel (and a strumming hand) per part; applying a
/// plan writes the song's most common feel and a part's own only where it differs.
struct Build58ClaudeTests {
    static func threeParts() throws -> Project {
        var project = Project(name: "Plan", bars: 4)
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        try SectionEditing.append(name: "Outro", bars: 4, to: &project)
        return project
    }

    static func part(_ name: String, texture: String = "pulse", feel: String? = nil, hand: String? = nil, rhythm: String = "none") -> BackingPlan.Part {
        BackingPlan.Part(name: name, bars: 4, chords: [.init(symbol: "C", beats: 4), .init(symbol: "Am", beats: 4)], rhythm: rhythm, bass: "eighths",
                         texture: texture, energy: "normal", feel: feel, strumHand: hand)
    }

    static func plan(_ parts: [BackingPlan.Part]) -> BackingPlan {
        BackingPlan(title: "Plan", tempo: 100, key: .init(root: "C", mode: "major"), sections: parts, explanation: "Test")
    }

    @Test func theSchemaAsksForAFeelAndThePrimerExplainsIt() throws {
        let schema = try #require(ClaudeBacking.planSchema.foundation as? [String: Any])
        let item = ((schema["properties"] as? [String: Any])?["sections"] as? [String: Any])?["items"] as? [String: Any] ?? [:]
        #expect(Set(item["required"] as? [String] ?? []).contains("feel"))
        #expect(ClaudePrimer.text.contains("FEEL") && ClaudePrimer.text.contains("strumHand (strum texture only): tight|normal|lazy"))
        #expect(ClaudeBacking.instructions.contains("feel"))
    }

    @Test func aPlanWithoutAFeelLeavesTheSongOnTheGrid() throws {
        let project = try Self.threeParts()
        let result = try ClaudeBacking.candidate(Self.plan(["Verse", "Chorus", "Outro"].map { Self.part($0) }), brief: BackingBrief(form: .keep), project: project)
        #expect(result.project.feel == nil && result.project.sections.allSatisfy { $0.backing?.feel == nil && $0.backing?.strumHand == nil })
        #expect(result.changes.allSatisfy { $0.feel == FeelLevel.none })
        #expect(result.repairs.isEmpty, "\(result.repairs)")
    }

    @Test func theSongTakesTheMostCommonFeelAndAPartKeepsItsOwn() throws {
        let project = try Self.threeParts()
        let parts = [Self.part("Verse", feel: "natural"), Self.part("Chorus", texture: "strum", feel: "natural", hand: "lazy"), Self.part("Outro", feel: "none")]
        let result = try ClaudeBacking.candidate(Self.plan(parts), brief: BackingBrief(form: .keep), project: project)
        #expect(result.project.feel == .natural)
        #expect(result.project.sections[0].backing?.feel == nil && result.project.sections[1].backing?.feel == nil, "Parts like the song store nothing")
        #expect(result.project.sections[2].backing?.feel == FeelLevel.none, "The outro stays on the grid")
        #expect(result.project.sections[1].backing?.strumHand == .lazy)
        #expect(result.changes.map(\.feel) == [.natural, .natural, FeelLevel.none])
        #expect(result.changes[1].strumHand == .lazy && result.changes[1].feelLine == "Natural, lazy strum")
        #expect(result.repairs.isEmpty, "\(result.repairs)")
        // Only on the grid everywhere: the song stores nil.
        let flat = try ClaudeBacking.candidate(Self.plan(["Verse", "Chorus", "Outro"].map { Self.part($0, feel: "none") }), brief: BackingBrief(form: .keep), project: project)
        #expect(flat.project.feel == nil && flat.project.isClassicSound)
    }

    @Test func anUnknownFeelBecomesTheGenresAndAStrayHandIsDropped() throws {
        let project = try Self.threeParts()
        let lofi = try #require(BeatPreset.presets(.lofi).first)
        let parts = [Self.part("Verse", feel: "groovy", rhythm: lofi.id), Self.part("Chorus", feel: "loose", hand: "lazy", rhythm: lofi.id), Self.part("Outro", texture: "strum", feel: "loose", hand: "wobbly")]
        let result = try ClaudeBacking.candidate(Self.plan(parts), brief: BackingBrief(style: "lo-fi", form: .keep), project: project)
        #expect(result.project.feel == .loose, "“groovy” became lo-fi's Loose")
        #expect(result.repairs.contains { $0.contains("groovy") }, "\(result.repairs)")
        #expect(!result.repairs.contains { $0.contains("Chorus") && $0.contains("strum") }, "67: a hand on a pulse texture is dropped quietly")
        #expect(result.project.sections[1].backing?.strumHand == nil)
        #expect(result.repairs.contains { $0.contains("wobbly") })
        #expect(result.project.sections[2].backing?.strumHand == nil, "An unknown hand plays normally")
    }

    @Test func addedPartsKeepTheSongsFeel() throws {
        var project = try Self.threeParts()
        project.feel = .light
        let result = try ClaudeBacking.candidate(Self.plan([Self.part("Bridge", feel: "loose")]), brief: BackingBrief(form: .append), project: project)
        #expect(result.project.feel == .light, "The parts that were there keep sounding the same")
        #expect(result.project.sections.last?.backing?.feel == .loose)
    }

    @Test func everyGenreHasAFeelFromTheDesignersTable() {
        let table: [FeelLevel: Set<BeatPreset.Genre>] = [
            .none: [.techno, .chiptune],
            .light: [.trap, .drill, .house, .garage, .dnb, .phonk, .synthwave, .bass, .electro],
            .natural: [.pop, .rnb, .rock, .funk, .reggaeton, .afro, .boomBap, .westCoast, .jersey],
            .loose: [.lofi, .jazz, .acoustic, .world],
        ]
        #expect(table.values.map(\.count).reduce(0, +) == BeatPreset.Genre.allCases.count, "All 24 genres")
        for genre in BeatPreset.Genre.allCases {
            let expected = table.first { $0.value.contains(genre) }?.key
            #expect(RulesBackingComposer.feel(for: genre) == expected, "\(genre)")
        }
        #expect(SoundDefaults(feel: .natural).feel(for: .techno) == nil, "Techno stays on the grid")
        #expect(SoundDefaults(feel: .natural).feel(for: .lofi) == .loose)
        #expect(SoundDefaults(feel: .light).feel(for: nil) == .light, "No genre: the setting")
        #expect(RulesBackingComposer.strumHand(for: .lofi) == .lazy && RulesBackingComposer.strumHand(for: .pop) == nil)
    }

    @Test func theOfflinePlanCarriesTheGenresFeel() throws {
        let project = try Self.threeParts()
        let plan = RulesBackingComposer.plan(BackingBrief(style: "lo-fi", form: .keep), project: project)
        #expect(plan.sections.allSatisfy { $0.feel == "loose" })
        let rock = RulesBackingComposer.plan(BackingBrief(style: "rock", form: .keep), project: project)
        #expect(rock.sections.allSatisfy { $0.feel == "natural" })
        #expect(rock.sections.contains { $0.texture == "strum" && $0.strumHand == nil }, "Rock strums with the normal hand")
        let result = try ClaudeBacking.candidate(plan, brief: BackingBrief(style: "lo-fi", form: .keep), project: project)
        #expect(result.project.feel == .loose && result.repairs.isEmpty, "\(result.repairs)")
        let fixture = BackingTask.fixturePlan(BackingTask.Input(brief: BackingBrief(form: .keep), project: project, language: "en"))
        #expect(fixture.sections.allSatisfy { $0.feel != nil }, "The UI-test fixture carries a feel")
    }

    @Test func styleMemoryLearnsTheFeelOnlyFromAppliedSongs() throws {
        let project = try Self.threeParts()
        var memory = StyleMemoryProfile()
        memory.observe(project)
        memory.observe(project)
        #expect(memory.top(.feel).isEmpty, "A song on the grid teaches no feel")
        let parts = ["Verse", "Chorus", "Outro"].map { Self.part($0, texture: "strum", feel: "loose", hand: "lazy") }
        let applied = try ClaudeBacking.candidate(Self.plan(parts), brief: BackingBrief(form: .keep), project: project).project
        memory.observe(applied)
        #expect(memory.top(.feel) == ["Loose", "lazy strum"])
        let summary = try #require(memory.summary)
        #expect(summary.contains("feel: Loose, lazy strum"), "\(summary)")
        #expect(StyleMemoryProfile.Category.feel.title == "Feel")
    }
}
