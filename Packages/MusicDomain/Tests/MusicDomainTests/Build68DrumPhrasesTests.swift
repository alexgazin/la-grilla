import Foundation
import Testing
@testable import MusicDomain

/// 68 · Claude's songs play real drummers' phrases (`DrumPhrases`, Groove MIDI Dataset, CC BY 4.0): every
/// hit where the drummer played it, one drummer per song, a real fill before the next part; Claude's own
/// fills, machine styles, locked and hand-made drums stay as they are.
@Suite struct Build68DrumPhrasesTests {
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
    static let file = repository.appendingPathComponent("Resources/Phrases/drums.json")
    static let library: DrumPhrases = (try? DrumPhrases.decode(Data(contentsOf: file))) ?? .empty

    static func plan(rhythm: String = "live-rock-2", tempo: Int = 120, fills: String = "") -> BackingPlan {
        let json = #"""
        {"title": "Test", "tempo": \#(tempo), "key": {"root": "E", "mode": "minor"}, "explanation": "",
         "instruments": {"bass": "", "chords": "", "drums": ""},
         "sections": [
           {"name": "Verse", "bars": 8, "chords": [{"symbol": "Em", "beats": 8}, {"symbol": "C", "beats": 8}], "rhythm": "\#(rhythm)", "bass": "rootFifth", "texture": "stabs", "energy": "calm"},
           {"name": "Chorus", "bars": 8, "chords": [{"symbol": "G", "beats": 8}, {"symbol": "D", "beats": 8}], "rhythm": "\#(rhythm)", "bass": "rootFifth", "texture": "stabs", "energy": "dense"},
           {"name": "Bridge", "bars": 4, "chords": [{"symbol": "Am", "beats": 8}, {"symbol": "B", "beats": 8}], "rhythm": "\#(rhythm)", "bass": "rootFifth", "texture": "stabs", "energy": "normal"},
           {"name": "Chorus 2", "bars": 8, "chords": [{"symbol": "G", "beats": 8}, {"symbol": "D", "beats": 8}], "rhythm": "\#(rhythm)", "bass": "rootFifth", "texture": "stabs", "energy": "dense"}
         ]\#(fills)}
        """#
        return try! JSONDecoder().decode(BackingPlan.self, from: Data(json.utf8))
    }

    static func compose(_ plan: BackingPlan, style: String, project: Project = .demo(), variation: Int = 0) throws -> Project {
        var brief = BackingBrief(style: style, keepKeyAndTempo: false, form: .free)
        brief.variation = variation
        return try DrumPhrases.$current.withValue(library) {
            try ClaudeBacking.candidate(plan, brief: brief, project: project).project
        }
    }

    /// The drum pattern that starts a part.
    static func drums(_ project: Project, _ name: String) throws -> Pattern {
        let section = try #require(project.sections.first { $0.name == name })
        let clip = try #require(project.tracks[1].clips.first { $0.start == section.start })
        return try #require(project.patterns.first { $0.id == clip.patternID })
    }

    /// The beat phrases a pattern plays from one of its bars on (every hit of the phrase's first bar, exactly).
    static func phrases(in pattern: Pattern, at bar: Int = 0) -> Set<String> {
        let start = bar * barTicks
        let played = Set(pattern.drums.map { "\($0.tick)/\($0.pad)/\($0.velocity)" })
        return Set(library.phrases.filter { phrase in
            phrase.kind == .beat && phrase.hits.contains { $0.tick < barTicks }
                && phrase.hits.filter { $0.tick < barTicks }.allSatisfy { played.contains("\(start + $0.tick)/\($0.pad)/\($0.velocity)") }
        }.map(\.id))
    }

    @Test func thePhrasesLoad() throws {
        let data = try Data(contentsOf: Self.file)
        #expect(data.count < 1_600_000, "\(data.count) bytes")
        #expect(Self.library.phrases.count > 400)
        #expect(Self.library.license == "CC-BY-4.0")
        let licence = try String(contentsOf: Self.repository.appendingPathComponent("Resources/Phrases/LICENSE-GMD.txt"), encoding: .utf8)
        #expect(licence.contains("Groove MIDI Dataset, Google LLC, CC BY 4.0, https://magenta.tensorflow.org/datasets/groove"))
        for style in ["rock", "punk", "funk", "soul", "hiphop", "jazz", "latin", "afrocuban", "afrobeat", "reggae", "pop", "country", "gospel", "neworleans", "blues"] {
            #expect(Self.library.phrases.contains { $0.style == style && $0.kind == .beat }, "\(style)")
        }
        #expect(Self.library.phrases.contains { $0.kind == .fill && $0.style == "rock" })
    }

    @Test func everyPhraseIsValid() {
        for phrase in Self.library.phrases {
            #expect(!phrase.hits.isEmpty && (phrase.kind == .beat ? [4, 8] : [1, 2]).contains(phrase.bars), "\(phrase.id)")
            #expect(phrase.hits.allSatisfy { (0..<phrase.length).contains($0.tick) && (0...15).contains($0.pad) && (1...127).contains($0.velocity) }, "\(phrase.id)")
            #expect((60...200).contains(phrase.bpm) && (1...10).contains(phrase.drummer), "\(phrase.id)")
        }
    }

    @Test func theDrummersTimingSurvives() {
        let hits = Self.library.phrases.flatMap(\.hits)
        let onGrid = hits.filter { $0.tick % (ppq / 4) == 0 }.count
        #expect(Double(onGrid) / Double(hits.count) < 0.2, "\(onGrid) of \(hits.count) on the sixteenths")
        // Ghost notes and accents as played, not a few fixed levels.
        #expect(Set(hits.map(\.velocity)).count > 100)
        #expect(hits.contains { $0.pad == 1 && $0.velocity < 40 })
    }

    @Test func aRockSongPlaysOneDrummersPhrasesAndFills() throws {
        let project = try Self.compose(Self.plan(), style: "rock")
        try project.validate()
        let verse = try Self.drums(project, "Verse"), chorus = try Self.drums(project, "Chorus")
        let template = try #require(verse.template)
        #expect(template.hasPrefix(DrumPhrases.templatePrefix + "rock:"), "\(template)")
        #expect(chorus.template == template, "One drummer for the song")
        #expect(try Self.drums(project, "Bridge").template?.components(separatedBy: ":").last == template.components(separatedBy: ":").last)
        // Real phrases, as played: off the grid, and different ones in neighbouring parts.
        let verseStart = Self.phrases(in: verse), chorusStart = Self.phrases(in: chorus)
        #expect(!verseStart.isEmpty && !chorusStart.isEmpty)
        #expect(verseStart.isDisjoint(with: chorusStart), "\(verseStart) / \(chorusStart)")
        #expect(verse.drums.filter { $0.tick % (ppq / 4) != 0 }.count * 2 > verse.drums.count)
        // A verse calmer than its chorus.
        func busy(_ pattern: Pattern) -> Double { Double(pattern.drums.count) * Double(pattern.drums.map(\.velocity).reduce(0, +)) / Double(max(1, pattern.drums.count)) }
        #expect(busy(verse) < busy(chorus) * 1.15)
        // A real fill in the verse's last bar(s), and the crash into the chorus.
        let fills = Self.library.phrases.filter { $0.kind == .fill }
        let played = Set(verse.drums.map { "\($0.tick)/\($0.pad)/\($0.velocity)" })
        let fill = fills.first { fill in
            let start = verse.length - fill.length
            return fill.hits.allSatisfy { played.contains("\(start + $0.tick)/\($0.pad)/\($0.velocity)") }
        }
        #expect(fill != nil, "The verse ends with a drummer's fill")
        let section = try #require(project.sections.first { $0.name == "Verse" })
        #expect(section.transition?.fill == nil)
        // Every hit of the song is its own event; the patterns stay within the limit.
        let ids = project.patterns.flatMap { $0.drums.map(\.id) }
        #expect(Set(ids).count == ids.count)
        #expect(project.patterns.count <= 128)
    }

    @Test func claudesOwnFillStays() throws {
        let fills = #", "fills": [{"part": "Verse", "lanes": ["snare:........XxXxXXXX", "tomHigh:....x.x.........", "kick:x..............."]}]"#
        let project = try Self.compose(Self.plan(fills: fills), style: "rock")
        try project.validate()
        let verse = try Self.drums(project, "Verse")
        #expect(verse.template?.hasPrefix(DrumPhrases.templatePrefix) == true, "The verse still plays the drummer's phrases")
        let start = verse.length - barTicks
        let snare = verse.drums.filter { $0.tick >= start + 8 * (ppq / 4) && $0.pad == 1 }.sorted { $0.tick < $1.tick }
        #expect(snare.map(\.tick) == (8..<16).map { start + $0 * (ppq / 4) }, "\(snare.map(\.tick))")
        #expect(snare.map(\.velocity) == [118, 96, 118, 96, 118, 118, 118, 118])
        // The drummer's beat plays before it, as played.
        #expect(!Self.phrases(in: verse).isEmpty)
    }

    @Test func aTrapSongKeepsItsMachine() throws {
        let project = try Self.compose(Self.plan(rhythm: "trap-classic", tempo: 140), style: "trap")
        #expect(!project.patterns.contains { $0.template?.hasPrefix(DrumPhrases.templatePrefix) == true })
        let verse = try Self.drums(project, "Verse")
        #expect(!verse.drums.isEmpty)
        #expect(DrumPhrases.styles(words: "rock", genre: .trap) == nil)
        #expect(DrumPhrases.styles(words: "techno", genre: .techno) == nil)
        #expect(DrumPhrases.styles(words: "boom bap", genre: .boomBap)?.first == "hiphop")
        // 84: metal keeps the rock drummers' backbeat; the punk phrases put its snare between the beats at metal tempos.
        #expect(DrumPhrases.styles(words: "heavy metal", genre: .rock) == ["rock", "punk"])
        #expect(DrumPhrases.styles(words: "punk rock", genre: .rock)?.first == "punk")
    }

    @Test func lockedDrumsStay() throws {
        var song = Project.demo()
        song.tracks[1].locked = true
        let project = try Self.compose(Self.plan(), style: "rock", project: song)
        #expect(!project.patterns.contains { $0.template?.hasPrefix(DrumPhrases.templatePrefix) == true })
        // Exactly what the song plays without the drummers' phrases.
        let without = try DrumPhrases.$current.withValue(.empty) {
            try ClaudeBacking.candidate(Self.plan(), brief: BackingBrief(style: "rock", keepKeyAndTempo: false, form: .free), project: song).project
        }
        func drums(_ project: Project) -> [String] {
            project.tracks[1].clips.compactMap { clip in project.patterns.first { $0.id == clip.patternID } }.flatMap(\.drums).map { "\($0.tick)/\($0.pad)/\($0.velocity)" }
        }
        #expect(drums(project) == drums(without))
        // And the library itself leaves a locked drum track alone.
        var beat = Project.demo()
        try BackingEditor.placeRhythm(try #require(BeatPreset.preset("live-rock-2")), at: .init(sectionID: beat.sections[0].id), in: &beat)
        beat.tracks[1].locked = true
        var locked = beat
        #expect(Self.library.perform(&locked, words: "rock", seed: 1, genre: .rock).isEmpty)
        #expect(locked == beat)
        beat.tracks[1].locked = nil
        #expect(Self.library.perform(&beat, words: "rock", seed: 1, genre: .rock).count == 1, "Unlocked, the same beat takes the phrases")
    }

    @Test func handMadeDrumsStay() throws {
        // The demo's drums are hand-made (no template); a kept form leaves them.
        var song = Project.demo()
        song.name = "Mine"
        var brief = BackingBrief(style: "rock", keepKeyAndTempo: true, form: .keep)
        brief.variation = 0
        let project = try DrumPhrases.$current.withValue(Self.library) { try ClaudeBacking.candidate(Self.plan(), brief: brief, project: song).project }
        #expect(!project.patterns.contains { $0.template?.hasPrefix(DrumPhrases.templatePrefix) == true })
    }

    @Test func theSameSeedPlaysTheSame() throws {
        func hits(_ project: Project) throws -> [[String]] {
            try ["Verse", "Chorus", "Bridge", "Chorus 2"].map { try Self.drums(project, $0).drums.map { "\($0.tick)/\($0.pad)/\($0.velocity)" } }
        }
        let first = try hits(Self.compose(Self.plan(), style: "rock"))
        let again = try hits(Self.compose(Self.plan(), style: "rock"))
        #expect(first == again)
    }

    @Test func aNeoSoulSongAtHalfTheTempoStillFindsADrummer() throws {
        var project = Project.demo()
        project.bpm = 70
        var rhythm = project
        let made = Self.library.perform(&rhythm, words: "neo soul", seed: 1, genre: .rnb)
        #expect(made.isEmpty, "The demo's hand-made drums stay")
        // A ready beat in its part takes the phrases.
        try BackingEditor.placeRhythm(try #require(BeatPreset.preset("live-soul-3")), at: .init(sectionID: project.sections[0].id), in: &project)
        let placed = Self.library.perform(&project, words: "neo soul", seed: 1, genre: .rnb)
        #expect(placed.count == 1)
        try project.validate()
    }
}
