import Foundation
import Testing
@testable import MusicDomain

/// 84 · What a request names is heard, what it leaves out is not, and nothing goes missing without a word. An independent check composed about
/// 4,700 songs from 553 requests; its cases are here, for the offline composer and for answers with an ordinary beat and band.
@Suite struct Build84WhatPlaysTests {
    typealias Hands = Build84HandDrumsTests

    static func answer(_ rhythm: String, chords: String = "", bass: String = "", melody: String = "", drums: String = "") -> BackingPlan {
        var plan = Hands.answer(rhythm)
        plan.instruments = .init(chords: chords, bass: bass, melody: melody, drums: drums)
        return plan
    }
    static let ordinary = answer("pop-four", chords: "piano-v2", bass: "bass-finger", drums: "kit-rock")

    /// The songs of the words from each of `plans` (nil: the offline composer), on a phone without packs and on one with all of them by turns.
    static func songs(_ words: String, _ plans: [BackingPlan?] = [nil, answer("pop-four"), ordinary], variations: Range<Int> = 0..<4) throws -> [ClaudeBacking.Result] {
        try variations.flatMap { variation in
            try plans.enumerated().map { place, plan in
                let song = try Hands.song(words, variation: variation, packs: (variation + place) % 2 == 1 ? Hands.allPacks : [], plan: plan)
                try song.project.validate()
                return song
            }
        }
    }
    static func hits(_ project: Project) -> Int { Hands.bars(project).values.reduce(0) { $0 + $1.count } }
    static func pads(_ project: Project) -> Set<Int> { Set(Hands.bars(project).values.flatMap { $0 }.map(\.pad)) }
    static func sticks(_ project: Project) -> Bool { Hands.kit(project).map { RecordedKits.isPlayedWithSticks(.kit($0)) } ?? true }
    static func beats(_ project: Project) -> Set<String> { Set(project.sections.compactMap { $0.backing?.rhythm }).subtracting(["none", ""]) }
    static func sound(_ project: Project, _ role: TrackRole) -> String? { project.tracks.first { $0.role == role }?.studioSound }
    /// The instruments one hears, with their notes.
    static func heard(_ project: Project) -> [(sound: String, notes: [CompiledNote])] {
        let notes = Dictionary(grouping: Compiler.notes(project), by: \.track)
        return project.tracks.indices.compactMap { index in
            guard !project.tracks[index].mute, project.tracks[index].role != .drums, let own = notes[index], !own.isEmpty else { return nil }
            return (project.tracks[index].studioSound ?? "synth", own)
        }
    }
    static func describe(_ project: Project) -> String {
        "\(Hands.kit(project) ?? "machine") \(hits(project)) \(beats(project).sorted()) | " + heard(project).map { "\($0.sound) \($0.notes.count)" }.joined(separator: ", ")
    }

    // MARK: 2 · A style keeps its beat and its band under an eastern instrument

    /// "Trip hop with a kanun" got Latin cycles on hand drums; metal under an oud lost its distorted guitar.
    @Test(arguments: [("kanun, trip hop", "trip hop"), ("регги с удом", "регги"), ("метал с удом", "метал"), ("punk with a zurna", "punk"), ("уд и электроника", "электроника"), ("EDM drop with a kanun", "EDM drop")])
    func anEasternInstrumentIsNoStyle(_ words: String, _ style: String) throws {
        for variation in 0..<4 {
            let song = try Hands.song(words, variation: variation).project, plain = try Hands.song(style, variation: variation).project
            func genres(_ project: Project) -> Set<BeatPreset.Genre> { Set(Self.beats(project).compactMap { BeatPreset.preset($0)?.genre }) }
            #expect(genres(song) == genres(plain) && Self.sticks(song) == Self.sticks(plain), "\(words) \(variation): \(Self.describe(song)), not \(Self.describe(plain))")
        }
    }

    @Test func metalKeepsItsGuitarsUnderAnOud() throws {
        for words in ["метал с удом", "heavy metal, oud", "punk with a zurna"] {
            for song in try Self.songs(words, [nil, Self.answer("pop-four")]) {
                let heard = Self.heard(song.project).map(\.sound)
                #expect(heard.contains { $0.hasPrefix("electric-") } && heard.contains(words.contains("zurna") ? "oboe" : "nylon-guitar-v2"), "\(words): \(Self.describe(song.project))")
            }
        }
    }

    /// Daft Punk is no punk band: neither its distorted guitars nor its drummer.
    @Test func daftPunkIsNoPunk() throws {
        for words in ["Daft Punk, handpan", "Дафт Панк, хэндпан"] {
            for song in try Self.songs(words, [nil, Self.answer("pop-four")], variations: 0..<2) {
                let heard = Self.heard(song.project).map(\.sound)
                #expect(heard.contains("hang") && !heard.contains { $0.hasPrefix("electric-") } && !Self.beats(song.project).contains { $0.contains("rock") }, "\(words): \(Self.describe(song.project))")
            }
            #expect(DrumPhrases.styles(words: words, genre: .funk) == DrumPhrases.styles(words: "disco, handpan", genre: .funk), "\(words)")
        }
    }

    // MARK: 5, 10, 15, 16 · The drums the words want, and never the ones they leave out

    /// A refused kit takes away only that: the hand drum of the same words plays.
    @Test(arguments: ["handpan and tombak, no drum kit", "darbuka groove, no kick drum", "tombak, no snare", "дарбука и хэндпан, без ударной установки", "томбак и струнные, без барабанной установки", "tabla and flute, no drum kit"])
    func aRefusedKitLeavesTheHandDrum(_ words: String) throws {
        for song in try Self.songs(words, variations: 0..<2) {
            #expect(!Self.sticks(song.project) && Self.hits(song.project) > 100, "\(words): \(Self.describe(song.project))")
        }
    }

    /// "Handpan and a drum kit": a drummer, not the hands that play under a handpan by themselves.
    @Test(arguments: ["handpan and a drum kit", "handpan with drums", "хэндпан и ударная установка", "handpan, kick drum and snare"])
    func aDrumKitBesideAHandpanIsADrumKit(_ words: String) throws {
        // "Drums" alone may be a cajón the answer picks by name.
        for song in try Self.songs(words, [nil, Self.answer("none"), Self.answer("pop-four")] + (words == "handpan with drums" ? [] : [Self.answer("pop-four", drums: "kit-cajon")])) {
            #expect(Self.sticks(song.project) && Self.pads(song.project).isSuperset(of: [0]) && Self.heard(song.project).contains { $0.sound == "hang" }, "\(words): \(Self.describe(song.project))")
        }
        // "A soft beat" keeps the hands.
        for song in try Self.songs("acoustic handpan with a soft beat", [nil]) { #expect(!Self.sticks(song.project), "\(Self.describe(song.project))") }
    }

    /// So it is where the style is played by hand: Arabic music, flamenco and a raga kept their own hands and lost the kit.
    @Test(arguments: ["world music, drum kit", "flamenco with a drum kit", "арабская музыка с ударной установкой", "Indian music with a drum kit", "latin song with a drum kit", "drums and a tombak, piano"])
    func aDrumKitInAStylePlayedByHand(_ words: String) throws {
        for song in try Self.songs(words, variations: 0..<2) {
            #expect(Self.sticks(song.project) && Self.hits(song.project) > 100 && !Self.beats(song.project).contains { $0.hasPrefix("tabla-") }, "\(words): \(Self.describe(song.project))")
        }
    }

    /// "Acoustic" before an instrument is the instrument's, and a sitar is a guest in another style: house became a ballad with brushes, hip-hop got a tabla.
    @Test(arguments: [("house with an acoustic guitar", "house-", "steel-guitar"), ("акустическая гитара, хип-хоп бит", "boombap-", "steel-guitar"), ("рок с акустической гитарой", "rock-", "steel-guitar"),
                      ("hip-hop beat with a sitar", "boombap-", "strumstick"), ("психоделический рок с ситаром", "rock-", "strumstick"), ("sitar rock", "rock-", "strumstick")])
    func aStyleKeepsItsBeatBesideAnInstrument(_ words: String, _ beat: String, _ sound: String) throws {
        // An answer that picks a beat itself keeps it, as for "house" alone.
        for song in try Self.songs(words, [nil], variations: 0..<8) {
            let beats = Self.beats(song.project), allowed = [beat, beat == "boombap-" ? "live-hiphop-" : "live-rock-"]
            #expect(!beats.isEmpty && beats.allSatisfy { id in allowed.contains { id.hasPrefix($0) } } && song.project.tracks.contains { $0.studioSound == sound }, "\(words): \(Self.describe(song.project))")
        }
    }
    @Test func quietAndAcousticMusicStaysSo() throws {
        for words in ["acoustic guitar and piano", "acoustic guitar, calm", "acoustic pop with guitars", "chill acoustic guitar"] { #expect(RulesBackingComposer.styleGenre(words) == .acoustic, "\(words)") }
        for words in ["calm sitar and flute for meditation", "sitar raga", "world music with a sitar"] { #expect(HandDrums.asksForTabla(words), "\(words)") }
        for song in try Self.songs("Indian hip-hop", [nil, Self.answer("pop-four")], variations: 0..<2) { #expect(HandDrums.kit(of: song.project) == "kit-tabla", "\(Self.describe(song.project))") }
    }
    /// Two instruments named beside metal take turns over its guitars; the first one took the chords and the guitars went.
    @Test(arguments: ["metal with a violin and a flute", "метал с флейтой и скрипкой"]) func metalKeepsItsGuitarsUnderTwoLeads(_ words: String) throws {
        for song in try Self.songs(words, variations: 0..<2) {
            let sounds = song.project.tracks.compactMap(\.studioSound)
            #expect(sounds.contains { $0.hasPrefix("electric-") } && sounds.contains("violins") && sounds.contains("concert-flute"), "\(words): \(Self.describe(song.project))")
        }
    }
    @Test func moreWaysToPlayWithABowAndToComeInLate() {
        for words in ["upright bass played with a bow, piano", "контрабас, играющий смычком, и пианино"] { #expect(InstrumentRequest.plan(words)?.bass == "upright-arco", "\(words)") }
        #expect(InstrumentRequest.plan("double bass, a bowed violin")?.bass == "upright-pizz")
        for words in ["the cello joins halfway through, piano", "виолончель вступает с середины, пианино"] { #expect(NamedPlayers.late(words) == ["cellos"], "\(words)") }
        #expect(NamedPlayers.late("piano, a flute solo in the middle").isEmpty)
    }

    @Test(arguments: [
        ("pop song, no cajon", "kit-cajon"), ("folk song, no cajon", "kit-cajon"), ("акустическая песня, без кахона", "kit-cajon"), ("поп-песня без конг", "kit-hand-percussion"),
        ("jazz trio, no brushes", "kit-brushes"), ("джаз без щёток", "kit-brushes"), ("bossa nova, no bongos", "kit-hand-percussion"), ("latin song, no congas", "kit-hand-percussion"),
        ("handpan with a soft beat, no cajon", "kit-cajon"), ("acoustic ballad, no brushes", "kit-brushes"),
    ])
    func whatTheWordsLeaveOutIsNotTheKit(_ words: String, _ refused: String) throws {
        for song in try Self.songs(words, [nil, Self.answer("pop-four"), Self.answer("pop-four", drums: refused)]) {
            #expect(Hands.kit(song.project) != refused && Self.hits(song.project) > 50, "\(words): \(Self.describe(song.project))")
            #expect(refused != "kit-cajon" || !Self.beats(song.project).contains(SoftBeats.cajon), "\(words): \(Self.beats(song.project))")
            #expect(refused != "kit-brushes" || !song.changes.contains { $0.rhythm.contains("Brush") }, "\(words): \(song.changes.map(\.rhythm))")
        }
    }

    /// Indian music without its tabla: other hands play the beat, and none of the tabla's cycles is left.
    @Test(arguments: ["Indian raga, no tabla", "индийская музыка без таблы"]) func aRefusedTablaDoesNotPlay(_ words: String) throws {
        for song in try Self.songs(words, [nil, Self.answer("none"), Self.answer("pop-four"), Self.answer("tabla-keherwa", drums: HandDrums.tablaID)]) {
            #expect(Hands.kit(song.project) != HandDrums.tablaID && !Self.beats(song.project).contains { $0.hasPrefix("tabla-") } && Self.hits(song.project) > 100, "\(words): \(Self.describe(song.project))")
        }
    }

    /// Persian music without its tombak: none of the tombak's own cycles.
    @Test(arguments: ["Persian song, no tombak", "персидская песня без томбака"]) func aRefusedTombakDoesNotPlay(_ words: String) throws {
        for song in try Self.songs(words, [nil, Self.answer("none"), Self.answer("world-tombak")]) {
            #expect(!Self.beats(song.project).contains("world-tombak") && Self.hits(song.project) > 100, "\(words): \(Self.describe(song.project))")
        }
    }
    /// A refused list that ends with a beat wants no beat: the hand drum of the same words plays.
    @Test(arguments: ["fretless bass, tombak, bowed strings. No harp, R&B, distorted bass or electronic beats", "виолончель и томбак, не надо арфы, R&B и электронных битов"])
    func aRefusedListOfBeatsIsNotWanted(_ words: String) throws {
        for song in try Self.songs(words, variations: 0..<3) {
            #expect(Hands.kit(song.project) == HandDrums.kitID && Self.hits(song.project) > 100 && !song.repairs.contains { $0.contains("one drum track") }, "\(words): \(Self.describe(song.project)) \(song.repairs)")
        }
    }

    /// Two kinds of drums on one drum track: the drummer's kit or the style's own beat plays, and a note names the hand drum.
    @Test(arguments: [("drum kit and darbuka, oriental rock", "darbuka"), ("lo-fi beat with a darbuka", "darbuka"), ("рок-барабаны и дарбука", "darbuka"), ("hip-hop beat with a tombak", "tombak")])
    func aDrumKitAndAHandDrum(_ words: String, _ drum: String) throws {
        for song in try Self.songs(words) {
            #expect(Self.sticks(song.project) && Self.hits(song.project) > 100, "\(words): \(Self.describe(song.project))")
            #expect(song.repairs.contains { $0.contains("one drum track") && $0.contains(drum) }, "\(words): \(song.repairs)")
        }
    }
    /// A drum kit that gives way to a hand drum is not wanted, nor is a hand drum that gives way to a kit.
    @Test(arguments: [
        ("Persian song, a darbuka instead of a drum kit", HandDrums.kitID), ("персидская песня, томбак вместо ударной установки", HandDrums.kitID), ("folk song, swap the drum kit for a cajon", "kit-cajon"),
        ("флейта и гитара, замени барабаны дарбукой", HandDrums.kitID), ("folk song, cajon rather than a drum kit", "kit-cajon"),
    ])
    func oneDrumTakesThePlaceOfAnother(_ words: String, _ kit: String) throws {
        for song in try Self.songs(words, variations: 0..<2) {
            #expect(Hands.kit(song.project) == kit && Self.hits(song.project) > 100 && !song.repairs.contains { $0.contains("one drum track") }, "\(words): \(Self.describe(song.project)) \(song.repairs)")
        }
        for song in try Self.songs("oriental rock, a drum kit instead of a darbuka", variations: 0..<2) {
            #expect(Self.sticks(song.project) && Self.hits(song.project) > 100 && !song.repairs.contains { $0.contains("darbuka") }, "\(Self.describe(song.project)) \(song.repairs)")
        }
    }
    /// The words of an edit mean the same: the hand drum comes with its beat.
    @Test(arguments: ["replace the drum kit with a darbuka", "замени ударную установку на дарбуку", "a darbuka instead of the drums", "add drums and a tombak"]) func anEditBringsTheHandDrumsBeat(_ words: String) throws {
        let actions = try #require(BarWords.plan(words, project: Project.demo(), bars: 1...4)).actions
        #expect(actions.contains { $0.kind == "setRhythm" && BeatPreset.preset($0.value)?.genre == .world }, "\(words): \(actions.map { "\($0.kind) \($0.value)" })")
    }
    @Test(arguments: ["tabla and tombak, flute", "congas and darbuka, guitar", "кахон и бендир, гитара"]) func twoHandDrums(_ words: String) throws {
        for song in try Self.songs(words, variations: 0..<2) {
            #expect(!Self.sticks(song.project) && Self.hits(song.project) > 100, "\(words): \(Self.describe(song.project))")
            #expect(song.repairs.filter { $0.contains("one drum track") }.count == 1, "\(words): \(song.repairs)")
        }
    }
    /// The track builder has no notes to say that a drum is left out: the one named plays there. Beside a drum kit the drummer does.
    @Test(arguments: [("make a lo-fi beat with a darbuka, 84 bpm", HandDrums.kitID), ("make a hip-hop beat with congas, 90 bpm", "kit-hand-percussion"), ("сделай хаус-грув с кахоном, 120 bpm", "kit-cajon")])
    func theTrackBuilderPlaysTheHandDrum(_ words: String, _ kit: String) throws {
        let draft = try PreparedTrackDraft.arrangedProject(brief: try #require(try TrackBrief.offlineCreationRequest(words)), name: "Draft", sourcePrompt: words)
        #expect(Hands.kit(draft) == kit && Self.hits(draft) > 0, "\(words): \(Self.describe(draft))")
    }
    @Test func drumsThatPlayGetNoNote() throws {
        for words in ["handpan and tombak", "darbuka and frame drum, oud", "solo tabla", "rock drums", "хэндпан и кахон", "conga and bongo groove"] {
            for song in try Self.songs(words, variations: 0..<2) { #expect(!song.repairs.contains { $0.contains("one drum track") }, "\(words): \(song.repairs)") }
        }
    }

    // MARK: 6, 12, 17 · Every instrument the words name

    /// An answer's ordinary picks take no named instrument away.
    @Test(arguments: [
        ("fretless bass, handpan", ["hang"], "bass-flatwound"), ("handpan, cello", ["hang", "cellos"], ""), ("sitar and tabla", ["tanpura"], ""),
        ("guitar and an upright bass", ["steel-guitar"], "upright-pizz"), ("accordion waltz", ["accordion"], ""),
    ])
    func anOrdinaryPickTakesNoNamedInstrumentAway(_ words: String, _ sounds: [String], _ bass: String) throws {
        for song in try Self.songs(words, [Self.ordinary, Self.answer("pop-four", chords: "piano-v2", bass: "bass-finger", melody: "concert-flute", drums: "kit-rock")]) {
            let heard = Self.heard(song.project).map(\.sound)
            #expect(sounds.allSatisfy(heard.contains) && (bass.isEmpty || Self.sound(song.project, .bass) == bass), "\(words): \(Self.describe(song.project))")
        }
    }
    /// Nor what a named style stands on: the handpan of Manu Delago became a piano, nu metal and a fingerstyle piece had no guitar at all.
    @Test(arguments: [("Manu Delago — «Parasol Peak» (форсированные барабаны с 1-го такта)", "hang"), ("nu metal, heavy riffs", "electric-"), ("метал с удом", "electric-"), ("фингерстайл с ударами по корпусу", "guitar")])
    func anOrdinaryPickTakesNoStylesOwnInstrumentAway(_ words: String, _ sound: String) throws {
        for song in try Self.songs(words, [Self.ordinary]) {
            let heard = Self.heard(song.project).map(\.sound)
            #expect(heard.contains { $0.contains(sound) } && !heard.contains("piano-v2"), "\(words): \(Self.describe(song.project))")
            if sound == "guitar" { #expect(Hands.kit(song.project) == "kit-guitar-body", "\(words): \(Self.describe(song.project))") }
        }
    }
    /// A piano the words name plays there, and so does a choice that is no everyday piano.
    @Test func aStyleLeavesRoomForAnotherInstrument() throws {
        for (words, pick) in [("metal with a piano", "piano-v2"), ("hard rock", "organ-drawbar")] {
            for song in try Self.songs(words, [Self.answer("pop-four", chords: pick, bass: "bass-finger", drums: "kit-rock")], variations: 0..<2) {
                #expect(Self.heard(song.project).contains { $0.sound == pick }, "\(words): \(Self.describe(song.project))")
            }
        }
    }
    @Test func aFinerChoiceOfTheSameKindWins() throws {
        for song in try Self.songs("guitar and drums", [Self.answer("pop-four", chords: "nylon-guitar-v2")], variations: 0..<2) {
            #expect(Self.sound(song.project, .harmony) == "nylon-guitar-v2", "\(Self.describe(song.project))")
        }
    }

    /// "A fretless electric bass" is one bass, by its finer name.
    @Test(arguments: ["fretless electric bass and rhodes, funk", "бас-гитара безладовая и пианино", "bass guitar fretless, handpan"]) func aFretlessElectricBassIsOneBass(_ words: String) throws {
        for song in try Self.songs(words, variations: 0..<2) {
            #expect(Self.sound(song.project, .bass) == "bass-flatwound" && !song.repairs.contains { $0.contains("no room") }, "\(words): \(Self.describe(song.project)) \(song.repairs)")
        }
    }

    /// "Bowed double bass" and «смычковый контрабас» are a double bass under the bow, not a string section beside a plucked one.
    @Test(arguments: ["bowed double bass and piano", "bowed acoustic bass, handpan", "смычковый контрабас и пианино", "arco double bass and piano", "bowed upright bass and piano", "контрабас смычком и пианино", "piano, double bass with a bow"])
    func aBowedDoubleBass(_ words: String) throws {
        for song in try Self.songs(words, variations: 0..<3) {
            let heard = Self.heard(song.project).map(\.sound)
            #expect(Self.sound(song.project, .bass) == "upright-arco" && !heard.contains("strings-ensemble"), "\(words): \(Self.describe(song.project))")
            #expect(heard.contains(words.contains("handpan") ? "hang" : "piano-v2"), "\(words): \(Self.describe(song.project))")
        }
    }
    @Test func bowedStringsAreStillStrings() throws {
        for words in ["bowed strings and piano", "смычковое напряжение, хэндпан"] {
            for song in try Self.songs(words, variations: 0..<2) { #expect(Self.heard(song.project).contains { $0.sound == "strings-ensemble" }, "\(words): \(Self.describe(song.project))") }
        }
    }

    /// The third melodic instrument had no track and disappeared; the app put its own strings there.
    @Test(arguments: [
        ("handpan, cello, flute", ["hang", "cellos", "concert-flute"]), ("канун, виолончель и хэндпан", ["psaltery", "cellos", "hang"]), ("oud, handpan and violin", ["nylon-guitar-v2", "hang", "violins"]),
        ("уд, виолончель, флейта", ["nylon-guitar-v2", "cellos", "concert-flute"]), ("пианино, скрипка, флейта", ["piano-v2", "violins", "concert-flute"]),
        ("handpan, flute, cello, violin", ["hang", "concert-flute", "cellos", "violins"]),
    ])
    func everyNamedInstrumentIsHeard(_ words: String, _ sounds: [String]) throws {
        for song in try Self.songs(words) {
            let heard = Dictionary(Self.heard(song.project).map { ($0.sound, $0.notes.count) }) { $0 + $1 }
            #expect(sounds.allSatisfy { heard[$0] ?? 0 > 8 } && song.project.tracks.count <= 8, "\(words): \(Self.describe(song.project))")
            #expect(!heard.keys.contains("strings-ensemble"), "\(words): the app's own layer has no place beside them: \(Self.describe(song.project))")
        }
    }

    /// The tester told what came out in place of the song he had asked for: nothing of it plays.
    @Test(arguments: [
        "Riddle и Triangular Dream: безладовый бас, иранский томбак, смычковое напряжение, поздний канун: вместо нужного звука последовательно вылезали виолончель с псевдокитайским перебором, дребезжащий рок-бас, арфа, электронный R&B и «детские» клавиши",
        "Triangular Dream by Riddle: fretless bass, Iranian tombak, bowed tension, late kanun. Instead of it I got a cello, a rattling rock bass, a harp and toy keys",
    ])
    func whatCameOutWrongIsNotAskedFor(_ words: String) throws {
        for song in try Self.songs(words, [nil, Self.answer("pop-four")]) {
            #expect(Set(Self.heard(song.project).map(\.sound)) == ["strings-ensemble", "bass-flatwound", "psaltery"] && Hands.kit(song.project) == HandDrums.kitID, "\(words): \(Self.describe(song.project))")
            #expect(!song.repairs.contains { $0.contains("harp") }, "\(song.repairs)")
        }
    }

    // MARK: 8 · After a solo

    /// "Solo tabla" mutes the band the app wrote; the next words for the same song that name players bring it back.
    @Test func theBandComesBackAfterASolo() throws {
        let solo = try Hands.song("solo tabla").project
        #expect(solo.tracks.contains { $0.role != .drums && $0.mute })
        for (form, words) in [(BackingBrief.Form.keep, "add a flute melody and a bass line"), (.keep, "теперь с гитарой и басом"), (.append, "добавь часть с виолончелью и пианино"), (.append, "a bridge with a flute melody")] {
            var brief = BackingBrief(style: words, mood: "", keepKeyAndTempo: false, form: form)
            brief.installedPacks = Hands.allPacks
            let next = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: solo), brief: brief, project: solo).project
            try next.validate()
            #expect(!next.tracks.contains(where: \.mute) && Self.heard(next).count > 1, "\(words): \(Self.describe(next))")
            // The solo itself stays one: the band rests in the parts that were there.
            guard form == .append else { continue }
            let old = solo.sections.map(\.length).reduce(0, +)
            #expect(Self.heard(next).allSatisfy { $0.notes.allSatisfy { $0.tick >= old - 60 } }, "\(words): \(Self.describe(next))")
            if words.contains("flute") { #expect(Self.heard(next).contains { $0.sound == "concert-flute" }, "\(words): \(Self.describe(next))") }
        }
    }
    /// Words that name nobody ("a little faster", a next part) leave a solo one, on its own drums.
    @Test(arguments: [("solo tabla", "kit-tabla"), ("соло на дарбуке", HandDrums.kitID), ("cajon solo", "kit-cajon")]) func aSoloGoesOn(_ words: String, _ kit: String) throws {
        let solo = try Hands.song(words).project
        #expect(Hands.kit(solo) == kit && Self.heard(solo).isEmpty, "\(words): \(Self.describe(solo))")
        for (form, next) in [(BackingBrief.Form.keep, "a little faster"), (.keep, ""), (.append, ""), (.append, "ещё одна часть")] {
            let brief = BackingBrief(style: next, mood: "", keepKeyAndTempo: false, form: form)
            for plan in [RulesBackingComposer.plan(brief, project: solo), Self.answer("pop-four"), Self.answer("none")] {
                let song = try ClaudeBacking.candidate(plan, brief: brief, project: solo).project
                try song.validate()
                let last = Hands.bars(song).filter { $0.key >= (form == .append ? solo.length : 0) / barTicks }
                #expect(Self.heard(song).isEmpty && Hands.kit(song) == kit && last.count > 4, "\(words), then \(form) \"\(next)\": \(Self.describe(song)), \(last.count) bars")
            }
        }
    }
    /// A part added for a flute has its line, also where the song had the flute's track already.
    @Test func anAddedPartIsItsPlayers() throws {
        // 24 bars: a song has 64 at most.
        let song = try Hands.song("flute and piano, pop song", plan: Self.answer("pop-four")).project
        let brief = BackingBrief(style: "a bridge with a flute melody", mood: "", keepKeyAndTempo: false, form: .append)
        let next = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: song), brief: brief, project: song).project
        try next.validate()
        func flute(_ project: Project) -> [CompiledNote] { Self.heard(project).filter { $0.sound == "concert-flute" }.flatMap(\.notes) }
        #expect(flute(next).filter { $0.tick >= song.length }.count > 4 && flute(next).filter { $0.tick < song.length - 60 }.count == flute(song).filter { $0.tick < song.length - 60 }.count, "\(Self.describe(next))")
    }
    @Test func aMuteOfTheMusiciansStays() throws {
        var song = try Hands.song("pop song with a piano").project
        let harmony = try #require(song.tracks.firstIndex { $0.role == .harmony })
        song.tracks[harmony].mute = true
        let brief = BackingBrief(style: "add a flute melody", mood: "", keepKeyAndTempo: false, form: .keep)
        let next = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: song), brief: brief, project: song).project
        #expect(next.tracks[harmony].mute, "\(Self.describe(next))")
        // Nor do words that name no player bring the band back under a solo.
        let solo = try Hands.song("solo tabla").project
        for words in ["", "a little faster", "табла громче"] {
            let brief = BackingBrief(style: words, mood: "", keepKeyAndTempo: false, form: .keep)
            let next = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: solo), brief: brief, project: solo).project
            #expect(Self.heard(next).isEmpty, "\(words): \(Self.describe(next))")
        }
    }

    // MARK: 19 · An answer without a beat

    /// World music and a dance get the beat the offline composer gives them; quiet music stays quiet and a note says why.
    @Test(arguments: ["Arabic music", "персидская музыка", "Indian music", "world music", "танец живота", "Turkish song with a davul and zurna"]) func worldMusicHasItsBeat(_ words: String) throws {
        for song in try Self.songs(words, [Self.answer("none")]) {
            #expect(Self.hits(song.project) > 100 && song.repairs.contains { $0.contains("had no beat") }, "\(words): \(Self.describe(song.project)) \(song.repairs)")
        }
    }
    @Test(arguments: ["soul ballad, organ and brass", "рок-баллада", "country ballad", "ambient", "Подложка под хэндпан (75 BPM, 4/4)", "Простые аккордовые подложки под импровизацию на хэндпане (например, 75 BPM, C–D–Bm–Em)"])
    func aQuietAnswerIsSaid(_ words: String) throws {
        for song in try Self.songs(words, [Self.answer("none")]) {
            let offline = try Hands.song(words)
            #expect(Self.hits(song.project) == 0 && song.repairs.contains { $0.contains("has no beat") } == (Self.hits(offline.project) > 0), "\(words): \(Self.describe(song.project)) \(song.repairs)")
        }
    }

    // MARK: 24, 25 · Inside the recordings

    /// A psaltery sounds like one from G4 to E6: chords and lines move there by whole octaves. It used to play from E2 up.
    @Test(arguments: ["kanun and tombak", "канун и гитара", "jaw harp and tabla", "челеста и струнные", "recorder and guitar", "ocarina and piano", "glockenspiel and strings", "handpan and a flute", "tuba and piano", "kalimba, guitar"])
    func everyNoteLiesWhereItsInstrumentWasRecorded(_ words: String) throws {
        for song in try Self.songs(words, [nil, Self.answer("pop-four"), Self.answer("pop-four", melody: "psaltery")], variations: 0..<2) {
            for (sound, notes) in Self.heard(song.project) {
                guard let entry = InstrumentCatalog.entry(sound), entry.family != .guitar else { continue }
                let outside = notes.filter { !entry.range.contains($0.pitch) }
                #expect(outside.isEmpty, "\(words): \(outside.count) of \(notes.count) notes of \(sound) outside \(entry.range): \(Set(outside.map(\.pitch)).sorted())")
            }
            // Nor is a line lost on the way: the didgeridoo's one octave lies under the notes melodies are written in.
            let silent = song.project.tracks.filter { track in track.role == .melody && !track.mute && !Self.heard(song.project).contains { $0.sound == track.studioSound ?? "synth" } }
            #expect(silent.isEmpty, "\(words): nothing to hear on \(silent.map { $0.studioSound ?? "synth" })")
        }
    }
    /// The song's own line goes with the instrument it is given in a song you keep; a melody of the musician's stays as it was written.
    @Test func aKeptLineFollowsItsInstrument() throws {
        let song = try Hands.song("calm song with a flute").project, brief = BackingBrief(style: "play the melody on a tuba", mood: "", keepKeyAndTempo: true, form: .keep)
        func tuba(over project: Project) throws -> [CompiledNote] {
            let next = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: project), brief: brief, project: project).project
            try next.validate()
            return Self.heard(next).filter { $0.sound == "tuba" }.flatMap(\.notes)
        }
        let line = try tuba(over: song), range = try #require(InstrumentCatalog.entry("tuba")).range
        #expect(line.count > 8 && line.allSatisfy { range.contains($0.pitch) }, "\(line.count) notes, \(Set(line.map(\.pitch)).sorted())")
        var own = song
        let track = try #require(own.tracks.firstIndex { $0.role == .melody }), pattern = try #require(own.tracks[track].clips.first?.patternID), place = try #require(own.patterns.firstIndex { $0.id == pattern })
        own.patterns[place].notes = [NoteEvent(tick: 0, duration: 960, pitch: 79, velocity: 96)]
        #expect(try tuba(over: own).contains { $0.pitch == 79 })
    }

    /// The strings behind a chorus double its top note only as high as they were recorded, and stay above the chords.
    @Test func theBackgroundStaysWhereItWasWritten() throws {
        for variation in 0..<2 {
            let bed = try #require(Self.heard(try Hands.song("soul ballad", variation: variation).project).first { $0.sound == "strings-ensemble" })
            #expect(bed.notes.allSatisfy { (50...89).contains($0.pitch) }, "\(Set(bed.notes.map(\.pitch)).sorted())")
        }
    }

    /// The frame drums play cycles of their own, never the brushes of a drum set.
    @Test func frameDrumsPlayNoBrushes() throws {
        for words in ["Middle Eastern song with a nylon guitar, no kanun", "персидская песня с гитарой"] {
            for song in try Self.songs(words, [nil, Self.answer("acoustic-ballad-brushes", drums: HandDrums.kitID)], variations: 0..<8) where Hands.kit(song.project) == HandDrums.kitID {
                #expect(!Self.beats(song.project).contains("acoustic-ballad-brushes") && Self.hits(song.project) > 100, "\(words): \(Self.describe(song.project))")
            }
        }
    }

    // MARK: 26 · Late, refused, danced

    /// «Поздний канун» of the tester's own request: heard in the second half of the song, not before.
    @Test(arguments: [
        ("late kanun, handpan, tombak", "psaltery"), ("поздний канун, хэндпан, томбак", "psaltery"), ("канун ближе к концу, хэндпан, томбак", "psaltery"), ("kanun, slow, enters late in the song", "psaltery"),
        ("flute and guitar, the flute enters late", "concert-flute"), ("пианино и поздняя скрипка", "violins"), (Hands.english, "psaltery"), (Hands.russian, "psaltery"),
    ])
    func aLateInstrumentWaits(_ words: String, _ sound: String) throws {
        for song in try Self.songs(words, variations: 0..<3) {
            let project = song.project, notes = Self.heard(project).filter { $0.sound == sound }.flatMap(\.notes), half = project.length / 2
            #expect(notes.count >= 12 && notes.allSatisfy { $0.tick >= half - 60 }, "\(words): \(notes.count) notes, the first in bar \((notes.map(\.tick).min() ?? 0) / barTicks + 1) of \(project.length / barTicks)")
            // Something else plays before it.
            #expect(Self.heard(project).contains { $0.sound != sound && $0.notes.contains { $0.tick < barTicks } }, "\(words): \(Self.describe(project))")
        }
    }

    @Test func noRefusedTanpura() throws {
        for words in ["solo tabla, no tanpura", "соло табла, без танпуры", "tabla and flute, no tanpura"] {
            for song in try Self.songs(words, variations: 0..<2) { #expect(!song.project.tracks.contains { $0.studioSound == "tanpura" }, "\(words)") }
        }
    }

    /// The app's own plan is no answer that had to be changed.
    @Test func noNoteAboutTheAppsOwnPlan() throws {
        for words in ["саундтрек в духе Рик и Морти", "Indian music", "world music with a groove", "London jazz"] {
            for song in try Self.songs(words, [nil], variations: 0..<8) { #expect(!song.repairs.contains { $0.contains("the beat was changed") }, "\(words): \(song.repairs)") }
        }
        // An answer's beat that was changed is still named.
        #expect(try Self.songs("London jazz", [Self.answer("trap-classic")], variations: 0..<1)[0].repairs.contains { $0.contains("the beat was changed") })
    }

    @Test(arguments: ["hurdy-gurdy, medieval dance", "танец с колёсной лирой", "belly dance"]) func aDanceHasDrums(_ words: String) throws {
        for song in try Self.songs(words, [nil, Self.answer("none")]) { #expect(Self.hits(song.project) > 100, "\(words): \(Self.describe(song.project))") }
    }
}
