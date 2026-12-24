import Foundation
import Testing
@testable import MusicDomain

/// Build 65 · "It circles around roughly the same chords, although my requests were in different
/// styles." The planners on this iPhone now take each style's own progressions (`StyleHarmony`),
/// a different one for verse, chorus and bridge, picked by the request's words and the variation;
/// Claude no longer reads the last song's chords as the start of a new one, and the style memory
/// sends no chords.
struct Build65HarmonyTests {
    /// Twelve requests in different styles, English and Russian, as a musician types them.
    static let requests = [
        "jazz ballad", "джазовый свинг", "slow blues", "bossa nova", "фанк", "reggae",
        "фламенко", "lo-fi chill", "synthwave", "deep house", "русский шансон", "rock anthem",
    ]

    static func chords(_ part: BackingPlan.Part) -> String { part.chords.map(\.symbol).joined(separator: " ") }

    /// 65: a new form's first verse (a jazz head, a funk groove, a theme) and first chorus (a hook,
    /// a drop, a shout chorus, a climax); the forms differ by style now (`StyleForms`).
    /// The first verse, or in a form without one (a DJ form's build and drop) its first part past the intro.
    static func verse(_ plan: BackingPlan) -> BackingPlan.Part? {
        plan.sections.first { StyleForms.letter($0.name) == "v" } ?? plan.sections.first { !["i", "o"].contains(StyleForms.letter($0.name)) }
    }
    static func chorus(_ plan: BackingPlan) -> BackingPlan.Part? { plan.sections.first { StyleForms.letter($0.name) == "c" } }

    static func plan(_ style: String, variation: Int = 0, project: Project = .demo()) -> BackingPlan {
        RulesBackingComposer.plan(BackingBrief(style: style, form: .free, variation: variation), project: project)
    }

    /// The chord sounding on each bar's downbeat.
    static func bars(_ steps: [BackingPlan.ChordStep]) throws -> [Chord] {
        var result: [Chord] = [], beat = 0
        for step in steps {
            let chord = try Chord.parse(step.symbol)
            let end = beat + step.beats
            while result.count * 4 < end { result.append(chord) }
            beat = end
        }
        return result
    }

    static let minorish: Set<Quality> = [.minor, .m7, .m9, .m11, .m6, .m7b5]
    static let dominant: Set<Quality> = [.seventh, .ninth, .thirteenth, .flat9, .sharp9, .sevenSus4, .nineSus4]

    /// A ii–V: a minor chord and then the dominant a fourth above it.
    static func hasTwoFive(_ chords: [Chord]) -> Bool {
        zip(chords, chords.dropFirst()).contains { a, b in minorish.contains(a.quality) && dominant.contains(b.quality) && b.root == (a.root + 5) % 12 }
    }

    @Test func everyProgressionReadsAndPlaysInEveryKey() throws {
        for family in StyleHarmony.Family.allCases {
            let table = try #require(StyleHarmony.table[family], "\(family) has progressions")
            let entries = StyleHarmony.entries[family] ?? []
            #expect(entries.count == table.lines.count, "\(family): every line reads")
            #expect(entries.count >= 6, "\(family) has at least six song harmonies")
            for entry in entries {
                #expect(entry.verse != entry.chorus, "\(family): the chorus is not the verse")
                for part in [entry.verse, entry.chorus, entry.bridge, entry.lift] {
                    #expect(StyleHarmony.beats(part) % 4 == 0, "\(family): whole bars")
                }
                for token in entry.verse + entry.chorus + entry.bridge + entry.lift {
                    for root in 0..<12 {
                        let chord = Chord(root: (root + token.degree) % 12, quality: token.quality)
                        try chord.validate()
                        // The plan carries symbols: each reads back as the same chord.
                        let read = try Chord.parse(ClaudeBacking.symbol(chord))
                        #expect(read.root == chord.root && read.quality == chord.quality, "\(ClaudeBacking.symbol(chord))")
                    }
                }
            }
        }
        // The main families have both modes.
        for family: StyleHarmony.Family in [.pop, .rock, .jazz, .lofi, .electronic, .hipHop, .ambient, .synthwave] {
            let entries = StyleHarmony.entries[family] ?? []
            #expect(entries.filter(\.minor).count >= 3 && entries.filter { !$0.minor }.count >= 3, "\(family)")
        }
    }

    @Test func stylesNameTheirFamiliesInBothLanguages() {
        let expected: [(String, StyleHarmony.Family)] = [
            ("jazz ballad", .jazz), ("джазовый свинг", .jazz), ("slow blues", .blues), ("блюз", .blues), ("bossa nova", .bossa),
            ("фанк", .funk), ("reggae", .reggae), ("регги", .reggae), ("фламенко", .flamenco), ("lo-fi chill", .lofi), ("лоуфай", .lofi),
            ("synthwave", .synthwave), ("deep house", .electronic), ("трэп", .hipHop), ("русский шансон", .chanson), ("бардовская песня", .chanson),
            ("rock anthem", .rock), ("soul", .soul), ("ambient handpan meditation", .ambient), ("медитация", .ambient), ("country", .folk),
            ("epic cinematic", .cinematic), ("кинематографичный эпик", .cinematic),
        ]
        for (text, family) in expected { #expect(StyleHarmony.family(for: text) == family, "\(text)") }
        // Words that only look like a style name don't count.
        #expect(StyleHarmony.family(for: "skate park") == nil && StyleHarmony.family(for: "сказка") == nil)
    }

    @Test func differentStylesGetDifferentChords() throws {
        var verses: Set<String> = []
        for request in Self.requests {
            let plan = Self.plan(request)
            let verse = try #require(Self.verse(plan), "\(request)")
            verses.insert(Self.chords(verse))
        }
        #expect(verses.count >= 8, "\(verses.sorted())")
        // Before build 65 every request played C G Am F in its verses.
        #expect(verses.filter { $0 == "C G Am F" }.count <= 1)
        // The same request gives the same answer.
        #expect(Self.plan("bossa nova") == Self.plan("bossa nova"))
        #expect(Self.plan("Bossa  Nova!").sections.map(Self.chords) == Self.plan("bossa nova").sections.map(Self.chords), "Case and punctuation don't matter")
    }

    @Test func versesAndChorusesDiffer() throws {
        for request in Self.requests {
            let plan = Self.plan(request)
            let verse = try #require(Self.verse(plan), "\(request)")
            // A form without a chorus (a jazz head with solos) still moves away from the verse's chords.
            let other = Self.chorus(plan) ?? plan.sections.first { !["v", "s"].contains(StyleForms.letter($0.name)) }
            #expect(Self.chords(verse) != other.map(Self.chords), "\(request)")
            #expect((4...8).contains(plan.sections.count), "\(request): \(plan.sections.map(\.name))")
        }
        // Every family's every harmony, in both modes: the verse, the chorus and the bridge differ.
        for family in StyleHarmony.Family.allCases {
            for minor in [false, true] {
                var project = Project.demo()
                project.minor = minor; project.keyRoot = minor ? 9 : 0
                for variation in 0..<(StyleHarmony.entries[family] ?? []).count {
                    let song = StyleHarmony.song(family, project: project, seed: 0, variation: variation)
                    #expect(StyleHarmony.chords(song.verse) != StyleHarmony.chords(song.chorus), "\(family) \(variation)")
                    #expect(StyleHarmony.chords(song.bridge) != StyleHarmony.chords(song.verse), "\(family) \(variation)")
                    #expect(!song.intro.isEmpty && !song.outro.isEmpty && !song.prechorus.isEmpty)
                }
            }
        }
    }

    @Test func anotherVersionTakesOtherChords() {
        for request in ["funk groove", "джаз", "lo-fi chill", "synthwave", "фламенко"] {
            let verses = (0..<3).map { variation in Self.plan(request, variation: variation).sections.filter { $0.name != "Intro" && $0.name != "Outro" }.map(Self.chords) }
            #expect(Set(verses).count == 3, "\(request): \(verses)")
        }
    }

    @Test func aNewSongFreeToChangeKeyTakesTheStylesMode() throws {
        // C major song, "trap", key free: a minor key of the song's own (84: not always A minor) and the trap's minor loops.
        let brief = BackingBrief(style: "trap", keepKeyAndTempo: false, form: .free)
        let plan = RulesBackingComposer.plan(brief, project: .demo())
        #expect(plan.key.mode == "minor")
        let root = try Chord.parse(plan.key.root).root
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: .demo())
        #expect(result.project.minor && result.project.keyRoot == root && result.repairs.isEmpty, "\(result.repairs)")
        let verse = try #require(Self.verse(plan))
        #expect(try Chord.parse(verse.chords[0].symbol).root == root)
        // A kept key stays.
        #expect(Self.plan("trap").key == .init(root: "C", mode: "major"))
    }

    @Test func jazzPlaysTwoFives() throws {
        // A major song: every jazz harmony has its ii–V in the verse or the chorus.
        for request in ["jazz", "джаз", "jazz ballad", "свинг"] {
            for variation in 0..<6 {
                let plan = Self.plan(request, variation: variation)
                let chords = try plan.sections.filter { ["v", "c"].contains(StyleForms.letter($0.name)) }.map { try $0.chords.map { try Chord.parse($0.symbol) } }
                #expect(chords.contains(where: Self.hasTwoFive), "\(request) \(variation): \(plan.sections.map(Self.chords))")
            }
        }
        // Minor: a iim7b5–V7 somewhere in the song.
        var project = Project.demo()
        project.keyRoot = 9; project.minor = true
        for variation in 0..<6 {
            let song = StyleHarmony.song(.jazz, project: project, seed: 0, variation: variation)
            #expect([song.verse, song.chorus, song.bridge].contains { Self.hasTwoFive($0.map(\.chord)) }, "\(variation)")
        }
        // Jazz writes sevenths and more, not bare triads.
        let plan = Self.plan("jazz")
        let qualities = try plan.sections.flatMap { try $0.chords.map { try Chord.parse($0.symbol).quality } }
        #expect(qualities.allSatisfy { ![.major, .minor].contains($0) })
    }

    @Test func bluesFollowsTwelveBars() throws {
        for (request, minor) in [("blues", false), ("блюз", false), ("slow blues", false), ("minor blues", true)] {
            var project = Project.demo()
            if minor { project.keyRoot = 9; project.minor = true }
            let home = project.keyRoot
            for variation in 0..<3 {
                let plan = Self.plan(request, variation: variation, project: project)
                for part in plan.sections where part.name == "Verse" || part.name == "Chorus" {
                    #expect(part.bars == 12, "\(request): a 12-bar \(part.name)")
                    let bars = try Self.bars(part.chords)
                    #expect(bars.count == 12)
                    guard bars.count == 12 else { continue }
                    // Bar 1 home, bar 5 the IV, bar 9 the V (or its ii, or the bVI in minor), bar 11 home.
                    #expect(bars[0].root == home && bars[4].root == (home + 5) % 12 && bars[10].root == home, "\(request) \(variation) \(part.name): \(Self.chords(part))")
                    let nine = [(home + 7) % 12, (home + 2) % 12] + (minor ? [(home + 8) % 12] : [])
                    #expect(nine.contains(bars[8].root), "\(request) \(variation) \(part.name): \(Self.chords(part))")
                }
                let result = try ClaudeBacking.candidate(plan, brief: BackingBrief(style: request, form: .free), project: project)
                #expect(result.repairs.isEmpty, "\(result.repairs)")
            }
        }
        // A blues in a song of 8-bar parts plays an 8-bar blues: home on bar 1, the V7 before the end.
        var song = Project(name: "Eight", bars: 8)
        try SectionEditing.append(name: "Chorus", bars: 8, to: &song)
        for variation in 0..<3 {
            let brief = BackingBrief(style: "blues", form: .keep, variation: variation)
            let plan = RulesBackingComposer.plan(brief, project: song)
            for part in plan.sections {
                let bars = try Self.bars(part.chords)
                #expect(bars.count == 8 && bars[0].root == 0 && bars.contains { $0.root == 7 && $0.quality == .seventh }, "\(Self.chords(part))")
            }
            let result = try ClaudeBacking.candidate(plan, brief: brief, project: song)
            #expect(result.repairs.isEmpty, "\(result.repairs)")
        }
    }

    @Test func offlinePlansApplyWithoutRepairs() throws {
        for request in Self.requests {
            for variation in 0..<2 {
                let brief = BackingBrief(style: request, form: .free, variation: variation)
                let plan = RulesBackingComposer.plan(brief, project: .demo())
                let result = try ClaudeBacking.candidate(plan, brief: brief, project: .demo())
                #expect(!result.repairs.contains { $0.contains("cut") || $0.contains("not understood") || $0.contains("outside the scale") }, "\(request): \(result.repairs)")
                try result.project.validate()
            }
        }
    }

    @Test func aHandpanKeepsItsScale() throws {
        let project = try Build57GeneratorFixtures.song(scale: "kurd", melody: false)
        var verses: Set<String> = []
        for request in ["handpan meditation", "jazz", "блюз", "flamenco", "lo-fi chill", "synthwave"] {
            for variation in 0..<4 {
                let brief = BackingBrief(style: request, form: .free, variation: variation)
                let plan = RulesBackingComposer.plan(brief, project: project)
                for part in plan.sections {
                    for step in part.chords {
                        let chord = try Chord.parse(step.symbol)
                        #expect(ScaleFit.contains(chord, in: project), "\(request): \(step.symbol) is on the D Kurd")
                    }
                }
                if let verse = Self.verse(plan) { verses.insert(Self.chords(verse)) }
                let result = try ClaudeBacking.candidate(plan, brief: brief, project: project)
                #expect(!result.repairs.contains { $0.contains("outside the scale") }, "\(result.repairs)")
            }
        }
        #expect(verses.count >= 6, "Even on one scale the styles differ: \(verses.sorted())")
    }

    @Test func lockedChordsStayExactly() throws {
        let project = try Build57GeneratorFixtures.song(scale: nil, melody: false)
        let verse = project.sections[0].id, chorus = project.sections[1].id
        let before = BackingEditor.chordSlots(project, sectionID: verse), chorusBefore = BackingEditor.chordSlots(project, sectionID: chorus)
        for request in ["jazz", "фанк", "bossa nova"] {
            let brief = BackingBrief(style: request, form: .keep, lockedSections: [verse])
            let plan = RulesBackingComposer.plan(brief, project: project)
            let result = try ClaudeBacking.candidate(plan, brief: brief, project: project)
            #expect(BackingEditor.chordSlots(result.project, sectionID: verse) == before, "\(request): the kept verse")
            #expect(BackingEditor.chordSlots(result.project, sectionID: chorus) != chorusBefore, "\(request): the chorus takes the style")
        }
        // A locked chord track keeps every chord.
        var locked = project
        locked.tracks[0].locked = true
        let brief = BackingBrief(style: "jazz", form: .keep)
        let result = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: locked), brief: brief, project: locked)
        #expect(BackingEditor.chordSlots(result.project, sectionID: verse) == before && BackingEditor.chordSlots(result.project, sectionID: chorus) == chorusBefore)
    }

    @Test func aNewSongIsNotAskedWithTheOldChords() throws {
        // The style memory has learned two songs, chords and keys among them.
        var profile = StyleMemoryProfile()
        let learned = try Build57GeneratorFixtures.song(scale: nil, melody: false)
        profile.observe(learned)
        profile.observe(learned)
        profile.observe(words: "dreamy handpan")
        #expect(!profile.top(.progression).isEmpty && !profile.top(.key).isEmpty, "Still on the style screen")
        let summary = try #require(profile.summary)
        #expect(!summary.contains("chord moves") && !summary.contains("→") && !summary.contains("keys and scales") && !summary.contains("major"), "\(summary)")
        #expect(summary.contains("tempo") && summary.contains("handpan"))

        let project = Project.demo()
        let free = ClaudeBacking.userMessage(BackingBrief(style: "bossa nova", form: .free, styleSummary: summary), project: project)
        #expect(!free.contains("chords now") && !free.contains("C 4") && !free.contains("Am 4"), "\(free)")
        #expect(free.contains("- Verse: 4 bars") && free.contains("Musician usually: tempo"))
        // A kept form shows the chords, saying which ones may change.
        let kept = ClaudeBacking.userMessage(BackingBrief(style: "bossa nova", form: .keep), project: project)
        #expect(kept.contains("chords now (yours to change): C 4, Am 4, F 4, G 4"))
        let locked = ClaudeBacking.userMessage(BackingBrief(style: "bossa nova", form: .keep, lockedSections: [project.sections[0].id]), project: project)
        #expect(locked.contains("keep chords exactly: C 4, Am 4, F 4, G 4"))
        // Another version asks for other progressions (once: the header asks for a different answer).
        let input = BackingTask.Input(brief: BackingBrief(style: "bossa nova", form: .free, variation: 2), project: project, language: "en")
        guard case .text(let text) = try BackingTask.content(input).first else { Issue.record("text expected"); return }
        #expect(text.components(separatedBy: "variation 2").count == 2 && text.contains("Other progressions"))
    }

    @Test func claudeKnowsTheStylesHarmony() {
        let primer = ClaudePrimer.text
        #expect(primer.contains("HARMONY") && primer.contains("ii–V–I") && primer.contains("12 bars") && primer.contains("Phrygian"))
        #expect(primer.contains("I–V–vi–IV loop unless") && primer.contains("never the chords"))
        #expect(primer.contains("m9") && primer.contains("7#9") && primer.contains("6/9"))
        #expect(ClaudeBacking.instructions.contains("HARMONY") && SongPlanTask.instructions.contains("HARMONY"))
        #expect(TrackBriefTask.instructions.contains("not the current ones"))
        // The extensions the primer names are chords the app reads.
        for symbol in ["Em9", "A7#9", "Cmaj9", "G13", "C6/9", "Dm11", "E7b9", "Amadd9", "CmMaj7", "G9sus4", "Fmaj7#11"] {
            #expect((try? Chord.parse(symbol)) != nil, "\(symbol)")
        }
    }

    @Test func wholeSongsByRulesDifferByStyle() throws {
        var verses: Set<String> = []
        for text in ["jazz ballad about rain", "блюз про дорогу", "bossa nova by the sea", "фламенко", "synthwave night drive",
                     "лоуфай для учёбы", "reggae summer", "русский шансон", "funk party", "folk song", "cinematic trailer", "soul ballad"] {
            let plan = WholeSongPrompt.rulesPlan(WholeSongBrief(text: text), fixture: false)
            // Forms come from the style now (an AABA has no chorus, a ballad may have no bridge),
            // but every sung song has a verse and a chorus or bridge to sing against it.
            let verse = try #require(plan.parts.first { $0.role == "verse" }, "\(text)")
            let chorus = plan.parts.first { $0.role == "chorus" }, bridge = plan.parts.first { $0.role == "bridge" }
            let contrast = try #require(chorus ?? bridge, "\(text): \(plan.parts.map(\.role))")
            #expect(verse.chords != contrast.chords, "\(text)")
            if let chorus, let bridge { #expect(bridge.chords != chorus.chords, "\(text)") }
            verses.insert(verse.chords.map(\.symbol).joined(separator: " "))
        }
        #expect(verses.count >= 9, "\(verses.sorted())")
        // Flamenco is minor, blues major, when nothing else says.
        #expect(WholeSongPrompt.rulesPlan(WholeSongBrief(text: "фламенко"), fixture: false).key.mode == "minor")
        #expect(WholeSongPrompt.rulesPlan(WholeSongBrief(text: "blues"), fixture: false).key.mode == "major")
        // Another version moves on.
        let first = WholeSongPrompt.rulesPlan(WholeSongBrief(text: "jazz ballad", variation: 1), fixture: false)
        let second = WholeSongPrompt.rulesPlan(WholeSongBrief(text: "jazz ballad", variation: 2), fixture: false)
        #expect(first.parts.map(\.chords) != second.parts.map(\.chords))
    }

    @Test func sketchesAndTheTrackBuilderVary() throws {
        for style in SketchStyle.allCases {
            for minor in [false, true] {
                #expect(StyleHarmony.sketchCount(style, minor: minor) >= 3, "\(style) \(minor)")
                var brief = TrackBrief()
                brief.style = style; brief.minor = minor
                let suggestions = Set((1...12).map { seed -> String in brief.seed = UInt32(seed); return brief.suggestedChords })
                #expect(suggestions.count >= 3, "\(style) \(minor): \(suggestions)")
                for text in suggestions {
                    let symbols = text.split(separator: " ")
                    #expect(symbols.count == 4 && symbols.allSatisfy { (try? Chord.parse(String($0))) != nil }, "\(text)")
                }
            }
        }
        // Two different house descriptions don't open on the same chords every time.
        let house = Set(["deep house at night", "sunny house", "house for running", "melodic house", "garage house", "house with a piano"]
            .compactMap { try? TrackBrief().suggesting($0).chordText })
        #expect(house.count >= 2, "\(house)")
        // Jazz over a hip-hop beat plays jazz chords: sevenths and more, no bare triads.
        let jazzy = try TrackBrief().suggesting("jazzy hip hop")
        let chords = try jazzy.chordText.split(separator: " ").map { try Chord.parse(String($0)) }
        #expect(!chords.isEmpty && chords.allSatisfy { ![.major, .minor].contains($0.quality) }, "\(jazzy.chordText)")
    }

    @Test func everySketchHarmonyHasItsOwnChorus() {
        for style in SketchStyle.allCases {
            for minor in [false, true] {
                for pick in 0..<StyleHarmony.sketchCount(style, minor: minor) {
                    let verse = StyleHarmony.sketchBars(style, minor: minor, pick: pick).map { "\($0.0)\($0.1.rawValue)" }
                    let chorus = StyleHarmony.sketchBars(style, minor: minor, pick: pick, part: .chorus).map { "\($0.0)\($0.1.rawValue)" }
                    #expect(chorus.count == 4 && verse != chorus, "\(style) \(minor) \(pick): \(verse) / \(chorus)")
                }
            }
        }
    }

    /// Before, a quick track's chorus was a copy of its verse: the same four chords twice.
    @Test func aQuickTrackChorusAnswersItsVerse() throws {
        for genre: BeatPreset.Genre in [.trap, .lofi, .jazz, .funk, .house, .pop] {  // each sketch style; every harmony is checked above
            for seed: UInt32 in [0, 1] {
                for minor in [true, false] {
                    let base = try ProjectTemplates.make(name: "New", bpm: QuickTrack.tempo(for: genre, seed: seed), root: 2, minor: minor,
                                                         bars: QuickTrack.sectionBars, template: .empty)
                    // The composer's own chorus: the genre's texture (65 · R) revoices it and doubles the
                    // lead in the chorus afterwards (`Build65TextureTests`).
                    let song = try Texture.$bypassed.withValue(true) { try QuickTrack.make(from: base, genre: genre, seed: seed).project }
                    #expect(song.sections.map(\.name) == ["Verse", "Chorus"])
                    let verse = BackingEditor.chordSlots(song, sectionID: song.sections[0].id).map(\.chord)
                    let chorus = BackingEditor.chordSlots(song, sectionID: song.sections[1].id).map(\.chord)
                    #expect(chorus.count == 4 && verse.map(\.symbol) != chorus.map(\.symbol), "\(genre) \(seed): \(verse.map(\.symbol)) / \(chorus.map(\.symbol))")
                    // The chorus of the verse's own harmony, by the same seed, voiced like the verse.
                    let plan = SketchPlan(style: QuickTrack.style(for: genre), bpm: song.bpm, root: 2, minor: minor, bars: QuickTrack.sectionBars, seed: seed &+ 1)
                    #expect(chorus == SketchComposer.chorusSequence(plan, register: song.bassOctave), "\(genre) \(seed)")
                    #expect(chorus.allSatisfy { ($0.voicedNotes ?? []).min() == 60 + $0.root })
                    // The melody keeps its rhythm and plays the new chords' tones.
                    let lead = try #require(song.tracks.firstIndex { $0.role == .melody })
                    let bars = QuickTrack.sectionBars
                    let verseNotes = MelodyWriting.notes(song, track: lead, bars: 0...(bars - 1))
                    let chorusNotes = MelodyWriting.notes(song, track: lead, bars: bars...(2 * bars - 1))
                    #expect(!chorusNotes.isEmpty && chorusNotes.map(\.tick) == verseNotes.map(\.tick), "\(genre) \(seed)")
                    for note in chorusNotes {
                        let chord = chorus[min(chorus.count - 1, note.tick / barTicks)]
                        #expect(ChordTones.pitchClasses(chord).tones.contains(note.pitch % 12), "\(genre) \(seed): \(note.pitch) over \(chord.symbol)")
                    }
                    try song.validate()
                }
            }
        }
        // A locked chord track keeps the copied chorus.
        var base = try ProjectTemplates.make(name: "New", bpm: QuickTrack.tempo(for: .trap, seed: 0), root: 2, minor: true, bars: QuickTrack.sectionBars, template: .empty)
        base.tracks[0].locked = true
        let locked = try QuickTrack.make(from: base, genre: .trap, seed: 0).project
        #expect(BackingEditor.chordSlots(locked, sectionID: locked.sections[0].id) == BackingEditor.chordSlots(locked, sectionID: locked.sections[1].id))
    }
}
