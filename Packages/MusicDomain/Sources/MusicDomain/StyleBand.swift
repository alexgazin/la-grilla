import Foundation

// MARK: - 65 · The band a style plays

/// Who plays a style: the instrument on the chords, the bass, an optional lead or counter-line and
/// the drum kit or percussion, from the request's words (a style a musician names: "bossa nova",
/// «рок-баллада», "folk with acoustic guitar", else the genre `RecordedKits.genre(in:)` reads).
///
/// Tester feedback on build 64: "it only writes drums and keys". The backing composer kept the new
/// song's studio piano on the chords and the classic bass sound on the bass track whenever Claude
/// answered "" (its instructions asked for "" unless the musician named a sound) and the offline
/// composer named only the instruments in the words; no style ever got a lead. The table fills the
/// tracks a plan leaves alone (`lineup`), so the band fits the style, while what the musician says
/// wins: the instruments they name, "only piano", "no drums", "no bass", a locked track, a handpan
/// scale, and "keep my sounds".
///
/// Only catalog ids that play from the app itself (a core recording in the IPA) are used, checked
/// when the table is read (`available`); electronic styles play the built-in synths
/// (`SynthPatch.presets`, as loops and the arpeggiator do), which need no recording.
public enum StyleBand {
    /// A sound for a melodic role: a catalog instrument, or a built-in synth preset by name.
    public enum Sound: Equatable, Sendable {
        case instrument(String)
        case synth(String)
    }

    /// One style's band. Each role lists sounds in order of preference: the first the catalog can
    /// play and the musician does not refuse is used.
    public struct Band: Equatable, Sendable {
        /// The style's id ("bossa", "rock-ballad", or a genre's raw value).
        public let id: String
        public let chords: [Sound]
        public let bass: [Sound]
        /// Empty: the style wants no lead.
        public let lead: [Sound]
        /// A drum kit or percussion id; nil leaves the kit to the beat and the words (`RecordedKits`).
        public let kit: String?
        /// 74: other kits that suit the style, after `kit` (`StyleBand.kitOptions`).
        public let kits: [String]
        /// False for styles played without drums (classical).
        public let beat: Bool
        /// The genre the offline composer plays when the words name none (flamenco: acoustic).
        public let genre: BeatPreset.Genre?
        /// A loose word ("epic", "cinematic") that gives way to a genre the words also name ("epic trap").
        let yields: Bool
        /// 84: how many of the first chord sounds are the style itself, so every variation plays one of them (metal is its distorted
        /// guitar; the bass, the kit and the lead turn). 0: every chord sound of the list takes its turn.
        let signature: Int

        init(_ id: String, chords: [Sound], bass: [Sound], lead: [Sound] = [], kit: String? = nil, kits: [String] = [], beat: Bool = true,
             genre: BeatPreset.Genre? = nil, yields: Bool = false, signature: Int = 0) {
            self.id = id; self.chords = chords; self.bass = bass; self.lead = lead; self.kit = kit; self.kits = kits; self.beat = beat; self.genre = genre; self.yields = yields
            self.signature = signature
        }
    }

    // MARK: The table

    static func i(_ id: String) -> Sound { .instrument(id) }
    static let pad = Sound.synth("Warm pad"), synthBass = Sound.synth("Synth bass"), pluck = Sound.synth("Pluck"), softLead = Sound.synth("Soft lead")

    typealias Style = (keys: [String], band: Band)

    /// 74 · "The generator keeps returning to the same techniques and timbres": every band lists real
    /// choices (3-5 chord instruments, 2-3 basses, 2-3 leads, a few kits) with its most characteristic
    /// sound first, so the first draft stays recognisable and a new variation plays another one. Heavy
    /// guitar styles are told apart (hard rock, metal, nu metal, grunge, alternative rock, punk, ska
    /// punk, ballads), and styles musicians ask for, that had no band, have one.
    ///
    /// Styles the genres do not tell apart, most specific first. A key is a phrase of whole words;
    /// a word ending in "*" may start a longer word («баллад*»: «баллада», «балладу»).
    static let styles: [(keys: [String], band: Band)] = styleTable()

    /// Read once, so there is nothing to optimize, and optimizing it is what made the release build slow: the time grows
    /// with the cube of the number of appends (5 styles 0.8 s, 15 styles 5.6 s, all 41 over two minutes in one pass).
    @_optimize(none) private static func styleTable() -> [Style] {
        var t: [Style] = []
        t.append((["metal ballad", "метал баллад*", "металл баллад*"],
                  Band("metal-ballad", chords: [i("grand-steinway"), i("electric-clean"), i("nylon-guitar-v2"), i("strings-ensemble")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("upright-pizz")], lead: [i("strings-ensemble"), i("violins"), i("cello-solo")],
                       kit: "kit-rock", kits: ["kit-studio"], signature: 3)))
        t.append((["rock ballad", "power ballad", "рок баллад*"],
                  Band("rock-ballad", chords: [i("electric-clean"), i("grand-steinway"), i("nylon-guitar-v2"), i("strings-ensemble"), i("rhodes")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("upright-pizz")], lead: [i("strings-ensemble"), i("violins"), i("cello-solo")],
                       kit: "kit-rock", kits: ["kit-studio", "kit-brushes"], signature: 3)))
        t.append((["ska punk", "ска панк*", "skacore"],
                  Band("ska-punk", chords: [i("organ-drawbar"), i("electric-muted"), i("electric-overdrive"), i("electric-clean")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], lead: [i("trumpet-staccato"), i("trombone"), i("sax-tenor")],
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["jazz trio", "piano trio", "джаз* трио"],
                  Band("jazz-trio", chords: [i("grand-steinway"), i("upright-piano"), i("piano-v2"), i("rhodes")],
                       bass: [i("upright-pizz"), i("contrabass"), i("upright-arco")], kit: "kit-brushes", kits: ["kit-studio"])))
        t.append((["dixieland", "диксиленд*", "big band", "swing band", "swing jazz", "биг бэнд", "биг бенд", "бигбэнд", "swing", "свинг", "свингов*", "jazz orchestra*", "джаз* оркестр*", "эстрадн* оркестр*"],
                  Band("big-band", chords: [i("grand-steinway"), i("piano-v2"), i("upright-piano"), i("archtop-guitar")],
                       bass: [i("upright-pizz"), i("contrabass")], lead: [i("brass-section"), i("trumpet"), i("sax-tenor"), i("trombone")],
                       kit: "kit-brushes", kits: ["kit-studio"], genre: .jazz)))
        t.append((["bossa*", "босса*", "боссанов*", "босанов*", "samba", "самб*", "brazil*", "бразил*"],
                  Band("bossa", chords: [i("nylon-guitar-v2"), i("archtop-guitar"), i("rhodes"), i("grand-steinway"), i("steel-guitar"), i("vibes")],
                       bass: [i("upright-pizz"), i("bass-finger"), i("contrabass")], lead: [i("concert-flute"), i("sax-tenor"), i("vibes"), i("clarinet")],
                       kit: "kit-hand-percussion", kits: ["kit-brushes", "kit-cajon"], genre: .jazz, signature: 2)))
        t.append((["salsa", "сальс*", "latin*", "латин*", "cumbia", "кумби*", "mambo", "мамбо", "cuban", "кубин*", "merengue", "меренге"],
                  Band("latin", chords: [i("grand-steinway"), i("piano-v2"), i("upright-piano"), i("nylon-guitar-v2"), i("vibes")],
                       bass: [i("upright-pizz"), i("bass-finger"), i("contrabass")], lead: [i("brass-section"), i("trumpet"), i("concert-flute"), i("vibes")],
                       kit: "kit-hand-percussion", kits: ["kit-african", "kit-cajon"], genre: .afro)))
        // 84: gypsy jazz is guitars, a violin and a double bass (it played an accordion and a tuba).
        t.append((["gypsy jazz", "gipsy jazz", "manouche", "мануш*", "цыганск* джаз*"],
                  Band("gypsy-jazz", chords: [i("archtop-guitar"), i("steel-guitar"), i("nylon-guitar-v2")], bass: [i("upright-pizz"), i("contrabass")], lead: [i("violin-solo"), i("clarinet")],
                       kit: "kit-brushes", kits: ["kit-studio"], genre: .jazz, signature: 1)))
        // 74: brass-band and fiddle music of the Balkans and klezmer (a plain "gypsy" stays flamenco).
        t.append((["klezmer", "клезмер*"],
                  Band("klezmer", chords: [i("accordion"), i("upright-piano"), i("brass-section")], bass: [i("tuba"), i("upright-pizz")], lead: [i("clarinet"), i("violin-solo")], kit: "kit-hand-percussion", kits: ["kit-studio"], genre: .acoustic, signature: 1)))
        t.append((["balkan*", "балкан*", "goran bregovic", "polka", "полька", "польку"],
                  Band("balkan", chords: [i("accordion"), i("archtop-guitar"), i("clarinet"), i("brass-section"), i("upright-piano")],
                       bass: [i("tuba"), i("upright-pizz"), i("contrabass")], lead: [i("violin-solo"), i("clarinet"), i("trumpet"), i("accordion")],
                       kit: "kit-hand-percussion", kits: ["kit-cajon", "kit-studio"], genre: .world)))
        t.append((["flamenco", "фламенко", "rumba", "румб*", "gypsy", "gipsy", "цыганск*"],
                  Band("flamenco", chords: [i("nylon-guitar-v2"), i("steel-guitar")],
                       bass: [i("upright-pizz"), i("contrabass"), i("bass-finger")], lead: [i("violin-solo"), i("nylon-guitar-v2"), i("concert-flute")],
                       kit: "kit-cajon", kits: ["kit-hand-percussion"], genre: .acoustic)))
        t.append((["tango", "танго"],
                  Band("tango", chords: [i("accordion"), i("grand-steinway"), i("violins"), i("strings-ensemble")],
                       bass: [i("contrabass"), i("upright-pizz"), i("upright-arco")], lead: [i("violin-solo"), i("oboe"), i("clarinet")],
                       kits: ["kit-hand-percussion"], genre: .acoustic, signature: 1)))
        t.append((["reggae", "регги", "рэгги", "реггей", "рэггей", "ska", "ска", "dub", "даб", "dancehall", "дэнсхолл"],
                  Band("reggae", chords: [i("electric-muted"), i("organ-drawbar"), i("rhodes"), i("piano-v2")],
                       bass: [i("bass-flatwound"), i("bass-finger"), i("bass-vintage")], lead: [i("organ-drawbar"), i("trumpet"), i("sax-tenor"), i("harmonica")],
                       kit: "kit-studio", kits: ["kit-hand-percussion", "kit-lofi"], signature: 1)))
        t.append((["country", "кантри", "bluegrass", "блюграсс"],
                  Band("country", chords: [i("steel-guitar"), i("banjo"), i("honky-tonk"), i("upright-piano"), i("ukulele")],
                       bass: [i("upright-pizz"), i("bass-finger"), i("bass-vintage")], lead: [i("banjo"), i("harmonica"), i("violin-solo")],
                       kit: "kit-studio", kits: ["kit-cajon", "kit-brushes"], genre: .acoustic, signature: 2)))
        t.append((["celtic", "кельт*", "irish", "ирландск*", "scottish", "шотландск*"],
                  Band("celtic", chords: [i("folk-harp"), i("nylon-guitar-v2"), i("accordion"), i("strings-ensemble"), i("concert-harp")],
                       bass: [i("upright-pizz"), i("contrabass"), i("bass-finger")], lead: [i("recorder"), i("violin-solo"), i("concert-flute"), i("oboe")],
                       kit: "kit-hand-percussion", kits: ["kit-cajon"], genre: .world)))
        t.append((["folk*", "фолк*", "indie folk", "инди фолк*", "singer songwriter", "бард", "барды", "бардовск*", "americana", "народн* песн*", "народн* музык*", "народн* мелоди*", "народн* мотив*", "народн* стил*", "русск* народн*"],
                  Band("folk", chords: [i("steel-guitar"), i("nylon-guitar-v2"), i("ukulele"), i("strumstick"), i("upright-piano")],
                       bass: [i("upright-pizz"), i("bass-finger"), i("contrabass")], lead: [i("violin-solo"), i("harmonica"), i("concert-flute"), i("accordion")],
                       kit: "kit-cajon", kits: ["kit-hand-percussion", "kit-brushes"], genre: .acoustic)))
        t.append((["blues*", "блюз*"],
                  Band("blues", chords: [i("organ-drawbar"), i("electric-clean"), i("honky-tonk"), i("archtop-guitar"), i("piano-v2")],
                       bass: [i("bass-finger"), i("upright-pizz"), i("bass-vintage")], lead: [i("harmonica"), i("electric-clean"), i("sax-tenor")],
                       kit: "kit-studio", kits: ["kit-brushes", "kit-rock"], genre: .rock)))
        t.append((["gospel", "госпел*"],
                  Band("gospel", chords: [i("organ-drawbar"), i("grand-steinway"), i("piano-v2"), i("rhodes"), i("organ-church")],
                       bass: [i("bass-flatwound"), i("bass-finger"), i("upright-pizz")], lead: [i("grand-steinway"), i("sax-alto"), i("trumpet")],
                       kit: "kit-studio", kits: ["kit-brushes", "kit-hand-percussion"], genre: .rnb)))
        // 74: neo soul stays the R&B band; plain soul and Motown get their own.
        t.append((["neo soul", "neosoul", "нео соул*", "неосоул*"], band(for: .rnb)))
        // 84 · Two styles joined: the second is what it is ("lofi house" was a slow lo-fi, "ambient techno" had no drums).
        t.append((["latin house", "латин хаус*", "lofi house", "lo fi house", "лоуфай хаус*", "лоу фай хаус*", "лофай хаус*", "gospel house", "jazz house", "джаз хаус*", "ambient house", "disco house", "диско хаус*", "soulful house",
                   "afro house", "афро хаус*"], band(for: .house)))
        t.append((["ambient techno", "эмбиент техно", "dub techno", "даб техно", "acid techno"], band(for: .techno)))
        t.append((["latin trap", "латин трэп*", "ambient trap"], band(for: .trap)))
        t.append((["jazz hip hop", "джаз* хип хоп*", "jazz rap", "джаз* рэп"], band(for: .boomBap)))
        t.append((["jazz funk", "джаз фанк*", "soul funk"], band(for: .funk)))
        t.append((["pop rock", "поп рок*", "jazz rock", "джаз рок*"], band(for: .rock)))
        t.append((["g funk", "gfunk", "джи фанк*"], band(for: .westCoast)))
        t.append((["zouk", "зук", "kizomba", "кизомба", "кизомбу"], band(for: .afro)))
        t.append((["delta blues", "дельта блюз*", "country blues"],
                  Band("delta-blues", chords: [i("steel-guitar"), i("nylon-guitar-v2"), i("banjo")], bass: [i("upright-pizz"), i("contrabass")], lead: [i("harmonica"), i("violin-solo")], kit: "kit-brushes", kits: ["kit-cajon"], genre: .acoustic, signature: 1)))
        t.append((["chanson", "шансон*", "авторск* песн*"],
                  Band("chanson", chords: [i("nylon-guitar-v2"), i("steel-guitar"), i("accordion"), i("upright-piano")], bass: [i("upright-pizz"), i("contrabass")], lead: [i("accordion"), i("violin-solo"), i("clarinet")],
                       kit: "kit-brushes", genre: .acoustic, signature: 2)))
        t.append((["fado", "фаду", "романс", "романса", "романсы"],
                  Band("fado", chords: [i("nylon-guitar-v2"), i("steel-guitar"), i("strumstick")], bass: [i("contrabass"), i("upright-pizz")], lead: [i("violin-solo"), i("strumstick")], kit: "kit-brushes", genre: .acoustic, signature: 2)))
        t.append((["bachata", "бачат*"],
                  Band("bachata", chords: [i("steel-guitar"), i("electric-clean"), i("nylon-guitar-v2")], bass: [i("bass-finger"), i("upright-pizz")], lead: [i("electric-clean"), i("trumpet")], kit: "kit-hand-percussion", kits: ["kit-cajon"], genre: .afro, signature: 2)))
        t.append((["soul", "соул*", "motown", "мотаун*", "northern soul"],
                  Band("soul", chords: [i("rhodes"), i("grand-steinway"), i("organ-drawbar"), i("electric-clean"), i("vibes")],
                       bass: [i("bass-flatwound"), i("bass-finger"), i("bass-vintage")], lead: [i("sax-tenor"), i("trumpet"), i("strings-ensemble"), i("vibes")],
                       kit: "kit-studio", kits: ["kit-brushes", "kit-lofi"], genre: .rnb)))
        t.append((["disco", "диско", "nu disco", "нью диско", "italo", "daft punk", "дафт панк*"],   // 84: Daft Punk is no punk
                  Band("disco", chords: [i("piano-v2"), i("rhodes"), i("electric-muted"), i("strings-ensemble"), i("organ-drawbar")],
                       bass: [i("bass-finger"), i("bass-flatwound"), synthBass], lead: [i("strings-ensemble"), i("brass-section"), i("concert-flute")],
                       kit: "kit-studio", kits: ["kit-hand-percussion"], genre: .funk)))
        // 84 · Manu Delago and the handpan bands: the handpan leads the harmony, with a double bass, a trumpet and played drums ("Parasol Peak").
        // With Anoushka Shankar the tabla and the fretted lute that stands in for her sitar join it.
        t.append((["secret heart", "anoushka shankar & manu delago", "anoushka shankar and manu delago", "manu delago & anoushka shankar", "manu delago and anoushka shankar",
                   "анушка шанкар и ману делаго", "ману делаго и анушка шанкар"],
                  Band("secret-heart", chords: [i("hang"), i("psaltery"), i("strings-ensemble")], bass: [i("contrabass"), i("bass-flatwound"), i("upright-pizz")],
                       lead: [i("strumstick"), i("violin-solo"), i("concert-flute")], kit: "kit-tabla", kits: ["kit-tabla", "kit-frame-drums"], genre: .world, signature: 1)))
        t.append((["manu delago", "ману делаго", "мануэл* делаго", "мануэ* делаго", "parasol peak", "hang massive", "ханг массив*"],
                  Band("handpan-band", chords: [i("hang"), i("strings-ensemble"), i("grand-steinway")], bass: [i("upright-pizz"), i("contrabass"), i("bass-flatwound")],
                       lead: [i("trumpet"), i("cello-solo"), i("concert-flute")], kit: "kit-studio", kits: ["kit-studio", "kit-hand-percussion"], genre: .world, signature: 1)))
        // 80 · Indian music and its fusions (Anoushka Shankar, Manu Delago's "Secret Heart"): a recorded tabla in its own cycles.
        // The library has no sitar yet: the strumstick, a fretted lute with drone strings, stands in for it.
        t.append((["tabla", "табл*", "indian", "индийск*", "raga", "рага", "sitar", "ситар*", "tanpura*", "tampura*", "танпур*", "тампур*", "anoushka shankar", "ravi shankar", "шанкар*", "hindustani", "bollywood", "болливуд*"],
                  Band("indian", chords: [i("strumstick"), i("psaltery"), i("dan-tranh")], bass: [i("contrabass"), i("bass-flatwound"), i("upright-pizz")],
                       lead: [i("concert-flute"), i("violin-solo"), i("strumstick")], kit: "kit-tabla", kits: ["kit-tabla", "kit-frame-drums"], genre: .world)))
        // 84 · Persian, Arabic and Turkish music: the psaltery for the kanun, a gut-string guitar for the oud, a violin, the frame drums.
        t.append((nearEastWords, nearEast))
        // 80 · Percussive fingerstyle: the guitarist drums on the body.
        t.append((["fingerstyle", "finger style", "фингерстайл*", "percussive guitar", "percussive acoustic guitar", "перкуссионн* гитар*", "tommy emmanuel", "andy mckee", "mike dawes", "jon gomm"],
                  Band("fingerstyle", chords: [i("steel-guitar"), i("nylon-guitar-v2"), i("ukulele")], bass: [i("upright-pizz"), i("bass-flatwound"), i("bass-finger")],
                       lead: [i("steel-guitar"), i("nylon-guitar-v2")], kit: "kit-guitar-body", kits: ["kit-guitar-body", "kit-cajon"], genre: .acoustic, signature: 2)))
        // 78 · Hermanos Gutiérrez and the desert western: reverb-soaked clean electric guitar and lap steel over a sparse
        // hand-percussion pulse, a round bass. (A guitar request must not end up as keys only.)
        t.append((["hermanos gutierrez", "hermanos gutiérrez", "гутьеррес*", "гутьеррез*", "desert western", "desert blues", "spaghetti western", "morricone", "моррикон*", "вестерн*", "tex mex", "текс мекс"],
                  Band("desert-western", chords: [i("electric-clean"), i("steel-guitar"), i("electric-muted")],
                       bass: [i("bass-flatwound"), i("upright-pizz"), i("bass-finger")], lead: [i("steel-guitar"), i("electric-clean")],
                       kit: "kit-hand-percussion", kits: ["kit-brushes"], genre: .world)))
        t.append((["city pop", "citypop", "сити поп", "ситипоп"],
                  Band("city-pop", chords: [i("rhodes"), i("electric-clean"), i("piano-v2"), i("electric-muted"), i("vibes")],
                       bass: [i("bass-finger"), i("bass-flatwound"), synthBass], lead: [i("sax-alto"), i("vibes"), softLead],
                       kit: "kit-studio", kits: ["kit-lofi"], genre: .pop)))
        t.append((["k pop", "kpop", "к поп", "кпоп", "корейск* поп*"],
                  Band("k-pop", chords: [i("piano-v2"), pad, pluck, i("electric-clean"), i("rhodes")],
                       bass: [synthBass, i("bass-finger"), i("bass-vintage")], lead: [pluck, softLead, i("glockenspiel")],
                       kit: "kit-studio", kits: ["kit-lofi"], genre: .pop)))
        t.append((["dream pop", "dreampop", "дрим поп", "shoegaze", "shoegazing", "шугейз*"],
                  Band("dream-pop", chords: [pad, i("electric-clean"), i("rhodes"), i("strings-ensemble"), i("tex-bowed-vibes")],
                       bass: [i("bass-finger"), synthBass, i("bass-vintage")], lead: [i("glockenspiel"), i("vibes"), softLead],
                       kit: "kit-studio", kits: ["kit-lofi", "kit-rock"], genre: .pop)))
        t.append((["trip hop", "triphop", "трип хоп", "трипхоп", "massive attack", "portishead"],
                  Band("trip-hop", chords: [i("rhodes"), i("upright-piano"), i("strings-ensemble"), pad, i("electric-muted")],
                       bass: [i("bass-finger"), i("upright-pizz"), synthBass], lead: [i("trumpet-muted"), i("vibes"), i("cello-solo")],
                       kit: "kit-lofi", kits: ["kit-studio", "kit-brushes"], genre: .lofi)))
        t.append((["surf", "surf rock", "surf music", "серф*", "dick dale", "дик дейл"],
                  Band("surf", chords: [i("electric-clean"), i("archtop-guitar"), i("electric-muted"), i("organ-drawbar")],
                       bass: [i("bass-vintage"), i("bass-finger")], lead: [i("electric-clean"), i("vibes"), i("organ-drawbar")],
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock, signature: 3)))
        t.append((["amapiano", "амапиано", "gqom", "гком"],
                  Band("amapiano", chords: [i("rhodes"), pad, i("piano-v2"), pluck, i("kalimba")],
                       bass: [synthBass, i("bass-finger"), i("upright-pizz")], lead: [i("kalimba"), i("concert-flute"), i("sax-alto"), softLead],
                       kit: "kit-studio", kits: ["kit-african", "kit-hand-percussion"], genre: .afro)))
        // 74: the heavy styles, each its own band (they were all "punk").
        t.append((["rapcore", "рэпкор*", "rap rock", "рэп рок", "rap metal", "рэп метал*", "trap metal", "трэп метал*", "industrial metal", "индастриал метал*", "nu metal", "ню метал*", "numetal", "нюметал*", "нью метал*", "ньюметал*", "ну метал*",
                   // 84: his "nu/alt-metal", with its spellings (a hyphen or a slash splits the words).
                   "alt metal", "altmetal", "альт метал*", "альтметал*", "nu alt metal", "nu alternative metal", "ню альт метал*", "нью альт метал*", "post hardcore", "пост хардкор*", "papa roach", "корн", "дефтонс*", "фолинг ин реверс", "linkin park", "линкин парк*", "korn", "limp bizkit", "лимп бизкит*", "static x", "статик икс*", "slipknot", "слипкнот*", "system of a down", "rage against the machine", "deftones",
                   "falling in reverse", "фоллинг ин реверс", "bring me the horizon", "bad omens", "metalcore", "металкор*", "djent", "джент", "breakdown", "брейкдаун*", "альтернатив* метал*", "alternative metal"],
                  Band("nu-metal", chords: [i("electric-overdrive"), i("electric-muted"), i("piano-v2"), i("electric-clean")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], kit: "kit-rock", kits: ["kit-studio"], genre: .rock, signature: 1)))
        // 84: an orchestra over the guitars.
        t.append((["symphonic metal", "симфоническ* метал*", "nightwish", "folk metal", "фолк метал*", "celtic metal", "viking metal", "pagan metal"],
                  Band("symphonic-metal", chords: [i("electric-overdrive"), i("electric-muted"), i("strings-tremolo")], bass: [i("bass-vintage"), i("bass-finger")], lead: [i("strings-ensemble"), i("violins")],
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock, signature: 1)))
        t.append((["metal", "heavy metal", "метал", "металл", "метала", "металом", "метале", "metallica", "металлика", "металлик*", "rammstein", "рамштайн*", "iron maiden", "айрон мэйден*", "motorhead", "black sabbath",
                   "slayer", "megadeth", "pantera"],
                  Band("metal", chords: [i("electric-overdrive"), i("electric-muted"), i("organ-church"), i("strings-tremolo")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], kit: "kit-rock", kits: ["kit-studio"], genre: .rock, signature: 1)))
        t.append((["hard rock", "хард рок", "scorpions", "скорпионс*", "скорпионз*", "ac dc", "acdc", "guns n roses", "guns and roses", "ганс н роузес", "deep purple", "дип перпл", "led zeppelin", "лед зеппелин*", "aerosmith", "тяжел* рок*", "the offspring", "blues rock", "блюз рок*", "psychedelic rock", "психоделич* рок*", "space rock", "спейс рок*", "southern rock",
                   "classic rock", "heavy rock", "классическ* рок*", "классик рок*", "хэви рок*", "хеви рок*"],
                  Band("hard-rock", chords: [i("electric-overdrive"), i("electric-clean"), i("organ-drawbar"), i("honky-tonk")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], lead: [i("electric-clean"), i("organ-drawbar"), i("harmonica")],
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock, signature: 1)))
        t.append((["grunge", "гранж*", "грандж*", "garage rock", "гараж* рок*", "post grunge", "nirvana", "нирван*", "pearl jam", "soundgarden", "alice in chains"],
                  Band("grunge", chords: [i("electric-overdrive"), i("electric-muted"), i("electric-clean"), i("archtop-guitar")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], kit: "kit-rock", kits: ["kit-studio"], genre: .rock, signature: 1)))
        t.append((["indie rock", "инди рок*", "folk rock", "фолк рок*", "post punk", "postpunk", "пост панк*", "постпанк*", "new wave", "нью вейв", "нью уэйв",   // 84
                   "alternative rock", "alt rock", "альт рок*", "альтернатив* рок*", "альтернатива", "альтернативу", "альтернативка", "альтернатив* музык*", "alternative music", "britpop", "kasabian", "касабиан*", "industrial rock", "индастриал*", "evanescence", "radiohead", "arctic monkeys", "foo fighters"],
                  Band("alt-rock", chords: [i("electric-clean"), i("electric-overdrive"), i("electric-muted"), i("rhodes"), i("piano-v2")],
                       bass: [i("bass-finger"), i("bass-vintage"), i("bass-flatwound")], lead: [i("organ-drawbar"), i("glockenspiel"), i("electric-clean")],
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock, signature: 3)))
        t.append((["punk*", "панк*", "emo", "эмо", "ramones", "sex pistols", "green day"],
                  Band("punk", chords: [i("electric-overdrive"), i("electric-muted"), i("electric-clean")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], kit: "kit-rock", kits: ["kit-studio"], genre: .rock, signature: 1)))
        t.append((["indie", "инди"],
                  Band("indie", chords: [i("rhodes"), i("electric-clean"), i("piano-v2"), i("ukulele"), i("vibes")],
                       bass: [i("bass-finger"), i("bass-vintage"), i("upright-pizz")], lead: [i("glockenspiel"), i("vibes"), i("xylophone"), i("kalimba")],
                       kit: "kit-studio", kits: ["kit-lofi", "kit-rock"], genre: .pop)))
        t.append((["ballad*", "баллад*", "lullaby", "lullabies", "колыбельн*"],
                  Band("ballad", chords: [i("grand-steinway"), i("piano-v2"), i("upright-piano"), i("nylon-guitar-v2"), i("rhodes")],
                       bass: [i("bass-finger"), i("upright-pizz"), i("contrabass")], lead: [i("strings-ensemble"), i("violins"), i("cello-solo"), i("concert-flute")],
                       kit: "kit-brushes", kits: ["kit-studio"])))
        t.append((["ambient", "эмбиент*", "амбиент*", "meditat*", "медитац*", "медитатив*", "new age", "нью эйдж", "эмбиэнт*", "амбиэнт*", "drone"] + NamedMusic.restPurposes + ["sleep music", "music for sleep*", "музык* для сна"],
                  Band("ambient", chords: [i("strings-ensemble"), pad, i("concert-harp"), i("tex-bowed-vibes"), i("organ-church")],
                       // 84: held cellos, a soft synth or a round bass; a double bass is a jazz trio's («снова тянет контрабас»).
                       bass: [i("cellos"), synthBass, i("bass-flatwound")], lead: [i("hand-chimes"), i("vibes"), i("concert-flute"), i("kalimba")])))
        // 67: Andrey's "space chillout with a light beat": a soft electric band, not the lo-fi trio.
        t.append((["chillout", "chill out", "чиллаут*", "чилаут*", "downtempo", "даунтемп*", "lounge", "лаунж*", "космическ*", "space", "carbon based lifeforms"],
                  Band("chillout", chords: [i("rhodes"), pad, i("upright-piano"), i("concert-harp"), i("vibes")],
                       bass: [i("bass-finger"), synthBass, i("bass-flatwound")], lead: [i("vibes"), softLead, i("concert-flute"), i("sax-alto")], genre: .lofi)))
        t.append((["marching band", "marching brass", "военн* марш*", "духов* марш*"],   // 84
                  Band("marching-band", chords: [i("brass-section"), i("french-horn"), i("trombone")], bass: [i("tuba"), i("trombone")], lead: [i("trumpet"), i("piccolo"), i("clarinet")],
                       kit: "kit-orchestral", kits: ["kit-studio"], genre: .rock, signature: 1)))
        t.append((["cinematic", "кинематограф*", "film score", "film music", "movie music", "музык* для кино", "музык* для фильм*", "киномузык*", "soundtrack*", "саундтрек*", "epic", "эпическ*", "эпичн*", "orchestra*", "оркестр*", "symphon*", "симфон*", "brass band", "wind band", "military band", "брасс бэнд", "trailer", "трейлер*", "taiko*", "тайко"],
                  Band("cinematic", chords: [i("strings-ensemble"), i("violins"), i("grand-steinway"), i("concert-harp")],
                       bass: [i("cellos"), i("contrabass"), i("upright-arco")], lead: [i("french-horn"), i("trumpet"), i("oboe"), i("violin-solo")],
                       kit: "kit-orchestral", genre: .rock, yields: true)))
        t.append((["classical", "классическ* музык*", "chamber", "камерн*", "baroque", "барокко", "string quartet", "квартет*", "wind quartet", "woodwind quartet", "wind quintet", "woodwind quintet", "brass quartet", "brass quintet", "духов* квинтет*", "квинтет* духов*", "квинтет* деревянн*",
                   "классика", "классику", "классикой", "neoclassical", "neo classical", "неокласс*"],
                  Band("classical", chords: [i("strings-ensemble"), i("violins"), i("grand-steinway"), i("concert-harp"), i("harpsichord")],
                       bass: [i("cello-solo"), i("cellos"), i("contrabass")], lead: [i("violin-solo"), i("concert-flute"), i("oboe"), i("clarinet")], beat: false)))
        t.append((["edm", "эдм", "hardstyle", "хардстайл*", "hardbass", "хардбас*", "hardcore techno", "trance", "транс", "psytrance", "psy trance", "псайтранс*", "псай транс*", "eurodance", "евродэнс*", "евроденс*", "future bass",
                   "breakbeat", "брейкбит*", "big beat", "электронн*", "электроник*"],
                  Band("edm", chords: [pad, pluck, softLead, i("piano-v2")], bass: [synthBass, i("bass-finger")], lead: [pluck, softLead, i("glockenspiel")], genre: .house)))
        return t
    }

    static let nearEastWords = ["triangular dream", "persian", "iranian", "персидск*", "иранск*", "arabic", "arabian", "арабск*", "turkish", "турецк*", "middle eastern", "ближневосточн*",
                                "belly dance", "bellydance", "тан* живота", "oriental", "eastern music", "восточн* музык*", "восточн* мелоди*", "восточн* мотив*", "восточн* песн*", "восточн* стил*"]
    /// 84 · Who plays beside a tombak, a darbuka or a kanun. It yields to a genre the words also name ("Arabic trap").
    static let nearEast = Band("near-east", chords: [i("psaltery"), i("nylon-guitar-v2"), i("strings-ensemble")], bass: [i("contrabass"), i("upright-pizz"), i("bass-flatwound")],
                               lead: [i("violin-solo"), i("clarinet"), i("concert-flute")], kit: HandDrums.kitID, genre: .world, yields: true)

    /// Every genre's band (a switch, so a new genre must choose): bands play recorded
    /// instruments, electronic styles their synths; kits stay the genre's (`RecordedKits`).
    static func band(for genre: BeatPreset.Genre) -> Band {
        let id = genre.rawValue
        switch genre {
        case .trap: return Band(id, chords: [pad, pluck, i("piano-v2"), i("glockenspiel")], bass: [synthBass], lead: [i("glockenspiel"), i("kalimba"), softLead])
        case .drill: return Band(id, chords: [i("strings-spiccato"), pad, pluck, i("piano-v2")], bass: [synthBass])
        case .phonk: return Band(id, chords: [pluck, pad, i("electric-muted"), i("rhodes")], bass: [synthBass])
        case .boomBap: return Band(id, chords: [i("rhodes"), i("piano-v2"), i("electric-muted"), i("upright-piano"), i("vibes")],
                                   bass: [i("upright-pizz"), i("bass-finger"), i("bass-vintage")])
        case .westCoast: return Band(id, chords: [i("rhodes"), pad, i("electric-muted"), i("piano-v2")], bass: [synthBass, i("bass-finger"), i("bass-flatwound")],
                                     lead: [softLead, i("sax-alto"), i("vibes")])
        case .lofi: return Band(id, chords: [i("rhodes"), i("electric-clean"), i("upright-piano"), i("piano-v2"), i("nylon-guitar-v2")],
                                bass: [i("upright-pizz"), i("bass-flatwound"), i("bass-finger")], lead: [i("vibes"), i("electric-clean"), i("kalimba"), i("concert-flute")])
        case .rnb: return Band(id, chords: [i("rhodes"), i("electric-clean"), i("piano-v2"), i("grand-steinway"), i("vibes")], bass: [i("bass-flatwound"), i("bass-finger"), synthBass])
        case .pop: return Band(id, chords: [i("piano-v2"), i("steel-guitar"), i("electric-clean"), i("rhodes"), i("ukulele")], bass: [i("bass-finger"), synthBass, i("bass-vintage")])
        case .house: return Band(id, chords: [i("grand-steinway"), i("piano-v2"), i("rhodes"), pad], bass: [synthBass, i("bass-finger")])
        case .techno: return Band(id, chords: [pad, pluck, softLead], bass: [synthBass], lead: [pluck, softLead])
        case .garage: return Band(id, chords: [i("organ-drawbar"), i("rhodes"), pad, i("piano-v2")], bass: [synthBass, i("bass-finger")])
        case .dnb, .bass: return Band(id, chords: [pad, i("rhodes"), pluck, i("strings-ensemble")], bass: [synthBass])
        case .reggaeton: return Band(id, chords: [pluck, pad, i("piano-v2"), i("nylon-guitar-v2")], bass: [synthBass, i("bass-finger")])
        case .jersey: return Band(id, chords: [pluck, pad, softLead, i("piano-v2")], bass: [synthBass])
        case .electro: return Band(id, chords: [pluck, pad, softLead], bass: [synthBass])
        case .afro: return Band(id, chords: [i("rhodes"), i("electric-muted"), i("mbira"), i("kalimba"), i("balafon")], bass: [i("bass-finger"), i("bass-vintage"), i("upright-pizz")],
                                lead: [i("kalimba"), i("mbira"), i("concert-flute")])
        case .funk: return Band(id, chords: [i("electric-muted"), i("rhodes"), i("organ-drawbar"), i("piano-v2")], bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")],
                                lead: [i("brass-section"), i("sax-tenor"), i("trombone")])
        case .rock: return Band(id, chords: [i("electric-overdrive"), i("electric-clean"), i("electric-muted"), i("organ-drawbar"), i("piano-v2"), i("archtop-guitar")],
                                bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], lead: [i("electric-clean"), i("organ-drawbar"), i("harmonica")], signature: 3)
        case .synthwave: return Band(id, chords: [pad, pluck, softLead, i("rhodes")], bass: [synthBass, i("bass-finger")], lead: [softLead, i("sax-alto"), pluck])
        case .chiptune: return Band(id, chords: [pluck, softLead, pad], bass: [synthBass], lead: [softLead, pluck])
        case .jazz: return Band(id, chords: [i("grand-steinway"), i("rhodes"), i("archtop-guitar"), i("upright-piano"), i("vibes")],
                                bass: [i("upright-pizz"), i("contrabass"), i("upright-arco")], lead: [i("sax-tenor"), i("trumpet"), i("vibes"), i("clarinet")])
        case .world: return Band(id, chords: [i("dan-tranh"), i("kalimba"), i("mbira"), i("balafon")], bass: [i("upright-pizz"), i("bass-finger"), i("upright-arco")],
                                 lead: [i("concert-flute"), i("ocarina"), i("recorder")])
        case .acoustic: return Band(id, chords: [i("upright-piano"), i("steel-guitar"), i("nylon-guitar-v2"), i("ukulele"), i("strumstick")],
                                    bass: [i("upright-pizz"), i("bass-finger"), i("contrabass")])
        }
    }

    // MARK: 74 · Variety helpers

    /// The kits a band may play, its own first (`kit`, then `kits`), without repeats; empty when the
    /// band leaves the kit to the beat and the words.
    static func kitOptions(_ band: Band) -> [String] {
        var options: [String] = []
        for kit in (band.kit.map { [$0] } ?? []) + band.kits where !options.contains(kit) { options.append(kit) }
        return options
    }

    /// One of the band's kits for `seed` (0: the band's own kit); nil when it names none. Pure.
    static func kit(of band: Band, seed: UInt64) -> String? {
        let options = kitOptions(band)
        return options.isEmpty ? nil : options[Int(seed % UInt64(options.count))]
    }

    /// The bands a request that names no style may fall to: broad, safe, never a rare one.
    static let safeBandIDs = ["pop", "indie", "folk", "lofi", "ambient", "rock-ballad", "soul", "jazz-trio", "funk", "synthwave"]

    /// 84: the ones for a backing to play over («подложка без хэндпана» got a rock kit and a strumming electric guitar).
    static let calmBandIDs = ["folk", "ambient", "soul", "jazz-trio", "lofi"]

    /// A broad band for a seed when the words name no style (a pure function of the seed; seeds
    /// that follow each other are spread by a mixing step).
    static func bandBySeed(_ seed: UInt64, among ids: [String] = safeBandIDs) -> Band {
        let all = styles.map(\.band) + BeatPreset.Genre.allCases.map(band(for:))
        let safe = ids.compactMap { id in all.first { $0.id == id } }
        var z = seed &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return safe[Int(z % UInt64(safe.count))]
    }

    /// Band ids whose texture and drum style are those of an older band (the heavy styles were all
    /// "punk"; the new styles borrow the nearest older one), so nothing downstream needs a new entry.
    static let textureAlias: [String: String] = [
        "near-east": "world", "handpan-band": "world", "secret-heart": "world",
        "ska-punk": "punk", "nu-metal": "punk", "metal": "punk", "grunge": "punk", "hard-rock": "rock", "alt-rock": "rock", "surf": "rock",
        "metal-ballad": "rock-ballad", "disco": "funk", "soul": "rnb", "city-pop": "pop", "k-pop": "pop", "dream-pop": "chillout", "trip-hop": "chillout",
        "balkan": "celtic", "amapiano": "house", "indian": "celtic", "fingerstyle": "folk",
        "gypsy-jazz": "jazz-trio", "klezmer": "celtic", "delta-blues": "blues", "bachata": "latin", "symphonic-metal": "punk", "chanson": "folk", "fado": "folk", "marching-band": "cinematic",
    ]
    static let drumAlias: [String: String] = [
        "ska-punk": "punk", "nu-metal": "punk", "metal": "punk", "grunge": "punk", "metal-ballad": "rock-ballad", "disco": "funk", "soul": "gospel",
        "desert-western": "folk", "fingerstyle": "folk", "city-pop": "indie", "k-pop": "indie", "dream-pop": "indie", "trip-hop": "chillout", "balkan": "folk", "amapiano": "edm",
        "gypsy-jazz": "jazz-trio", "klezmer": "folk", "delta-blues": "blues", "bachata": "latin", "symphonic-metal": "punk", "chanson": "folk", "fado": "folk",
    ]

    // MARK: Reading the words

    /// The band of the style the words name: a style of the table, else the genre they point to;
    /// nil when they name no style. 84: the exact style beats a broad word before it (`exact(_:)`).
    public static func band(for text: String) -> Band? {
        // 84: Persian, Arabic and Turkish music, or its drums: the instruments they play with (`HandDrums.band`).
        if let eastern = HandDrums.band(for: text) { return eastern }
        let words = RulesBackingComposer.positiveGenreWords(text)
        if let named = exact(words), !named.band.yields { return named.band }
        return style(text) ?? RecordedKits.genre(in: text).map(band(for:))
    }

    /// The style of the table the words name, or nil when they name none or mean a genre. At the same word
    /// the table's more specific style wins ("rock ballad", "bossa nova"); a loose word gives way to a genre
    /// the words point to, also by an instrument ("cinematic handpan").
    static func style(_ text: String) -> Band? {
        guard let named = exact(RulesBackingComposer.positiveGenreWords(text)), !named.key.isEmpty else { return nil }
        return named.band.yields && RecordedKits.genre(in: text) != nil ? nil : named.band
    }

    /// Whether the key's words start `words`.
    static func starts(_ words: [String], key: String) -> Bool {
        let parts = key.split(separator: " ").map(String.init)
        guard !parts.isEmpty, words.count >= parts.count else { return false }
        return parts.indices.allSatisfy { offset in
            let part = parts[offset], word = words[offset]
            return part.hasSuffix("*") ? word.hasPrefix(part.dropLast()) : word == part
        }
    }

    /// 73 · "Rock anthem with big guitars": the bare word "guitar" reads as the steel-string acoustic, which then beat the
    /// rock band's overdriven guitar. A bare "guitar" follows the style's own guitar (the rock band's overdrive, the
    /// indie band's clean guitar); only a word that says which guitar (acoustic, steel, nylon, classical, folk,
    /// flamenco…) keeps the acoustic. Songs of no style keep the acoustic, as before.
    /// 84: an "electric guitar" is the overdriven one in a style that lives on it ("metal, electric guitars"), and a "clean guitar" the clean one.
    public static func resolvingBareGuitar(_ instruments: BackingPlan.Instruments, words: String) -> BackingPlan.Instruments {
        var result = instruments
        // 84: "keys" are the style's own keyboard: the electric piano of a funk band, the organ of a rock band.
        if result.chords == "piano-v2" || result.melody == "piano-v2", InstrumentRequest.readings(InstrumentRequest.words(words)).contains(where: { $0.entry.id == "piano-v2" && $0.isKeys(in: words) }),
           let own = band(for: words)?.chords.lazy.compactMap({ sound -> String? in
               guard case .instrument(let id) = sound, let entry = InstrumentCatalog.entry(id), id != "organ-church", InstrumentRequest.isKeyboard(entry), !InstrumentRequest.refuses(id, in: words) else { return nil }
               return id
           }).first {
            if result.chords == "piano-v2" { result.chords = own } else { result.melody = own }
        }
        guard let guitar = result.chords, ["steel-guitar", "electric-clean", "electric-muted"].contains(guitar), let first = band(for: words)?.chords.first,
              case .instrument(let id) = first, InstrumentCatalog.entry(id)?.family == .guitar else { return result }
        // "Palm muted guitars" in metal are its distorted ones.
        if guitar == "electric-muted" { if id == "electric-overdrive", !namesCleanGuitar(words) { result.chords = id }; return result }
        // Flamenco and bossa nova have a guitar of their own, with nylon strings.
        let steel = ["acoustic", "акустич", "steel", "стальн", "folk", "фолк", "country", "кантри"].contains { words.lowercased().contains($0) }
        if id == "nylon-guitar-v2", result.chords == "steel-guitar", !steel { result.chords = id; return result }
        if result.chords == "electric-clean" ? id != "electric-overdrive" : namesAcousticGuitar(words) { return result }
        result.chords = id == "electric-overdrive" && namesCleanGuitar(words) ? "electric-clean" : id
        return result
    }

    /// 84 · "Clean electric guitars", «чистая гитара», "a guitar with a clean tone", "a guitar without distortion"; "a clean guitar intro" is about one part.
    static func namesCleanGuitar(_ words: String) -> Bool {
        if InstrumentRequest.readings(InstrumentRequest.words(words)).contains(where: { $0.negated && $0.entry.id == "electric-overdrive" }) { return true }
        let list = RulesBackingComposer.positiveGenreWords(words)
        let parts = ["intro", "verse", "bridge", "outro", "break", "interlude", "интро", "вступ", "куплет", "бридж", "аутро", "проигрыш"]
        return list.indices.contains { index in
            guard ["guitar", "гитар", "электрогитар"].contains(where: { list[index].hasPrefix($0) }) else { return false }
            return list[max(0, index - 2)..<min(list.count, index + 5)].contains { word in ["clean", "чист", "undistorted"].contains { word.hasPrefix($0) } }
                && !list[(index + 1)...].prefix(3).contains { word in parts.contains { word.hasPrefix($0) } }
        }
    }

    /// 73 · Whether the words say which guitar they mean, the acoustic one: «акустическая», "steel", "nylon", "classical", "folk"…
    /// 84: in a loud style the word has to stand by the guitar: «классический рок с гитарами» and "metal, acoustic drums, guitars" mean the
    /// distorted one.
    static func namesAcousticGuitar(_ words: String) -> Bool {
        let kinds = ["acoustic", "акустич", "steel", "стальн", "nylon", "нейлон", "classical", "классич", "folk", "фолк", "spanish", "испанск",
                     "flamenco", "фламенко", "bossa", "босса", "country", "кантри", "unplugged", "campfire", "у костра", "бард"]
        if let band = band(for: words), loud.contains(band.id) {
            let list = RulesBackingComposer.genreWords(words)
            func isKind(_ index: Int) -> Bool { list.indices.contains(index) && kinds.contains { list[index].hasPrefix($0) } }
            func isStyle(_ index: Int) -> Bool { list.indices.contains(index) && !named(in: [list[index]]).filter { loud.contains($0.band.id) }.isEmpty }
            return list.indices.contains { index in
                guard list[index].hasPrefix("guitar") || list[index].hasPrefix("гитар") else { return false }
                // "acoustic guitar", "steel string guitar", «гитара акустическая»; "folk rock guitar" is a rock guitar.
                return isKind(index - 1) || isKind(index + 1) || (isKind(index - 2) && !isStyle(index - 1))
            }
        }
        let text = words.lowercased()
        return kinds.contains { text.contains($0) }
    }

    private static func isSynth(_ sound: Sound) -> Bool { if case .synth = sound { true } else { false } }

    private static func isGuitarsOnly(_ sounds: [Sound]) -> Bool {
        !sounds.isEmpty && sounds.allSatisfy { if case .instrument(let id) = $0 { InstrumentCatalog.entry(id)?.family == .guitar } else { false } }
    }

    /// 65 · The genre the offline composers play for a style the genres do not name (flamenco: the
    /// acoustic beats, folk: acoustic, gospel: R&B); nil otherwise.
    /// 84: a groove without a style («Чистый грув») is funk, not pop with a string section.
    public static func fallbackGenre(for text: String) -> BeatPreset.Genre? { enabled ? style(text)?.genre ?? (namesGroove(text) ? .funk : nil) : nil }
    /// «Чистый грув», "pure groove", "just a groove": the beat is the song, from the first bar.
    static func namesPureGroove(_ words: [String]) -> Bool {
        words.indices.contains { index in
            guard words[index].hasPrefix("groove") || words[index].hasPrefix("грув"), index > 0 else { return false }
            let before = ["a", "the"].contains(words[index - 1]) && index > 1 ? words[index - 2] : words[index - 1]
            return ["pure", "just", "only", "only", "nothing-but", "только", "просто", "лишь", "голый", "один"].contains(before) || before.hasPrefix("чист")
        }
    }
    static func namesGroove(_ text: String) -> Bool { RulesBackingComposer.positiveGenreWords(text).contains { $0 == "groove" || $0 == "grooves" || $0.hasPrefix("грув") } }

    /// False when the style is played without drums (classical).
    public static func wantsBeat(_ text: String) -> Bool { enabled ? style(text)?.beat ?? true : true }

    /// True when the words name a style of the table that plays with drums ("flamenco guitar",
    /// "reggae guitar"): its beat, though the words name only melodic instruments.
    static func bringsBeat(_ text: String) -> Bool { enabled && style(text)?.beat == true }

    // MARK: Availability

    /// Whether the app plays the instrument from its own recordings (no download) on `role`.
    public static func available(_ id: String, role: TrackRole) -> Bool {
        guard let entry = InstrumentCatalog.entry(id), entry.fits(role), entry.core != nil else { return false }
        return role != .drums || entry.isKit
    }

    /// Whether `sound` can play on `role`: an available instrument, or a synth preset that exists.
    static func playable(_ sound: Sound, role: TrackRole) -> Bool {
        switch sound {
        case .instrument(let id): available(id, role: role)
        case .synth(let name): role != .drums && SynthPatch.presets.contains { $0.name == name }
        }
    }

    // MARK: The lineup

    /// Where a style's lead may go: nowhere (the musician's own parts), a new melody track (a new
    /// form), or the lead track a generator already wrote (the track builder). `elsewhere`: the
    /// caller writes the melody and puts its instrument on (the whole song's guide), so no melody
    /// instrument is chosen here at all.
    public enum LeadPlace: Sendable { case none, newTrack, existingTrack, elsewhere }

    /// What plays a song's tracks after a plan: catalog ids for `ClaudeBacking.applyInstruments` and
    /// built-in synths for the roles the band plays on one.
    public struct Lineup: Equatable, Sendable {
        public var instruments: BackingPlan.Instruments
        public var synths: [TrackRole: String] = [:]
        /// "only piano", «только пианино»: nothing but what the words name plays.
        public var only = false
        /// "no bass", «без баса», or "only …" without a bass: no bass plays (`removeBass`, `restBass`).
        public var refusesBass = false
        /// "no drums" or "only …" without drums: no beat.
        public var refusesDrums = false
        /// The style's band, when the words name one.
        public var band: Band?
    }

    /// The instruments a song's tracks end up with. Per role, in order: what the plan names
    /// (Claude's answer, the offline plan) unless the musician refuses it; what the musician names;
    /// else the style's band, when the words name a style, the track is not locked and the musician
    /// refuses nothing of it. The lead is filled only where `lead` allows and the plan chose no
    /// instruments of its own (an answer that picks a band and leaves the melody "" wants no lead).
    /// A handpan scale keeps its chords instrument; "keep my sounds" and "only …" fill nothing.
    /// 66: with a style profile, a substitute plays the replaced instrument's role whatever the plan
    /// picks ("cello instead of double bass": the cello on the bass, no double bass anywhere), a
    /// sub-family plays its own band (London jazz: grand piano, arco bass, tenor sax), an acoustic
    /// profile plays no synths and the profile's kit comes before the band's.
    /// 84: what the words name is heard: an answer that picked something else on its track gives way, unless it plays the named one (or a
    /// recording of its kind, `InstrumentRequest.kin`) on another track or in a part of its own (`inParts`). What the words refuse, and what the
    /// musician plays (`OwnInstrument`), is on no track.
    public static func lineup(words: String, plan: BackingPlan.Instruments?, project: Project, lead: LeadPlace, profile: MusicStyleProfile? = nil,
                              variation: UInt64 = 0, recent: [GenerationFingerprint] = [], unnamedBand: Bool = false, inParts: [String] = []) -> Lineup {
        var plan = plan
        // 84: "Acoustic & handpan" is the title of a style chip: its handpan plays the chords only where the musician's own words name nobody for them.
        let plain = MusicianWords.withoutChips(words)
        let source = plain != words && InstrumentRequest.instruments(in: plain).contains(where: IntroLead.playsChords) ? plain : words
        var named = profile.map { $0.instruments(in: source) ?? BackingPlan.Instruments() } ?? InstrumentRequest.plan(source) ?? BackingPlan.Instruments()
        let only = InstrumentRequest.namesOnly(words)
        let refused = InstrumentRequest.Refusals(words), own = OwnInstrument.kin(in: words)
        let wantsBass = InstrumentRequest.mentionsBass(words)
        let refusesBass = InstrumentRequest.refusesBass(words) || (only && named.bass == nil && !wantsBass)
        let refusesDrums = InstrumentRequest.refusesRhythm(words) || (only && !InstrumentRequest.wantsRhythm(words))
        let syntheticKitRefused = InstrumentRequest.refusesSyntheticDrums(words)
        // 74: words that name no style ("a song for the evening") fall to one of the broad bands by seed, not to the same default piano
        // every time (only where the caller asks: a new song).
        // 84: a groove brings a funk band, a backing one of the calm ones.
        let unnamed = !unnamedBand ? nil : namesGroove(words) ? Self.band(for: .funk) : bandBySeed(variation &+ UInt64(recent.count), among: OwnInstrument.isBacking(words) ? calmBandIDs : safeBandIDs)
        let namedBand = enabled ? profile?.subFamily?.band ?? Self.band(for: words) : nil, band = enabled ? namedBand ?? unnamed : nil
        named = resolvingBareGuitar(named, words: words)
        // 84: a style that stands on its distorted guitar (metal, punk) keeps it under an oud, a saz or a piano: whatever is no guitar leads there.
        let ownGuitars = band.map { $0.signature > 0 && Self.isGuitarsOnly(Array($0.chords.prefix($0.signature))) } ?? false
        let leadsThere = ownGuitars && band?.genre == .rock && !InstrumentRequest.words(source).contains { $0.hasPrefix("guitar") || $0.contains("гитар") }
        // 84: a violin, a trumpet or a harmonica named alone took the chords, and the style's lead played beside it. It leads.
        if !only, let band, lead != .elsewhere, named.melody == nil, let line = named.chords, MissingSounds.leads(line) || leadsThere, band.chords.first != .instrument(line) {
            named.melody = line; named.chords = nil
            // The rules' plan repeats what the words name (`RulesBackingComposer.plan`): it moves with them.
            if plan?.chords == line, plan?.melody == nil { plan?.chords = nil }
        }
        // 84: "metal with a violin and a flute": two of them take turns over its guitars (`NamedPlayers.seat`).
        if !only, leadsThere, lead == .newTrack, named.melody != nil, let line = named.chords, band?.chords.first != .instrument(line) {
            named.chords = nil
            if plan?.chords == line { plan?.chords = nil }
        }
        // 84: an instrument called late («поздний канун») sings over chords that play from the first bar: another named one's, else the band's.
        let late = lead == .elsewhere ? [] : NamedPlayers.late(source)
        if let line = named.chords, late.contains(line) {
            let other = named.melody.flatMap { id in !late.contains(id) && InstrumentCatalog.entry(id)?.roles.contains(.harmony) == true ? id : nil }
            if other != nil || !only {
                let before = named
                named.chords = other
                if other != nil || named.melody == nil { named.melody = line }
                if plan?.chords == line { plan?.chords = named.chords; if plan?.melody == before.melody { plan?.melody = named.melody } }
            }
        }
        // 84: «две гитары», "a guitar duo": the second one takes the melody, whatever the answer put there.
        let twoGuitars = lead != .elsewhere && named.melody == nil && InstrumentCatalog.entry(named.chords)?.family == .guitar && InstrumentRequest.namesTwoGuitars(source)
        var lineup = Lineup(instruments: BackingPlan.Instruments(), only: only, refusesBass: refusesBass, refusesDrums: refusesDrums, band: band)
        // 84: a guitarist plays over a rhythm guitar where the style stands on one (rock, metal).
        let rhythmGuitar = ownGuitars && InstrumentCatalog.entry(own.first)?.family == .guitar && !["alt-rock", "country", "blues", "rock"].contains(band?.id ?? "")
        let synthsOnly = InstrumentRequest.asksOnlySynths(words)
        func isRefused(_ id: String, _ role: TrackRole? = nil) -> Bool {
            if synthsOnly, role != .drums, InstrumentCatalog.entry(id).map({ $0.family != .synth && !$0.isKit }) == true { return true }
            if own.contains(id), !(rhythmGuitar && role == .harmony) { return true }
            if role == .melody, refused.solos.contains(id) { return true }
            return profile?.replaces(id) == true || InstrumentCatalog.entry(id).map(refused.covers) ?? false
        }
        func value(_ text: String?, _ role: TrackRole) -> String? {
            let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.lowercased() != "none" else { return nil }
            // 84: "a French horn" in an answer is refused with the brass, though its name is no id.
            return isRefused(InstrumentCatalog.repair(trimmed, role: role)?.entry.id ?? trimmed, role) ? nil : trimmed
        }
        // 66: a substitute plays its role, and only that one.
        let roles: [MusicStyleProfile.Role] = [.chords, .bass, .lead, .drums]
        let pinned: [String?] = roles.map { profile?.substitution(for: $0)?.instrument }
        func swapped(_ id: String?, at place: Int) -> String? {
            guard let id, let profile else { return id }
            return profile.substitutions.contains { $0.role != roles[place] && MusicStyleProfile.same($0.instrument, id) } ? nil : id
        }
        // The plan's picks, and what the musician's words name, per role (chords, bass, melody, drums).
        let places: [TrackRole] = [.harmony, .bass, .melody, .drums]
        var picks: [String?] = zip([plan?.chords, plan?.bass, plan?.melody, plan?.drums], places).map(value).enumerated().map { place, pick in
            pinned[place] ?? swapped(pick, at: place)
        }
        // 84: "Acoustic & handpan" (a chip) with «без хэндпана»: the refusal counts.
        let asked: [String?] = zip([named.chords, named.bass, named.melody, named.drums], places).map { id, role in id.flatMap { isRefused($0, role) ? nil : $0 } }
        let kins = InstrumentRequest.wantedKin(source), typed = InstrumentRequest.wantedKin(plain)
        /// The recordings a name stands for; a bare guitar already turned into the style's own (`resolvingBareGuitar`) is any guitar still.
        func kin(_ word: String, in kins: [String: Set<String>]) -> Set<String>? { kins[word] ?? kins.values.first { $0.contains(word) } }
        func honours(_ pick: String?, _ word: String?) -> Bool {
            guard let pick, let word else { return false }
            let id = InstrumentCatalog.repair(pick)?.entry.id ?? pick
            return id == word || pick == word || kin(word, in: kins)?.contains(id) == true
        }
        // 84: an answer that names a band leaves its lead out with "" (the prompt says so), and words that name the chords and the bass name the band.
        let leftOut = plan?.melody?.trimmingCharacters(in: .whitespacesAndNewlines) == "" && (picks[0] != nil || picks[1] != nil)
        let wholeBand = asked[0] != nil && (asked[1] != nil || wantsBass) && asked[2] == nil
        // 84: a kit is no band: with only the drums picked, the app still chooses the rest and its lead.
        let chose = leftOut || wholeBand || OwnInstrument.leads(words) || zip(picks, asked).prefix(3).contains { pick, word in pick != nil && !honours(pick, word) }
        // 84: nor does an answer keep a late one on the chords.
        if let line = picks[0], let word = late.first(where: { honours(line, $0) }), pinned[0] == nil {
            picks[0] = nil
            if !asked.contains(where: { $0 != word && honours(picks[2], $0) }) { picks[2] = line }
        }
        // "Only piano": a lead the answer added is not among the instruments named.
        if only, let lead = picks[2], !asked.contains(where: { honours(lead, $0) }) { picks[2] = nil }
        if twoGuitars, let lead = picks[2], InstrumentCatalog.repair(lead)?.entry.family != .guitar { picks[2] = nil }
        for (place, word) in asked.enumerated() {
            guard let word, kin(word, in: typed) != nil, let entry = InstrumentCatalog.entry(word), !picks.contains(where: { honours($0, word) }), !inParts.contains(where: { honours($0, word) }) else { continue }
            // Its own track, else the other one that can play it; never the place of another instrument the words name.
            let options = place == 0 && lead != .elsewhere ? [0, 2] : place == 2 ? lead == .elsewhere ? [0] : [2, 0] : [place]
            if let free = options.first(where: { option in
                pinned[option] == nil && (option > 2 || entry.fits(places[option])) && !asked.contains { honours(picks[option], $0) }
            }) { picks[free] = word }
        }
        let fills = band != nil && !only && !InstrumentRequest.keepsSounds(words)
        func free(_ role: TrackRole) -> Bool {
            guard let index = InstrumentTargets.track(for: role, in: project) else { return role == .bass || role == .melody }
            return project.tracks[index].locked != true && project.tracks[index].instrumentSample == nil
        }
        // 84: nor does an answer's everyday piano or drum set take the place of what the named style stands on: the handpan of Manu Delago, the distorted
        // guitar of nu metal, the body of a fingerstyle guitar.
        if fills, lead != .existingTrack, let style = namedBand, style.signature > 0 {
            let stands = style.chords.prefix(style.signature).filter { if case .instrument(let id) = $0 { !isRefused(id, .harmony) } else { true } }
            let chosen = (picks.prefix(3).compactMap { $0 } + inParts).map { Sound.instrument(InstrumentCatalog.repair($0)?.entry.id ?? $0) }
            // Another electric guitar is one of metal too, the nylon strings of an oud are not.
            let electric = chosen.contains { if case .instrument(let id) = $0 { id.hasPrefix("electric") } else { false } }
            let plays = (ownGuitars && electric) || chosen.contains(where: stands.contains)
            if !stands.isEmpty, !plays, pinned[0] == nil, picks[0].flatMap({ InstrumentCatalog.repair($0)?.entry }).map(InstrumentRequest.isPiano) == true, !asked.contains(where: { honours(picks[0], $0) }) { picks[0] = nil }
            if let kit = style.kit, !RecordedKits.isPlayedWithSticks(.kit(kit)), case .kit(let id)? = RecordedKits.planWish(picks[3]), ["kit-studio", "kit-rock"].contains(id),
               asked[3] == nil, pinned[3] == nil, !SoftBeats.namesDrummer(source) { picks[3] = nil }
        }
        func pick(_ sounds: [Sound], role: TrackRole) -> Sound? {
            // 66: an acoustic profile plays recorded instruments only; an electronic one a synth bass first.
            var sounds = sounds
            if profile?.isAcoustic == true {
                sounds = sounds.filter { if case .synth = $0 { false } else { true } }
                switch role {
                // 84: a style of guitars alone (two guitars in the desert, flamenco) gets no piano, and the double bass plays only where the
                // style has no recorded bass of its own (an ambient song has).
                case .harmony: if !Self.isGuitarsOnly(sounds) { sounds += [i("grand-steinway"), i("piano-v2")] }
                case .bass: if sounds.isEmpty { sounds = [i("upright-pizz")] }
                default: break
                }
            } else if profile?.isElectronic == true, role == .bass, !sounds.isEmpty {
                sounds = [synthBass] + sounds
            }
            if synthsOnly { sounds = sounds.filter(Self.isSynth) + (role == .bass ? [synthBass] : role == .harmony ? [Self.pad, Self.pluck] : [Self.softLead]) }
            func fits(_ sound: Sound) -> Bool {
                guard playable(sound, role: role) else { return false }
                switch sound {
                // 84: the late kanun is not heard from the first bar as the style's own chords either.
                case .instrument(let id): return !isRefused(id, role) && !(id == "vibes" && refused.bells) && !(role == .harmony && late.contains { id == $0 || kin($0, in: kins)?.contains(id) == true })
                case .synth(let name): return !refused.covers(synth: name, role: role)
                }
            }
            var usable = sounds.filter(fits)
            // 84: the words refuse every sound of the style ("London jazz, no upright bass"), or its synths ("techno, no synths"): the nearest
            // recorded ones play in turn.
            let lostSynths = sounds.contains { if case .synth(let name) = $0 { refused.covers(synth: name, role: role) } else { false } }
            let enough = usable.isEmpty ? 6 : lostSynths ? role == .bass ? 2 : 3 : 0
            if !sounds.isEmpty, usable.count < enough {
                let spare: [Sound] = switch role {
                case .harmony: (lostSynths ? [i("rhodes"), i("electric-clean"), i("piano-v2")] : [i("piano-v2"), i("rhodes"), i("electric-clean")]) + [i("vibes"), i("nylon-guitar-v2"), i("strings-ensemble")]
                case .bass: [i("bass-finger"), i("bass-flatwound"), lostSynths || isRefused("bass-finger") ? i("upright-pizz") : i("cellos")]
                default: [i("electric-clean"), i("vibes"), i("concert-flute")]
                }
                usable += spare.filter { fits($0) && !usable.contains($0) }.prefix(enough - usable.count)
            }
            // 67 · Andrey: "the same keys sound in every draft". A new variation plays the style's next
            // sound (variation 0: the first, as before); each role turns at its own pace.
            guard !usable.isEmpty else { return nil }
            // 84 · The guitar of nu metal, metal, hard rock, grunge and punk is the style: it plays in every variation (a muted
            // guitar, an organ or a piano took its place in three of four) unless the words refuse it.
            if role == .harmony, let band, band.signature > 0 {
                let own = band.chords.prefix(band.signature).filter(usable.contains)
                if !own.isEmpty { usable = own }
            }
            // 84: a style made mostly of synths ("synth pop", "trance") keeps one in every variation: under a piano or a Rhodes the synth bass plays.
            if role == .bass, let band, band.chords.filter(Self.isSynth).count * 2 > band.chords.count, lineup.synths[.harmony] == nil, usable.contains(synthBass) { return synthBass }
            let pace: UInt64 = role == .harmony ? 1 : role == .bass ? 2 : 3
            // 74 · The last songs' sounds in this role weigh less (`Variety`), so a third song in a style does not open on the
            // same instrument again; with no recent songs the legacy rotation is kept.
            let slot: Variety.Slot = role == .harmony ? .chords : role == .bass ? .bass : .lead
            let used = Variety.recentValues(slot, in: recent)
            if !used.isEmpty {
                let soundName: (Sound) -> String = { if case .instrument(let id) = $0 { id } else if case .synth(let name) = $0 { name } else { "" } }
                if let chosen = Variety.pick(usable, slot: slot, seed: variation &+ UInt64(usable.count), recent: used, strict: role == .harmony, name: soundName) { return chosen }
            }
            return usable[Int((variation / pace) % UInt64(usable.count))]
        }
        func fill(_ role: TrackRole, _ sounds: [Sound], allowed: Bool, into slot: WritableKeyPath<BackingPlan.Instruments, String?>, at place: Int) {
            if let chosen = picks[place] ?? asked[place].flatMap({ word in picks.contains { honours($0, word) } ? nil : word }) { lineup.instruments[keyPath: slot] = chosen; return }
            guard allowed, free(role), let sound = pick(sounds, role: role) else { return }
            switch sound {
            case .instrument(let id): lineup.instruments[keyPath: slot] = id
            case .synth(let name): lineup.synths[role] = name
            }
        }
        // 74 · The kit of the band turns like its other sounds: a kit the last songs used weighs less (`Variety`); with no recent
        // songs, or one kit only, it is the band's own.
        func chosenKit(_ band: Band) -> String? {
            // 77 · "No GM / synth / toy drums": the sampled lo-fi kit is a machine's sound too, so a real kit is chosen.
            let options = kitOptions(band).filter { available($0, role: .drums) && !isRefused($0) && !(syntheticKitRefused && $0 == "kit-lofi") }
            let used = Variety.recentValues(.kit, in: recent)
            // 84: nor the band's own where the words leave it out ("folk, no cajon", «джаз без щёток»).
            let own = band.kit.flatMap { options.contains($0) ? $0 : options.first }
            guard options.count > 1, !used.isEmpty else { return own }
            return Variety.pick(options, slot: .kit, seed: variation, recent: used) ?? own
        }
        let melodyTrack = InstrumentTargets.track(for: .melody, in: project)
        let leadFits = switch lead {
        case .none, .elsewhere: false
        case .newTrack: melodyTrack == nil && project.tracks.count < 8
        case .existingTrack: melodyTrack != nil
        }
        let leadAllowed = leadFits && (twoGuitars || (fills && !chose && !InstrumentRequest.asksAccompanimentOnly(words)))
        // 84: under the player's own handpan the chords leave the handpan of the project (or of the last song) for another instrument.
        let harmony = project.tracks.first { $0.role == .harmony }?.studioSound, leaves = harmony.map(own.contains) ?? false
        fill(.harmony, band?.chords ?? (leaves ? [i("rhodes"), i("strings-ensemble"), i("piano-v2")] : []), allowed: (fills && project.instrumentPitches == nil) || leaves, into: \.chords, at: 0)
        // "only piano and bass": the bass asked for plays the style's bass, else a finger bass.
        var bassSounds = band?.bass ?? (only && wantsBass ? [i("bass-finger")] : [])
        // 78 · "No distorted / rattling / rock bass": the vintage and rock basses give way to the clean ones. 84: the double bass only in
        // a style that has one.
        if refused.harshBass {
            for clean in ["bass-finger", "bass-flatwound"] where !bassSounds.contains(i(clean)) { bassSounds.append(i(clean)) }
            bassSounds = bassSounds.filter { $0 != i("upright-arco") } + bassSounds.filter { $0 == i("upright-arco") }   // 84: nor is a bowed one the first choice
        }
        // 84: the cello that leads is not the bass as well.
        if let line = picks[2] ?? asked[2], bassSounds.count > 1 { bassSounds.removeAll { $0 == .instrument(line) } }
        // 84: "no bass": the plan's bass is left out too.
        if !refusesBass { fill(.bass, bassSounds, allowed: fills || (only && wantsBass), into: \.bass, at: 1) }
        // 84: a lead of its own, not the chords' instrument again (two guitars are a band).
        var leads = band.map { band in Self.isGuitarsOnly(band.chords) ? band.lead : band.lead.filter { $0 != lineup.instruments.chords.map(Sound.instrument) } } ?? []
        // 84: "metal with keys", "punk, organ": the keys hold the chords, and the guitar that is the style plays over them.
        if let band, band.genre == .rock || band.id == "rock", band.signature > 0, Self.isGuitarsOnly(Array(band.chords.prefix(band.signature))), let held = asked[0], InstrumentCatalog.entry(held)?.family != .guitar { leads = Array(band.chords.prefix(1)) }
        if twoGuitars {
            let chords = lineup.instruments.chords.flatMap { InstrumentCatalog.repair($0)?.entry.id } ?? ""
            leads = (leads + (chords.hasPrefix("electric") ? [i("electric-clean"), i("archtop-guitar"), i("steel-guitar")] : [i("nylon-guitar-v2"), i("steel-guitar")])).filter { Self.isGuitarsOnly([$0]) && $0 != i(chords) }
        }
        if lead != .elsewhere { fill(.melody, leads, allowed: leadAllowed, into: \.melody, at: 2) }
        // 84: the synthesizers named by the words, on the tracks no other named instrument plays.
        let synths = InstrumentRequest.synthsWanted(words)
        if synths.contains(.bass), !refusesBass, asked[1] == nil, free(.bass) { lineup.instruments.bass = nil; lineup.synths[.bass] = "Synth bass" }
        if synths.contains(.chords), pinned[0] == nil, free(.harmony) {
            // "Ambient synths and cello": the cello sings over them.
            let line = asked[0].flatMap { lead != .elsewhere && asked[2] == nil && MissingSounds.leads($0) ? $0 : nil }
            if let line { lineup.instruments.melody = line }
            if asked[0] == nil || line != nil { lineup.instruments.chords = nil; lineup.synths[.harmony] = "Warm pad" }
        }
        if synths.contains(.lead), asked[2] == nil, lead == .newTrack || (lead == .existingTrack && melodyTrack != nil), pinned[2] == nil { lineup.instruments.melody = nil; lineup.synths[.melody] = "Soft lead" }
        if !refusesDrums {
            // 84: "handpan and a drum kit": hands the answer picked are no drum kit.
            if asked[3] == nil, let kit = picks[3], !RecordedKits.isPlayedWithSticks(RecordedKits.planWish(kit)), SoftBeats.namesDrumSet(source) { picks[3] = nil }
            if let chosen = picks[3] ?? asked[3] { lineup.instruments.drums = chosen }
            else if fills || (profile?.kitID != nil && !only && !InstrumentRequest.keepsSounds(words)), free(.drums) {
                // 84: a style with hand drums of its own (a tabla, the body of a guitar) plays them, not the profile's general hand percussion.
                let hands = [profile?.kitID, band?.kit].allSatisfy { InstrumentCatalog.entry($0)?.family == .percussion }
                let kits = [hands ? nil : profile?.kitID, band.flatMap { chosenKit($0) }].compactMap { $0 }
                if let kit = kits.first(where: { available($0, role: .drums) && !isRefused($0) }) ?? kits.first.flatMap({ RecordedKits.spared($0, refused) }) { lineup.instruments.drums = kit }
            }
        }
        return lineup
    }

    /// Whether generators bring the style's band: on in the app and in tests, off under UI tests
    /// unless `--sound-defaults=59` (as recorded kits and genre instruments), so older UI tests
    /// see the songs they always saw.
    public static var enabled: Bool { Build59Launch.current.genreInstruments }

    // MARK: Putting it on the tracks

    /// Puts the lineup's built-in synths on the tracks of their roles: the track's recorded sound
    /// gives way to the synth (a track with its own sample, or a locked one, keeps its sound). A
    /// lead synth for a song with no melody track gets a new track with a calm line over the chords
    /// (as an instrument asked for by name does, `ClaudeBacking.applyInstruments`).
    static func applySynths(_ synths: [TrackRole: String], to project: inout Project) {
        for role in [TrackRole.harmony, .bass, .melody] {
            guard let name = synths[role], let patch = SynthPatch.presets.first(where: { $0.name == name })?.patch else { continue }
            var index = InstrumentTargets.track(for: role, in: project)
            var added = false
            if index == nil, role == .melody, project.tracks.count < 8, (try? project.addMelody()) != nil {
                index = project.tracks.count - 1; added = true
            }
            guard let target = index, project.tracks[target].locked != true, project.tracks[target].instrumentSample == nil else { continue }
            project.tracks[target].studioSound = nil
            project.tracks[target].synth = patch
            if added { MelodyWriting.fillSilent(target, in: &project) }
        }
    }

    /// 84: a melody track with the style's first lead that the words do not refuse and the chords do not play, for a line that has none.
    static func addLead(for words: String, variation: Int, in project: inout Project, repairs: inout [String]) {
        guard !InstrumentTargets.melodies(project).contains(where: { project.tracks[$0].guideVoice == nil }), project.tracks.count < 8 else { return }
        let genre = RulesBackingComposer.genre(for: words) ?? fallbackGenre(for: words) ?? .pop
        let refused = InstrumentRequest.Refusals(words), chords = project.tracks.first { $0.role == .harmony }?.studioSound
        // A style of the table that leaves its lead out still sings the line that was written for it.
        let anyLead: [Sound] = MusicStyleProfile.machineGenres.contains(genre) ? [softLead, pluck] : [i("electric-clean"), i("vibes"), i("concert-flute")]
        let usable = ([band(for: words), band(for: genre), band(for: .pop)].compactMap { $0 }.first { !$0.lead.isEmpty }?.lead ?? anyLead).filter { sound in
            switch sound {
            case .instrument(let id): available(id, role: .melody) && id != chords && InstrumentCatalog.entry(id).map(refused.covers) == false
            case .synth: InstrumentRequest.synthRefusal(words).isEmpty
            }
        }
        // A band whose players the words name or count gets no other one: its own piano or guitar plays the line over its chords.
        let said = InstrumentRequest.words(words)
        let named = InstrumentRequest.readings(said).contains { !$0.negated } || said.contains { word in ["solo", "duo", "duet", "trio", "соло", "сольн", "дуэт", "трио"].contains(where: word.hasPrefix) }
        let own = named ? chords.flatMap { available($0, role: .melody) ? Sound.instrument($0) : nil } : nil
        guard let sound = own ?? (usable.isEmpty ? nil : usable[max(0, variation) % usable.count]), (try? project.addMelody()) != nil else { return }
        let track = project.tracks.count - 1
        switch sound {
        case .instrument(let id): try? project.setInstrument(id, track: track)
        case .synth(let name): if let patch = SynthPatch.presets.first(where: { $0.name == name })?.patch { project.tracks[track].studioSound = nil; project.tracks[track].synth = patch }
        }
    }

    /// "no bass", "only piano": the bass track a backing added is taken out again. 84: so is the plain one a song had, when a new
    /// form is written over it (the demo song and a new project have one); a bass whose sound the musician chose stays in the song
    /// and rests (`restBass`), a locked one keeps playing.
    static func removeBass(before: Project, newForm: Bool, in project: inout Project) {
        func own(_ id: UUID) -> Bool {
            guard let track = before.tracks.first(where: { $0.id == id }) else { return false }
            return !newForm || track.studioSound != nil || track.synth != nil || track.instrumentSample != nil || track.instrumentPlugin != nil
        }
        for id in project.tracks.filter({ $0.role == .bass && $0.clips.isEmpty && $0.locked != true && !own($0.id) }).map(\.id) { try? project.deleteTrack(id) }
    }

    /// 84 · Lets the song's own bass track rest in the parts written without a bass. A part with a bass style of its own plays it
    /// again (`BackingEditor.update`).
    static func restBass(in project: inout Project, sections: Set<UUID>) {
        guard let bass = project.tracks.first(where: { $0.role == .bass && $0.locked != true })?.id else { return }
        for index in project.sections.indices where sections.contains(project.sections[index].id) {
            var backing = project.sections[index].backing ?? SectionBacking()
            if !(backing.restingTracks ?? []).contains(bass) { backing.restingTracks = (backing.restingTracks ?? []) + [bass] }
            project.sections[index].backing = backing.stored
        }
    }

    /// 84 · Whether a bass plays in the song: a bass track that does not rest in every part, or a bass line on a melody track.
    static func hasBass(_ project: Project) -> Bool {
        project.tracks.contains { track in
            switch track.role {
            case .bass: !project.sections.allSatisfy { ($0.backing?.restingTracks ?? []).contains(track.id) }
            case .melody: track.name == BeatMachine.bassTrackName || SongEditParser.isBassName(track.name)
            default: false
            }
        }
    }
}

// MARK: - 65 · What a request keeps, refuses or limits

extension InstrumentRequest {
    /// Words that limit the band to the instruments named ("only piano", "just guitar and voice",
    /// «только пианино», "solo piano"); "solo" counts before the instrument, not in "a sax solo".
    /// 84: "strings only in the chorus" and «орган только в припеве» are about a part, "just like Coldplay" about nobody.
    private static let placed: Set<String> = ["in", "on", "at", "during", "for", "from", "until", "after", "before", "like", "as", "about", "under", "в", "во", "на", "до", "после", "с", "со", "под", "как", "для", "про"]
    static let onlyBefore: Set<String> = ["only", "just", "solo", "unaccompanied", "только", "лишь", "соло"]
    private static let lone = ["solo", "lone", "one", "single", "соло", "сольн", "один", "одн", "одинок"]
    /// Words beside a lone instrument that name no other sound: "suite for solo cello", «соло на виолончели».
    private static let aside: Set<String> = ["a", "an", "the", "piece", "suite", "sonata", "for", "on", "на", "для", "пьеса", "сюита", "соната"]
    static let onlyAfter: Set<String> = ["only", "alone", "только"]

    /// True when the words limit the band to the instruments they name: an "only" word up to three
    /// words before the first instrument named, or right after one.
    /// 84: "only the handpan in the intro, then the band" is about the intro (`IntroLead`); "only bass and drums", "drums only" name them too.
    public static func namesOnly(_ text: String) -> Bool {
        let list = words(text)
        let wanted = readings(list).filter { !$0.negated }
        return RhythmOnly(text).only || limits(list, to: wanted, in: text)
    }
    /// The same for the instruments of the catalog alone.
    static func limits(_ list: [String], to wanted: [Reading], in text: String) -> Bool {
        guard let first = wanted.first, IntroLead.parse(text) == nil else { return false }
        if namesNobodyElse(list) || (wanted.count == 1 && isOne(list, first, in: text)) { return true }
        // 84: "a lone trumpet", «один рояль», "piano solo piece": nothing else is said.
        let others = list.indices.filter { place in !isPunctuation(list[place]) && !wanted.contains { $0.index <= place && place < $0.index + $0.length } }.map { list[$0] }
        // The tempo and the key say nothing of the players: "handpan solo, D minor, 80 BPM", «гитара, 80 BPM, ми минор, больше ничего».
        let told = list.indices.last.map { list[$0] == "only" && $0 > 0 && (isPunctuation(list[$0 - 1]) || isFact(list[$0 - 1])) } ?? false
        if told { return true }
        func isLone(_ word: String) -> Bool { lone.contains { word.hasPrefix($0) } }
        let spoken = others.filter { !isFact($0) }
        if wanted.count == 1, spoken.count < 5, spoken.contains(where: isLone) || isLone(list[first.index]), spoken.allSatisfy({ aside.contains($0) || isLone($0) }) { return true }
        // "Only bass, drums and sax": the bass and the drums stand before the first instrument named. "Sax and only sax".
        for start in list.indices where onlyBefore.contains(list[start]) && !isSolo(list[start]) {
            var place = start + 1
            while place < list.count, isBassWord(list[place]) || isBeatWord(list[place]) || [",", "and", "и", "a", "the"].contains(list[place]) { place += 1 }
            if place > start + 1 || Set(wanted.map(\.entry.id)).count == 1, wanted.contains(where: { $0.index == place }), !RhythmOnly.changes(list, from: start, to: place) { return true }
        }
        // "Solo violin" is a name by itself.
        var back = isSolo(list[first.index]) ? first.index : first.index - 1
        while back >= 0, first.index - back <= 3, !isPunctuation(list[back]) {
            if onlyBefore.contains(list[back]), !RhythmOnly.changes(list, from: back, to: first.index), !placed.contains(list[back + 1]) || ["с", "со", "with"].contains(list[back + 1]), !isBandSolo(list, at: back, of: wanted) { return true }
            back -= 1
        }
        return wanted.contains { reading in
            // 84: «рок с арфой только без гитары» is no solo.
            let after = reading.index + reading.length
            return after < list.count && onlyAfter.contains(list[after]) && !(after + 1 < list.count && (placed.contains(list[after + 1]) || (list[after] == "только" && RefusedWords.refuses(list, after + 1))))
        }
    }

    /// 84 · A word of a tempo or a key: "80", "BPM", "D", "Kurd", «ми», «миноре».
    private static func isFact(_ word: String) -> Bool {
        Double(word) != nil || word.count == 1 && ("a"..."g").contains(word) || ["до", "ре", "ми", "фа", "соль", "ля", "си"].contains(word)
            || ["bpm", "бпм", "tempo", "темп", "minor", "major", "минор", "мажор", "sharp", "flat", "диез", "бемоль", "kurd", "dorian", "дорийск"].contains { word.hasPrefix($0) }
    }

    /// 84 · "Only synths", «всё только на синтезаторах»: no recorded instrument beside them (the drums stay).
    static func asksOnlySynths(_ text: String) -> Bool {
        let list = words(text)
        guard !readings(list).contains(where: { !$0.negated && !$0.entry.isKit }) else { return false }
        return list.indices.contains { index in
            isSynthWord(list[index]) && !negated(list, at: index) && ((1...3).contains { back in
                index >= back && ["only", "только", "одни", "одних"].contains(list[index - back]) && (1..<max(back, 1)).allSatisfy { ["on", "with", "the", "на", "с"].contains(list[index - $0]) }
            } || (index + 1 < list.count && onlyAfter.contains(list[index + 1])))
        }
    }

    /// 84 · "One piano", «одна гитара», "a lone flute", "handpan solo", where the words name nobody else and no style.
    private static func isOne(_ words: [String], _ reading: Reading, in text: String) -> Bool {
        let before = reading.index > 0 ? words[reading.index - 1] : "", after = reading.index + reading.length
        guard ["one", "single", "lone", "одна", "один", "одно", "одну", "одной", "одного", "одном"].contains(before)
                || (after < words.count && isSolo(words[after]) && !["with", "с", "со"].contains(before) && !words.contains(where: isSongWord)) else { return false }
        return !words.contains { isBeatWord($0) || isBassWord($0) || isSynthWord($0) } && !isStyled(words, beside: [reading]) && !OwnInstrument.isBacking(text)
            && !words.indices.contains { BackgroundWish.isPad(words, at: $0) || isInPart(words, at: $0, from: 0) }
    }

    /// 84 · «Рок с соло гитары», "jazz, solo sax", «соло на трубе в середине»: a band plays, and one of it has a solo. "Solo piano ballad" and «соло на флейте» are one player.
    private static func isBandSolo(_ words: [String], at index: Int, of wanted: [Reading]) -> Bool {
        guard isSolo(words[index]), let reading = wanted.first else { return false }
        let end = min(words.count, reading.index + reading.length)
        if words[end...].prefix(while: { !isPunctuation($0) }).indices.contains(where: { isInPart(words, at: $0, from: end) }) { return true }
        let before = words[..<index].last { !["a", "an", "the"].contains($0) } ?? "", styled = isStyled(words, beside: wanted)
        if ["with", "plus", "and", "then", "featuring", "feat", "с", "со", "и", "плюс", "потом", "затем"].contains(before) {
            return styled || words[..<index].contains(where: isSongWord)
        }
        // A solo piano carries a song alone, a sax or a violin does not; "a solo on the piano" is a part of one.
        return styled && (["на", "on"].contains(index + 1 < words.count ? words[index + 1] : "") || !reading.entry.roles.contains(.harmony) || MissingSounds.leads(reading.entry.id))
    }

    /// Whether a style is named beside the instruments: a tabla means one by itself, and «для медитации» says what the music is for.
    private static func isStyled(_ words: [String], beside wanted: [Reading]) -> Bool {
        let named = Set(wanted.flatMap { $0.index..<($0.index + $0.length) }), end = words.indices.first { ["for", "для"].contains(words[$0]) && NamedMusic.isQuiet(Array(words[$0...])) } ?? words.count
        let others = words[..<end].indices.filter { !named.contains($0) }.map { words[$0] }.joined(separator: " ")
        return StyleBand.style(others) != nil || RulesBackingComposer.styleGenre(others) != nil
    }
    private static func isSongWord(_ word: String) -> Bool { ["song", "track", "tune", "band", "песн", "трек", "композиц", "групп"].contains { word.hasPrefix($0) } }
    /// "In the middle", «после припева».
    private static func isInPart(_ words: [String], at index: Int, from: Int) -> Bool {
        ["middle", "bridge", "chorus", "verse", "end", "середин", "бридж", "припев", "куплет", "конц"].contains { words[index].hasPrefix($0) }
            && words[max(from, index - 2)..<max(from, index)].contains { ["in", "at", "after", "before", "during", "в", "после", "перед"].contains($0) }
    }

    /// 84 · "No other instruments", «без сопровождения», «больше ничего», "without a band": nobody plays but who is named. "Nothing else matters" is a song, and "no
    /// other instruments louder than the flute" no order.
    static func namesNobodyElse(_ words: [String]) -> Bool {
        let places = words.indices.filter { !isPunctuation(words[$0]) }
        func says(_ place: Int, _ phrase: [String]) -> Bool {
            place + phrase.count <= places.count && phrase.indices.allSatisfy { step in
                let word = words[places[place + step]]
                return step == phrase.count - 1 ? word.hasPrefix(phrase[step]) : word == phrase[step]
            }
        }
        func ends(_ place: Int) -> Bool {
            let after = places[place] + 1
            return after >= words.count || isPunctuation(words[after]) || ["please", "at", "than", "but", "besides", "except", "and", "кроме", "вообще", "пожалуйста", "и"].contains(words[after])
        }
        return places.indices.contains { place in
            // "A cappella choir", «акапелла».
            let word = words[places[place]]
            if ["acapel", "acappel", "a-cap", "акапел", "а-капел"].contains(where: { word.hasPrefix($0) }) || (["a", "а"].contains(word) && place + 1 < places.count && ["cappel", "capel", "капел"].contains { words[places[place + 1]].hasPrefix($0) }) { return true }
            if [["nothing", "but"], ["nothing", "except"], ["ничего", "кроме"], ["by", "itself"], ["by", "themselves"], ["в", "одиночку"]].contains(where: { says(place, $0) }) { return true }
            if ["other", "друг", "остальн"].contains(where: { words[places[place]].hasPrefix($0) }), place + 1 < places.count, ["instrument", "инструмент"].contains(where: { words[places[place + 1]].hasPrefix($0) }) {
                return negated(words, at: places[place]) && ends(place + 1)
            }
            return closing.contains { says(place, $0) && ends(place + $0.count - 1) }
        }
    }
    private static let closing = [["nothing", "else"], ["ничего", "больше"], ["больше", "ничего"], ["no", "accompan"], ["without", "accompan"], ["without", "any", "accompan"], ["без", "сопровожд"], ["без", "аккомпан"],
                                  ["no", "band"], ["without", "band"], ["without", "a", "band"], ["без", "группы"], ["on", "its", "own"], ["on", "their", "own"], ["that's", "all"], ["that's", "it"], ["и", "все"]]

    /// The instruments the words leave out ("no piano", «без гитары»).
    static func refused(_ text: String) -> [InstrumentEntry] {
        readings(words(text)).filter(\.negated).map(\.entry)
    }

    /// 84 · Everything the words leave out, read once: instruments by name, "no keys", "no synths", "no pads", "no distorted bass".
    struct Refusals {
        /// The recordings the names left out stand for (`InstrumentRequest.kin`).
        let ids: Set<String>
        /// The recordings the words name as wanted: "piano, no toy keys" and "trumpet, but no other brass" leave out the rest of the family.
        let wanted: Set<String>
        /// The ones whose solos are refused ("no guitar solos"): not on the lead.
        let solos: Set<String>
        let winds: Set<InstrumentFamily>
        let keys: Bool, synths: SynthRefusal, pads: Bool, harshBass: Bool
        /// What the words want by name: "a cello, no other strings", "an organ, no keyboards", "a trumpet, no brass section" leave it in.
        private let named: Set<String>
        /// "No bright bells": the app does not choose a vibraphone either (one the words or Claude name plays).
        var bells: Bool { ids.isSuperset(of: ["glockenspiel", "hand-chimes"]) }

        init(_ text: String) {
            let list = InstrumentRequest.words(text), held = BackgroundWish.words(text)
            // "No guitar solos", «без соло на гитаре» leave out the solo, not the guitar.
            func isAboutSolo(_ reading: InstrumentRequest.Reading) -> Bool {
                let after = reading.index + reading.length, before = reading.index - 1
                return (after < list.count && InstrumentRequest.isSolo(list[after])) || (before > 0 && ["на", "on"].contains(list[before]) && InstrumentRequest.isSolo(list[before - 1]))
            }
            // «Без перегруженной бас-гитары» leaves out that sound, not the bass guitar.
            let readings = InstrumentRequest.readings(list), left = readings.filter { $0.negated && !$0.own && !($0.entry.family == .bass && InstrumentRequest.qualifiedBass(list, at: $0.index)) }
            // What gives way ("organ instead of strings") is left out of every layer.
            let replaced = MusicStyleProfile.substitutions(list, readings: readings).compactMap { swap in readings.first { $0.entry.id == swap.replaced } }
            // "Acoustic & handpan" (a chip) with "no handpan" does not want it.
            let wanted = Set(InstrumentRequest.instruments(in: MusicianWords.withoutChips(text)).map(\.id)).subtracting(replaced.map(\.entry.id))
            self.wanted = wanted
            ids = (left + replaced).filter { !isAboutSolo($0) }.reduce(into: InstrumentRequest.refusedHands(list)) { ids, reading in
                let itself: Set<String> = InstrumentRequest.keysWords.contains(list[reading.index]) ? [] : [reading.entry.id]
                ids.formUnion(InstrumentRequest.kin(reading, in: list).subtracting(wanted.subtracting(itself)))
            }
            named = wanted.subtracting(ids)
            solos = left.filter(isAboutSolo).reduce(into: []) { $0.formUnion(InstrumentRequest.kin($1, in: list)) }
            winds = InstrumentRequest.refusedWinds(list)
            keys = InstrumentRequest.refusesKeys(text)
            synths = InstrumentRequest.synthRefusal(text)
            pads = synths.contains(.pad) || held.indices.contains { BackgroundWish.isPad(held, at: $0) && InstrumentRequest.negated(held, at: $0) }
            harshBass = InstrumentRequest.refusesHarshBass(text)
        }

        func covers(_ entry: InstrumentEntry) -> Bool {
            if named.contains(entry.id) { return false }
            // A harmonica and an accordion are no keyboards, whatever their shelf in the catalog.
            if keys, InstrumentRequest.isKeyboard(entry), !wanted.contains(entry.id) { return true }
            // The recordings of a synthesizer's keyboard sounds are synths too.
            if synths == .all, entry.family == .synth || entry.id.hasSuffix("tx81z") { return true }
            if harshBass, ["bass-vintage", "bass-guitar"].contains(entry.id) { return true }
            return ids.contains(entry.id) || (winds.contains(entry.family) && !wanted.contains(entry.id))
        }

        func covers(synth name: String, role: TrackRole) -> Bool { synths.contains(.part(role)) || (pads && name == "Warm pad") || (keys && role == .harmony) }
    }

    private static func isSolo(_ word: String) -> Bool { word.hasPrefix("solo") || word.hasPrefix("соло") }

    /// 84 · Whether the words leave this instrument out, by its name or its family's.
    static func refuses(_ id: String, in text: String) -> Bool { InstrumentCatalog.entry(id).map(Refusals(text).covers) ?? false }

    /// 84 · The double bass in its three recordings: plucked, bowed and the section.
    static let doubleBasses: Set<String> = ["upright-pizz", "upright-arco", "contrabass"]

    static func isKeyboard(_ entry: InstrumentEntry) -> Bool { entry.family == .keys && !["harmonica", "accordion"].contains(entry.id) }
    static func isPiano(_ entry: InstrumentEntry) -> Bool {
        // 84: the Yamaha upright of the packs has no "piano" in its id, and the FM piano is an electric one.
        entry.family == .keys && !InstrumentRealism.electricKeys.contains(entry.id) && (entry.id.contains("piano") || entry.id.hasPrefix("grand") || entry.id.hasPrefix("upright") || entry.id == "honky-tonk")
    }

    /// 78 · Words that name a harsh kind of bass sound ("no distorted bass", "no rattling rock bass", «без дребезжащего баса»).
    static let bassQualifiers: Set<String> = [
        "distorted", "distortion", "fuzz", "fuzzy", "overdriven", "overdrive", "rattling", "clanky", "buzzy", "rock", "synth", "synthetic",
        "electronic", "slap", "plastic", "toy", "cheap", "metal", "искаженный", "искаженного", "искаженный", "дребезжащий", "дребезжащего",
        "рок", "рок-", "синтетический", "синтетического", "электронный", "электронного", "фузз", "дисторшн",
        "dirty", "gritty", "growling", "roaring", "grungy", "driven", "saturated", "aggressive", "harsh",   // 84
    ]
    /// 84: the same in Russian in any case, gender and number.
    private static let bassQualifierStems = ["перегруж", "искажен", "грязн", "дребезж", "рычащ", "агрессивн", "жестк", "пластиков", "игрушечн", "синтетич", "электронн", "слэп", "слеп", "металл"]

    /// 78 · The bass word at `index` follows such a qualifier (up to two words back).
    static func qualifiedBass(_ words: [String], at index: Int) -> Bool {
        var back = index - 1
        while back >= 0, index - back <= 2 {
            let word = words[back]
            if describesBass(words, at: back, bass: index) { return true }
            // 84: «без синтезаторного баса» is about the synthesized one; "no synth or bass" leaves out both.
            if bassQualifiers.contains(word) || bassQualifierStems.contains(where: { word.hasPrefix($0) }) || word.hasPrefix("синтезаторн") || (word.hasPrefix("синтов") && word != "синтов") { return true }
            if isPunctuation(word) || negations.contains(word) || breaks.contains(word) || alternatives.contains(word) || ["and", "и"].contains(word) { return false }
            back -= 1
        }
        return false
    }

    /// 84 · A word that names a synthesizer: "synth", "synths", "synthesizer", «синт», «синтов», «синтезаторов», «синтезаторные»
    /// ("synthwave" is a style, "synthetic drums" a kind of drums).
    static func isSynthWord(_ word: String) -> Bool {
        ["synth", "synths", "синт", "синты", "синта", "синту", "синтом", "синте", "синтов", "синтам", "синтами", "синтах", "синтовый", "синтовые", "синтовых",
         "синтового"].contains(word) || ["synthesizer", "synthesiser", "синтезатор"].contains { word.hasPrefix($0) }
    }

    /// 84 · The synthesizers the words leave out: all of them ("no synths", "no synth keys", «без синтезаторов», "no electronics"), or the
    /// part they name ("no synth bass", "no synth pads").
    struct SynthRefusal: OptionSet, Sendable {
        let rawValue: Int
        static let chords = Self(rawValue: 1), bass = Self(rawValue: 2), lead = Self(rawValue: 4), pad = Self(rawValue: 8)
        static let all: Self = [.chords, .bass, .lead, .pad]
        static func part(_ role: TrackRole) -> Self { role == .harmony ? .chords : role == .bass ? .bass : role == .melody ? .lead : [] }
    }

    static func synthRefusal(_ text: String) -> SynthRefusal {
        // "Synth-bass", «синт-пэды»: two words.
        let list = words(text).flatMap { word -> [String] in
            let parts = word.split { $0 == "-" || $0 == "/" }.map(String.init)
            return parts.count > 1 && parts.contains(where: isSynthWord) ? parts : [word]
        }
        var refused: SynthRefusal = []
        for index in list.indices {
            let word = list[index], next = index + 1 < list.count ? list[index + 1] : ""
            let synth = isSynthWord(word), artificial = isArtificial(word)
            guard synth || (artificial && (isSoundWord(next) || (index > 0 && ["nothing", "ничего"].contains(list[index - 1])))) || word == "electronics" || word.hasPrefix("электроник"), negated(list, at: index) else { continue }
            // "No synth drums", "no synth or electronic drums": the kit (`refusesSyntheticDrums`).
            var ahead = index + 1
            while ahead < list.count, alternatives.contains(list[ahead]) || isKitQualifier(list[ahead]) { ahead += 1 }
            if ahead < list.count, isBeatWord(list[ahead]) { continue }
            if isBassWord(next) { refused.insert(.bass) }
            else if BackgroundWish.pads.contains(next) { refused.insert(.pad) }
            else if ["lead", "melod", "solo", "лид", "мелод", "соло"].contains(where: { next.hasPrefix($0) }) { refused.insert(.lead) }
            else { refused = .all }
        }
        return refused
    }

    /// 84 · The synthesizers the words ask for by name: "synth bass", «синтезаторный бас», "an 808", "a synth lead", «с синтезатором». A bass guitar
    /// or a string section played in their place. (A pad: `BackgroundWish`.)
    static func synthsWanted(_ text: String) -> SynthRefusal {
        let list = words(text).flatMap { word -> [String] in
            let parts = word.split { $0 == "-" || $0 == "/" }.map(String.init)
            return parts.count > 1 && parts.contains { isSynthWord($0) || $0 == "808" } ? parts : [word]
        }
        var wanted: SynthRefusal = []
        for index in list.indices where !negated(list, at: index) {
            let word = list[index], next = index + 1 < list.count ? list[index + 1] : "", before = index > 0 ? list[index - 1] : ""
            func names(_ word: String, _ stems: [String]) -> Bool { stems.contains { word.hasPrefix($0) } }
            if ["808", "808s"].contains(word), !isBeatWord(next), !names(next, ["kit", "cowbell", "clap", "snare", "hat", "кит"]) { wanted.insert(.bass); continue }
            if isBassWord(next), isSynthWord(word) || ["sub", "moog", "reese", "acid", "саб", "муг"].contains(word) || names(word, ["analog", "electronic", "аналогов", "электронн", "синтетич", "кислотн"]) { wanted.insert(.bass); continue }
            guard isSynthWord(word), !isBeatWord(next), !BackgroundWish.isPad(list, at: min(index + 1, list.count - 1)) || index + 1 == list.count else { continue }
            // "Synth pop", «синти-поп» name a style.
            if names(next, ["pop", "wave", "rock", "punk", "funk", "поп", "вейв", "рок", "панк", "фанк"]) { continue }
            if names(next, ["chord", "stab", "keys", "arp", "pluck", "string", "аккорд", "клавиш", "арпедж", "струн"]) { wanted.insert(.chords) }
            else if names(next, ["lead", "melod", "solo", "line", "лид", "мелод", "соло"]) || names(before, ["lead", "solo", "соло"]) || !["synths", "синты", "синтов", "синтами", "синтезаторы", "синтезаторов", "синтезаторами"].contains(word) { wanted.insert(.lead) }
            else { wanted.insert(.chords) }
        }
        return wanted
    }

    static let keysWords: Set<String> = ["keys", "keyboard", "keyboards", "клавиш", "клавиши", "клавишных", "клавишные", "клавишами", "клавишными", "клавишах", "клавишам", "клавишник", "клавишная", "клавишную", "клавишной"]
    /// 84 · "Keys, bass and drums", «фанк с клавишами», "soul, soft keys": a keyboard, where a list or an ask has its place for a name. "It went into keys", «клавиши не
    /// помешали» tell about another song, "it changes keys" and "the keys of C and G" about the harmony, and the keyboard of "synth keys" is a synth.
    static func isKeys(_ words: [String], at index: Int) -> Bool {
        guard keysWords.contains(words[index]) else { return false }
        let before = index > 0 ? words[index - 1] : ",", after = index + 1 < words.count ? words[index + 1] : ","
        let follows: Set<String> = ["and", "with", "plus", "or", "for", "on", "over", "in", "solo", "only", "и", "с", "со", "плюс", "или", "для", "на", "в", "соло", "только", "+", "&"]
        guard isPunctuation(after) || follows.contains(after), !isSynthWord(before), !isArtificial(before), before.first?.isNumber != true else { return false }
        if before.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) { return ["и", "с", "со", "на", "для", "под", "плюс", "или", "только", "мои", "моих", "моими"].contains(before) || RefusedWords.isAdjective(before) }
        return !["in", "into", "to", "by", "from", "like", "as", "various", "major", "minor", "two", "three", "different", "all", "both", "between", "same", "several", "few", "many", "other", "related", "distant", "change", "changes",
                 "changing", "switch", "switches", "switching", "alicia", "black"].contains(before)
    }
    /// 84 · "No keys", "no keyboards", «без клавиш», «без клавишных»: no piano, organ or electric piano. A word that tells which keys refuses that
    /// kind alone, as with the drums (`kitQualifiers`): "no synth keys", "no toy keys", «без ярких клавишных».
    static func refusesKeys(_ text: String) -> Bool {
        let list = words(text)
        return list.indices.contains { index in
            keysWords.contains(list[index]) && negated(list, at: index) && !isKindOfKeys(list, at: index)
        }
    }
    /// The word before the keys at `index` tells which ones: "toy keys", «ярких клавиш».
    static func isKindOfKeys(_ list: [String], at index: Int) -> Bool {
        let before = index > 0 ? list[index - 1] : ""
        return !(before.isEmpty || isPunctuation(before) || negations.contains(before) || breaks.contains(before) || alternatives.contains(before) || RefusedWords.refuses(list, index - 1)
                 || ["any", "the", "other", "more", "надо", "нужно", "нужны", "других"].contains(before) || names(list, at: index - 1))
    }
    static func isArtificial(_ word: String) -> Bool { ["synthetic", "electronic", "синтетич", "электронн"].contains { word.hasPrefix($0) } }

    /// A word for a sound an "electronic" or "synthetic" may stand before.
    private static func isSoundWord(_ word: String) -> Bool {
        BackgroundWish.pads.contains(word) || ["sound", "tone", "timbre", "key", "lead", "bass", "instrument", "buzz", "fizz", "stuff", "звук", "звуч", "тембр", "инструмент", "клавиш", "бас",
                                               "лид", "зуд", "жужж"].contains { word.hasPrefix($0) }
    }

    static func isBassWord(_ word: String) -> Bool { word == "bass" || word == "bassline" || (word.hasPrefix("бас") && !word.hasPrefix("басн")) }

    /// 78 · "No distorted bass", "no rattling rock bass": the bass stays, played by a clean one (upright, finger, flatwound),
    /// not by the rock or fuzz bass.
    public static func refusesHarshBass(_ text: String) -> Bool {
        if refusesBassDrive(text) { return true }
        let list = words(text)
        return list.indices.contains { index in
            // 84: «без рок-баса», "no fuzz-bass": the kind and the bass in one word.
            let parts = list[index].split(separator: "-").map(String.init)
            if parts.count == 2, isBassWord(parts[1]), qualifiedBass(parts, at: 1) { return negated(list, at: index) }
            return isBassWord(list[index]) && qualifiedBass(list, at: index) && negated(list, at: index)
        }
    }

    /// "no bass", «без баса», "without the bass line": the bass is left out. (78: "no distorted bass" refuses that sound, not the bass.)
    public static func refusesBass(_ text: String) -> Bool {
        let list = words(text)
        if DrumWish.of(text).refusesSection || OwnInstrument.playsBass(list) { return true }   // 84: "no rhythm section", "for bass players"
        return list.indices.contains { index in
            isBassWord(list[index]) && negated(list, at: index) && !qualifiedBass(list, at: index) && !keepsBass(list, at: index, in: text)
        }
    }

    /// "and bass", «с басом»: a bass named, not left out (the catalog has no bare "bass" word, so a
    /// bass line asked for by name is read here).
    static func mentionsBass(_ text: String) -> Bool {
        let list = words(text)
        return list.indices.contains { index in
            let word = list[index]
            let bass = word == "bass" || word == "bassline" || (word.hasPrefix("бас") && !word.hasPrefix("басн"))
            return bass && (!negated(list, at: index) || qualifiedBass(list, at: index))
        }
    }

    /// "no melody", «без мелодии», "no lead", "no solos", «без лид-мелодии», «без баса и мелодии», «мелодии не нужно»:
    /// the style's lead is left out. (74: the hyphen splits a token, "and" carries a bare negation on to the next
    /// melody word, a melody word may also be refused after it, and a solo is a lead.)
    static func refusesLead(_ text: String) -> Bool {
        let list = words(text).flatMap { word -> [String] in
            word.contains("-") && word.count > 1 ? word.split(separator: "-").map(String.init) : [word]
        }
        let stems = ["melod", "мелоди", "lead", "солист", "solo", "соло", "сольн", "riff", "риф", "topline", "топлайн"]
        let moreNegations: Set<String> = ["никакой", "никакого", "никакую", "никаких", "никакие", "нет", "нету"]
        let afterWords: Set<String> = ["не", "not", "no"]
        return list.indices.contains { index in
            let word = list[index]
            let lead = stems.contains { word.hasPrefix($0) } || word == "лид"
            guard lead else { return false }
            if negated(list, at: index) { return true }
            if index > 0, moreNegations.contains(list[index - 1]) { return true }
            // «без баса и мелодии», "no drums and melody": a bare negation carries on to a melody word ("no drums and
            // a lead guitar" still wants the guitar: only "and" right before the word carries it).
            if index > 1, ["and", "и", "или", "or", "nor"].contains(list[index - 1]), !word.hasPrefix("lead"), !word.hasPrefix("лид"),
               !(index + 1 < list.count && names(list, at: index + 1)), negated(list, at: index - 2) { return true }
            // «мелодии не нужно», "the melody is not needed", "melody: no".
            if word.hasPrefix("melod") || word.hasPrefix("мелоди") || word.hasPrefix("solo") || word.hasPrefix("соло") {
                let rest = list.dropFirst(index + 1).prefix(3)
                if rest.contains(where: { afterWords.contains($0) }), !rest.contains(where: { breaks.contains($0) && $0 != "не" }) { return true }
            }
            return false
        }
    }

    /// 74 · "chords only", «только аккорды», "just chords and a beat", "accompaniment only": nothing on top of the chords,
    /// the beat and the quiet bed.
    static func asksChordsOnly(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let phrases = ["chords only", "only chords", "only the chords", "just chords", "just the chords", "chords and a beat", "chords and beat",
                       "accompaniment only", "only accompaniment", "only the accompaniment", "backing only", "only a backing", "only harmony",
                       "only the harmony", "no melody", "без мелоди",
                       "только аккорд", "одни аккорды", "лишь аккорд", "только гармони", "только подложк", "только аккомпанемент", "только фон"]
        return phrases.contains { lower.contains($0) }
    }

    /// 74 · Accompaniment only: no lead, no melody, no solo, no riff on top (the words refuse one or ask for chords only).
    static func asksAccompanimentOnly(_ text: String) -> Bool { refusesLead(text) || asksChordsOnly(text) }

    /// "keep my sounds", «оставь инструменты», "the same instruments": no track changes its sound
    /// unless the plan or the words name one.
    static func keepsSounds(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let phrases = ["keep the sound", "keep my sound", "keep the instrument", "keep my instrument", "same instrument", "same sound",
                       "don't change the instrument", "do not change the instrument", "don't change the sound",
                       "оставь звук", "оставь инструмент", "оставь мои звук", "оставь мои инструмент", "те же инструмент", "те же звук",
                       "не меняй инструмент", "не меняй звук", "сохрани звук", "сохрани инструмент"]
        return phrases.contains { lower.contains($0) }
    }
}
