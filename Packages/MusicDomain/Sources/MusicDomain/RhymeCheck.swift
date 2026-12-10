import Foundation

// MARK: - 57 · Rhymes and syllable fit

/// Rhymes by ending, in Russian and English: the last vowel (a vowel group in English, with
/// common spellings of the same sound made equal) and the consonants after it. In Russian an
/// open ending also counts the consonant before the vowel, and final consonants are devoiced.
public enum RhymeCheck {
    static let russianVowels: Set<Character> = ["а", "е", "ё", "и", "о", "у", "ы", "э", "ю", "я"]
    static let englishVowels: Set<Character> = ["a", "e", "i", "o", "u", "y"]

    /// The last word of a line, without punctuation.
    public static func lastWord(_ line: String) -> String {
        let words = line.split(whereSeparator: { $0.isWhitespace }).map { $0.trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }.filter { !$0.isEmpty }
        return words.last ?? ""
    }

    /// The ending two rhyming words share.
    public static func ending(_ word: String) -> String {
        let letters = Array(word.lowercased().replacingOccurrences(of: "ё", with: "е").filter { $0.isLetter })
        guard !letters.isEmpty else { return "" }
        let cyrillic = letters.contains { $0.unicodeScalars.first.map { (0x0400...0x04FF).contains($0.value) } ?? false }
        return cyrillic ? russian(letters) : english(letters)
    }

    static func russian(_ letters: [Character]) -> String {
        let soft: [Character: String] = ["я": "а", "ю": "у", "е": "э", "ы": "и"]
        let voiceless: [Character: Character] = ["б": "п", "в": "ф", "г": "к", "д": "т", "ж": "ш", "з": "с"]
        guard let last = letters.lastIndex(where: { russianVowels.contains($0) }) else { return String(letters) }
        var tail = letters[(last + 1)...].filter { $0 != "ь" && $0 != "ъ" }
        if let final = tail.last, let devoiced = voiceless[final] { tail[tail.count - 1] = devoiced }
        var key = (soft[letters[last]] ?? String(letters[last])) + String(tail)
        if tail.isEmpty, last > 0 {
            var before = last - 1
            if letters[before] == "ь" || letters[before] == "ъ", before > 0 { before -= 1 }
            if !russianVowels.contains(letters[before]) { key = String(letters[before]) + key }
        }
        return key
    }

    static func english(_ input: [Character]) -> String {
        var letters = input
        func vowel(_ index: Int) -> Bool { englishVowels.contains(letters[index]) && !(letters[index] == "y" && index == 0) }
        // A silent final e makes the vowel before it long ("time", "rhyme", "stone").
        var long = false
        if letters.count >= 3, letters.last == "e", !vowel(letters.count - 2), (0..<(letters.count - 2)).contains(where: vowel),
           !(letters[letters.count - 2] == "l" && !vowel(letters.count - 3)) {
            letters.removeLast(); long = true
        }
        let text = String(letters)
        if let range = text.range(of: "igh", options: .backwards), text[range.upperBound...].allSatisfy({ !englishVowels.contains($0) }) {
            return "I" + consonants(String(text[range.upperBound...]))
        }
        guard let lastVowel = letters.indices.last(where: vowel) else { return text }
        var first = lastVowel
        while first > 0, vowel(first - 1) { first -= 1 }
        var group = String(letters[first...lastVowel])
        var tail = String(letters[(lastVowel + 1)...])
        if tail.first == "w" { group += "w"; tail.removeFirst() }
        let sound: String
        switch group {
        case "ee", "ea", "ie", "ei", "ey": sound = "E"
        case "ai", "ay": sound = "A"
        case "oa", "oe", "ow": sound = "O"
        case "oo", "ue", "ew", "ui": sound = "U"
        case "oy", "oi": sound = "OY"
        case "aw", "au": sound = "AW"
        case "y":
            sound = tail.isEmpty ? (Syllables.split(String(input)).count > 1 ? "E" : "I") : (long ? "I" : "i")
        case "a", "e", "i", "o", "u":
            if long { sound = group.uppercased() }
            else if tail.isEmpty { sound = group == "e" ? "E" : group.uppercased() }
            else { sound = group }
        default: sound = group
        }
        return sound + consonants(tail)
    }

    /// Spellings of the same consonant sound made equal; doubled letters count once.
    static func consonants(_ tail: String) -> String {
        var text = tail.replacingOccurrences(of: "ck", with: "k").replacingOccurrences(of: "ph", with: "f")
        if text.hasSuffix("c") { text = String(text.dropLast()) + "k" }
        var result = ""
        for char in text where result.last != char { result.append(char) }
        return result
    }

    /// Whether two words (or the last words of two lines) rhyme.
    public static func rhymes(_ a: String, _ b: String) -> Bool {
        let x = ending(lastWord(a)), y = ending(lastWord(b))
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y && lastWord(a).lowercased() != lastWord(b).lowercased()
    }

    /// Letters per line: lines that rhyme share a letter ("A", "B", "A", "B"); empty lines get "".
    public static func scheme(_ lines: [String]) -> [String] {
        var keys: [String] = []
        return lines.map { line in
            let key = ending(lastWord(line))
            guard !key.isEmpty else { return "" }
            if let index = keys.firstIndex(of: key) { return letter(index) }
            keys.append(key)
            return letter(keys.count - 1)
        }
    }

    static func letter(_ index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return index < letters.count ? String(letters[index]) : "Z\(index - 25)"
    }

    /// Rhymes from the small dictionary on this iPhone (same alphabet as the word).
    public static func offlineRhymes(for word: String, limit: Int = 12) -> [String] {
        let key = ending(word), lower = word.lowercased()
        guard !key.isEmpty else { return [] }
        let cyrillic = lower.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        let words = cyrillic ? RhymeDictionary.russian : RhymeDictionary.english
        var seen = Set<String>()
        return Array(words.filter { $0 != lower && ending($0) == key && seen.insert($0).inserted }.prefix(limit))
    }
}

/// Syllables per line against what the part can hold: the notes of its melody, or about six
/// syllables per bar.
public enum SyllableFit {
    public struct Line: Equatable, Sendable, Identifiable {
        public var id: Int
        public var text: String
        public var syllables: Int
        /// Syllables this line should have (nil without a target).
        public var target: Int?
        /// The rhyme letter ("A", "B"…).
        public var rhyme: String
        /// syllables − target.
        public var difference: Int? { target.map { syllables - $0 } }
        public var fits: Bool { (difference ?? 0) == 0 }
    }

    /// Melody notes in the part, else its bars × 6.
    public static func target(_ project: Project, sectionID: UUID, trackID: UUID? = nil) -> Int {
        guard let section = project.sections.first(where: { $0.id == sectionID }) else { return 0 }
        let melody = trackID.flatMap { id in project.tracks.firstIndex { track in track.id == id && track.role == .melody } }
            ?? project.tracks.firstIndex { $0.role == .melody }
        if let melody {
            // Only this track over this part (cheap enough to run while typing).
            let notes = Arrangement.materialize(project, track: project.tracks[melody], section: section).notes ?? []
            let starts = Set(notes.filter { $0.tick >= 0 && $0.tick < section.length }.map(\.tick))
            if !starts.isEmpty { return starts.count }
        }
        return section.length / barTicks * 6
    }

    /// The lines with words, their syllables, the share of `total` each should hold and the rhyme letters.
    public static func lines(_ text: String, total: Int?) -> [Line] {
        let words = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let letters = RhymeCheck.scheme(words)
        let count = words.count
        return words.enumerated().map { index, line in
            var target: Int?
            if let total, total > 0, count > 0 { target = total / count + (index < total % count ? 1 : 0) }
            return Line(id: index, text: line, syllables: Syllables.count(line), target: target, rhyme: letters[index])
        }
    }
}

// MARK: - 57 · Rhymes with Claude

public struct RhymePlan: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public var text: String
        public var note: String
        public init(text: String, note: String) { self.text = text; self.note = note }
    }
    public var rhymes: [String]
    public var lines: [Line]
    public init(rhymes: [String], lines: [Line]) { self.rhymes = rhymes; self.lines = lines }
}

public struct RhymeResult: Sendable {
    public struct Word: Equatable, Sendable, Identifiable {
        public var id: String { word }
        public var word: String
        /// Ends like the word asked for, by the check on this iPhone.
        public var matches: Bool
    }
    public struct Line: Equatable, Sendable, Identifiable {
        public var id: String { text }
        public var text: String
        public var note: String
        public var syllables: Int
        public var target: Int?
        /// Within one syllable of the target.
        public var fits: Bool
        /// Ends with a rhyme of the word.
        public var rhymes: Bool
    }
    public var word: String
    public var words: [Word]
    public var lines: [Line]
}

public enum RhymeTask: ClaudeTask {
    public struct Input: Sendable {
        /// The current stanza only.
        public var stanza: [String]
        /// The line (index in the stanza) the new lines would replace or follow.
        public var line: Int
        /// The word to rhyme with.
        public var word: String
        /// Syllables a new line should have.
        public var target: Int?
        public var language: String
        public var variation: Int
        public init(stanza: [String], line: Int, word: String, target: Int?, language: String, variation: Int = 0) {
            self.stanza = stanza; self.line = line; self.word = word; self.target = target; self.language = language; self.variation = variation
        }
    }
    public typealias Plan = RhymePlan
    public typealias Output = RhymeResult

    public static let profile = ClaudeTaskProfile(id: "rhymes", tier: .light, maxTokens: 4000, scopes: [.lyrics], usesPrimer: false)

    public static let instructions = """
    TASK: RHYMES FOR A SONGWRITER
    You help a songwriter find rhymes. Answer only with JSON matching the schema, in the language named on the first \
    line of the request.
    - rhymes: up to 12 single words that rhyme with the given word (true rhymes first, then near rhymes).
    - lines: up to 4 new lines for the stanza that end with a rhyme of the word, in the stanza's style, each close \
    to the given number of syllables. note: a few words on why the line works.
    - Write only new text. Do not repeat the stanza's lines.
    - The words follow SAFETY: any feeling (sadness, anger, heartbreak) is fine, harm is never praised.
    """

    public static var schema: JSONValue {
        Schema.object([
            "rhymes": Schema.array(Schema.string("One word")),
            "lines": Schema.array(Schema.object(["text": Schema.string("A new line"), "note": Schema.string("Why it works, a few words")])),
        ])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        var lines = [ClaudePipeline.header(task: "rhymes and lines for a stanza", language: input.language, variation: input.variation)]
        lines.append("Word to rhyme with: " + String(input.word.prefix(40)))
        if let target = input.target { lines.append("Syllables per line: about \(target)") }
        lines.append("Stanza:")
        lines += input.stanza.prefix(12).enumerated().map { "[\($0.offset + 1)] " + String($0.element.prefix(120)) + ($0.offset == input.line ? "   ← this line" : "") }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> RhymePlan? {
        RhymePlan(rhymes: RhymeCheck.offlineRhymes(for: input.word), lines: [])
    }

    public static func fixturePlan(_ input: Input) -> RhymePlan {
        let cyrillic = input.word.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        return cyrillic
            ? RhymePlan(rhymes: ["любовь", "вновь", "кровь"], lines: [.init(text: "И снова к нам приходит вновь", note: "Fixture")])
            : RhymePlan(rhymes: ["beats", "sheets", "meets"], lines: [.init(text: "We dance along the quiet streets", note: "Fixture")])
    }

    public static func result(_ plan: RhymePlan, input: Input) throws -> ClaudeTaskResult<RhymeResult> {
        var repairs: [String] = []
        let asked = input.word.lowercased()
        var seen = Set<String>()
        var words: [RhymeResult.Word] = []
        for raw in plan.rhymes {
            let word = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            guard !word.isEmpty, word.count <= 30, !word.contains(" "), word.lowercased() != asked, seen.insert(word.lowercased()).inserted else { continue }
            words.append(.init(word: word, matches: RhymeCheck.rhymes(word, input.word)))
        }
        let near = words.filter { !$0.matches }.count
        if near > 0 { repairs.append(String(format: NSLocalizedString("%d words do not end like “%@” and are listed last.", comment: "AI repair"), near, input.word)) }
        words = Array((words.filter(\.matches) + words.filter { !$0.matches }).prefix(12))
        var lines: [RhymeResult.Line] = []
        let stanza = Set(input.stanza.map { $0.lowercased().trimmingCharacters(in: .whitespaces) })
        var lineSeen = Set<String>()
        for line in plan.lines.prefix(8) {
            let text = String(line.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            guard !text.isEmpty, !text.contains("\n"), !stanza.contains(text.lowercased()), lineSeen.insert(text.lowercased()).inserted else { continue }
            let syllables = Syllables.count(text)
            lines.append(.init(text: text, note: String(line.note.prefix(120)), syllables: syllables, target: input.target,
                               fits: input.target.map { abs(syllables - $0) <= 1 } ?? true, rhymes: RhymeCheck.rhymes(text, input.word)))
        }
        if lines.count > 4 { lines = Array(lines.prefix(4)) }
        let off = lines.filter { !$0.fits }.count
        if off > 0 { repairs.append(String(format: NSLocalizedString("%d lines miss the syllable count; they are marked.", comment: "AI repair"), off)) }
        return ClaudeTaskResult(output: RhymeResult(word: input.word, words: words, lines: lines), explanation: "", repairs: repairs, baseRevision: 0)
    }
}

/// A small bundled list of common song words for rhymes without the network (quality unproven).
enum RhymeDictionary {
    static let english: [String] = """
    day way say stay play away today okay pray grey stray sway delay
    night light right bright fight sight might tight flight white bite write quite
    time rhyme climb shine line mine fine sign wine design divine
    street streets beat beats sheet sheets meet meets feet heat seat sweet repeat complete
    heart apart start part art dark spark mark
    love above dove glove of enough
    fire desire higher wire tired inspire
    rain again pain chain train plain remain brain
    sky fly high why cry try lie goodbye eye by die
    sea free me be see tree key three we believe
    go know slow flow show grow glow snow below though road home alone stone phone bone
    hand hands land stand understand sand band planned
    soul whole control roll hold cold gold old told
    door floor more before shore sure core four
    dream seem stream team beam scream
    way gray weigh
    ground sound around found down town crown
    true you through blue new knew do too view
    waves saves caves
    word heard world
    life knife wife
    fear near hear here clear year dear
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init)

    static let russian: [String] = """
    любовь вновь кровь бровь морковь
    ночь прочь дочь помочь
    день тень лень
    свет нет лет ответ рассвет привет совет
    мечты цветы ты мосты пустоты красоты
    глаза слеза гроза бирюза
    огонь ладонь
    вода года всегда никогда города звезда беда
    сон звон тон он
    дом в нем потом
    окно давно вино кино темно одно
    небо хлеба
    дорога много бога порога
    душа хороша не спеша
    тепло светло стекло крыло
    ветер вечер встретил
    мир пир
    рука река строка облака
    весна одна сна луна тишина
    снег бег век смех
    путь грудь вернуть забудь
    слова голова трава
    печаль даль жаль
    берег
    тобой мной собой домой прибой судьбой
    меня огня дня
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init)
}
