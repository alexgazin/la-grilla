import Testing
@testable import MusicDomain

/// 67 · Andrey on build 65: rapcore and two kinds of space chillout opened on the same keys sound, the
/// same key and chords; only the tempo moved, so the old intro was recognisable by the third second.
@Suite struct Build67VarietyTests {
    static let prompts = ["рэпкор с тяжёлыми гитарами", "космический чиллаут с лёгким битом", "космический эмбиент чиллаут, медленно",
                          "лондонский джаз, духовые, ханг", "грустный лоу-фай хип-хоп", "латиноамериканский фанк, энергично"]

    static func draft(_ prompt: String, seed: UInt32) throws -> Project {
        var base = TrackBrief(); base.seed = seed
        let brief = try base.suggesting(prompt)
        return try PreparedTrackDraft.arrangedProject(brief: brief, name: "Draft", sourcePrompt: prompt)
    }

    @Test func everyRequestOfAndreysIsUnderstood() throws {
        for prompt in Self.prompts { _ = try Self.draft(prompt, seed: 1) }
    }

    @Test func requestsAndVariationsDoNotShareOneKeyAndTempo() throws {
        var openings = Set<String>()
        for prompt in Self.prompts {
            var keys = Set<String>()
            for seed: UInt32 in 1...4 {
                let project = try Self.draft(prompt, seed: seed)
                keys.insert("\(project.keyRoot)\(project.minor)")
                openings.insert("\(project.keyRoot)\(project.minor)@\(Int(project.bpm))")
            }
            #expect(keys.count >= 2, "New variation moves the key: \(prompt)")
        }
        #expect(openings.count >= 18, "24 drafts, few repeated openings (\(openings.count))")
    }

    @Test func rapcorePlaysHeavyGuitarsOverARockKit() throws {
        let project = try Self.draft("рэпкор с тяжёлыми гитарами", seed: 1)
        let sounds = project.tracks.compactMap { $0.studioSound ?? $0.instrumentSample?.name }
        #expect(sounds.contains("electric-overdrive"), "\(sounds)")
        #expect(!sounds.contains("steel-guitar"), "\(sounds)")
        #expect(project.tracks.contains { $0.role == .drums && !$0.clips.isEmpty })
    }

    @Test func writtenKeysTemposAndChordsStay() throws {
        let keyed = try TrackBrief().suggesting("лоу-фай хип-хоп в ре миноре, 90 bpm")
        #expect(keyed.root == 2 && keyed.minor && keyed.tempo == 90)
        var picked = TrackBrief(); picked.root = 5; picked.chordText = "F Bb C F"
        let edited = try picked.suggesting("add a saxophone")
        #expect(edited.root == 5 && edited.chordText == "F Bb C F", "An instrument wish keeps the musician's key")
    }

    @Test func newVariationsChangeTheBand() throws {
        for prompt in ["грустный лоу-фай хип-хоп", "латиноамериканский фанк, энергично", "лондонский джаз, духовые, ханг"] {
            var bands = Set<String>()
            for seed: UInt32 in 1...6 {
                let project = try Self.draft(prompt, seed: seed)
                bands.insert(project.tracks.map { $0.studioSound ?? $0.instrumentSample?.name ?? ($0.synth != nil ? "synth" : "-") }.joined(separator: ","))
            }
            #expect(bands.count >= 3, "\(prompt): \(bands)")
        }
    }

    @Test func draftDrumsArePlayedLikeADrummer() throws {
        for prompt in ["грустный лоу-фай хип-хоп", "латиноамериканский фанк, энергично", "рэпкор с тяжёлыми гитарами"] {
            let project = try Self.draft(prompt, seed: 1)
            let drumPatterns = Set(project.tracks.filter { $0.role == .drums }.flatMap { $0.clips.map(\.patternID) })
            let hits = project.patterns.filter { drumPatterns.contains($0.id) }.flatMap(\.drums)
            #expect(!hits.isEmpty, "\(prompt)")
            let offGrid = hits.filter { $0.tick % (ppq / 4) != 0 }.count
            #expect(Double(offGrid) > Double(hits.count) * 0.5, "\(prompt): \(offGrid) of \(hits.count) hits leave the grid")
            #expect(Set(hits.map(\.velocity)).count >= 8, "\(prompt): accents, not one level")
        }
        #expect(LiveGroove.style(words: "deep house", genre: .house) == nil, "Machine styles stay on the grid")
    }

    @Test func claudesRiffPlaysInTheIntroAndChorusesItNames() throws {
        let project = Project.demo()
        let brief = BackingBrief(style: "funk", form: .free)
        var plan = RulesBackingComposer.plan(brief, project: project)
        let first = plan.sections[0].name
        plan.hook = HookPlan(track: "bass", bars: 2, notes: "E2:0:0.5 E2:0.75:0.25 G2:1.5:0.5 A2:2:1 B2:3.5:0.5 D3:4:0.5 E3:5:1 D3:6.5:0.5", parts: [first])
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: project).project
        let bass = try #require(result.tracks.first { $0.role == .bass })
        let section = try #require(result.sections.first { $0.name == first })
        let clip = try #require(bass.clips.first { $0.start == section.start })
        let notes = try #require(result.patterns.first { $0.id == clip.patternID }?.notes)
        #expect(notes.count >= 8 && notes.first?.pitch == 40 && notes.first?.tick == 0, "\(notes.prefix(3).map(\.pitch))")
        #expect(notes.contains { $0.tick == 2 * barTicks && $0.pitch == 40 }, "It repeats every two bars")
        // Nonsense notes play the composer's own bass, and say nothing breaks.
        plan.hook?.notes = "zz:1:1"
        #expect(throws: Never.self) { try ClaudeBacking.candidate(plan, brief: brief, project: project) }
        #expect(HookPlan.pitch("C#3") == 49 && HookPlan.pitch("Bb1") == 34 && HookPlan.pitch("H2") == nil)
    }
}
