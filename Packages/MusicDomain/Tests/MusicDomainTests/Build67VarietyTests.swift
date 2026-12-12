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
}
