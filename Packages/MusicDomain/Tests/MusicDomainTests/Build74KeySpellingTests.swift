import Foundation
import Testing
@testable import MusicDomain

/// 74 · the plan's key can be written any way a musician writes it; the song takes it, not the old key.
@Suite struct Build74KeySpellingTests {
    private func plan(key: String) throws -> BackingPlan {
        let json = #"""
        {"title": "Key", "tempo": 100, "key": {"root": "\#(key)", "mode": "major"}, "explanation": "",
         "instruments": {"chords": "", "bass": "", "melody": "", "drums": ""},
         "sections": [{"name": "Verse", "bars": 4, "chords": [{"symbol": "C", "beats": 4}, {"symbol": "G", "beats": 4}], "rhythm": "none", "bass": "held", "texture": "sustain", "energy": "normal"}]}
        """#
        return try JSONDecoder().decode(BackingPlan.self, from: Data(json.utf8))
    }

    @Test func otherSpellingsOfTheKeyAreRead() throws {
        let cases: [(String, Int)] = [("Db", 1), ("D♭", 1), ("C#", 1), ("G#", 8), ("Gb", 6), ("A♭", 8), ("Bb", 10), ("A#", 10), ("F♯", 6), ("E", 4)]
        for (name, pitchClass) in cases {
            var project = Project.demo()
            project.keyRoot = (pitchClass + 5) % 12
            let brief = BackingBrief(style: "pop", keepKeyAndTempo: false, form: .free)
            let result = try ClaudeBacking.candidate(plan(key: name), brief: brief, project: project)
            #expect(result.project.keyRoot == pitchClass, "\(name) → \(result.project.keyRoot)")
        }
    }

    @Test func anUnreadableKeyKeepsTheSongsKey() throws {
        var project = Project.demo()
        project.keyRoot = 7
        let brief = BackingBrief(style: "pop", keepKeyAndTempo: false, form: .free)
        let result = try ClaudeBacking.candidate(plan(key: "H sharp-ish"), brief: brief, project: project)
        #expect(result.project.keyRoot == 7)
    }
}

/// 74 · the bass follows the chord, not only its lowest note.
@Suite struct Build74BassToneTests {
    /// Pitch classes the bass plays over each chord of a two-chord song, with the chord's tones and the approach notes allowed.
    private func check(_ symbols: [String], bass: String) throws -> [String] {
        let plan = try Build74TheoryAuditTests.plan(key: "C", mode: "major", chords: symbols, texture: "sustain", bass: bass)
        let brief = BackingBrief(style: "pop", keepKeyAndTempo: false, form: .free)
        let project = try ClaudeBacking.candidate(plan, brief: brief, project: .demo()).project
        let timeline = ChordTones.timeline(project)
        var bad: [String] = []
        for note in Compiler.notes(project) where note.pad < 0 && note.instrument == 2 {
            guard let index = timeline.lastIndex(where: { $0.range.contains(note.tick) }) else { continue }
            let span = timeline[index]
            let next = timeline.indices.contains(index + 1) ? timeline[index + 1].chord : nil
            let tones = Set(span.chord.notes.map { (($0 + span.transpose) % 12 + 12) % 12 })
            let approach = Build74TheoryAuditTests.approachClasses(Chord(root: ((span.chord.root + span.transpose) % 12 + 12) % 12, quality: span.chord.quality), next: next)
            if !tones.union(approach).contains((note.pitch % 12 + 12) % 12) { bad.append("\(span.chord.symbol): \(note.pitch)") }
        }
        return bad
    }

    @Test func slashAndSuspendedChordsKeepTheBassOnTheirOwnTones() throws {
        for style in ["walking", "rootFifth", "ostinato", "octaves"] {
            let bad = try check(["G/B", "Csus4", "Dsus2", "Caug", "Am/E"], bass: style)
            #expect(bad.isEmpty, "\(style): \(bad.prefix(6))")
        }
    }
}
