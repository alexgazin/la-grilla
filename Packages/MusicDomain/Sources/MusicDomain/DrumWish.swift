import Foundation

// MARK: - 84 · Parts of the song in the words

/// A part of a song as words name it: "in the intro", «во втором куплете», "the first 8 bars", "at the end".
enum PartSpot: Hashable, Sendable {
    /// Parts by their letter (`StyleForms.letter`: i intro, v verse, p pre-chorus, c chorus, s solo, k break, b bridge, o outro): all of them,
    /// or one (1 is the first, -1 the last).
    case part(String, Int?)
    case opening, middle, ending
    case firstBars(Int)

    typealias Form = [(name: String, bars: Int)]

    /// The parts of a form the words mean. A song of one part has no parts to tell apart.
    func indices(in form: Form) -> Set<Int> {
        let letters = form.map { StyleForms.letter($0.name) }, last = form.count - 1
        guard last > 0 else { return [] }
        func all(_ letter: String) -> [Int] { letters.indices.filter { letters[$0] == letter } }
        switch self {
        case .part(let letter, let number):
            var found = all(letter)
            // A form without that part: its first part opens the song, its last one ends it, a break and a bridge stand for each other.
            if found.isEmpty { found = letter == "k" ? all("b") : letter == "b" ? all("k") : letter == "i" ? [0] : letter == "o" && last > 1 ? [last] : [] }
            guard let number, !found.isEmpty else { return Set(found) }
            return number < 0 ? [found[found.count - 1]] : number <= found.count ? [found[number - 1]] : []
        case .opening:
            return Set(0..<min(last, max(1, letters.prefix { $0 == "i" }.count)))
        case .middle:
            let found = all("b") + all("k")
            return found.isEmpty ? (last > 1 ? [form.count / 2] : []) : Set(found)
        case .ending:
            return last > 1 ? Set((form.count - min(last, max(1, letters.reversed().prefix { $0 == "o" }.count)))..<form.count) : []
        case .firstBars(let bars):
            var end = 0
            return Set(form.indices.dropLast().prefix { end += form[$0].bars; return $0 == 0 || end <= bars })
        }
    }
}

/// Finds the parts words name.
enum PartWords {
    struct Found: Equatable { var spot: PartSpot; var range: Range<Int> }

    private static let stems: [(stems: [String], letter: String)] = [
        (["prechorus", "pre-chorus", "предприпев", "пред-припев", "пре-припев"], "p"), (["вступлен", "интро"], "i"), (["verse", "куплет"], "v"),
        (["chorus", "refrain", "припев", "рефрен"], "c"), (["breakdown", "брейкдаун"], "k"), (["bridge", "бридж", "проигрыш"], "b"),
        (["outro", "аутро", "концовк", "finale"], "o"),
    ]
    private static let exact: [String: String] = [
        "intro": "i", "intros": "i", "introduction": "i", "ending": "o", "coda": "o", "кода": "o", "коде": "o", "коду": "o",
        "финал": "o", "финале": "o", "финала": "o", "финалу": "o",
    ]
    private static let ordinals: [(stem: String, number: Int)] = [
        ("first", 1), ("second", 2), ("third", 3), ("last", -1), ("final", -1), ("перв", 1), ("втор", 2), ("трет", 3), ("последн", -1), ("финальн", -1),
    ]
    private static let numbers: [(stem: String, number: Int)] = [
        ("one", 1), ("two", 2), ("three", 3), ("four", 4), ("five", 5), ("six", 6), ("seven", 7), ("eight", 8), ("nine", 9), ("twelve", 12), ("sixteen", 16),
        ("один", 1), ("одно", 1), ("два", 2), ("две", 2), ("двух", 2), ("три", 3), ("трех", 3), ("четыр", 4), ("пять", 5), ("пяти", 5), ("шест", 6), ("семь", 7), ("восем", 8),
        ("восьм", 8), ("девят", 9), ("двенадцат", 12), ("шестнадцат", 16), ("fifth", 5), ("ninth", 9), ("пят", 5), ("седьм", 7),
    ]

    /// A number in digits or words: "8", "9-го", "1st", "eight", «девятого».
    static func number(_ word: String) -> Int? {
        let digits = word.prefix { $0.isNumber }
        if !digits.isEmpty { return digits.count <= 3 ? Int(digits) : nil }
        // The longer words first: «шестнадцать» is not six.
        return numbers.filter { word.hasPrefix($0.stem) }.max { $0.stem.count < $1.stem.count }?.number ?? ordinals.first { word.hasPrefix($0.stem) && $0.number > 0 }?.number
    }

    static func isBars(_ word: String) -> Bool { ["bar", "bars", "measure", "measures"].contains(word) || word.hasPrefix("такт") }

    /// The part a word names, without its number.
    static func letter(_ word: String, next: String) -> String? {
        if let letter = exact[word] { return letter }
        if word == "pre", next.hasPrefix("chorus") { return "p" }
        return stems.first { $0.stems.contains { word.hasPrefix($0) } }?.letter
    }

    private static let songs = ["song", "track", "piece", "tune", "composition", "loop", "new", "песн", "трек", "композиц", "мелоди", "нов", "луп"]

    /// Every part named, in order. "Start a new song" and "from the first bar" name none.
    static func found(_ words: [String]) -> [Found] {
        var result: [Found] = [], index = 0
        func at(_ place: Int) -> String { words.indices.contains(place) ? words[place] : "" }
        func ordinal(_ word: String) -> Int? {
            if let first = word.first, first.isNumber, word.contains(where: \.isLetter), let value = number(word) { return value }
            return ordinals.first { word.hasPrefix($0.stem) && word != "firstly" }?.number
        }
        while index < words.count {
            let word = words[index]
            if var letter = letter(word, next: at(index + 1)) {
                var range = index..<(word == "pre" ? index + 2 : index + 1), number: Int?
                if letter == "o", word == "ending", ["with", "the", "on", "in"].contains(at(index + 1)) { letter = "" }
                if let before = ordinal(at(index - 1)) { number = before; range = (index - 1)..<range.upperBound }
                else if let after = Int(at(range.upperBound)), after < 10, !isBars(at(range.upperBound + 1)), !at(range.upperBound + 1).hasPrefix("bpm") { number = after; range = range.lowerBound..<(range.upperBound + 1) }
                result.append(Found(spot: letter.isEmpty ? .ending : .part(letter, number), range: range))
                index = range.upperBound
                continue
            }
            // "In the break", «в соло»: these words name a part only after such a preposition.
            let before = ["the", "a", "этом", "самом"].contains(at(index - 1)) ? at(index - 2) : at(index - 1)
            if ["in", "during", "over", "under", "for", "в", "во", "на", "под", "during"].contains(before) {
                if ["break", "drop"].contains(word) || word == "брейке" || word == "брейк" || word == "дропе" { result.append(Found(spot: .part(word.hasPrefix("dro") || word.hasPrefix("дро") ? "c" : "k", nil), range: index..<(index + 1))); index += 1; continue }
                if ["solo", "соло"].contains(word), at(index + 1).isEmpty || InstrumentRequest.isPunctuation(at(index + 1)) || InstrumentRequest.breaks.contains(at(index + 1)) {
                    result.append(Found(spot: .part("s", nil), range: index..<(index + 1))); index += 1; continue
                }
            }
            // "The first 8 bars", «первые восемь тактов», "last bars".
            if let place = ordinals.first(where: { word.hasPrefix($0.stem) })?.number, place == 1 || place == -1, !["from", "с", "со"].contains(at(index - 1)), !(at(index - 1) == "the" && at(index - 2) == "from") {
                var next = index + 1, count: Int?
                if ["few", "couple", "several", "несколько", "пару", "пара"].contains(at(next)) { next += at(next + 1) == "of" ? 2 : 1 } else if let value = number(at(next)) { count = value; next += 1 }
                if isBars(at(next)) || ["seconds", "second", "minute", "секунд", "секунды", "минуту", "минута"].contains(at(next)) {
                    let bars = isBars(at(next)) ? count : nil
                    result.append(Found(spot: place < 0 ? .ending : bars.map { .firstBars($0) } ?? .opening, range: index..<(next + 1)))
                    index = next + 1
                    continue
                }
                if word == "first", at(index - 1) == "at" { result.append(Found(spot: .opening, range: (index - 1)..<(index + 1))); index += 1; continue }
            }
            if let spot = weak(words, at: index) { result.append(Found(spot: spot, range: index..<(index + 1))) }
            index += 1
        }
        return result
    }

    /// "At the start", «сначала», "in the middle", «в конце», "it begins without drums".
    private static func weak(_ words: [String], at index: Int) -> PartSpot? {
        let word = words[index]
        func at(_ place: Int) -> String { words.indices.contains(place) ? words[place] : "" }
        let article = ["the", "very", "самом", "самого"].contains(at(index - 1))
        let before = article ? (["the"].contains(at(index - 2)) ? at(index - 3) : at(index - 2)) : at(index - 1)
        if ["сначала", "сперва", "поначалу", "вначале", "изначально", "initially"].contains(word) { return .opening }
        if ["middle", "середине", "середина", "середину"].contains(word) { return .middle }
        if ["start", "beginning", "outset", "opening", "начале", "начало", "началу", "начала"].contains(word), ["at", "in", "for", "during", "в", "на", "к"].contains(before) || (article && before != "from") || word == "начало" { return .opening }
        if ["end", "конце", "конец", "концу"].contains(word), !["до", "until", "till", "to"].contains(before) { return ["at", "in", "towards", "toward", "near", "в", "под", "к", "the"].contains(before) || article || word == "конец" ? .ending : nil }
        // The song opens or ends in some way; "start a new song" only asks for one.
        let object = (1...3).contains { step in songs.contains { at(index + step).hasPrefix($0) } }
        if !object, ["start", "starts", "starting", "begin", "begins", "beginning", "open", "opens"].contains(word) || ["начин", "начн", "начать", "начат", "открыва"].contains(where: { word.hasPrefix($0) }),
           !["from", "с", "со"].contains(before) { return .opening }
        if ["ends", "closes", "finishes"].contains(word) || ["заканчива", "законч", "заверша"].contains(where: { word.hasPrefix($0) }) { return .ending }
        return nil
    }
}

// MARK: - 84 · What the words say about the drums

/// One reading of everything a request says about the drums, for every part of the composer.
///
/// Until 84 any refused word for a beat took the drums out of the whole song. "No drums in the intro", "live drums, no drum machine",
/// "handpan and cajon, no drum kit", «без громких барабанов» and "drums from bar 1, no drums in the outro" all ended without a beat.
struct DrumWish: Equatable, Sendable {
    /// The whole song goes without a beat.
    var refused = false
    /// The words ask for a beat: by name, by leaving it out of one part only, or by refusing one kind of it ("no loud drums").
    var asked = false
    /// They ask for it with a word for a beat, not only by the name of a kit ("cajon", "brushes").
    var byName = false
    /// Where a beat does not play.
    var silent: [Rest] = []
    /// The beat plays in these parts alone.
    var only: [PartSpot] = []
    /// Parts the words want a beat in.
    var plays: [PartSpot] = []
    /// "Drums from bar 1", «сразу бит».
    var fromStart = false
    /// "No drum kit, only percussion": a beat played by hands.
    var handsOnly = false
    /// "No drum machine", "no 808s": a real kit.
    var refusesMachine = false
    /// "Drums not programmed", «барабаны не как MIDI», «не делай барабаны механическими»: a live drummer.
    var refusesSynthetic = false
    /// "No rhythm section": no bass either.
    var refusesSection = false
    /// "No kick", «без хэтов»: the beat stays without those pads.
    var mutedPads: Set<Int> = []

    /// A stretch of the form without a beat.
    struct Rest: Hashable, Sendable {
        /// `within`: in the part; `before`: until it; `through`: until it is over; `after`: once it is over; `from`: from its start on.
        enum Relation: Sendable { case within, before, through, after, from }
        var relation: Relation, spot: PartSpot

        func indices(in form: PartSpot.Form) -> Set<Int> {
            let hits = spot.indices(in: form)
            guard let first = hits.min(), let last = hits.max() else { return [] }
            switch relation {
            case .within: return hits
            case .before: return Set(0..<first)
            case .through: return Set(0...first)
            case .after: return Set((last + 1)..<max(last + 1, form.count))
            case .from: return Set(first..<form.count)
            }
        }
    }

    /// The words say in which parts the beat plays, so the app does not take it out of others.
    var placed: Bool { inParts || fromStart }
    /// They name parts with or without the drums ("drums only in the chorus").
    var inParts: Bool { !silent.isEmpty || !only.isEmpty || !plays.isEmpty }

    /// The parts of a form without a beat; none when that would leave the song without any.
    func silentParts(_ form: PartSpot.Form) -> Set<Int> {
        var parts = silent.reduce(into: Set<Int>()) { $0.formUnion($1.indices(in: form)) }
        let playing = only.reduce(into: Set<Int>()) { $0.formUnion($1.indices(in: form)) }
        if !playing.isEmpty { parts.formUnion(Set(form.indices).subtracting(playing)) }
        return parts.count < form.count ? parts : []
    }

    /// The parts that must have one.
    func playingParts(_ form: PartSpot.Form) -> Set<Int> {
        var parts = (only + plays).reduce(into: Set<Int>()) { $0.formUnion($1.indices(in: form)) }
        for rest in silent {
            let hits = rest.spot.indices(in: form)
            if rest.relation == .before, let first = hits.min() { parts.insert(first) }
            if rest.relation == .through, let first = hits.min(), first + 1 < form.count { parts.insert(first + 1) }
        }
        if fromStart, !form.isEmpty { parts.insert(0) }
        // The beat comes in as soon as an opening without drums is over.
        let quiet = silentParts(form)
        if quiet.contains(0), let first = form.indices.first(where: { !quiet.contains($0) }) { parts.insert(first) }
        return parts.subtracting(quiet)
    }

    /// How many bars the words leave without a beat at the start ("the drums come in at bar 9").
    var openingBars: Int? {
        silent.compactMap { rest in if case .firstBars(let bars) = rest.spot, rest.relation == .within { bars } else { nil } }.max()
    }
}

extension DrumWish {
    // MARK: Words

    /// "A drumless track".
    private static let drumless: Set<String> = ["drumless", "beatless", "drum-free", "drums-free", "beat-free", "percussion-free", "no-drums", "no-drum", "no-beat"]
    /// Words between a negation and the drums that change nothing ("no need for any drums", «не надо никаких барабанов»).
    static let fillers: Set<String> = [
        "any", "the", "a", "an", "all", "need", "want", "use", "using", "add", "adding", "include", "play", "to", "hear", "have", "having", "for", "of", "kind", "kinds", "sort", "type", "single", "more",
        "i", "me", "us", "please", "put", "at", "some", "real", "actual", "be", "about",
        "всяких", "вообще", "надо", "нужно", "нужны", "нужен", "нужна", "использовать", "используй", "используйте", "добавлять", "добавляй", "добавляйте", "хочу", "хотим", "хочется",
        "слышать", "ставь", "ставить", "ставьте", "каких-либо", "каких-то", "какие-либо", "больше", "играть", "мне", "нам", "самих", "этих", "никаких", "никакого", "никакой",
        "должно", "должны", "быть", "было", "будет", "одного", "единого", "про",
    ]
    /// «Не делай барабаны громкими», "don't make the drums too busy": how they sound, not whether they play.
    private static let making: Set<String> = ["делай", "делайте", "делать", "сделай", "make", "making", "let", "keep"]
    /// "The drums stop in the bridge" ("drop" only with "out": "the beat drops in the chorus" brings it in).
    private static let leaving = ["stop", "pause", "rest", "disappear", "leave", "silent", "выпад", "замолк", "замолч", "замира", "пропад", "уход", "исчез", "молч", "стих", "прекращ", "отдых",
                                  "останавл", "умолк"]
    /// "The drums come in late"; "don't delay the drums" asks for them at once.
    private static let late = ["late", "delay", "поздн", "затяг", "затян", "тяни"]
    private static let nots: Set<String> = ["no", "not", "don't", "dont", "doesn't", "never", "shouldn't", "без", "не", "никогда"]
    private static let removals: Set<String> = [
        "remove", "removing", "skip", "omit", "exclude", "mute", "cut", "убери", "уберите", "убрать", "убрав", "исключи", "исключите", "исключить", "выключи", "выключите", "выключить",
        "отключи", "отключите", "отключить", "выкинь", "выкинуть",
    ]
    /// Kinds of a beat whose refusal still asks for one: "no loud drums".
    private static let loud = ["loud", "heavy", "hard", "aggressive", "busy", "big", "fast", "harsh", "strong", "dense", "громк", "тяжел", "жестк", "агрессивн", "резк", "быстр", "сильн", "навязчив",
                               "активн", "плотн", "мощн", "грубы", "груб"]
    /// Things made of drums: refusing one leaves the drums.
    private static let things = ["machine", "loop", "fill", "solo", "roll", "sample", "sound", "drop", "машин", "луп", "соло", "сэмпл", "семпл", "сбивк", "дроб", "звук", "синт",
                                 "break", "chang", "switch", "сбивок", "брейк", "переход", "вставк", "вставок", "проигрыш"]
    private static let machines = ["machine", "машин", "sample", "сэмпл", "семпл"]
    /// Words that carry on to a later part of the song.
    private static let later: Set<String> = ["then", "later", "afterwards", "afterward", "потом", "затем", "позже", "дальше", "далее", "после"]
    private static let contrast: Set<String> = ["but", "just", "only", "instead", "но", "а", "только", "лишь", "просто", "зато", "вместо"]
    private static let hard: Set<String> = ["then", "but", "however", "while", "whereas", "afterwards", "afterward", "потом", "затем", "но", "а", "зато"]
    private static let joiners: Set<String> = ["and", "or", "nor", "plus", "и", "или", "ни", "плюс", ","]
    private static let between: Set<String> = ["in", "the", "on", "during", "for", "at", "a", "its", "в", "во", "на", "к", "both", "each", "every", "обоих", "каждом", "всех", "all"]
    private static let entering: [String] = ["come", "comes", "coming", "enter", "start", "kick", "join", "begin", "drop", "arriv", "appear", "вступ", "вход", "войд", "появ", "начин", "начн", "включ", "зайд", "заход", "врыва", "подключ"]
    /// Words that want a beat although the text says there is none now: «тут нет барабанов, добавь».
    static let wishes = ["добав", "add", "хочу", "нужн", "верни", "почему", "где", "why", "where", "should", "сделай", "вставь", "put"]
    /// "Then the band comes in": the drums come with it.
    private static let bands: Set<String> = ["band", "everything", "everyone", "everybody", "группа", "бэнд", "бенд", "все", "ансамбль", "состав", "остальные", "остальное"]

    /// How many words from `index` on name a drum machine ("drum machine", «драм-машина», «ритм машина»), or 0.
    private static func machine(_ words: [String], at index: Int) -> Int {
        let word = words[index], next = index + 1 < words.count ? words[index + 1] : ""
        if ["drum-machine", "drummachine", "драм-маш", "драммаш", "ритм-маш", "ритм-бокс", "ритмбокс"].contains(where: { word.hasPrefix($0) }) { return 1 }
        return ["drum", "драм", "ритм", "rhythm", "beat"].contains(word) && (next.hasPrefix("machine") || next.hasPrefix("машин")) ? 2 : 0
    }
    /// «MIDI-барабаны», «трэп-бит»: the kind before the hyphen, when the word after it names the beat.
    private static func joinedKind(_ word: String) -> String? {
        let parts = word.split(separator: "-").map(String.init)
        guard parts.count > 1, let last = parts.last, !InstrumentRequest.isBeatWord(word), InstrumentRequest.isBeatWord(last) else { return nil }
        return parts.dropLast().joined(separator: "-")
    }
    /// Drums that play notes: a steel drum, a tongue drum.
    private static let melodic: Set<String> = ["steel", "tongue", "tank", "slit", "hapi", "rav"]

    private enum Noun { case drums, percussion, beat, rhythm }
    private static func noun(_ word: String) -> Noun {
        if word.hasPrefix("perc") || word.hasPrefix("перкусс") { return .percussion }
        if ["beat", "бит"].contains(where: { word.hasPrefix($0) }) { return .beat }
        return ["rhythm", "ритм", "groove", "грув", "трениров", "workout"].contains(where: { word.hasPrefix($0) }) ? .rhythm : .drums
    }
    /// The kit's pads (`Compiler.padNames`) a word names.
    private static func pads(_ word: String) -> Set<Int> {
        if ["hat", "hats", "hihat", "hihats", "hi-hat", "hi-hats"].contains(word) || ["хэт", "хай-хэт", "хайхэт"].contains(where: { word.hasPrefix($0) }) { return [2, 3] }
        let named: [(stems: [String], pads: Set<Int>)] = [
            (["kick", "бочк"], [0]), (["snare", "снейр"], [1]), (["clap", "хлопк"], [4]), (["cymbal", "тарелк", "тарелок"], [9, 10]), (["cowbell", "ковбел", "коубел"], [12]),
        ]
        if let pads = named.first(where: { $0.stems.contains { word.hasPrefix($0) } })?.pads { return pads }
        return ["toms", "томы", "томов"].contains(word) ? [6, 7, 8] : []
    }

    /// 84: a word for all of the drums, not for one of them.
    static func isWhole(_ word: String) -> Bool { InstrumentRequest.isBeatWord(word) && pads(word).isEmpty }

    private enum Standing { case wanted, refused, loudness, kind }

    /// The words of a request with the places where a colon or a dash follows ("Intro: handpan only").
    static func marked(_ text: String) -> (words: [String], colons: Set<Int>) {
        let mark = "partlabelmark"
        var text = RefusedWords.spelledOut(PlainRequest.text(text)).replacingOccurrences(of: ":", with: " , \(mark) , ")   // 84: "avoid: drums, piano"
        for dash in [" — ", " – ", " - "] { text = text.replacingOccurrences(of: dash, with: " , \(mark) , ") }
        var words: [String] = [], colons = Set<Int>(), skip = false
        for word in InstrumentRequest.words(text) {
            if word == mark { if !words.isEmpty { colons.insert(words.count - 1) }; skip = true; continue }
            if skip { skip = false; if word == "," { continue } }
            words.append(word)
        }
        return (words, colons)
    }

    init(_ text: String) {
        let (words, colons) = Self.marked(text)
        let readings = InstrumentRequest.readings(words), parts = PartWords.found(words)
        // "For drummers", «под мои барабаны»: the musician plays them.
        if readings.contains(where: { $0.own && $0.entry.isKit }) || OwnInstrument.playsDrums(words) { refused = true; return }
        var consumed = Set<Int>()
        for reading in readings { consumed.formUnion(reading.index..<(reading.index + reading.length)) }
        func at(_ index: Int) -> String { words.indices.contains(index) ? words[index] : "" }
        // «Без язычкового барабана», "no talking drum": the word ends a name that is refused or plays notes.
        func endsName(_ index: Int) -> Bool {
            index > 0 && InstrumentRequest.match(words, at: index - 1).map { $0.length > 1 && (!$0.entry.isKit || InstrumentRequest.negated(words, at: index - 1)) } == true
        }

        // Every mention of the drums: a run of beat words ("drum beat", "hi hat"), or a kit by name ("cajon", "live drums").
        struct Mention { var range: Range<Int>; var noun: Noun; var standing: Standing; var isKit = false }
        var mentions: [Mention] = [], index = 0
        // «Удары по деке, без барабанов», "body hits, no drums": the guitar's own body is the drum.
        let body = RecordedKits.bodyHits(words).flatMap { InstrumentRequest.negated(words, at: $0.lowerBound) ? nil : $0 }
        while index < words.count {
            if let body, body.lowerBound == index {
                mentions.append(Mention(range: body, noun: .percussion, standing: .wanted, isKit: true))
                index = body.upperBound
                continue
            }
            if let reading = readings.first(where: { $0.index == index }) {
                if reading.entry.isKit { mentions.append(Mention(range: index..<(index + reading.length), noun: .percussion, standing: reading.negated ? .refused : .wanted, isKit: true)) }
                index += reading.length
                continue
            }
            let word = words[index]
            let machine = Self.machine(words, at: index)
            if machine > 0 {
                let range = index..<(index + machine)
                if Self.standing(words, range) == .wanted { mentions.append(Mention(range: range, noun: .drums, standing: .wanted)) } else { refusesMachine = true }
                index += machine
                continue
            }
            if let kind = Self.joinedKind(word) {
                let standing = Self.standing(words, index..<(index + 1))
                mentions.append(Mention(range: index..<(index + 1), noun: Self.noun(word.split(separator: "-").last.map(String.init) ?? word),
                                        standing: standing == .refused ? (Self.isCharacter(kind) ? .loudness : .kind) : standing))
                index += 1
                continue
            }
            if !consumed.contains(index), !InstrumentRequest.isBeatWord(word) {
                let pads = Self.pads(word)
                if !pads.isEmpty, Self.standing(words, index..<(index + 1)) == .refused { mutedPads.formUnion(pads) }
            }
            guard !consumed.contains(index), InstrumentRequest.isBeatWord(word) || Self.drumless.contains(word),
                  !(word.hasPrefix("drum") && Self.melodic.contains(at(index - 1))), !endsName(index) else { index += 1; continue }
            var end = index + 1
            while end < words.count, !consumed.contains(end), InstrumentRequest.isBeatWord(words[end]) { end += 1 }
            let range = index..<end, next = at(end)
            index = end
            // "The beat kicks in", "rhythm guitar", «8 бит».
            if word.hasPrefix("kick"), next == "in" || next == "off" { continue }
            if InstrumentRequest.isRhythmGuitar(words, at: range.lowerBound) { continue }
            if word.hasPrefix("бит") || word == "bit", Int(at(range.lowerBound - 1)) != nil { continue }
            let standing = Self.drumless.contains(word) ? .refused : Self.standing(words, range)
            // "Drum and bass" is a style.
            if word.hasPrefix("drum'n") || RefusedWords.isCompound(word) || (word == "drum" && (next == "bass" || (["and", "n", "'n'", "n'", "'n"].contains(next) && at(end + 1) == "bass"))) {
                if standing == .wanted { asked = true; byName = true }
                continue
            }
            if standing == .refused {
                if Self.things.contains(where: { next.hasPrefix($0) }) {
                    if Self.machines.contains(where: { next.hasPrefix($0) }) { refusesMachine = true }
                    continue
                }
                if ["808", "808s", "909"].contains(word) { refusesMachine = true; continue }
                let pads = Self.pads(word)
                if !pads.isEmpty { mutedPads.formUnion(pads); continue }
                if next.hasPrefix("section") || next.hasPrefix("секци") || word.hasPrefix("ритм-секци") { refusesSection = true }
            }
            mentions.append(Mention(range: range, noun: Self.noun(word), standing: standing))
        }

        // The parts each mention is about.
        func isEnd(_ index: Int) -> Bool { index < 0 || index >= words.count || InstrumentRequest.isPunctuation(words[index]) }
        func within(_ range: Range<Int>, _ mention: Int) -> Bool { mentions.indices.contains { $0 != mention && mentions[$0].range.overlaps(range) } }
        /// The parts named beside a mention, each with the word before it; `later`: a "then" stands before the mention.
        func places(_ number: Int) -> (parts: [PartWords.Found], clause: Range<Int>, later: Bool) {
            let range = mentions[number].range
            var low = range.lowerBound, high = range.upperBound
            while high < words.count, !isEnd(high), !Self.hard.contains(words[high]), !["and", "и", "plus", "плюс"].contains(words[high]), !within(high..<(high + 1), number) { high += 1 }
            while low > 0, !isEnd(low - 1), !Self.hard.contains(words[low - 1]), !["and", "и", "plus", "плюс"].contains(words[low - 1]), !within((low - 1)..<low, number) { low -= 1 }
            let clause = low..<high
            let isLater = Self.later.contains(at(low - 1)) || (low..<high).contains { Self.later.contains(words[$0]) && words[$0] != "после" }
            var near = parts.filter { $0.range.lowerBound >= range.upperBound && $0.range.upperBound <= high }
            if let last = near.last {
                // "In the intro and outro", «во вступлении, в бридже и в конце».
                var end = last.range.upperBound
                while Self.joiners.contains(at(end)) {
                    var next = end + 1
                    while Self.between.contains(at(next)) { next += 1 }
                    guard let more = parts.first(where: { $0.range.lowerBound == next }), isEnd(more.range.upperBound) || Self.joiners.contains(at(more.range.upperBound)) else { break }
                    near.append(more); end = more.range.upperBound
                }
                return (near, clause, isLater)
            }
            near = parts.filter { $0.range.lowerBound >= low && $0.range.upperBound <= range.lowerBound }
            if let first = near.first {
                var start = first.range.lowerBound
                while true {
                    while Self.between.contains(at(start - 1)) { start -= 1 }
                    guard Self.joiners.contains(at(start - 1)), let more = parts.first(where: { $0.range.upperBound == start - 1 }), !within(more.range, number) else { break }
                    near.insert(more, at: 0); start = more.range.lowerBound
                }
                return (near, clause, isLater)
            }
            // "An intro with handpan and no drums": the part is described before the "and".
            if ["and", "и", ","].contains(at(low - 1)) {
                var start = low - 1
                while start > 0, !isEnd(start - 1), !Self.hard.contains(words[start - 1]), !within((start - 1)..<start, number) { start -= 1 }
                let earlier = parts.filter { $0.range.lowerBound >= start && $0.range.upperBound < low }
                if let part = earlier.last, at(low - 1) != ",", words[part.range.upperBound..<(low - 1)].contains(where: { ["with", "only", "on", "с", "со", "только", "на"].contains($0) }) { return ([part], clause, isLater) }
                // "In the intro, no drums": nothing but the part before the comma.
                if earlier.count == 1, let part = earlier.first, part.range.upperBound == low - 1, words[start..<part.range.lowerBound].allSatisfy({ Self.between.contains($0) }) { return ([part], clause, isLater) }
            }
            // "Intro: handpan only, no drums."
            var start = range.lowerBound
            while start > 0, !(InstrumentRequest.isPunctuation(words[start - 1]) && words[start - 1] != ",") {
                start -= 1
                guard colons.contains(start) else { continue }
                var label = start - 1
                while label >= 0, start - label <= 4, PartWords.isBars(words[label]) || Int(words[label]) != nil { label -= 1 }
                if let part = parts.first(where: { $0.range.contains(label) }) { return ([part], clause, isLater) }
            }
            return ([], clause, isLater)
        }

        var whole: [Int] = []
        for (number, mention) in mentions.enumerated() {
            let (near, clause, isLater) = places(number)
            /// The word that ties the part to the drums: "until the chorus", «после вступления», "only in the verse".
            func tie(_ part: PartWords.Found) -> (word: String, only: Bool) {
                var before = part.range.lowerBound - 1
                while Self.between.contains(at(before)) || ["very", "самого", "самом"].contains(at(before)) { before -= 1 }
                let word = at(before)
                return (word, ["only", "just", "только", "лишь"].contains(word) || ["only", "только", "лишь"].contains(at(before - 1)))
            }
            let start = Self.startsAtOnce(words, clause)
            // "Don't start the drums late", «барабаны не должны вступать поздно».
            let lateWord = clause.first { index in Self.late.contains { words[index].hasPrefix($0) } }
            if let lateWord, clause.contains(where: { $0 < lateWord && Self.nots.contains(words[$0]) }) || (clause.lowerBound > 0 && Self.nots.contains(words[clause.lowerBound - 1])) {
                asked = true; fromStart = true
                continue
            }
            if mention.standing != .refused, Self.soundsRefused(words, mention.range, in: clause) { refusesSynthetic = true }
            switch mention.standing {
            case .loudness: asked = true
            case .kind: break
            case .refused:
                if let bar = Self.entranceBar(words, clause), bar > 1, ["until", "till", "til", "before", "до"].contains(where: { words[clause].contains($0) }) {
                    asked = true; silent.append(Rest(relation: .within, spot: .firstBars(bar - 1)))
                } else if near.isEmpty {
                    if start == .atOnce { asked = true; silent.append(Rest(relation: .within, spot: .opening)) } else { whole.append(number) }
                } else {
                    asked = true
                    for part in near {
                        let tie = tie(part)
                        if tie.only || ["except", "besides", "but", "кроме", "from"].contains(tie.word) && tie.word != "from" { only.append(part.spot) }
                        else if ["until", "till", "til", "before", "до"].contains(tie.word) { silent.append(Rest(relation: .before, spot: part.spot)) }
                        else if ["after", "после"].contains(tie.word) { silent.append(Rest(relation: .after, spot: part.spot)) }
                        else { silent.append(Rest(relation: .within, spot: part.spot)) }
                    }
                }
            case .wanted:
                // "Drums, but not in the intro", «барабаны везде, кроме вступления».
                if let excluded = Self.exceptions(words, after: mention.range.upperBound, parts: parts) {
                    asked = true
                    silent += excluded.map { Rest(relation: .within, spot: $0) }
                    continue
                }
                asked = true
                // "The drums drop out in the bridge", «в бридже барабаны замолкают».
                if !near.isEmpty, let leaves = clause.first(where: { index in
                    words[index].hasPrefix("drop") ? at(index + 1) == "out" : Self.leaving.contains { words[index].hasPrefix($0) }
                }) {
                    let stays = Self.nots.contains(at(leaves - 1)) || Self.nots.contains(at(leaves - 2))
                    for part in near {
                        let tie = tie(part)
                        if stays { plays.append(part.spot) }
                        else if ["after", "после"].contains(tie.word) { silent.append(Rest(relation: .after, spot: part.spot)) }
                        else if !["before", "until", "till", "til", "до", "перед"].contains(tie.word) { silent.append(Rest(relation: .within, spot: part.spot)) }
                    }
                    continue
                }
                switch start {
                case .atOnce?: fromStart = true
                case .notAtOnce?: silent.append(Rest(relation: .within, spot: .opening))
                case nil:
                    if let bar = Self.entranceBar(words, clause) {
                        if bar > 1 { silent.append(Rest(relation: .within, spot: .firstBars(bar - 1))) } else { fromStart = true }
                    } else if !near.isEmpty {
                        let enters = words[clause].contains { word in Self.entering.contains { word.hasPrefix($0) } }
                        for part in near {
                            let tie = tie(part)
                            if tie.only { only.append(part.spot) }
                            else if ["after", "после"].contains(tie.word) { silent.append(Rest(relation: .through, spot: part.spot)) }
                            else if ["until", "till", "til", "до"].contains(tie.word) { silent.append(Rest(relation: .from, spot: part.spot)) }
                            else if ["from", "с", "со", "starting"].contains(tie.word) || enters { silent.append(Rest(relation: .before, spot: part.spot)) }
                            else { plays.append(part.spot) }
                        }
                    } else if isLater || lateWord != nil { silent.append(Rest(relation: .within, spot: .opening)) }
                }
            }
        }

        // Refusals about no part: the whole song, unless the words bring another beat after all.
        let wanted = mentions.indices.filter { mentions[$0].standing == .wanted }
        for number in whole {
            let refusal = mentions[number], after = refusal.range.upperBound
            // "I have no drummer, give me a beat" asks for one.
            if !wanted.isEmpty, ["drummer", "percussionist", "барабанщик", "ударник", "перкуссионист"].contains(where: { words[refusal.range.lowerBound].hasPrefix($0) }) { asked = true; continue }
            // "No drums, then the beat drops", «без ударных, потом вся группа».
            let sentenceEnd = words.indices.first { $0 >= after && [".", ";", "!", "?"].contains(words[$0]) && !(at($0 + 1)).isEmpty && !Self.later.contains(at($0 + 1)) } ?? words.count
            let turn = words.indices.first { $0 >= after && $0 < sentenceEnd && Self.later.contains(words[$0]) }
            if let turn, wanted.contains(where: { mentions[$0].range.lowerBound > turn }) || words[turn..<sentenceEnd].contains(where: { Self.bands.contains($0) }) {
                asked = true; silent.append(Rest(relation: .within, spot: .opening)); continue
            }
            let answered = wanted.contains { other in
                let wish = mentions[other], follows = wish.range.lowerBound >= after
                let contrast = follows && words[after..<wish.range.lowerBound].contains { Self.contrast.contains($0) }
                if wish.isKit || wish.noun == .percussion { return refusal.noun != .percussion || refusal.isKit }
                if wish.noun == .drums { return refusal.noun == .percussion || refusal.isKit || contrast }
                return wish.noun == .beat && contrast
            }
            if refusal.isKit { if !answered, wanted.isEmpty, only.isEmpty, silent.isEmpty { continue } }   // "no congas" refuses an instrument, not the beat
            else if answered || !silent.isEmpty && !wanted.isEmpty { asked = true; if refusal.noun == .drums, answered { handsOnly = !wanted.contains { mentions[$0].noun == .drums && !mentions[$0].isKit } } }
            else if !plays.isEmpty { asked = true; only += plays; plays = [] }   // "No drums. A beat in the chorus": there alone
            else { refused = true }
        }
        var seen = Set<Rest>()
        silent = silent.filter { seen.insert($0).inserted }
        if asked, !placed, StyleBand.namesPureGroove(words) { fromStart = true }
        if refused { asked = false; byName = false; silent = []; only = []; plays = []; fromStart = false; handsOnly = false }
        else if asked, !byName { byName = mentions.contains { !$0.isKit && ($0.standing != .refused || placed) } }
    }

    /// Whether the words before (and right after) a mention leave it out.
    private static func standing(_ words: [String], _ range: Range<Int>) -> Standing {
        func at(_ index: Int) -> String { words.indices.contains(index) ? words[index] : "" }
        let start = range.lowerBound
        // «Барабаны не нужны», "drums: none", "drums off", «ударных нет».
        if InstrumentRequest.refusedAfter(words, at: range.upperBound - 1) { return .refused }
        let next = at(range.upperBound) == "," ? range.upperBound + 1 : range.upperBound
        let closes = { (index: Int) in at(index).isEmpty || InstrumentRequest.isPunctuation(at(index)) || InstrumentRequest.breaks.contains(at(index)) || hard.contains(at(index)) }
        lazy var asksBack = RefusedWords.asksBack(words, for: start)
        if ["none", "off", "никаких", "никакого"].contains(at(next)), closes(next + 1) { return .refused }
        if ["нет", "нету"].contains(at(next)), closes(next + 1), !asksBack { return .refused }
        if ["убери", "уберите", "убрать", "исключить", "исключи"].contains(at(next)), closes(next + 1) { return .refused }

        var back = start - 1, kinds: [String] = [], steps = 0, isListed = false
        lazy var refused = RefusedWords(words)
        while back >= 0 {
            let word = words[back]
            if RefusedWords.isMust(words, back) { return .wanted }
            let absent = ["нет", "нету", "zero", "ни", "neither", "nor"].contains(word)
            if RefusedWords.refuses(words, back) || absent || removals.contains(word) || (word == "out" && at(back - 1).hasPrefix("leav")) {
                // "Don't remove the drums", «не убирай барабаны» and «не только барабаны» leave nothing out.
                if removals.contains(word) || word == "out", InstrumentRequest.negations.contains(at(back - 1)) || InstrumentRequest.negations.contains(at(back - 2)) { return .wanted }
                if ["нет", "нету"].contains(word) || at(back + 1) == "было", asksBack { return .wanted }
                if back + 1 < start, InstrumentRequest.asksAfterAll.contains(at(back + 1)) || (["to", "the"].contains(at(back + 1)) && back + 2 < start && InstrumentRequest.asksAfterAll.contains(at(back + 2))) { return .wanted }
                // "No instruments except drums", «не надо убирать барабаны».
                if refused.spares(back) || (!kinds.isEmpty && (back + 1..<start).contains { RefusedWords.keeps(words, $0, after: word) }) { return .wanted }
                guard !kinds.isEmpty else { return .refused }
                if kinds.contains(where: { making.contains($0) }) { return closes(range.upperBound) ? .refused : .loudness }
                return kinds.contains(where: isCharacter) ? .loudness : .kind
            }
            if fillers.contains(word) { back -= 1; continue }
            if InstrumentRequest.isPunctuation(word) || (InstrumentRequest.breaks.contains(word) && !InstrumentRequest.alternatives.contains(word)) { break }
            if InstrumentRequest.alternatives.contains(word) { back -= 1; continue }
            if InstrumentRequest.names(words, at: back) || InstrumentRequest.isBassWord(word) {
                guard InstrumentRequest.alternatives.contains(at(back + 1)) else { break }
                isListed = true
            } else {
                // 84: "no synths or drums": another thing of the list, and the words that describe it, are no kind of drums.
                isListed = isListed || (InstrumentRequest.alternatives.contains(at(back + 1)) && refused.isItem(back))
                if !isListed { kinds.append(word) }
                steps += 1
                if steps > 3 { break }
            }
            back -= 1
        }
        // Lists: "no bass and drums", «без баса, барабанов и синтезаторов».
        return InstrumentRequest.negated(words, at: start) && kinds.isEmpty ? .refused : .wanted
    }

    /// A word for how drums sound or how loud they are, rather than for a style of beat.
    private static func isCharacter(_ word: String) -> Bool { InstrumentRequest.isKitQualifier(word) || loud.contains { word.hasPrefix($0) } }

    /// "Drums not programmed", «барабаны не должны звучать как миди», «не делай барабаны механическими».
    private static func soundsRefused(_ words: [String], _ range: Range<Int>, in clause: Range<Int>) -> Bool {
        var refuses = clause.contains { $0 < range.lowerBound && making.contains(words[$0]) && $0 > 0 && nots.contains(words[$0 - 1]) }
        for index in range.upperBound..<max(range.upperBound, clause.upperBound) {
            if nots.contains(words[index]) { refuses = true }
            else if refuses, InstrumentRequest.isKitQualifier(words[index]) { return true }
        }
        return false
    }

    private enum Start { case atOnce, notAtOnce }

    /// "From bar 1", "right away", «с первого такта», «сразу»; «не сразу» and "not from the start" say the opposite.
    private static func startsAtOnce(_ words: [String], _ clause: Range<Int>) -> Start? {
        func at(_ index: Int) -> String { clause.contains(index) ? words[index] : "" }
        for index in clause {
            var place: Int?
            switch words[index] {
            case "сразу", "immediately", "instantly", "straightaway": place = index
            case "away" where ["right", "straight"].contains(at(index - 1)): place = index - 1
            case "once" where at(index - 1) == "at": place = index - 1
            case "from", "с", "со":
                var next = index + 1
                while ["the", "very", "самого", "самых"].contains(at(next)) { next += 1 }
                if ["start", "beginning", "top", "outset", "get-go", "начала"].contains(at(next)) { place = index }
                if let number = PartWords.number(at(next)), number == 1, PartWords.isBars(at(next + 1)) || ["beat", "second", "note", "доли", "секунды", "секунд", "ноты"].contains(at(next + 1)) { place = index }
                if PartWords.isBars(at(next)), PartWords.number(at(next + 1)) == 1 { place = index }
            default: break
            }
            if let place { return ["не", "not"].contains(at(place - 1)) || (at(place - 1) == "right" && at(place - 2) == "not") ? .notAtOnce : .atOnce }
        }
        return nil
    }

    /// The bar a beat comes in at: "from bar 9", "at the 9th bar", «с девятого такта», "after 8 bars", «через 8 тактов», «до 9 такта».
    private static func entranceBar(_ words: [String], _ clause: Range<Int>) -> Int? {
        func at(_ index: Int) -> String { clause.contains(index) ? words[index] : "" }
        for index in clause where ["from", "at", "on", "in", "until", "till", "til", "before", "starting", "с", "со", "на", "до", "after", "через", "после", "спустя"].contains(words[index]) {
            var next = index + 1
            while ["the", "from", "at", "bar", "first", "первых"].contains(at(next)) && !(at(next) == "first" && PartWords.isBars(at(next + 1))) { next += 1 }
            let named = at(next - 1) == "bar"
            guard let number = PartWords.number(at(next)), number > 0, named || PartWords.isBars(at(next + 1)) else { continue }
            if ["after", "через", "после", "спустя"].contains(words[index]) { return named ? number + 1 : number + 1 }
            // "In 8 bars", «на 8 тактов» say how long, not where.
            if !named, words[index] == "in" || words[index] == "на" || words[index] == "on", Int(at(next)) != nil { continue }
            return number
        }
        return nil
    }

    /// "Drums everywhere but the intro", «барабаны, но не во вступлении», "drums except in the bridge": the parts left out.
    private static func exceptions(_ words: [String], after end: Int, parts: [PartWords.Found]) -> [PartSpot]? {
        func at(_ index: Int) -> String { words.indices.contains(index) ? words[index] : "" }
        var index = end
        while index < min(words.count, end + 5) {
            let word = words[index]
            if [".", ";", "!", "?"].contains(word) { return nil }
            let refuses = ["except", "кроме", "besides"].contains(word) || (["not", "не"].contains(word) && !["нужн", "надо", "need", "want"].contains { at(index + 1).hasPrefix($0) })
                || (word == "but" && at(index - 1) == "everywhere")
            guard refuses else { index += 1; continue }
            var next = index + 1
            while between.contains(at(next)) || ["for", "только"].contains(at(next)) { next += 1 }
            guard let first = parts.first(where: { $0.range.lowerBound == next }) else { return nil }
            var found = [first.spot], place = first.range.upperBound
            while joiners.contains(at(place)) {
                var next = place + 1
                while between.contains(at(next)) { next += 1 }
                guard let more = parts.first(where: { $0.range.lowerBound == next }) else { break }
                found.append(more.spot); place = more.range.upperBound
            }
            return found
        }
        return nil
    }
}

// MARK: - 84 · The wish in a song

extension DrumWish {
    private static let known = ReadOnce<String, DrumWish>()
    /// What a text says about the drums; one song asks for the same words in many places.
    static func of(_ text: String) -> DrumWish { known(text) { DrumWish(text) } }

    private static func plays(_ part: BackingPlan.Part) -> Bool { part.rhythm != "none" && !part.rhythm.isEmpty }
    static func form(_ parts: [BackingPlan.Part]) -> PartSpot.Form { parts.map { (name: $0.name, bars: $0.bars) } }

    /// An answer's parts with the beat where the words put it: none in the parts they leave without one, and one in the parts that must
    /// have it (the neighbour's; `spare` where the answer has none). `opening`: a new form, whose first bars take the length the words
    /// give them ("the drums come in at bar 9").
    func placing(_ parts: [BackingPlan.Part], opening: Bool, spare: () -> String?) -> [BackingPlan.Part] {
        guard placed, parts.count > 1 else { return parts }
        var parts = parts
        // "No drums in the intro" over a form that begins with a verse: a short intro comes first, and the verse keeps its beat.
        if opening, silent.contains(where: { if case .part("i", _) = $0.spot { $0.relation == .within } else { false } }),
           !parts.contains(where: { StyleForms.letter($0.name) == "i" }), parts.count < ClaudeBacking.maxParts, var intro = parts.first {
            intro.name = "Intro"; intro.bars = 4; intro.rhythm = "none"; intro.energy = SectionEnergy.calm.rawValue
            parts.insert(intro, at: 0)
        }
        if opening, let bars = openingBars { parts = Self.opened(parts, bars: bars) }
        let form = Self.form(parts), silent = silentParts(form), playing = playingParts(form), before = parts.map(\.rhythm)
        for index in silent { parts[index].rhythm = "none" }
        let sounds = parts.filter(Self.plays)
        // The words leave out the only parts that had a beat: the others get it.
        let wanted = sounds.isEmpty ? Set(parts.indices).subtracting(silent) : playing
        for index in wanted.sorted() where !Self.plays(parts[index]) {
            let near = parts[index...].first(where: Self.plays) ?? parts[..<index].last(where: Self.plays)
            if let rhythm = near?.rhythm ?? silent.sorted().map({ before[$0] }).first(where: { $0 != "none" && !$0.isEmpty }) ?? spare() { parts[index].rhythm = rhythm }
        }
        return parts
    }

    /// The parts before bar `bars` + 1 fill exactly those bars, so the beat enters where the words say.
    private static func opened(_ parts: [BackingPlan.Part], bars: Int) -> [BackingPlan.Part] {
        var parts = parts, total = 0
        guard bars > 0 else { return parts }
        let count = parts.dropLast().prefix { total += $0.bars; return total <= bars }.count
        guard count > 0 else { parts[0].bars = bars; return parts }
        let left = bars - parts.prefix(count).reduce(0) { $0 + $1.bars }
        parts[count - 1].bars = min(16, parts[count - 1].bars + left)
        return parts
    }

    /// Nothing of the drums sounds in the parts without them: no fill at their end and no crash on their first beat.
    static func hush(_ parts: Set<Int>, in project: inout Project) {
        for index in project.sections.indices {
            guard var transition = project.sections[index].transition else { continue }
            if parts.contains(index) { transition.fill = nil }
            if parts.contains(index + 1) { transition.crash = nil }
            if transition != project.sections[index].transition { project.sections[index].transition = transition.isEmpty ? SectionTransition(beats: 1, pickup: true) : transition }
        }
    }

    /// The pads the words refuse are muted on the drum track (the mixer's own switches, so a tap brings them back).
    func mutePads(in project: inout Project) {
        guard !mutedPads.isEmpty, let drums = project.tracks.firstIndex(where: { $0.role == .drums }), project.tracks[drums].locked != true else { return }
        project.tracks[drums].mutedPads = mutedPads.union(project.tracks[drums].mutedPads ?? []).sorted()
    }

    /// A song another builder made (the Track Builder's forms): the same words, the same silent parts and pads.
    static func settle(_ project: inout Project, words: String) {
        let wish = of(words)
        guard !wish.refused, project.tracks.count > 1, project.tracks[1].role == .drums else { return }
        wish.mutePads(in: &project)
        let silent = wish.silentParts(project.sections.map { ($0.name, $0.length / barTicks) })
        guard !silent.isEmpty else { return }
        for index in silent { _ = BackingEditor.removeDrums(sectionID: project.sections[index].id, in: &project) }
        hush(silent, in: &project)
        project.removeUnusedPatterns()
    }

    // MARK: Said to Claude

    /// The lines of the request about the drums ("rhythm none" is how an answer leaves them out).
    var lines: [String] {
        if refused { return [refusesSection ? "No drums and no bass: rhythm none in every part." : "No drums: rhythm none in every part."] }
        var lines: [String] = []
        if !only.isEmpty { lines.append("The drums play only in \(Self.list(only)): rhythm none in every other part.") }
        if !silent.isEmpty {
            let places = silent.map { rest in
                switch rest.relation {
                case .within: "in \(Self.name(rest.spot))"
                case .before: "before \(Self.name(rest.spot))"
                case .through: "until \(Self.name(rest.spot)) is over"
                case .after: "after \(Self.name(rest.spot))"
                case .from: "from \(Self.name(rest.spot)) on"
                }
            }
            lines.append("No drums \(places.joined(separator: ", ")): rhythm none there; the other parts have a beat.")
        }
        if fromStart { lines.append("The beat starts in bar 1: the first part has a rhythm too.") }
        if !plays.isEmpty { lines.append("The beat plays in \(Self.list(plays)).") }
        if handsOnly { lines.append("No drum kit: percussion played by hands (a percussion or hand-drum id for the drums).") }
        return lines
    }
    private static func list(_ spots: [PartSpot]) -> String { spots.map(name).joined(separator: ", ") }
    private static func name(_ spot: PartSpot) -> String {
        switch spot {
        case .part(let letter, let number):
            let name = ["i": "intro", "v": "verse", "p": "pre-chorus", "c": "chorus", "s": "solo", "k": "break", "b": "bridge", "o": "outro"][letter] ?? "part"
            guard let number else { return "the " + name }
            return number < 0 ? "the last \(name)" : "\(name) \(number)"
        case .opening: return "the opening"
        case .middle: return "the middle part"
        case .ending: return "the ending"
        case .firstBars(let bars): return "the first \(bars) bars"
        }
    }
}
