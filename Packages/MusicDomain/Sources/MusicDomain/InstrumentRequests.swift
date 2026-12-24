import Foundation

// MARK: - 61 · Instruments a request names

/// The instruments a free request names ("handpan and bansuri flute", «хэндпан и флейта бансури»),
/// read with the typed edits' RU/EN instrument words (`InstrumentWords`) over whole words: which
/// catalog instruments it asks for, the track each one takes in a new song, whether the request
/// wants a beat at all, and an honest note for an instrument the library plays with a stand-in
/// (no bansuri: the concert flute plays it). Shared by the offline composer, the track builder,
/// song forms, typed edits and Whole Song.
public enum InstrumentRequest {
    /// An instrument the library lacks and the catalog instrument that plays it instead.
    struct StandIn {
        /// Consecutive word stems that name it (each starts a whole word: «бамбуковая флейта»).
        var names: [[String]]
        var id: String
        /// The note's key in `WholeSong.strings` (English).
        var note: String
    }

    static let standIns: [StandIn] = [
        StandIn(names: [["бансури"], ["bansuri"], ["bamboo", "flute"], ["бамбуков", "флейт"]], id: "concert-flute",
                note: "No bansuri in the library — the concert flute plays"),
    ]

    /// Words before an instrument that leave it out ("no drums", «без барабанов», "without flute").
    static let negations: Set<String> = ["no", "without", "not", "except", "без", "не", "кроме",
                                         "avoid", "don't", "dont", "никаких", "никакого", "никакой", "никакие", "никакую", "ни", "neither", "nor"]   // 84
    /// Words that end what a negation covers ("no drums and a flute": the flute is wanted).
    static let breaks: Set<String> = [",", ".", ";", "!", "?", "and", "but", "plus", "with", "и", "а", "но", "плюс", "с", "со"]

    /// Words that ask for a beat: drums, percussion, a groove or a rhythm ("drum" is checked after
    /// instrument names, so a "hang drum" is no drum kit).
    static let beatStems = ["drum", "барабан", "ударн", "ударк", "percuss", "перкусс", "rhythm", "ритм", "groove", "грув", "snare", "kick",
                            "бочк", "трениров", "workout", "драм-маш", "драммаш", "установк", "breakbeat", "брейкбит", "backbeat", "tambourin", "тамбурин"]   // 84: the last seven
    static let beatWords: Set<String> = ["beat", "beats", "бит", "бита", "биту", "битом", "бите", "биты", "битов", "hat", "hats", "hihat",
                                         "hi-hat", "хэт", "хэты", "хэтов", "808", "909", "kit",
                                         "808s", "909s", "hihats", "hi-hats", "хай-хэт", "хай-хэты", "хай-хэта", "хай-хэтов", "хайхэт", "хайхэта", "хайхэтов", "бубен", "бубна", "бубном", "бубны"]   // 84

    /// The request's whole words (lower case, ё as е) with its punctuation as words of their own.
    static func words(_ text: String) -> [String] {
        // 65: a colon ends a phrase ("no drums: handpan and bansuri"). 84: "lap steel guitar" is one name (`MissingSounds`).
        // 84: every refusal in the one wording all readers know (`PlainRequest`).
        MissingSounds.shortened(SongEditParser.tokens(PlainRequest.text(text).replacingOccurrences(of: ":", with: ",")).map(\.text))
    }

    static func isPunctuation(_ word: String) -> Bool { word.count == 1 && ",.;!?".contains(word) }

    /// 65 · A word that names the drums or a beat.
    static func isBeatWord(_ word: String) -> Bool { beatWords.contains(word) || beatStems.contains { word.hasPrefix($0) } }

    /// Whether a negation stands before the word at `index`, within three words and before a break.
    /// 65: a negation covers the first instrument or beat it names, no further: «без ударных: живой
    /// хэндпан» leaves out the drums, not the handpan (before 65 a colon was no word, so «без» stood three words
    /// before the handpan and the hang fell back to the default keys). "Or" carries it on: "no
    /// drums or bass" leaves out both.
    /// 84: «не только гитара», "don't forget the bass" and "not too many drums" leave nothing out; a refusal may stand after the
    /// word («контрабас не нужен») and goes on along a list («без баса, барабанов и синтезаторов», "no bass and drums").
    static func negated(_ words: [String], at index: Int) -> Bool {
        if refusedAfter(words, at: index) || refusedInList(words, at: index) { return true }
        var back = index - 1
        while back >= 0, index - back <= 3 {
            let word = words[back]
            if negations.contains(word) { return !(back + 1 < index && asksAfterAll.contains(words[back + 1])) && !(back + 2 < index && ["to", "the"].contains(words[back + 1]) && asksAfterAll.contains(words[back + 2])) }
            if breaks.contains(word) { return false }
            if names(words, at: back), !alternatives.contains(words[back + 1]) { return false }
            back -= 1
        }
        return false
    }

    /// 84 · Words after a negation that ask for the sound all the same: «не только», "don't lose", «не хватает», "not too".
    static let asksAfterAll: Set<String> = [
        "only", "just", "merely", "simply", "too", "very", "so", "much", "many", "enough", "always", "forget", "lose", "remove", "drop", "mute", "skip", "touch", "change", "replace",
        "только", "лишь", "просто", "слишком", "очень", "сильно", "особо", "совсем", "всегда", "столько", "хватает", "достаточно", "забудь", "забудьте", "забывай", "забывайте",
        "теряй", "теряйте", "убирай", "убирайте", "убирать", "выключай", "выключайте", "трогай", "трогайте", "меняй", "меняйте", "заменяй", "заменяйте",
    ]
    private static let needs: Set<String> = ["надо", "нужно", "нужен", "нужна", "нужны", "нада", "хочу", "хотим", "хочется", "требуется", "требуются",
                                             "needed", "wanted", "necessary", "required"]

    /// 84 · A refusal right after the word: «контрабас не нужен», «синтов не надо», "strings are not needed". «Бас не надо менять» refuses nothing.
    static func refusedAfter(_ words: [String], at index: Int) -> Bool {
        var next = index + 1
        while next < words.count, next - index <= 3 {
            let word = words[next]
            if isPunctuation(word) || breaks.contains(word) { return false }
            if word == "не" || word == "not" || word == "aren't" || word == "isn't" {
                guard next + 1 < words.count, needs.contains(words[next + 1]) else { return false }
                let after = next + 2 < words.count ? words[next + 2] : ""
                return !["ть", "ти", "ться", "чь"].contains { after.hasSuffix($0) } && after != "to"
            }
            next += 1
        }
        return false
    }

    /// 84 · A refusal that goes on along a list. In Russian the next item keeps the case of «без» («без баса, барабанов и синтезаторов»; «без
    /// ударных и хэндпан» wants the handpan); in English only a bare layer after "and" ("no bass and drums", not "no drums and a flute") and
    /// whatever an "or" joins ("no synth, bass or drums").
    private static func refusedInList(_ words: [String], at index: Int) -> Bool {
        guard index >= 3 else { return false }
        let join = words[index - 1], before = index - 2
        func isLayer(_ at: Int) -> Bool {
            names(words, at: at) || isBassWord(words[at]) || isSynthWord(words[at]) || BackgroundWish.isPad(words, at: at) || keysWords.contains(words[at])
                || MusicStyleProfile.isWinds(words[at]) || layers.contains { words[at].hasPrefix($0) } || (join != "and" && lines.contains { words[at].hasPrefix($0) })
        }
        if ["or", "nor"].contains(join) || (join == "," && index + 1 < words.count && ["or", "nor"].contains(words[index + 1])) {
            guard isLayer(index) else { return false }
        } else if ["и", "или", "ни", ","].contains(join) {
            guard isGenitive(words[index], joined: join != ",") else { return false }
        } else if join == "and" {
            let word = words[index], next = index + 1 < words.count ? words[index + 1] : ""
            // "No strings and sax" leaves out both; "no drums and flute" wants the flute.
            guard isBassWord(word) || isBeatWord(word) || isSynthWord(word) || BackgroundWish.isPad(words, at: index) || (names(words, at: index) && !isBeatWord(words[before])), !onlyAfter.contains(next),
                  next.isEmpty || isPunctuation(next) || breaks.contains(next) else { return false }
        } else { return false }
        return isLayer(before) && negated(words, at: before)
    }

    /// Other layers a refusal may begin its list with: «без вокала и саксофона», "no effects or pads".
    private static let layers = ["vocal", "voice", "singing", "вокал", "голос", "пени", "effect", "эффект", "chord", "аккорд", "arpeggi", "арпедж", "noise", "шум", "sample", "сэмпл", "семпл"]
    /// The same, but not before a bare "and": "no solo and bass guitar" wants the bass; «без соло, баса и барабанов» leaves out all three.
    private static let lines = ["solo", "соло", "melod", "мелод", "lead", "лид"]

    /// The word stands in the case «без» asks for. After a comma only the forms no wanted instrument has («барабанов», «баса»); after «и» also
    /// «гитары», «пианино».
    static func isGenitive(_ word: String, joined: Bool) -> Bool {
        if ["ов", "ев", "ей", "ых", "их"].contains(where: { word.hasSuffix($0) }) || genitives.contains(word) { return true }
        return joined && (word.hasSuffix("ы") || word.hasSuffix("и") || ["пианино", "фортепиано", "банджо", "укулеле", "пикколо"].contains(word))
    }
    private static let genitives: Set<String> = [
        "баса", "контрабаса", "рояля", "органа", "синтезатора", "синта", "пэда", "пада", "фона", "бита", "грува", "ритма", "барабана", "саксофона", "сакса", "тромбона",
        "кларнета", "фагота", "аккордеона", "баяна", "хэндпана", "хендпана", "ханга", "кахона", "вибрафона", "ксилофона", "оркестра", "клавесина", "дисторшна", "овердрайва", "ситара",
        "гитар", "скрипок", "флейт", "труб", "арф", "клавиш", "тарелок", "бочек", "валторн", "маримб", "калимб",
    ]

    /// 77 · Words that name a kind of drum sound the musician does not want ("no GM drums", "no MIDI drums", "no toy drums",
    /// «без игрушечных барабанов»). A negation that reaches the drums through one of them refuses that sound, not the beat.
    static let kitQualifiers: Set<String> = [
        "gm", "midi", "synth", "synthetic", "synthesized", "synthesised", "electronic", "plastic", "toy", "fake", "cheap", "robotic",
        "mechanical", "programmed", "chiptune", "sega", "nintendo", "arcade", "videogame", "stiff", "quantized", "quantised", "bit", "8",
        "artificial", "sampled", "canned", "looped", "console", "metronomic", "8-bit", "16-bit", "edm", "миди",   // 84: from "artificial" on
    ]
    /// 84: the same in Russian, in any case, gender and number («без электронного бита», «без пластиковых барабанов»).
    private static let kitQualifierStems = [
        "синтетическ", "синтезаторн", "синтезированн", "игрушечн", "приставочн", "электронн", "механическ", "пластиков", "пластмассов", "фальшив", "дешев", "искусственн",
        "программн", "запрограммир", "роботизир", "роботическ", "сэмплир", "семплир", "консольн", "машинн", "метрономн", "миди-",
    ]
    static func isKitQualifier(_ word: String) -> Bool { kitQualifiers.contains(word) || kitQualifierStems.contains { word.hasPrefix($0) } }

    /// 77 · The beat word at `index` follows such a qualifier (up to two words back, no break between).
    static func qualifiedBeat(_ words: [String], at index: Int) -> Bool {
        var back = index - 1
        while back >= 0, index - back <= 2 {
            let word = words[back]
            if isKitQualifier(word) { return true }
            if isPunctuation(word) || negations.contains(word) || breaks.contains(word) { return false }
            back -= 1
        }
        return false
    }

    /// 77 · "No GM drums", "no synth drums", «без игрушечных барабанов»: the beat stays, played by a live drummer on a real kit,
    /// not by a programmed pattern or a drum-machine sound.
    /// 84: "no drum machine", «не делай барабаны механическими» and "drums, not programmed" say the same.
    public static func refusesSyntheticDrums(_ text: String) -> Bool {
        let wish = DrumWish.of(text)
        if wish.refusesMachine || wish.refusesSynthetic { return !wish.refused }
        let list = words(text)
        return list.indices.contains { index in
            let word = list[index]
            // «миди-барабанов»: the hyphen may join the qualifier and the beat word into one token.
            let parts = word.split(separator: "-").map(String.init)
            if parts.count >= 2, isKitQualifier(parts[0]), let last = parts.last, isBeatWord(last) { return negated(list, at: index) }
            guard beatWords.contains(word) || beatStems.contains(where: { word.hasPrefix($0) }), qualifiedBeat(list, at: index) else { return false }
            // 84: "no synth or electronic drums": the negation stands before the first of the kinds.
            var first = index
            while first > 0, alternatives.contains(list[first - 1]) || isKitQualifier(list[first - 1]) { first -= 1 }
            return negated(list, at: index) || negated(list, at: first)
        }
    }

    /// 65 · Words that carry a negation on to the next instrument ("no drums or bass").
    static let alternatives: Set<String> = ["or", "nor", "или", "ни"]

    /// 65 · The word at `index` names a beat ("drums", «ударных») or an instrument ("flute").
    static func names(_ words: [String], at index: Int) -> Bool {
        isBeatWord(words[index]) || distortedGuitar(words, at: index) != nil || match(words, at: index) != nil
    }

    /// 84 · Kinds of bass the edits' words do not tell apart ("bass" alone is the song's bass line): «без электрического баса» leaves the double bass.
    private static let bassKinds: [(first: String, id: String)] = [
        ("electric", "bass-finger"), ("электрич", "bass-finger"), ("fingered", "bass-finger"), ("acoustic", "upright-pizz"), ("акустич", "upright-pizz"),
    ]

    /// 84 · "Bowed double bass", «смычковый акустический бас», "an arco upright", «контрабас смычком»: the double bass under the bow, whatever kind
    /// stands between; "a bowed electric guitar" is that guitar. Only the next word was read, so a string section came in and took the chords.
    private static func bowed(_ words: [String], at index: Int) -> (entry: InstrumentEntry, length: Int)? {
        func word(_ at: Int) -> String { words.indices.contains(at) ? words[at] : "" }
        let length = ["контрабас", "contrabass"].contains { word(index).hasPrefix($0) } ? 1 : ["double", "upright"].contains(word(index)) && isBassWord(word(index + 1)) ? 2 : 0
        if length > 0 {
            // "With a bow", "played with a bow", «играющий смычком»; "a double bass, a bowed violin" are two instruments.
            var bow = index + length
            while bow < index + length + 4, ["with", "со", ",", "a", "played", "playing", "сыгранный"].contains(word(bow)) || word(bow).hasPrefix("игра") { bow += 1 }
            guard ["bow", "bowed", "arco", "арко", "смычком"].contains(word(bow)), !(word(bow) == "bowed" && match(words, at: bow + 1) != nil) else { return nil }
            return InstrumentCatalog.entry("upright-arco").map { ($0, bow + 1 - index) }
        }
        guard ["bowed", "arco", "смычков", "арко"].contains(where: { words[index].hasPrefix($0) }) else { return nil }
        let after = words[(index + 1)...].prefix(4).prefix { !isPunctuation($0) }
        guard let next = after.first else { return nil }
        if let titled = InstrumentCatalog.current.titled(InstrumentCatalog.normalize(words[index] + " " + next)) { return (titled.entry, 2) }
        let name = after.drop { word in ["double", "string", "upright", "acoustic", "electric", "акустич", "электрич"].contains { word.hasPrefix($0) } }
        if let word = name.first, isBassWord(word) || word.hasPrefix("контрабас") || word == "contrabass", name.dropFirst().first?.hasPrefix("guitar") != true {
            return InstrumentCatalog.entry("upright-arco").map { ($0, name.startIndex + 1 - index) }
        }
        // «Смычковое напряжение» are strings (`MissingSounds`).
        return match(words, at: index + 1).map { ($0.entry.id == "upright-pizz" ? InstrumentCatalog.entry("upright-arco") ?? $0.entry : $0.entry, $0.length + 1) }
    }

    /// 84 · A distorted guitar however it is said: "high gain guitars", «гитары с хай-гейном», "guitar with heavy distortion", "overdriven guitars",
    /// «искажённая электрогитара». How many words name it: nil for any other word, 0 for the distortion of a bass or of the drums.
    private static func distortedGuitar(_ words: [String], at index: Int) -> Int? {
        func starts(_ at: Int, _ stems: [String]) -> Bool { at < words.count && stems.contains { words[at].hasPrefix($0) } }
        func guitar(_ at: Int) -> Int? {
            if starts(at, ["guitar", "гитар", "электрогитар"]) { return 1 }
            return starts(at, ["electric", "электрическ", "rhythm", "lead", "ритм", "соло"]) && starts(at + 1, ["guitar", "гитар"]) ? 2 : nil
        }
        func drive(_ at: Int) -> Int? {
            // 84: «перегрузка на работе» is no guitar.
            if starts(at, ["перегрузк"]), !words.contains(where: { word in ["гитар", "электрогитар", "рок", "метал"].contains { word.hasPrefix($0) } }) { return nil }
            if starts(at, ["distortion", "overdrive", "high-gain", "hi-gain", "highgain", "дисторш", "овердрайв", "перегруз", "хай-гейн", "хайгейн"]) { return 1 }
            return starts(at, ["high", "hi", "хай"]) && words[at].count <= 4 && starts(at + 1, ["gain", "гейн"]) ? 2 : nil
        }
        if let length = drive(index) {
            // "high gain bass", "distortion on the drums", «перегруз на басу»: no guitar, and no instrument at all.
            var after = index + length
            while after < words.count, ["on", "in", "of", "for", "the", "на", "в", "у", "для"].contains(words[after]) { after += 1 }
            if after < words.count, isBassWord(words[after]) || isBeatWord(words[after]) { return 0 }
            return length + (guitar(index + length) ?? 0)
        }
        if starts(index, ["distorted", "overdriven", "crunchy", "crunch", "fuzz", "перегруженн", "искажен", "дисторшированн", "фузз"]) { return guitar(index + 1).map { $0 + 1 } }
        // 84: whole words ("without distortion" read as "with distortion").
        guard let length = guitar(index), index + length < words.count, ["with", "с", "со", "через", "through"].contains(words[index + length]) else { return nil }
        for skipped in 1...3 {
            let at = index + length + skipped
            if let more = drive(at) { return length + skipped + more }
            if at >= words.count || isPunctuation(words[at]) || breaks.contains(words[at]) || negations.contains(words[at]) { return nil }
        }
        return nil
    }

    /// 84 · "Nylon string guitar", "a 12-string guitar", «гитара с нейлоновыми струнами», "six string bass": the strings are the guitar's own. They
    /// read as an orchestra's, which then took the place of the next instrument named.
    private static func strung(_ words: [String], at index: Int) -> (entry: InstrumentEntry, length: Int)? {
        func word(_ at: Int) -> String { words.indices.contains(at) ? words[at] : "" }
        func starts(_ at: Int, _ stems: [String]) -> Bool { stems.contains { word(at).hasPrefix($0) } }
        func isString(_ at: Int) -> Bool { ["string", "strings", "stringed"].contains(word(at)) || word(at).hasPrefix("струн") }
        func material(_ at: Int) -> String? { starts(at, ["nylon", "gut", "нейлон", "жильн"]) ? "nylon-guitar-v2" : starts(at, ["steel", "metal", "стальн", "металлич"]) ? "steel-guitar" : nil }
        // The guitar with its own kind before it ("acoustic guitar", «классическая гитара»).
        func guitar(_ at: Int) -> (id: String, length: Int)? {
            if starts(at, ["guitar", "гитар"]) { return ("steel-guitar", 1) }
            guard starts(at + 1, ["guitar", "гитар"]) else { return nil }
            if starts(at, ["acoustic", "акустич", "folk", "фолк"]) { return ("steel-guitar", 2) }
            if starts(at, ["classical", "классич", "spanish", "испанск"]) { return ("nylon-guitar-v2", 2) }
            return starts(at, ["electric", "электрич"]) ? ("electric-clean", 2) : nil
        }
        func entry(_ id: String, _ length: Int) -> (entry: InstrumentEntry, length: Int)? { InstrumentCatalog.entry(id).map { ($0, length) } }
        let joined = ["-string", "-strings", "-stringed"].contains { word(index).hasSuffix($0) }
        let counted = word(index).first?.isNumber == true || ["five", "six", "seven", "eight", "ten", "twelve", "пяти", "шести", "семи", "двенадцати"].contains { word(index).hasPrefix($0) }
        if joined || material(index) != nil || counted {
            let kind = material(index), own = joined || word(index).contains("струнн"), at = index + (own ? 1 : isString(index + 1) ? 2 : 1)
            if kind != nil || own || at == index + 2 {
                if let guitar = guitar(at) { return entry(kind == "nylon-guitar-v2" ? "nylon-guitar-v2" : guitar.id, at + guitar.length - index) }
                if counted, isBassWord(word(at)) { return entry("bass-fivestring", at + 1 - index) }
                if kind == "nylon-guitar-v2", own || at == index + 2 { return entry("nylon-guitar-v2", at - index) }
            }
        }
        // "Guitar with nylon strings".
        if let guitar = guitar(index), ["with", "on", "с", "со", "на"].contains(word(index + guitar.length)), let kind = material(index + guitar.length + 1), isString(index + guitar.length + 2) {
            return entry(kind == "steel-guitar" ? guitar.id : kind, guitar.length + 3)
        }
        return nil
    }

    /// The instrument named at `index` and how many words name it.
    static func match(_ words: [String], at index: Int) -> (entry: InstrumentEntry, length: Int)? {
        let word = words[index]
        let next = index + 1 < words.count && !isPunctuation(words[index + 1]) ? words[index + 1] : ""
        if isIdiom(word, next: next) { return nil }
        if let strung = strung(words, at: index) { return strung }
        if let bowed = bowed(words, at: index) { return bowed }
        if isBassWord(next), let kind = bassKinds.first(where: { word.hasPrefix($0.first) }), let entry = InstrumentCatalog.entry(kind.id) { return (entry, 2) }
        if word.hasPrefix("электробас"), let entry = InstrumentCatalog.entry("bass-finger") { return (entry, 1) }
        if let length = distortedGuitar(words, at: index) { return length == 0 ? nil : InstrumentCatalog.entry("electric-overdrive").map { ($0, length) } }
        if let named = InstrumentWords.match(word, next: next) { return named }
        // 84: «рок-гитара», "lead-guitar", «электро-гитара» and "hand-pan" are two words in one.
        let parts = word.split(separator: "-").map(String.init), whole = parts.joined()
        guard parts.count > 1, let last = parts.last else { return nil }
        if ["handpan", "электрогитар"].contains(where: { whole.hasPrefix($0) }) { return InstrumentWords.match(whole, next: "") }
        if ["guitar", "guitars"].contains(last) || last.hasPrefix("гитар") { return InstrumentCatalog.entry(isBassWord(parts[parts.count - 2]) ? "bass-finger" : "steel-guitar").map { ($0, 1) } }
        // Any other instrument: the two words, then the last alone («альт-саксофон», "soprano-sax"); in "piano-led" and "sax-heavy" the first.
        guard parts.count == 2, parts[0].count > 1 || parts[0] == "e" else { return nil }
        if parts[0] == "e", last == "piano" { return InstrumentCatalog.entry("rhodes").map { ($0, 1) } }
        if let pair = match(parts, at: 0), pair.length == 2 { return (pair.entry, 1) }
        if ["led", "driven", "based", "heavy", "like", "only", "лид", "соло"].contains(last) { return match([parts[0]], at: 0).map { ($0.entry, 1) } }
        return negations.contains(parts[0]) ? nil : match([last], at: 0).map { ($0.entry, 1) }
    }

    /// 84 · Everyday words that begin like an instrument: "hang out with friends", "organ donor", "fiddle with", «орган власти», «трубочист».
    private static let idioms: [String: Set<String>] = [
        "hang": ["out", "on", "around", "up"], "hanging": ["out", "on", "around"], "organ": ["donor", "donors", "transplant"], "horn": ["of"], "brass": ["monkey", "tacks", "knuckles"],
        "fiddle": ["with"], "орган": ["власти", "управления", "зрения"], "органы": ["власти", "управления", "чувств"],
    ]
    private static let lookalikes = ["pizza", "harping", "harpoon", "трубоч", "трубк", "трубопр", "саксон", "organiz", "organis", "organic", "организ", "органич"]
    /// «Альт метал», «альт рок» are the alternative kind, no viola.
    private static func isIdiom(_ word: String, next: String) -> Bool {
        idioms[word]?.contains(next) == true || lookalikes.contains { word.hasPrefix($0) } || word == "альт" && ["рок", "метал"].contains { next.hasPrefix($0) }
    }

    /// One instrument read from the words, where it starts and whether a negation leaves it out.
    struct Reading {
        var entry: InstrumentEntry
        var index: Int
        var length: Int
        var negated: Bool
        /// 84: the musician plays it over the song, so the song leaves it out too (`OwnInstrument`).
        var own = false
        /// 84: named as "keys" only.
        func isKeys(in text: String) -> Bool { let list = InstrumentRequest.words(text); return list.indices.contains(index) && InstrumentRequest.isKeys(list, at: index) }
    }

    /// Every instrument the words name, in order (a negated one too, marked).
    static func readings(_ words: [String]) -> [Reading] {
        var found: [Reading] = []
        var index = 0
        while index < words.count {
            guard !isPunctuation(words[index]), let match = match(words, at: index) else { index += 1; continue }
            found.append(Reading(entry: match.entry, index: index, length: match.length, negated: negated(words, at: index)))
            index += match.length
        }
        found += wantedKeys(words, beside: found)
        for index in found.indices.dropFirst() where found[index].entry.id == "upright-pizz" && found[index].length == 1 && words[found[index].index].hasPrefix("upright") && isPiano(found[index - 1].entry) {
            // 84: "no grand piano, an upright": the piano.
            if let piano = InstrumentCatalog.entry("upright-piano") { found[index].entry = piano }
        }
        return OwnInstrument.marked(HandDrums.settled(settledTechniques(found, in: words), in: words), in: words)
    }

    /// 84 · "Funk with keys and guitar", «метал с клавишами»: keys asked for by that name alone. They read as a piano, and any keyboard is it (`kin`);
    /// a style plays its own (`StyleBand.resolvingBareGuitar`). "Synth keys", "toy keys" and "in all keys" are something else.
    private static func wantedKeys(_ words: [String], beside found: [Reading]) -> [Reading] {
        guard !found.contains(where: { !$0.negated && $0.entry.family == .keys && !["harmonica", "accordion"].contains($0.entry.id) }),
              let index = words.indices.first(where: { isKeys(words, at: $0) && !negated(words, at: $0) }), !found.contains(where: { $0.index <= index && index < $0.index + $0.length }),
              let entry = InstrumentCatalog.entry(index > 0 && (words[index - 1] == "electric" || words[index - 1].hasPrefix("электрическ")) ? "rhodes" : "piano-v2") else { return [] }
        return [Reading(entry: entry, index: index, length: 1, negated: false)]
    }
    /// "Keys" for any keyboard: no "synth keys", no "minor keys".
    static func isKeys(_ words: [String], at index: Int) -> Bool {
        guard keysWords.contains(words[index]) || words[index] == "клавишами" || words[index] == "клавишным" else { return false }
        let before = index > 0 ? words[index - 1] : "", after = index + 1 < words.count ? words[index + 1] : ""
        return !isSynthWord(before) && !["toy", "minor", "major", "all", "different", "many", "two", "three", "various", "change", "changing", "synthetic", "electronic", "игрушечн", "синт", "электронн", "разн"].contains { before.hasPrefix($0) }
            && !["change", "chord", "bass", "инструмент"].contains { after.hasPrefix($0) }
    }

    /// 84 · "Tremolo guitar", «гитара с тремоло» are a guitar, "pizzicato cello" a cello and "pizzicato violins" the plucked strings: a playing
    /// technique beside an instrument says how that one plays. By itself a tremolo is the strings' only where the words are about an orchestra or a film.
    private static func settledTechniques(_ readings: [Reading], in words: [String]) -> [Reading] {
        let techniques: Set<String> = ["strings-pizz", "strings-tremolo", "strings-spiccato"], small: Set<String> = ["на", "on", "of", "the", "a", "with", "с", "в", "у"]
        guard readings.contains(where: { $0.length == 1 && techniques.contains($0.entry.id) }) else { return readings }
        var dropped = Set<Int>()
        for number in readings.indices where readings[number].length == 1 && techniques.contains(readings[number].entry.id) {
            let index = readings[number].index
            let beside = readings.indices.first { other in
                guard other != number, !techniques.contains(readings[other].entry.id) else { return false }
                let gap = readings[other].index > index ? (index + 1)..<readings[other].index : min(index, readings[other].index + readings[other].length)..<index
                return gap.allSatisfy { small.contains(words[$0]) }
            }
            if let beside { dropped.insert(["strings-ensemble", "violins"].contains(readings[beside].entry.id) ? beside : number) }
            else if readings[number].entry.id == "strings-tremolo", !words.contains(where: { word in
                ["string", "струнн", "скрип", "violin", "orchest", "оркестр", "cinem", "кинем", "film", "фильм", "кино", "epic", "эпич", "trailer", "трейлер", "horror", "хоррор", "suspens", "саспенс", "tension", "напряж",
                 "classical", "классическ", "dramatic", "драмат"].contains { word.hasPrefix($0) }
            }) { dropped.insert(number) }
        }
        return readings.indices.filter { !dropped.contains($0) }.map { readings[$0] }
    }

    /// The catalog instruments the request asks for, in order and once each; an instrument after
    /// "no", "without" or «без» is left out. 84: so is one named only as a background ("a string pad"): the texture holds it.
    public static func instruments(in text: String) -> [InstrumentEntry] {
        var found: [InstrumentEntry] = []
        let held = BackgroundWish(text).held
        var bass: Int?
        for reading in readings(words(text)) where !reading.negated && reading.entry.id != held && !found.contains(where: { $0.id == reading.entry.id }) {
            // 84: "a fretless electric bass" and «бас-гитара безладовая» are one bass, by its finer name.
            if isBass(reading.entry) {
                let same = bass == reading.index
                bass = reading.index + reading.length
                if same, let last = found.indices.last {
                    if found[last].id == "bass-finger" { found[last] = reading.entry }
                    continue
                }
            }
            found.append(reading.entry)
        }
        return found
    }

    /// The tracks of a new song the instruments take: a kit the drums, a bass the bass, the first
    /// one that can play chords the chords, a melody instrument (or the next one that can) the
    /// melody. One instrument per track; `leftOver` holds the ones without a track.
    public static func roles(_ entries: [InstrumentEntry]) -> (instruments: BackingPlan.Instruments?, leftOver: [InstrumentEntry]) {
        var wanted = BackingPlan.Instruments()
        var leftOver: [InstrumentEntry] = []
        for entry in entries {
            if entry.isKit {
                if wanted.drums == nil { wanted.drums = entry.id } else { leftOver.append(entry) }
            } else if isBass(entry) {
                if wanted.bass == nil { wanted.bass = entry.id } else { leftOver.append(entry) }
            } else if entry.roles.contains(.harmony), wanted.chords == nil, !MissingSounds.sings(entry, among: entries) {
                wanted.chords = entry.id
            } else if wanted.melody == nil {
                wanted.melody = entry.id
            } else {
                leftOver.append(entry)
            }
        }
        let none = wanted.chords == nil && wanted.bass == nil && wanted.melody == nil && wanted.drums == nil
        return (none ? nil : wanted, leftOver)
    }

    /// 84: a bowed double bass is the song's bass like a plucked one; it took the melody, over a second bass.
    static func isBass(_ entry: InstrumentEntry) -> Bool { entry.roles == [.bass] || entry.family == .bass || doubleBasses.contains(entry.id) }

    /// The instruments a request names, one per track of a new song (nil when it names none).
    public static func plan(_ text: String) -> BackingPlan.Instruments? {
        roles(instruments(in: text)).instruments
    }

    /// The same instruments with "" for the tracks they leave alone, as Claude's answers carry them.
    static func filled(_ instruments: BackingPlan.Instruments?) -> BackingPlan.Instruments {
        BackingPlan.Instruments(chords: instruments?.chords ?? "", bass: instruments?.bass ?? "", melody: instruments?.melody ?? "",
                                drums: instruments?.drums ?? "")
    }

    /// False when the request names only melodic instruments, with no genre, drums, beat or kit
    /// ("handpan and bansuri flute"), or leaves the drums out ("no drums", «без барабанов»): the song
    /// then plays without a beat. True for everything else, including a request that names nothing.
    /// 84: a beat left out of one part, or one kind of it ("no loud drums"), is still wanted (`DrumWish`).
    public static func wantsRhythm(_ text: String) -> Bool {
        let wish = DrumWish.of(text)
        if wish.refused { return false }
        if wish.asked { return true }
        let list = words(text)
        let found = readings(list)
        var consumed = Set<Int>()
        for reading in found { consumed.formUnion(reading.index..<(reading.index + reading.length)) }
        // 84: with the commas: "no piano, trumpet jazz" is jazz ("no jazz" was read once the instruments and the commas were out).
        let rest = list.indices.filter { !consumed.contains($0) && !isBeatWord(list[$0]) }.map { list[$0] }
        let wanted = found.filter { !$0.negated }
        if wanted.contains(where: { $0.entry.isKit }) { return true }
        // 65: "only piano", «только гитара»: nothing but the instruments named, so no beat.
        if namesOnly(text) { return false }
        // 84: an artist or a song the words name brings its drums, a quiet piece none (`NamedMusic`).
        if let beat = NamedMusic.beat(text) { return beat }
        guard wanted.contains(where: { !$0.entry.isKit }) else { return true }
        // A style word left over ("lo-fi", «джаз», "ambient") brings that style's beat; 65: so does
        // a style of the band table ("flamenco guitar", "reggae guitar"), but not classical.
        let style = rest.joined(separator: " ")
        if RulesBackingComposer.styleGenre(style) != nil || StyleBand.bringsBeat(style) || namesDance(style) { return true }
        // 84: "alternative rock guitars": the name of the guitar took the style's second word.
        if wanted.contains(where: { $0.length > 1 && $0.index > 0 && StyleBand.bringsBeat(list[$0.index - 1] + " " + list[$0.index]) }) { return true }
        // 84: "piano backing, 75 BPM, 4/4" played without anyone who keeps the time. Strings and voices alone are a pad.
        return OwnInstrument.keepsTime(text) && wanted.contains { ![.strings, .voices].contains($0.entry.family) }
    }

    /// 84 · Music to dance to has drums: "hurdy-gurdy, medieval dance", «танец с удом».
    static func namesDance(_ text: String) -> Bool { RulesBackingComposer.positiveGenreWords(text).contains { word in ["danc", "танц", "танец", "пляс"].contains { word.hasPrefix($0) } } }

    /// 78 · True when the words ask for a beat or a groove by name ("groove", «грув», "beat", «бит», "drums"), not refused and not
    /// part of an instrument's name ("hang drum"). A request that only names instruments or a style does not count.
    public static func asksForBeat(_ text: String) -> Bool { DrumWish.of(text).byName }

    /// 65: true when the request leaves the drums out by name ("no drums", «без ударных»), not only
    /// names melodic instruments: a backing that keeps the song's form then takes out the beat the
    /// song had, instead of leaving it under a "no drums" request. 84: out of the whole song, not of one part.
    public static func refusesRhythm(_ text: String) -> Bool { DrumWish.of(text).refused }

    /// Whether the words name this stand-in (not after "no" or «без»).
    static func isNamed(_ standIn: StandIn, in words: [String]) -> Bool {
        for index in words.indices where !isPunctuation(words[index]) {
            for name in standIn.names where index + name.count <= words.count {
                let fits = name.enumerated().allSatisfy { offset, stem in words[index + offset].hasPrefix(stem) }
                if fits && !negated(words, at: index) { return true }
            }
        }
        return false
    }

    /// The notes (English keys of `WholeSong.strings`) for the stand-ins the request names whose
    /// instrument plays on a track of `project` ("No bansuri in the library — the concert flute plays").
    public static func standInKeys(in text: String, project: Project) -> [String] {
        standInKeys(in: text, playing: Set(project.tracks.compactMap(\.studioSound)))
    }

    /// The same for a set of catalog ids the request ends up with.
    public static func standInKeys(in text: String, playing ids: Set<String>) -> [String] {
        let list = words(text)
        return standIns.filter { ids.contains($0.id) && InstrumentCatalog.entry($0.id) != nil && isNamed($0, in: list) }.map(\.note)
            + MissingSounds.notes(in: list, playing: ids)
    }

    /// The localized notes for `standInKeys(in:project:)`.
    public static func standInNotes(in text: String, project: Project) -> [String] {
        standInKeys(in: text, project: project).map { InstrumentRequest.note($0) }
    }

    /// The note for an instrument Claude named that the library plays with a stand-in ("bansuri"
    /// played by `id`); nil for any other name.
    public static func standInNote(forAsked asked: String, id: String) -> String? { standInKey(forAsked: asked, id: id).map { InstrumentRequest.note($0) } }

    /// The same note's key of `WholeSong.strings`.
    static func standInKey(forAsked asked: String, id: String) -> String? {
        let list = words(asked.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " "))
        return standIns.first { $0.id == id && isNamed($0, in: list) }?.note ?? MissingSounds.note(forAsked: asked, id: id)
    }

    /// A stand-in note in the app's language (`WholeSong.strings`).
    public static func note(_ key: String) -> String {
        switch key {
        case "No bansuri in the library — the concert flute plays": WholeSongStrings.t("No bansuri in the library — the concert flute plays")
        default: WholeSongStrings.t(key)
        }
    }
}

// MARK: - 63 · A requested melody instrument is heard

extension MelodyWriting {
    /// True when the track has no notes in any clip.
    static func isSilent(_ track: Int, in project: Project) -> Bool {
        guard project.tracks.indices.contains(track) else { return false }
        let ids = Set(project.tracks[track].clips.map(\.patternID))
        return !project.patterns.contains { ids.contains($0.id) && !($0.notes ?? []).isEmpty }
    }

    /// Writes a singable line over the song's chords on a melody track with no notes
    /// (the track added for a flute asked for by name), so the instrument plays in the preview. Tracks with notes, locked tracks and other roles stay as they are. Deterministic.
    /// 65 · `only` (song bars, 0-based, inclusive): the line plays in these bars alone. A bar edit adds
    /// the instrument for the selected bars, so the rest of the song sounds as before (a line over
    /// the whole song made the edit change bars outside the selection, and it was refused).
    static func fillSilent(_ track: Int, only: ClosedRange<Int>? = nil, in project: inout Project) {
        guard project.tracks.indices.contains(track), project.tracks[track].role == .melody, project.tracks[track].locked != true,
              isSilent(track, in: project) else { return }
        let count = project.length / barTicks
        let first = max(0, only?.lowerBound ?? 0), last = min(count - 1, only?.upperBound ?? count - 1)
        guard count > 0, first <= last else { return }
        let notes = line(for: track, bars: first...last, in: project)
        guard !notes.isEmpty else { return }
        write(notes, track: track, bars: first...last, in: &project)
    }

    /// The line itself, ticks from the first bar. 84: a motif, its answer and rests, part by part, in the instrument's own register (`LeadWriter`);
    /// it was one half note after another.
    static func line(for track: Int, bars: ClosedRange<Int>, in project: Project) -> [NoteEvent] {
        // 65: each melody track gets its own line ("handpan and bansuri" adds two tracks in a bar edit).
        let place = project.tracks[..<track].filter { $0.role == .melody }.count
        return LeadWriter.line(project, track: track, bars: bars, seed: LeadWriter.seed(project, place: place))
    }
}
