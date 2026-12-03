import Testing
import Foundation
@testable import MusicDomain

/// 60 · Voice 2.0 (group G, architect B2 `SungIdeaTests`): a hummed idea locks one part's melody note for note;
/// Claude's text carries note lines, never audio or take ids; the offline harmoniser fits the idea.
struct SungIdeaTests {
    /// A hummed D-minor idea: two bars with a pickup, bends and vibrato on two notes.
    static func hummed() -> [NoteEvent] {
        let pitches = [57, 62, 64, 65, 64, 62, 60, 62, 65, 69, 67, 65, 64, 62]
        var notes: [NoteEvent] = []
        var tick = 960 * 3 // a one-beat pickup before bar 2's downbeat in the take
        for (index, pitch) in pitches.enumerated() {
            var note = NoteEvent(tick: tick, duration: index == 0 ? 960 : 480, pitch: pitch, velocity: 90 + index)
            if index == 4 { note.expression = NoteExpression(bend: [BendPoint(tick: 0, cents: -60), BendPoint(tick: 120, cents: 0)]) }
            if index == 9 { note.expression = NoteExpression(vibrato: Vibrato(rateHz: 5.5, depthCents: 35, delayTicks: 120)) }
            notes.append(note)
            tick += note.duration
        }
        return notes
    }

    @Test func anIdeaFindsItsDownbeatPickupAndKey() throws {
        let idea = try #require(SungIdea.make(from: Self.hummed(), tempo: 96))
        #expect(idea.key.root == 2 && idea.key.minor, "D minor")
        #expect(idea.pickup >= 0 && idea.bars >= 2)
        #expect(idea.notes.first?.tick == -idea.pickup)
        #expect(!idea.isShort)
        let line = idea.planLine()
        #expect(line.hasPrefix("Locked melody for Chorus") && line.contains("D minor") && line.contains("96 BPM") && line.contains("bar 1:"))
        #expect(!line.contains("take") && !line.contains("base64") && !line.lowercased().contains("audio"), "Claude gets notes, never audio")
    }

    @Test func theLockedPartIsByteIdenticalAfterEnforcing() throws {
        var project = Project.demo()
        // Claude's draft: some other melody in the chorus.
        let idea = try #require(SungIdea.make(from: Self.hummed(), tempo: project.bpm, role: project.sections.first?.name ?? "Chorus"))
        let sections = SungIdeaLock.sections(for: idea, in: project)
        try #require(!sections.isEmpty)
        try project.addMelody()
        let repair = try SungIdeaLock.enforce(idea, on: &project)
        try project.validate()
        for section in SungIdeaLock.sections(for: idea, in: project) {
            let locked = SungIdeaLock.notes(in: project, section: section)
            let wanted = idea.partNotes.filter { $0.tick < section.length }
            #expect(locked.count == wanted.count)
            for (a, b) in zip(locked, wanted) {
                #expect(a.tick == b.tick && a.duration == b.duration && a.pitch == b.pitch && a.velocity == b.velocity && a.expression == b.expression)
            }
        }
        #expect(repair.movedNotes > 0, "Claude's notes there were put back")
        // Enforcing again changes nothing.
        let again = try SungIdeaLock.enforce(idea, on: &project)
        #expect(again.movedNotes == 0)
    }

    @Test func notForNoteOffLeavesClaudesNotes() throws {
        var project = Project.demo()
        var idea = try #require(SungIdea.make(from: Self.hummed(), tempo: 96))
        idea.exact = false
        let before = project
        #expect(try SungIdeaLock.enforce(idea, on: &project) == SungIdeaRepair())
        #expect(project == before)
        #expect(idea.planLine().contains("you may adjust"))
    }

    @Test func offlineHarmonyFitsTheIdea() throws {
        let idea = try #require(SungIdea.make(from: Self.hummed(), tempo: 96))
        var keyed = Project.demo()
        keyed.keyRoot = idea.key.root
        keyed.minor = idea.key.minor
        let chords = SungIdeaLock.harmonize(idea, keyed: keyed)
        #expect(chords.count == idea.bars)
        #expect(PhraseHarmonizer.coverage(idea.partNotes, chords: chords) >= 0.8)
        #expect(SungIdeaLock.chordsFit(idea, chords: chords))
    }

    @Test func aWholeSongBriefCarriesTheIdea() throws {
        let idea = try #require(SungIdea.make(from: Self.hummed(), tempo: 96))
        #expect(WholeSongBrief(sungIdea: idea).sungIdea == idea)
        #expect(WholeSongBrief().sungIdea == nil)
    }

    /// 60 integration: the plan request carries the idea's line under the notes consent (notes, never audio), and the
    /// built song keeps every chorus note for note over chords that fit it (the free harmonizer when they did not).
    @Test func wholeSongPlansAroundTheIdeaAndKeepsIt() throws {
        let idea = try #require(SungIdea.make(from: Self.hummed(), tempo: 96))
        let brief = WholeSongBrief(text: "warm pop about the sea", genre: .pop, language: .english, sungIdea: idea)
        #expect(brief.lockedMelody == WholeSongLockedMelody(idea: idea))
        let content = try SongPlanTask.content(.init(brief: brief, language: "en"))
        guard case .text(let text)? = content.first else { Issue.record("The plan request is text"); return }
        #expect(text.contains(idea.planLine()) && !text.lowercased().contains("audio"))
        #expect(SongPlanTask.profile.scopes.contains(.notes))
        let draft = try #require(try WholeSongPipeline.run(brief, mode: .rules).draft)
        let role = try #require(draft.lockedRole)
        let parts = draft.roles.indices.filter { draft.roles[$0] == role }.map { draft.project.sections[$0] }
        try #require(!parts.isEmpty)
        for section in parts {
            let length = min(section.length, idea.bars * barTicks)
            let kept = SungIdeaLock.notes(in: draft.project, section: section).filter { $0.tick < length }
            let wanted = idea.partNotes.filter { $0.tick < length }
            #expect(kept.count == wanted.count, "\(section.name) keeps the idea")
            for (a, b) in zip(kept, wanted) {
                #expect(a.tick == b.tick && a.duration == b.duration && a.pitch == b.pitch && a.velocity == b.velocity && a.expression == b.expression)
            }
        }
        let bars = min(idea.bars, parts[0].length / barTicks)
        #expect(SungIdeaLock.chordsFit(idea, chords: SungIdeaLock.chords(in: draft.project, section: parts[0], bars: bars)))
        try draft.project.validate()
    }
}
