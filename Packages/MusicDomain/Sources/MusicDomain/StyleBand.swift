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

        init(_ id: String, chords: [Sound], bass: [Sound], lead: [Sound] = [], kit: String? = nil, kits: [String] = [], beat: Bool = true,
             genre: BeatPreset.Genre? = nil, yields: Bool = false) {
            self.id = id; self.chords = chords; self.bass = bass; self.lead = lead; self.kit = kit; self.kits = kits; self.beat = beat; self.genre = genre; self.yields = yields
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
                       kit: "kit-rock", kits: ["kit-studio"])))
        t.append((["rock ballad", "power ballad", "рок баллад*"],
                  Band("rock-ballad", chords: [i("electric-clean"), i("grand-steinway"), i("nylon-guitar-v2"), i("strings-ensemble"), i("rhodes")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("upright-pizz")], lead: [i("strings-ensemble"), i("violins"), i("cello-solo")],
                       kit: "kit-rock", kits: ["kit-studio", "kit-brushes"])))
        t.append((["ska punk", "ска панк*", "skacore"],
                  Band("ska-punk", chords: [i("organ-drawbar"), i("electric-muted"), i("electric-overdrive"), i("electric-clean")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], lead: [i("trumpet-staccato"), i("trombone"), i("sax-tenor")],
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["jazz trio", "piano trio", "джаз* трио"],
                  Band("jazz-trio", chords: [i("grand-steinway"), i("upright-piano"), i("piano-v2"), i("rhodes")],
                       bass: [i("upright-pizz"), i("contrabass"), i("upright-arco")], kit: "kit-brushes", kits: ["kit-studio"])))
        t.append((["big band", "swing band", "swing jazz", "биг бэнд", "биг бенд", "бигбэнд"],
                  Band("big-band", chords: [i("grand-steinway"), i("piano-v2"), i("upright-piano"), i("archtop-guitar")],
                       bass: [i("upright-pizz"), i("contrabass")], lead: [i("brass-section"), i("trumpet"), i("sax-tenor"), i("trombone")],
                       kit: "kit-brushes", kits: ["kit-studio"], genre: .jazz)))
        t.append((["bossa*", "босса*", "боссанов*", "samba", "самб*", "brazil*", "бразил*"],
                  Band("bossa", chords: [i("nylon-guitar-v2"), i("rhodes"), i("grand-steinway"), i("steel-guitar"), i("vibes")],
                       bass: [i("upright-pizz"), i("bass-finger"), i("contrabass")], lead: [i("concert-flute"), i("sax-tenor"), i("vibes"), i("clarinet")],
                       kit: "kit-hand-percussion", kits: ["kit-brushes", "kit-cajon"], genre: .jazz)))
        t.append((["salsa", "сальс*", "latin*", "латин*", "cumbia", "кумби*", "mambo", "мамбо", "cuban", "кубин*"],
                  Band("latin", chords: [i("grand-steinway"), i("piano-v2"), i("upright-piano"), i("nylon-guitar-v2"), i("vibes")],
                       bass: [i("upright-pizz"), i("bass-finger"), i("contrabass")], lead: [i("brass-section"), i("trumpet"), i("concert-flute"), i("vibes")],
                       kit: "kit-hand-percussion", kits: ["kit-african", "kit-cajon"], genre: .afro)))
        // 74: brass-band and fiddle music of the Balkans, klezmer and gypsy jazz (a plain "gypsy" stays flamenco).
        t.append((["balkan*", "балкан*", "klezmer", "клезмер*", "gypsy jazz", "gipsy jazz", "manouche", "мануш*", "цыганск* джаз*", "goran bregovic"],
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
                       kits: ["kit-hand-percussion"], genre: .acoustic)))
        t.append((["reggae", "регги", "рэгги", "ska", "ска", "dub", "даб", "dancehall", "дэнсхолл"],
                  Band("reggae", chords: [i("electric-muted"), i("organ-drawbar"), i("rhodes"), i("piano-v2")],
                       bass: [i("bass-flatwound"), i("bass-finger"), i("bass-vintage")], lead: [i("organ-drawbar"), i("trumpet"), i("sax-tenor"), i("harmonica")],
                       kit: "kit-studio", kits: ["kit-hand-percussion", "kit-lofi"])))
        t.append((["country", "кантри", "bluegrass", "блюграсс"],
                  Band("country", chords: [i("steel-guitar"), i("honky-tonk"), i("banjo"), i("upright-piano"), i("ukulele")],
                       bass: [i("upright-pizz"), i("bass-finger"), i("bass-vintage")], lead: [i("banjo"), i("harmonica"), i("violin-solo")],
                       kit: "kit-studio", kits: ["kit-cajon", "kit-brushes"], genre: .acoustic)))
        t.append((["celtic", "кельт*", "irish", "ирландск*", "scottish", "шотландск*"],
                  Band("celtic", chords: [i("folk-harp"), i("nylon-guitar-v2"), i("accordion"), i("strings-ensemble"), i("concert-harp")],
                       bass: [i("upright-pizz"), i("contrabass"), i("bass-finger")], lead: [i("recorder"), i("violin-solo"), i("concert-flute"), i("oboe")],
                       kit: "kit-hand-percussion", kits: ["kit-cajon"], genre: .world)))
        t.append((["folk*", "фолк*", "singer songwriter", "бард", "барды", "бардовск*", "americana"],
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
        t.append((["soul", "соул*", "motown", "мотаун*", "northern soul"],
                  Band("soul", chords: [i("rhodes"), i("grand-steinway"), i("organ-drawbar"), i("electric-clean"), i("vibes")],
                       bass: [i("bass-flatwound"), i("bass-finger"), i("bass-vintage")], lead: [i("sax-tenor"), i("trumpet"), i("strings-ensemble"), i("vibes")],
                       kit: "kit-studio", kits: ["kit-brushes", "kit-lofi"], genre: .rnb)))
        t.append((["disco", "диско", "nu disco", "нью диско", "italo"],
                  Band("disco", chords: [i("piano-v2"), i("rhodes"), i("electric-muted"), i("strings-ensemble"), i("organ-drawbar")],
                       bass: [i("bass-finger"), i("bass-flatwound"), synthBass], lead: [i("strings-ensemble"), i("brass-section"), i("concert-flute")],
                       kit: "kit-studio", kits: ["kit-hand-percussion"], genre: .funk)))
        // 80 · Indian music and its fusions (Anoushka Shankar, Manu Delago's "Secret Heart"): a recorded tabla in its own cycles.
        // The library has no sitar yet: the strumstick, a fretted lute with drone strings, stands in for it.
        t.append((["tabla", "табл*", "indian", "индийск*", "raga", "рага", "sitar", "ситар*", "anoushka shankar", "ravi shankar", "шанкар*", "hindustani", "bollywood", "болливуд*"],
                  Band("indian", chords: [i("strumstick"), i("psaltery"), i("dan-tranh")], bass: [i("contrabass"), i("bass-flatwound"), i("upright-pizz")],
                       lead: [i("concert-flute"), i("violin-solo"), i("strumstick")], kit: "kit-tabla", kits: ["kit-tabla", "kit-frame-drums"], genre: .world)))
        // 80 · Percussive fingerstyle: the guitarist drums on the body.
        t.append((["fingerstyle", "finger style", "фингерстайл*", "percussive guitar", "percussive acoustic guitar", "перкуссионн* гитар*", "tommy emmanuel", "andy mckee", "mike dawes", "jon gomm"],
                  Band("fingerstyle", chords: [i("steel-guitar"), i("nylon-guitar-v2"), i("ukulele")], bass: [i("upright-pizz"), i("bass-flatwound"), i("bass-finger")],
                       lead: [i("steel-guitar"), i("nylon-guitar-v2")], kit: "kit-guitar-body", kits: ["kit-guitar-body", "kit-cajon"], genre: .acoustic)))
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
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["amapiano", "амапиано", "gqom", "гком"],
                  Band("amapiano", chords: [i("rhodes"), pad, i("piano-v2"), pluck, i("kalimba")],
                       bass: [synthBass, i("bass-finger"), i("upright-pizz")], lead: [i("kalimba"), i("concert-flute"), i("sax-alto"), softLead],
                       kit: "kit-studio", kits: ["kit-african", "kit-hand-percussion"], genre: .afro)))
        // 74: the heavy styles, each its own band (they were all "punk").
        t.append((["rapcore", "рэпкор*", "rap rock", "рэп рок", "nu metal", "ню метал*", "linkin park", "линкин парк*", "korn", "limp bizkit", "лимп бизкит*", "static x", "статик икс*", "slipknot", "слипкнот*", "system of a down", "rage against the machine", "deftones",
                   "falling in reverse", "фоллинг ин реверс", "bring me the horizon", "bad omens", "nu-metal", "metalcore", "металкор*", "djent", "джент", "breakdown", "брейкдаун*", "альтернатив* метал*", "alternative metal"],
                  Band("nu-metal", chords: [i("electric-overdrive"), i("electric-muted"), i("piano-v2"), i("electric-clean")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["metal", "heavy metal", "метал", "металл", "metallica", "металлика", "металлик*", "rammstein", "рамштайн*", "iron maiden", "айрон мэйден*", "motorhead", "black sabbath",
                   "slayer", "megadeth", "pantera"],
                  Band("metal", chords: [i("electric-overdrive"), i("electric-muted"), i("organ-church"), i("strings-tremolo")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["hard rock", "хард рок", "scorpions", "скорпионс*", "скорпионз*", "ac dc", "acdc", "guns n roses", "guns and roses", "ганс н роузес", "deep purple", "дип перпл", "led zeppelin", "лед зеппелин*", "aerosmith", "тяжел* рок*", "the offspring"],
                  Band("hard-rock", chords: [i("electric-overdrive"), i("electric-clean"), i("organ-drawbar"), i("honky-tonk")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], lead: [i("electric-clean"), i("organ-drawbar"), i("harmonica")],
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["grunge", "гранж*", "post grunge", "nirvana", "нирван*", "pearl jam", "soundgarden", "alice in chains"],
                  Band("grunge", chords: [i("electric-overdrive"), i("electric-muted"), i("electric-clean"), i("archtop-guitar")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["alternative rock", "alt rock", "альтернатив* рок*", "britpop", "kasabian", "касабиан*", "industrial rock", "индастриал*", "evanescence", "radiohead", "arctic monkeys", "foo fighters"],
                  Band("alt-rock", chords: [i("rhodes"), i("electric-clean"), i("electric-overdrive"), i("piano-v2"), i("electric-muted")],
                       bass: [i("bass-finger"), i("bass-vintage"), i("bass-flatwound")], lead: [i("organ-drawbar"), i("glockenspiel"), i("electric-clean")],
                       kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["punk*", "панк*", "ramones", "sex pistols", "green day"],
                  Band("punk", chords: [i("electric-overdrive"), i("electric-muted"), i("electric-clean")],
                       bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], kit: "kit-rock", kits: ["kit-studio"], genre: .rock)))
        t.append((["indie", "инди"],
                  Band("indie", chords: [i("rhodes"), i("electric-clean"), i("piano-v2"), i("ukulele"), i("vibes")],
                       bass: [i("bass-finger"), i("bass-vintage"), i("upright-pizz")], lead: [i("glockenspiel"), i("vibes"), i("xylophone"), i("kalimba")],
                       kit: "kit-studio", kits: ["kit-lofi", "kit-rock"], genre: .pop)))
        t.append((["ballad*", "баллад*"],
                  Band("ballad", chords: [i("grand-steinway"), i("piano-v2"), i("upright-piano"), i("nylon-guitar-v2"), i("rhodes")],
                       bass: [i("bass-finger"), i("upright-pizz"), i("contrabass")], lead: [i("strings-ensemble"), i("violins"), i("cello-solo"), i("concert-flute")],
                       kit: "kit-brushes", kits: ["kit-studio"])))
        t.append((["ambient", "эмбиент*", "амбиент*", "meditat*", "медитац*", "new age", "drone"],
                  Band("ambient", chords: [i("strings-ensemble"), pad, i("concert-harp"), i("tex-bowed-vibes"), i("organ-church")],
                       bass: [i("upright-pizz"), i("upright-arco"), i("cellos")], lead: [i("hand-chimes"), i("vibes"), i("concert-flute"), i("kalimba")])))
        // 67: Andrey's "space chillout with a light beat": a soft electric band, not the lo-fi trio.
        t.append((["chillout", "chill out", "чиллаут*", "чилаут*", "downtempo", "даунтемп*", "lounge", "лаунж*", "космическ*", "space"],
                  Band("chillout", chords: [i("rhodes"), pad, i("upright-piano"), i("concert-harp"), i("vibes")],
                       bass: [i("bass-finger"), synthBass, i("upright-pizz")], lead: [i("vibes"), softLead, i("concert-flute"), i("sax-alto")], genre: .lofi)))
        t.append((["cinematic", "кинематограф*", "film score", "soundtrack*", "саундтрек*", "epic", "эпическ*", "orchestral", "оркестров*", "trailer"],
                  Band("cinematic", chords: [i("strings-ensemble"), i("violins"), i("grand-steinway"), i("concert-harp")],
                       bass: [i("cellos"), i("contrabass"), i("upright-arco")], lead: [i("french-horn"), i("trumpet"), i("oboe"), i("violin-solo")],
                       kit: "kit-orchestral", genre: .rock, yields: true)))
        t.append((["classical", "классическ* музык*", "chamber", "камерн*", "baroque", "барокко", "string quartet", "квартет*"],
                  Band("classical", chords: [i("strings-ensemble"), i("violins"), i("grand-steinway"), i("concert-harp"), i("harpsichord")],
                       bass: [i("cello-solo"), i("cellos"), i("contrabass")], lead: [i("violin-solo"), i("concert-flute"), i("oboe"), i("clarinet")], beat: false)))
        t.append((["edm", "эдм", "электронн*", "электроник*"],
                  Band("edm", chords: [pad, pluck, softLead, i("piano-v2")], bass: [synthBass, i("bass-finger")], lead: [pluck, softLead, i("glockenspiel")], genre: .house)))
        return t
    }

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
        case .rock: return Band(id, chords: [i("electric-overdrive"), i("electric-clean"), i("organ-drawbar"), i("piano-v2"), i("archtop-guitar")],
                                bass: [i("bass-vintage"), i("bass-finger"), i("bass-flatwound")], lead: [i("electric-clean"), i("organ-drawbar"), i("harmonica")])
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

    /// A broad band for a seed when the words name no style (a pure function of the seed; seeds
    /// that follow each other are spread by a mixing step).
    static func bandBySeed(_ seed: UInt64) -> Band {
        let all = styles.map(\.band) + BeatPreset.Genre.allCases.map(band(for:))
        let safe = safeBandIDs.compactMap { id in all.first { $0.id == id } }
        var z = seed &+ 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return safe[Int(z % UInt64(safe.count))]
    }

    /// Band ids whose texture and drum style are those of an older band (the heavy styles were all
    /// "punk"; the new styles borrow the nearest older one), so nothing downstream needs a new entry.
    static let textureAlias: [String: String] = [
        "ska-punk": "punk", "nu-metal": "punk", "metal": "punk", "grunge": "punk", "hard-rock": "rock", "alt-rock": "rock", "surf": "rock",
        "metal-ballad": "rock-ballad", "disco": "funk", "soul": "rnb", "city-pop": "pop", "k-pop": "pop", "dream-pop": "chillout", "trip-hop": "chillout",
        "balkan": "celtic", "amapiano": "house", "desert-western": "chillout", "indian": "celtic", "fingerstyle": "folk",
    ]
    static let drumAlias: [String: String] = [
        "ska-punk": "punk", "nu-metal": "punk", "metal": "punk", "grunge": "punk", "metal-ballad": "rock-ballad", "disco": "funk", "soul": "gospel",
        "desert-western": "folk", "fingerstyle": "folk", "city-pop": "indie", "k-pop": "indie", "dream-pop": "indie", "trip-hop": "chillout", "balkan": "folk", "amapiano": "edm",
    ]

    // MARK: Reading the words

    /// The band of the style the words name: a style of the table, else the genre they point to;
    /// nil when they name no style.
    public static func band(for text: String) -> Band? {
        style(text) ?? RecordedKits.genre(in: text).map(band(for:))
    }

    /// The style of the table the words name, or nil.
    static func style(_ text: String) -> Band? {
        let words = RulesBackingComposer.positiveGenreWords(text)
        guard !words.isEmpty else { return nil }
        // The style named first wins ("Trap: warm indie pop" plays trap, "indie rock" indie); at
        // the same word the table's more specific style wins ("rock ballad", "bossa nova").
        func genre(_ range: Range<Int>) -> Bool {
            !range.isEmpty && RulesBackingComposer.styleGenre(words[range].joined(separator: " ")) != nil
        }
        // The first word a genre name starts at («в стиле босса»: at «босса», not at «в»).
        let genreAt = words.indices.first { index in
            (1...3).contains { length in
                index + length <= words.count && genre(index..<(index + length)) && !genre((index + 1)..<(index + length))
            }
        }
        for index in words.indices where index <= (genreAt ?? words.count) {
            let tail = Array(words[index...])
            guard let band = styles.first(where: { entry in entry.keys.contains { starts(tail, key: $0) } })?.band else { continue }
            return band.yields && RecordedKits.genre(in: text) != nil ? nil : band
        }
        return nil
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
    public static func resolvingBareGuitar(_ instruments: BackingPlan.Instruments, words: String) -> BackingPlan.Instruments {
        var result = instruments
        guard result.chords == "steel-guitar", !namesAcousticGuitar(words), let first = band(for: words)?.chords.first,
              case .instrument(let id) = first, InstrumentCatalog.entry(id)?.family == .guitar else { return instruments }
        result.chords = id
        return result
    }

    /// 73 · Whether the words say which guitar they mean, the acoustic one: «акустическая», "steel", "nylon", "classical", "folk"…
    static func namesAcousticGuitar(_ words: String) -> Bool {
        let text = words.lowercased()
        return ["acoustic", "акустич", "steel", "стальн", "nylon", "нейлон", "classical", "классич", "folk", "фолк", "spanish", "испанск",
                "flamenco", "фламенко", "bossa", "босса", "country", "кантри", "unplugged", "campfire", "у костра", "бард"].contains { text.contains($0) }
    }

    /// 65 · The genre the offline composers play for a style the genres do not name (flamenco: the
    /// acoustic beats, folk: acoustic, gospel: R&B); nil otherwise.
    public static func fallbackGenre(for text: String) -> BeatPreset.Genre? { enabled ? style(text)?.genre : nil }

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
        /// "no bass", «без баса», or "only …" without a bass: no bass track is added.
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
    public static func lineup(words: String, plan: BackingPlan.Instruments?, project: Project, lead: LeadPlace, profile: MusicStyleProfile? = nil,
                              variation: UInt64 = 0, recent: [GenerationFingerprint] = [], unnamedBand: Bool = false) -> Lineup {
        var named = profile.map { $0.instruments(in: words) ?? BackingPlan.Instruments() } ?? InstrumentRequest.plan(words) ?? BackingPlan.Instruments()
        let only = InstrumentRequest.namesOnly(words)
        let refused = InstrumentRequest.refused(words)
        let wantsBass = InstrumentRequest.mentionsBass(words)
        let refusesBass = InstrumentRequest.refusesBass(words) || (only && named.bass == nil && !wantsBass)
        let refusesDrums = InstrumentRequest.refusesRhythm(words) || (only && !InstrumentRequest.wantsRhythm(words))
        let syntheticKitRefused = InstrumentRequest.refusesSyntheticDrums(words)
        // 74: words that name no style ("a song for the evening") fall to one of the broad bands by seed, not to the same default piano
        // every time (only where the caller asks: a new song).
        let band = enabled ? profile?.subFamily?.band ?? Self.band(for: words) ?? (unnamedBand ? bandBySeed(variation &+ UInt64(recent.count)) : nil) : nil
        named = resolvingBareGuitar(named, words: words)
        var lineup = Lineup(instruments: BackingPlan.Instruments(), only: only, refusesBass: refusesBass, refusesDrums: refusesDrums, band: band)
        func isRefused(_ id: String) -> Bool {
            if profile?.replaces(id) == true { return true }
            guard let entry = InstrumentCatalog.entry(id) else { return false }
            return refused.contains { InstrumentRequest.covers($0, entry) }
        }
        func value(_ text: String?) -> String? {
            let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.lowercased() == "none" || isRefused(trimmed) ? nil : trimmed
        }
        // 66: a substitute plays its role, and only that one.
        let roles: [MusicStyleProfile.Role] = [.chords, .bass, .lead, .drums]
        let pinned: [String?] = roles.map { profile?.substitution(for: $0)?.instrument }
        func swapped(_ id: String?, at place: Int) -> String? {
            guard let id, let profile else { return id }
            return profile.substitutions.contains { $0.role != roles[place] && MusicStyleProfile.same($0.instrument, id) } ? nil : id
        }
        // The plan's picks, and what the musician's words name, per role (chords, bass, melody, drums).
        let picks: [String?] = [plan?.chords, plan?.bass, plan?.melody, plan?.drums].map(value).enumerated().map { place, pick in
            pinned[place] ?? swapped(pick, at: place)
        }
        let asked: [String?] = [named.chords, named.bass, named.melody, named.drums]
        let chose = zip(picks, asked).contains { pick, word in pick != nil && pick != word }
        let fills = band != nil && !only && !InstrumentRequest.keepsSounds(words)
        func free(_ role: TrackRole) -> Bool {
            guard let index = InstrumentTargets.track(for: role, in: project) else { return role == .bass || role == .melody }
            return project.tracks[index].locked != true && project.tracks[index].instrumentSample == nil
        }
        func pick(_ sounds: [Sound], role: TrackRole) -> Sound? {
            // 66: an acoustic profile plays recorded instruments only; an electronic one a synth bass first.
            var sounds = sounds
            if profile?.isAcoustic == true {
                let fallback: [Sound] = switch role { case .harmony: [i("grand-steinway"), i("piano-v2")]; case .bass: [i("upright-pizz")]; default: [] }
                sounds = sounds.filter { if case .synth = $0 { false } else { true } } + fallback
            } else if profile?.isElectronic == true, role == .bass, !sounds.isEmpty {
                sounds = [synthBass] + sounds
            }
            let usable = sounds.filter { sound in
                guard playable(sound, role: role) else { return false }
                guard case .instrument(let id) = sound else { return true }
                return !isRefused(id)
            }
            // 67 · Andrey: "the same keys sound in every draft". A new variation plays the style's next
            // sound (variation 0: the first, as before); each role turns at its own pace.
            guard !usable.isEmpty else { return nil }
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
            if let chosen = picks[place] ?? asked[place] { lineup.instruments[keyPath: slot] = chosen; return }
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
            guard options.count > 1, !used.isEmpty else { return band.kit }
            return Variety.pick(options, slot: .kit, seed: variation, recent: used) ?? band.kit
        }
        let melodyTrack = InstrumentTargets.track(for: .melody, in: project)
        let leadAllowed = fills && !chose && !InstrumentRequest.asksAccompanimentOnly(words) && {
            switch lead {
            case .none, .elsewhere: false
            case .newTrack: melodyTrack == nil && project.tracks.count < 8
            case .existingTrack: melodyTrack != nil
            }
        }()
        fill(.harmony, band?.chords ?? [], allowed: fills && project.instrumentPitches == nil, into: \.chords, at: 0)
        // "only piano and bass": the bass asked for plays the style's bass, else a finger bass.
        var bassSounds = band?.bass ?? (only && wantsBass ? [i("bass-finger")] : [])
        // 78 · "No distorted / rattling / rock bass": the vintage and rock basses give way to the clean ones.
        if InstrumentRequest.refusesHarshBass(words) {
            bassSounds = bassSounds.filter { $0 != i("bass-vintage") && $0 != i("bass-guitar") }
            for clean in ["upright-pizz", "bass-finger", "bass-flatwound"] where !bassSounds.contains(i(clean)) { bassSounds.append(i(clean)) }
        }
        fill(.bass, bassSounds, allowed: !refusesBass && (fills || (only && wantsBass)), into: \.bass, at: 1)
        if lead != .elsewhere { fill(.melody, band?.lead ?? [], allowed: leadAllowed, into: \.melody, at: 2) }
        if !refusesDrums {
            if let chosen = picks[3] ?? asked[3] { lineup.instruments.drums = chosen }
            else if fills || (profile?.kitID != nil && !only && !InstrumentRequest.keepsSounds(words)), free(.drums), let kit = profile?.kitID ?? band.flatMap({ chosenKit($0) }), available(kit, role: .drums), !isRefused(kit) {
                lineup.instruments.drums = kit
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

    /// The bass track a backing added, taken out again ("only piano", "no bass"); a bass track the
    /// song had stays.
    static func removeAddedBass(before: Project, in project: inout Project) {
        guard !before.tracks.contains(where: { $0.role == .bass }) else { return }
        project.tracks.removeAll { $0.role == .bass && $0.clips.isEmpty && $0.locked != true }
    }
}

// MARK: - 65 · What a request keeps, refuses or limits

extension InstrumentRequest {
    /// Words that limit the band to the instruments named ("only piano", "just guitar and voice",
    /// «только пианино», "solo piano"); "solo" counts before the instrument, not in "a sax solo".
    static let onlyBefore: Set<String> = ["only", "just", "solo", "только", "лишь", "соло"]
    static let onlyAfter: Set<String> = ["only", "alone", "только"]

    /// True when the words limit the band to the instruments they name: an "only" word up to three
    /// words before the first instrument named, or right after one.
    public static func namesOnly(_ text: String) -> Bool {
        let list = words(text)
        let wanted = readings(list).filter { !$0.negated }
        guard let first = wanted.first else { return false }
        var back = first.index - 1
        while back >= 0, first.index - back <= 3, !isPunctuation(list[back]) {
            if onlyBefore.contains(list[back]) { return true }
            back -= 1
        }
        return wanted.contains { reading in
            let after = reading.index + reading.length
            return after < list.count && onlyAfter.contains(list[after])
        }
    }

    /// The instruments the words leave out ("no piano", «без гитары»).
    static func refused(_ text: String) -> [InstrumentEntry] {
        readings(words(text)).filter(\.negated).map(\.entry)
    }

    /// Whether leaving out `refused` leaves out `entry` too: the same instrument, the same family
    /// (no guitar is no nylon guitar either), and any piano for "no piano" (an organ stays).
    static func covers(_ refused: InstrumentEntry, _ entry: InstrumentEntry) -> Bool {
        if refused.id == entry.id { return true }
        if refused.family == .keys || entry.family == .keys { return isPiano(refused) && isPiano(entry) }
        return refused.family == entry.family
    }

    static func isPiano(_ entry: InstrumentEntry) -> Bool {
        entry.family == .keys && (entry.id.contains("piano") || entry.id.hasPrefix("grand") || entry.id == "honky-tonk")
    }

    /// 78 · Words that name a harsh kind of bass sound ("no distorted bass", "no rattling rock bass", «без дребезжащего баса»).
    static let bassQualifiers: Set<String> = [
        "distorted", "distortion", "fuzz", "fuzzy", "overdriven", "overdrive", "rattling", "clanky", "buzzy", "rock", "synth", "synthetic",
        "electronic", "slap", "plastic", "toy", "cheap", "metal", "искаженный", "искаженного", "искаженный", "дребезжащий", "дребезжащего",
        "рок", "рок-", "синтетический", "синтетического", "электронный", "электронного", "фузз", "дисторшн",
    ]

    /// 78 · The bass word at `index` follows such a qualifier (up to two words back).
    static func qualifiedBass(_ words: [String], at index: Int) -> Bool {
        var back = index - 1
        while back >= 0, index - back <= 2 {
            let word = words[back]
            if bassQualifiers.contains(word) { return true }
            if isPunctuation(word) || negations.contains(word) || breaks.contains(word) { return false }
            back -= 1
        }
        return false
    }

    static func isBassWord(_ word: String) -> Bool { word == "bass" || word == "bassline" || (word.hasPrefix("бас") && !word.hasPrefix("басн")) }

    /// 78 · "No distorted bass", "no rattling rock bass": the bass stays, played by a clean one (upright, finger, flatwound),
    /// not by the rock or fuzz bass.
    public static func refusesHarshBass(_ text: String) -> Bool {
        let list = words(text)
        return list.indices.contains { index in isBassWord(list[index]) && qualifiedBass(list, at: index) && negated(list, at: index) }
    }

    /// "no bass", «без баса», "without the bass line": the bass is left out. (78: "no distorted bass" refuses that sound, not the bass.)
    public static func refusesBass(_ text: String) -> Bool {
        let list = words(text)
        return list.indices.contains { index in
            isBassWord(list[index]) && negated(list, at: index) && !qualifiedBass(list, at: index)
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
