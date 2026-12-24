import Foundation

// MARK: - 84 · One reader for every refusal and every "only"

/// 84 · The words of a request with each refusal said in one way: "no X ,".
///
/// The drums, the bass, the instruments, the synthesizers and the styles each had a list of refusal words, and none of them knew how far a
/// refusal goes: "lose the piano" was read for no part, "w/o drums" by nobody, "no vocals rock" refused the rock, "without piano, guitar,
/// strings: handpan" played the guitar. All of them read `text` now. It turns
/// - every wording of a refusal ("lose the piano", «убери пианино», "Piano: none", "Negative prompt: piano, drums", "piano-free") into "no piano ,";
/// - a refused list into one refusal for each of its items, up to where the list ends;
/// - a refused thing that is no instrument ("no vocals rock") into a refusal that ends there;
/// - "nothing but piano", «ничего, кроме пианино», "piano and nothing else" into "only piano" and "piano only";
/// - a refusal that asks for the thing ("can't do without a sax", «куда же без саксофона») into a wish.
/// Whatever it does not touch stays letter for letter.
enum PlainRequest {
    static func text(_ text: String) -> String { store.read(text) { let plain = PlainRequest.plain(text); return (plain, also: [plain]) } }
    private static let store = WordsStore<String>()

    // MARK: Words

    /// A word, or one mark of punctuation; `space` stood before it.
    private struct Token {
        var raw: String, low: String, space: String
        init(_ raw: String, space: String = " ") { self.raw = raw; low = PlainRequest.low(raw); self.space = space }
        var isWord: Bool { low.first.map { $0.isLetter || $0.isNumber } ?? false }
    }
    private static func low(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "’", with: "'") }

    private static func tokens(_ text: String) -> [Token] {
        let letters = Array(text)
        var found: [Token] = [], word = "", space = ""
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber || "#♯♭".contains(character) }
        func end() { if !word.isEmpty { found.append(Token(word, space: space)); word = ""; space = "" } }
        for (index, letter) in letters.enumerated() {
            let next = index + 1 < letters.count ? letters[index + 1] : " "
            if isWord(letter) || (!word.isEmpty && isWord(next) && ("-'’/&".contains(letter) || (letter == "." && next.isNumber && word.last?.isNumber == true))) { word.append(letter) }
            else if letter == "\n" { end(); found.append(Token("\n", space: space)); space = "" }
            else if letter.isWhitespace { end(); space.append(letter) }
            else { end(); found.append(Token(String(letter), space: space)); space = "" }
        }
        end()
        if !space.isEmpty { found.append(Token("", space: space)) }
        return found
    }

    // MARK: Lists

    private static func phrases(_ list: String...) -> [[String]] { list.map { $0.split(separator: " ").map(String.init) }.sorted { $0.count > $1.count } }
    /// Refusals before what they refuse. A word ending in "*" may go on.
    private static let without = phrases(
        "no", "without", "w/o", "minus", "sans", "excluding", "except", "except for", "avoid", "avoiding", "stay away from", "get rid of", "free of", "free from", "zero", "never", "tired of", "sick of", "hate", "dislike",
        "not a fan of", "can't stand", "cannot stand", "can't bear", "don't like", "do not like", "don't love", "not into", "do without", "no more", "enough of", "no need for", "no need of",
        "без", "безо", "кроме", "за исключением", "исключая", "минус", "нет нужды в", "нет необходимости в", "избегай*", "избегать", "откажись от", "откажитесь от", "отказаться от", "хватит", "ненавижу", "терпеть не могу", "не перевариваю", "не люблю", "надоел*",
        "не нравится", "не нравятся")
    /// Orders to take something out: they need it named right after them ("cut the piano", not "a short cut").
    private static let removing = phrases(
        "remove", "removing", "skip", "skipping", "omit", "omitting", "drop", "dropping", "lose", "losing", "cut", "cut out", "ditch", "ditching", "exclude", "mute", "delete", "scrap", "kill", "eliminate", "leave out", "leaving out", "take out", "turn off",
        "throw out", "убери*", "убрать", "убрав", "исключи", "исключите", "исключить", "выкинь*", "выкинуть", "вырежи*", "вырезать", "отключи*", "отключить", "выключи*", "выключить", "удали*", "заглуши*")
    /// After "not" and «не»: verbs of using a sound. "Don't use any piano", «не добавляй пианино», «не должно быть пианино».
    private static let using: Set<String> = [
        "want", "need", "use", "using", "add", "adding", "include", "including", "put", "hear", "have", "play", "like", "to", "be", "there", "should",
        "хочу", "хотим", "хочется", "хотелось", "надо", "нужно", "нужен", "нужна", "нужны", "добавляй", "добавляйте", "добавлять", "используй", "используйте", "использовать", "ставь", "ставьте", "ставить", "вставляй", "вставляйте",
        "вставлять", "включай", "включайте", "включать", "клади", "класть", "слышать", "играй", "бери", "было", "будет", "быть", "должно", "должны", "должен", "должна", "могу",
    ]
    private static let nots: Set<String> = ["not", "don't", "dont", "doesn't", "shouldn't", "mustn't", "won't", "never", "не", "ни"]
    /// Words between a refusal and the thing that change nothing.
    private static let fillers: Set<String> = [
        "any", "the", "a", "an", "all", "that", "this", "these", "those", "your", "kind", "sort", "type", "kinds", "sorts", "of", "using", "use", "adding", "sound", "sounds", "hearing", "having", "more", "please", "whatsoever",
        "всякого", "всяких", "всякой", "всякие", "единого", "единой", "участия", "использования", "применения", "добавления", "звука", "звуков", "звук", "каких-либо", "какого-либо", "какой-либо", "каких-то", "тебе", "здесь", "тут", "вообще",
        "этого", "этой", "этих", "эти", "этот", "эту", "совсем", "никаких", "никакого", "никакой", "слышать", "самих",
    ]
    /// Things a song goes without that are no instrument: the refusal ends with them.
    private static let things = [
        "vocal", "voice", "singing", "singer", "lyric", "copyright", "speech", "spoken", "talking", "autotune", "auto-tune", "reverb", "echo", "effect", "noise", "samples", "loops", "solos", "melody", "melodies", "nonsense", "narration",
        "вокал", "голос", "пени", "текст", "автотюн", "реверб", "эффект", "обработк", "шум", "сэмпл", "семпл", "луп", "мелоди", "вступлени", "концовк", "речи",
    ]
    private static let words: Set<String> = ["words", "word", "fx", "click", "fade", "intro", "outro", "bridge", "swing", "swung", "delay", "rap", "слов", "слова", "прав", "эха", "хора", "интро", "аутро", "бриджа", "свинга", "клика", "речитатива"]
    private static let lone: Set<String> = ["авторских"]
    private static let everything: Set<String> = ["all", "everything", "anything", "everyone", "все", "всё", "всего", "угодно"]
    private static let yes: Set<String> = ["yes", "on", "да", "есть", "✅", "✔", "✓"]
    private static let none: Set<String> = ["no", "none", "off", "never", "нет", "нету", "выкл", "никаких", "❌", "✖", "✗"]
    /// Words that carry a refusal on to a part of the song; the part readers want them beside the thing ("no drums in the intro").
    private static let places: Set<String> = ["in", "at", "on", "during", "until", "till", "before", "after", "from", "for", "only", "except", "throughout", "в", "во", "на", "до", "после", "с", "со", "из", "от", "под", "только", "кроме", "пока", "у", "по"]
    private static let adding = ["добав", "add", "верни", "почему", "где", "why", "where"]
    /// How something sounds: "not a sad piano", «не громкий рояль» want it.
    private static let character = ["loud", "sad", "happy", "heavy", "busy", "big", "fast", "slow", "harsh", "bright", "dark", "cheesy", "boring", "громк", "грустн", "весел", "тяжел", "резк", "быстр", "медленн", "ярк", "темн", "скучн", "агрессивн", "навязчив"]
    private static let soloists: Set<String> = ["solely", "exclusively", "purely", "unaccompanied", "исключительно"]

    private static func fits(_ word: String, _ key: String) -> Bool { key.hasSuffix("*") ? word.hasPrefix(key.dropLast()) : word == key }

    // MARK: Reading

    /// What stands at a word: an instrument, a beat, a bass, a synthesizer, a pad, keys, winds, chords (`layer`), or a thing that is no instrument.
    private struct Span { var start: Int, end: Int, layer: Bool, beat: Bool, bed: Bool }

    private static func spans(_ words: [String]) -> [Int: Span] {
        var found: [Int: Span] = [:], index = 0
        while index < words.count {
            let word = words[index]
            guard word.first?.isLetter == true || word.first?.isNumber == true else { index += 1; continue }
            var length = 1, layer = true, beat = false, bed = false
            let next = index + 1 < words.count ? words[index + 1] : ""
            if let match = InstrumentRequest.match(words, at: index) { length = match.length; beat = match.entry.isKit; bed = beat || match.entry.family == .bass && length == 1 }
            else if InstrumentRequest.isBeatWord(word) {
                beat = true; bed = true
                while index + length < words.count, InstrumentRequest.isBeatWord(words[index + length]) || ["machine", "machines", "kit", "set", "машина", "машины", "установка", "установки"].contains(words[index + length]) { length += 1 }
            } else if InstrumentRequest.isBassWord(word) { bed = true; if InstrumentRequest.isBeatWord(next) || next.hasPrefix("line") { length = 2; beat = next.hasPrefix("drum") } }
            else if InstrumentRequest.isSynthWord(word) || word.hasPrefix("synthes") { bed = true; if BackgroundWish.pads.contains(next) || next.hasPrefix("lead") || InstrumentRequest.keysWords.contains(next) || InstrumentRequest.isBassWord(next) || InstrumentRequest.isBeatWord(next) { length = 2; beat = InstrumentRequest.isBeatWord(next) } }
            else if BackgroundWish.pads.contains(word) { bed = true }
            else if InstrumentRequest.keysWords.contains(word) || MusicStyleProfile.isWinds(word) || word.hasPrefix("chord") || word.hasPrefix("аккорд") || word.hasPrefix("instrument") || word.hasPrefix("инструмент") || word == "electronics" || word.hasPrefix("электроник") {}
            else if Self.words.contains(word) || things.contains(where: { word.hasPrefix($0) }) && !InstrumentRequest.isKitQualifier(word) { layer = false; bed = true }
            else if lone.contains(word), Self.words.contains(next) { layer = false; length = 2 }
            else { index += 1; continue }
            found[index] = Span(start: index, end: index + length, layer: layer, beat: beat, bed: bed)
            index += length
        }
        return found
    }

    private static func plain(_ text: String) -> String {
        guard text.count > 2 else { return text }
        var list = tokens(text)
        var changed = wrong(&list)
        changed = spelling(&list) || changed
        changed = names(&list) || changed
        changed = marks(&list) || changed
        guard changed || list.contains(where: { triggers($0.low) }) else { return text }
        changed = limits(&list) || changed
        changed = headings(&list) || changed
        changed = after(&list) || changed
        changed = before(&list) || changed
        return changed ? list.map { $0.space + $0.raw }.joined() : text
    }

    /// 84 · «Вместо нужного звука вылезали виолончель и арфа», "instead of it I got a harp and toy keys": the sentence tells what came out wrong
    /// and asks for nothing, so it goes, from "instead" to its end.
    private static func wrong(_ list: inout [Token]) -> Bool {
        guard let start = list.firstIndex(where: { ["вместо", "instead"].contains($0.low) }) else { return false }
        let end = list[start...].firstIndex { [".", ";", "!", "?", "\n"].contains($0.raw) } ?? list.endIndex
        guard list[start..<end].contains(where: { word in cameOut.contains(where: word.low.hasPrefix) || ["got", "came", "heard"].contains(word.low) }) else { return false }
        // Nothing else was said: the sentence is the request.
        guard (list[..<start] + list[end...]).filter(\.isWord).count > 1 else { return false }
        list.removeSubrange(start..<end)
        return true
    }
    static let cameOut = ["вылез", "получил", "сыграл", "играл", "звучал", "поставил", "подставил", "появил"]

    /// Any word one of the rules begins with.
    private static func triggers(_ word: String) -> Bool {
        first.contains(word) || starts.contains { word.hasPrefix($0) } || word.hasSuffix("-free") || word.hasSuffix("less")
    }
    private static let first: Set<String> = Set((without + removing).filter { !$0[0].hasSuffix("*") }.map { $0[0] }).union(nots).union(everything).union(yes).union(none).union(soloists)
        .union(["nothing", "ничего", "никого", "negative", "keep", "leave", "take", "forbidden", "banned", "нельзя", "остальное", "остальные", "only", "just", "только", "просто", "that's", "лишний", "лишняя", "лишнее", "лишние", "долой", "прочь"])
    private static let starts = (without + removing).filter { $0[0].hasSuffix("*") }.map { String($0[0].dropLast()) } + ["негатив", "запрещ"]

    /// Instruments a slip of the finger is told from, and the short and spoken forms no distance tells.
    private static let spelled = ["violin", "violins", "accordion", "saxophone", "trumpet", "clarinet", "trombone", "guitar", "handpan", "harmonica", "ukulele", "marimba", "kalimba", "xylophone", "vibraphone",
                                  "harpsichord", "mandolin", "bassoon", "tambourine", "contrabass", "скрипка", "скрипку", "скрипкой", "скрипки", "виолончель", "виолончелью", "аккордеон", "аккордеоном", "саксофон", "саксофоном", "гитара",
                                  "гитару", "гитарой", "гитары", "пианино", "фортепиано", "барабаны", "барабанов", "кларнет", "кларнетом", "флейта", "флейтой", "флейту", "хэндпан", "хэндпаном", "контрабас", "контрабасом", "тромбон",
                                  "укулеле", "калимба", "маримба", "вибрафон", "клавесин", "синтезатор", "синтезаторы"]
    private static let slips = ["flut": "flute", "фано": "фортепиано", "fluet": "flute", "celo": "cello", "chello": "cello", "paino": "piano", "pianno": "piano", "gitar": "guitar", "guitare": "guitar", "saxaphone": "saxophone", "vilon": "violin",
                                "вилончель": "виолончель", "акардеон": "аккордеон", "акардеоном": "аккордеоном", "драмашина": "драм-машина", "фортепьяно": "фортепиано", "вилончелью": "виолончелью", "скрыпка": "скрипка", "скрыпкой": "скрипкой", "фоно": "фортепиано", "синтюк": "синтезатор", "синтюки": "синтезаторы", "синтюком": "синтезатором",
                                "синтюков": "синтезаторов", "синтюками": "синтезаторами"]
    /// Words one letter away from an instrument that are none.
    private static let common: Set<String> = ["trumpets", "crumpet", "violent", "violet", "violist", "guitarra", "скрепка", "скрепку", "скрепкой", "скрепки", "гитарист", "барабан", "барабана", "барабаном", "барабаню", "барабане", "барабану"]

    /// 84 · "Violn", "accordian", «вилончель»: the instrument meant, when it is the only one a letter away and the word names nothing itself.
    private static func meant(_ word: String) -> String? {
        if let slip = slips[word] { return slip }
        guard word.count >= 5, !common.contains(word), !spelled.contains(word), word.allSatisfy(\.isLetter) else { return nil }
        let near = spelled.filter { $0.first == word.first && abs($0.count - word.count) <= 1 && isOneApart(Array($0), Array(word)) }
        guard let name = near.first, InstrumentWords.match(word, next: "") == nil, near.count == 1 || Set(near.map { $0.prefix(5) }).count == 1 else { return nil }
        return name
    }
    /// One letter more, less or other, or two that changed places.
    private static func isOneApart(_ a: [Character], _ b: [Character]) -> Bool {
        var start = 0, end = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        let left = a.count - start - end, right = b.count - start - end
        return max(left, right) == 1 || (left == 2 && right == 2 && a[start] == b[start + 1] && a[start + 1] == b[start])
    }
    private static func spelling(_ list: inout [Token]) -> Bool {
        var changed = false
        for index in list.indices where list[index].isWord {
            guard let name = meant(list[index].low) else { continue }
            list[index] = Token(name, space: list[index].space); changed = true
        }
        return changed
    }
    /// The words read as an instrument they do not spell, for the note.
    static func respelled(_ text: String) -> [(typed: String, name: String)] {
        tokens(text).filter(\.isWord).compactMap { token in meant(token.low).map { (token.raw, $0) } }
    }

    /// "Daft Punk" is house, «Кино, Виктор Цой» post-punk: the style stands in the name's place, or nothing where the words name a style of their own.
    private static func names(_ list: inout [Token]) -> Bool {
        var found: [(range: ClosedRange<Int>, style: String)] = []
        let places = list.indices.filter { list[$0].isWord }
        var number = 0
        while number < places.count {
            let ahead = places[number...].prefix(5).map { list[$0].low.replacingOccurrences(of: "-", with: " ") }
            let word = list[places[number]].raw
            if let artist = NamedMusic.artist(ahead, capital: word.first?.isUppercase == true) {
                found.append((places[number]...places[number + artist.length - 1], artist.style)); number += artist.length
            } else { number += 1 }
        }
        guard !found.isEmpty else { return false }
        var rest = list
        for name in found.reversed() { rest.replaceSubrange(name.range, with: [Token(",")]) }
        // «Кино, Виктор Цой»: the group beside its singer.
        if let place = list.firstIndex(where: { $0.raw == "Кино" }), found.contains(where: { $0.style == "post punk" }), !found.contains(where: { $0.range.contains(place) }) { list[place] = Token("музыка", space: list[place].space) }
        // "Acoustic, like Radiohead" is acoustic; "acoustic guitar, Coldplay" names a guitar.
        let isAcoustic = rest.indices.contains { ["acoustic", "акустика", "акустику", "акустически"].contains(rest[$0].low) && ($0 + 1 == rest.count || !rest[$0 + 1].isWord) }
        let own = isAcoustic || StyleBand.exact(RulesBackingComposer.positiveGenreWords(rest.map { $0.space + $0.raw }.joined())) != nil
        for name in found.reversed() { list.replaceSubrange(name.range, with: [Token(own ? "," : name.style, space: list[name.range.lowerBound].space)]) }
        return true
    }

    /// Names whose words mean something else one by one: bowls of metal are no metal, "minus one: sax" is a backing for the sax.
    private static let sayings: [(said: [String], meant: [String])] = sayingPairs.map { pair in (said: pair[0].split(separator: " ").map(String.init), meant: pair[1].split(separator: " ").map(String.init)) }
    private static let sayingPairs: [[String]] = [
        ["metal bowls", "singing bowls"], ["металлические чаши", "поющие чаши"], ["металлических чаш", "поющих чаш"], ["французский рожок", "валторна"], ["minus one :", "minus one for"], ["tubas", "tuba"],
        ["steinway grand piano", "steinway grand piano"], ["steinway grand", "steinway grand piano"], ["telecaster guitar", "electric guitar"], ["stratocaster guitar", "electric guitar"], ["telecaster", "electric guitar"], ["stratocaster", "electric guitar"],
        ["телекастер", "электрогитара"], ["стратокастер", "электрогитара"],
    ]

    /// "w/o drums", "cello/piano", "Drums ❌", "+ guitar, - piano".
    private static func marks(_ list: inout [Token]) -> Bool {
        var result: [Token] = [], changed = false, dropped = -1
        let signed = list.indices.contains { list[$0].low == "+" && $0 + 1 < list.count && list[$0 + 1].isWord }
        for index in list.indices {
            if index <= dropped { continue }
            let token = list[index], next = index + 1 < list.count ? list[index + 1] : nil
            if let phrase = sayings.first(where: { has(list, at: index, $0.said) }) {
                result += phrase.meant.enumerated().map { Token($1, space: $0 == 0 ? token.space : " ") }; changed = true; dropped = index + phrase.said.count - 1; continue
            }
            // A slash between words, "bass drum" (the kick, no bass).
            if token.low == "/", index > 0, list[index - 1].isWord, let next, next.isWord { result.append(isRefused(result) ? Token("or") : Token(",", space: "")); changed = true; continue }
            if token.low == "bass", let next, next.low == "drum", index + 2 >= list.count || !(list[index + 2].low.hasPrefix("machine") || ["and", "n"].contains(list[index + 2].low)) { result.append(Token("kick", space: token.space)); changed = true; dropped = index + 1; continue }
            if token.low == "base", index > 0, ["double", "upright", "acoustic", "slap"].contains(list[index - 1].low) { result.append(Token("bass", space: token.space)); changed = true; continue }
            if token.low == "w/o" { result.append(Token("without", space: token.space)); changed = true; continue }
            if ["-", "−", "–"].contains(token.low), signed, let next, next.isWord, !token.space.isEmpty, InstrumentRequest.names([next.low], at: 0) { result += [Token(",", space: ""), Token("no")]; changed = true; continue }
            // "Lofi -vocals", "!drums", "no-guitar".
            if ["-", "!"].contains(token.low), let next, next.isWord, next.space.isEmpty, index == 0 || !token.space.isEmpty, InstrumentRequest.names([next.low], at: 0) || InstrumentRequest.isBeatWord(next.low) || InstrumentRequest.isBassWord(next.low) || next.low.hasPrefix("vocal") {
                result.append(Token("no", space: token.space)); list[index + 1].space = " "; changed = true; continue
            }
            if token.low.hasPrefix("no-"), case let name = String(token.raw.dropFirst(3)), InstrumentRequest.names([low(name)], at: 0) || InstrumentRequest.isBeatWord(low(name)) || InstrumentRequest.isBassWord(low(name)) {
                result += [Token("no", space: token.space), Token(name), Token(",", space: "")]; changed = true; continue
            }
            // "No electric guitars, just acoustic ones".
            if token.low == "ones", index > 0, ["acoustic", "electric", "real", "nylon", "upright", "grand"].contains(list[index - 1].low),
               let noun = list[..<index].last(where: { $0.isWord && $0.low != list[index - 1].low && InstrumentRequest.names([$0.low], at: 0) }) { result.append(Token(noun.raw, space: token.space)); changed = true; continue }
            let parts = token.raw.split(separator: "/").map(String.init)
            if parts.count > 1, token.isWord, parts.allSatisfy({ part in part.contains(where: \.isLetter) && (part.count > 2 || nots.contains(low(part)) || part.lowercased() == "no") }), token.low != "w/o", !(parts.count == 2 && low(parts[0]) == "and") {
                let isRefused = isRefused(result)
                for (number, part) in parts.enumerated() { if number > 0 { result.append(isRefused && !nots.contains(low(part)) && low(part) != "no" ? Token("or") : Token(",", space: "")) }; result.append(Token(part, space: number == 0 ? token.space : " ")) }
                changed = true
                continue
            }
            result.append(token)
        }
        if changed { list = result }
        return changed
    }

    /// "No tabla/oud", "without kanun/oud/sitar": what stands before the slash is refused, and so is what follows it.
    private static func isRefused(_ list: [Token]) -> Bool {
        let words = sentence(list), clause = words.indices.reversed().prefix { !InstrumentRequest.isPunctuation(words[$0]) }
        return clause.contains { RefusedWords.refuses(words, $0) }
    }

    private static func ends(_ list: [Token], _ index: Int) -> Bool { index >= list.count || !list[index].isWord }
    private static func has(_ list: [Token], at index: Int, _ phrase: [String]) -> Bool {
        index >= 0 && index + phrase.count <= list.count && phrase.indices.allSatisfy { fits(list[index + $0].low, phrase[$0]) }
    }

    /// "Nothing but piano", "no instruments except piano", «ничего, кроме струнных» are "only"; "everything but drums", «все кроме баса» "no"; "can't live
    /// without a sax", «как же без саксофона» and "why is there no sax, add it" want it.
    private static func limits(_ list: inout [Token]) -> Bool {
        var changed = false, index = 0
        func at(_ place: Int) -> String { list.indices.contains(place) ? list[place].low : "" }
        func replace(_ range: Range<Int>, _ word: String) {
            let space = list[range.lowerBound].space
            list.replaceSubrange(range, with: word.isEmpty ? [] : [Token(word, space: space)]); changed = true
        }
        let adds = list.contains { token in adding.contains { token.low.hasPrefix($0) } }
        while index < list.count {
            let word = list[index].low
            defer { index += 1 }
            // Two fields: "only" in the first, the instrument in the second.
            if ["only", "just", "только", "no", "without", "без"].contains(word), at(index + 1) == "\n", index + 2 < list.count, list[index + 2].isWord { list[index + 2].space = " "; replace((index + 1)..<(index + 2), ""); continue }
            // "Nothing electronic", «ничего электронного»: no synthesizers.
            if ["nothing", "ничего"].contains(word), ["electronic", "synthetic", "электронн", "синтетич"].contains(where: { at(index + 1).hasPrefix($0) }) {
                list.replaceSubrange(index...(index + 1), with: [Token("no", space: list[index].space), Token("synths"), Token(",", space: "")]); changed = true; continue
            }
            // "Nothing else but a harp", «без ничего кроме пианино», «больше ничего, кроме рояля, не надо».
            let empty = ["nothing", "ничего", "никого"].contains(word), bare = ["no", "without", "никаких"].contains(word)
            if empty || bare {
                var next = index + 1
                while ["else", "other", "more", "больше", "другого", "лишнего", "любых", "any", "anything", "других", "instruments", "instrument", "sounds", "инструментов", "at", "all"].contains(at(next)), next < index + 4 { next += 1 }
                let named = empty || (index + 1..<max(index + 1, next)).contains { at($0).hasPrefix("instr") || at($0) == "anything" || at($0) == "sounds" || at($0).hasPrefix("инстр") }
                let comma = at(next) == "," ? next + 1 : next
                if named, ["but", "except", "кроме", "besides", "save"].contains(at(comma)) {
                    var end = comma + 1
                    if at(end) == "for" { end += 1 }
                    while ["the", "a", "an"].contains(at(end)) { end += 1 }
                    let start = ["без", "больше", "и"].contains(at(index - 1)) ? index - 1 : index
                    replace(start..<end, "only")
                    if let not = (start + 1..<min(list.count, start + 7)).first(where: { ["не"].contains(at($0)) }), using.contains(at(not + 1)) { replace(not..<(not + 2), "") }
                    index = start
                    continue
                }
                // "Strings and nothing else", «рояль и больше ничего», "violin and piano, no one else".
                let tail = empty ? next : has(list, at: index, ["no", "one", "else"]) ? index + 3 : ["no more", "no other instruments", "никаких других инструментов"].map { $0.split(separator: " ").map(String.init) }.first { has(list, at: index, $0) }.map { index + $0.count }
                if let tail, ends(list, tail), index > 0, next > index + 1 || at(index - 1) == "больше" || !empty || ["and", "и"].contains(at(index - 1)) {
                    var start = index
                    while start > 0, ["больше", "и", "and", ",", "\n", "."].contains(at(start - 1)) { start -= 1 }
                    if start > 0 { replace(start..<tail, "only"); list[start].space = " "; index = start; continue }
                }
            }
            // «Рояль, и только», «струнные и все», "and that's it".
            if ["и", "and"].contains(word), index > 0, let tail = [["только"], ["все"], ["that's", "it"], ["that's", "all"], ["no", "more"]].first(where: { has(list, at: index + 1, $0) }).map({ index + 1 + $0.count }), ends(list, tail) {
                let start = at(index - 1) == "," ? index - 1 : index
                replace(start..<tail, "only"); list[start].space = " "; index = start; continue
            }
            // «Остальное убрать», «остальные инструменты не нужны:».
            if ["остальное", "остальные", "others"].contains(word) {
                var next = index + 1
                if at(next).hasPrefix("инструмент") { next += 1 }
                let tail = ["убрать", "убери", "выключи", "выключить", "отключить"].contains(at(next)) ? next + 1 : at(next) == "не" && using.contains(at(next + 1)) ? next + 2 : 0
                if tail > 0 { let start = index > 0 && at(index - 1) == "," ? index - 1 : index, end = at(tail) == ":" ? tail + 1 : tail; replace(start..<end, "only"); list[start].space = " "; index = start; continue }
            }
            // "Sax and nothing but sax".
            if word == "only", index > 1, ["and", "и", ","].contains(at(index - 1)), at(index - 2) == at(index + 1), at(index - 2).first?.isLetter == true { list[index].space = list[index - 2].space; replace((index - 2)..<index, ""); index -= 2; continue }
            if soloists.contains(word), !ends(list, index + 1) { replace(index..<(index + 1), "only"); continue }
            // «Просто пианино», «просто бит»: that, and nothing else in the sentence.
            if word == "просто", index == 0 || ends(list, index - 1) {
                let found = spans(list.map(\.low))
                var place = index + 1
                while let span = found[place], span.layer { place = span.end; if ["и", ","].contains(at(place)), found[place + 1] != nil { place += 1 } }
                if place > index + 1, !(index + 1..<list.count).contains(where: { list[$0].isWord && $0 >= place }) { replace(index..<(index + 1), "только"); continue }
            }
            // "Everything but drums", «все, кроме баса», «что угодно, только не скрипка».
            if everything.contains(word) {
                let next = at(index + 1) == "," ? index + 2 : index + 1
                var start = ["что", "and"].contains(at(index - 1)) ? index - 1 : index
                // "Remove everything but the piano" keeps it, and only it.
                if start > 0, let removal = (max(0, start - 2)..<start).first(where: { place in refusal(list, at: place).map { $0.removal && place + $0.length == start } == true }),
                   ["but", "except", "besides", "кроме"].contains(at(next)) { start = removal; replace(start..<(at(next + 1) == "for" ? next + 2 : next + 1), "only"); index = start; continue }
                if ["but", "except", "besides", "кроме"].contains(at(next)) { replace(start..<(at(next + 1) == "for" ? next + 2 : next + 1), "no"); index = start; continue }
                if at(next) == "только", at(next + 1) == "не" { replace(start..<(next + 2), "no"); index = start; continue }
            }
            // A refusal that asks for the thing.
            if ["without", "w/o", "без"].contains(word) {
                let before = (1...5).map { at(index - $0) }.prefix { $0.first?.isLetter == true }
                let after = (2...4).filter { place in (1..<place).allSatisfy { at(index + $0).first?.isLetter == true } }
                let needed = before.contains { ["can't", "cannot", "couldn't", "nothing", "куда", "нельзя", "никуда", "никак", "never", "не"].contains($0) && ($0 != "не" || at(index - 1).hasPrefix("обой") || ["могу", "можем"].contains(at(index - 1))) }
                    || (before.first == "как" || (before.first == "же" && before.dropFirst().first == "как"))
                    || (word == "без" && after.contains { place in ["никак", "никуда", "нельзя"].contains(at(index + place)) || (at(index + place) == "не" && (at(index + place + 1) == "то" || at(index + place + 1).hasPrefix("обой"))) })
                if needed { replace(index..<(index + 1), word == "без" ? "с" : "with"); continue }
            }
            if word == "not", at(index - 1) == "why" { replace(index..<(index + 1), ""); index -= 1; continue }
            if word == "no", adds, ["is", "are", "there's"].contains(at(index - 1)) || at(index - 2) == "is" || at(index - 1) == "there" { replace(index..<(index + 1), ""); index -= 1; continue }
            if word == "не", ["бойся", "бойтесь", "стесняйся"].contains(at(index + 1)) { replace(index..<(index + 2), ""); index -= 1; continue }
        }
        return changed
    }

    /// Where a refusal begins at `index`: how many words say it. `removal`: an order to take something out.
    private static func refusal(_ list: [Token], at index: Int) -> (length: Int, removal: Bool)? {
        func at(_ place: Int) -> String { list.indices.contains(place) ? list[place].low : "" }
        guard list[index].isWord else { return nil }
        if let found = without.first(where: { has(list, at: index, $0) }) {
            // "Music minus one" is a backing.
            if ["minus", "минус"].contains(found[0]), at(index + 1) == "one" || ["для", "под", "for", "без"].contains(at(index + 1)) { return nil }
            if found == ["never"] || found == ["хватит"], ends(list, index + 1) { return nil }
            return (found.count, false)
        }
        if nots.contains(at(index)) || (at(index) == "do" && at(index + 1) == "not") {
            var next = index + (at(index) == "do" ? 2 : 1)
            let start = next
            while using.contains(at(next)), next < index + 6 { next += 1 }
            guard next > start else { return nil }
            return (next - index, false)
        }
        if let found = removing.first(where: { has(list, at: index, $0) }) {
            let before = at(index - 1), earlier = at(index - 2)
            guard !nots.contains(before), !nots.contains(earlier), before != "to" || earlier != "nothing" else { return nil }   // "nothing to lose"
            // "Drop the beat", "the drop": a verb stands at the start of its clause.
            if ["drop", "cut", "lose", "mute", "skip", "kill"].contains(found[0]), index > 0, list[index - 1].isWord, !["and", "but", "please", "then", "also", "just", "to", "you", "could", "can", "completely", "let's"].contains(before) { return nil }
            if found[0].hasPrefix("drop") { let thing = ["the", "that"].contains(at(index + 1)) ? at(index + 2) : at(index + 1); if thing.hasPrefix("beat") || thing.hasPrefix("bass") || thing == "in" { return nil } }
            return (found.count, true)
        }
        return nil
    }

    /// "Negative prompt: drums, synths.", «Исключить: пианино», "Avoid: piano", "No:" over a list with bullets: every item is refused.
    private static func headings(_ list: inout [Token]) -> Bool {
        var changed = false, index = 0
        func at(_ place: Int) -> String { list.indices.contains(place) ? list[place].low : "" }
        while index < list.count {
            guard at(index) == ":" else { index += 1; continue }
            var start = index
            while start > 0, list[start - 1].isWord, index - start < 5 { start -= 1 }
            // "Guitar: clean electric" is a clean electric guitar.
            if start == index - 1, at(start) == "guitar" || at(start) == "гитара" {
                var end = index + 1
                while end < list.count, ["clean", "electric", "acoustic", "distorted", "nylon", "steel", "string"].contains(at(end)) || ["чист", "электр", "акуст", "дисторш"].contains(where: at(end).hasPrefix) { end += 1 }
                if end > index + 1, ends(list, end) {
                    var made = Array(list[(index + 1)..<end]) + [Token(list[start].raw)]
                    made[0].space = list[start].space
                    list.replaceSubrange(start..<end, with: made); changed = true; index = end; continue
                }
            }
            guard start < index, isRefusing(list, start..<index) else { index += 1; continue }
            // The items: up to a full stop, a line that begins no bullet, or the next label.
            var items: [[Token]] = [], item: [Token] = [], place = index + 1, end = index + 1
            // Items each on a line of its own go on to an empty line, also without bullets.
            let lines = at(index + 1) == "\n" && index + 2 < list.count && list[index + 2].isWord
            func close() { if item.contains(where: \.isWord) { items.append(item) }; item = [] }
            while place < list.count {
                let word = at(place)
                if [".", ";", "!", "?"].contains(word) { break }
                if word == "\n" {
                    let next = place + 1
                    let bullet = ["-", "•", "*", "–", "—"].contains(at(next)) || (Int(at(next)) != nil && [".", ")"].contains(at(next + 1)))
                    guard bullet || (items.isEmpty && !item.contains(where: \.isWord)) || (lines && next < list.count && list[next].isWord && !(next..<list.count).prefix(while: { list[$0].raw != "\n" }).contains { [",", ":"].contains(at($0)) }) else { break }
                    close(); place += bullet ? 2 : 1; end = place
                    continue
                }
                if word == ":" { item = []; break }
                if word == "," || ["and", "or", "и", "или", "nor", "ни"].contains(word) { close(); end = place + 1; place += 1; continue }
                item.append(list[place]); place += 1
                if at(place) != ":" { end = place }
            }
            // The words before the next colon are its label.
            if at(place) == ":" { var label = place; while label > index + 1, list[label - 1].isWord { label -= 1 }; end = label } else { end = place }
            close()
            guard !items.isEmpty else { index += 1; continue }
            var made: [Token] = []
            for item in items {
                if !made.isEmpty { made.append(Token(",", space: "")) }
                let words = item.filter(\.isWord)
                if refusal(words, at: 0) == nil { made.append(Token("no", space: made.isEmpty ? list[start].space : " ")) }
                made += spaced(words[...])
            }
            if at(end) != ".", at(end) != ";" { made.append(Token(",", space: "")) }
            list.replaceSubrange(start..<end, with: made)
            changed = true
            index = start + made.count
        }
        return changed
    }
    private static func isRefusing(_ list: [Token], _ range: Range<Int>) -> Bool {
        let words = list[range].map(\.low)
        if words[0].hasPrefix("negativ") || words[0].hasPrefix("негатив") || words[0].hasPrefix("запрещ") || words[0] == "нельзя" || words[0] == "excluded" || words == ["not"] { return true }
        if ["not", "не"].contains(words[0]), words.count == 2, words[1].hasPrefix("instrument") || words[1].hasPrefix("инструмент") { return true }
        if words.count > 1, words[0] == "must" || words[0] == "should", words[1] == "not" { return true }
        guard let found = refusal(list, at: range.lowerBound), words != ["минус"], words != ["minus"] else { return false }   // «Минус: хэндпан, флейта» is a backing track
        return range.lowerBound + found.length == range.upperBound || (words.last == "use" || words.last == "include")
    }

    /// The words with a space before the first: a "no" stands there now.
    private static func spaced(_ words: ArraySlice<Token>) -> [Token] {
        var words = Array(words)
        if words.first?.space.isEmpty == true { words[0].space = " " }
        return words
    }

    /// Refusals after the thing: "Piano: none", «пианино — нет», "drums off", «бас и барабаны не нужны», "the piano is banned", "piano-free".
    private static func after(_ list: inout [Token]) -> Bool {
        var changed = false
        var spans = spans(list.map(\.low)), index = 0
        func at(_ place: Int) -> String { list.indices.contains(place) ? list[place].low : "" }
        let adds = list.contains { token in adding.contains { token.low.hasPrefix($0) } }
        while index < list.count {
            // "Piano-free", "guitarless", "bassless" ("drumless" the drums' reader knows).
            let word = at(index)
            if let stem = word.hasSuffix("-free") ? word.dropLast(5) : word.hasSuffix("less") ? word.dropLast(4) : nil, stem.count > 2, InstrumentRequest.names([String(stem)], at: 0) || InstrumentRequest.isBassWord(String(stem)) || InstrumentRequest.isSynthWord(String(stem)) {
                list.replaceSubrange(index...index, with: [Token("no", space: list[index].space), Token(String(stem)), Token(",", space: "")])
                changed = true; spans = Self.spans(list.map(\.low)); index += 3
                continue
            }
            guard let span = spans[index] else { index += 1; continue }
            var next = span.end, label = false, comma = false
            if [":", "-", "—", "–", "=", "?"].contains(at(next)) { next += 1; label = true } else if at(next) == "," { next += 1; comma = true }
            let word1 = at(next), word2 = at(next + 1), word3 = at(next + 2)
            func closes(_ place: Int) -> Bool { ends(list, place) || ["but", "and", "а", "но", "и", "only", "just"].contains(at(place)) || spans[place] != nil && label }
            var tail: Int?, wanted = false, plural = false
            if yes.contains(word1), !comma, closes(next + 1) || ["✅", "✔", "✓"].contains(word1) { tail = next + 1; wanted = true }
            else if none.contains(word1), !comma, closes(next + 1) || ["❌", "✖", "✗"].contains(word1), !(["нет", "нету", "no", "none"].contains(word1) && !label && index > 0 && nots.contains(at(index - 1))) { tail = next + 1; wanted = adds && ["нет", "нету"].contains(word1) }
            else if !comma || word1 == "не" {
                if ["is", "are"].contains(word1), ["forbidden", "banned", "unwanted", "out"].contains(word2) || (word2 == "not" && ["allowed", "welcome", "needed", "wanted"].contains(word3)) { tail = next + (word2 == "not" ? 3 : 2); plural = word1 == "are" }
                else if ["лишний", "лишняя", "лишнее", "лишние", "долой", "прочь", "запрещен", "запрещены", "запрещена"].contains(word1) || (word1.hasPrefix("надоел") && closes(next + 1)) { tail = next + 1; plural = word1.hasSuffix("е") }
                else if ["убрать", "убери", "уберите", "исключить", "исключи", "выкинь", "выкинуть", "отключи", "отключить", "выключи", "выключить", "удали", "удалить"].contains(word1), closes(next + 1), !comma { tail = next + 1; plural = true }
                else if word1 == "быть" && word2 == "не" && word3.hasPrefix("должн") { tail = next + 3; plural = true }
                else if word1 == "не" || word1 == "not", !["ть", "ти", "ться", "чь"].contains(where: { word3.hasSuffix($0) }) || word2.hasPrefix("должн") {
                    if ["нужен", "нужна", "нужно", "нужны", "надо", "needed", "wanted", "хочу"].contains(word2) { tail = next + 2; plural = ["нужны", "надо", "нужно", "needed"].contains(word2) }
                    else if ["играет", "играют", "подходит", "подходят", "использовать", "добавлять", "ставить", "включать", "нравится", "нравятся"].contains(word2) { tail = next + 2; plural = !word2.hasSuffix("т") || word2.hasSuffix("ют") || word2.hasSuffix("ят") }
                    else if word2.hasPrefix("должн"), word3 == "быть", closes(next + 3) || !at(next + 3).hasSuffix("ми") { tail = next + 3; plural = true }   // «не должны быть громкими»
                    if comma, tail != nil, !closes(tail!) { tail = nil }
                }
            }
            if word1 == "off", at(index).hasPrefix("kick") { tail = nil }   // "the beat kicks off"
            guard let tail else { index = span.end; continue }
            // `RefusedWords` reads this wording itself, and knows more of the sentence ("the drums don't play" in an edit is a complaint).
            if !wanted, RefusedWords.place(sentence(list), at: span.start) != nil { index = span.end; continue }
            // «Бас и барабаны не нужны»: every item joined to the last one.
            var start = span.start, items = [span]
            if plural, !wanted { while start >= 2, ["и", "and", "или", "or", "ни"].contains(at(start - 1)), let more = spans.values.first(where: { $0.end == start - 1 }) { items.insert(more, at: 0); start = more.start } }
            while start > 0, ["the", "a", "any"].contains(at(start - 1)) { start -= 1 }
            var made: [Token] = []
            // A refusal that stands there already keeps its own words.
            let refused = start > 0 && nots.union(["no", "without", "без"]).contains(at(start - 1))
            for item in items {
                if !made.isEmpty { made.append(Token(",", space: "")) }
                if !wanted, !refused { made.append(Token("no")) }
                made += spaced(list[item.start..<item.end])
            }
            made[0].space = list[start].space
            let end = at(tail) == "," ? tail + 1 : tail
            if end > tail || !places.contains(at(end)) { made.append(Token(",", space: "")) }
            list.replaceSubrange(start..<end, with: made)
            changed = true
            spans = Self.spans(list.map(\.low))
            index = start + made.count
        }
        return changed
    }

    /// The words as `RefusedWords` takes them: a line ends a sentence.
    private static func sentence(_ list: [Token]) -> [String] { list.map { $0.raw == "\n" ? "." : $0.low } }

    /// «Гитара без дисторшна и пианино» wants the piano: the first is how the guitar sounds.
    private static func isDrive(_ word: String) -> Bool { ["дисторш", "овердрайв", "перегруз"].contains { word.hasPrefix($0) } }

    /// Refusals before the thing, and how far they go.
    private static func before(_ list: inout [Token]) -> Bool {
        var changed = false, index = 0
        var words = list.map(\.low), spans = spans(words)
        func at(_ place: Int) -> String { words.indices.contains(place) ? words[place] : "" }
        /// The noun phrase that begins at `start`: small words, up to two describing ones, and the thing.
        func item(_ start: Int) -> (words: Range<Int>, span: Span)? {
            var place = start, described = 0
            while fillers.contains(at(place)) { place += 1 }
            let first = place
            while place < words.count {
                if let span = spans[place] { return (first..<span.end, span) }
                guard list[place].isWord, described < 2, !InstrumentRequest.breaks.contains(at(place)), !InstrumentRequest.asksAfterAll.contains(at(place)), !places.contains(at(place)), !nots.contains(at(place)) else { return nil }
                described += 1; place += 1
            }
            return nil
        }
        while index < list.count {
            // "Not a sad piano", «не громкое пианино» want one, played another way (the drums' reader knows "not loud").
            if ["not", "не"].contains(at(index)) {
                var next = index + 1
                while ["a", "an", "the"].contains(at(next)) { next += 1 }
                if character.contains(where: { at(next).hasPrefix($0) }), let span = spans[next + 1], !span.beat, !(at(span.end) == "," && at(span.end + 1) == "а") {   // «не громкая скрипка, а флейта»
                    list.removeSubrange(index...next); words = list.map(\.low); spans = Self.spans(words); changed = true
                    continue
                }
            }
            // "Leave the piano out", "keep the drums out".
            if ["leave", "keep", "take", "leaving", "keeping"].contains(at(index)), let thing = item(index + 1), at(thing.words.upperBound) == "out", RefusedWords.place(sentence(list), at: thing.span.start) == nil, !nots.contains(at(index - 1)) {
                list.replaceSubrange(index...thing.words.upperBound, with: [Token("no", space: list[index].space)] + list[thing.words] + [Token(",", space: "")])
                words = list.map(\.low); spans = Self.spans(words); changed = true
                index += thing.words.count + 2
                continue
            }
            guard let found = refusal(list, at: index), let thing = item(index + found.length) else { index += 1; continue }
            // A refusing word `RefusedWords` knows, and what it says of the thing after it: it reads the lists too, by their verbs and cases.
            let read = sentence(list), isRead = (index..<(index + found.length)).contains { RefusedWords.refuses(read, $0) || RefusedWords.omits(read, $0) }
            if isRead, thing.span.layer, RefusedWords.place(read, at: thing.span.start) == nil { index = thing.words.upperBound; continue }
            var items = [thing], end = thing.words.upperBound
            // The list: "piano, guitar, strings", "bass, drums or piano".
            var place = end, closed = false, joined = false, further = [thing]
            while place < words.count {
                var next = place
                let comma = at(next) == ","
                if comma { next += 1 }
                let joint = ["or", "nor", "and", "и", "или", "ни"].contains(at(next))
                if joint { next += 1 }
                guard comma || joint, let more = item(next), refusal(list, at: next) == nil else { break }
                further.append(more); place = more.words.upperBound
                if joint {
                    let join = at(next - 1), genitive = join == "и" && ["без", "безо", "кроме"].contains(at(index)) && !isDrive(at(thing.span.start)) && further.dropFirst().allSatisfy { InstrumentRequest.isGenitive(at($0.span.start), joined: true) && !words[$0.words].contains("соло") }   // «без баса и соло пианино» wants a piano
                    if ["or", "nor", "или", "ни"].contains(join) || genitive { items = further; end = place; joined = true }
                    else if ["без", "безо"].contains(at(index)) || (join == "и") { break }
                }
            }
            if !joined, further.count > 1 {
                // It ends with a colon or a dash and what plays comes after ("without piano, guitar, strings: handpan and flute").
                closed = [":", "—", "–", "-"].contains(at(place)) && item(place + 1) != nil
                // "Without drums, bass and synths": nothing in the list could be what plays.
                let bed = at(index) != "no" && !found.removal && further.allSatisfy { $0.span.bed && $0.words.count == $0.span.end - $0.span.start } && (ends(list, place) && at(place) != ",") && !(further.count == 2 && at(index) == "без")
                if closed || bed { items = further; end = place }
            }
            // "No synth or electronic drums": two kinds of drums, and the synthesizers stay.
            if items.count == 2, items[1].span.beat, InstrumentRequest.isKitQualifier(at(items[1].words.lowerBound)), items[0].words.allSatisfy({ InstrumentRequest.isKitQualifier(words[$0]) }) { index = end; continue }
            if isRead, items.allSatisfy({ item in !item.span.layer || RefusedWords.place(read, at: item.span.start) != nil }) { index = end; continue }
            let next = at(end), last = items[items.count - 1].span
            // Where a part of the song is named, only the drums' reader can follow.
            if found.removal || !InstrumentRequest.negations.contains(at(index)), !last.beat, last.layer, let part = PartWords.found(Array(words[end...].prefix { ![".", ",", ";", "\n"].contains($0) })).first, part.range.lowerBound < 5 { index = end; continue }
            let style = !next.isEmpty && list[end].isWord && spans[end] == nil && (RulesBackingComposer.styleGenre(next) != nil || StyleBand.style(next) != nil)
            // "No bass piano", «без барабанов рояль»: a bass, drums or synths say nothing about the instrument after them ("no synth strings" does).
            let apart = last.layer && last.bed && thing.words.count == last.end - last.start && items.count == 1 && spans[end].map { !$0.bed && $0.layer } == true && !["synth", "synthesizer"].contains(at(last.start))
            let stops = apart || !last.layer && !next.isEmpty && list[end].isWord && !["or", "nor", "and", "или", "и", "ни"].contains(next) && !(next == "out" && at(end - 1) == "fade") && spans[end]?.layer != false
            // The old wording of one refused thing stays as it is.
            let own = found.length == 1 && InstrumentRequest.negations.contains(at(index)), known = items.count == 1 && own && words[(index + 1)..<thing.words.lowerBound].allSatisfy { ["a", "an", "the", "any"].contains($0) }
            if known, !style, !stops { index = end; continue }
            var made: [Token] = []
            for item in items {
                if !made.isEmpty { made.append(Token(",", space: "")) }
                made.append(own && items.count == 1 ? list[index] : Token("no"))
                made += spaced(list[item.words])
            }
            made[0].space = list[index].space
            if items.count > 1 || style || stops || (!places.contains(next) && !next.isEmpty && list[end].isWord && !InstrumentRequest.breaks.contains(next) && !["or", "nor", "или", "ни"].contains(next) && spans[end] == nil && found.removal) {
                if next == ":" || next == "," { end += 1 }
                if ![".", ";", "\n", "!", "?"].contains(at(end)) || next == ":" { made.append(Token(",", space: "")) }
            }
            list.replaceSubrange(index..<end, with: made)
            words = list.map(\.low); spans = Self.spans(words); changed = true
            index += made.count
        }
        return changed
    }
}

/// 84 · What a request was read as, kept with the catalog it was read with: the composer asks the same words dozens of times for one song.
final class WordsStore<Value: Sendable>: @unchecked Sendable {
    private struct Key: Hashable { var text: String, catalog: UUID }
    private let lock = NSLock()
    private var known: [Key: Value] = [:]

    /// `also`: other wordings that read the same.
    func read(_ text: String, _ make: () -> (Value, also: [String])) -> Value {
        let catalog = InstrumentCatalog.current.stamp
        if let value = lock.withLock({ known[Key(text: text, catalog: catalog)] }) { return value }
        let (value, others) = make()
        lock.withLock {
            if known.count > 127 { known.removeAll() }
            for text in [text] + others { known[Key(text: text, catalog: catalog)] = value }
        }
        return value
    }
}
