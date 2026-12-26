import Foundation
import Testing
@testable import MusicDomain

/// 77 · A musician's report: "no GM drums" took the beat away, a long drumless intro never reached the beat, and generated
/// songs sat 15 dB under other apps. A negation that reaches the drums through a sound word refuses that sound, not the beat;
/// the beat comes in within 20 seconds; new songs are lifted and mastered louder.
@Suite struct Build77ListenerTests {
    @Test(arguments: [
        "no synth keys, no GM drums, no bright bells", "no GM drums", "without MIDI drums", "no cheap synth drums please", "no toy drums",
        "без игрушечных барабанов", "без миди-барабанов", "no plastic drums, a live kit", "no electronic drums",
    ])
    func aRefusedDrumSoundKeepsTheBeat(_ words: String) {
        #expect(!InstrumentRequest.refusesRhythm(words), "\(words)")
        #expect(InstrumentRequest.wantsRhythm(words), "\(words)")
        #expect(InstrumentRequest.refusesSyntheticDrums(words), "\(words)")
    }

    @Test(arguments: ["no drums", "without drums", "без барабанов", "no drums or bass", "handpan, no drums: just chords", "без ударных"])
    func aPlainNoDrumsStillTakesTheBeatAway(_ words: String) {
        #expect(InstrumentRequest.refusesRhythm(words), "\(words)")
        #expect(!InstrumentRequest.refusesSyntheticDrums(words), "\(words)")
    }

    @Test func aSyntheticDrumRefusalAsksForALiveDrummerAndARealKit() {
        let words = "chillhop beat, no synth keys, no GM drums, no bright bells"
        #expect(!DrumPhrases.keepsProgrammedBeat(words: words, genre: .lofi), "the sampled chillhop beat is a machine's sound too")
        #expect(DrumPhrases.keepsProgrammedBeat(words: "chillhop beat", genre: .lofi), "without the refusal chillhop keeps its programmed beat")
    }

    @Test func theBeatSurvivesTheRefusalInAGeneratedSong() throws {
        let demo = Project.demo()
        var brief = BackingBrief(style: "chillhop beat handpan", form: .free)
        brief.mood = "no synth keys, no GM drums, no bright bells"
        let plan = RulesBackingComposer.plan(brief, project: demo)
        let song = try ClaudeBacking.candidate(plan, brief: brief, project: demo).project
        var hits = 0
        for track in song.tracks where track.role == .drums {
            for clip in track.clips { hits += song.patterns.first { $0.id == clip.patternID }?.drums.count ?? 0 }
        }
        #expect(hits > 100, "the song has a beat: \(hits) drum hits")
        let kit = song.tracks.first { $0.role == .drums }?.studioSound
        #expect(kit != nil && kit != "kit-lofi", "a real kit plays it, not the sampled lo-fi one: \(String(describing: kit))")
    }

    // MARK: The beat in the first 20 seconds

    private static func part(_ name: String, bars: Int, rhythm: String) -> BackingPlan.Part {
        BackingPlan.Part(name: name, bars: bars, chords: [.init(symbol: "Am", beats: 4)], rhythm: rhythm, bass: "held", texture: "sustain", energy: "normal")
    }

    @Test func aLongDrumlessIntroIsShortenedSoTheBeatStartsWithinTwentySeconds() {
        var repairs: [String] = []
        // 80 BPM: a bar is 3 s; eight bars are 24 s.
        let parts = [Self.part("Intro", bars: 8, rhythm: "none"), Self.part("Verse", bars: 8, rhythm: "lofi-1")]
        let capped = ClaudeBacking.capSilentOpening(parts, bpm: 80, repairs: &repairs)
        #expect(capped[0].bars == 6 && capped[1].bars == 8, "\(capped.map(\.bars))")
        #expect(repairs.count == 1 && repairs[0].contains("Intro"))
        #expect(Double(capped[0].bars) * 240 / 80 <= ClaudeBacking.beatByLatestSeconds)
    }

    @Test func onlyTheOpeningPartIsCutAndNeverBelowTwoBars() {
        var repairs: [String] = []
        // 40 BPM: a bar is 6 s, so 20 s hold 3 bars: pairs of bars make it 2. The second part keeps its length; since 84 it has the beat too.
        let parts = [Self.part("Intro", bars: 8, rhythm: "none"), Self.part("Pad", bars: 8, rhythm: ""), Self.part("Verse", bars: 8, rhythm: "lofi-1")]
        let capped = ClaudeBacking.capSilentOpening(parts, bpm: 40, repairs: &repairs)
        #expect(capped.map(\.bars) == [2, 8, 8], "\(capped.map(\.bars))")
    }

    @Test func aQuietOutroAfterTheBeatIsNotTouched() {
        var repairs: [String] = []
        let parts = [Self.part("Intro", bars: 4, rhythm: "none"), Self.part("Verse", bars: 8, rhythm: "lofi-1"), Self.part("Outro", bars: 16, rhythm: "none")]
        #expect(ClaudeBacking.capSilentOpening(parts, bpm: 60, repairs: &repairs).map(\.bars) == [4, 8, 16])
        #expect(repairs.isEmpty)
    }

    @Test func aShortIntroABeatFromTheFirstBarAndNoBeatAreLeftAlone() {
        var repairs: [String] = []
        let short = [Self.part("Intro", bars: 4, rhythm: "none"), Self.part("Verse", bars: 8, rhythm: "lofi-1")]
        #expect(ClaudeBacking.capSilentOpening(short, bpm: 120, repairs: &repairs) == short)
        let beatFirst = [Self.part("Intro", bars: 8, rhythm: "lofi-1"), Self.part("Verse", bars: 8, rhythm: "lofi-1")]
        #expect(ClaudeBacking.capSilentOpening(beatFirst, bpm: 60, repairs: &repairs) == beatFirst)
        let none = [Self.part("Intro", bars: 12, rhythm: "none"), Self.part("Verse", bars: 12, rhythm: "none")]
        #expect(ClaudeBacking.capSilentOpening(none, bpm: 60, repairs: &repairs) == none, "no beat anywhere: an ambient piece stays as written")
        #expect(repairs.isEmpty)
    }

    @Test func aSongFromASlowPlanHasItsFirstBeatWithinTwentySeconds() throws {
        let demo = Project.demo()
        let brief = BackingBrief(style: "handpan ambient", form: .free)
        var plan = RulesBackingComposer.plan(brief, project: demo)
        plan.tempo = 70
        plan.sections = [Self.part("Intro", bars: 12, rhythm: "none")] + plan.sections.dropFirst().map { var p = $0; if p.rhythm == "none" || p.rhythm.isEmpty { p.rhythm = "lofi-1" }; return p }
        let song = try ClaudeBacking.candidate(plan, brief: brief, project: demo).project
        let secondsPerTick = 60.0 / song.bpm / Double(ppq)
        var first: Int?
        for track in song.tracks where track.role == .drums {
            for clip in track.clips {
                for event in song.patterns.first(where: { $0.id == clip.patternID })?.drums ?? [] { first = min(first ?? .max, clip.start + event.tick) }
            }
        }
        let start = try #require(first)
        #expect(Double(start) * secondsPerTick <= ClaudeBacking.beatByLatestSeconds + 1, "first beat at \(Double(start) * secondsPerTick) s")
    }

    // MARK: Refused styles and sounds (round 2)

    @Test func aRefusedStyleNeverNamesTheGenre() {
        let words = "ethnic fusion, fretless bass, tombak, NO harp, NO R&B, NO distorted bass, NO electronic beats"
        #expect(RulesBackingComposer.genre(for: words) == .world, "\(String(describing: RulesBackingComposer.genre(for: words)))")
        #expect(RulesBackingComposer.genre(for: "soft ballad, no rock") != .rock)
        #expect(RulesBackingComposer.genre(for: "без рока, акустика") == .acoustic)
        // Unrefused words still count.
        #expect(RulesBackingComposer.genre(for: "r&b slow jam") == .rnb)
        #expect(RulesBackingComposer.genre(for: "rock, no drums") == .rock)
    }

    @Test func noDistortedBassKeepsACleanBass() throws {
        let words = "ethnic fusion, NO distorted bass"
        #expect(!InstrumentRequest.refusesBass(words) && InstrumentRequest.refusesHarshBass(words))
        #expect(InstrumentRequest.refusesBass("no bass") && !InstrumentRequest.refusesHarshBass("no bass"))
        #expect(InstrumentRequest.refusesBass("handpan, без баса"))
        #expect(!InstrumentRequest.refusesBass("без дребезжащего баса") && InstrumentRequest.refusesHarshBass("без дребезжащего баса"))
        let demo = Project.demo()
        for style in ["rock anthem", "pop punk", "funk"] {
            var brief = BackingBrief(style: style, form: .free)
            brief.mood = "NO distorted bass, no rattling rock bass"
            let song = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: demo), brief: brief, project: demo).project
            let bass = try #require(song.tracks.first { $0.role == .bass }, "\(style) keeps a bass")
            #expect(bass.studioSound != "bass-vintage" && bass.studioSound != "bass-guitar", "\(style): \(String(describing: bass.studioSound))")
        }
    }

    @Test func aDesertWesternPlaysGuitarsNotKeys() throws {
        #expect(StyleBand.band(for: "Hermanos Gutiérrez, guitars and a quiet pulse")?.id == "desert-western")
        let demo = Project.demo()
        let brief = BackingBrief(style: "Hermanos Gutierrez desert guitars", form: .free)
        let song = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: demo), brief: brief, project: demo).project
        let chords = song.tracks.first { $0.role == .harmony }?.studioSound ?? ""
        #expect(["electric-clean", "steel-guitar", "electric-muted"].contains(chords), "chords: \(chords)")
    }

    @Test func framDrumsAndAFretlessBassMapToTheNearestRecordedSound() {
        #expect(InstrumentCatalog.repair("tombak", role: .drums)?.entry.id == "kit-frame-drums")
        #expect(InstrumentCatalog.repair("fretless bass", role: .bass)?.entry.id == "bass-flatwound")
    }

    @Test func aRequestForAGrooveGetsABeatEvenWhenThePlanWroteNone() throws {
        #expect(InstrumentRequest.asksForBeat("Чистый грув") && InstrumentRequest.asksForBeat("pure groove, bass") && InstrumentRequest.asksForBeat("a beat for reels"))
        #expect(!InstrumentRequest.asksForBeat("handpan and flute") && !InstrumentRequest.asksForBeat("no drums") && !InstrumentRequest.asksForBeat("hang drum ambient"))
        let demo = Project.demo()
        let brief = BackingBrief(style: "Чистый грув", form: .free)
        var plan = RulesBackingComposer.plan(brief, project: demo)
        for index in plan.sections.indices { plan.sections[index].rhythm = "none" }
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: demo)
        var hits = 0
        for track in result.project.tracks where track.role == .drums { for clip in track.clips { hits += result.project.patterns.first { $0.id == clip.patternID }?.drums.count ?? 0 } }
        #expect(hits > 100, "a beat plays: \(hits) hits")
        // "No drums" keeps the plan as it is.
        var quiet = BackingBrief(style: "Чистый грув, без барабанов", form: .free)
        quiet.mood = ""
        var none = RulesBackingComposer.plan(quiet, project: demo)
        for index in none.sections.indices { none.sections[index].rhythm = "none" }
        let silent = try ClaudeBacking.candidate(none, brief: quiet, project: demo)
        var silentHits = 0
        for track in silent.project.tracks where track.role == .drums { for clip in track.clips { silentHits += silent.project.patterns.first { $0.id == clip.patternID }?.drums.count ?? 0 } }
        #expect(silentHits == 0)
    }
}
