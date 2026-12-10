import Testing
import Foundation
@testable import MusicDomain

/// 59 · Claude and typed edits choose instruments by id only: the plan's optional instruments, the
/// setInstrument / setKit song actions checked against the catalog, RU/EN words on this iPhone,
/// and the genre defaults of new songs.
struct InstrumentClaudeTests {
    /// Verse and Chorus, chords, drums, bass and one melody.
    static func song() throws -> Project {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        try project.addMelody(name: "Lead")
        try project.validate()
        return project
    }

    static func plan(_ instruments: BackingPlan.Instruments?) -> BackingPlan {
        let part = BackingPlan.Part(name: "Verse", bars: 4, chords: [.init(symbol: "C", beats: 4)], rhythm: "none", bass: "held",
                                    texture: "sustain", energy: "normal", feel: nil, strumHand: nil)
        return BackingPlan(title: "T", tempo: 100, key: .init(root: "C", mode: "major"), sections: [part, part], explanation: "x", instruments: instruments)
    }

    @Test func theSchemaAndPromptsAskForIdsOnly() throws {
        let schema = try #require(ClaudeBacking.planSchema.foundation as? [String: Any])
        #expect(Set(schema["required"] as? [String] ?? []).contains("instruments"))
        let instruments = (schema["properties"] as? [String: Any])?["instruments"] as? [String: Any] ?? [:]
        #expect(Set(instruments["required"] as? [String] ?? []) == ["chords", "bass", "melody", "drums"])
        let properties = instruments["properties"] as? [String: Any] ?? [:]
        #expect((properties["chords"] as? [String: Any])?["type"] as? String == "string" && (properties["chords"] as? [String: Any])?["enum"] == nil,
                "Plain strings, not a 100-value enum")
        #expect(ClaudeBacking.instructions.contains("instruments: ids from INSTRUMENTS"))
        #expect(BarEditTask.instructions.contains("setInstrument, setKit"))
        #expect(SongAction.kinds.contains("setInstrument") && SongAction.kinds.contains("setKit"))
        #expect(!SongAction(kind: "setInstrument").isMix && SongAction(kind: "setKit").isInstrument)
        // The primer is static: the same bytes for every request, read from the cache.
        #expect(ClaudePrimer.text == ClaudePrimer.text && !ClaudePrimer.text.contains("Instruments now"))
    }

    @Test func aPlanPutsItsInstrumentsOnTheTracksAndRepairsUnknownIds() throws {
        try InstrumentFixtures.with {
            let project = try Self.song()
            let wanted = BackingPlan.Instruments(chords: "strings-section", bass: "", melody: "celesta", drums: "brush-kit")
            let result = try ClaudeBacking.candidate(Self.plan(wanted), brief: BackingBrief(form: .keep), project: project)
            let tracks = result.project.tracks
            #expect(tracks[0].studioSound == "strings-ensemble" && tracks[1].studioSound == "kit-brushes" && tracks[3].studioSound == "glockenspiel")
            #expect(tracks[2].studioSound == nil, "\"\" keeps the bass")
            #expect(result.instruments.map(\.id) == ["strings-ensemble", "glockenspiel", "kit-brushes"])
            #expect(result.instruments.map(\.role) == [.harmony, .melody, .drums] && result.instruments[1].asked == "celesta")
            #expect(result.repairs.contains("Claude suggested “celesta”; there isn’t one, so it used Glockenspiel."))
            #expect(result.repairs.contains("Claude suggested “strings-section”; there isn’t one, so it used String ensemble."))
            let unknown = try ClaudeBacking.candidate(Self.plan(.init(chords: "theremin", drums: "trumpet")), brief: BackingBrief(form: .keep), project: project)
            #expect(unknown.project.tracks[0].studioSound == nil && unknown.project.tracks[1].studioSound == nil && unknown.instruments.isEmpty)
            #expect(unknown.repairs.contains("Claude suggested “theremin”; there isn’t one, so the track keeps its sound."))
            #expect(unknown.repairs.contains("Claude suggested “trumpet”; there isn’t one, so the track keeps its sound."), "A melodic id is no kit")
            // Locked tracks keep their sound.
            var locked = project; locked.tracks[0].locked = true
            let kept = try ClaudeBacking.candidate(Self.plan(.init(chords: "rhodes")), brief: BackingBrief(form: .keep), project: locked)
            #expect(kept.project.tracks[0].studioSound == nil && kept.instruments.isEmpty)
            // Plans written before 59 change no instrument.
            let old = try ClaudeBacking.candidate(Self.plan(nil), brief: BackingBrief(form: .keep), project: project)
            #expect(old.instruments.isEmpty && old.project.tracks.allSatisfy { $0.studioSound == nil })
        }
    }

    /// 61 · A song with chords, drums and bass only: a melody instrument (the plan's, a song action's
    /// or typed words') gets a new melody track instead of being dropped. 63: the new track plays a
    /// calm line over the chords, so the instrument is heard.
    @Test func aMelodyInstrumentForASongWithoutAMelodyTrackAddsOne() throws {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        #expect(InstrumentTargets.track(for: .melody, in: project) == nil)
        let wanted = BackingPlan.Instruments(chords: "hang", bass: "", melody: "bansuri", drums: "")
        let result = try ClaudeBacking.candidate(Self.plan(wanted), brief: BackingBrief(form: .keep), project: project)
        let tracks = result.project.tracks
        #expect(tracks.count == 4 && tracks[3].role == .melody && tracks[3].studioSound == "concert-flute")
        #expect(tracks[0].studioSound == "hang" && tracks[2].studioSound == nil)
        #expect(Compiler.notes(result.project).contains { $0.track == 3 }, "The flute has notes to play")
        #expect(result.instruments.map(\.id) == ["hang", "concert-flute"] && result.instruments[1].asked == "bansuri")
        #expect(result.repairs.contains(InstrumentRequest.note("No bansuri in the library — the concert flute plays")), "\(result.repairs)")
        #expect(!result.repairs.contains { $0.hasPrefix("Claude suggested") }, "The stand-in says so instead: \(result.repairs)")
        // The song action for the next melody track adds it; any other number is skipped.
        let next = SongAction(kind: "setInstrument", value: "melody 1 concert-flute")
        #expect(next.describe(in: project) == "Melody 1 → Flute")
        var acted = project
        let none = SongActionResolver.apply([next], to: &acted)
        #expect(none.isEmpty && acted.tracks.count == 4 && acted.tracks[3].studioSound == "concert-flute")
        #expect(Compiler.notes(acted).contains { $0.track == 3 }, "The added flute track plays")
        var skipped = project
        let far = SongActionResolver.apply([SongAction(kind: "setInstrument", value: "melody 3 concert-flute")], to: &skipped)
        #expect(far.count == 1 && skipped.tracks.count == 3)
        // Typed words ask for the same: the handpan on the chords, the flute on melody 1.
        #expect(SongEditParser.instrumentActions("handpan and bansuri flute", project: project)
                == [SongAction(kind: "setInstrument", value: "chords hang"), next])
    }

    @Test func theRequestTellsClaudeTheInstrumentsNow() throws {
        var project = try Self.song()
        #expect(!ClaudeBacking.userMessage(BackingBrief(), project: project).contains("Instruments now"), "A classic song's request is as before")
        project.tracks[0].studioSound = "piano-v2"
        #expect(ClaudeBacking.userMessage(BackingBrief(), project: project).contains("Instruments now: chords piano-v2"))
        #expect(InstrumentTargets.actionID(of: 3, in: project) == "melody 1" && InstrumentTargets.actionID(of: 2, in: project) == "bass")
        #expect(InstrumentTargets.track(for: .melody, in: project) == 3 && InstrumentTargets.track(for: .drums, in: project) == 1)
    }

    @Test func songActionsSetInstrumentsAndKitsCheckedAgainstTheCatalog() throws {
        try InstrumentFixtures.with {
            var project = try Self.song()
            let actions = [SongAction(kind: "setInstrument", value: "chords strings-ensemble"), SongAction(kind: "setInstrument", value: "melody 1 trumpet"),
                           SongAction(kind: "setKit", value: "kit-brushes"), SongAction(kind: "setInstrument", value: "bass upright-pizz")]
            let repairs = SongActionResolver.apply(actions, to: &project)
            #expect(repairs.isEmpty, "\(repairs)")
            #expect(project.tracks.map(\.studioSound) == ["strings-ensemble", "kit-brushes", "upright-pizz", "trumpet"])
            #expect(actions[0].describe(in: project) == "Harmony → String ensemble" && actions[2].describe(in: project) == "Kit → Jazz brushes")
            #expect(actions[1].describe(in: project) == "Lead → Trumpet")
            // A kit named for a track goes to the drums; an unknown id is repaired or skipped.
            var other = try Self.song()
            let more = [SongAction(kind: "setInstrument", value: "drums kit-rock"), SongAction(kind: "setInstrument", value: "chords celesta"),
                        SongAction(kind: "setInstrument", value: "chords theremin"), SongAction(kind: "setKit", value: "trumpet"),
                        SongAction(kind: "setInstrument", value: "strings")]
            let skipped = SongActionResolver.apply(more, to: &other)
            #expect(other.tracks[1].studioSound == "kit-rock" && other.tracks[0].studioSound == "glockenspiel")
            #expect(skipped.count == 3, "theremin, a melodic kit and a value without a track: \(skipped)")
            #expect(SongActionResolver.instrumentRepairs(more, in: other) == ["Claude suggested “celesta”; there isn’t one, so it used Glockenspiel."])
            #expect(SongAction(kind: "setInstrument", value: "melody 2 sax tenor").instrumentValue?.track == "melody 2 sax")
            // What each chip of the edit's review shows: the instrument the action ends up with.
            #expect(actions.map { $0.instrumentEntry(in: project)?.id } == ["strings-ensemble", "trumpet", "kit-brushes", "upright-pizz"])
            #expect(more[0].instrumentEntry(in: other)?.id == "kit-rock" && more[1].instrumentEntry(in: other)?.id == "glockenspiel")
            #expect(SongAction(kind: "setTempo", amount: 90).instrumentEntry(in: other) == nil)
        }
    }

    @Test func typedWordsChooseInstrumentsInRussianAndEnglish() throws {
        try InstrumentFixtures.with {
            let project = try Self.song()
            let both = [SongAction(kind: "setInstrument", value: "chords strings-ensemble"), SongAction(kind: "setInstrument", value: "melody 1 brass-section")]
            #expect(SongEditParser.instrumentActions("chorus strings and brass", project: project) == both)
            #expect(SongEditParser.instrumentActions("Make the chorus with strings and brass", project: project) == both)
            #expect(SongEditParser.instrumentActions("припев струнными и медью", project: project) == both)
            #expect(SongEditParser.instrumentActions("сделай припев со струнными и медью", project: project) == both)
            #expect(SongEditParser.instrumentActions("chords on piano, melody trumpet", project: project)
                    == [SongAction(kind: "setInstrument", value: "chords piano-v2"), SongAction(kind: "setInstrument", value: "melody 1 trumpet")])
            #expect(SongEditParser.instrumentActions("мелодию трубой, аккорды на рояле", project: project)
                    == [SongAction(kind: "setInstrument", value: "melody 1 trumpet"), SongAction(kind: "setInstrument", value: "chords grand-steinway")])
            #expect(SongEditParser.instrumentActions("trumpet on the melody", project: project) == [SongAction(kind: "setInstrument", value: "melody 1 trumpet")])
            #expect(SongEditParser.instrumentActions("щётки на ударных", project: project) == [SongAction(kind: "setKit", value: "kit-brushes")])
            #expect(SongEditParser.instrumentActions("brushes and an upright bass", project: project)
                    == [SongAction(kind: "setKit", value: "kit-brushes"), SongAction(kind: "setInstrument", value: "bass upright-pizz")])
            #expect(SongEditParser.instrumentActions("make the melody a flute", project: project) == [SongAction(kind: "setInstrument", value: "melody 1 concert-flute")])
            // Other edits stay the parser's: removing, keeping, fills, busier, writing a hook.
            for text in ["remove the strings", "keep the piano", "убери гитару", "add a fill before the chorus", "make the chords busier",
                         "add a melody in the chorus", "make the chorus denser", "transpose up 2"] {
                #expect(SongEditParser.instrumentActions(text, project: project).isEmpty, "\(text)")
            }
            #expect(SongEditParser.intent("chorus strings and brass", project: project) == .unknown)
            #expect(SongEditParser.intent("remove the hats in the chorus", project: project) == .edit)
        }
    }

    @Test func onThisIPhoneTheBarEditAppliesTheInstruments() throws {
        try InstrumentFixtures.with {
            let project = try Self.song()
            let chorus = project.sections[1]
            let bars = (chorus.start / barTicks)...((chorus.start + chorus.length) / barTicks - 1)
            #expect(AssistantRoute.route("chorus strings and brass", project: project, selectedSectionID: project.sections[0].id) == .claudeEdit(bars))
            let input = BarEditTask.Input(project: project, bars: bars, text: "припев струнными и медью", language: "ru")
            let plan = try #require(BarEditTask.offlinePlan(input))
            let result = try BarEditTask.result(plan, input: input)
            // 65: in part of the song each named instrument gets a new track that plays only in the
            // selected bars; the song's own tracks keep their sound and every note.
            let edited = result.output.project
            #expect(edited.tracks.count == 6 && edited.tracks[4].studioSound == "strings-ensemble" && edited.tracks[5].studioSound == "brass-section")
            #expect(edited.tracks[0].studioSound == project.tracks[0].studioSound && edited.tracks[3].studioSound == project.tracks[3].studioSound)
            #expect(result.output.rows == ["Melody 2 → String ensemble", "Melody 3 → Brass section"])
            #expect(Compiler.notes(edited).filter { $0.track < 4 } == Compiler.notes(project), "No note moves")
            let added = Compiler.notes(edited).filter { $0.track >= 4 }
            #expect(Set(added.map(\.track)) == [4, 5] && added.allSatisfy { bars.contains($0.tick / barTicks) }, "Both play, in the chorus only")
        }
    }

    @Test func newSongsTakeTheGenresInstrumentsOnlyWhenAsked() throws {
        try InstrumentFixtures.with {
            var jazz = try Self.song()
            SoundDefaults(studioMix: true, instruments: true).apply(to: &jazz, genre: .jazz)
            #expect(jazz.tracks[1].studioSound == "kit-brushes" && jazz.tracks[2].studioSound == "upright-pizz" && jazz.tracks[3].studioSound == "sax-tenor")
            #expect(jazz.tracks[0].studioSound == "piano-v2", "The chords keep the 58 studio piano")
            #expect(jazz.tracks[1].dynamics?.chokeGroups == [[2, 3]])
            let base = try Self.song()
            var off = base
            SoundDefaults(studioMix: true, instruments: false).apply(to: &off, genre: .jazz)
            var song58 = base
            song58.feel = SoundDefaults().feel(for: .jazz); song58.setStudioMix(SoundDefaults().studioMix(for: .jazz)); SoundDefaults().applyStudioSounds(to: &song58)
            #expect(off == song58, "Off (and under UI tests) a new song is exactly the 58 one")
            var noGenre = try Self.song()
            SoundDefaults(instruments: true).apply(to: &noGenre, genre: nil)
            // 64: a song with a beat and no genre plays the studio kit; the other tracks keep theirs.
            #expect(noGenre.tracks[1].studioSound == (StudioSoundPCM.kernelSupportsLGS2 ? "kit-studio" : nil))
            #expect(noGenre.tracks.dropFirst(2).allSatisfy { $0.studioSound == nil })
            var electronic = try Self.song()
            SoundDefaults(studioMix: false, instruments: true).apply(to: &electronic, genre: .techno)
            #expect(electronic.tracks.allSatisfy { $0.studioSound == nil }, "Electronic styles keep their machines")
            var own = try Self.song()
            own.tracks[3].synth = SynthPatch()
            SoundDefaults(studioMix: false, instruments: true).apply(to: &own, genre: .jazz)
            #expect(own.tracks[3].studioSound == nil && own.tracks[3].synth != nil, "A track with its own sound keeps it")
        }
        #expect(!Build59Launch(arguments: ["--uitesting"]).genreInstruments)
    }
}
