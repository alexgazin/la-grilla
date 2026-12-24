import Foundation
import Testing
@testable import MusicDomain

/// 84 · The band (an independent check of the instruments and the tester's own words): a held layer nobody asked for, the style
/// he means behind a broad word, a heavy style without its distorted guitar, a double bass in ambient, "no synth" and "no bass"
/// that still played, "metal guitar" on an acoustic one, and every offline style at 120 BPM.
@Suite struct Build84BandTests {
    /// The app's new project: a recorded piano on the chords, no bass track.
    static func blank() throws -> Project {
        var project = try ProjectTemplates.make(name: "Blank", bpm: 120, root: 0, minor: false, bars: 4, template: .empty)
        SoundDefaults().apply(to: &project, genre: nil)
        return project
    }

    /// Every pack of the library, as on a phone that downloaded them all.
    static let packs = Set(InstrumentCatalog.all.compactMap { $0.full?.packID })

    /// A song for the words: the offline composer's plan (`offline`), or the same form with the instruments an answer left out
    /// (nil `picks`) or named.
    static func song(_ words: String, _ variation: Int = 0, offline: Bool = true, picks: BackingPlan.Instruments? = nil, packs: Bool = true,
                     form: BackingBrief.Form = .free, in project: Project? = nil) throws -> ClaudeBacking.Result {
        var brief = BackingBrief(style: words, mood: "", keepKeyAndTempo: false, form: form, variation: variation)
        if packs { brief.installedPacks = Self.packs }
        let base = try project ?? blank()
        var plan = RulesBackingComposer.plan(brief, project: base)
        if !offline { plan.instruments = picks }
        return try DrumPhrases.$current.withValue(try Build80SoundTests.phrases()) { try ClaudeBacking.candidate(plan, brief: brief, project: base) }
    }

    /// The tracks that play a note.
    static func heard(_ project: Project) -> [Track] {
        let playing = Set(Compiler.notes(project).map(\.track))
        return project.tracks.indices.filter(playing.contains).map { project.tracks[$0] }
    }

    /// The offline whole song for the words, and the track builder's draft.
    static func wholeSong(_ words: String, _ variation: Int = 0) throws -> Project {
        var brief = WholeSongBrief(text: words, language: .none)
        brief.variation = variation
        return try #require(try WholeSongPipeline.run(brief, mode: .rules, defaults: SoundDefaults()).draft).project
    }
    static func sketch(_ words: String) throws -> Project { try PreparedTrackDraft.arrangedProject(brief: TrackBrief().suggesting(words), name: "Sketch", sourcePrompt: words) }

    static func bed(_ project: Project) -> Track? { heard(project).first { Texture.isBed($0) && $0.studioSound != TanpuraDrone.sound } }

    /// The band of the words in variations 0…7, with every role filled as for a new song, without writing the song.
    static func lineups(_ words: String, picks: BackingPlan.Instruments? = nil) throws -> [StyleBand.Lineup] {
        let base = try blank(), profile = MusicStyleProfile.resolve(words: words)
        return (0..<8).map { StyleBand.lineup(words: words, plan: picks, project: base, lead: .newTrack, profile: profile, variation: UInt64($0), unnamedBand: true) }
    }

    // MARK: 18 · A held layer only where it belongs

    @Test(arguments: ["GoGo Penguin, no synth keys, no GM drums, no bright bells", "Portico Quartet, Ruins", "Parasol Peak, handpan, brass", "Hermanos Gutiérrez, две гитары",
                      "современный джаз", "минимализм", "jazz piano trio", "акустика", "handpan ambient", "desert western"])
    func noHeldLayerNobodyAskedFor(_ words: String) throws {
        // The preset the words choose asks for no layer, and none is added under a lead the answer names.
        let spec = TextureSpec.preset(words: words)
        #expect(MusicStyleProfile.resolve(words: words)?.textureSpec(spec, words: words).bed ?? spec.bed == .none || words.contains("handpan"), "\(words): \(spec.bed)")
        for offline in [true, false] {
            let result = try Self.song(words, offline: offline, picks: BackingPlan.Instruments(chords: "", bass: "", melody: "concert-flute", drums: ""))
            #expect(Self.bed(result.project) == nil, "\(words): \(result.project.tracks.map { $0.studioSound ?? "-" })")
        }
    }

    @Test(arguments: [("modern jazz with a soft background", "strings-ensemble"), ("современный джаз с тихим фоном", "strings-ensemble"), ("handpan with a string pad", "strings-ensemble"),
                      ("хэндпан, тихий фон", "strings-ensemble"), ("GoGo Penguin with a soft pad", nil), ("акустическая гитара с мягким пэдом", nil)] as [(String, String?)])
    func aBackgroundAskedForPlays(_ words: String, _ sound: String?) throws {
        let result = try Self.song(words)
        let bed = try #require(Self.bed(result.project), "\(words): \(result.project.tracks.map { $0.studioSound ?? "-" })")
        #expect(bed.studioSound == sound && (bed.synth != nil) == (sound == nil), "\(words): \(bed.studioSound ?? "a synth")")
        #expect(!result.repairs.contains(Texture.note(for: bed)), "asked for, so nothing to explain: \(result.repairs)")
    }

    /// Ballads, bossa nova and pop keep their quiet layer; the notes name it, and "no background" leaves it out.
    @Test func aLayerTheAppAddsIsNamedInTheNotes() throws {
        for words in ["bossa nova", "чиллаут"] {
            let result = try Self.song(words)
            let bed = try #require(Self.bed(result.project), "\(words): \(result.project.tracks.map { $0.studioSound ?? "-" })")
            #expect(result.repairs.contains(Texture.note(for: bed)), "\(words): \(result.repairs)")
        }
        for words in ["bossa nova, no background", "bossa nova without strings", "босса-нова без фона", "chillout, no pads"] {
            #expect(Self.bed(try Self.song(words).project) == nil, "\(words)")
        }
        let raga = try Self.song("Indian raga with tabla")
        let drone = try #require(raga.project.tracks.first { $0.studioSound == TanpuraDrone.sound })
        #expect(raga.repairs.contains(Texture.note(for: drone)), "\(raga.repairs)")
        #expect(try Self.song("Indian raga with tabla, no background").project.tracks.allSatisfy { $0.studioSound != TanpuraDrone.sound })
        // A whole song says so too.
        let draft = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "piano ballad", language: .none), mode: .rules, defaults: SoundDefaults()).draft)
        let bed = try #require(Self.bed(draft.project))
        #expect(draft.repairs.contains(Texture.note(for: bed)), "\(draft.repairs)")
    }

    @Test func theWordsForABackgroundAreRead() {
        for text in ["with a soft pad", "хэндпан с тихим фоном", "piano, soft background", "гитара и мягкий пэд", "фон из струнных", "фоновый слой под мелодией", "with strings in the background"] {
            #expect(BackgroundWish(text).asked, "\(text)")
        }
        // The song itself is the background, or the word belongs to something else.
        for text in ["спокойный фон под хэндпан", "background music for a story", "quiet background for a handpan", "фоновая музыка", "drum pads", "piano in the background", "backing track",
                     "тихая подложка", "background vocals"] {
            #expect(!BackgroundWish(text).asked && BackgroundWish(text).refused.isEmpty, "\(text)")
        }
        #expect(BackgroundWish("no strings, no synth") == BackgroundWish("без струнных, без синтезаторов") && BackgroundWish("no strings, no synth").refused == [.strings, .pad])
        #expect(BackgroundWish("без фона").refused.count == 3 && BackgroundWish("only piano and violin").refused.count == 3)
    }

    // MARK: 22 · The style he means, behind a broad word

    /// The tester's sentences about guitars, word for word, and the band each one means.
    static let guitarSentences: [(String, String)] = [
        ("Акустика и фингерстайл: чистый перебор, перкуссионная игра с ударами по корпусу/деке, разные микрофонные позиции.", "fingerstyle"),
        ("Альтернатива и nu/alt-metal: плотные, качёвые риффы и полиритмичный/низкостроенный грув (ориентиры: Falling in Reverse, Korn, Limp Bizkit) — без «синтетического» зуда.", "nu-metal"),
        ("Классический/тяжёлый рок и метал: нормальные кабинеты и динамика под квинт-аккорды и брейкдауны.", "hard-rock"),
    ]
    static let distorted: Set<String> = Set(["electric-overdrive"] + DistortedGuitar.Voice.allCases.flatMap { [$0.open, $0.palm] })
    static let acousticGuitars: Set<String> = ["steel-guitar", "nylon-guitar-v2"]

    @Test(arguments: guitarSentences) func hisSentencesAboutGuitarsPlayThoseGuitars(_ words: String, _ band: String) throws {
        #expect(StyleBand.band(for: words)?.id == band)
        for variation in 0..<8 {
            // The offline composer, and an answer that left the instruments out.
            for offline in variation < 3 ? [true, false] : [true] {
                let heard = Self.heard(try Self.song(words, variation, offline: offline).project)
                let sounds = heard.map { $0.studioSound ?? "a synth" }, kit = heard.first { $0.role == .drums }?.studioSound
                if band == "fingerstyle" {
                    #expect(!Self.acousticGuitars.isDisjoint(with: sounds) && kit == "kit-guitar-body", "\(variation): \(sounds)")
                } else {
                    #expect(!Self.distorted.isDisjoint(with: sounds) && Self.acousticGuitars.isDisjoint(with: sounds), "\(variation): \(sounds)")
                    #expect(kit == "kit-rock" || kit == "kit-studio", "\(variation): \(sounds)")
                }
                #expect(!sounds.contains("a synth"), "\(variation): \(sounds)")
            }
        }
    }

    @Test(arguments: [("metal like Korn", "nu-metal"), ("rock, Linkin Park", "nu-metal"), ("рок в духе Limp Bizkit", "nu-metal"), ("метал, ню-метал", "nu-metal"), ("rock like AC/DC", "hard-rock"),
                      ("рок в духе Scorpions", "hard-rock"), ("rock, Metallica", "metal"), ("rock like Nirvana", "grunge"), ("pop punk", "punk"), ("acoustic, fingerstyle", "fingerstyle"),
                      ("акустика, фингерстайл", "fingerstyle"), ("acoustic, Hermanos Gutierrez", "desert-western"), ("electronic, Massive Attack", "trip-hop"), ("electronic music like Carbon Based Lifeforms", "chillout"),
                      ("folk, bluegrass", "country"), ("jazz, bossa nova", "bossa"), ("pop, city pop", "city-pop"), ("synth pop", "synthwave"), ("funky house", "house"), ("Скорпионс, баллада", "rock-ballad")])
    func aBandAnArtistOrAKindBeatsTheBroadWord(_ words: String, _ band: String) {
        #expect(StyleBand.band(for: words)?.id == band)
    }

    @Test(arguments: ["alt metal", "alt-metal", "альт-метал", "альт метал", "альтметал", "nu/alt metal", "nu alt metal", "alternative metal", "альтернативный метал", "ню-метал", "нью-метал"])
    func altMetalIsReadInEverySpelling(_ words: String) {
        #expect(StyleBand.band(for: words)?.id == "nu-metal" && DistortedGuitar.voice(for: words) == .low)
        #expect(InstrumentRequest.instruments(in: words).isEmpty, "no viola («альт»): \(InstrumentRequest.instruments(in: words).map(\.id))")
    }

    /// One style, a style before a broad word, a band's name that is an ordinary word, a cover and a song about something read as before.
    @Test func whatNamesOneStyleReadsAsBefore() {
        for (words, band) in [("rock", "rock"), ("рок", "rock"), ("metal", "metal"), ("pop rock", "rock"), ("Trap: warm indie pop", "trap"), ("folk ballad", "folk"), ("ambient nirvana", "ambient"),
                              ("a jazz cover of Metallica", "jazz"), ("epic space battle", "cinematic"), ("cinematic", "cinematic"), ("no metal, soft rock", "rock"), ("a pop song about a metal bird", "pop"),
                              ("handpan with a soft beat", "acoustic"), ("a song about the sea", nil), ("surface tension", nil), ("metallic hats", nil)] as [(String, String?)] {
            #expect(StyleBand.band(for: words)?.id == band, "\(words)")
        }
        // The beat follows the band: lo-fi beats for "electronic, trip hop", the jazz ones for a bossa nova.
        #expect(RulesBackingComposer.genre(for: "electronic, trip hop") == .lofi && RulesBackingComposer.genre(for: "jazz, bossa nova") == .jazz && RulesBackingComposer.genre(for: "electronic, house") == .house)
    }

    @Test func hitsOnTheGuitarsBodyPlayTheBody() {
        for words in ["fingerstyle with body hits", "acoustic guitar, hits on the body", "percussive fingerstyle", "percussion on the guitar body", "гитара, удары по деке", "перкуссия по корпусу гитары", "фингерстайл с ударами по корпусу"] {
            #expect(RecordedKits.soundWish(in: words) == .kit("kit-guitar-body"), "\(words)")
        }
        for words in ["cajon, hits on the body", "fingerstyle without hits on the body", "folk guitar with hand percussion", "гитара и перкуссия", "body percussion"] {
            #expect(RecordedKits.soundWish(in: words) != .kit("kit-guitar-body"), "\(words)")
        }
    }

    // MARK: 21 · The distorted guitar in every variation

    @Test(arguments: ["nu-metal", "ню-метал", "Limp Bizkit", "metal", "метал", "Metallica", "hard rock", "хард-рок", "тяжёлый рок", "classic rock", "классический рок", "punk", "панк-рок", "grunge", "гранж"])
    func aHeavyStyleKeepsItsDistortedGuitar(_ words: String) throws {
        let lineups = try Self.lineups(words)
        #expect(lineups.allSatisfy { $0.instruments.chords == "electric-overdrive" }, "\(lineups.map { $0.instruments.chords ?? "-" })")
        // The other players take turns.
        #expect(Set(lineups.map(\.instruments.bass)).count == 3, "\(lineups.map { $0.instruments.bass ?? "-" })")
    }

    /// The other loud styles keep turning, and a refusal still counts.
    @Test func onlyTheHeavyStylesKeepOneGuitar() throws {
        for words in ["rock", "alternative rock", "indie rock", "surf rock"] {
            #expect(Set(try Self.lineups(words).map(\.instruments.chords)).count >= 3, "\(words)")
        }
        for words in ["hard rock, no distorted guitars", "метал без гитар"] {
            let chords = try Self.lineups(words).map(\.instruments.chords)
            #expect(chords.allSatisfy { $0 != nil && $0 != "electric-overdrive" }, "\(words): \(chords.map { $0 ?? "-" })")
        }
    }

    // MARK: 20 · A double bass only where it belongs

    static let doubleBasses: Set<String> = ["upright-pizz", "upright-arco", "contrabass"]
    static func bass(_ lineup: StyleBand.Lineup) -> String { lineup.instruments.bass ?? lineup.synths[.bass] ?? "-" }

    @Test(arguments: ["Carbon Based Lifeforms, ambient, soft beat", "Carbon Based Lifeforms, chillout", "ambient", "эмбиент", "dark ambient", "chillout", "чиллаут", "космический чиллаут с лёгким битом", "chill out lounge"])
    func anAmbientBandHasNoDoubleBass(_ words: String) throws {
        let basses = try Self.lineups(words).map(Self.bass)
        #expect(Self.doubleBasses.isDisjoint(with: basses) && !basses.contains("-") && Set(basses).count == 3, "\(basses)")
        // Asked for, it plays.
        #expect(try Self.lineups(words + ", upright bass").allSatisfy { $0.instruments.bass == "upright-pizz" })
    }

    /// «Без контрабаса» leaves out the plucked, the bowed and the section's double bass, the style's own and one an answer names all
    /// the same; another bass plays.
    @Test(arguments: ["jazz trio, no upright bass", "джазовое трио, без контрабаса", "ambient, no upright bass", "London jazz, no double bass", "лондонский джаз, без контрабаса", "folk, no contrabass",
                      "GoGo Penguin, no upright bass", "bossa nova without upright bass", "джаз, контрабас не нужен", "минимализм, без контрабаса", "acoustic jazz, no upright bass"])
    func noUprightBassRefusesTheBowedOneToo(_ words: String) throws {
        for pick in [nil, "upright-pizz", "upright-arco", "contrabass"] {
            let basses = try Self.lineups(words, picks: pick.map { BackingPlan.Instruments(chords: "", bass: $0, melody: "", drums: "") }).map(Self.bass)
            #expect(Self.doubleBasses.isDisjoint(with: basses) && !basses.contains("-"), "\(pick ?? "-"): \(basses)")
        }
        let heard = Self.heard(try Self.song(words, 2).project)
        #expect(heard.allSatisfy { !Self.doubleBasses.contains($0.studioSound ?? "") } && heard.contains { $0.role == .bass || SongEditParser.isBassName($0.name) }, "\(heard.map { $0.studioSound ?? "a synth" })")
    }

    /// The offline whole song and the track builder read the same words.
    @Test func theOtherWritersRefuseItToo() throws {
        for words in ["jazz trio, no upright bass", "джазовое трио, без контрабаса", "ambient, no upright bass"] {
            for project in [try Self.wholeSong(words), try Self.sketch(words)] {
                let sounds = Self.heard(project).map { $0.studioSound ?? "a synth" }
                #expect(Self.doubleBasses.isDisjoint(with: sounds), "\(words): \(sounds)")
            }
        }
    }

    @Test func aRefusalIsReadWhereverItStands() {
        for words in ["no upright bass", "no double bass", "without an upright bass", "без контрабаса", "контрабас не нужен", "не надо контрабаса", "никакого контрабаса"] {
            #expect(InstrumentRequest.refuses("upright-pizz", in: words) && InstrumentRequest.refuses("upright-arco", in: words) && InstrumentRequest.refuses("contrabass", in: words), "\(words)")
            #expect(!InstrumentRequest.refuses("bass-finger", in: words) && !InstrumentRequest.refusesBass(words), "\(words): another bass may play")
        }
        #expect(InstrumentRequest.refuses("bass-finger", in: "no electric bass") && !InstrumentRequest.refuses("upright-pizz", in: "no electric bass"))
        for words in ["no synth or bass", "no synth, bass or drums", "без синтезаторов и баса", "без барабанов, баса и синтезаторов"] { #expect(InstrumentRequest.refusesBass(words), "\(words)") }
        for words in ["no synth bass", "без синтезаторного баса", "no distorted or rattling bass"] { #expect(!InstrumentRequest.refusesBass(words) && InstrumentRequest.mentionsBass(words), "\(words)") }
        for words in ["not only an upright bass", "«не только контрабас»", "don't forget the upright bass"] { #expect(!InstrumentRequest.refuses("upright-pizz", in: words), "\(words)") }
    }

    // MARK: 19 · "No synths"

    /// Whether a track plays a built-in synth.
    static func isSynth(_ track: Track) -> Bool { track.synth != nil && track.studioSound == nil }

    @Test(arguments: ["Carbon Based Lifeforms, chillout, no synth keys, no GM drums, no bright bells", "trip hop, no synth", "ambient, no synths", "эмбиент, без синтезаторов", "чиллаут, без синтов", "techno, no synthesizers",
                      "synthwave, no synths", "хаус, без синтезаторов", "trap, no synth", "r&b without synthesizers", "drum and bass, no synths", "electro, no electronics", "не надо синтезаторов, эмбиент"])
    func aBandWithoutSynthsPlaysRecordedInstruments(_ words: String) throws {
        let lineups = try Self.lineups(words)
        #expect(lineups.allSatisfy { $0.synths.isEmpty && $0.instruments.chords != nil && $0.instruments.bass != nil }, "\(lineups.map(\.synths))")
    }

    @Test(arguments: [("Carbon Based Lifeforms, chillout, no synth keys, no GM drums, no bright bells", [1, 3, 5]), ("эмбиент, без синтезаторов", [1, 2, 5]), ("techno, no synths", [0, 1]), ("поп без синтов", [2])] as [(String, [Int])])
    func aSongWithoutSynthsHasNone(_ words: String, _ variations: [Int]) throws {
        for variation in variations {
            for offline in [true, false] {
                for packs in variation == variations[0] ? [true, false] : [true] {
                    let result = try Self.song(words, variation, offline: offline, packs: packs)
                    #expect(!result.project.tracks.contains(where: Self.isSynth), "\(variation): \(result.project.tracks.map { $0.studioSound ?? "a synth" })")
                }
            }
        }
    }

    /// The offline whole song and the track builder read the same words.
    @Test func theOtherWritersPlayNoSynthsEither() throws {
        #expect(!Self.heard(try Self.wholeSong("techno, no synths")).contains(where: Self.isSynth))
        for words in ["эмбиент, без синтезаторов", "house, no synth"] {
            for project in [try Self.wholeSong(words), try Self.sketch(words)] {
                let sounds = Self.heard(project).map { $0.studioSound ?? "a synth" }
                #expect(!Self.heard(project).contains(where: Self.isSynth), "\(words): \(sounds)")
            }
        }
    }

    /// "No synth bass" and "no synth lead" are about that part; "no synth drums" about the kit.
    @Test func aRefusedPartOfTheSynthsLeavesTheOthers() throws {
        let bass = try Self.lineups("house, no synth bass") + Self.lineups("синтвейв, без синтезаторного баса")
        #expect(bass.allSatisfy { $0.synths[.bass] == nil && $0.instruments.bass != nil } && bass.contains { !$0.synths.isEmpty })
        // In every variation, also where the chords turn to a Rhodes or a piano.
        for words in ["synthwave", "synthwave, no synth drums", "synth pop", "синтвейв", "techno", "trance", "synthwave with a piano"] {
            #expect(try Self.lineups(words).allSatisfy { !$0.synths.isEmpty }, "\(words) keeps its synths")
        }
        #expect(InstrumentRequest.synthRefusal("no synth lead") == .lead && InstrumentRequest.synthRefusal("no synth bass") == .bass && InstrumentRequest.synthRefusal("no synth or electronic drums").isEmpty)
        for words in ["no synth or bass", "no synth, bass or drums", "без синтезаторов и баса", "без барабанов, баса и синтезаторов"] { #expect(InstrumentRequest.synthRefusal(words) == .all, "\(words)") }
        #expect(InstrumentRequest.synthRefusal("no guitars and synths") == .all && InstrumentRequest.synthRefusal("синтезаторы не нужны") == .all && InstrumentRequest.synthRefusal("no synthwave").isEmpty)
    }

    /// A synth the musician chose for a track stays his; the words are about the band the app chooses.
    @Test func aSynthTheMusicianChoseStays() throws {
        var project = try Self.blank()
        try project.addMelody()
        let mine = try #require(project.tracks.indices.last)
        project.tracks[mine].studioSound = nil
        project.tracks[mine].synth = try #require(SynthPatch.presets.first { $0.name == "Pluck" }?.patch)
        project.tracks[mine].locked = true
        let id = project.tracks[mine].id
        let result = try Self.song("ambient, no synths", 1, in: project)
        #expect(result.project.tracks.first { $0.id == id }?.synth != nil)
    }

    // MARK: 11 · "No bass"

    /// The tracks that play a bass line: the bass track, a double bass, a melody track named for the bass.
    static func basses(_ project: Project) -> [Track] {
        heard(project).filter { track in
            track.role == .bass || InstrumentCatalog.entry(track.studioSound)?.family == .bass || doubleBasses.contains(track.studioSound ?? "") || (track.role == .melody && SongEditParser.isBassName(track.name))
        }
    }

    @Test(arguments: ["jazz trio, no bass", "piano ballad, without bass", "фортепианная баллада без баса", "handpan, no bass, no drums", "только хэндпан", "just piano", "рок без баса", "лоу-фай, без барабанов и баса"])
    func noBassLeavesTheBassOut(_ words: String) throws {
        // The app's new project, and the demo song with a bass track of its own; the offline composer, an answer that names a bass and
        // writes it a riff all the same.
        for base in [try Self.blank(), Project.demo()] {
            for offline in [true, false] {
                let result = try Self.song(words, offline ? 1 : 0, offline: offline, picks: BackingPlan.Instruments(chords: "", bass: "bass-finger", melody: "", drums: ""), in: base)
                #expect(Self.basses(result.project).isEmpty, "\(result.project.tracks.map { "\($0.role.rawValue) \($0.studioSound ?? "-")" })")
                #expect(!result.project.tracks.contains { $0.role == .bass }, "the plain bass track of the song before leaves with it")
                #expect(result.project.tracks[0].role == .harmony && !Compiler.notes(result.project).isEmpty)
            }
        }
    }

    /// The offline whole song and the track builder read the same words.
    @Test func theOtherWritersLeaveItOutToo() throws {
        for words in ["jazz trio, no bass", "house, no bass", "фортепианная баллада без баса", "только хэндпан"] {
            for project in [try Self.wholeSong(words), try Self.sketch(words)] {
                let playing = Self.heard(project).map(\.name)
                #expect(Self.basses(project).isEmpty && !playing.isEmpty, "\(words): \(playing)")
            }
        }
        let handpan = Self.heard(try Self.sketch("только хэндпан")).map { $0.studioSound ?? "a synth" }
        #expect(Set(handpan) == ["hang"], "\(handpan)")
        for project in [try Self.wholeSong("jazz trio"), try Self.sketch("jazz trio")] { #expect(!Self.basses(project).isEmpty) }
    }

    @Test func aBassRiffInTheAnswerIsLeftOutToo() throws {
        var brief = BackingBrief(style: "funk, no bass", mood: "", keepKeyAndTempo: false, form: .free)
        brief.installedPacks = Self.packs
        var plan = RulesBackingComposer.plan(brief, project: .demo())
        plan.instruments = nil
        let parts = plan.sections.map(\.name)
        plan.hook = HookPlan(track: "bass", bars: 1, notes: "C2:0:0.5 C2:0.75:0.25 G2:1.5:0.5 C3:2:0.5", parts: parts)
        plan.lines = [HookPlan(track: "bass", bars: 1, notes: "C2:0:1 G2:2:1", parts: parts)]
        #expect(Self.basses(try ClaudeBacking.candidate(plan, brief: brief, project: .demo()).project).isEmpty)
        // The same answer for "funk" plays it.
        brief = BackingBrief(style: "funk", mood: "", keepKeyAndTempo: false, form: .free)
        #expect(!Self.basses(try ClaudeBacking.candidate(plan, brief: brief, project: .demo()).project).isEmpty)
    }

    /// What the musician made stays: a locked bass plays on (the notes say why), a bass whose sound he chose stays in the song and
    /// rests, a bass line he wrote plays in the song he keeps.
    @Test func hisOwnBassStays() throws {
        var locked = Project.demo()
        locked.tracks[2].locked = true
        let kept = try Self.song("jazz trio, no bass", in: locked)
        #expect(kept.project.tracks.contains { $0.id == locked.tracks[2].id } && !Self.basses(kept.project).isEmpty)
        #expect(kept.repairs.contains(NSLocalizedString("The bass track is locked, so the bass keeps playing.", comment: "AI repair")), "\(kept.repairs)")

        var chosen = Project.demo()
        try chosen.setInstrument("bass-vintage", track: 2)
        let resting = try Self.song("jazz trio, no bass", in: chosen)
        #expect(resting.project.tracks.first { $0.id == chosen.tracks[2].id }?.studioSound == "bass-vintage" && Self.basses(resting.project).isEmpty, "\(resting.project.tracks.map { $0.studioSound ?? "-" })")
        // The musician gives a part a bass again, and it plays.
        var again = resting.project
        try BackingEditor.update([again.sections[1].id], in: &again) { $0.bass = .walking }
        #expect(Self.basses(again).count == 1)

        var written = Project.demo()
        try written.addMelody()
        let line = try #require(written.tracks.indices.last)
        written.tracks[line].name = "Bass line"
        let pattern = try #require(written.patterns.firstIndex { $0.id == written.tracks[line].clips.first?.patternID })
        written.patterns[pattern].notes = [NoteEvent(tick: 0, duration: 960, pitch: 36), NoteEvent(tick: 1920, duration: 960, pitch: 43)]
        let song = try Self.song("jazz, no bass", form: .keep, in: written)
        #expect(Self.basses(song.project).map(\.id) == [written.tracks[line].id])
    }

    /// «Без перегруженного баса», "no muddy bass" and "no distortion on the bass" are about a sound: a clean bass plays, and the guitars keep
    /// their distortion. A solo, a drum and one kind of bass are not the bass either.
    @Test func aRefusedKindOfBassLeavesAnotherOne() throws {
        for words in ["рок, без перегруженного баса", "рок без перегруженной бас-гитары", "рок, без перегруза на басу", "рок без громких басов", "rock, no muddy bass", "rock, no distortion on the bass",
                      "rock, no overdriven bass"] {
            #expect(!InstrumentRequest.refusesBass(words) && InstrumentRequest.refusesHarshBass(words), "\(words)")
            #expect(Set(try Self.lineups(words).map(Self.bass)) == ["bass-finger", "bass-flatwound"], "\(words)")
            #expect(!InstrumentRequest.refuses("electric-overdrive", in: words), "\(words)")
        }
        for words in ["rock, no bass solo", "рок без басового соло", "рок без соло на басу", "house, no bass drum", "jazz trio, no bass guitar", "rock with an upright bass, no bass guitar"] {
            #expect(!InstrumentRequest.refusesBass(words), "\(words)")
        }
        for words in ["rock, no bass guitar", "рок, без всякого баса", "рок без басов", "рок без соло, баса и барабанов", "rock without a bass line", "рок, без басовой линии"] { #expect(InstrumentRequest.refusesBass(words), "\(words)") }
        // Another double bass, or the style's own, plays; an ambient song gets none.
        for words in ["jazz trio, no bass guitar", "rock, no electric bass"] { #expect(Self.doubleBasses.isSuperset(of: try Self.lineups(words).map(Self.bass)), "\(words)") }
        #expect(Self.doubleBasses.isDisjoint(with: try Self.lineups("ambient, no distorted bass").map(Self.bass)))
    }

    @Test func theBassPlaysWhereItIsNotRefused() throws {
        for words in ["jazz trio", "rock, no distorted bass", "рок, без перегруженного баса", "рок, без синтезаторного баса", "no drums, bass and piano", "only piano and bass"] {
            #expect(!Self.basses(try Self.song(words, in: .demo()).project).isEmpty, "\(words)")
        }
    }

    // MARK: 4 · A metal guitar

    @Test(arguments: ["heavy metal, high gain guitars", "metal guitar", "тяжёлый метал, гитары с хай-гейном", "hard rock guitars", "хард-рок с гитарами", "тяжёлый рок, гитары", "metal with guitars", "punk guitars", "панк с гитарами",
                      "nu metal guitar riffs", "ню-метал, гитарные риффы", "classic rock guitars", "классический рок с гитарами", "grunge guitar", "song with overdriven guitars", "рок, гитара с дисторшном",
                      "рок-гитара", "метал-гитары", "metal, electric guitars", "метал с электрогитарой", "hard rock with an electric guitar"])
    func aGuitarInAHeavyStyleIsTheDistortedOne(_ words: String) throws {
        #expect(try Self.lineups(words).allSatisfy { $0.instruments.chords == "electric-overdrive" })
        // The offline composer writes the same guitar into its plan, and the song plays it to a rock beat.
        let plan = RulesBackingComposer.plan(BackingBrief(style: words, mood: "", keepKeyAndTempo: false, form: .free), project: try Self.blank())
        #expect(plan.instruments?.chords == "electric-overdrive", "\(plan.instruments?.chords ?? "-")")
        #expect(RulesBackingComposer.genre(for: words) ?? StyleBand.fallbackGenre(for: words) == .rock)
    }

    @Test func metalSongsPlayPowerChordsOnIt() throws {
        for words in ["metal guitar", "тяжёлый метал, гитары с хай-гейном"] {
            for variation in [0, 3] {
                let sounds = Self.heard(try Self.song(words, variation).project).map { $0.studioSound ?? "a synth" }
                #expect(!Self.distorted.isDisjoint(with: sounds) && Self.acousticGuitars.isDisjoint(with: sounds), "\(words) \(variation): \(sounds)")
            }
        }
        #expect(DistortedGuitar.voice(for: "heavy metal, high gain guitars") == .highgain && DistortedGuitar.voice(for: "рок, гитары с хай-гейном") == .highgain)
    }

    /// An acoustic or a clean guitar asked for by name, and a guitar where no heavy style is named, stay as they were.
    @Test(arguments: [("acoustic guitar song", "steel-guitar"), ("folk with guitar", "steel-guitar"), ("акустическая гитара", "steel-guitar"), ("classical guitar", "nylon-guitar-v2"), ("flamenco guitar", "nylon-guitar-v2"), ("босса-нова с гитарой", "nylon-guitar-v2"), ("классическая гитара", "nylon-guitar-v2"),
                      ("metal ballad with an acoustic guitar", "steel-guitar"), ("классический рок с акустической гитарой", "steel-guitar"), ("guitar", "steel-guitar"),
                      ("metal with a clean electric guitar", "electric-clean"), ("хард-рок с чистой гитарой", "electric-clean"), ("electric guitar", "electric-clean"), ("indie rock with electric guitars", "electric-clean")])
    func anotherGuitarAskedForByNameStays(_ words: String, _ guitar: String) throws {
        let chords = try Self.lineups(words).map { $0.instruments.chords ?? "-" }
        #expect(Set(chords) == [guitar], "\(chords)")
    }

    // MARK: The usual tempo of a style

    static func tempos(_ words: String, keep: Bool = false, variations: Range<Int> = 0..<8) throws -> [Int] {
        let base = try blank()
        return variations.map { RulesBackingComposer.plan(BackingBrief(style: words, mood: "", keepKeyAndTempo: keep, form: .free, variation: $0), project: base).tempo }
    }

    /// Every style without a profile of its own played at the project's 120 BPM.
    @Test(arguments: [("lo-fi", 68...92), ("лоу-фай", 68...92), ("reggaeton", 86...100), ("реггетон", 86...100), ("techno", 124...140), ("техно", 124...140), ("house", 118...130), ("хаус", 118...130), ("trap", 128...152), ("трэп", 128...152),
                      ("drum and bass", 165...180), ("драм-н-бейс", 165...180), ("blues", 60...110), ("блюз", 60...110), ("bossa nova", 100...150), ("босса-нова", 100...150), ("flamenco", 80...140), ("фламенко", 80...140),
                      ("ambient", 50...90), ("эмбиент", 50...90), ("chillout", 70...105), ("reggae", 65...90), ("punk", 150...200), ("nu metal", 80...115), ("jazz", 90...180), ("ballad", 55...80), ("баллада", 55...80), ("disco", 112...128),
                      ("trip hop", 70...100), ("ska", 120...180), ("dub", 60...90), ("trance", 128...142), ("dubstep", 136...144), ("дабстеп", 136...144), ("фонк", 110...160)] as [(String, ClosedRange<Int>)])
    func aStyleNamedInTheWordsPlaysInItsUsualTempo(_ words: String, _ usual: ClosedRange<Int>) throws {
        let tempos = try Self.tempos(words)
        #expect(tempos.allSatisfy(usual.contains), "\(tempos)")
        #expect(Set(tempos).count >= 3, "a little apart from one variation to the next: \(tempos)")
        // Near each other: the same style, not another one.
        #expect((tempos.max() ?? 0) - (tempos.min() ?? 0) <= 16, "\(tempos)")
    }

    @Test func theTempoAPersonWritesWins() throws {
        for (words, tempo) in [("lo-fi 77 bpm", 77), ("techno, 150 BPM", 150), ("драм-н-бейс 160 бпм", 160), ("блюз, темп 101", 101), ("slow ambient at 99 bpm", 99)] {
            #expect(try Self.tempos(words) == Array(repeating: tempo, count: 8), "\(words)")
        }
        // Songs in a row keep it too.
        var brief = BackingBrief(style: "lo-fi 77 bpm", mood: "", keepKeyAndTempo: false, form: .free, variation: 1)
        brief.recent = [GenerationFingerprint(project: try Self.song("lo-fi 77 bpm").project)]
        #expect(RulesBackingComposer.plan(brief, project: try Self.blank()).tempo == 77)
    }

    @Test func theSongsOwnTempoStaysWhereItIsAsked() throws {
        #expect(try Self.tempos("techno", keep: true) == Array(repeating: 120, count: 8))
        var project = Project.demo()
        project.bpm = 97
        for form in [BackingBrief.Form.keep, .append] {
            #expect(RulesBackingComposer.plan(BackingBrief(style: "drum and bass", mood: "", keepKeyAndTempo: false, form: form), project: project).tempo == 97, "\(form)")
        }
        // A request that names no style keeps the project's too (or stays near it).
        #expect(try Self.tempos("a song about the sea").allSatisfy { (108...132).contains($0) })
    }

    /// An offline whole song whose style borrows another genre's beat plays in its own usual tempo; the others stay near their beat's.
    @Test func aWholeSongPlaysInTheUsualTempoToo() throws {
        for (words, usual) in [("ambient", 50...90), ("фортепианная баллада", 55...80), ("jazz trio", 90...180), ("house", 118...130), ("lo-fi 77 bpm", 77...77), ("эмбиент, 99 bpm", 99...99)] {
            let tempo = try Self.wholeSong(words).bpm
            #expect(usual.contains(Int(tempo.rounded())), "\(words): \(tempo)")
        }
        // Every variation is a few BPM away.
        for words in ["house", "ambient", "jazz trio"] {
            let usual = try #require(StyleTempo.range(words))
            let tempos = (0..<8).map { WholeSongPrompt.rulesPlan(WholeSongBrief(text: words, language: .none, variation: $0), fixture: false).tempo }
            #expect(Set(tempos).count >= 3 && tempos.allSatisfy(usual.contains), "\(words): \(tempos)")
        }
    }

    @Test func slowAndFastMoveTheTempo() throws {
        for style in ["techno", "blues", "lo-fi", "rock"] {
            let usual = try #require(StyleTempo.range(style)), slow = try #require(StyleTempo.range("slow " + style)), fast = try #require(StyleTempo.range("fast " + style))
            #expect(slow.upperBound < fast.lowerBound && slow.lowerBound < usual.lowerBound && fast.upperBound > usual.upperBound, "\(style): \(slow), \(usual), \(fast)")
        }
        #expect(StyleTempo.range("медленный блюз") == StyleTempo.range("slow blues") && StyleTempo.range("не слишком быстрый блюз") == StyleTempo.range("блюз"))
        #expect(StyleTempo.range("a song about the sea") == nil)
    }

    /// Another tempo than the last song's, still inside the range.
    @Test func songsInARowDoNotShareATempo() throws {
        let range = try #require(StyleTempo.range("house"))
        for last in range {
            let tempo = StyleTempo.pick(range, seed: 7, variation: 0, after: last)
            #expect(range.contains(tempo) && tempo != last)
        }
        // Every band of the table and every genre has a range.
        let ids = StyleBand.styles.map(\.band.id) + BeatPreset.Genre.allCases.map { StyleBand.band(for: $0).id }
        #expect(ids.allSatisfy { StyleTempo.bands[$0] != nil }, "\(ids.filter { StyleTempo.bands[$0] == nil })")
    }

    // MARK: What a refusal covers

    /// "No acoustic guitar" keeps the distorted one of a metal song, "no distorted guitar" the clean one; "no guitar solo" is about the
    /// solo; "no keys" leaves out pianos, organs and electric pianos.
    @Test func aRefusalLeavesOutWhatItNames() throws {
        for words in ["metal, no acoustic guitars", "метал, без акустических гитар", "metal, no guitar solos", "метал без гитарных соло"] {
            #expect(try Self.lineups(words).allSatisfy { $0.instruments.chords == "electric-overdrive" }, "\(words)")
        }
        let clean = try Self.lineups("hard rock, no distorted guitars").map(\.instruments.chords)
        #expect(clean.contains("electric-clean") && !clean.contains("electric-overdrive"), "\(clean.map { $0 ?? "-" })")
        let folk = try Self.lineups("folk without guitars") + Self.lineups("фолк без гитар")
        #expect(folk.allSatisfy { InstrumentCatalog.entry($0.instruments.chords)?.family != .guitar }, "\(folk.map { $0.instruments.chords ?? "-" })")
        for words in ["jazz, no keys", "рок, без клавиш", "chillout, no keyboards"] {
            for lineup in try Self.lineups(words) {
                #expect(lineup.instruments.chords.map { InstrumentCatalog.entry($0)?.family != .keys } ?? false, "\(words): \(lineup.instruments.chords ?? "-")")
            }
        }
    }

    /// "No pads", "no synth pads": no pad on the chords, nothing held under the song, no strings in the pad's place either.
    @Test func noPadsLeavesNothingHeld() throws {
        let pads = try Self.lineups("synthwave, no synth pads") + Self.lineups("dream pop, no pads") + Self.lineups("синтвейв, без пэдов")
        #expect(pads.allSatisfy { !$0.synths.values.contains("Warm pad") } && pads.contains { !$0.synths.isEmpty })
        for words in ["dream pop, no pads", "k-pop, no synth pads", "эмбиент, без пэдов"] { #expect(Self.bed(try Self.song(words).project) == nil, "\(words)") }
        #expect(BackgroundWish("ballad with strings, no synth pads").named == .strings && !BackgroundWish("ballad with strings, no synth pads").refused.contains(.strings))
    }

    /// The band of a style that loses its synths still turns; one that loses its guitars gets a piano first, not an electric one.
    @Test(arguments: ["synthwave, no synths", "trap, no synth", "drum and bass, no synths", "техно, без синтезаторов", "Carbon Based Lifeforms, chillout, no synth keys"])
    func aBandThatLosesItsSynthsStillTurns(_ words: String) throws {
        let chords = try Self.lineups(words).map { $0.instruments.chords ?? "-" }
        #expect(Set(chords).count >= 3 && !chords.contains("-"), "\(chords)")
        #expect(try Self.lineups("flamenco, no guitar").first?.instruments.chords == "piano-v2")
    }

    /// "No electronic drums" plays a recorded kit also in a style that lives on a drum machine; "no synth or electronic drums" is about both kinds.
    @Test func aRefusedDrumMachineGivesWayToARealKit() throws {
        for words in ["house, no electronic drums", "house, no synth or electronic drums", "synthwave, no GM or synthetic drums", "lo-fi, no synth drums"] {
            #expect(InstrumentRequest.refusesSyntheticDrums(words) && InstrumentRequest.synthRefusal(words).isEmpty, "\(words)")
            // The track builder knows house and lo-fi, not synthwave.
            let sketches = words.hasPrefix("synthwave") ? [] : [try Self.sketch(words)]
            for project in [try Self.song(words).project, try Self.song(words, 1).project, try Self.wholeSong(words)] + sketches {
                let kits = Self.heard(project).filter { $0.role == .drums }.map { $0.studioSound ?? "machine" }
                #expect(!kits.isEmpty && kits.allSatisfy { $0.hasPrefix("kit-") && $0 != "kit-lofi" }, "\(words): \(kits)")
            }
        }
        #expect(InstrumentRequest.refusesSyntheticDrums("трэп без синтетических или электронных барабанов"))
        // A machine asked for by name stays.
        for project in [try Self.song("trap, 808 drums, no GM drums").project, try Self.sketch("house, 909 drums, no GM drums")] {
            #expect(Self.heard(project).filter { $0.role == .drums }.allSatisfy { !($0.studioSound ?? "").hasPrefix("kit-") }, "\(project.tracks.map { $0.studioSound ?? "-" })")
        }
        // "Real drums instead of a drum machine" names none, so a jazz song plays its own kit.
        #expect(RecordedKits.soundWish(in: "house, real drums instead of a drum machine") == nil && RecordedKits.soundWish(in: "trap, an 808 instead of a 909") == .machine(.classic808))
        for words in ["jazz, real drums instead of a drum machine", "джаз, живая игра вместо драм-машины"] { #expect(RecordedKits.backingWish(plan: nil, words: words) != nil, "\(words)") }
        #expect(!InstrumentRequest.refusesSyntheticDrums("no bass, electronic drums") && !InstrumentRequest.refusesSyntheticDrums("live or electronic drums"))
    }

    /// A part's own chord instrument in an answer is refused like the song's.
    @Test func aPartsOwnInstrumentIsRefusedToo() throws {
        for (words, asked) in [("folk, no piano", "piano-v2"), ("фолк без гитар", "nylon-guitar-v2"), ("chillout, no keys", "rhodes")] {
            for refused in [true, false] {
                let brief = BackingBrief(style: refused ? words : "folk", mood: "", keepKeyAndTempo: false, form: .free)
                var plan = RulesBackingComposer.plan(brief, project: try Self.blank())
                plan.instruments = nil
                plan.sections[1].instrument = asked
                let result = try ClaudeBacking.candidate(plan, brief: brief, project: try Self.blank())
                #expect(result.project.tracks.contains { $0.studioSound == asked } == !refused, "\(words): \(result.project.tracks.map { $0.studioSound ?? "-" })")
            }
        }
    }

    // MARK: Names that named no style

    /// "Rap", "swing", «грандж», "psytrance" named no style, so any band played at the project's tempo, and "garage rock" was UK garage. A name that is a
    /// detail of another style ("house with swing") stays one.
    @Test(arguments: [("rap", "boomBap"), ("рэп", "boomBap"), ("old school rap", "boomBap"), ("хипхоп", "boomBap"), ("rap, trap beat", "trap"), ("rap rock", "nu-metal"), ("rap metal", "nu-metal"),
                      ("emo rap", "boomBap"), ("trap", "trap"), ("a rapid arpeggio, techno", "techno"), ("swing", "big-band"), ("свинг", "big-band"), ("modern jazz with a swing feel", "jazz"),
                      ("house with swing", "house"), ("грандж", "grunge"), ("garage rock", "grunge"), ("гаражный рок", "grunge"), ("UK garage", "garage"), ("psytrance", "edm"), ("псай-транс", "edm"),
                      ("бачата", "bachata"), ("колыбельная", "ballad"), ("vaporwave", "synthwave")])
    func moreStylesAreKnownByName(_ words: String, _ band: String) throws {
        #expect(StyleBand.band(for: words)?.id == band)
        let tempo = try #require(StyleTempo.choice(words, variation: 0)?.tempo)
        #expect(try #require(StyleTempo.range(words)).contains(tempo))
    }
}
