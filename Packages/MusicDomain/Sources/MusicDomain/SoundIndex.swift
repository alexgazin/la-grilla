import Foundation

/// U52 · Finding a sound by what it is, in Russian or English: "тёплые клавиши", "808",
/// "lofi keys", "бас пальцами". Every word must match the name or a tag.
public enum SoundIndex {
    /// Tags for built-in instruments by stable identifier (FactoryInstrument / FactorySynth raw values).
    public static let tags: [String: [String]] = [
        "piano": ["piano", "keys", "acoustic", "пианино", "фортепиано", "рояль", "клавиши", "акустика"],
        "nylon-guitar": ["guitar", "nylon", "acoustic", "strings", "гитара", "нейлон", "акустика", "струны"],
        "flute": ["flute", "wind", "airy", "флейта", "духовые", "воздушный"],
        "bansuri": ["bansuri", "flute", "india", "world", "бансури", "флейта", "индия", "этника"],
        "gong": ["gong", "metal", "ambient", "гонг", "металл", "эмбиент"],
        "ambient-pad": ["pad", "ambient", "atmosphere", "warm", "пэд", "эмбиент", "атмосфера", "тёплый"],
        "electric-piano": ["electric piano", "rhodes", "keys", "soul", "электропиано", "клавиши", "соул"],
        "marimba": ["marimba", "mallet", "wood", "маримба", "дерево", "перкуссия"],
        "vibraphone": ["vibraphone", "vibes", "jazz", "mallet", "вибрафон", "джаз"],
        "organ": ["organ", "drawbar", "church", "орган", "церковный"],
        "alto-sax": ["sax", "saxophone", "alto", "jazz", "саксофон", "альт", "джаз"],
        "tenor-sax": ["sax", "saxophone", "tenor", "jazz", "саксофон", "тенор", "джаз"],
        "soprano-sax": ["sax", "saxophone", "soprano", "саксофон", "сопрано"],
        "baritone-sax": ["sax", "saxophone", "baritone", "low", "саксофон", "баритон", "низкий"],
        "synth-808-sub": ["808", "bass", "sub", "trap", "drill", "бас", "саб", "трэп", "дрилл", "низы"],
        "synth-808-punch": ["808", "bass", "punch", "short", "бас", "панч", "короткий", "трэп"],
        "synth-808-dirty": ["808", "bass", "distorted", "phonk", "rage", "бас", "перегруз", "грязный", "фонк"],
        "synth-log-drum": ["log drum", "bass", "amapiano", "afro", "лог драм", "бас", "амапиано", "афро"],
        "synth-reese-bass": ["reese", "bass", "dnb", "jungle", "garage", "риз", "бас", "драм н бейс", "гараж"],
        "synth-acid-bass": ["acid", "bass", "303", "techno", "house", "эсид", "бас", "техно", "хаус"],
        "synth-finger-bass": ["bass", "finger", "funk", "electric bass", "бас", "пальцами", "фанк", "бас-гитара"],
        "synth-square-bass": ["bass", "square", "synth", "house", "synthwave", "бас", "квадратный", "синт", "синтвейв"],
        "synth-supersaw": ["supersaw", "lead", "edm", "trance", "wide", "лид", "суперсо", "широкий", "транс"],
        "synth-synth-pluck": ["pluck", "synth", "arp", "short", "пицц", "щипок", "синт", "арпеджио"],
        "synth-bell-keys": ["bell", "keys", "trap", "glass", "колокол", "клавиши", "трэп", "стекло"],
        "synth-lofi-keys": ["lofi", "lo-fi", "keys", "rhodes", "chill", "лоуфай", "лоу-фай", "клавиши", "чилл", "тёплый"],
        "synth-synth-brass": ["brass", "synth", "stab", "духовые", "синт", "стэб"],
        "synth-string-pad": ["strings", "pad", "orchestra", "струнные", "пэд", "оркестр", "скрипки"],
        "synth-choir-pad": ["choir", "voices", "pad", "ah", "хор", "голоса", "пэд"],
        "synth-chip-lead": ["8-bit", "chip", "game", "retro", "lead", "8 бит", "чиптюн", "игра", "ретро", "лид"],
    ]

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "-", with: " ")
    }

    /// The tags of a sound by id: the built-in table, else (59) the instrument catalog's RU/EN
    /// words for a recorded instrument or kit.
    public static func tags(for id: String) -> [String] {
        tags[id] ?? InstrumentCatalog.entry(id)?.searchTags ?? []
    }

    /// True when every word of the query is found in the name or the tags (empty matches all).
    public static func matches(name: String, id: String, query: String) -> Bool {
        matches(name: name, tags: tags(for: id), query: query)
    }

    /// 59 · The same match over explicit tags (catalog entries carry their own).
    /// 84: "oud" found the rock kit ("loud") and «уд» six other sounds. A word of up to three letters now matches where a word starts, and
    /// the name of an instrument the library lacks (`MissingSounds`) finds the recording that stands in for it, else whole words only.
    public static func matches(name: String, tags: [String], query: String) -> Bool {
        let typed = fold(query).split(whereSeparator: \.isWhitespace).map(String.init), kept = typed.filter { !["&", "+", "and", "и"].contains($0) }
        let words = kept.isEmpty ? typed : kept   // 84: "acoustic & handpan"
        guard !words.isEmpty else { return true }
        let missing = MissingSounds.named(query)
        if let missing, tags.contains(missing.mark) { return true }
        return matches(name: name, tags: tags, words: words, whole: missing != nil)
    }

    /// Every one of `words` (folded) is in the name or the tags.
    static func matches(name: String, tags: [String], words: [String], whole: Bool = false) -> Bool {
        let haystack = ([fold(name)] + tags.filter { !$0.hasPrefix(MissingSounds.markPrefix) }.map(fold)).joined(separator: " | ")
        return words.allSatisfy { word in
            if whole || word.count <= 3 { return hasWord(word, in: haystack, whole: whole) }
            return haystack.contains(word) || (word.count >= 5 && haystack.contains(String(word.prefix(word.count - 1))))
        }
    }

    /// `word` stands where a word of `text` starts; `whole`: and ends where it ends.
    private static func hasWord(_ word: String, in text: String, whole: Bool) -> Bool {
        var from = text.startIndex
        while let found = text.range(of: word, range: from..<text.endIndex) {
            let starts = found.lowerBound == text.startIndex || !isLetter(text[text.index(before: found.lowerBound)])
            let ends = !whole || found.upperBound == text.endIndex || !isLetter(text[found.upperBound])
            if starts, ends { return true }
            from = text.index(after: found.lowerBound)
        }
        return false
    }
    private static func isLetter(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    /// Higher is better: name matches first, then tags.
    public static func score(name: String, id: String, query: String) -> Int {
        score(name: name, tags: tags(for: id), query: query)
    }

    /// 59 · The same score over explicit tags.
    public static func score(name: String, tags: [String], query: String) -> Int {
        let q = fold(query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return 0 }
        let folded = fold(name), missing = MissingSounds.named(query) != nil
        if folded == q { return 100 }
        if missing ? hasWord(q, in: folded, whole: true) : folded.hasPrefix(q) { return 80 }
        if !missing, q.count > 3 ? folded.contains(q) : hasWord(q, in: folded, whole: false) { return 60 }
        return matches(name: name, tags: tags, query: query) ? 30 : 0
    }
}

/// U53 · Starred items, kept on this device by stable identifiers.
public struct Favorites: Equatable, Sendable {
    public private(set) var ids: [String]
    public init(_ stored: String) { ids = stored.split(separator: ",").map(String.init).filter { !$0.isEmpty } }
    public var stored: String { ids.joined(separator: ",") }
    public func contains(_ id: String) -> Bool { ids.contains(id) }
    public mutating func toggle(_ id: String) {
        guard !id.isEmpty, !id.contains(",") else { return }
        if let index = ids.firstIndex(of: id) { ids.remove(at: index) } else { ids.append(id) }
        if ids.count > 200 { ids.removeFirst(ids.count - 200) }
    }
}

/// U54 · The last sounds used, newest first, at most eight.
public struct RecentItems: Equatable, Sendable {
    public private(set) var ids: [String]
    public static let limit = 8
    public init(_ stored: String) { ids = Array(stored.split(separator: ",").map(String.init).filter { !$0.isEmpty }.prefix(Self.limit)) }
    public var stored: String { ids.joined(separator: ",") }
    public mutating func use(_ id: String) {
        guard !id.isEmpty, !id.contains(",") else { return }
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > Self.limit { ids.removeLast(ids.count - Self.limit) }
    }
}
