import Foundation
import Testing
@testable import MusicDomain

/// 84 · What the words mean. A check of 4,700 songs heard hand drums that the words refuse, bands that lost their drums to a quiet word in their
/// name, a whole new kit after "make the shaker quieter", and words that only look like an instrument.
@Suite struct Build84WordMeaningTests {
    typealias Songs = Build84HandDrumsTests
    static func sounds(_ words: String) -> [String] { InstrumentRequest.instruments(in: words).map(\.id) }
    static func hits(_ project: Project) -> Int { Songs.bars(project).values.reduce(0) { $0 + $1.count } }
    static func heard(_ project: Project) -> [String] {
        Set(Compiler.notes(project).map(\.track)).sorted().filter { !project.tracks[$0].mute }.map { project.tracks[$0].studioSound ?? "built-in" }
    }
    /// The sentences on missing instruments, whatever plays.
    static func notes(_ words: String) -> [String] { MissingSounds.notes(in: InstrumentRequest.words(words), playing: Set(InstrumentCatalog.all.map(\.id))) }
    /// An answer with a pop beat on ordinary instruments.
    static let ordinary: BackingPlan = {
        var plan = Songs.answer("pop-four", drums: "kit-rock")
        plan.instruments?.chords = "piano-v2"; plan.instruments?.bass = "bass-finger"
        return plan
    }()

    // MARK: Refused

    /// Every drum and instrument these name is refused.
    static let refusals = [
        "pop song without darbuka, tombak or daf", "поп-песня без дарбуки, томбака и дафа", "поп-песня, не надо дарбуку и томбак", "поп-песня, не нужны томбак и дарбука", "поп-песня, томбак и дарбука не нужны",
        "песня без томбака, дарбуки и бубна", "персидская песня без томбака", "Persian song, no tombak", "ambient, without tombak, daf or riq", "without tombak, daf and riq", "no sitar, tabla or oud", "no sitar, tabla, or oud",
        "folk song, avoid tabla", "folk song, anything but tabla", "фолк-песня, никаких таблы и дарбуки", "Indian raga, no tabla", "фолк-песня без ситара и таблы", "folk song without tabla, sitar or flute", "фолк-песня без ситара, таблы и флейты",
        "рок-песня без кануна, уда и ситара", "поп-песня без конг и бонго", "pop song, no congas or bongos", "песня без индийской таблы, ситара", "ни таблы, ни ситара",
        "folk song w/o tabla", "folk song, leave out the tabla", "folk song, leave the tabla out", "folk song, tabla: no", "folk song sans sitar or tabla", "omit the sitar and the tabla", "фолк-песня, исключи таблу",
        "фолк-песня без таблы, бубенцов и ситара", "фолк-песня, томбак, дарбука и бубен не нужны", "folk song, no hand drums", "поп-песня без ручной перкуссии", "folk song, rather acoustic than a tabla",
    ]
    @Test func whatIsRefusedIsNotRead() {
        for words in Self.refusals {
            #expect(Self.sounds(words).isEmpty && HandDrums.named(in: words).isEmpty && !HandDrums.asksForTabla(words) && Self.notes(words).isEmpty, "\(words): \(Self.sounds(words)) \(Self.notes(words))")
        }
    }

    /// A refusal ends where the words want something again.
    @Test(arguments: [
        ("без ударных и хэндпан", ["hang"]), ("без барабанов, гитара и флейта", ["steel-guitar", "concert-flute"]), ("без томбака, но с дарбукой", ["kit-frame-drums"]), ("no tabla, a sitar and a flute", ["strumstick", "concert-flute"]),
        ("no drums, handpan and flute", ["hang", "concert-flute"]), ("no guitar, piano or violin, just a cello", ["cellos"]), ("без гитары, пианино и скрипка", ["piano-v2", "violins"]),
        ("no kanun or oud, a flute", ["concert-flute"]), ("не надо дарбуку и томбак, нужна флейта", ["concert-flute"]), ("ничего, кроме таблы", ["kit-tabla"]), ("nothing but a tabla", ["kit-tabla"]), ("no drums except a tabla", ["kit-tabla"]),
        ("cello without oud, kanun and ney", ["cellos"]), ("рок, не нужны гитара и скрипка, флейта", ["concert-flute"]), ("рок, гитара и скрипка не нужны, флейта", ["concert-flute"]), ("не используй пианино, бас и кларнет", []),
        ("Хэндпан. Маримба, флейта и струнные не нужны.", ["hang"]), ("маримба, флейта и струнные не нужны, хэндпан", ["hang"]), ("без медных духовых и хэндпана, флейта", ["concert-flute"]), ("не джаз, бас и пианино", ["piano-v2"]),
        ("без электрогитары с дисторшном и арфы, пианино", ["piano-v2"]), ("электрогитара с дисторшном не нужна, флейта", ["concert-flute"]), ("без дисторшн баса и арфы, пианино", ["piano-v2"]), ("no drums, cello and piano", ["cellos", "piano-v2"]), ("хэндпан, бас и барабаны не нужны", ["hang"]), ("виолончель, но не с гитарой, а со скрипкой", ["cellos", "violins"]),
        ("don't forget the tabla", ["kit-tabla"]), ("не надо убирать таблу", ["kit-tabla"]), ("don't skip the flute", ["concert-flute"]), ("не только флейта", ["concert-flute"]),
        // One in the place of another.
        ("a cello instead of a piano", ["cellos"]), ("вместо пианино виолончель", ["cellos"]), ("вместо гитары флейта", ["concert-flute"]), ("flute rather than violin", ["concert-flute"]), ("a harp in place of the piano", ["concert-harp"]),
    ])
    func aRefusalEndsWhereTheWordsWantSomething(_ words: String, _ sounds: [String]) { #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))") }

    /// A list leaves out its styles too, and ends where a wanted instrument stands.
    @Test func refusedStylesNameNoGenre() {
        let refused = ["no harp, R&B, distorted bass or electronic beats, a fretless bass", "handpan, no harp, no R&B, no electronic beats", "хэндпан, не надо арфы, R&B и электронных битов", "handpan without R&B", "хэндпан без рока и электронных битов",
                       "хэндпан, рок не нужен", "handpan, rather than rock", "handpan, no pop, rock or metal", "хэндпан, без рока, баллады и джаза", "no techno, deep house or trap, piano", "no lo-fi, hip-hop or trap, piano", "no drum & bass, house or techno, piano",
                       "без лоу-фая и рока, пианино", "без техно и дип-хауса, пианино", "без самбы, босса-новы и танго, пианино", "не надо арфы, R&B, дисторшн-баса и электронных битов, пианино"]
        for words in refused { #expect(RulesBackingComposer.styleGenre(words) == nil && StyleBand.style(words) == nil, "\(words): \(RulesBackingComposer.positiveGenreWords(words))") }
        for (words, genre) in [("jazz instead of rock", BeatPreset.Genre.jazz), ("вместо рока джаз", .jazz), ("не рок, а джаз", .jazz), ("not only jazz", .jazz), ("no drums, ambient or jazz", .acoustic), ("house, no harp or R&B", .house),
                               ("без рока, акустика", .acoustic), ("без рока, баллада", .acoustic)] {
            #expect(RulesBackingComposer.styleGenre(words) == genre, "\(words): \(RulesBackingComposer.positiveGenreWords(words))")
        }
        #expect(Self.sounds("no pop, acoustic guitar or piano") == ["steel-guitar", "piano-v2"] && Self.sounds("no harp, R&B, distorted bass or electronic beats").isEmpty)
    }

    /// A refused instrument leaves the style beside it and its beat alone: with the name cut out the rest read «рок не надо».
    @Test(arguments: [("рок, не надо гитары, лучше пианино", BeatPreset.Genre.rock, ["piano-v2"]), ("рок, гитара не нужна, нужно пианино", .rock, ["piano-v2"]), ("I do not want any sax in this jazz song, but a piano", .jazz, ["piano-v2"]),
                      ("rock, piano not necessary", .rock, []), ("рок, пианино не нужно, флейта", .rock, ["concert-flute"]), ("no guitar, rock, piano", .rock, ["piano-v2"]), ("рок с арфой только без гитары", .rock, ["concert-harp"]), ("drum-n-bass, guitar is not needed, piano", .dnb, ["piano-v2"]),
                      ("R&B, piano", .rnb, ["piano-v2"]), ("R & B song with a piano", .rnb, ["piano-v2"]), ("без ритм-н-блюза, пианино, рок", .rock, ["piano-v2"]), ("рок, бас с дисторшном", .rock, []), ("rock, distortion-bass", .rock, []), ("rock, exclude piano, synths and strings", .rock, []), ("рок, без гитары", .rock, [])])
    func aRefusedInstrumentLeavesTheStyle(_ words: String, _ genre: BeatPreset.Genre, _ sounds: [String]) {
        #expect(InstrumentRequest.wantsRhythm(words) && RulesBackingComposer.styleGenre(words) == genre && Self.sounds(words) == sounds, "\(words): \(RulesBackingComposer.positiveGenreWords(words)) \(Self.sounds(words))")
    }

    /// The drums at the end of a list are refused with it; what is said of the thing before them is no kind of drums.
    @Test(arguments: ["no synths or drums, jazz, piano", "no pads or drums, piano, jazz", "no electronic sounds or drums, piano", "no harp, distorted bass or drums, piano", "без автотюна и барабанов, пианино, джаз"])
    func theDrumsAtTheEndOfAListAreRefused(_ words: String) throws {
        #expect(InstrumentRequest.refusesRhythm(words) && !InstrumentRequest.wantsRhythm(words), "\(words)")
        for variation in 0..<4 {
            let project = try Songs.song(words, variation: variation, plan: variation < 2 ? nil : Self.ordinary).project
            #expect(Self.hits(project) == 0 && Self.heard(project).contains("piano-v2"), "\(words) v\(variation): \(Self.heard(project))")
        }
    }

    /// The ways people refuse a sound every day, beside "no" and «без», and the same words where they refuse nothing.
    @Test func everydayWordsRefuse() {
        for words in ["lose the piano", "get rid of the piano", "I hate piano", "I can't stand piano", "remove the piano", "take the piano out", "stay away from piano", "piano is not allowed", "piano? no", "with the piano removed", "I'm tired of piano", "piano no"].map({ "jazz with a sax, " + $0 })
            + ["убери пианино", "пианино убрать", "избегай пианино", "откажись от пианино", "пианино тут лишнее", "пианино не нравится", "пианино не люблю", "нет пианино", "чтобы не было пианино", "устал от пианино"].map({ "джаз с саксофоном, " + $0 }) {
            #expect(Self.sounds(words) == ["sax-alto"] && InstrumentRequest.wantsRhythm(words), "\(words): \(Self.sounds(words))")
        }
        for words in ["piano yes, drums no", "piano, drums are unnecessary", "piano, drums should not play", "piano, drums should not be used", "piano, drums and guitar are unnecessary", "remove the drums, the bass and the guitar, piano", "piano, there shouldn't be any drums", "piano, nothing percussive", "piano, forget about the drums", "take out the drums, piano", "piano, no perc", "пианино, ударка не нужна", "пианино, без драмсов",
                      "пианино, барабаны лишние", "пианино, ударные и бас убрать", "пианино, ударные ни к чему", "пианино, не должно быть барабанов", "пианино, чтобы барабанов не было", "пианино, барабанов не будет", "пианино, ни одного барабана",
                      "пианино, ничего ритмичного", "гитара не нужна, барабаны тоже, пианино", "забудь про барабаны, пианино"] {
            #expect(Self.sounds(words) == ["piano-v2"] && InstrumentRequest.refusesRhythm(words), "\(words): \(Self.sounds(words))")
        }
        for words in ["I hate Mondays, piano and drums", "lose yourself, piano and drums", "a song to forget everything, piano and drums", "never lose the piano and the drums", "nothing fancy, piano and drums", "a refrain with piano and drums",
                      "remove everything but piano and drums", "не убирай пианино и барабаны", "барабаны нельзя убирать, пианино", "нет пианино и барабанов, добавь", "ничего лишнего, пианино и барабаны", "чтобы было не скучно, пианино и барабаны"] {
            #expect(Self.sounds(words) == ["piano-v2"] && InstrumentRequest.wantsRhythm(words) && !InstrumentRequest.refusesRhythm(words), "\(words): \(Self.sounds(words))")
        }
        // A verb refuses its list to the "and"; an article or another "and" begins what is wanted.
        for (words, sounds) in [("jazz, featuring trumpet, take out the clarinet, the accordion and the ukulele", ["trumpet"]), ("house, stay away from brass, ukulele and piano, featuring flute", ["concert-flute"]), ("remove the drums and the bass, harp and flute", ["concert-harp", "concert-flute"]),
                                ("I hate drums, a harp and a flute", ["concert-harp", "concert-flute"]), ("убери барабаны, бас и гитару, пианино", ["piano-v2"]), ("a piano you'll never forget", ["piano-v2"]), ("a sax solo to forget", ["sax-alto"])] {
            #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))")
        }
        // "Nothing electronic" is no electronic song and leaves out the synths.
        for words in ["гитара и виолончель, ничего электронного", "guitar and cello, nothing electronic"] {
            #expect(RulesBackingComposer.styleGenre(words) != .house && InstrumentRequest.synthRefusal(words) == .all, "\(words): \(RulesBackingComposer.positiveGenreWords(words))")
        }
    }

    /// How sounds stand to each other, what encourages, an idiom and a trait of a sound refuse no instrument: "soft drums that do not drown the handpan"
    /// had no handpan.
    static let descriptions = [
        "soft drums that do not drown the piano", "drums that don't overpower the piano", "the drums should not cover the piano", "drums not louder than the piano", "drums not over the piano",
        "барабаны не должны заглушать пианино", "тихие барабаны, чтобы не перекрывали пианино", "барабаны, которые не мешают пианино", "барабаны не громче пианино", "пианино не поверх барабанов", "не перегружай барабанами, пианино",
        "don't be afraid of loud drums and piano", "don't worry about the piano, drums matter", "why not add piano and drums", "don't leave the drums out, piano", "don't stop the drums, piano", "not sure about the piano, drums for sure",
        "не бойся громких барабанов, пианино", "не жалей барабанов, пианино", "почему бы не добавить пианино и барабаны", "не помешают барабаны и пианино", "не против пианино и барабанов", "не важно какое пианино, барабаны",
        "I have no drummer, I need drums, piano", "у нас в группе нет барабанщика, нужны барабаны, пианино", "без барабанов никак, пианино",
        "can't live without drums, piano", "not the same without piano and drums", "без барабанов не обойтись, пианино", "не обойтись без пианино и барабанов", "пианино, без барабанов никуда",
        "a song about love and hate with piano and drums", "running away from home, piano and drums", "far away from home piano and drums", "we lose ourselves in the drums and the piano", "nothing beats a good piano and drums",
        "nothing to lose piano and drums", "no frills piano and drums", "no more than piano and drums", "not your usual piano and drums", "forget your troubles with piano and drums", "забудь обо всем пианино и барабаны",
        "the piano should not get lost behind the drums", "without losing the piano, soft drums", "чтобы барабаны не глушили пианино", "барабаны не вместо пианино, а вместе с ним",
        "нет ничего лучше пианино и барабанов", "слов нет, одни эмоции, пианино и барабаны", "без ума от пианино и барабанов", "без остановки играют пианино и барабаны", "никогда не надоест пианино и барабаны",
        "piano with no reverb and drums", "пианино без педали и барабаны", "барабаны без тарелок и пианино", "drums without cymbals, piano",
        "не быстрая мелодия, пианино и барабаны", "не громко, пианино и барабаны", "не громкие барабаны и пианино", "не хочу техно, пианино и барабаны", "чтобы не звучало как техно, пианино и барабаны",
    ]
    @Test func aDescriptionRefusesNothing() {
        for words in Self.descriptions {
            #expect(Self.sounds(words) == ["piano-v2"] && InstrumentRequest.wantsRhythm(words) && !InstrumentRequest.refusesRhythm(words), "\(words): \(Self.sounds(words)) \(InstrumentRequest.wantsRhythm(words))")
        }
        // The same words as adjectives: a kind of drums or guitars is refused as before.
        for words in ["no distracting drums, piano", "без отвлекающих ударных, пианино"] { #expect(!InstrumentRequest.wantsRhythm(words), "\(words)") }
        for words in ["no dominating guitars, piano", "без заглушенных гитар, пианино", "no lower strings, piano", "without lower brass, piano"] { #expect(Self.sounds(words) == ["piano-v2"], "\(words): \(Self.sounds(words))") }
        for words in ["soft drums without overpowering my piano", "тихие барабаны без заглушения пианино"] { #expect(Self.sounds(words) == ["piano-v2"] && InstrumentRequest.wantsRhythm(words), "\(words): \(Self.sounds(words))") }
        // The same words around what is refused.
        for (words, sounds) in [("a flute without breath noise, piano and drums", ["concert-flute", "piano-v2"]), ("не громкая скрипка, пианино", ["violins", "piano-v2"]), ("не громкая скрипка, а флейта", ["concert-flute"]), ("не гитара, пианино и флейта", ["piano-v2", "concert-flute"]),
                                ("мы можем обойтись без барабанов и пианино, флейта", ["concert-flute"]), ("we can do without piano, a flute", ["concert-flute"]), ("piano without cymbals or drums", ["piano-v2"]), ("флейта без шума, пианино и барабанов", ["concert-flute"])] {
            #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))")
        }
        for words in ["мы можем обойтись без барабанов, пианино", "we can do without drums, piano", "drums left out, piano", "piano without cymbals or drums", "пианино без барабанов и тарелок"] { #expect(InstrumentRequest.refusesRhythm(words), "\(words)") }
    }
    @Test(arguments: ["soft drums that do not drown the handpan", "барабаны не должны заглушать хэндпан", "drums not louder than the handpan"])
    func theDrumsLeaveTheHandpanRoom(_ words: String) throws {
        for variation in 0..<4 {
            let project = try Songs.song(words, variation: variation, plan: variation < 2 ? nil : Self.ordinary).project
            #expect(Self.hits(project) > 0 && Self.heard(project).contains("hang"), "\(words) v\(variation): \(Self.heard(project))")
        }
    }

    /// Typed without a comma, a style or an instrument after what is refused is the song's: "no vocals lofi hip hop with piano" was no lo-fi, and "no vocals
    /// jazz piano" had no piano.
    @Test(arguments: [("no vocals lofi hip hop with piano", "lofi"), ("no vocals jazz piano", "jazz"), ("no drums jazz piano", "jazz"), ("no copyright jazz piano", "jazz"), ("no singing just jazz piano", "jazz"), ("no guitar metal with piano", "metal"),
                      ("без вокала джаз с пианино", "jazz"), ("без спешки джаз с пианино", "jazz"), ("без барабанов эмбиент, пианино", "ambient"), ("без гитар рок с пианино", "rock"), ("no vocal jazz, piano", nil), ("no synth pop, piano", nil), ("no rock drums, piano", nil),
                      ("не рок джаз, пианино", nil)])
    func whatFollowsARefusedThingPlays(_ words: String, _ style: String?) { #expect(StyleBand.band(for: words)?.id == style && Self.sounds(words) == ["piano-v2"], "\(words): \(StyleBand.band(for: words)?.id ?? "-") \(Self.sounds(words))") }

    /// The style that weighs more is the song's: "more rock than jazz" had a jazz beat under a rock band.
    @Test(arguments: [("more rock than jazz, piano", "rock"), ("скорее рок, чем джаз, пианино", "rock"), ("less rock, more jazz, piano", "jazz"), ("меньше джаза, больше рока, пианино", "rock"), ("less jazz than rock, piano", "rock"),
                      ("techno but faster than house, piano", "techno"), ("рок не люблю, джаз с пианино", "jazz"), ("more or less jazz, piano", "jazz"), ("any style but jazz, piano", nil)] as [(String, String?)])
    func oneStyleWeighsMoreThanAnother(_ words: String, _ style: String?) {
        #expect(StyleBand.band(for: words)?.id == style && RulesBackingComposer.styleGenre(words)?.rawValue == style && Self.sounds(words) == ["piano-v2"], "\(words): \(StyleBand.band(for: words)?.id ?? "-") \(Self.sounds(words))")
    }

    /// A refusal that stands above a list is said of each of its items, on one line or below each other.
    @Test func aRefusalAboveAListReachesEveryItem() {
        for words in ["folk song. No: tabla, sitar, oud", "Folk song. Avoid: harp, R&B and tabla", "фолк-песня. Без: таблы, ситара, уда", "фолк-песня, не использовать: таблу, пианино", "фолк-песня. Не нужны: таблы, пианино",
                      "Folk song.\nAvoid:\n- harp\n- R&B\n- tabla", "Фолк-песня\nБез:\nтаблы\nуда", "Folk song. Things I do not want in this song: a harp, a tabla", "folk song, exclude instruments: harp, oud",
                      "folk song, no tabla/oud", "folk song without kanun/oud/sitar", "фолк-песня без уда / таблы", "folk song w/out tabla", "folk song, no tabla and/or sitar", "folk song, no tabla, oud, or flute",
                      "Folk song. Tabla: not needed", "фолк-песня. Пианино: не надо, табла: не нужна", "фолк-песня, таблы не должно быть", "фолк-песня, таблы быть не должно", "фолк-песня, исключи пианино и струнные", "фолк-песня, пианино исключить", "Folk song. Excluded: tabla, oud", "фолк-песня, табла исключена",
                      "фолк-песня, любые инструменты за исключением таблы", "folk song free of tabla", "folk song, piano-free", "folk song, no-tabla"] {
            #expect(Self.sounds(words).isEmpty && RulesBackingComposer.styleGenre(words) == nil, "\(words): \(Self.sounds(words)) \(RulesBackingComposer.positiveGenreWords(words))")
        }
        #expect(!InstrumentRequest.wantsRhythm("Инструменты: хэндпан, виолончель. Не нужны: ударные, пианино") && !InstrumentRequest.wantsRhythm("Handpan and flute\nWithout:\n- drums\n- bass"))
        for words in ["Хэндпан. Ударные: не нужны", "Handpan and cello. Drums: not needed", "хэндпан, ударных не должно быть", "handpan, no-drums", "handpan free of drums"] { #expect(!InstrumentRequest.wantsRhythm(words), "\(words)") }
        #expect(InstrumentRequest.wantsRhythm("хэндпан, барабаны не должны быть громкими"))
        // The words after the list, and a colon after what is refused, want something again.
        for (words, sounds) in [("Avoid: tabla, sitar. Handpan and flute", ["hang", "concert-flute"]), ("Avoid:\n- tabla\n- sitar\nHandpan and flute", ["hang", "concert-flute"]), ("Без: таблы, уда\nхэндпан, флейта", ["hang", "concert-flute"]),
                                ("without: drums, piano, instruments: handpan, cello", ["hang", "cellos"]), ("No drums: handpan and flute", ["hang", "concert-flute"]), ("Vocals: no\nInstruments: handpan, flute", ["hang", "concert-flute"]), ("ничего, кроме: хэндпан, флейта", ["hang", "concert-flute"]),
                                ("handpan drums, flute", ["hang", "concert-flute"]),
                                ("Handpan and flute, not needed: drums, piano", ["hang", "concert-flute"]), ("Хэндпан и флейта, не нужны: ударные, пианино", ["hang", "concert-flute"]), ("without other instruments: handpan, flute", ["hang", "concert-flute"]),
                                ("royalty-free music with handpan and flute", ["hang", "concert-flute"]), ("Минус: хэндпан, флейта", ["hang", "concert-flute"]), ("Не спеша: хэндпан и флейта", ["hang", "concert-flute"]),
                                ("Без лишних инструментов: хэндпан и флейта", ["hang", "concert-flute"]), ("Not too loud: handpan and flute", ["hang", "concert-flute"]), ("no drums\nhandpan, flute", ["hang", "concert-flute"])] {
            #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))")
        }
        #expect(RulesBackingComposer.styleGenre("no drums\njazz") == .jazz)
    }

    /// "Handpan/cello/flute", a hashtag and "w/strings" name what they name; a bass and a voice that are refused end where the next instrument begins.
    @Test(arguments: [("handpan/cello/flute", ["hang", "cellos", "concert-flute"]), ("пианино/скрипка", ["piano-v2", "violins"]), ("no drums, handpan/flute", ["hang", "concert-flute"]), ("саз/уд", ["strumstick", "nylon-guitar-v2"]),
                      ("piano w/strings", ["piano-v2", "strings-ensemble"]), ("guitar and/or flute", ["steel-guitar", "concert-flute"]), ("4/4, handpan", ["hang"]), ("Am/G, AC/DC, piano", ["piano-v2"]), ("#handpan #cello", ["hang", "cellos"]),
                      ("cello, no oud, and flute", ["cellos", "concert-flute"]), ("виолончель, без уда, и флейта", ["cellos", "concert-flute"]), ("no drums no bass handpan cello", ["hang", "cellos"]),
                      ("без ударных без баса хэндпан виолончель", ["hang", "cellos"]), ("no vocals piano and violin", ["piano-v2", "violins"]), ("no bass clarinet, a flute", ["concert-flute"]), ("no bass guitar, a flute", ["concert-flute"])])
    func shortFormsAreRead(_ words: String, _ sounds: [String]) { #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))") }

    /// "Without" and its like refuse a list to its end after a wanted instrument; a refused way of playing ends at the comma.
    @Test func aListOfRefusalsEndsWithAnd() {
        #expect(Self.sounds("handpan without drums, bass and synths") == ["hang"] && Self.sounds("handpan, avoid piano, synths and strings") == ["hang"])
        #expect(Self.sounds("avoid busy drums, handpan and piano") == ["hang", "piano-v2"] && Self.sounds("without drums, handpan and flute") == ["hang", "concert-flute"])
        // What «без» reaches past "and" may be a word the library does not know or one that never changes; the refusal before a comma says nothing of the next verb.
        for words in ["без польки и гитары, пианино", "без гитары и рэгги, пианино", "not trip-hop, leave the harp out, piano", "no pop, take the tabla out, piano"] {
            #expect(Self.sounds(words) == ["piano-v2"] && StyleBand.style(words) == nil, "\(words): \(Self.sounds(words)) \(StyleBand.style(words)?.id ?? "-")")
        }
        #expect(Self.sounds("без спешки, гитары и пианино") == ["steel-guitar", "piano-v2"])
    }

    /// The meaning of a word is kept for a long text: the text is read once, however often one song asks for it.
    @Test func aLongListIsReadToItsEnd() {
        let names = ["гитары", "флейты", "скрипки", "арфы", "виолончели", "трубы", "томбака", "дарбуки", "ситара", "таблы", "кануна", "саксофона"]
        let refused = "без " + (0..<12).map { _ in names.joined(separator: ", ") }.joined(separator: ", ") + " и дудука"
        #expect(refused.count > 1000 && Self.sounds(refused).isEmpty, "\(Self.sounds(refused))")
        #expect(Self.sounds(refused + ". Нужны хэндпан и флейта") == ["hang", "concert-flute"])
    }

    /// No refused drum plays in any variation, offline or after an answer, and no note announces one.
    @Test(arguments: ["pop song without darbuka, tombak or daf", "поп-песня без дарбуки, томбака и дафа", "поп-песня, не надо дарбуку и томбак", "персидская песня без томбака", "folk song, anything but tabla", "фолк-песня без ситара, таблы и флейты",
                      "Persian song, no hand drums"])
    func whatIsRefusedDoesNotPlay(_ words: String) throws {
        for variation in 0..<8 {
            let result = try Songs.song(words, variation: variation, packs: variation % 2 == 0 ? [] : Songs.allPacks, plan: variation < 4 ? nil : variation % 2 == 0 ? Self.ordinary : Songs.answer("none"))
            let sounds = Self.heard(result.project)
            // The folk band has a strumstick and a flute of its own.
            let refused = [HandDrums.kitID, HandDrums.tablaID, TanpuraDrone.sound] + (words.contains("ситар") ? ["strumstick"] : []) + (words.contains("флейт") ? ["concert-flute"] : [])
            #expect(Set(sounds).isDisjoint(with: refused), "\(words) v\(variation): \(sounds)")
            #expect(!result.repairs.contains { $0.contains("tombak") || $0.contains("daf") || $0.contains("sitar") }, "\(words) v\(variation): \(result.repairs)")
        }
    }

    /// «Баян» is an accordion again where the tabla beside it is refused.
    @Test func theBayanWithoutATablaIsAnAccordion() {
        #expect(Self.sounds("баян и скрипка, без таблы") == ["accordion", "violins"] && Self.sounds("баян, гитара, без таблы") == ["accordion", "steel-guitar"])
        #expect(Self.sounds("соло табла, баян") == ["kit-tabla"])
    }

    /// The tester's own words: "without a distorted bass" took the bass itself away.
    @Test(arguments: ["безладовый бас, хэндпан, иранский томбак, без перегруженного баса", "fretless bass, handpan, Iranian tombak, NO distorted bass"])
    func aRefusedSoundOfTheBassKeepsTheBass(_ words: String) throws {
        for variation in 0..<8 {
            let result = try Songs.song(words, variation: variation, plan: variation < 5 ? nil : Self.ordinary)
            #expect(Set(Self.heard(result.project)).isSuperset(of: ["bass-flatwound", "hang", HandDrums.kitID]), "\(words) v\(variation): \(Self.heard(result.project))")
            #expect(result.repairs.contains(WholeSongStrings.t("No fretless bass in the library — the flatwound bass plays")), "\(result.repairs)")
        }
    }

    // MARK: Names

    /// A quiet word may open a name; quiet music stays without drums.
    @Test func aNameWithAQuietWordKeepsItsDrums() {
        for words in ["Sleep Token", "в стиле Sleep Token", "Quiet Riot, Cum On Feel The Noize", "как у Quiet Riot", "Sleeping with Sirens", "Silent Hill soundtrack", "саундтрек Silent Hill", "in the style of Sleep Token, heavy"] {
            #expect(NamedMusic.beat(words) == true, "\(words)")
        }
        for words in ["Silent Night, piano", "Quiet Handpan Music", "Quiet Evening, handpan", "A Quiet Place, piano", "Peaceful Piano", "Sleep Music", "quiet piano", "тихая ночь, пианино", "Тихая ночь, пианино", "a quiet Manu Delago piece", "sleep music in the style of Bonobo"] {
            #expect(NamedMusic.beat(words) == false, "\(words)")
        }
    }

    /// Named music that starts quietly has its drums; a lullaby that builds has none.
    @Test func musicThatOnlyStartsQuietlyHasItsDrums() {
        for words in ["Manu Delago, Parasol Peak, хэндпан, духовые: сначала тихо, потом мощно", "Manu Delago, Parasol Peak, handpan, brass, starts quiet and builds to a big climax", "Manu Delago, Parasol Peak, хэндпан, духовые, куплеты тихие, припевы громкие",
                      "начинается тихо, в духе Parasol Peak, хэндпан и духовые", "Parasol Peak by Manu Delago: quiet handpan, loud brass", "в духе Bonobo, концовка тихая"] { #expect(NamedMusic.beat(words) == true, "\(words)") }
        for words in ["тихая пьеса в духе Manu Delago, хэндпан", "a lullaby like Bonobo that builds slowly", "quiet handpan, loud flute", "Manu Delago, meditation, handpan"] { #expect(NamedMusic.beat(words) != true, "\(words)") }
    }

    /// Places, platforms and ordinary words with a capital are nobody's music.
    @Test func aCapitalAloneIsNoName() {
        for words in ["handpan and flute for Instagram Reels", "подложка для Reels: хэндпан и скрипка", "хэндпан и скрипка, ролик для YouTube", "Handpan and violin, Bali", "гитара и флейта, Байкал", "Хэндпан, Флейта, Закат", "Piano, Rain, Window",
                      "Фортепиано и скрипка, Петербург", "a riddle for piano and violin", "piano and cello, Paris", "гитара и скрипка для TikTok", "Handpan and flute for New York Fashion Week", "хэндпан и скрипка для Нижнего Новгорода"] {
            #expect(NamedMusic.beat(words) == nil && !NamedMusic.isNamed(words), "\(words)")
        }
        for words in ["Riddle, handpan and strings", "«Riddle», хэндпан и струнные", "piano and violin, Bonobo", "handpan and flute, Bonobo"] { #expect(NamedMusic.beat(words) == true, "\(words)") }
    }

    /// After "in the style of", «в духе» and «группа» any name counts, however ordinary its first word; a style and a people are none.
    @Test func afterAnIntroductionAnyNameCounts() {
        for words in ["in the style of Coldplay, piano and strings", "в духе Nightwish, пианино и скрипка", "группа Кино, гитара и бас", "in the spirit of Songhoy Blues, guitar", "в духе Lightning Seeds, гитара", "в стиле Мумий Тролль, гитара",
                      "in the style of Slowdive, guitar and strings", "in the style of the band Winter, piano", "в стиле «Весны», гитара", "in the style of U2, guitar"] { #expect(InstrumentRequest.wantsRhythm(words), "\(words)") }
        for words in ["in the style of a waltz, piano and cello", "in the style of Christmas carols, piano and strings", "в духе Нового года, хэндпан и флейта", "in the style of Indian music, handpan and flute", "в стиле минимализма, хэндпан и виолончель"] {
            #expect(!NamedMusic.isNamed(words), "\(words)")
        }
        // «Группа Кино» asks for no film music.
        #expect(StyleHarmony.family(for: "в стиле группы Кино") != .cinematic && StyleHarmony.family(for: "музыка для кино") == .cinematic)
    }

    /// A style word beside a name: the reading of its beat went round in circles until the stack ran out.
    @Test(arguments: ["cinematic violin, John Williams", "soundtrack with cello, Hans Zimmer", "кинематографичная скрипка, Ханс Циммер", "Persian violin, Gorillaz", "film music, piano, Parasol Peak"])
    func aNameBesideAStyleIsRead(_ words: String) {
        #expect(StyleBand.style(words) != nil && RulesBackingComposer.genre(for: words) != .pop, "\(words): \(StyleBand.style(words)?.id ?? "-")")
    }

    /// Named music without a style of its own plays beats that suit its instruments, no pop beat on a rock kit.
    /// (Gorillaz, Coldplay and Nightwish have the style of `NamedMusic.artistStyles`.)
    @Test(arguments: ["piano and violin, Bonobo", "handpan and strings, in the style of Snarky", "в духе Zivert, пианино и скрипка", "группа Кино, акустическая гитара"])
    func aNameWithoutAStylePlaysWhatSuitsItsInstruments(_ words: String) throws {
        for variation in 0..<4 {
            let project = try Songs.song(words, variation: variation).project
            #expect(Self.hits(project) > 100 && !["kit-rock", "kit-lofi", "kit-orchestral"].contains(Songs.kit(project)), "\(words) v\(variation): \(Songs.kit(project) ?? "-")")
            #expect(!Songs.templates(project).contains { $0.contains("pop-") && !$0.hasPrefix("acoustic") }, "\(words) v\(variation): \(Songs.templates(project).sorted())")
        }
    }

    /// The tester's own words: an acoustic song in the manner of Manu Delago had no handpan, and the simple chords to improvise over on a handpan had one.
    @Test func theHandpanOfTheTestersRequests() throws {
        let secret = "современная электро-акустика в духе Anoushka Shankar & Manu Delago, Secret Heart"
        #expect(StyleBand.band(for: secret)?.id == "secret-heart" && StyleBand.band(for: "acoustic song like Manu Delago")?.id == "handpan-band" && StyleBand.band(for: "этно-фьюжн, Parasol Peak")?.id == "handpan-band")
        // Radiohead's own band with acoustic guitars (`StyleBand.exact`).
        #expect(StyleBand.band(for: "acoustic, like Radiohead")?.chords.first == .instrument("steel-guitar"))
        for words in ["Простые аккордовые подложки под импровизацию на хэндпане (например, 75 BPM, C–D–Bm–Em)", "simple chord backing for improvising on a handpan, 75 BPM", "аккорды для игры на хэндпане"] {
            #expect(OwnInstrument.instruments(in: words).map(\.id) == ["hang"] && Self.sounds(words).isEmpty, "\(words): \(Self.sounds(words))")
        }
        #expect(Self.sounds("импровизация на хэндпане") == ["hang"])
        for variation in 0..<8 {
            let project = try Songs.song(secret, variation: variation, plan: variation < 5 ? nil : Songs.answer(variation == 5 ? "none" : "pop-four")).project
            #expect(Self.heard(project).contains("hang") && Songs.kit(project) == HandDrums.tablaID, "v\(variation): \(Self.heard(project))")
        }
    }

    // MARK: Look-alikes

    /// Words that look like a drum or an instrument of the East.
    @Test func lookAlikesNameNoInstrument() {
        for words in ["Arabic drum and bass, 174 bpm", "oriental drum & bass", "Arabic drum'n'bass", "арабский драм-н-бэйс", "Persian drum machine", "в духе Рик и Морти", "песня для Рика", "саундтрек «Рик и Морти»", "Рик Рубин, рок", "саундтрек «Кинг Конг»", "в канун зимы", "канун Рождества",
                      "кора дуба", "таблетка от грусти", "for a string quartet of 12 strings players"] {
            #expect(InstrumentRequest.instruments(in: words).filter { !["strings-ensemble", "violins"].contains($0.id) }.isEmpty && Self.notes(words).isEmpty, "\(words): \(Self.sounds(words)) \(Self.notes(words))")
        }
        #expect(Self.sounds("в канун зимы, пианино") == ["piano-v2"] && Self.sounds("кора дуба, скрипка") == ["violins"] && Self.sounds("песня для Рика, гитара") == ["steel-guitar"] && !Self.sounds("12 string players and a piano").contains("steel-guitar"))
        for words in ["Arabic drum and bass, 174 bpm", "oriental drum & bass", "drum'n'bass", "drum&bass, dark", "арабский драм-н-бейс"] { #expect(RulesBackingComposer.genre(for: words) == .dnb, "\(words)") }
        #expect(RulesBackingComposer.genre(for: "рав-драм и флейта") != .dnb && RulesBackingComposer.genre(for: "стил-драм") != .dnb)
        for words in ["фрейм-драм и флейта", "Arabic drum and bass guitar, oud", "Arabic drum, bass and oud"] { #expect(RulesBackingComposer.genre(for: words) != .dnb && Self.sounds(words).contains("kit-frame-drums"), "\(words)") }
        #expect(GrooveSpec.Reading("саундтрек «Кинг Конг»").kit == nil && GrooveSpec.Reading("конги и гитара").kit == .percussion)
    }

    /// «Ханг драм» is the handpan's Russian name; it played drum and bass. "Handpan drums cello" names the drums too, "handpan drum and bass" a style.
    @Test func aHangDrumIsNoDrumAndBass() {
        for words in ["ханг драм и виолончель", "ханг-драм, виолончель", "хэнг драм и виолончель", "хендпан драм, виолончель", "hand pan drum and cello", "hang drum, cello", "хэндпан барабан и виолончель"] {
            #expect(Self.sounds(words) == ["hang", "cellos"] && !InstrumentRequest.wantsRhythm(words) && StyleBand.band(for: words)?.id != "dnb" && RulesBackingComposer.styleGenre(words) != .dnb, "\(words): \(Self.sounds(words)) \(StyleBand.band(for: words)?.id ?? "-")")
        }
        for words in ["handpan drums cello", "хэндпан барабаны виолончель", "hand pan, drums, cello"] { #expect(Self.sounds(words) == ["hang", "cellos"] && InstrumentRequest.wantsRhythm(words), "\(words): \(Self.sounds(words))") }
        for words in ["handpan drum & bass, cello", "хэндпан драм-н-бейс, виолончель", "ханг драм н бейс, виолончель"] {
            #expect(Self.sounds(words) == ["hang", "cellos"] && InstrumentRequest.wantsRhythm(words) && RulesBackingComposer.styleGenre(words) == .dnb, "\(words): \(Self.sounds(words))")
        }
        #expect(Self.sounds("без ханг драма, виолончель") == ["cellos"] && Self.sounds("ханг драм не нужен, виолончель") == ["cellos"])
    }

    /// The musician's own handpan stays out of the song: it was put under the player's hands. "No bass drum" leaves the drums and the bass.
    @Test func theOneAccompaniedIsTheMusicians() {
        for words in ["подыграй моему хэндпану: виолончель и бас", "подыграй хэндпану виолончелью", "accompany my handpan with a cello", "мой хэндпан в ре миноре, нужен аккомпанемент: виолончель", "my handpan is in D minor, need a backing track with cello",
                      "у меня хэндпан, нужен аккомпанемент: виолончель", "у меня есть хэндпан, нужна подложка с виолончелью", "I have a handpan and need a backing track with cello"] { #expect(Self.sounds(words) == ["cellos"], "\(words): \(Self.sounds(words))") }
        for words in ["подыграй мне на хэндпане и виолончели", "accompany the handpan with a cello", "my handpan and cello song", "a backing track with my handpan and cello", "моя песня с хэндпаном и виолончелью", "пусть хэндпан подыграет виолончели"] {
            #expect(Self.sounds(words) == ["hang", "cellos"], "\(words): \(Self.sounds(words))")
        }
        #expect(InstrumentRequest.wantsRhythm("no bass drum, piano and drums") && !InstrumentRequest.refusesRhythm("without the bass drum, piano and drums"))
    }

    /// A word that describes the musician's instrument, or its tuning, hid whose it is: the song played «мой новый хэндпан» itself.
    @Test func aDescribedInstrumentIsTheMusiciansToo() {
        for words in ["backing for my D Kurd handpan with cello", "backing track for my beautiful old handpan, cello", "backing for my F# Low Pygmy handpan, cello", "подложка под мой новый хэндпан, виолончель", "подложка для моего любимого хэндпана: виолончель",
                      "у меня новый хэндпан, нужна подложка с виолончелью", "буду играть на своём новом хэндпане, нужна виолончель", "I'm a handpan player, make me a warm backing with cello", "I am a handpan player, cello and soft percussion",
                      "я хэндпанист, нужна подложка с виолончелью", "для хэндпаниста: виолончель", "groove for handpan improvisation with cello"] { #expect(Self.sounds(words) == ["cellos"], "\(words): \(Self.sounds(words))") }
        for (words, id) in [("минус для моей старой скрипки", "violins"), ("backing track for my jazz guitar", "steel-guitar"), ("as a sax player I need a jazz backing", "sax-alto"), ("играю на старом пианино, нужен фон", "piano-v2")] {
            #expect(OwnInstrument.instruments(in: words).map(\.id) == [id], "\(words)")
        }
        // Two players at once; a song for a duo is played by it.
        for words in ["a backing track for a duo of handpan and flute", "подложка для дуэта хэндпана и флейты"] { #expect(Set(OwnInstrument.instruments(in: words).map(\.id)) == ["hang", "concert-flute"], "\(words)") }
        #expect(Self.sounds("песня для дуэта гитары и скрипки") == ["steel-guitar", "violins"] && Self.sounds("music for a duo of handpan and flute") == ["hang", "concert-flute"])
        // Somebody the song is for, and a kind of player in the band, play nothing over it.
        for words in ["песня для моей любимой хэндпан и виолончель", "песня для моего лучшего друга хэндпан и виолончель", "a lullaby for my daughter handpan and cello", "music for my yoga class handpan and cello", "подложка с моим старым хэндпаном и виолончелью",
                      "handpan improvisation with a cello", "a soft handpan and a warm cello", "handpan player and cello"] { #expect(Self.sounds(words) == ["hang", "cellos"], "\(words): \(Self.sounds(words))") }
    }

    /// The library records some instruments in more than one kind; the words beside the name say which.
    @Test(arguments: [
        ("труба с сурдиной и пианино", ["trumpet-muted", "piano-v2"]), ("trumpet with a mute, piano", ["trumpet-muted", "piano-v2"]), ("труба и пианино", ["trumpet", "piano-v2"]),
        ("виолончель соло и пианино", ["cello-solo", "piano-v2"]), ("соло на виолончели, пианино", ["cello-solo", "piano-v2"]), ("сольная скрипка и бас", ["violin-solo"]), ("solo cello and piano", ["cello-solo", "piano-v2"]),
        ("скрипка и пианино", ["violins", "piano-v2"]), ("скрипка, соло на пианино", ["violins", "piano-v2"]), ("кельтская арфа и флейта", ["folk-harp", "concert-flute"]), ("celtic harp and flute", ["folk-harp", "concert-flute"]),
        ("джазовая гитара и пианино", ["archtop-guitar", "piano-v2"]), ("jazz guitar and piano", ["archtop-guitar", "piano-v2"]), ("jazz, guitar and piano", ["steel-guitar", "piano-v2"]), ("джаз с гитарой", ["steel-guitar"]),
        ("jazz, acoustic guitar", ["steel-guitar"]), ("полуакустическая гитара и бас", ["hollowbody-guitar"]), ("palm-muted guitar and drums", ["electric-muted"]), ("muted acoustic guitar, flute", ["steel-guitar", "concert-flute"]),
        ("honky-tonk piano and bass", ["honky-tonk"]), ("honky tonk piano, country", ["honky-tonk"]), ("расстроенное пианино", ["honky-tonk"]), ("сопрано-саксофон и пианино", ["saxello", "piano-v2"]), ("soprano sax and piano", ["saxello", "piano-v2"]),
        ("электроорган и флейта", ["organ-drawbar", "concert-flute"]), ("orchestral percussion and flute", ["kit-orchestral", "concert-flute"]), ("оркестровые ударные и флейта", ["kit-orchestral", "concert-flute"]),
    ])
    func theWordsSayWhichKind(_ words: String, _ sounds: [String]) { #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))") }

    /// Names of two words that read as their second one, or as nothing: «бас гитара» was an acoustic guitar, "a thumb piano" a piano, "a horn section" one French horn, and
    /// "an electric bass guitar" brought a second guitar.
    @Test(arguments: [
        ("бас гитара и барабаны", ["bass-finger"]), ("басовая гитара, пианино", ["bass-finger", "piano-v2"]), ("an electric bass guitar and a flute", ["bass-finger", "concert-flute"]), ("string bass and piano", ["upright-pizz", "piano-v2"]),
        ("jazz, contrabass and drums", ["upright-pizz"]), ("электрическая гитара и барабаны", ["electric-clean"]), ("clean guitar and flute", ["electric-clean", "concert-flute"]), ("чистая гитара и флейта", ["electric-clean", "concert-flute"]),
        ("stratocaster and bass", ["electric-clean"]), ("rhythm guitar and flute", ["steel-guitar", "concert-flute"]), ("электрическое пианино и флейта", ["rhodes", "concert-flute"]), ("rhodes piano and flute", ["rhodes", "concert-flute"]),
        ("baby grand piano and cello", ["grand-steinway", "cellos"]), ("saloon piano and banjo", ["honky-tonk", "banjo"]), ("фоно и скрипка", ["piano-v2", "violins"]), ("pno and violin", ["piano-v2", "violins"]),
        ("thumb piano and flute", ["kalimba", "concert-flute"]), ("pipe organ and flute", ["organ-church", "concert-flute"]), ("organ in a church", ["organ-church"]), ("губная гармоника и гитара", ["harmonica", "steel-guitar"]), ("blues harp and guitar", ["harmonica", "steel-guitar"]),
        ("a horn section and a guitar", ["brass-section", "steel-guitar"]), ("piano and french horn", ["piano-v2", "french-horn"]), ("теноровый саксофон и пианино", ["sax-tenor", "piano-v2"]), ("саксофон тенор и пианино", ["sax-tenor", "piano-v2"]), ("bari sax and drums", ["sax-baritone"]),
        ("приглушенная труба и пианино", ["trumpet-muted", "piano-v2"]), ("piccolo flute and piano", ["piccolo", "piano-v2"]), ("флейта-пикколо и пианино", ["piccolo", "piano-v2"]), ("staccato strings and piano", ["strings-spiccato", "piano-v2"]),
        ("kettle drums and strings", ["timpani", "strings-ensemble"]), ("hand bells and harp", ["hand-chimes", "concert-harp"]), ("стальной барабан и гитара", ["steel-pan", "steel-guitar"]), ("электроскрипка и пианино", ["violins", "piano-v2"]), ("укулелька и флейта", ["ukulele", "concert-flute"]),
        // The same words side by side, and no name.
        ("без баса гитара", ["steel-guitar"]), ("бас, гитара и барабаны", ["steel-guitar"]), ("strings and bass", ["strings-ensemble"]), ("fingerstyle guitar and piano", ["steel-guitar", "piano-v2"]),
    ])
    func namesOfTwoWords(_ words: String, _ sounds: [String]) { #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))") }

    /// They are refused whole, and the list after them goes on: "no string orchestra" kept the orchestra, "no string section or harp" the harp, and "no rhythm guitar" both the guitar and no beat.
    @Test func aNameOfTwoWordsIsRefusedWhole() {
        for words in ["no string orchestra, handpan and drums", "handpan and drums without tubular bells", "handpan, no string section or harp, drums", "handpan, no string quartet or harp, drums", "handpan, no brass section or harp, drums", "handpan, no wind section or harp, drums",
                      "handpan, no 808 bass or harp, drums", "handpan, no guitar solo or harp, drums", "no horn section, handpan and drums", "no rhythm guitar, handpan and drums", "no rhythm electric guitar, handpan and drums", "no talking drum, handpan and drums",
                      "хэндпан, без трубчатых колоколов и арфы, барабаны", "хэндпан, без струнной секции и арфы, барабаны", "хэндпан, без струнного квартета и арфы, барабаны", "хэндпан, без гитарного соло и арфы, барабаны", "хэндпан, без басовой линии и арфы, барабаны",
                      "без струнного оркестра, хэндпан и барабаны", "без ритм гитары, хэндпан и барабаны", "без язычкового барабана, хэндпан и барабаны"] {
            #expect(Self.sounds(words) == ["hang"] && InstrumentRequest.asksForBeat(words) && !InstrumentRequest.refusesRhythm(words) && StyleBand.band(for: words)?.id == "acoustic", "\(words): \(Self.sounds(words)) \(StyleBand.band(for: words)?.id ?? "-")")
        }
        #expect(!InstrumentRequest.asksForBeat("rhythm guitar and flute") && !InstrumentRequest.asksForBeat("ритм гитара и флейта"))
        // After a solo a bare "and" goes on with what plays.
        for words in ["no guitar solo and piano", "no solo and piano", "без баса и соло пианино"] { #expect(Self.sounds(words) == ["piano-v2"], "\(words): \(Self.sounds(words))") }
    }

    /// "Guitar without distortion and piano" was a distorted guitar and no piano, and "rock, guitar without distortion, organ" had no guitar in every second song.
    @Test func aGuitarWithoutDistortionIsAGuitar() throws {
        for (words, sounds) in [("guitar without distortion and piano", ["steel-guitar", "piano-v2"]), ("гитара без дисторшна и пианино", ["steel-guitar", "piano-v2"]), ("electric guitar without distortion, flute", ["electric-clean", "concert-flute"]),
                                ("не перегруженная гитара и барабаны", ["electric-clean"]), ("non-distorted guitar and drums", ["electric-clean"]), ("guitar without effects and flute", ["steel-guitar", "concert-flute"]), ("пианино без эффектов и скрипка", ["piano-v2", "violins"]),
                                ("guitar without distortion or piano", ["steel-guitar"]), ("гитара без дисторшна и арфы", ["steel-guitar"]), ("пианино без эффектов и скрипки", ["piano-v2"]), ("гитара без дисторшна, арфы и пианино", ["steel-guitar"])] {
            #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))")
        }
        #expect(InstrumentRequest.asksForBeat("не перегруженная гитара и барабаны") && InstrumentRequest.asksForBeat("guitar with no distortion and drums"))
        for words in ["rock, guitar without distortion, organ", "рок, гитара без дисторшна, орган", "rock, guitar and organ, no distortion", "metal, guitar without distortion", "рок, не перегруженная гитара и барабаны"] {
            for (variation, plan) in [(0, nil), (1, nil), (2, nil), (3, nil), (1, Self.ordinary)] as [(Int, BackingPlan?)] {
                let heard = Self.heard(try Songs.song(words, variation: variation, plan: plan).project)
                #expect(heard.contains("electric-clean") && !heard.contains { $0.contains("crunch") || $0.contains("power") || $0.contains("overdrive") }, "\(words) v\(variation)\(plan == nil ? "" : " after an answer"): \(heard)")
            }
        }
    }

    /// "Palm muted guitars" in metal played a clean muted one, in funk and reggae they are that one.
    @Test func aMutedGuitarFollowsTheStyle() throws {
        for words in ["palm muted guitar, metal", "punk rock, palm mute guitar and bass", "rock with a palm-muted guitar riff", "метал с глушеными гитарами", "funk with muted guitar", "reggae, muted guitar", "metal, clean muted guitar"] {
            for variation in 0..<3 {
                let heard = Self.heard(try Songs.song(words, variation: variation).project), driven = heard.contains { $0.contains("crunch") || $0.contains("power") || $0.contains("overdrive") }
                let isClean = ["funk", "reggae", "clean"].contains { words.contains($0) }
                #expect(driven != isClean && heard.contains("electric-muted") == isClean, "\(words) v\(variation): \(heard)")
            }
        }
    }

    /// A refusal takes out what it names and no more: "no drum breaks" took out the drums, «без медных духовых» the flutes too, "a 12-string guitar is not needed" the strings.
    @Test func aRefusalGoesNoFurtherThanItsName() {
        for words in ["jazz, no drum breaks", "rock, no drum break", "hip-hop, no beat switch", "рок, без барабанных сбивок", "рок без барабанных брейков", "jazz, no percussion break"] {
            #expect(!InstrumentRequest.refusesRhythm(words) && InstrumentRequest.wantsRhythm(words), "\(words)")
        }
        #expect(InstrumentRequest.refusesRhythm("piano, no drum part") && InstrumentRequest.refusesRhythm("piano, no drums or breaks"))
        for (words, out, left) in [("jazz, no harmon mute trumpet", "trumpet-muted", "sax-alto"), ("джаз без медных духовых", "trumpet", "concert-flute"), ("джаз без деревянных духовых", "clarinet", "trumpet"), ("jazz, no upright bass", "contrabass", "bass-finger"),
                                   ("folk, the string bass is not needed", "upright-pizz", "violins"), ("folk, the steel string guitar is not needed", "steel-guitar", "strings-ensemble"), ("folk, no horn section", "trumpet", "concert-flute")] {
            #expect(InstrumentRequest.refuses(out, in: words) && !InstrumentRequest.refuses(left, in: words), "\(words)")
        }
        #expect(!InstrumentRequest.refuses("violins", in: "folk, the 12 string guitar is not needed") && Self.sounds("a piece for 12 string players") == ["strings-ensemble"])
    }

    /// A refusal, and the musician's own, are every kind of it still.
    @Test func aRefusedKindIsEveryKind() {
        for words in ["no jazz guitar, piano", "без джазовой гитары, пианино", "backing for my jazz guitar, piano"] {
            #expect(InstrumentRequest.Refusals(words).covers(InstrumentCatalog.entry("electric-clean")!) || OwnInstrument.kin(in: words).contains("electric-clean"), "\(words)")
        }
        #expect(InstrumentRequest.Refusals("рок без сольной скрипки").covers(InstrumentCatalog.entry("violins")!))
    }

    /// Sleigh bells took the chords from the piano beside them, «бубенцы» the drums and an eastern band; a tanpura by its Russian name was not heard.
    @Test func bellsAndADroneTakeNobodysPlace() throws {
        for words in ["sleigh bells and piano", "бубенцы и пианино"] {
            let project = try Songs.song(words, variation: 1).project
            #expect(project.tracks.first { $0.role == .harmony }?.studioSound == "piano-v2" && Self.heard(project).contains("tex-sleigh-bells"), "\(words): \(Self.heard(project))")
        }
        let christmas = try Songs.song("рождественская песня с бубенцами", variation: 0).project
        #expect(!Self.heard(christmas).contains(HandDrums.kitID) && !Self.heard(christmas).contains("psaltery") && Self.heard(christmas).contains("tex-sleigh-bells"), "\(Self.heard(christmas))")
        let drone = try Songs.song("танпура, флейта и пианино", variation: 1).project
        #expect(Set(Self.heard(drone)).isSuperset(of: [TanpuraDrone.sound, "concert-flute", "piano-v2"]), "\(Self.heard(drone))")
        #expect(!Self.heard(try Songs.song("подложка для моей танпуры, флейта", variation: 1).project).contains(TanpuraDrone.sound))
    }

    /// A gong is struck every eight bars, an ocean drum rolls every two and sleigh bells ring on every beat, on a quiet track of their own. They had the tune, the
    /// chords, or no sound at all.
    @Test(arguments: [("gong and flute", "tex-gong", "concert-flute", 8), ("гонг и хэндпан, медитация", "tex-gong", "hang", 8), ("ocean drum, flute and piano", "tex-ocean-drum", "concert-flute", 2), ("океанский барабан и флейта", "tex-ocean-drum", "concert-flute", 2),
                      ("tingsha and flute", "tex-nepalese-bells", "concert-flute", 4), ("wind chimes and piano", "tex-bell-tree", "piano-v2", 8), ("бубенцы и пианино", "tex-sleigh-bells", "piano-v2", 0.25),
                      ("рождественская песня с бубенчиками, пианино", "tex-sleigh-bells", "piano-v2", 0.25), ("jazz piano with a tanpura", TanpuraDrone.sound, "piano-v2", 0)])
    func aStruckSoundPlaysNoTune(_ words: String, _ sound: String, _ other: String, _ bars: Double) throws {
        for variation in [0, 5] {
            let project = try Songs.song(words, variation: variation, plan: variation == 0 ? nil : Self.ordinary).project
            let track = try #require(project.tracks.firstIndex { $0.studioSound == sound }, "\(words) v\(variation): \(Self.heard(project))"), played = Compiler.notes(project).filter { $0.track == track }
            #expect(project.tracks[track].role == .melody && Self.heard(project).contains(other), "\(words) v\(variation): \(Self.heard(project))")
            // The song's last bar holds its last chord: nothing is struck after its first beat.
            if bars > 0 { #expect(played.count == project.sections.reduce(0) { $0 + Int((Double($1.length) / (bars * Double(barTicks))).rounded(.up)) } - (bars < 1 ? 3 : 0), "\(words) v\(variation): \(played.count)") }
            else { #expect(Set(played.map(\.pitch)) == [48 + project.keyRoot] && played.count > 4, "\(words) v\(variation): \(Set(played.map(\.pitch)))") }
        }
        #expect(InstrumentRequest.plan(words)?.chords != sound && InstrumentRequest.plan(words)?.melody != sound)
    }

    @Test func aGongIsRefusedAloneOrAtTheStart() throws {
        for (words, sound) in [("only a gong", "tex-gong"), ("только танпура", TanpuraDrone.sound)] { #expect(Self.heard(try Songs.song(words, variation: 1).project) == [sound], "\(words)") }
        // Beside a solo tabla it hums one note at a time: it had the chords, three whole drones at once.
        for words in ["solo tabla with tanpura", "соло табла с танпурой, медленно", "only a tanpura"] {
            let project = try Songs.song(words, variation: 1).project, track = try #require(project.tracks.firstIndex { $0.studioSound == TanpuraDrone.sound }, "\(words): \(Self.heard(project))")
            let played = Compiler.notes(project).filter { $0.track == track }
            #expect(Self.heard(project).allSatisfy { [TanpuraDrone.sound, HandDrums.tablaID].contains($0) } && Set(played.map(\.pitch)) == [48 + project.keyRoot] && Set(played.map(\.tick)).count == played.count, "\(words): \(Self.heard(project))")
        }
        // It points to the band it belongs to: "bansuri and tanpura" had an electric guitar and a vintage bass. The bansuri alone does not (the tester plays one).
        for words in ["bansuri and tanpura", "танпура и флейта"] { #expect(StyleBand.band(for: words)?.id == "indian", "\(words)") }
        for words in ["handpan and bansuri", "jazz with a tanpura", "ambient with a tanpura", "piano without tanpura"] { #expect(StyleBand.band(for: words)?.id != "indian", "\(words)") }
        for words in ["no gong, flute and piano", "без гонга, флейта и пианино", "backing for my gong, flute"] { #expect(!Self.heard(try Songs.song(words, variation: 1).project).contains("tex-gong"), "\(words)") }
        #expect(IntroLead.parse("start with a gong, then a rock band") == nil && IntroLead.parse("start with a flute, then a rock band") != nil)
        // An edit adds the same strikes, no tune: one in these four bars.
        for (text, sound) in [("add a gong", "tex-gong"), ("добавь танпуру", TanpuraDrone.sound)] {
            guard case .ready(let edited, let rows, _, _) = BarEditPlanner.local(text, project: Project.demo(), bars: 0...3) else { Issue.record("\(text)"); continue }
            let track = try #require(edited.tracks.firstIndex { $0.studioSound == sound }, "\(text): \(rows)"), played = Compiler.notes(edited).filter { $0.track == track }
            #expect(!played.isEmpty && Set(played.map(\.pitch)).count == 1 && (sound != "tex-gong" || played.count == 1), "\(text): \(played.map(\.pitch))")
        }
    }

    /// The same words where they do name one.
    @Test(arguments: [
        ("хэндпан и рик", "kit-frame-drums"), ("рик и дарбука", "kit-frame-drums"), ("соло на рике", "kit-frame-drums"), ("конги и гитара", "kit-hand-percussion"), ("канун и скрипка", "psaltery"), ("кора и флейта", "folk-harp"),
        ("12-string guitar and flute", "steel-guitar"), ("хэндпан и уду", "kit-frame-drums"), ("хэндпан к уду", "nylon-guitar-v2"), ("Arabic drums and strings", "kit-frame-drums"),
        ("frame-drum and flute", "kit-frame-drums"), ("framedrum and flute", "kit-frame-drums"), ("goblet-drum and oud", "kit-frame-drums"), ("фреймдрам и флейта", "kit-frame-drums"), ("рамный барабан и флейта", "kit-frame-drums"), ("фрейм-драм и флейта", "kit-frame-drums"),
        ("бубен и гитара", "kit-frame-drums"), ("dombak and santur", "kit-frame-drums"), ("toubeleki and bouzouki", "kit-frame-drums"), ("hand pan and cello", "hang"), ("hangdrum and cello", "hang"), ("hand-pan and cello", "hang"), ("хэнд пан и виолончель", "hang"), ("пантам и виолончель", "hang"), ("pantam and cello", "hang"),
        ("хендпен и виолончель", "hang"), ("хэндпэн и скрипка", "hang"), ("rav vast and cello", "hang"), ("рав-драм и флейта", "hang"), ("cajón and guitar", "kit-cajon"), ("djembé and kora", "kit-african"),
        ("darbukka and oud", "kit-frame-drums"), ("tumbak and santur", "kit-frame-drums"), ("hand drums and flute", "kit-frame-drums"), ("ручные барабаны и флейта", "kit-frame-drums"),
        ("ручная перкуссия и гитара", "kit-hand-percussion"), ("handpan and maracas", "kit-hand-percussion"), ("африканские барабаны и кора", "kit-african"), ("african percussion, marimba", "kit-african"),
        ("handpan and viola", "violas"), ("хэндпан и альт", "violas"), ("струнное трио: скрипка, альт и виолончель", "violas"), ("альт саксофон и пианино", "sax-alto"), ("туба и труба", "tuba"),
        ("electric gtr and strings", "electric-clean"), ("пианинко и струнные", "piano-v2"), ("blues with a hammond", "organ-drawbar"), ("скрипочка и пианино", "violins"), ("e-piano and flute", "rhodes"), ("steel drums and guitar", "steel-pan"), ("steelpan, calypso", "steel-pan"), ("стил-драм и гитара", "steel-pan"), ("crystal bowls and handpan", "hand-chimes"), ("glass harmonica and flute", "tex-wine-glasses"), ("glass harp and flute", "tex-wine-glasses"), ("поющие бокалы и флейта", "tex-wine-glasses"), ("стеклянная гармоника и флейта", "tex-wine-glasses"), ("хрустальные чаши и хэндпан", "hand-chimes"),
    ])
    func theyAreReadWhereTheyNameOne(_ words: String, _ sound: String) { #expect(Self.sounds(words).contains(sound), "\(words): \(Self.sounds(words))") }

    /// «Ней» is the Persian flute, and "her" after a preposition.
    @Test func theNeyIsNoPronoun() {
        #expect(Self.sounds("сантур, ней, даф") == ["psaltery", "concert-flute", "kit-frame-drums"] && Self.sounds("томбак и ней").contains("concert-flute") && Self.notes("ней и уд").count == 2)
        for words in ["песня о ней, пианино", "песня о нем и ней, пианино", "музыка про любовь к ней, пианино"] { #expect(Self.sounds(words) == ["piano-v2"] && Self.notes(words).isEmpty, "\(words): \(Self.sounds(words))") }
        #expect(Self.sounds("вместе с ней флейта") == ["concert-flute"] && Self.notes("вместе с ней флейта").isEmpty)
    }

    /// However a name is spelled, the same band plays.
    @Test func anotherSpellingHasTheSameBand() {
        for (names, rest) in [(["handpan", "hand pan", "hand-pan", "hangdrum", "хэндпан", "хэнд пан", "хендпен"], " and cello"), (["frame drum", "frame-drum", "framedrum", "фрейм-драм", "фреймдрам", "рамный барабан", "рамочный барабан"], ", flute"),
                              (["drum and bass", "drum & bass", "drum&bass", "drum'n'bass", "drum n bass", "dnb", "D&B", "d'n'b", "drum-n-bass", "драм-н-бейс", "днб"], ", 174 bpm"), (["lo-fi", "lofi", "лоу-фай", "лоуфай", "ло-фай", "лофай"], ", flute"), (["trap", "трэп", "трап"], ", flute"),
                              (["synthwave", "synth wave", "retrowave", "синтвейв", "синт-вейв", "ретровейв"], ", flute"), (["R&B", "R & B", "r'n'b", "R’n’B", "rnb", "ар-н-би", "арэнби", "арнби", "R and B", "rhythm and blues", "rhythm & blues", "рнб", "р-н-б", "ритм-н-блюз"], ", flute"), (["bossa nova", "босса-нова", "босанова"], ", flute"), (["reggae", "регги", "реггей"], ", flute"),
                              (["ambient", "эмбиент", "амбиэнт", "нью эйдж"], ", flute"), (["meditation music", "медитативная музыка", "music for yoga", "музыка для сна"], ", flute"), (["jungle music", "джангл"], ", flute"), (["folk", "народная музыка", "русская народная песня"], ", flute"), (["wind quintet", "woodwind quintet", "духовой квинтет"], ""), (["boom bap", "бум-бэп", "бум бап", "бумбэп"], ", flute")] {
            let bands = names.map { StyleBand.band(for: $0 + rest)?.id }
            #expect(bands[0] != nil && Set(bands).count == 1, "\(names): \(bands.map { $0 ?? "-" })")
            let beats = names.map { InstrumentRequest.wantsRhythm($0 + rest) }
            #expect(Set(beats).count == 1, "\(names): \(beats)")
        }
    }

    /// "No rhythm and blues" refused the beat, and «без гитары и ритм-н-блюза» wanted the style.
    @Test func rhythmAndBluesIsOneStyle() {
        for words in ["no rhythm and blues, piano and drums", "NO rhythm & blues, NO harp, piano and drums", "без гитары и ритм-н-блюза, пианино и барабаны", "пианино и барабаны, без рнб", "piano and drums, no R and B"] {
            #expect(RulesBackingComposer.styleGenre(words) == nil && StyleBand.style(words) == nil && InstrumentRequest.asksForBeat(words), "\(words): \(StyleBand.band(for: words)?.id ?? "-")")
        }
        #expect(!InstrumentRequest.asksForBeat("rhythm and blues, sax"))
    }

    /// A tabla, a tanpura and a string quartet have a music of their own, and are guests in another: "tabla, jazz" was an Indian band, "jazz with tabla" a jazz one.
    @Test func aGuestLeavesTheStyle() {
        for (words, style) in [("tabla, jazz", "jazz"), ("табла, джаз", "jazz"), ("string quartet, rock", "rock"), ("струнный квартет, рок", "rock"), ("calm tabla for meditation", "indian"), ("табла, этно", "indian"), ("indian tabla", "indian"), ("an epic tabla", "indian"),
                               ("tanpura, jazz", "jazz"), ("танпура, хаус", "house"), ("cinematic with a tanpura", "cinematic"), ("tanpura and flute", "indian"), ("string quartet", "classical"), ("string quartet, a slow ballad", "classical"), ("классика", "classical"), ("классика рока", "rock")] {
            #expect(StyleBand.band(for: words)?.id == style, "\(words): \(StyleBand.band(for: words)?.id ?? "-")")
        }
    }

    /// "Sleep music" was quiet, «музыка для сна», "music for yoga" and "spa music" had a rock kit.
    @Test func musicForSleepAndYogaIsQuiet() throws {
        for words in ["музыка для сна", "music for yoga", "музыка для йоги", "spa music", "музыка для релаксации", "handpan and flute, before sleep", "хэндпан и флейта, перед сном"] {
            for variation in [0, 3, 5] {
                let project = try Songs.song(words, variation: variation).project
                #expect(Self.hits(project) == 0, "\(words) v\(variation): \(Self.heard(project))")
            }
        }
        for words in ["yoga flow with drums", "йога, хэндпан и барабаны", "Треугольный сон", "сны о море, рок"] { #expect(Self.hits(try Songs.song(words, variation: 0).project) > 0, "\(words)") }
    }

    // MARK: Typed edits

    /// A shaker, congas and bongos are parts of the beat in an edit: these replaced the song's whole kit and asked nobody.
    @Test(arguments: ["make the shaker quieter", "louder shaker", "the shaker is too loud", "add a shaker", "make the drums softer, add bongos", "more shaker in the verse", "shaker on every eighth note", "quieter hi-hat and shaker",
                      "сделай шейкер тише", "шейкер громче", "больше шейкера", "добавь конги", "добавь шейкер в припев", "добавь шейкер к барабанам", "шейкер на каждую восьмую",
                      "make the cajon quieter", "табла громче", "бубен тише", "убери бубен", "add a tambourine", "добавь тамбурин", "тамбурин тише", "add maracas", "add castanets", "добавь кастаньеты", "add timbales", "маракасы громче", "make the hand drums quieter"])
    func anEditOfAShakerKeepsTheKit(_ text: String) throws {
        let project = Project.demo()
        #expect(SongEditParser.instrumentActions(text, project: project).isEmpty && SongEditParser.instrumentActions(text, project: project, newTracks: true).isEmpty, "\(text)")
        if case .ready(let edited, let rows, _, _) = BarEditPlanner.local(text, project: project, bars: 0...3) { #expect(Songs.kit(edited) == Songs.kit(project), "\(text): \(rows)") }
        // Without Claude the bars keep their beat too.
        #expect(BarWords.plan(text, project: project, bars: 0...3)?.actions.contains { $0.kind == "setRhythm" || $0.kind == "setKit" } != true, "\(text)")
    }

    /// An instrument and how loud it is choose no sound: the bar editor added a second violin after "the violin is too loud".
    @Test(arguments: ["the violin is too loud", "make the viola a bit quieter", "piano louder", "скрипка тише", "сделай альт чуть громче", "the steel drums are too loud", "туба громче", "make the piano quieter and add a cello",
                      "the violin should not be louder than the piano", "make the violin not so loud", "скрипка не громче пианино", "сделай скрипку не такой громкой",
                      "the violin louder in the chorus", "make the violin quieter in bars 1-4", "аккордеон громче в припеве", "скрипка тише во втором куплете", "сделай скрипку громче в конце", "violin and cello louder in the bridge",
                      "скрипка громче, добавь флейту", "turn down the piano", "turn the violin up a bit", "piano volume down", "raise the strings", "boost the cello", "violin up, piano down", "make the electric bass guitar quieter", "make the horn section louder",
                      "сделай бас гитару громче", "приглуши трубу", "прибавь скрипку", "опусти скрипку", "подними громкость пианино", "громкость скрипки побольше"])
    func aVolumeEditAddsNoInstrument(_ text: String) {
        let project = Project.demo()
        #expect(SongEditParser.instrumentActions(text, project: project).isEmpty && SongEditParser.instrumentActions(text, project: project, newTracks: true).isEmpty, "\(text)")
        if case .ready(_, let rows, _, _) = BarEditPlanner.local(text, project: project, bars: 0...3) { Issue.record("\(text): \(rows)") }
        // In the Assistant these words stay with the mix.
        if !["add", "добав", " in ", " в "," во "].contains(where: text.contains) { #expect(AssistantRoute.route(text, project: project, selectedSectionID: nil) == .claudeMix, "\(text)") }
    }
    @Test func aLouderInstrumentIsStillAdded() {
        #expect(SongEditParser.instrumentActions("add a violin and a louder flute", project: Project.demo()).count == 2 && SongEditParser.instrumentActions("add a louder violin in the chorus", project: Project.demo()).count == 1)
        for (text, sound) in [("add a muted trumpet", "trumpet-muted"), ("добавь приглушенную трубу", "trumpet-muted"), ("replace the guitar with a rhodes piano", "rhodes"), ("a baby grand piano instead of the guitar", "grand-steinway"), ("добавь бас гитару", "bass-finger"), ("add a horn section", "brass-section")] {
            let actions = SongEditParser.instrumentActions(text, project: Project.demo())
            #expect(actions.count == 1 && actions[0].value.hasSuffix(" " + sound), "\(text): \(actions)")
        }
    }

    /// "Turn off the piano", «выруби скрипку», "take the violin out in the chorus" and "less piano" brought a second one.
    @Test(arguments: ["turn off the piano", "turn the piano off", "piano off", "switch the strings off please", "disable the violin", "take the violin out in the chorus", "turn the piano off in the chorus", "take the electric guitar out in the verse",
                      "выруби скрипку", "вырубите пианино", "less piano", "a little less violin in the chorus", "поменьше пианино", "чуть меньше скрипки", "less piano, more violin", "add a flute, less piano"])
    func takingAnInstrumentOutAddsNone(_ text: String) {
        let project = Project.demo()
        #expect(SongEditParser.instrumentActions(text, project: project).isEmpty && SongEditParser.instrumentActions(text, project: project, newTracks: true).isEmpty, "\(text)")
        if case .ready(_, let rows, _, _) = BarEditPlanner.local(text, project: project, bars: 0...3) { Issue.record("\(text): \(rows)") }
    }

    /// "Take the piano out and add a cello" added the cello, left the piano playing and said nothing of it: what the phone does not take out is Claude's, whole.
    @Test func halfAnEditIsNone() throws {
        // Two bars of four: an instrument added there has a track of its own.
        var project = Project.demo()
        project.tracks[try #require(project.tracks.firstIndex { $0.role == .harmony })].studioSound = "piano-v2"
        for text in ["no piano, add a cello", "turn the piano off and add a cello", "take the piano out and add a cello", "exclude the piano, add a cello", "вместо пианино поставь виолончель", "take out the drums and add a cello",
                     "get rid of the drums and add a cello", "исключи барабаны, добавь виолончель", "выруби барабаны и добавь виолончель"] {
            if case .ready(_, let rows, _, _) = BarEditPlanner.local(text, project: project, bars: 0...1) { Issue.record("\(text): \(rows)") }
            #expect(BarEditTask.offlinePlan(.init(project: project, bars: 0...1, text: text, language: "en")) == nil, "\(text)")
        }
        // Both halves done, or nothing there to take out.
        for (text, sound) in [("drums off, add a cello", "cellos"), ("без барабанов, добавь виолончель", "cellos"), ("no violin, add a cello", "cellos")] {
            guard case .ready(let edited, let rows, _, _) = BarEditPlanner.local(text, project: project, bars: 0...1) else { Issue.record("\(text)"); continue }
            #expect(edited.tracks.contains { $0.studioSound == sound }, "\(text): \(rows)")
            #expect(!text.contains("drums") && !text.contains("барабан") || !BarWords.hasDrums(edited, 0..<2), "\(text): \(rows)")
        }
    }

    /// In two bars the piano gives way to nobody but Claude's answer: a track has one sound in the whole song. Over all of it the phone changes the sound.
    @Test(arguments: ["без пианино, добавь виолончель", "a cello instead of the piano", "replace the piano with a cello"]) func anInstrumentInPlaceOfAnother(_ text: String) throws {
        var project = Project.demo()
        let chords = try #require(project.tracks.firstIndex { $0.role == .harmony })
        project.tracks[chords].studioSound = "piano-v2"
        if case .ready(_, let rows, _, _) = BarEditPlanner.local(text, project: project, bars: 0...1) { Issue.record("\(text): \(rows)") }
        guard case .ready(let edited, _, _, _) = BarEditPlanner.local(text, project: project, bars: 0...3) else { Issue.record("\(text)"); return }
        #expect(edited.tracks[chords].studioSound == "cellos" && edited.tracks.count == project.tracks.count, "\(text)")
    }

    /// «Убери аккордеон», "remove the harmonica" took away the chords, whatever played them: the names begin like «аккорды» and "harmony".
    @Test func anAccordionIsNotTheChords() throws {
        var project = Project.demo()
        let chords = try #require(project.tracks.firstIndex { $0.role == .harmony })
        project.tracks[chords].studioSound = "rhodes"
        for text in ["убери аккордеон", "убери гармошку", "убери гармонь", "без аккордеона", "remove the harmonica", "remove the accordion"] {
            if case .ready(_, let rows, _, _) = BarEditPlanner.local(text, project: project, bars: 0...3) { Issue.record("\(text): \(rows)") }
        }
        let added = SongEditParser.instrumentActions("добавь аккордеон", project: project, newTracks: true)
        #expect(added.count == 1 && added[0].value.hasSuffix("accordion"), "\(added)")
        // Where it plays the chords it is them, and so are «аккорды» and «гармония»; the bass that follows them would go too, so the one by name is Claude's.
        project.tracks[chords].studioSound = "accordion"
        if case .ready(_, let rows, _, _) = BarEditPlanner.local("убери аккордеон", project: project, bars: 0...3) { Issue.record("убери аккордеон: \(rows)") }
        for (text, sound) in [("убери аккорды", "rhodes"), ("убери гармонию", "rhodes"), ("remove the harmony", "rhodes")] {
            project.tracks[chords].studioSound = sound
            guard case .ready(let edited, _, _, _) = BarEditPlanner.local(text, project: project, bars: 0...3) else { Issue.record("\(text)"); continue }
            #expect(edited.tracks[chords].clips != project.tracks[chords].clips || edited.patterns != project.patterns, "\(text)")
        }
    }

    /// "Get rid of the violin" added a second violin. «Тут нет флейты» asks for one, and the parser itself takes out what "remove the drums in the chorus" names.
    @Test func anEditThatTakesOutAddsNothing() {
        let project = Project.demo()
        for text in ["get rid of the violin", "take the violin out", "lose the violin", "скрипка лишняя", "убери скрипку", "remove the violin", "the violin does not play", "скрипка не нравится"] { #expect(SongEditParser.instrumentActions(text, project: project).isEmpty, "\(text)") }
        for text in ["тут нет флейты", "нет флейты, добавь"] { #expect(SongEditParser.instrumentActions(text, project: project).contains { $0.value.hasSuffix("concert-flute") }, "\(text)") }
        for text in ["убери барабаны в припеве", "remove the drums in the chorus", "the drums don't play", "барабаны не играют", "барабаны не нравятся"] { #expect(!BarWords.leavesOutDrums(text), "\(text)") }
        #expect(BarWords.leavesOutDrums("no drums") && BarWords.leavesOutDrums("без ударных"))
        #expect(SongEditParser.instrumentActions("добавь к ней скрипку", project: project).allSatisfy { !$0.value.hasSuffix("concert-flute") })
    }

    /// "Replace the piano with a kazoo" added a second piano. Nobody knows the kazoo: Claude is asked, and the piano is what goes.
    @Test(arguments: ["replace the piano with a kazoo", "замени пианино на казу", "замени скрипку на казу", "swap the violin for a kazoo", "поменяй пианино на что-то мягче", "change the piano to something softer"])
    func whatIsReplacedIsNotAdded(_ text: String) {
        let project = Project.demo()
        #expect(SongEditParser.instrumentActions(text, project: project).isEmpty && SongEditParser.instrumentActions(text, project: project, newTracks: true).isEmpty, "\(text)")
        if case .ready(_, let rows, _, _) = BarEditPlanner.local(text, project: project, bars: 0...3) { Issue.record("\(text): \(rows)") }
    }

    /// Another kind of the same instrument: "change the guitar to electric" added an acoustic guitar beside the electric one.
    @Test(arguments: [("change the guitar to electric", "steel-guitar", "electric-clean"), ("замени гитару на акустическую", "electric-clean", "steel-guitar"), ("гитару замени на нейлоновую", "steel-guitar", "nylon-guitar-v2"),
                      ("change the piano to electric", "piano-v2", "rhodes"), ("change the organ to a church one", "organ-drawbar", "organ-church")])
    func anotherKindTakesTheSameTrack(_ text: String, _ old: String, _ new: String) throws {
        var project = Project.demo()
        project.tracks.append(Track(role: .melody))
        let melody = project.tracks.count - 1
        for track in [try #require(project.tracks.firstIndex { $0.role == .harmony }), melody] {
            for index in project.tracks.indices where project.tracks[index].role != .drums { project.tracks[index].studioSound = index == track ? old : "vibes" }
            let actions = SongEditParser.instrumentActions(text, project: project)
            #expect(actions.count == 1 && actions[0].value.hasSuffix(" " + new) && actions[0].value.hasPrefix(track == melody ? "melody" : "chords"), "\(text): \(actions)")
        }
    }

    /// The words put them in the drums' place.
    @Test(arguments: [("drums on congas", "kit-hand-percussion"), ("replace the drums with bongos", "kit-hand-percussion"), ("congas instead of drums", "kit-hand-percussion"), ("ударные на конгах", "kit-hand-percussion"),
                      ("замени барабаны на конги", "kit-hand-percussion"), ("барабаны: только шейкер", "kit-hand-percussion"), ("шейкер вместо барабанов", "kit-hand-percussion"), ("бубен вместо барабанов", "kit-frame-drums"),
                      ("add a tombak", "kit-frame-drums"), ("добавь кахон", "kit-cajon"), ("tabla instead of the drums", "kit-tabla")])
    func theyAreTheKitWhereTheWordsSaySo(_ text: String, _ kit: String) {
        #expect(SongEditParser.instrumentActions(text, project: Project.demo()) == [SongAction(kind: "setKit", value: kit)], "\(text)")
    }

    /// "A cello instead of the piano" put the piano on the chords and the cello on the melody. The cello takes the piano's track.
    @Test(arguments: ["a cello instead of the piano", "replace the piano with a cello", "замени пианино на виолончель", "вместо пианино виолончель", "виолончель вместо пианино", "cello rather than piano", "пианино замени на виолончель", "change the piano to a cello"])
    func oneInstrumentTakesThePlaceOfAnother(_ text: String) throws {
        var project = Project.demo()
        project.tracks.append(Track(role: .melody))
        let piano = try #require(project.tracks.firstIndex { $0.role == .harmony }), melody = project.tracks.count - 1
        project.tracks[piano].studioSound = "piano-v2"
        let actions = SongEditParser.instrumentActions(text, project: project)
        #expect(actions.count == 1 && actions[0].kind == "setInstrument" && actions[0].value.hasSuffix("cellos") && actions[0].value.hasPrefix("chords"), "\(text): \(actions)")
        // Where the melody plays the piano the cello takes the melody.
        project.tracks[piano].studioSound = "steel-guitar"; project.tracks[melody].studioSound = "piano-v2"
        let other = SongEditParser.instrumentActions(text, project: project)
        #expect(other.count == 1 && other[0].value.hasPrefix("melody") && other[0].value.hasSuffix("cellos"), "\(text): \(other)")
    }

    // MARK: By themselves

    @Test func otherWaysToAskForDrumsAlone() {
        for words in ["одна табла, без других инструментов", "tabla, no other instruments", "tabla without any other instruments", "unaccompanied tabla", "сольная табла", "solo tablas", "соло на таблах", "drum solo", "соло на барабанах", "барабанное соло",
                      "a tabla by itself", "дарбука без сопровождения", "табла, больше ничего", "nothing but a cajon", "ничего, кроме дарбуки"] { #expect(HandDrums.alone(words), "\(words)") }
        for words in ["rock song with a drum solo", "джаз, соло на барабанах в середине", "tabla and sitar, no other instruments", "one tabla and a flute", "handpan, no other instruments", "фанк с барабанным соло", "drum solo in the bridge, piano"] { #expect(!HandDrums.alone(words), "\(words)") }
        #expect(HandDrums.asksForTabla("solo tablas") && HandDrums.asksForTabla("соло на таблах"))
    }

    @Test(arguments: [("одна табла, без других инструментов", HandDrums.tablaID), ("drum solo", nil), ("unaccompanied tabla", HandDrums.tablaID)] as [(String, String?)])
    func nobodyElsePlays(_ words: String, _ kit: String?) throws {
        for variation in [0, 3] {
            let project = try Songs.song(words, variation: variation, plan: variation == 0 ? nil : Self.ordinary).project
            #expect(Build84SoloDrumsTests.others(project).isEmpty && Self.hits(project) > 100 && (kit == nil || Songs.kit(project) == kit), "\(words) v\(variation): \(Self.heard(project))")
        }
    }

    /// An orchestra by itself had a clean electric guitar and a vintage bass under its strings; «рок с оркестром» lost its rock kit, "rock with an orchestra" did not.
    @Test func anOrchestraIsNoRockBand() throws {
        for words in ["orchestra", "оркестр", "оркестр и пианино", "симфония", "symphony orchestra with a beat", "духовой оркестр", "брасс-бэнд"] {
            for variation in [0, 5] {
                let project = try Songs.song(words, variation: variation, plan: variation == 0 ? nil : Songs.answer("pop-four", drums: "")).project, heard = Self.heard(project)
                #expect(!Set(heard).isDisjoint(with: ["cellos", "contrabass", "upright-arco"]) && !heard.contains { $0.hasPrefix("electric-") || $0.hasPrefix("bass-") || $0 == "kit-rock" }, "\(words) v\(variation): \(heard)")
            }
        }
        // A marching band has its tuba, no strings' basses.
        for variation in [0, 5] {
            let heard = Self.heard(try Songs.song("marching band", variation: variation).project)
            #expect(heard.contains("tuba") && heard.contains("brass-section") && !heard.contains { $0.hasPrefix("electric-") || $0.hasPrefix("bass-") || $0 == "kit-rock" }, "marching band v\(variation): \(heard)")
        }
        for words in ["духовой оркестр", "военный оркестр", "wind band", "marching band", "брасс-бэнд"] { #expect(Self.sounds(words) == ["brass-section"], "\(words): \(Self.sounds(words))") }
        // A jazz orchestra is a big band, and beside a named style an orchestra leaves the style its own.
        for words in ["jazz orchestra", "джазовый оркестр", "эстрадный оркестр"] { #expect(StyleBand.band(for: words)?.id == "big-band" && Self.sounds(words).isEmpty, "\(words)") }
        for words in ["rock with an orchestra", "рок с оркестром"] {
            let project = try Songs.song(words, variation: 0).project, heard = Self.heard(project)
            #expect(StyleBand.band(for: words)?.id == "rock" && heard.contains("strings-ensemble") && ["kit-rock", "kit-studio"].contains(Songs.kit(project)), "\(words): \(heard)")
        }
    }

    /// "Keys, bass and drums" had a clean guitar on the chords and no keyboard in one song of two. Bare keys are a keyboard, the style's own first, and any keyboard an answer picked.
    @Test func keysAreAKeyboard() throws {
        for (words, keyboard) in [("keys, bass and drums", "piano-v2"), ("клавиши, бас, барабаны", "piano-v2"), ("funk with keys", "rhodes"), ("соул, клавиши, бас, барабаны", "rhodes"),
                                  ("reggae, keys and guitar", "organ-drawbar"), ("electric keys and a bass", "rhodes"), ("рок, гитары и клавиши", "organ-drawbar")] {
            for variation in [0, 1, 4] {
                let heard = Self.heard(try Songs.song(words, variation: variation).project)
                #expect(heard.contains(keyboard), "\(words) v\(variation): \(heard)")
            }
        }
        var answer = Self.ordinary
        answer.instruments?.chords = "organ-drawbar"
        #expect(Self.heard(try Songs.song("keys, bass and drums", variation: 2, plan: answer).project).contains("organ-drawbar"))
        for words in ["a song that changes keys twice", "ambient in the keys of C and G", "a song in keys C and G", "techno in various keys", "deep house, synth keys", "Alicia Keys", "клавишный бас и барабаны"] { #expect(Self.sounds(words).isEmpty, "\(words): \(Self.sounds(words))") }
        #expect(OwnInstrument.instruments(in: "подложка под мои клавиши").map(\.id) == ["piano-v2"] && InstrumentRequest.refuses("rhodes", in: "no keys or guitar, a flute"))
        // In an edit "the keys" are the chords' track, whatever plays there.
        for text in ["replace the keys with a harp", "замени клавиши на арфу"] {
            #expect(SongEditParser.instrumentActions(text, project: Project.demo()) == [SongAction(kind: "setInstrument", value: "chords concert-harp")], "\(text): \(SongEditParser.instrumentActions(text, project: Project.demo()))")
        }
    }

    /// The tester writes about songs that went wrong: a complaint about keys names no keyboard, and one kind of it by name is the only one.
    @Test func keysInAComplaintAreNoWish() {
        for words in ["the handpan was replaced by keys", "хэндпан снова подменился клавишными", "чистый грув ушёл в клавиши на слабую долю", "попал в ноты, клавиши не помешали", "the beat went into keys", "The Black Keys", "Keys to my heart, a love song"] {
            #expect(!Self.sounds(words).contains("piano-v2"), "\(words): \(Self.sounds(words))")
        }
        #expect(!Self.sounds("вместо нужного звука вылезали виолончель, псалтерион, арфа и «детские» клавиши").contains("piano-v2"))
        for (words, sounds) in [("Rhodes keys and bass", ["rhodes"]), ("keys: organ, bass: Moog", ["organ-drawbar"]), ("клавиши (родес), бас", ["rhodes"]), ("клавиши рояля, скрипка", ["grand-steinway", "violins"]), ("клавиши синтезатора, бит", [])] {
            #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))")
        }
    }

    /// The keyboard or the guitar picked by hand for a track is the one "keys" and "a guitar" name in the next song; any other instrument takes its place.
    @Test(arguments: [("organ-drawbar", "funk with keys", true), ("rhodes", "поп, клавиши и бит", true), ("archtop-guitar", "rock with a guitar", true), ("grand-steinway", "soul with a piano", true), ("organ-drawbar", "funk with a piano", false)])
    func theOnePickedByHandIsTheOneNamed(_ id: String, _ words: String, _ stays: Bool) throws {
        var picked = try Build84OwnMusicTests.jazz()
        let chords = try #require(picked.tracks.firstIndex { $0.role == .harmony })
        try picked.setInstrument(id, track: chords, chosen: true)
        let song = try Build84OwnMusicTests.next(over: picked, words: words).project
        #expect((song.tracks.first { $0.id == picked.tracks[chords].id }?.studioSound == id) == stays, "\(words): \(Self.heard(song))")
    }

    /// Woodwinds were a brass section; "vibes" among other instruments are the vibraphone, alone or after a "chill" a mood.
    @Test func woodwindsAndVibes() throws {
        for words in ["woodwinds and piano", "деревянные духовые и пианино"] {
            let heard = Self.heard(try Songs.song(words, variation: 1).project)
            #expect(heard.contains("clarinet") && !heard.contains("brass-section"), "\(words): \(heard)")
        }
        for (words, sounds) in [("vibes, piano and bass", ["vibes", "piano-v2"]), ("a song with vibes and a flute", ["vibes", "concert-flute"]), ("chill vibes, piano", ["piano-v2"]), ("summer vibes and a guitar", ["steel-guitar"]), ("good vibes", []), ("lofi beats and vibes", []), ("drums and vibes", ["vibes"]),
                                ("дудочка и гитара", ["recorder", "steel-guitar"])] { #expect(Self.sounds(words) == sounds, "\(words): \(Self.sounds(words))") }
    }

    /// A taiko plays with the orchestra of film music, not pop steps with an electric guitar; «эпичная музыка» is "epic" too.
    @Test func aTaikoAndEpicMusicHaveTheOrchestra() throws {
        for words in ["taiko drums", "японская музыка, тайко", "эпичная музыка", "epic music"] { #expect(StyleBand.band(for: words)?.id == "cinematic", "\(words)") }
        #expect(StyleBand.band(for: "jazz with taiko drums")?.id == "jazz" && HandDrums.alone("solo taiko") && !HandDrums.alone("taiko and flute"))
        #expect(RulesBackingComposer.genre(for: "pandeiro and guitar, samba") == RulesBackingComposer.genre(for: "guitar, samba") && StyleBand.band(for: "pandeiro") == nil)
    }

    /// "Tambourine and guitar" had no drums and "tambourine only" a rock band, while «бубен и гитара» played: a tambourine is the riq of the hand drums. A style, a beat or
    /// another kit keeps its own drums.
    @Test func aTambourineIsAHandDrum() throws {
        for words in ["tambourine and guitar", "тамбурин и гитара", "handpan, flute and tambourine", "песня под гитару с тамбурином", "tambourine only"] {
            for plan in [nil, Self.ordinary] {
                let project = try Songs.song(words, variation: 1, plan: plan).project
                #expect(HandDrums.named(in: words) == [.riq] && Songs.kit(project) == HandDrums.kitID && Songs.bars(project).values.joined().contains { [11, 15].contains($0.pad) }, "\(words): \(Self.heard(project))")
            }
        }
        #expect(StyleBand.band(for: "tambourine and flute")?.id == "acoustic" && StyleBand.band(for: "a tambourine")?.id == "acoustic")
        for words in ["rock song with a tambourine", "рок с тамбурином", "gospel with claps and a tambourine", "folk song with tambourine", "drums, tambourine and guitar", "tambourine, cajon and guitar", "guitar, no tambourine"] {
            #expect(HandDrums.named(in: words).isEmpty && !Self.sounds(words).contains(HandDrums.kitID), "\(words): \(Self.sounds(words))")
        }
    }

    /// The same for every other instrument: "violin, no other instruments", «виолончель без сопровождения», "piano and nothing else" had a guitar, a bass and strings,
    /// and "only a flute" the piano that holds the chords.
    @Test(arguments: [("violin, no other instruments", ["violins"]), ("скрипка, без других инструментов", ["violins"]), ("unaccompanied cello", ["cellos"]), ("виолончель без сопровождения", ["cellos"]), ("piano and nothing else", ["piano-v2"]),
                      ("пианино и больше ничего", ["piano-v2"]), ("nothing but a piano", ["piano-v2"]), ("одно пианино", ["piano-v2"]), ("piano by itself", ["piano-v2"]), ("handpan solo", ["hang"]), ("гитара и всё", ["steel-guitar"]),
                      ("flute without a band", ["concert-flute"]), ("only a flute", ["concert-flute"]), ("соло на флейте", ["concert-flute"]), ("solo violin", ["violin-solo"]), ("только флейта и табла", ["concert-flute", "kit-tabla"]), ("a cappella choir", ["strings-ensemble"]), ("хор а капелла", ["strings-ensemble"])])
    func onlyTheNamedOnesPlay(_ words: String, _ sounds: [String]) throws {
        for (variation, plan) in [(0, nil), (2, nil), (1, Self.ordinary)] as [(Int, BackingPlan?)] {
            let heard = Self.heard(try Songs.song(words, variation: variation, plan: plan).project)
            #expect(Set(heard) == Set(sounds), "\(words) v\(variation)\(plan == nil ? "" : " after an answer"): \(heard)")
        }
    }

    /// A solo inside a song leaves the band: «рок с соло гитары» was one guitar, "jazz with a solo sax" a sax and a piano.
    @Test func aSoloInABandLeavesTheBand() throws {
        for (words, lead) in [("рок с соло гитары", "electric-crunch-open"), ("джаз с соло саксофона", "sax-alto"), ("jazz with a solo sax", "sax-alto"), ("jazz, solo sax", "sax-alto"), ("фанк, соло на трубе в середине", "trumpet"), ("solo violin, pop", "violin-solo")] {
            let project = try Songs.song(words, variation: 1).project, heard = Self.heard(project)
            #expect(!InstrumentRequest.namesOnly(words) && heard.contains(lead) && Self.hits(project) > 0 && heard.count > 3, "\(words): \(heard)")
        }
        for words in ["песня с соло на гитаре", "соло на трубе в середине", "Nothing Else Matters, guitar", "no other instruments louder than the flute, piano and flute", "one more guitar song", "guitar and all the others"] { #expect(!InstrumentRequest.namesOnly(words), "\(words)") }
        // A tabla names a style by itself, and «для медитации» says what the music is for.
        for words in ["solo piano ballad", "jazz, solo piano", "solo piano that starts soft and builds", "a song with one guitar", "a sad piano, nothing else, 70 bpm", "solo tabla then sitar joins", "соло на табле",
                      "solo flute for meditation", "соло флейта для медитации"] { #expect(InstrumentRequest.namesOnly(words), "\(words)") }
    }

    /// "No accordion" began like "no chords" in Russian, "no harmonica" in English: the chords of the song were muted.
    @Test func anAccordionIsNoChord() throws {
        for words in ["без аккордеона, флейта", "рок без аккордеона", "джаз с трубой, не надо гармони и аккордеона", "folk without harmonica, violin", "a waltz in harmonic minor, no harmonics"] {
            #expect(RhythmOnly(words).muted.isEmpty, "\(words)")
        }
        #expect(try Songs.song("без аккордеона, флейта", variation: 0).project.tracks.contains { $0.role == .harmony && !$0.mute })
        for words in ["без аккордов, бас и барабаны", "no harmony, bass and drums", "бас и барабаны, без гармонии"] { #expect(RhythmOnly(words).muted.contains(.harmony), "\(words)") }
    }

    /// A name wins over the refusal of its shelf: "violin and piano, no strings" had no violin, "Rhodes, no other keys" no keyboard at all.
    @Test(arguments: [("violin and piano, no strings", "violins", "strings-ensemble"), ("скрипка и пианино, без струнных", "violins", "strings-ensemble"), ("cello, no other strings, bass and drums", "cellos", "violins"),
                      ("trumpet, no brass section, jazz", "trumpet", "brass-section"), ("нейлоновая гитара, без других гитар, рок", "nylon-guitar-v2", "electric-crunch-open"), ("funk, Rhodes, no other keys", "rhodes", "piano-v2"),
                      ("рок с органом, без пианино и клавишных", "organ-drawbar", "piano-v2"), ("flute, no other winds, folk", "concert-flute", "clarinet")])
    func aNameWinsOverItsFamily(_ words: String, _ wanted: String, _ refused: String) throws {
        for (variation, plan) in [(0, nil), (3, nil), (1, Self.ordinary)] as [(Int, BackingPlan?)] {
            let heard = Self.heard(try Songs.song(words, variation: variation, plan: plan).project)
            #expect(heard.contains(wanted) && !heard.contains(refused), "\(words) v\(variation)\(plan == nil ? "" : " after an answer"): \(heard)")
        }
    }

    /// "Minus one" is what musicians call a backing, and a solo over one is theirs.
    @Test func aMinusOneIsABacking() {
        for (words, sound) in [("jazz minus one for trumpet", "trumpet"), ("a minus-one for violin", "violins"), ("backing for soloing on guitar", "steel-guitar"), ("подложка под соло на гитаре", "steel-guitar"), ("минус для соло на саксофоне", "sax-alto")] {
            #expect(OwnInstrument.instruments(in: words).map(\.id) == [sound] && Self.sounds(words).isEmpty, "\(words): \(Self.sounds(words))")
        }
        #expect(Self.sounds("бридж для соло на саксофоне") == ["sax-alto"] && Self.sounds("jazz minus piano").isEmpty && OwnInstrument.instruments(in: "jazz minus piano").isEmpty)
    }

    // MARK: Instruments the library lacks

    @Test(arguments: [("kamancheh and tombak", "violin-solo"), ("кяманча и томбак", "violin-solo"), ("tar and daf", "strumstick"), ("setar solo", "strumstick"), ("дутар и флейта", "strumstick"), ("гусли и флейта", "psaltery"), ("рожок и гусли", "oboe"),
                      ("zither and cello", "psaltery"), ("theremin and piano", "violin-solo"), ("рубаб и флейта", "strumstick"), ("пианино с войлоком", "upright-piano"), ("терменвокс и пианино", "violin-solo"), ("harmonium and tabla", "accordion"), ("дхолак и флейта", "kit-tabla"),
                      ("гармонь и балалайка", "accordion"), ("концертина и скрипка", "accordion"), ("cornet and piano", "trumpet"), ("quena and guitar", "concert-flute"), ("кавал и гитара", "concert-flute"), ("ребаб и томбак", "violin-solo"),
                      ("wind chimes and piano", "tex-bell-tree"), ("рейнстик и флейта", "tex-ocean-drum"), ("хор и орган", "strings-ensemble"), ("gospel choir and an oud", "strings-ensemble"), ("pandeiro and guitar, samba", "kit-hand-percussion"),
                      ("castanets and nylon guitar", "kit-hand-percussion"), ("кастаньеты и гитара", "kit-hand-percussion"), ("timbales and piano, salsa", "kit-hand-percussion"), ("taiko drums", "kit-orchestral"), ("японская музыка, тайко", "kit-orchestral"),
                      ("esraj and tabla", "violin-solo"), ("виола да гамба и клавесин", "cellos"), ("clavichord and flute", "harpsichord"),
                      ("whistling and guitar", "ocarina"), ("свист и гитара", "ocarina"), ("beatbox and bass", "kit-studio"), ("битбокс и пианино", "kit-studio"), ("kantele and flute", "psaltery"), ("кантеле и флейта", "psaltery"), ("cavaquinho and pandeiro, samba", "ukulele"),
                      ("musical saw and piano", "violin-solo"), ("dobro and harmonica", "steel-guitar"), ("резонаторная гитара и губная гармошка", "steel-guitar"), ("ghatam and violin", "kit-tabla"), ("talking drum and kalimba", "kit-african"), ("uilleann pipes and fiddle", "oboe")])
    func theNearestSoundPlaysWithANote(_ words: String, _ sound: String) throws {
        let project = try Songs.song(words, variation: 1), note = Self.notes(words)
        #expect(Self.heard(project.project).contains(sound) && !note.isEmpty && note.allSatisfy { project.repairs.contains(WholeSongStrings.t($0)) || project.repairs.contains($0) }, "\(words): \(Self.heard(project.project)) \(project.repairs)")
    }

    /// "With rain sounds" was dropped without a word. The ocean drum is struck for the sea and the rain; birds and a fire have nothing near them, and a sentence says either.
    @Test func soundsOfNature() throws {
        for words in ["handpan with nature sounds", "хэндпан, флейта и шум океана", "piano and the sound of the rain", "ambient with ocean waves"] {
            let project = try Songs.song(words, variation: 1)
            #expect(Self.heard(project.project).contains("tex-ocean-drum") && project.repairs.contains(WholeSongStrings.t(NamedTextures.natureNotes[0])), "\(words): \(Self.heard(project.project)) \(project.repairs)")
        }
        for words in ["пианино, пение птиц", "piano with birdsong", "forest sounds and a piano"] {
            let project = try Songs.song(words, variation: 1)
            #expect(!Self.heard(project.project).contains("tex-ocean-drum") && project.repairs.contains(WholeSongStrings.t(NamedTextures.natureNotes[1])), "\(words): \(project.repairs)")
        }
        // The crackle of a record was dropped without a word too.
        for words in ["lo-fi with vinyl crackle", "лоу-фай с треском винила"] {
            #expect(try Songs.song(words, variation: 1).repairs.contains(WholeSongStrings.t(NamedTextures.natureNotes[2])), "\(words)")
        }
        #expect(Self.notes("lo-fi, no vinyl crackle").isEmpty && Self.notes("лоу-фай без шума пленки").isEmpty)
        // A likeness, a theme, a refusal and other sounds.
        #expect(Self.sounds("I'd like rain sounds and a piano") == ["piano-v2"] && Self.notes("I'd like rain sounds and a piano") == [NamedTextures.natureNotes[0]])
        for words in ["piano, calm as ocean waves", "a piano song about the sound of rain", "пианино без звуков природы", "пианино, похоже на шум дождя", "пианино, звук волнующий", "piano, the sound of silence", "piano and sound waves", "piano, warm sound"] {
            #expect(Self.sounds(words) == ["piano-v2"] && Self.notes(words).isEmpty, "\(words): \(Self.sounds(words)) \(Self.notes(words))")
        }
    }

    // MARK: Search

    @Test func theSearchFindsThem() {
        func found(_ query: String) -> [String] { InstrumentCatalog.search(query).map(\.id) }
        #expect(found("hand pan") == ["hang"] && found("acoustic & handpan") == ["hang"] && found("акустика и хэндпан") == ["hang"], "\(found("hand pan")) \(found("acoustic & handpan")) \(found("акустика и хэндпан"))")
        for query in ["bendir", "бендир", "udu", "уду"] { #expect(found(query) == ["kit-frame-drums"], "\(query): \(found(query))") }
        #expect(found("бубен").first == "kit-frame-drums", "\(found("бубен"))")
        for query in ["tambourine", "тамбурин"] { #expect(Set(found(query)) == ["kit-frame-drums", "kit-cajon", "kit-hand-percussion"], "\(query): \(found(query))") }
    }
}
