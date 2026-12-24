import Foundation

// MARK: - 84 · Instruments the library does not have

/// 84 · "Kanun", «уд», "lap steel", "felt piano": there is no such recording. A request that named one got the style's own instruments
/// without a word, and an answer that named one left the chords on the simple built-in voice. One table names the nearest recording for
/// each; a request's words, an answer and the search read it, and the notes say in one sentence what plays instead of what.
enum MissingSounds {
    struct Sound: Equatable, Sendable {
        /// Its names, English and Russian: whole words, "x*" a word's start, two words a phrase.
        let names: [String]
        /// The recording that plays instead (`InstrumentCatalog`).
        let standIn: String
        /// The sentence for the notes, a key of `WholeSong.strings`.
        let note: String
        /// An instrument of Persian, Arabic and Turkish music: its band plays beside it (`HandDrums.band`).
        var east = false

        init(_ names: [String], _ standIn: String, _ note: String, east: Bool = false) { self.names = names; self.standIn = standIn; self.note = note; self.east = east }

        var mark: String { MissingSounds.markPrefix + names[0] }
    }

    static let table: [Sound] = [
        // Plucked and struck strings of the East.
        Sound(["kanun", "kanoun", "qanun", "qanoun", "canun", "канун", "кануна", "кануну", "кануном", "кануне", "кануны"], "psaltery", "No kanun in the library — the psaltery plays", east: true),
        Sound(["santur*", "santoor*", "santour*", "сантур*"], "psaltery", "No santur in the library — the psaltery plays", east: true),
        Sound(["cimbalom*", "hammered dulcimer*", "цимбал*"], "psaltery", "No cimbalom in the library — the psaltery plays"),
        Sound(["oud", "ouds", "ud", "уд", "уда", "удом", "уде"], "nylon-guitar-v2", "No oud in the library — the nylon guitar plays", east: true),
        Sound(["lute", "lutes", "лютн*"], "nylon-guitar-v2", "No lute in the library — the nylon guitar plays"),
        Sound(["gusli", "гусл*"], "psaltery", "No gusli in the library — the psaltery plays"),
        Sound(["zither*", "autoharp*", "цитр*", "автоарф*"], "psaltery", "No zither in the library — the psaltery plays"),
        Sound(["tar", "tars", "тар", "таром"], "strumstick", "No tar in the library — the strumstick plays", east: true),
        Sound(["setar*", "сетар*"], "strumstick", "No setar in the library — the strumstick plays", east: true),
        Sound(["dutar*", "dotar*", "дутар*"], "strumstick", "No dutar in the library — the strumstick plays", east: true),
        Sound(["rubab*", "robab*", "рубаб*", "робаб*"], "strumstick", "No rubab in the library — the strumstick plays"),
        Sound(["veena*"], "strumstick", "No veena in the library — the strumstick plays"),
        Sound(["dulcimer*", "дульцимер*"], "strumstick", "No dulcimer in the library — the strumstick plays"),
        Sound(["kantele*", "кантеле"], "psaltery", "No kantele in the library — the psaltery plays"),
        Sound(["cavaquinho*", "cuatro", "кавакиньо", "куатро"], "ukulele", "No cavaquinho in the library — the ukulele plays"),
        Sound(["charango*", "чаранго"], "ukulele", "No charango in the library — the ukulele plays"),
        Sound(["lyre", "lyres", "лира", "лиры", "лиру", "лире", "лирой"], "folk-harp", "No lyre in the library — the folk harp plays"),
        Sound(["sitar*", "ситар*"], "strumstick", "No sitar in the library — the strumstick plays"),
        Sound(["sarod*", "сарод*"], "strumstick", "No sarod in the library — the strumstick plays"),
        Sound(["saz", "baglama*", "саз", "саза", "сазу", "сазом", "сазе", "баглам*"], "strumstick", "No saz in the library — the strumstick plays", east: true),
        Sound(["bouzouki*", "bozouki*", "бузуки"], "strumstick", "No bouzouki in the library — the strumstick plays"),
        Sound(["mandolin*", "мандолин*"], "strumstick", "No mandolin in the library — the strumstick plays"),
        Sound(["balalaika*", "балалайк*", "балалаек"], "strumstick", "No balalaika in the library — the strumstick plays"),
        Sound(["domra*", "домр*"], "strumstick", "No domra in the library — the strumstick plays"),
        Sound(["dombra*", "dombyra*", "домбр*"], "strumstick", "No dombra in the library — the strumstick plays"),
        Sound(["koto", "кото"], "dan-tranh", "No koto in the library — the đàn tranh plays"),
        Sound(["guzheng*", "gu zheng", "гучжэн*", "гучжен*", "гужен*"], "dan-tranh", "No guzheng in the library — the đàn tranh plays"),
        Sound(["pipa", "пипа", "пипы", "пипу", "пипе", "пипой"], "dan-tranh", "No pipa in the library — the đàn tranh plays"),
        Sound(["shamisen*", "сямисэн*", "сямисен*"], "banjo", "No shamisen in the library — the banjo plays"),
        Sound(["mandola*", "мандола", "мандолы", "мандолу", "мандолой"], "strumstick", "No mandola in the library — the strumstick plays"),
        Sound(["tanbur*", "tambur", "танбур*"], "strumstick", "No tanbur in the library — the strumstick plays", east: true),
        Sound(["theorbo*", "теорб*"], "nylon-guitar-v2", "No theorbo in the library — the nylon guitar plays"),
        Sound(["kora", "кора", "коры", "кору", "коре", "корой"], "folk-harp", "No kora in the library — the folk harp plays"),
        // Bowed strings.
        Sound(["erhu", "эрху"], "violin-solo", "No erhu in the library — the solo violin plays"),
        Sound(["sarangi*", "саранги"], "violin-solo", "No sarangi in the library — the solo violin plays"),
        Sound(["kamanche*", "kamancha*", "kemenche*", "каманч*", "кяманч*", "кеменч*"], "violin-solo", "No kamancheh in the library — the solo violin plays", east: true),
        Sound(["rebab*", "ребаб*"], "violin-solo", "No rebab in the library — the solo violin plays", east: true),
        Sound(["esraj*", "dilruba*", "эсрадж*", "дильруб*"], "violin-solo", "No esraj in the library — the solo violin plays"),
        Sound(["viola da", "gamba*", "виола да", "гамба", "гамбы", "гамбу", "гамбой"], "cellos", "No viola da gamba in the library — the cellos play"),
        Sound(["nyckelharpa*", "никельхарп*"], "violas", "No nyckelharpa in the library — the violas play"),
        Sound(["theremin*", "терменвокс*"], "violin-solo", "No theremin in the library — the solo violin plays"),
        Sound(["musical saw*", "singing saw*", "музыкальн* пил*"], "violin-solo", "No musical saw in the library — the solo violin plays"),
        Sound(["hurdy gurdy", "колесн* лир*"], "violas", "No hurdy-gurdy in the library — the violas play"),
        // Winds.
        Sound(["duduk*", "дудук*"], "clarinet", "No duduk in the library — the clarinet plays"),
        Sound(["ney", "nay", "ней", "неем", "най", "ная", "наем", "нае"], "concert-flute", "No ney in the library — the concert flute plays", east: true),
        Sound(["kaval", "кавал", "кавала", "кавалу", "кавалом", "кавале"], "concert-flute", "No kaval in the library — the concert flute plays"),
        Sound(["quena*"], "concert-flute", "No quena in the library — the concert flute plays"),
        Sound(["dizi", "дицзы"], "concert-flute", "No dizi in the library — the concert flute plays"),
        Sound(["xiao", "сяо"], "concert-flute", "No xiao in the library — the concert flute plays"),
        Sound(["shakuhachi*", "сякухати", "шакухачи"], "concert-flute", "No shakuhachi in the library — the concert flute plays"),
        Sound(["pan flute*", "panflute*", "panpipe*", "pan pipe*", "пан флейт*", "панфлейт*", "флейт* пана"], "concert-flute", "No pan flute in the library — the concert flute plays"),
        Sound(["tin whistle*", "low whistle*", "irish whistle*", "вистл*"], "recorder", "No tin whistle in the library — the recorder plays"),
        Sound(["bagpipe*", "uilleann pipe*", "gaida*", "волынк*", "волынок"], "oboe", "No bagpipes in the library — the oboe plays"),
        Sound(["zurna*", "shehnai*", "зурн*"], "oboe", "No zurna in the library — the oboe plays", east: true),
        Sound(["rozhok", "рожок", "рожка", "рожком", "рожке", "рожки"], "oboe", "No rozhok in the library — the oboe plays"),
        Sound(["zhaleika*", "жалейк*", "жалеек"], "oboe", "No zhaleika in the library — the oboe plays"),
        Sound(["svirel*", "свирел*"], "recorder", "No svirel in the library — the recorder plays"),
        Sound(["whistling", "whistled", "свист", "свиста", "свистом", "свисте"], "ocarina", "No whistling in the library — the ocarina plays"),
        Sound(["contrabassoon*", "контрафагот*"], "bassoon", "No contrabassoon in the library — the bassoon plays"),
        Sound(["english horn*", "cor anglais", "английск* рожок", "английск* рожк*"], "oboe", "No English horn in the library — the oboe plays"),
        Sound(["bass clarinet*", "бас кларнет*", "басов* кларнет*"], "clarinet", "No bass clarinet in the library — the clarinet plays"),
        Sound(["flugelhorn*", "флюгельгорн*"], "trumpet", "No flugelhorn in the library — the trumpet plays"),
        Sound(["cornet*", "корнет*"], "trumpet", "No cornet in the library — the trumpet plays"),
        Sound(["euphonium*", "эуфониум*"], "tuba", "No euphonium in the library — the tuba plays"),
        Sound(["concertina*", "концертина", "концертины", "концертину", "концертине", "концертиной"], "accordion", "No concertina in the library — the accordion plays"),
        Sound(["garmon", "garmoshka", "гармонь", "гармонью"], "accordion", "No garmon in the library — the accordion plays"),
        Sound(["melodica*"], "harmonica", "No melodica in the library — the harmonica plays"),
        Sound(["bandoneon*", "bandoneón*", "бандонеон*"], "accordion", "No bandoneon in the library — the accordion plays"),
        Sound(["harmonium*", "фисгармони*"], "accordion", "No harmonium in the library — the accordion plays"),
        // Basses, guitars and keys.
        Sound(["fretless bass*", "fretless", "безладов* бас*", "безладов*"], "bass-flatwound", "No fretless bass in the library — the flatwound bass plays"),
        Sound(["fretless guitar*", "безладов* гитар*"], "electric-clean", "No fretless guitar in the library — the clean electric guitar plays"),
        Sound(["lap steel*", "лэп стил*", "лап стил*"], "electric-clean", "No lap steel in the library — the clean electric guitar plays"),
        Sound(["pedal steel*", "педал стил*", "педаль стил*"], "electric-clean", "No pedal steel in the library — the clean electric guitar plays"),
        Sound(["slide guitar*", "bottleneck guitar*", "слайд гитар*", "слайдов* гитар*"], "electric-clean", "No slide guitar in the library — the clean electric guitar plays"),
        Sound(["12 string*", "twelve string*", "12 струнн*", "двенадцатиструнн*"], "steel-guitar", "No twelve-string guitar in the library — the acoustic guitar plays"),
        Sound(["dobro*", "resonator guitar*", "добро гитар*", "резонаторн* гитар*"], "steel-guitar", "No dobro in the library — the acoustic guitar plays"),
        Sound(["felt piano*", "felted piano*", "фетров* пианин*", "фетров* фортепиан*", "войлочн* пианин*", "войлочн* фортепиан*", "фелт пиан*"], "upright-piano", "No felt piano in the library — the upright piano plays"),
        Sound(["wurlitzer*", "wurli", "вурлитцер*", "вурлицер*"], "rhodes", "No Wurlitzer in the library — the Rhodes plays"),
        Sound(["clavichord*", "клавикорд*"], "harpsichord", "No clavichord in the library — the harpsichord plays"),
        Sound(["mellotron*", "меллотрон*"], "strings-ensemble", "No Mellotron in the library — the string ensemble plays"),
        Sound(["celesta*", "челест*"], "glockenspiel", "No celesta in the library — the glockenspiel plays"),
        Sound(["music box*", "музыкальн* шкатулк*"], "glockenspiel", "No music box in the library — the glockenspiel plays"),
        // Metal, bowls and reeds.
        Sound(["tongue drum*", "steel tongue", "rav vast*", "rav drum*", "tank drum*", "рав васт*", "рав драм*", "глюкофон*", "язычков* барабан*", "лепестков* барабан*"], "hang", "No tongue drum in the library — the handpan plays"),
        Sound(["singing bowl*", "tibetan bowl*", "crystal bowl*", "sound bowl*", "хрустальн* чаш*", "кристальн* чаш*", "звуков* чаш*", "поющ* чаш*", "тибетск* чаш*"], "hand-chimes", "No singing bowls in the library — the hand chimes play"),
        Sound(["wind chime*", "windchime*", "bar chime*", "mark tree*", "чаймс*", "бар чаймс*", "ветрян* колокольчик*"], "tex-bell-tree", "No wind chimes in the library — the bell tree plays"),
        Sound(["rainstick*", "rain stick*", "рейнстик*", "палк* дождя", "палочк* дождя", "посох* дождя"], "tex-ocean-drum", "No rainstick in the library — the ocean drum plays"),
        Sound(["choir", "choirs", "хор", "хора", "хору", "хором", "хоре", "хоры", "хоров"], "strings-ensemble", "No recorded choir in the library — the string ensemble plays"),
        Sound(["jaw harp*", "jews harp*", "jew's harp*", "mouth harp*", "варган*"], "didgeridoo", "No jaw harp in the library — the didgeridoo plays"),
        // Drums (`HandDrums` reads their names and picks the kit).
        Sound(["tombak*", "tonbak*", "dombak*", "donbak*", "zarb", "томбак*", "тонбак*", "домбак*", "зарб", "зарба", "зарбе", "зарбом", "зарбу"], "kit-frame-drums", "No tombak in the library — a darbuka and frame drums play"),
        Sound(["daf", "dafs", "doira", "dayereh", "даф", "дафа", "дафу", "дафе", "дафом", "дафы", "дойр*"], "kit-frame-drums", "No daf in the library — frame drums and a tambourine play"),
        Sound(["bodhran*", "bodhrán*", "боуран*", "бойран*", "бодран*"], "kit-frame-drums", "No bodhran in the library — a frame drum plays"),
        Sound(["udu", "udus", "уду"], "kit-frame-drums", "No udu in the library — a darbuka plays"),
        Sound(["pandeiro*", "пандейр*"], "kit-hand-percussion", "No pandeiro in the library — hand percussion plays"),
        Sound(["castanet*", "кастаньет*"], "kit-hand-percussion", "No castanets in the library — hand percussion plays"),
        Sound(["timbale", "timbales", "тимбалес*"], "kit-hand-percussion", "No timbales in the library — hand percussion plays"),
        Sound(["beatbox*", "beat box*", "битбокс*", "бит бокс*"], "kit-studio", "No beatbox in the library — the drum kit plays"),
        Sound(["taiko*", "тайко", "дайко"], "kit-orchestral", "No taiko in the library — the orchestral drums play"),
        Sound(["ghatam*", "kanjira*", "гхатам*", "канджир*"], "kit-tabla", "No ghatam in the library — a tabla plays"),
        Sound(["talking drum*", "говорящ* барабан*"], "kit-african", "No talking drum in the library — the African drums play"),
        Sound(["dholak*", "dhol", "mridang*", "дхолак*", "дхол", "мриданг*"], "kit-tabla", "No dholak in the library — a tabla plays"),
    ]

    // MARK: Names

    private struct Key: Sendable { var first: String, second: String?, row: Int }
    /// The names by their first letter: every word of a request is looked up.
    private static let keys: [Character: [Key]] = {
        var keys: [Character: [Key]] = [:]
        for (row, sound) in table.enumerated() {
            for name in sound.names {
                let parts = name.split(separator: " ").map(String.init)
                if let letter = name.first { keys[letter, default: []].append(Key(first: parts[0], second: parts.count > 1 ? parts[1] : nil, row: row)) }
            }
        }
        return keys
    }()

    private static func fits(_ word: String, _ part: String) -> Bool { part.hasSuffix("*") ? word.hasPrefix(part.dropLast()) : word == part }

    /// «Канун Нового года» is an eve, no kanun.
    static let eves = ["нов", "рожд", "праздн", "пасх", "свадьб", "хеллоуин", "хэллоуин", "дня", "войн", "битв", "зим", "весн", "осен", "лета"]   // 84: the last five

    /// The missing instrument named at this word and how many words its name takes; two words before one ("felt piano").
    static func match(_ word: String, next: String) -> (sound: Sound, length: Int)? {
        guard let letter = word.first, let named = keys[letter] else { return joined(word) }
        if let key = named.first(where: { key in key.second.map { fits(word, key.first) && fits(next, $0) } ?? false }) { return (table[key.row], 2) }
        if word.hasPrefix("канун"), eves.contains(where: { next.hasPrefix($0) }) { return nil }
        return named.first { $0.second == nil && fits(word, $0.first) }.map { (table[$0.row], 1) } ?? joined(word)
    }

    /// "Lap-steel", «бас-кларнет»: one word with a hyphen.
    private static func joined(_ word: String) -> (sound: Sound, length: Int)? {
        let parts = word.split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2, let found = match(parts[0], next: parts[1]) else { return nil }
        return found.length == 2 || found.sound.names.contains(parts[0]) ? (found.sound, 1) : nil
    }

    /// Refusing an instrument the library lacks takes nothing away: "Spanish guitar, no oud" keeps the guitar. Only the recordings that are
    /// heard as the refused one are left out with it: the kanun's, the koto's, the sitar's and the hand drums'.
    static func takesNothingAway(_ words: [String], at index: Int) -> Bool {
        match(words[index], next: index + 1 < words.count ? words[index + 1] : "").map { !alike.contains($0.sound.standIn) } ?? false
    }
    static let alike: Set<String> = ["psaltery", "dan-tranh", "strumstick", "kit-frame-drums"]

    /// The words without the kind after a name: "lap steel guitar", "fretless bass guitar" and "ney flute" are one instrument. 84: «пианино с
    /// войлоком» is a felt piano, and «к уду» speaks of an oud (the udu is a drum).
    static func shortened(_ words: [String]) -> [String] {
        var result: [String] = [], index = 0
        while index < words.count {
            let next = index + 1 < words.count && !InstrumentRequest.isPunctuation(words[index + 1]) ? words[index + 1] : ""
            if ["с", "with"].contains(next), index + 2 < words.count, ["войлок", "фетр", "felt"].contains(where: { words[index + 2].hasPrefix($0) }), ["piano", "пианин", "фортепиан"].contains(where: { words[index].hasPrefix($0) }) {
                result += ["felt", "piano"]; index += 3; continue
            }
            if words[index] == "уду", ["к", "ко", "по"].contains(result.last) { result.append("уд"); index += 1; continue }
            guard let found = match(words[index], next: next), !HandDrums.isOther(words, at: index) else { result.append(words[index]); index += 1; continue }
            result += words[index..<(index + found.length)]
            index += found.length
            if index < words.count, kinds(of: found.sound).contains(where: { words[index].hasPrefix($0) }) { index += 1 }
        }
        return result
    }

    private static func kinds(of sound: Sound) -> [String] {
        switch InstrumentCatalog.shipped.entry(sound.standIn)?.family {
        case .guitar, .bass: ["guitar", "гитар"]
        case .keys: ["piano", "пианин", "фортепиан"]
        case .woodwinds: ["flute", "флейт", "whistle"]
        default: []
        }
    }

    /// Other words for sounds the library has, which their tags do not know: "bowed tension", «смычковое напряжение» are strings held with the bow.
    static let bowed = ["bowed", "смычков"]

    /// The instrument the words name here: a stand-in of the table, or strings for "bowed" on its own ("a bowed bass" is a bass).
    static func instrument(_ word: String, next: String) -> (entry: InstrumentEntry, length: Int)? {
        if let found = match(word, next: next), let entry = InstrumentCatalog.entry(found.sound.standIn) { return (entry, found.length) }
        guard bowed.contains(where: { word.hasPrefix($0) }), InstrumentWords.match(next, next: "") == nil, !["bass", "бас", "cymbal"].contains(where: { next.hasPrefix($0) }) else { return nil }
        return InstrumentCatalog.entry("strings-ensemble").map { ($0, 1) }
    }

    // MARK: Notes

    /// The sentences for the missing instruments the words want whose stand-in is among the song's sounds, once each.
    static func notes(in words: [String], playing ids: Set<String>) -> [String] {
        var found: [String] = [], index = 0
        while index < words.count {
            let next = index + 1 < words.count && !InstrumentRequest.isPunctuation(words[index + 1]) ? words[index + 1] : ""
            if let nature = NamedTextures.nature(words, at: index) {
                let note = NamedTextures.natureNotes[nature.isWater ? 0 : 1]
                if !nature.isWater || ids.contains("tex-ocean-drum"), !found.contains(note), !InstrumentRequest.negated(words, at: index) { found.append(note) }
                index += nature.length; continue
            }
            if let length = NamedTextures.crackle(words, at: index) {
                if !found.contains(NamedTextures.natureNotes[2]), !InstrumentRequest.negated(words, at: index) { found.append(NamedTextures.natureNotes[2]) }
                index += length; continue
            }
            guard !InstrumentRequest.isPunctuation(words[index]), let (sound, length) = match(words[index], next: next) else { index += 1; continue }
            if ids.contains(sound.standIn), InstrumentCatalog.entry(sound.standIn) != nil, !found.contains(sound.note), !isRefused(words, at: index) { found.append(sound.note) }
            index += length
        }
        return found
    }

    /// The name at `index` is left out, or is no instrument there («в канун зимы»).
    static func isRefused(_ words: [String], at index: Int) -> Bool { InstrumentRequest.negated(words, at: index) || HandDrums.isOther(words, at: index) }

    /// The note's key for a name in an answer that `id` stands in for. "Celesta" and "wurlitzer" have had their own sentence since 59
    /// ("there isn’t one, so it used Glockenspiel").
    static func note(forAsked asked: String, id: String) -> String? {
        if ["glockenspiel", "rhodes"].contains(id), InstrumentCatalog.synonyms[InstrumentCatalog.normalize(asked)] == id { return nil }
        return named(asked).flatMap { $0.standIn == id ? $0.note : nil }
    }

    /// The missing instrument an answer or a search names ("lap-steel", "Oud", «электрогитара и канун»).
    static func named(_ asked: String) -> Sound? {
        let words = InstrumentRequest.words(asked.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " "))
        return words.indices.lazy.compactMap { index in match(words[index], next: index + 1 < words.count ? words[index + 1] : "")?.sound }.first
    }

    // MARK: Search

    /// A recording's search tags carry a mark for every missing instrument it stands in for; the mark itself is no word to find.
    static let markPrefix = "~"
    static func marks(for id: String) -> [String] { marksByID[id] ?? [] }
    private static let marksByID = Dictionary(grouping: table, by: \.standIn).mapValues { $0.map(\.mark) }

    // MARK: Places

    /// Zithers sing over other instruments' chords: a kanun or a koto leaves them to another instrument of `entries` that can play them.
    /// So do the ones that play a line: "cello and piano", «труба и рояль» put the cello on the chords and the piano on the melody, only
    /// because the cello was named first. `line`: a bowed string, a horn, a bell, a harmonica; `both`: chords where nobody better is named.
    private static let line: Set<String> = ["cellos", "cello-solo", "violins", "violas", "trumpet", "trumpet-staccato", "trombone", "french-horn", "clarinet", "harmonica", "glockenspiel", "hand-chimes", "tubular-bells"]
    private static let both: Set<String> = ["psaltery", "psaltery-bowed", "dan-tranh", "accordion", "brass-section"]
    /// Named by itself it leads and the style's own instrument plays the chords ("ballad with violin", «джаз с трубой»), unless the style's chords
    /// are its own part first of all (strings in an ambient song). A section of horns holds the chords and the style's lead plays over it ("jazz with brass").
    static func leads(_ id: String) -> Bool { isLine(id) || (both.contains(id) && !["accordion", "brass-section"].contains(id)) || id == "strings-ensemble" }
    /// 84: sleigh bells, a bell tree and the other textures took the chords from the piano beside them.
    private static func isLine(_ id: String) -> Bool { line.contains(id) || id.hasPrefix("tex-") }
    /// Strings beside a piano or a guitar leave them the chords, in either order ("strings and piano").
    static func sings(_ entry: InstrumentEntry, among entries: [InstrumentEntry]) -> Bool {
        let struck = entries.contains { [.keys, .guitar].contains($0.family) && !both.contains($0.id) }
        func rank(_ entry: InstrumentEntry) -> Int { isLine(entry.id) ? 2 : both.contains(entry.id) || (struck && entry.family == .strings) ? 1 : 0 }
        return entries.contains { !$0.isKit && $0.family != .bass && $0.roles.contains(.harmony) && rank($0) < rank(entry) }
    }

    /// The words want an instrument of Persian, Arabic or Turkish music the library lacks.
    static func namesEast(_ text: String) -> Bool {
        let words = InstrumentRequest.words(text)
        return words.indices.contains { index in
            match(words[index], next: index + 1 < words.count ? words[index + 1] : "")?.sound.east == true && !isRefused(words, at: index)
        }
    }
}
