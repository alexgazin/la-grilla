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
        Sound(["oud", "ouds", "ud", "уд", "уда", "уду", "удом", "уде"], "nylon-guitar-v2", "No oud in the library — the nylon guitar plays", east: true),
        Sound(["lute", "lutes", "лютн*"], "nylon-guitar-v2", "No lute in the library — the nylon guitar plays"),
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
        Sound(["kora", "кора", "коры", "кору", "коре", "корой"], "folk-harp", "No kora in the library — the folk harp plays"),
        // Bowed strings.
        Sound(["erhu", "эрху"], "violin-solo", "No erhu in the library — the solo violin plays"),
        Sound(["sarangi*", "саранги"], "violin-solo", "No sarangi in the library — the solo violin plays"),
        Sound(["hurdy gurdy", "колесн* лир*"], "violas", "No hurdy-gurdy in the library — the violas play"),
        // Winds.
        Sound(["duduk*", "дудук*"], "clarinet", "No duduk in the library — the clarinet plays"),
        Sound(["ney", "nay", "най", "ная", "наем", "нае"], "concert-flute", "No ney in the library — the concert flute plays", east: true),
        Sound(["shakuhachi*", "сякухати", "шакухачи"], "concert-flute", "No shakuhachi in the library — the concert flute plays"),
        Sound(["pan flute*", "panflute*", "panpipe*", "pan pipe*", "пан флейт*", "панфлейт*", "флейт* пана"], "concert-flute", "No pan flute in the library — the concert flute plays"),
        Sound(["tin whistle*", "low whistle*", "irish whistle*", "вистл*"], "recorder", "No tin whistle in the library — the recorder plays"),
        Sound(["bagpipe*", "волынк*", "волынок"], "oboe", "No bagpipes in the library — the oboe plays"),
        Sound(["zurna*", "shehnai*", "зурн*"], "oboe", "No zurna in the library — the oboe plays", east: true),
        Sound(["english horn*", "cor anglais", "английск* рожок", "английск* рожк*"], "oboe", "No English horn in the library — the oboe plays"),
        Sound(["bass clarinet*", "бас кларнет*", "басов* кларнет*"], "clarinet", "No bass clarinet in the library — the clarinet plays"),
        Sound(["flugelhorn*", "флюгельгорн*"], "trumpet", "No flugelhorn in the library — the trumpet plays"),
        Sound(["melodica*"], "harmonica", "No melodica in the library — the harmonica plays"),
        Sound(["bandoneon*", "bandoneón*", "бандонеон*"], "accordion", "No bandoneon in the library — the accordion plays"),
        // Basses, guitars and keys.
        Sound(["fretless bass*", "fretless", "безладов* бас*", "безладов*"], "bass-flatwound", "No fretless bass in the library — the flatwound bass plays"),
        Sound(["fretless guitar*", "безладов* гитар*"], "electric-clean", "No fretless guitar in the library — the clean electric guitar plays"),
        Sound(["lap steel*", "лэп стил*", "лап стил*"], "electric-clean", "No lap steel in the library — the clean electric guitar plays"),
        Sound(["pedal steel*", "педал стил*", "педаль стил*"], "electric-clean", "No pedal steel in the library — the clean electric guitar plays"),
        Sound(["slide guitar*", "bottleneck guitar*", "слайд гитар*", "слайдов* гитар*"], "electric-clean", "No slide guitar in the library — the clean electric guitar plays"),
        Sound(["12 string*", "twelve string*", "12 струнн*", "двенадцатиструнн*"], "steel-guitar", "No twelve-string guitar in the library — the acoustic guitar plays"),
        Sound(["felt piano*", "felted piano*", "фетров* пианин*", "фетров* фортепиан*", "войлочн* пианин*", "войлочн* фортепиан*", "фелт пиан*"], "upright-piano", "No felt piano in the library — the upright piano plays"),
        Sound(["wurlitzer*", "wurli", "вурлитцер*", "вурлицер*"], "rhodes", "No Wurlitzer in the library — the Rhodes plays"),
        Sound(["mellotron*", "меллотрон*"], "strings-ensemble", "No Mellotron in the library — the string ensemble plays"),
        Sound(["celesta*", "челест*"], "glockenspiel", "No celesta in the library — the glockenspiel plays"),
        Sound(["music box*", "музыкальн* шкатулк*"], "glockenspiel", "No music box in the library — the glockenspiel plays"),
        // Metal, bowls and reeds.
        Sound(["tongue drum*", "steel tongue", "глюкофон*", "язычков* барабан*", "лепестков* барабан*"], "hang", "No tongue drum in the library — the handpan plays"),
        Sound(["singing bowl*", "tibetan bowl*", "поющ* чаш*", "тибетск* чаш*"], "hand-chimes", "No singing bowls in the library — the hand chimes play"),
        Sound(["jaw harp*", "jews harp*", "jew's harp*", "mouth harp*", "варган*"], "didgeridoo", "No jaw harp in the library — the didgeridoo plays"),
        // Drums (`HandDrums` reads their names and picks the kit).
        Sound(["tombak*", "tonbak*", "zarb", "томбак*", "тонбак*", "зарб", "зарба", "зарбе", "зарбом", "зарбу"], "kit-frame-drums", "No tombak in the library — a darbuka and frame drums play"),
        Sound(["daf", "dafs", "doira", "dayereh", "даф", "дафа", "дафу", "дафе", "дафом", "дафы", "дойр*"], "kit-frame-drums", "No daf in the library — frame drums and a tambourine play"),
        Sound(["bodhran*", "bodhrán*", "боуран*", "бойран*", "бодран*"], "kit-frame-drums", "No bodhran in the library — a frame drum plays"),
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
    static let eves = ["нов", "рожд", "праздн", "пасх", "свадьб", "хеллоуин", "хэллоуин", "дня", "войн"]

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

    /// The words leave out the instrument at `index`: a negation does, or "and" after another one left out. «Без кануна и уда» refuses both, in
    /// the case «без» asks for; «без ударных и мандолина» wants the mandolin.
    static func isRefused(_ words: [String], at index: Int) -> Bool {
        if InstrumentRequest.negated(words, at: index) { return true }
        let next = index + 1 < words.count ? words[index + 1] : ""
        guard index >= 2, match(words[index], next: next) != nil || HandDrums.match(words[index], next: next) != nil, let last = words[index].last,
              words[index - 1] == "and" || (["и", "или", "ни"].contains(words[index - 1]) && "аяыи".contains(last) && !feminine.contains(words[index])) else { return false }
        return InstrumentRequest.names(words, at: index - 2) && isRefused(words, at: index - 2)
    }
    /// Refusing an instrument the library lacks takes nothing away: "Spanish guitar, no oud" keeps the guitar. Only the recordings that are
    /// heard as the refused one are left out with it: the kanun's, the koto's and the sitar's.
    static func takesNothingAway(_ words: [String], at index: Int) -> Bool {
        match(words[index], next: index + 1 < words.count ? words[index + 1] : "").map { !alike.contains($0.sound.standIn) } ?? false
    }
    static let alike: Set<String> = ["psaltery", "dan-tranh", "strumstick"]
    private static let feminine: Set<String> = ["балалайка", "мандолина", "домра", "домбра", "зурна", "лютня", "кора", "пипа", "волынка", "мелодика", "дарбука", "дойра", "челеста", "баглама", "цитра"]

    /// The words without the kind after a name: "lap steel guitar", "fretless bass guitar" and "ney flute" are one instrument.
    static func shortened(_ words: [String]) -> [String] {
        var result: [String] = [], index = 0
        while index < words.count {
            let next = index + 1 < words.count && !InstrumentRequest.isPunctuation(words[index + 1]) ? words[index + 1] : ""
            guard let found = match(words[index], next: next) else { result.append(words[index]); index += 1; continue }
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
        guard bowed.contains(where: { word.hasPrefix($0) }), InstrumentWords.match(next, next: "") == nil, !next.hasPrefix("bass"), !next.hasPrefix("бас") else { return nil }
        return InstrumentCatalog.entry("strings-ensemble").map { ($0, 1) }
    }

    // MARK: Notes

    /// The sentences for the missing instruments the words want whose stand-in is among the song's sounds, once each.
    static func notes(in words: [String], playing ids: Set<String>) -> [String] {
        var found: [String] = []
        for index in words.indices where !InstrumentRequest.isPunctuation(words[index]) {
            let next = index + 1 < words.count && !InstrumentRequest.isPunctuation(words[index + 1]) ? words[index + 1] : ""
            guard let sound = match(words[index], next: next)?.sound, ids.contains(sound.standIn), InstrumentCatalog.entry(sound.standIn) != nil,
                  !found.contains(sound.note), !isRefused(words, at: index) else { continue }
            found.append(sound.note)
        }
        return found
    }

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
    static func leads(_ id: String) -> Bool { line.contains(id) || (both.contains(id) && !["accordion", "brass-section"].contains(id)) || id == "strings-ensemble" }
    /// Strings beside a piano or a guitar leave them the chords, in either order ("strings and piano").
    static func sings(_ entry: InstrumentEntry, among entries: [InstrumentEntry]) -> Bool {
        let struck = entries.contains { [.keys, .guitar].contains($0.family) && !both.contains($0.id) }
        func rank(_ entry: InstrumentEntry) -> Int { line.contains(entry.id) ? 2 : both.contains(entry.id) || (struck && entry.family == .strings) ? 1 : 0 }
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
