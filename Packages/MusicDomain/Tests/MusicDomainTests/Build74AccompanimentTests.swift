import Foundation
import Testing
@testable import MusicDomain

/// 74 · "Only the chords, a beat and a quiet background": a refusal of melody holds whatever Claude's plan writes, the
/// beat the words ask for stays programmed, and the background is quiet.
@Suite struct Build74AccompanimentTests {
    @Test(arguments: [
        "без мелодии поверх", "no lead melody", "no melody on top", "without a lead", "без мелодий", "не нужна мелодия", "без лид-мелодии",
        "только аккорды", "chords only", "just chords and a beat", "no solos", "без соло", "без баса и мелодии", "no drums and melody",
        "мелодии не нужно", "никакой мелодии", "accompaniment only", "chillhop handpan 80 BPM, no lead melody, chords only",
    ])
    func theseWordsAskForAccompanimentOnly(_ words: String) {
        #expect(InstrumentRequest.asksAccompanimentOnly(words), "\(words)")
    }

    @Test(arguments: ["solo piano", "a sax solo", "with a melody", "bossa nova", "no drums and a lead guitar", "guitar solo please", "с мелодией", "rock anthem with big guitars", "no drums, a lead synth", "no drums and solo piano", "без баса и соло пианино"])
    func theseWordsStillWantALead(_ words: String) {
        #expect(!InstrumentRequest.asksAccompanimentOnly(words), "\(words)")
    }

    private static func plan(_ brief: BackingBrief, project: Project, lead: Bool = true) -> BackingPlan {
        var plan = RulesBackingComposer.plan(brief, project: project)
        let parts = plan.sections.map(\.name)
        plan.instruments = BackingPlan.Instruments(chords: "hang", bass: "bass-finger", melody: "electric-clean", drums: "kit-lofi")
        if lead {
            plan.hook = HookPlan(track: "lead", bars: 2, notes: "E5:0:1 G5:1:1 B5:2:1 A5:3:1 G5:4:1 E5:5:1 D5:6:2", parts: parts)
            plan.lines = [
                HookPlan(track: "lead", bars: 2, notes: "E5:0:1 F#5:1:1 G5:2:1 B5:3:1 A5:4:1 G5:5:1 E5:6:2", parts: parts),
                HookPlan(track: "bass", bars: 2, notes: "E3:0:1 G3:1:1 B3:2:1 C4:3:1 E4:4:1 G4:5:1 B4:6:2", parts: parts),
            ]
        }
        return plan
    }

    private static func project() -> Project { Build65ArrangementTests.blank() }

    /// What plays over the chords: notes on melody tracks that are no quiet bed, and notes on a bass line written as a hook.
    private static func leadNotes(_ project: Project) -> [String] {
        var found: [String] = []
        let notes = Compiler.notes(project)
        for note in notes where note.pad < 0 {
            let track = project.tracks[note.track]
            if track.role == .melody, !Texture.isBed(track) { found.append("\(track.name) \(note.pitch)") }
            if track.role == .bass, note.pitch > 55 { found.append("\(track.name) high \(note.pitch)") }
        }
        return found
    }

    @Test func aPlanThatWritesASoloIsHeldBackByTheWordsAndByTheFlag() throws {
        for (words, flag) in [("chillhop handpan, 80 BPM, no lead melody", false), ("lo-fi handpan", true), ("только аккорды и бит, хэндпан", false)] {
            var brief = BackingBrief(style: "", mood: words, form: .free)
            brief.accompanimentOnly = flag
            let project = Self.project()
            let result = try ClaudeBacking.candidate(Self.plan(brief, project: project), brief: brief, project: project)
            #expect(Self.leadNotes(result.project).isEmpty, "\(words): \(Self.leadNotes(result.project).prefix(4))")
            #expect(!result.project.tracks.contains { ($0.name ?? "").lowercased().contains("bass line") }, "\(words)")
        }
    }

    @Test func withoutTheRefusalThePlansLeadStillPlays() throws {
        let brief = BackingBrief(style: "", mood: "lo-fi handpan", form: .free)
        let project = Self.project()
        let result = try ClaudeBacking.candidate(Self.plan(brief, project: project), brief: brief, project: project)
        #expect(!Self.leadNotes(result.project).isEmpty, "a song without the refusal keeps the plan's lead")
    }

    @Test func theQuietBackgroundIsThereAndTheChordsAndTheBeatToo() throws {
        let brief = BackingBrief(style: "", mood: "chillhop handpan 80 BPM, no melody, chords only", form: .free)
        let project = Self.project()
        let result = try ClaudeBacking.candidate(Self.plan(brief, project: project), brief: brief, project: project)
        let song = result.project
        let notes = Compiler.notes(song)
        let bed = song.tracks.indices.filter { Texture.isBed(song.tracks[$0]) }
        #expect(!bed.isEmpty, "a quiet bed plays")
        let bedNotes = notes.filter { bed.contains($0.track) }
        #expect(!bedNotes.isEmpty && bedNotes.allSatisfy { $0.velocity <= 62 }, "the bed is soft: \(bedNotes.map(\.velocity).max() ?? 0)")
        #expect(notes.contains { $0.pad < 0 && song.tracks[$0.track].role == .harmony }, "the chords play")
        #expect(Build65ArrangementTests.hasDrumHits(song), "the beat plays")
    }

    @Test func theRequestTellsClaudeNoMelody() {
        let project = Self.project()
        var brief = BackingBrief(style: "chillhop", mood: "handpan, no lead melody", form: .free)
        #expect(ClaudeBacking.userMessage(brief, project: project).contains("Accompaniment only"))
        brief = BackingBrief(style: "chillhop", mood: "handpan with a lead melody", form: .free)
        #expect(!ClaudeBacking.userMessage(brief, project: project).contains("Accompaniment only"))
        brief.accompanimentOnly = true
        #expect(ClaudeBacking.userMessage(brief, project: project).contains("hook none"))
    }

    @Test func aChillhopBeatStaysProgrammedAndLiveDrumsStillWork() {
        #expect(DrumPhrases.styles(words: "chillhop beat, handpan", genre: .lofi) == nil)
        #expect(DrumPhrases.styles(words: "лоу-фай бит с хэндпаном", genre: .lofi) == nil)
        #expect(DrumPhrases.styles(words: "drum machine boom bap 90 bpm", genre: .boomBap) == nil)
        #expect(DrumPhrases.styles(words: "boom bap 90 bpm", genre: .boomBap) != nil)
        #expect(DrumPhrases.styles(words: "chillhop with live drums", genre: .lofi) != nil)
        #expect(DrumPhrases.styles(words: "лоу-фай с живыми барабанами", genre: .lofi) != nil)
        #expect(DrumPhrases.styles(words: "neo-soul lo-fi", genre: .lofi) != nil)
        // An ordinary rock song keeps its drummer.
        #expect(DrumPhrases.styles(words: "rock anthem", genre: .rock) != nil)
    }

    @Test func theResultIsValidAndRepeatsItsNotes() throws {
        let brief = BackingBrief(style: "", mood: "chillhop handpan, chords only", form: .free)
        let project = Self.project()
        let plan = Self.plan(brief, project: project)
        let first = try ClaudeBacking.candidate(plan, brief: brief, project: project).project
        let second = try ClaudeBacking.candidate(plan, brief: brief, project: project).project
        // The notes repeat; a track's human velocity jitter is seeded from its identity (new tracks have new ids), so velocities are left out.
        func key(_ project: Project) -> [String] {
            Compiler.notes(project).map { "\($0.tick) \($0.duration) \($0.pitch) \($0.track) \($0.pad)" }.sorted()
        }
        let a = key(first), b = key(second)
        #expect(a == b, "\(a.count) vs \(b.count): \(Set(a).symmetricDifference(Set(b)).sorted().prefix(4))")
        try first.validate()
    }
}
