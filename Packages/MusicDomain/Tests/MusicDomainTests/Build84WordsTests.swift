import Foundation
import Testing
@testable import MusicDomain

/// 84 · What the words of a request say, read by itself: the beat refused and the beat only described, lists of refusals, the instrument the
/// musician plays, "only bass and drums", the chords written out, one instrument at the start. `Build84AskedSongTests` hears them in songs.
@Suite struct Build84WordsTests {
    // MARK: The beat

    /// One part without drums, inside a request that wants a beat.
    static let parts = [
        "intro without drums, then the beat comes in", "no drums in the intro, full beat from the verse", "bridge without drums",
        "the first 4 bars have no drums, then a breakbeat", "the drums drop out in the bridge", "no beat in the first 8 bars",
        "start without a beat, drums enter at bar 9", "live drums from bar 1, no drums in the outro", "acoustic breakbeat, drums never too loud",
        "the beat does not stop", "do not start the drums late", "don't delay the drums", "beat without fills",
        "don't use a drum machine, use a real kit", "вступление без барабанов, потом вступает бит", "в бридже без барабанов",
        "интро без бита, с 5-го такта живая установка", "первые 4 такта без ударных, дальше брейкбит",
        "барабаны с первого такта, в концовке без барабанов", "живой бит, не слишком громкие барабаны", "бит не должен прерываться",
        "барабаны не должны вступать поздно", "не затягивай вступление барабанов", "не делай барабаны механическими",
        "без долгого вступления, барабаны сразу", "не нужно длинное интро, бит сразу", "бит без сбивок",
        "не используй драм-машину, только живая установка", "только не электронный бит", "живые барабаны, а не драм-машина",
        "не драм-машина, а живой барабанщик", "без вокала, бит с первого такта", "drums not programmed", "drums must not sound like MIDI",
        "барабаны не как MIDI", "барабаны не должны звучать как миди",
    ]
    /// One kind of beat or drum sound refused, or a kit asked for by name.
    static let kinds = [
        "no drum machine", "no drum machines", "no programmed drums", "no sampled drums", "no electronic drums", "no electronic drum sounds",
        "no electronic beat", "no EDM drums", "no trap beat", "no hip-hop beat", "no hip hop drums", "no lo-fi beat", "no R&B beat", "no 808s",
        "no toy drums", "no plastic drums", "no console drums", "no robotic beat", "no stiff beat", "no looped drums", "no drum loops",
        "no metronomic beat", "no house kick", "no four-on-the-floor kick", "no rock drums", "no drum solo", "no drum fills", "no loud drums",
        "no heavy drums", "no busy drums", "no straight beat", "not a hip-hop beat", "not a drum machine", "без драм машины", "без драм-машин",
        "без программных барабанов", "без сэмплированных барабанов", "без электронного бита", "без электронной ударной установки",
        "без электронной бочки", "без синтетических ударных", "без механического бита", "без приставочных ударных", "без пластикового бита",
        "без игрушечных ударных", "без MIDI барабанов", "без MIDI-ударных", "без GM-ударных", "без роботизированных барабанов", "без ровного бита",
        "без прямого бита", "без трэп-бита", "без хип-хоп бита", "без R&B-бита", "без лоу-фай бита", "без рок-барабанов", "без громких барабанов",
        "без тяжёлых барабанов", "без сбивок барабанов", "без драм-машины и синтов", "beat from bar 1", "drums from the first bar",
        "барабаны с первого такта", "бит с 1-го такта", "live drums", "acoustic drums", "живые барабаны", "acoustic drum kit", "brushes", "cajon", "drum kit",
    ]
    /// The beat refused plainly.
    static let plain = [
        "no drums", "without drums", "без барабанов", "no drums or bass", "handpan, no drums: just chords", "без ударных",
        "тихий эмбиент без ударных: живой хэндпан и бансури", "акустика без бита, хэндпан и бансури",
        "quiet ambient, no drums, live handpan and bansuri", "Чистый грув, без барабанов", "bossa nova, no drums", "босса-нова без ударных",
        "no drums or bass, a flute", "no drums and a marimba", "handpan and cello, no percussion", "хэндпан и виолончель, без перкуссии",
        "no beat, just a pad", "без бита, только пэд", "ambient without a beat", "GoGo Penguin, no drums", "lo-fi, без барабанов и баса",
        "solo piano, no drums, no bass", "no drums please", "please do not add drums", "не добавляй барабаны", "без барабанов вообще",
        "совсем без барабанов", "без ритма", "no rhythm section", "никаких барабанов", "I don't want drums", "beatless ambient", "drumless",
        "без перкуссии и ударных", "no drums, no percussion", "no percussion or drums", "без ударных и перкуссии", "no drums at all",
        "without any drums", "без всяких барабанов", "Portico Quartet Ruins, no drums", "no groove", "без грува", "барабаны не нужны, хэндпан",
    ]

    @Test func aPartWithoutDrumsKeepsTheBeat() {
        for text in Self.parts {
            let words = "Manu Delago Parasol Peak, хэндпан, " + text
            #expect(InstrumentRequest.wantsRhythm(words) && !InstrumentRequest.refusesRhythm(words), "\(text)")
        }
    }

    @Test func aKindOfBeatRefusedKeepsTheBeat() {
        for text in Self.kinds {
            let words = "Manu Delago Parasol Peak, " + text
            #expect(InstrumentRequest.wantsRhythm(words) && !InstrumentRequest.refusesRhythm(words), "\(text)")
        }
    }

    @Test func aPlainRefusalTakesTheBeatAway() {
        for text in Self.plain { #expect(InstrumentRequest.refusesRhythm(text) || !InstrumentRequest.wantsRhythm(text), "\(text)") }
    }

    static let form: PartSpot.Form = [("Intro", 4), ("Verse", 8), ("Chorus", 8), ("Verse 2", 8), ("Bridge", 4), ("Chorus 2", 8), ("Outro", 4)]

    /// Which of the seven parts of `form` stay without a beat.
    @Test(arguments: [
        ("no drums in the intro, lo-fi hip hop", [0]), ("вступление без барабанов, потом вступает бит, лоу-фай", [0]), ("live drums from bar 1, no drums in the outro, indie rock", [6]),
        ("the drums come in at bar 9, pop", [0]), ("drums only in the chorus, folk pop", [0, 1, 3, 4, 6]), ("в бридже барабаны замолкают, рок", [4]),
        ("beat drops in the second verse, r&b", [0, 1, 2]), ("drums stop after the last chorus, pop", [6]), ("барабаны с первого такта, фанк", []), ("lo-fi hip hop", []),
    ]) func theWordsPlaceTheBeat(_ text: String, _ silent: [Int]) {
        #expect(DrumWish.of(text).silentParts(Self.form).sorted() == silent)
    }

    @Test func thePedalAndTheHatsCanBeLeftOut() {
        #expect(DrumWish.of("no kick, no hi-hats, jazz trio").mutedPads == [0, 2, 3])
        #expect(DrumWish.of("no snare, dub reggae").mutedPads == [1])
        #expect(DrumWish.of("jazz trio, live drums").mutedPads.isEmpty)
    }

    // MARK: Lists of refusals

    @Test(arguments: [
        ("без пианино и арфы", ["piano-v2", "concert-harp"]), ("без скрипки и виолончели", ["violins", "cellos"]), ("без трубы и саксофона", ["trumpet", "sax-alto"]),
        ("ни пианино, ни арфы", ["piano-v2", "concert-harp"]), ("neither piano nor harp", ["piano-v2", "concert-harp"]), ("no piano and harp", ["piano-v2", "concert-harp"]), ("avoid harp and piano", ["concert-harp", "piano-v2"]),
    ]) func aListRefusesEveryItem(_ text: String, _ ids: [String]) {
        let words = "ethno fusion, хэндпан. " + text, refusals = InstrumentRequest.Refusals(words)
        #expect(InstrumentRequest.instruments(in: words).allSatisfy { !ids.contains($0.id) })
        for id in ids { #expect(refusals.ids.contains(id), "\(text): \(id)") }
    }

    @Test func aWishAfterARefusalStays() {
        #expect(InstrumentRequest.instruments(in: "без барабанов, хэндпан и флейта").map(\.id) == ["hang", "concert-flute"])
        #expect(InstrumentRequest.instruments(in: "без барабанов и флейта").map(\.id) == ["concert-flute"])
        #expect(InstrumentRequest.instruments(in: "no drums, handpan and flute").map(\.id) == ["hang", "concert-flute"])
        #expect(InstrumentRequest.instruments(in: "no drums and a marimba").map(\.id) == ["concert-marimba"])
    }

    /// Strings of a guitar or a bass are no orchestra.
    @Test func stringsOfAGuitarAreNoStringSection() {
        for text in ["nylon string guitar and flute", "nylon-string guitar and flute", "guitar with nylon strings", "гитара с нейлоновыми струнами и флейта", "12 string guitar, folk",
                     "двенадцатиструнная гитара, фолк", "steel strings guitar", "six string bass, fusion"] {
            #expect(!InstrumentRequest.instruments(in: text).contains { $0.family == .strings }, "\(text)")
        }
        for text in ["steel string acoustic guitar and strings", "классическая гитара и струнные", "string quartet and piano", "струнный квартет", "electric piano and strings"] {
            #expect(InstrumentRequest.instruments(in: text).contains { $0.family == .strings }, "\(text)")
        }
    }

    // MARK: The instrument the musician plays

    @Test(arguments: [
        ("подложка под хэндпан, 75 BPM, C-D-Bm-Em", ["hang"]), ("подложка под мой хэндпан, спокойная, струнные", ["hang"]), ("минус под саксофон, медленный джаз", ["sax-alto"]),
        ("backing track for saxophone practice, jazz", ["sax-alto"]), ("подложка, буду играть на флейте", ["concert-flute"]), ("backing for guitar solo, blues", ["steel-guitar"]),
        ("подложка под трубу", ["trumpet"]), ("фон для виолончели, эмбиент", ["cellos"]), ("rock backing track for guitar, 120 bpm", ["steel-guitar"]),
        ("минусовка для гитариста, блюз в ля", ["steel-guitar"]), ("I play the handpan myself, give me piano and double bass", ["hang"]), ("хэндпан мой, добавь рояль и контрабас", ["hang"]),
        ("play along jam in D minor for sax players", ["sax-alto"]), ("лаунж под хэндпан: родес, контрабас, щётки", ["hang"]), ("I'm a guitarist, make me a funk band to jam with", ["steel-guitar"]),
        ("хочу играть на хэндпане поверх, эмбиент", ["hang"]), ("подложка под хэндпан и флейту, без барабанов", ["hang", "concert-flute"]),
        ("backing for my handpan: soft strings, no drums", ["hang"]), ("сыграю на калимбе сам, нужен тёплый фон", ["kalimba"]),
        // Wanted in the song: taking one of these for the musician's own would leave it out.
        ("handpan ambient", []), ("handpan and cello, calm", []), ("спокойная песня с хэндпаном и флейтой", []), ("трек для хэндпана и кахона", []), ("song for handpan and flute", []),
        ("track for handpan with soft pads", []), ("пианино под флейту", []), ("струнные под хэндпан", []), ("soft piano under the handpan", []), ("подложка под вокал, пианино", []),
        ("подложка без хэндпана", []), ("piano backing", []), ("Чистый грув", []), ("джаз с саксофонистом", []), ("Manu Delago Parasol Peak, хэндпан, труба, контрабас", []),
    ]) func theInstrumentTheMusicianPlays(_ text: String, _ own: [String]) {
        #expect(OwnInstrument.instruments(in: text).map(\.id) == own)
        #expect(InstrumentRequest.instruments(in: text).allSatisfy { !own.contains($0.id) }, "it is not asked of the app as well")
        if !own.isEmpty { #expect(OwnInstrument.leads(text), "the musician has the lead") }
    }

    @Test func aBandForABassistOrADrummerLeavesThemTheirPart() {
        #expect(OwnInstrument.playsBass(InstrumentRequest.words("a groove for bass players")) && !OwnInstrument.playsDrums(InstrumentRequest.words("a groove for bass players")))
        for text in ["drumless jazz track for drummers", "минус без барабанов для барабанщика, фанк"] { #expect(OwnInstrument.playsDrums(InstrumentRequest.words(text)), "\(text)") }
        for text in ["live drums, jazz trio", "живой барабанщик, фанк", "drum and bass"] { #expect(!OwnInstrument.playsDrums(InstrumentRequest.words(text)), "\(text)") }
    }

    @Test func aPlainBackingHasNoLeadOfTheApps() {
        for text in ["piano backing, 75 BPM", "подложка: пианино, 75 BPM, 4/4", "минус для гитары, 100 bpm", "a backing track, 80 bpm"] { #expect(OwnInstrument.leads(text), "\(text)") }
        for text in ["backing vocals over piano, 90 BPM", "jazz trio", "спокойная песня с хэндпаном и флейтой"] { #expect(!OwnInstrument.leads(text), "\(text)") }
        #expect(OwnInstrument.keepsTime("piano backing, 75 BPM, 4/4") && OwnInstrument.keepsTime("подложка из струнных, 70 BPM"))
        #expect(!OwnInstrument.keepsTime("piano backing") && !OwnInstrument.keepsTime("piano ballad, 75 BPM"))
    }

    // MARK: Only bass and drums

    @Test(arguments: [
        ("только бас и барабаны", ["harmony", "melody"]), ("чистый грув: только бас и барабаны", ["harmony", "melody"]), ("Чистый грув, барабаны и бас", ["harmony", "melody"]),
        ("только бас и барабаны с первого такта", ["harmony", "melody"]), ("only drums and bass, dub", ["harmony", "melody"]), ("drum and bass only please", ["harmony", "melody"]),
        ("без аккордов, бас и барабаны", ["harmony", "melody"]), ("drums only", ["bass", "harmony", "melody"]), ("только барабаны", ["bass", "harmony", "melody"]),
        ("no chords, just a beat", ["bass", "harmony", "melody"]), ("только бас", ["drums", "harmony", "melody"]),
        ("drum and bass, 174 bpm", []), ("bass and drums groove, no melody", []), ("just a drum beat with a soft pad", []), ("only bass in the verse, funk", []),
        ("drums only in the chorus, folk pop", []), ("only piano and bass, jazz", []), ("Чистый грув", []), ("Чистый грув, барабаны и бас, родес", []),
    ]) func onlyTheRhythmSection(_ text: String, _ muted: [String]) {
        let read = RhythmOnly(text)
        #expect(read.muted.map(\.rawValue).sorted() == muted && read.only == !muted.isEmpty)
    }

    // MARK: Chords written out

    static func chords(_ text: String) -> [String] {
        WrittenChords.lines(text).map { line in (line.part.map { "\($0): " } ?? "") + line.steps.map { $0.beats == 4 ? $0.chord.symbol : "\($0.chord.symbol)·\($0.beats)" }.joined(separator: " ") }
    }

    /// The tester's own ways of writing them first: names with dashes, and the notes of every chord.
    @Test(arguments: [
        ("подложка под хэндпан, 75 BPM, C–D–Bm–Em", ["C D Bm Em"]), ("Подложка под хэндпан, 75 BPM, 4/4, C D Bm Em", ["C D Bm Em"]),
        ("Подложка под хэндпан (75 BPM, 4/4, аккорды C4-E4-G4 / D4-F#4-A4 / B3-D4-F#4 / E4-G4-B4)", ["C D Bm Em"]), ("Простая подложка: C4 E4 G4 / D4 F#4 A4 / B3 D4 F#4 / E4 G4 B4", ["C D Bm Em"]),
        ("аккорды до мажор, ре мажор, си минор, ми минор, 80 BPM", ["C D Bm Em"]), ("backing in C major, D major, B minor and E minor", ["C D Bm Em"]),
        ("verse: Am F C G, chorus: F G Am Am, slow rock", ["verse: Am F C G", "chorus: F G Am Am"]), ("куплет Am F C G, припев F G C Am", ["verse: Am F C G", "chorus: F G C Am"]),
        ("| Am F | C G | инди", ["Am·2 F·2 C·2 G·2"]), ("Am/F/C/G, 90 BPM", ["Am F C G"]), ("Hm G D A, русский рок", ["Bm G D A"]), ("Em C G D по 2 такта на аккорд", ["Em·8 C·8 G·8 D·8"]),
        ("bossa nova, Am7 D7 Gmaj7", ["Am7 D7 Gmaj7"]), ("vamp on Em7, funk", ["Em7"]), ("E5-G5-A5 riff, metal", ["E5 G5 A5"]), ("вальс, ля минор, ре минор, ми мажор", ["Am Dm E"]),
        ("ii–V–I in B♭ major, jazz backing for sax practice", ["Dm7 G7 Cmaj7"]),
        // No chords: the notes of a handpan, a key, a tuning, a form, words with one letter.
        ("backing in Dm", []), ("handpan D3 A3 Bb3 C4 D4 E4 F4 A4 ambient", []), ("handpan D Kurd (D A Bb C D E F G A), calm backing", []), ("song form A B A C", []),
        ("guitar tuning E A D G B E, folk", []), ("a song in A minor", []), ("A minor groove", []), ("I want a groove", []), ("Song in the style of Queen, B part louder", []),
        ("melody G4 A4 B4 D5 over a drone", []),
    ]) func theChordsARequestWritesOut(_ text: String, _ lines: [String]) {
        #expect(Self.chords(text) == lines)
    }

    @Test func theTrackBuilderReadsThemToo() throws {
        func sketch(_ text: String) throws -> String { let brief = try TrackBrief().suggesting(text); return "\(Int(brief.tempo)) \(ClaudeBacking.roots[brief.root])\(brief.minor ? "m" : "") \(brief.bars): \(brief.chordText)" }
        #expect(try sketch("Подложка под хэндпан (75 BPM, 4/4, аккорды C4-E4-G4 / D4-F#4-A4 / B3-D4-F#4 / E4-G4-B4)") == "75 Em 8: C D Bm Em")
        #expect(try sketch("подложка под хэндпан, 75 BPM, C–D–Bm–Em") == "75 Em 8: C D Bm Em")
        #expect(try sketch("Em C G D по 2 такта на аккорд") == "120 Em 8: Em Em C C G G D D")
        #expect(try sketch("a song in A minor").hasSuffix("Am 8: "))
    }

    // MARK: One instrument at the start

    @Test(arguments: [
        ("сначала только хэндпан, потом вся группа", "hang", true), ("начни с хэндпана, потом барабаны и контрабас", "hang", true), ("start with the handpan, then drums and double bass", "hang", true),
        ("only the handpan in the intro, then trumpet, double bass and drums", "hang", true), ("в начале только пианино, дальше трио", "piano-v2", true),
        ("сперва виолончель одна, потом вступают остальные", "cellos", true), ("lo-fi with rhodes at the start", "rhodes", true),
        ("Start with a handpan, then a rock band", "hang", false), ("handpan intro, then a big rock chorus", "hang", false), ("piano in the intro, strings later, ballad", "piano-v2", false),
    ]) func theInstrumentThatOpensTheSong(_ text: String, _ id: String, _ stays: Bool) throws {
        let intro = try #require(IntroLead.parse(text))
        #expect(intro.id == id && intro.stays == stays)
    }

    // MARK: What Claude is told

    @Test func claudeIsToldWhoPlaysWhatAndWhereTheBeatIs() throws {
        let project = try Build84BandTests.blank()
        func message(_ words: String) -> String { ClaudeBacking.userMessage(BackingBrief(style: "", mood: words, keepKeyAndTempo: false, form: .free, variation: 0), project: project) }
        let plain = message("jazz trio"), own = message("подложка под мой хэндпан, спокойная"), parts = message("jazz trio, no drums in the intro")
        #expect(own.split(separator: "\n").count > plain.split(separator: "\n").count, "one line more: the musician plays the handpan")
        #expect(parts.split(separator: "\n").count > plain.split(separator: "\n").count, "one line more: the intro has no drums")
    }
}
