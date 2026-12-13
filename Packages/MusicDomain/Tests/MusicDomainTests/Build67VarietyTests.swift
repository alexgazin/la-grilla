import Foundation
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
        // The derived bass plays no clips: the riff goes on a "Bass line" track with the bass's sound,
        // and the derived bass rests there. What plays is checked, not only what is stored.
        let line = try #require(result.tracks.firstIndex { $0.name == HookPlan.lineTrackName })
        let derived = try #require(result.tracks.firstIndex { $0.role == .bass })
        #expect(result.tracks[line].studioSound == result.tracks[derived].studioSound && result.tracks[line].synth == result.tracks[derived].synth)
        let section = try #require(result.sections.first { $0.name == first })
        let heard = Compiler.notes(result).filter { $0.tick >= section.start && $0.tick < section.start + section.length }
        let riff = heard.filter { $0.track == line }.sorted { $0.tick < $1.tick }
        #expect(riff.count >= 8 && riff.first?.pitch == 40 && abs((riff.first?.tick ?? 99) - section.start) < 60, "\(riff.prefix(3).map(\.pitch))")
        #expect(riff.contains { abs($0.tick - section.start - 2 * barTicks) < 60 && $0.pitch == 40 }, "It repeats every two bars")
        #expect(!heard.contains { $0.track == derived }, "The derived bass rests under the riff")
        #expect(result.sections.filter { $0.name != first }.contains { section in
            Compiler.notes(result).contains { $0.track == derived && $0.tick >= section.start && $0.tick < section.start + section.length }
        }, "and plays in the other parts")
        // Nonsense notes play the composer's own bass, and say nothing breaks.
        plan.hook?.notes = "zz:1:1"
        #expect(throws: Never.self) { try ClaudeBacking.candidate(plan, brief: brief, project: project) }
        let loose = HookPlan(track: "lead", bars: 2, notes: "G4:0 C5:0.75 r:1.5 E5:2:1", parts: []).events() ?? []
        #expect(loose.map(\.pitch) == [67, 72, 76] && loose[1].duration == Int(0.75 * Double(ppq)), "Lengths read from the next start; rests skipped")
        #expect(HookPlan.pitch("C#3") == 49 && HookPlan.pitch("Bb1") == 34 && HookPlan.pitch("H2") == nil)
    }

    /// Andrey's chillout on the real Claude: the plan's profile said "straight 16ths" while its verse
    /// played a downtempo beat, and the aligner swapped in a punk beat. A swap stays in the beat's genre.
    @Test func aStyleFeelNeverTurnsAChilloutBeatIntoPunk() throws {
        let profileJSON = #"{"density":"sparse","family":"","feel":"straight16","harmonicRhythm":"slow","kit":"lofi","space":"hall","substitutions":[],"voices":[]}"#
        let partJSON = #"{"bars":8,"bass":"held","chords":[{"beats":8,"symbol":"Ebm9"}],"energy":"normal","feel":"loose","name":"Verse 1","rhythm":"acoustic-downtempo","strumHand":"normal","texture":"arpeggio"}"#
        let plan = try JSONDecoder().decode(StyleProfilePlan.self, from: Data(profileJSON.utf8))
        let part = try JSONDecoder().decode(BackingPlan.Part.self, from: Data(partJSON.utf8))
        var repairs: [String] = []
        let style = try #require(MusicStyleProfile.resolve(words: "космический чиллаут с лёгким битом", plan: plan, repairs: &repairs))
        let original = try #require(BeatPreset.preset("acoustic-downtempo"))
        let beat = try #require(BeatPreset.preset(style.aligned(part, index: 0, bpm: 84, chordsInstrument: nil).part.rhythm))
        #expect(beat.genre == original.genre, "Got \(beat.id)")
    }

    /// Point 3 of the plan for Andrey: Claude writes the parts' own lines (up to 4 bars) and the
    /// drummer's fills, so two songs of one style no longer share the library's bass and turns.
    @Test func claudesLinesAndFillsPlayWhereItWroteThem() throws {
        let project = Project.demo()
        let brief = BackingBrief(style: "funk", form: .free)
        var plan = RulesBackingComposer.plan(brief, project: project)
        let drummed = try #require(plan.sections.dropLast().first { $0.rhythm != "none" && $0.bars >= 8 })
        plan.lines = [HookPlan(track: "bass", bars: 4, notes: "A1:0:0.5 C2:1:0.5 D2:2:1 E2:4:0.5 G2:5.5:0.5 A2:8:1 G2:12:2", parts: [drummed.name])]
        plan.fills = [FillPlan(part: drummed.name, lanes: ["snare:x.x.xxXX", "tomHigh:....x...", "tomLow:......Xx"])]
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: project).project
        let section = try #require(result.sections.first { $0.name == drummed.name })
        let bassLine = try #require(result.tracks.firstIndex { $0.name == HookPlan.lineTrackName })
        let line = Compiler.notes(result).filter { $0.track == bassLine && $0.tick >= section.start && $0.tick < section.start + section.length }.sorted { $0.tick < $1.tick }
        #expect(line.first?.pitch == 33 && line.contains { abs($0.tick - section.start - 4 * barTicks) < 60 && $0.pitch == 33 }, "The 4-bar line repeats: \(line.prefix(4).map(\.pitch))")
        let drums = try #require(result.tracks.first { $0.role == .drums })
        let hits = try #require(drums.clips.first { $0.start == section.start }.flatMap { clip in result.patterns.first { $0.id == clip.patternID }?.drums })
        let window = section.length - barTicks / 2
        #expect(hits.contains { $0.pad == 8 && $0.tick >= window - 60 } && hits.contains { $0.pad == 6 && $0.tick >= window - 60 }, "The toms end the part")
        #expect(result.sections.first { $0.name == drummed.name }?.transition?.fill == nil, "The ready-made fill gives way to Claude's")
        let mixed = try #require(FillPlan(part: "x", lanes: ["snare:....x.x.XxXx2222", "tomLow:......Xx"]).hits())
        #expect(mixed.window == barTicks && mixed.hits.filter { $0.pad == 6 }.allSatisfy { $0.tick >= barTicks / 2 }, "A half-bar lane plays the bar's last half")
        #expect(FillPlan(part: "x", lanes: ["snare:..x"]).hits() == nil && FillPlan(part: "x", lanes: ["bongo:xxxxxxxx"]).hits() == nil)
    }
}

