import Foundation
import Testing
@testable import MusicDomain

/// 66 · Tester feedback on build 64 (a handpan player): «современный акустический джаз, минимализм,
/// перебор хэндпана, духовые, виолончель вместо контрабаса» played as American swing or hip-hop: the
/// refused double bass played the bass, the cello became a lead, «духовые» was not read, the drums
/// swung, the harmony was a ii–V–I. «Я хотел английский джаз, а получился американский». A style
/// profile (`MusicStyleProfile`) now reads the sub-family, modifiers, feel, space, harmonic rhythm,
/// substitutions and techniques, and every generator plays them.
struct Build66StyleProfileTests {
    static let andrey = "современный акустический джаз, минимализм, перебор хэндпана, духовые, виолончель вместо контрабаса"
    static let andreyEnglish = "modern acoustic jazz, minimalism, handpan picking, winds, cello instead of double bass"

    static func blank() -> Project {
        var project = Project(name: "Blank")
        SoundDefaults().apply(to: &project, genre: nil)
        return project
    }

    static func sound(_ track: Track) -> String? {
        if let id = track.studioSound { return id }
        if let patch = track.synth, let preset = SynthPatch.presets.first(where: { $0.patch == patch }) { return "synth:" + preset.name }
        return nil
    }

    static func compose(_ text: String, plan edit: ((inout BackingPlan) -> Void)? = nil, keepTempo: Bool = true) throws -> (plan: BackingPlan, result: ClaudeBacking.Result) {
        let project = blank()
        let brief = BackingBrief(style: "", mood: text, keepKeyAndTempo: keepTempo, form: .free)
        var plan = RulesBackingComposer.plan(brief, project: project)
        edit?(&plan)
        return (plan, try ClaudeBacking.candidate(plan, brief: brief, project: project))
    }

    // MARK: Reading the words

    @Test func andreysRequestReadsAsModernLondonJazz() throws {
        let profile = MusicStyleProfile.read(Self.andrey)
        #expect(profile.family == .jazz && profile.subFamily == .londonJazz && profile.genre == .jazz)
        #expect(profile.modifiers == [.acoustic, .minimal, .modern])
        #expect(profile.feel == .straight8, "Straight eighths, never swing or boom bap")
        #expect(profile.density == .sparse && profile.space == .hall && profile.harmonicRhythm == .slow && profile.kit == .brushes)
        #expect(profile.tempoRange == 84...118 && profile.prefersMinor == true && profile.harmonyFamily == .modal && profile.meter == "4/4")
        let swap = try #require(profile.substitution(for: .bass))
        #expect(swap == .init(replaced: "upright-pizz", role: .bass, instrument: "cello-solo", technique: .arco), "The cello plays the bass line, bowed")
        #expect(profile.replaces("upright-pizz") && profile.replaces("contrabass") && profile.replaces("upright-arco") && !profile.replaces("cello-solo"))
        #expect(profile.technique(for: .chords) == .picking && profile.technique(for: .lead) == .longTones)
        let instruments = try #require(profile.instruments(in: Self.andrey))
        #expect(instruments == .init(chords: "hang", bass: "cello-solo", melody: "sax-tenor"), "«Духовые» in jazz: a tenor sax lead")
        // Before 66 the same words put the refused double bass on the bass and the cello on the lead.
        #expect(InstrumentRequest.plan(Self.andrey) == .init(chords: "hang", bass: "upright-pizz", melody: "cellos"))
        #expect(MusicStyleProfile.read(Self.andrey) == MusicStyleProfile.read(Self.andrey), "Deterministic")
    }

    @Test func theEnglishRequestReadsTheSame() throws {
        let profile = MusicStyleProfile.read(Self.andreyEnglish)
        #expect(profile.subFamily == .londonJazz && profile.feel == .straight8 && profile.space == .hall)
        #expect(profile.substitution(for: .bass)?.instrument == "cello-solo" && profile.substitution(for: .bass)?.technique == .arco)
        #expect(profile.instruments(in: Self.andreyEnglish) == .init(chords: "hang", bass: "cello-solo", melody: "sax-tenor"))
    }

    @Test(arguments: ["английский джаз", "британский джаз для вечера", "лондонский джаз", "British jazz", "UK jazz with piano", "jazz like GoGo Penguin",
                      "something in the spirit of Portico Quartet, jazz"])
    func englishJazzIsLondonJazzNotSwing(_ text: String) {
        let profile = MusicStyleProfile.read(text)
        #expect(profile.subFamily == .londonJazz, "\(profile)")
        #expect(profile.feel == .straight8)
    }

    @Test func aLanguageIsNoStyle() {
        #expect(!MusicStyleProfile.read("джаз с текстом на английском").has(.british))
        #expect(!MusicStyleProfile.read("jazz with english lyrics").has(.british))
        #expect(MusicStyleProfile.read("swing jazz in English").subFamily == nil, "Swing and big band stay American")
    }

    @Test(arguments: ["replace the double bass with a cello", "swap the upright bass for a cello", "замени контрабас на виолончель",
                      "вместо контрабаса виолончель", "cello, not double bass", "виолончель, а не контрабас", "cello rather than double bass",
                      "виолончель взамен контрабаса"])
    func everyWayOfSwappingPutsTheCelloOnTheBass(_ text: String) throws {
        let profile = MusicStyleProfile.read(text)
        let swap = try #require(profile.substitution(for: .bass), "\(text)")
        #expect(swap.instrument == "cello-solo" && swap.replaced == "upright-pizz" && swap.technique == .arco)
        #expect(profile.instruments(in: text)?.bass == "cello-solo" && profile.instruments(in: text)?.melody == nil)
    }

    @Test func swapsOnOtherRoles() {
        let keys = MusicStyleProfile.read("piano instead of guitar")
        #expect(keys.substitution(for: .chords)?.instrument == "piano-v2" && keys.replaces("steel-guitar"))
        let drums = MusicStyleProfile.read("cajon instead of drums")
        #expect(drums.substitution(for: .drums)?.instrument == "kit-cajon")
        let pizz = MusicStyleProfile.read("pizzicato cello instead of the bass")
        #expect(pizz.substitution(for: .bass)?.instrument == "cello-solo" && pizz.substitution(for: .bass)?.technique == .pizzicato)
        // "X, not Y" swaps only when X can play Y's part: a flute is no bass, so the bass is just left out.
        #expect(MusicStyleProfile.read("flute, not bass").substitution(for: .bass) == nil)
    }

    @Test func meters() {
        let waltz = MusicStyleProfile.read("a jazz waltz in 3/4")
        #expect(waltz.askedMeter == "3/4" && waltz.meter == "4/4" && waltz.meterNote != nil)
        let ballad = MusicStyleProfile.read("6/8 ballad")
        #expect(ballad.askedMeter == "6/8" && ballad.feel == .shuffle)
    }

    @Test func feelsSpaceAndTempo() {
        #expect(MusicStyleProfile.read("hip hop, no swing").feel == .straight8)
        #expect(MusicStyleProfile.read("broken beat").subFamily == .brokenBeat && MusicStyleProfile.read("broken beat").feel == .broken)
        #expect(MusicStyleProfile.read("neo-soul").feel == .swing && MusicStyleProfile.read("neo-soul").space == .plate)
        #expect(MusicStyleProfile.read("nordic jazz").kit == .brushes && MusicStyleProfile.read("nordic jazz").technique(for: .bass) == .arco)
        #expect(MusicStyleProfile.read("spiritual jazz").harmonicRhythm == .still)
        #expect(MusicStyleProfile.read("минимализм в духе Райха").subFamily == .minimalism)
        #expect(MusicStyleProfile.read("dry lo-fi").space == .dry)
        #expect(MusicStyleProfile.read("modern jazz at 92 bpm").tempo == 92)
        #expect(MusicStyleProfile.read("slow British jazz").tempoRange == 84...101)
        #expect(MusicStyleProfile.read("live house").kit == .acoustic, "Live: a recorded kit, not a machine")
        #expect(MusicStyleProfile.read("electronic jazz").isElectronic && MusicStyleProfile.read("electronic jazz").kit == .electronic)
    }

    @Test(arguments: ["lo-fi hip hop", "jazz trio", "trap", "warm indie pop about summer by the sea", "folk with acoustic guitar", "rock ballad",
                      "handpan and bansuri flute", "джазовое трио"])
    func requestsThatNameNoneOfThisPlayAsBefore(_ text: String) {
        #expect(MusicStyleProfile.resolve(words: text) == nil, "\(MusicStyleProfile.read(text))")
    }

    // MARK: The band

    @Test func theLineupHonoursTheSwapWhateverThePlanPicks() throws {
        let profile = try #require(MusicStyleProfile.resolve(words: Self.andrey))
        let lineup = StyleBand.lineup(words: Self.andrey, plan: nil, project: Self.blank(), lead: .newTrack, profile: profile)
        #expect(lineup.instruments == .init(chords: "hang", bass: "cello-solo", melody: "sax-tenor", drums: "kit-brushes"))
        // Claude read the cello as a lead and kept the double bass: the swap still wins.
        let claude = BackingPlan.Instruments(chords: "hang", bass: "upright-pizz", melody: "cellos", drums: "")
        let fixed = StyleBand.lineup(words: Self.andrey, plan: claude, project: Self.blank(), lead: .newTrack, profile: profile)
        #expect(fixed.instruments.bass == "cello-solo" && fixed.instruments.melody != "cellos" && fixed.instruments.melody != "upright-pizz")
        // A sub-family plays its own band where the words name nothing.
        let london = try #require(MusicStyleProfile.resolve(words: "British jazz"))
        let band = StyleBand.lineup(words: "British jazz", plan: nil, project: Self.blank(), lead: .newTrack, profile: london)
        #expect(band.instruments == .init(chords: "grand-steinway", bass: "upright-arco", melody: "sax-tenor", drums: "kit-studio"))
        #expect(band.synths.isEmpty)
    }

    @Test func subFamilyBandsAndBeatsPlayWithoutADownload() {
        for sub in MusicStyleProfile.SubFamily.allCases {
            if let band = sub.band {
                for (role, sounds) in [(TrackRole.harmony, band.chords), (.bass, band.bass), (.melody, band.lead)] {
                    #expect(sounds.contains { StyleBand.playable($0, role: role) } || sounds.isEmpty, "\(sub) \(role)")
                }
                if let kit = band.kit { #expect(StyleBand.available(kit, role: .drums), "\(sub) kit") }
            }
            var profile = MusicStyleProfile()
            profile.subFamily = sub
            for id in profile.resolved().curatedBeats { #expect(BeatPreset.preset(id) != nil, "\(sub): \(id)") }
        }
        for kit in MusicStyleProfile.Kit.allCases {
            var profile = MusicStyleProfile()
            profile.kit = kit
            if let id = profile.kitID { #expect(StyleBand.available(id, role: .drums)) }
        }
    }

    @Test func theModalFamilyHasWholeBarVamps() {
        for minor in [true, false] {
            for pick in 0..<6 {
                let bars = StyleHarmony.sketchBars(family: .modal, minor: minor, pick: pick)
                #expect(bars.count >= 4 && bars.count <= 8)
            }
        }
        #expect(StyleHarmony.Family.modal.usualMinor == true)
        #expect(StyleHarmony.family(for: "modal") != .modal, "No word reaches the family; the profile chooses it")
    }

    // MARK: The offline composer and Claude's backing

    @Test func theOfflineComposerPlaysAndreysRequest() throws {
        let (plan, result) = try Self.compose(Self.andrey)
        let curated = MusicStyleProfile.read(Self.andrey).curatedBeats
        for part in plan.sections {
            #expect(part.rhythm == "none" || curated.contains(part.rhythm), "\(part.name): \(part.rhythm)")
            #expect(part.texture == "handpan", "The handpan picks its ostinato: \(part.name) \(part.texture)")
            #expect(["held", "rootFifth"].contains(part.bass), "A bowed bass line: \(part.bass)")
            #expect(part.chords.allSatisfy { $0.beats >= 8 }, "Two bars a chord or more: \(part.chords)")
            #expect(part.feel != "loose")
        }
        #expect(plan.styleProfile?.family == "londonJazz")
        let project = result.project
        #expect(Self.sound(project.tracks[0]) == "hang")
        let bass = try #require(project.tracks.firstIndex { $0.role == .bass })
        #expect(project.tracks[bass].studioSound == "cello-solo", "\(project.tracks.map(Self.sound))")
        #expect(!project.tracks.contains { ["upright-pizz", "upright-arco", "contrabass"].contains($0.studioSound ?? "") }, "No double bass anywhere")
        #expect(project.tracks.contains { $0.role == .melody && $0.studioSound == "sax-tenor" }, "\(project.tracks.map(Self.sound))")
        #expect(project.tracks[1].studioSound == "kit-brushes")
        #expect(project.masterFX?.space == nil, "A handpan rings in the classic room (Texture.rings), whatever the hall the style asks")
        #expect(result.repairs.contains { $0.contains("instead of") }, "\(result.repairs)")
        #expect(!project.tracks.contains { $0.synth != nil }, "Acoustic: no synths")
    }

    @Test func aNewSongMovesIntoTheStylesTempo() throws {
        let (plan, result) = try Self.compose(Self.andrey, keepTempo: false)
        #expect((84...118).contains(plan.tempo) && (84...118).contains(Int(result.project.bpm)))
        #expect(plan.key.mode == "minor")
    }

    @Test func claudesSwingBeatAndMisreadInstrumentsAreAligned() throws {
        let (_, result) = try Self.compose(Self.andrey) { plan in
            for index in plan.sections.indices where plan.sections[index].rhythm != "none" {
                plan.sections[index].rhythm = "jazz-brushes"
                plan.sections[index].texture = "broken"
                plan.sections[index].bass = "walking"
            }
            plan.instruments = .init(chords: "hang", bass: "upright-pizz", melody: "cellos", drums: "")
            plan.styleProfile = .empty
        }
        let project = result.project
        let bass = try #require(project.tracks.firstIndex { $0.role == .bass })
        #expect(project.tracks[bass].studioSound == "cello-solo")
        #expect(!project.tracks.contains { $0.studioSound == "cellos" || $0.studioSound == "upright-pizz" })
        #expect(result.repairs.contains { $0.contains("beat was changed") }, "\(result.repairs)")
        #expect(!project.sections.contains { $0.backing?.rhythm == "jazz-brushes" })
        #expect(project.sections.allSatisfy { $0.backing?.bass != .walking }, "The bowed cello plays long notes")
    }

    @Test func claudesStyleProfileFillsWhatTheWordsLeaveOpenAndIsChecked() throws {
        var notes: [String] = []
        let plan = StyleProfilePlan(family: "nordicJazz", feel: "nonsense", substitutions: [.init(replace: "piano", with: "vibes", role: "chords")])
        let profile = try #require(MusicStyleProfile.resolve(words: "a calm jazz tune", plan: plan, repairs: &notes))
        #expect(profile.subFamily == .nordicJazz && profile.feel == .straight8)
        #expect(profile.substitution(for: .chords)?.instrument == "vibes")
        #expect(notes.contains { $0.contains("nonsense") }, "\(notes)")
        // The words win: London jazz stays London jazz, the words' swap stays.
        var more: [String] = []
        let words = try #require(MusicStyleProfile.resolve(words: Self.andrey, plan: StyleProfilePlan(family: "neoSoul", feel: "swing",
                                                                                                        substitutions: [.init(replace: "", with: "bass-finger", role: "bass")]), repairs: &more))
        #expect(words.subFamily == .londonJazz && words.feel == .straight8 && words.substitution(for: .bass)?.instrument == "cello-solo")
    }

    // MARK: Schemas, plans and the primer

    @Test func schemasAskForTheProfileAndPlansCarryIt() throws {
        for schema in [ClaudeBacking.planSchema, TrackBriefTask.schema, SongPlanTask.schema] {
            let object = try #require(schema.foundation as? [String: Any])
            #expect(Set(object["required"] as? [String] ?? []).contains("styleProfile"))
        }
        let input = TrackBriefTask.Input(text: Self.andrey, language: "ru")
        for plan in [TrackBriefTask.fixturePlan(input), try #require(TrackBriefTask.offlinePlan(input))] {
            #expect(WholeSongTests.violations(try WholeSongTests.json(plan), TrackBriefTask.schema).isEmpty)
        }
        let song = WholeSongPrompt.rulesPlan(WholeSongBrief(text: Self.andrey, genre: nil, mood: nil, language: .russian), fixture: true)
        #expect(WholeSongTests.violations(try WholeSongTests.json(song), SongPlanTask.schema).isEmpty)
        let backing = RulesBackingComposer.plan(BackingBrief(style: "", mood: Self.andrey, form: .free), project: Self.blank())
        let field = try #require(backing.styleProfile)
        #expect(WholeSongTests.violations(try WholeSongTests.json(field), StyleProfilePlan.schema).isEmpty)
        // Plans written before 66 still read.
        let old = #"{"title":"T","tempo":90,"key":{"root":"C","mode":"minor"},"sections":[],"explanation":"x"}"#
        #expect(try JSONDecoder().decode(BackingPlan.self, from: Data(old.utf8)).styleProfile == nil)
    }

    @Test func thePrimerTeachesTheProfileAndStaysTheSame() {
        let primer = ClaudePrimer.text
        #expect(primer.contains("STYLE PROFILE") && primer.contains("londonJazz") && primer.contains("английский"))
        #expect(primer.contains("honour \"X instead of Y\""))
        // The safety preamble (66) comes first, then the cached primer, unchanged.
        #expect(primer == ClaudePrimer.text && ClaudeBacking.system.hasPrefix(ClaudeSafety.preamble + "\n\n" + primer))
        #expect(primer.contains(MusicStyleProfile.primerSection))
        #expect(ClaudeBacking.instructions.contains("styleProfile") && SongPlanTask.instructions.contains("styleProfile"))
        #expect(TrackBriefTask.instructions.contains("londonJazz") && TrackBriefTask.instructions.contains("not the current ones"))
    }

    // MARK: The track builder

    @Test func theTrackBuilderPlaysAndreysRequestOnThisIPhone() throws {
        let input = TrackBriefTask.Input(text: Self.andrey, language: "ru")
        let brief = try TrackBriefTask.result(try #require(TrackBriefTask.offlinePlan(input)), input: input).output
        #expect(brief.style == .jazz && brief.minor && (84...118).contains(brief.tempo))
        #expect(brief.styleProfile?.subFamily == .londonJazz)
        #expect(brief.instruments == .init(chords: "hang", bass: "cello-solo", melody: "sax-tenor"))
        #expect(!brief.chordText.contains("7 ") || brief.chordText.contains("m9"), "Modal vamps: \(brief.chordText)")
        let project = try PreparedTrackDraft.arrangedProject(brief: brief, name: "T", sourcePrompt: Self.andrey)
        #expect(project.tracks[0].studioSound == "hang")
        let bass = try #require(InstrumentTargets.track(for: .bass, in: project))
        #expect(project.tracks[bass].studioSound == "cello-solo")
        #expect(project.tracks.contains { $0.role == .melody && $0.studioSound == "sax-tenor" })
        #expect(project.tracks[1].studioSound == "kit-brushes")
        #expect(project.masterFX?.space == nil, "A handpan rings in the classic room (Texture.rings), whatever the hall the style asks")
        #expect(project.sections.allSatisfy { $0.backing?.texture == .handpan }, "The handpan picks its ostinato")
        // The drums are a groove of the library, straight or broken on brushes: no swung ride, no boom bap.
        #expect(!project.patterns.flatMap(\.drums).isEmpty)
        for section in project.sections {
            let feel = try #require(GrooveLibrary.feel(at: section.start, in: project))
            #expect([.brokenBeat, .straight8].contains(feel), "\(section.name): \(feel)")
        }
        // The bowed cello holds long notes.
        let bassNotes = project.tracks[bass].clips.compactMap { clip in project.patterns.first { $0.id == clip.patternID } }.flatMap { $0.notes ?? [] }
        #expect(!bassNotes.isEmpty && bassNotes.allSatisfy { $0.duration >= 2 * ppq - 100 }, "\(bassNotes.map(\.duration))")
    }

    @Test func claudeReadingLondonJazzAsHipHopPlaysJazz() throws {
        let input = TrackBriefTask.Input(text: Self.andrey, language: "ru")
        let plan = TrackBriefPlan(explanation: "Hip-hop", style: "hipHop", tempo: 86, key: "D", minor: true, length: "8", chords: ["Dm7", "Bbmaj7", "Gm7", "A7"],
                                  instruments: .init(chords: "hang", bass: "upright-pizz", melody: "cellos", drums: ""), styleProfile: .empty)
        let result = try TrackBriefTask.result(plan, input: input)
        let brief = result.output
        #expect(brief.style == .jazz && result.repairs.contains { $0.contains("groove") })
        #expect(brief.instruments?.bass == "cello-solo" && brief.instruments?.melody != "cellos")
        #expect(brief.tempo == 86, "Inside London jazz's range")
        // The answer's one-bar chords play two bars each (slow harmonic rhythm).
        let project = try PreparedTrackDraft.arrangedProject(brief: brief, name: "T", sourcePrompt: Self.andrey)
        let chords = project.patterns.flatMap(\.chords).sorted { $0.tick < $1.tick }
        #expect(chords.count >= 2)
    }

    // MARK: The groove library (`GrooveSpec`)

    @Test func theProfileShapesTheGrooveLibrary() throws {
        // English jazz, which the library alone swings, plays straight or broken on a soft kit.
        let english = "английский джаз"
        let swung = GrooveSpec.reading(english, base: GrooveSpec.defaults(for: .jazz))
        #expect(swung.feel == .swing, "Without the profile: \(swung.feel)")
        let shaped = MusicStyleProfile.read(english).groove(swung, words: english)
        #expect(shaped.feel == .brokenBeat && [.jazzKit, .brushes].contains(shaped.kitFamily), "\(shaped)")
        // Andrey: brushes, sparse and calm; the seed, role and groove to avoid stay.
        var base = GrooveSpec.reading(Self.andrey, base: GrooveSpec.defaults(for: .jazz))
        base.seed = 7; base.role = .chorus
        let spec = MusicStyleProfile.read(Self.andrey).groove(base, words: Self.andrey)
        #expect([.brokenBeat, .straight8].contains(spec.feel) && spec.kitFamily == .brushes && spec.density <= 0.3 && spec.energy < 0.5, "\(spec)")
        #expect(spec.seed == 7 && spec.role == .chorus)
        // A feel the words spell wins; minimalism plays a minimal beat on hand percussion; neo-soul never a jazz ride.
        #expect(MusicStyleProfile.read("British jazz, broken beat").groove(GrooveSpec(), words: "British jazz, broken beat").feel == .brokenBeat)
        let minimal = MusicStyleProfile.read("минимализм в духе Райха").groove(GrooveSpec(feel: .straight16), words: "минимализм в духе Райха")
        #expect(minimal.feel == .sparse && minimal.kitFamily == .percussion, "\(minimal)")
        #expect(MusicStyleProfile.read("neo-soul").groove(GrooveSpec.defaults(for: .rnb), words: "neo-soul").feel != .swing)
        #expect(MusicStyleProfile.read("electronic jazz").groove(GrooveSpec.defaults(for: .jazz), words: "electronic jazz").kitFamily.isMachine)
    }

    @Test func theBackingAndTheBuilderPlayTheProfilesGroove() throws {
        let (_, result) = try Self.compose(Self.andrey)
        let song = result.project
        #expect(song.patterns.compactMap(\.template).allSatisfy { $0.hasPrefix("groove:") }, "\(song.patterns.compactMap(\.template))")
        #expect(song.tracks[1].studioSound == "kit-brushes")
        #expect(result.changes.allSatisfy { ["", "Broken beat", "Straight eighths"].contains($0.rhythm) }, "\(result.changes.map(\.rhythm))")
        // English jazz through the track builder: no swing, whatever the builder's jazz style plays.
        let input = TrackBriefTask.Input(text: "английский джаз", language: "ru")
        let brief = try TrackBriefTask.result(try #require(TrackBriefTask.offlinePlan(input)), input: input).output
        #expect(brief.styleProfile?.subFamily == .londonJazz)
        #expect(GrooveSpec.trackBuilder(brief, prompt: "английский джаз").feel != .swing)
        let project = try PreparedTrackDraft.arrangedProject(brief: brief, name: "T", sourcePrompt: "английский джаз")
        #expect(project.sections.allSatisfy { GrooveLibrary.feel(at: $0.start, in: project) != .swing })
        // The feel's name reads from the WholeSong table (Localizable.strings is frozen).
        #expect(GrooveSpec.Feel.allCases.allSatisfy { !$0.localizedTitle.isEmpty })
        #expect(GrooveLibrary.localizedBeat("Broken beat") == GrooveSpec.Feel.brokenBeat.localizedTitle)
    }

    // MARK: The texture engine (`TextureSpec`)

    @Test func theProfileShapesTheTexture() throws {
        // The texture engine reads Andrey's words as minimalism; the profile plays London jazz's texture.
        #expect(TextureSpec.family(Self.andrey) == "minimalism")
        let spec = MusicStyleProfile.read(Self.andrey).textureSpec(TextureSpec.preset(words: Self.andrey), words: Self.andrey)
        #expect(spec.voicing == .quartal && spec.space == .hall && spec.send >= 0.26 && spec.bed == .none, "84: no held layer nobody asked for: \(spec)")
        #expect(!spec.chorusDoubling && spec.arc != .strong && spec.legato, "Minimal: a gentle arc, nothing doubled; the bowed cello joined")
        // A spelled space wins; a plate plays the classic room (the plate returns about 7 dB less).
        #expect(MusicStyleProfile.read("British jazz, dry").textureSpec(TextureSpec(), words: "British jazz, dry").space == .dry)
        #expect(MusicStyleProfile.read("neo-soul").textureSpec(TextureSpec.preset(words: "neo-soul"), words: "neo-soul").space == .room)
        #expect(MusicStyleProfile.read("acoustic pop").textureSpec(TextureSpec(bed: .pad), words: "acoustic pop").bed != .pad, "No synth pad")
        // A British-jazz piano song plays in the hall; Andrey's handpan rings in the classic room.
        let (_, piano) = try Self.compose("British jazz with piano")
        #expect(piano.project.masterFX?.space == .hall)
        let (_, andrey) = try Self.compose(Self.andrey)
        #expect(andrey.project.masterFX?.space == nil)
        let chords = try #require(andrey.project.tracks.firstIndex { $0.role == .harmony })
        #expect(andrey.project.tracks[chords].pan != 0, "Every part takes its place")
    }

    @Test func wholeSongRulesPlanPlaysTheProfile() {
        let brief = WholeSongBrief(text: Self.andrey, genre: nil, mood: nil, language: .russian)
        let plan = WholeSongPrompt.rulesPlan(brief, fixture: true)
        #expect(plan.instruments?.bass == "cello-solo" && plan.instruments?.chords == "hang")
        #expect(plan.parts.allSatisfy { $0.texture == "handpan" })
        #expect(plan.styleProfile?.family == "londonJazz" && (84...118).contains(plan.tempo))
    }

    // MARK: The form (`StyleForms`)

    /// Andrey's London jazz takes British jazz's forms: the handpan ostinato alone, the band joining
    /// in, a climax; swells, stops and pickups between the parts, no drum fills; the cello keeps the
    /// bass line the trio would give the upright bass; three generations in a row differ.
    @Test func theProfileShapesTheForm() throws {
        #expect(MusicStyleProfile.read(Self.andrey).formSub == .britishJazz && StyleForms.sub(for: Self.andrey) == .britishJazz)
        #expect(StyleForms.energy(for: Self.andrey) < 0.34 && StyleForms.density(for: Self.andrey) < 0.5, "Sparse and calm: one peak")
        #expect(StyleForms.sub(for: "spiritual jazz") == nil && StyleForms.sub(for: "minimal piano ostinato") == .minimalism)
        var memory = StyleMemoryProfile()
        var prints: [GenerationFingerprint] = []
        for variation in 0..<3 {
            var brief = BackingBrief(style: "", mood: Self.andrey, keepKeyAndTempo: false, form: .free, variation: variation)
            brief.recent = memory.recent(similarTo: Self.andrey)
            let plan = RulesBackingComposer.plan(brief, project: .demo())
            #expect(plan.instruments?.bass == "cello-solo" && plan.instruments?.chords == "hang" && plan.instruments?.drums == "kit-brushes", "\(String(describing: plan.instruments))")
            #expect((84...118).contains(plan.tempo) && plan.key.mode == "minor")
            #expect(plan.styleProfile?.family == "londonJazz")
            let song = try ClaudeBacking.candidate(plan, brief: brief, project: .demo()).project
            let bass = try #require(song.tracks.first { $0.role == .bass })
            #expect(bass.studioSound == "cello-solo" && !song.tracks.contains { $0.studioSound == "upright-pizz" })
            let intro = song.sections[0]
            #expect(StyleHarmony.kind(of: intro.name) == .intro && intro.backing?.restingTracks?.contains(bass.id) == true, "The handpan starts alone")
            #expect(Build65FormTests.notes(song, role: .drums, in: intro).isEmpty)
            #expect(song.sections.dropLast().allSatisfy { $0.transition != nil && $0.transition?.fill == nil }, "\(song.sections.map { $0.transition?.summary ?? "-" })")
            #expect(song.sections.contains { $0.name == "Climax" && $0.backing?.energy == .dense })
            #expect(song.sections.allSatisfy { $0.backing?.texture == .handpan })
            #expect(song.sections.filter { $0.backing?.rhythm != nil }.allSatisfy { GrooveLibrary.feel(at: $0.start, in: song) != .swing })
            memory.observe(song)
            prints.append(GenerationFingerprint(project: song))
        }
        #expect(zip(prints, prints.dropFirst()).allSatisfy { $0.form != $1.form && $1.differences(from: $0) >= 2 }, "\(prints.map(\.line))")
        // The whole song takes the same forms.
        let whole = WholeSongPrompt.rulesPlan(WholeSongBrief(text: Self.andrey, genre: nil, mood: nil, language: .russian), fixture: false)
        #expect(whole.parts.first?.role == "intro" && whole.parts.contains { $0.name == "Climax" }, "\(whole.parts.map(\.name))")
        // The forms' new words read from the WholeSong table.
        #expect(!SectionTransition(beats: 2, swell: true, pickup: true).localizedSummary.isEmpty && !StyleForms.localizedName("Climax").isEmpty)
    }

    // MARK: Whole song: tempo, bed; the cello's level

    /// Whole songs in a row move their tempo with the memory inside London jazz's range, as the
    /// backing composer does (a spelled tempo stays); the bed rests where the form rests the lead.
    @Test func wholeSongsMoveTheirTempoAndRestTheBed() throws {
        var memory = StyleMemoryProfile()
        var tempos: [Int] = []
        for variation in 0..<3 {
            var brief = WholeSongBrief(text: Self.andrey, language: .none, variation: variation)
            brief.recent = memory.recent(similarTo: Self.andrey)
            let plan = WholeSongPrompt.rulesPlan(brief, fixture: false)
            #expect((84...118).contains(plan.tempo))
            tempos.append(plan.tempo)
            memory.observe(try WholeSongBuilder.draft(plan, brief: brief).project)
        }
        #expect(zip(tempos, tempos.dropFirst()).allSatisfy { abs($0 - $1) >= 3 }, "\(tempos)")
        print("London jazz whole songs in a row: \(tempos) BPM")
        let lastSong = try #require(memory.recent(similarTo: Self.andrey).last)
        var spelled = WholeSongBrief(text: Self.andrey + ", \(lastSong.tempo) BPM", language: .none, variation: 3)
        spelled.recent = memory.recent(similarTo: Self.andrey)
        #expect(WholeSongPrompt.rulesPlan(spelled, fixture: false).tempo == lastSong.tempo, "A spelled tempo stays")
        #expect(WholeSongPrompt.rulesPlan(WholeSongBrief(text: Self.andrey, language: .none), fixture: true).tempo == tempos[0], "The fixture keeps its tempo")

        // The bed (`Texture`) rests in the handpan's intro, where the form rests the lead, and plays later. 84: the words ask for it.
        let song = try #require(try WholeSongPipeline.run(WholeSongBrief(text: Self.andrey + ", с тихим фоном", language: .none), mode: .rules, defaults: SoundDefaults()).draft).project
        let bed = try #require(song.tracks.firstIndex(where: Texture.isBed))
        let intro = song.sections[0]
        #expect(StyleHarmony.kind(of: intro.name) == .intro && intro.backing?.restingTracks?.contains(song.tracks[bed].id) == true)
        let bedNotes = Compiler.notes(song).filter { $0.track == bed }
        #expect(!bedNotes.contains { $0.tick < intro.length } && !bedNotes.isEmpty, "\(song.sections.map(\.name))")
    }

    /// The solo cello on the bass line plays at a recording's level (2 dB under its fader) and keeps
    /// its own sound: it carries on a phone, so it takes no presence lift.
    @Test func theSoloCelloPlaysAtARecordingsLevel() throws {
        let song = try Self.compose(Self.andrey).result.project
        let bass = try #require(song.tracks.firstIndex { $0.studioSound == "cello-solo" })
        #expect(song.tracks[bass].levelMatched == true && song.tracks[bass].equalizer != AudibleArrangement.presence)
        var library = SampleLibrary()
        library.insertStudio(try #require(try PreparedStudioBank.make(id: "cello-solo", pcm: InstrumentFixtures.bank(pitches: [36, 48]))))
        #expect(VoiceLevel.voice(of: bass, in: song, library: library) == .recording("cello-solo") && song.voiceTrims(library)[bass] == -2)
        #expect(!AudibleArrangement.darkOnPhone.contains("cello-solo"))
    }
}
