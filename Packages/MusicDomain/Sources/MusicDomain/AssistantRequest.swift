import Foundation

// MARK: - 84 · What a request typed to the Assistant is about

/// A request read as a sentence: its verb, the noun it asks for ("make a slow and sad | song | about rain") and the words before and after that
/// noun. A whole piece of music is a new song. A line, a part or a quality of a song ("a bass line", «концовку песни», "a key change") is the open
/// one, and so is a piece with a place in it ("a beat for the chorus"), with a word that points at it ("this track") or with a comparison ("louder").
struct AssistantRequest {
    /// A word in lower case, as it was typed (a capital letter tells a name), and whether a comma stands before it.
    struct Word { var word: String, typed: String, comma = false }
    enum Verb { case write, make, wish, edit, none }
    enum Noun { case piece, backing, beat, style, something, inside }
    /// 84: words about what plays: "Nice track!", or a change after them ("Great song, less bass", «Скучный трек. Добавь струнные»).
    enum Remark { case none, praise, change }

    private(set) var verb = Verb.none
    private(set) var noun: Noun?
    private(set) var remark = Remark.none
    private var russian = false, fromScratch = false, restarts = false, starts = false, waits = false, wished = false, placed = false, head = ""
    /// What follows the verb, and its words before and after the noun (up to the next comma).
    private var words: ArraySlice<Word> = [], sentence: ArraySlice<Word> = [], before: ArraySlice<Word> = [], after: ArraySlice<Word> = []

    /// The first sentence that asks for something counts: "Dark and slow. Make a techno track."
    init(_ typed: String) {
        let (text, restarts) = Self.newStart(Self.plainNewSong(typed) ?? typed)
        self.restarts = restarts
        let sentences = Self.sentences(text)
        for (index, sentence) in sentences.enumerated() {
            waits = false
            let start = sentence.prefix { token in Self.polite.contains(token.word) }.map(\.word)
            wished = start.contains(where: { word in word.hasPrefix("хотел") }) || (start.contains("like") && (start.contains("would") || start.contains("d")))
            self.sentence = sentence.dropFirst(start.count)
            // 84: "how about a waltz", «как насчёт нового трека» is a wish.
            let opening = self.sentence.prefix(2).map(\.word)
            if [["how", "about"], ["what", "about"], ["как", "насчет"]].contains(opening) { (self.sentence, wished) = (self.sentence.dropFirst(2), true) }
            read(self.sentence)
            if !waits, verb != .none || noun != nil {
                remark = readRemark(Self.clauses(self.sentence).dropFirst() + sentences[(index + 1)...])
                break
            }
        }
        let plain = sentences.joined().map(\.word).joined(separator: " ")
        fromScratch = plain.contains("from scratch") || plain.contains("с нуля")
    }

    // MARK: Whole requests for a new song

    /// 85 · Requests that were taken for a change of the open song: "a jazz cover of Hallelujah", "a 32 bar loop of deep house", «песня без барабанов до
    /// припева», "a song without drums before the chorus". Each pattern has to fit the whole request, from the first word to the last; one word more
    /// ("a cover of the chorus", "a loop of house under my guitar", «…, бас не трогай») and it is read as before.
    private static func plainNewSong(_ typed: String) -> String? {
        let text = typed.replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
        guard text.count < 160, let start = text.range(of: #"^(?:(?:please|can you|could you|пожалуйста)\s+)*(?:(?:make|do|create|write|compose|record|play|i want|i need|give me|сделай|создай|напиши|сочини|запиши|сыграй|хочу)\s+(?:(?:me|us|мне|нам)\s+)?(?:please\s+|пожалуйста\s+)?)?"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let asked = !start.isEmpty
        var body = String(text[start.upperBound...]), settings: Substring = ""
        // What follows the first comma may only be a tempo, a key or a style.
        if let comma = body.firstIndex(of: ","), !body[..<comma].contains(where: { mark in "«“\"".contains(mark) }) || body[..<comma].contains(where: { mark in "»”".contains(mark) }) {
            settings = body[body.index(after: comma)...]; body = String(body[..<comma])
        }
        guard sentences(body).count == 1 || body.contains("«") || body.contains("\""), isSettings(settings) else { return nil }
        guard isCover(body, shouted: text == text.uppercased()) || (asked && isStyleLoop(body)) || (!["play", "сыграй"].contains { word in text[start].lowercased().contains(word) } && isHeldBack(body, asked: asked)) else { return nil }
        return body.unicodeScalars.contains { scalar in (0x400...0x4FF).contains(scalar.value) } && body.range(of: "cover", options: .caseInsensitive) == nil ? "напиши новую песню" : "write a new song"
    }

    private static func groups(_ pattern: String, _ text: String) -> [String]? {
        guard let match = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$", options: .caseInsensitive).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in Range(match.range(at: index), in: text).map { range in String(text[range]) } ?? "" }
    }
    private static func tokens(_ text: some StringProtocol) -> [Word] { sentences(String(text)).flatMap { sentence in Array(sentence) } }
    /// A word for something that is in a song: a part, a line, an instrument, the song itself.
    private static func isOfASong(_ word: String) -> Bool { own.contains(word) || isPart(word) || noun(word) != nil || isInstrument(word) }

    private static func isSettings(_ text: Substring) -> Bool {
        let list = tokens(text)
        guard list.contains(where: { token in Self.verb(token.word) != .none || isInstrument(token.word) || noun(token.word) != nil }) == false else { return list.isEmpty }
        let plain: Set<String> = ["bpm", "бпм", "tempo", "темп", "at", "in", "a", "style", "of", "the", "key", "в", "минуту", "стиле", "тональность", "minor", "major", "минор", "мажор", "миноре", "мажоре", "sharp", "flat", "диез", "бемоль"]
        return list.allSatisfy { token in plain.contains(token.word) || token.word.first?.isNumber == true || token.word.hasPrefix("удар") || isStyle(token.word) || NamedKey.first(in: token.typed + " minor") != nil || NamedKey.first(in: token.typed) != nil }
    }

    /// "Jazz cover of Hallelujah", "cover of the song Hallelujah", «кавер на Metallica», «кавер на песню «Кукушка»». A title has a capital or quotes;
    /// a part, a line, an instrument, a key or a take is none, whatever its first letter.
    private static func isCover(_ body: String, shouted: Bool) -> Bool {
        guard let found = groups(#"(?:an?\s+)?((?:[\p{L}-]+\s+){0,3}?)(?:cover(?: version)?\s+of|кавер(?:\s+на|[- ]верси[яю](?:\s+на)?))\s+((?:the\s+)?(?:song|track|tune|hit|песню|трек|хит)\s+)?(\S.*)"#, body) else { return false }
        // Only a style or how it sounds may stand before it: "I'm doing a cover of …", «делаю кавер на …» tell what the open song is.
        let telling: Set<String> = ["a", "an", "i", "im", "we", "you", "it", "its", "s", "m", "as", "like", "me", "my", "did", "made"]
        guard !tokens(found[0]).contains(where: { token in
            let cyrillic = token.word.unicodeScalars.contains { scalar in (0x400...0x4FF).contains(scalar.value) }
            return isOfASong(token.word) || Self.verb(token.word) != .none || telling.contains(token.word) || (token.word.hasSuffix("ing") && token.word != "swing") || (cyrillic && !isAdjective(token.word) && !isStyle(token.word) && RulesBackingComposer.styleGenre(token.word) == nil)
        }) else { return false }
        if let mark = found[2].first, "«“\"".contains(mark) { return true }
        guard !shouted else { return false }
        var title = tokens(found[2])[...]
        if title.first?.word == "the" { title = title.dropFirst() }
        guard let first = title.first, first.typed.first?.isUppercase == true, first.typed.count > 1, !isOfASong(first.word), !isCount(first.word), !prepositions.contains(first.word), NamedKey.first(in: found[2]) == nil || title.count > 3 else { return false }
        let taken = ["what", "everything", "something", "mine", "ours", "take", "recording", "original", "riff", "part", "bpm", "то", "нее", "него", "себя", "запис", "дубл", "оригинал", "исходник", "наброс", "черновик", "импровиз", "бпм"]
        return !taken.contains(where: first.word.hasPrefix) && !title.dropFirst().contains { token in own.subtracting(["the", "all", "every", "все", "it", "my"]).contains(token.word) }
    }

    /// "A 32 bar loop of deep house", "a 32 bar deep house loop", «луп в стиле хаус», «луп дип-хауса на 32 такта»: nothing but the style.
    private static func isStyleLoop(_ body: String) -> Bool {
        let bars = #"\d{1,3}[ -](?:bars?|measures?)[ -](?:long\s+)?"#
        guard let style = [#"(?:an?\s+)?(?:"# + bars + #")?loop\s+of\s+(.+)"#, #"(?:an?\s+)?"# + bars + #"(.+)\s+loop"#,
                           #"(?:\d{1,3}[ -]?тактов\p{L}+\s+)?(?:луп|петлю)\s+(?:в стиле\s+)?(.+?)(?:\s+на\s+\d{1,3}\s+такт(?:а|ов)?)?"#].lazy.compactMap({ pattern in groups(pattern, body) }).first?.first else { return false }
        let list = tokens(style)
        guard (1...4).contains(list.count), !list.contains(where: { token in isOfASong(token.word) || prepositions.contains(token.word) || isCount(token.word) || Self.verb(token.word) != .none }) else { return false }
        // The style ends it ("deep house", "lofi hip hop"); "a reggae skank" is something in a song.
        func names(_ words: String) -> Bool { isStyle(words) || RulesBackingComposer.styleGenre(words) != nil }
        let pair = list.suffix(2).map(\.word)
        return names(pair[pair.count - 1]) || (pair.count == 2 && !names(pair[0]) && names(pair.joined(separator: " ")))
    }

    /// «Песня без барабанов до припева», "a song without drums before the chorus": how a new song builds up. «Сделай песню без барабанов» may be the open one.
    private static func isHeldBack(_ body: String, asked: Bool) -> Bool {
        let english = groups(#"an?\s+(?:[\p{L}-]+\s+){0,2}song\s+(?:without|with no)\s+(.+)\s+before\s+the\s+((?:[\p{L}-]+\s+)?[\p{L}-]+)"#, body)
        guard let found = english ?? groups(asked ? #"(?:(?:[\p{L}-]+(?:ую|юю)\s+){0,2}песню|(?:[\p{L}-]+(?:ый|ий|ой)\s+){1,2}трек)\s+без\s+(.+)\s+до\s+((?:[\p{L}-]+\s+)?[\p{L}-]+)"# : #"песня\s+без\s+(.+)\s+до\s+((?:[\p{L}-]+\s+)?[\p{L}-]+)"#, body) else { return false }
        let missing = tokens(found[0]), part = tokens(found[1])
        guard (1...4).contains(missing.count), missing.allSatisfy({ token in ["и", "and", "or"].contains(token.word) || (!own.contains(token.word) && (isInstrument(token.word) || (noun(token.word) == .inside && !isPart(token.word)))) }),
              !missing.contains(where: { token in ["вокал", "голос", "vocal", "voice", "измен", "пауз", "переход"].contains(where: token.word.hasPrefix) }), let last = part.last, !tokens(body).contains(where: { token in own.contains(token.word) && token.word != "the" }) else { return false }
        return AssistantRoute.sectionKinds.contains { stems in AssistantRoute.has([last.word], stems) }
            && (part.count == 1 || ["first", "second", "third", "last", "перв", "втор", "трет", "последн"].contains(where: part[0].word.hasPrefix))
    }

    /// 84 · "Start over, make a techno track", "delete everything and write a waltz", «начни заново: джаз»: what stands after it is the new song. "Some kind
    /// of waltz", "a mix of jazz and hip-hop" and "16 bars of ambient" are a waltz, jazz and ambient; "play a blues" and "do something like…" make one.
    private static func newStart(_ typed: String) -> (text: String, restarts: Bool) {
        var text = typed, restarts = false
        func cut(_ pattern: String, with new: String = "") -> Bool {
            guard let found = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return false }
            text.replaceSubrange(found, with: new); return true
        }
        let everything = #"(?:it all|everything|it|this|the (?:whole )?song|all of it|вс[её]|это|песню|трек)"#
        if cut(#"^\s*(?:(?:start|begin) (?:over|again|fresh|afresh|anew)|make it new|(?:delete|remove|clear|erase|throw|scrap|forget|ditch) \#(everything)(?: away| out)?|(?:начни|начать|начн[её]м|сделай вс[её]) (?:вс[её] )?(?:заново|сначала|с начала)|(?:удали|убери|сотри|очисти|выкинь|выбрось|забудь) \#(everything))\s*(?:[,.:;–—-]\s*(?:and |then |now |и |а |теперь )?|and (?:then )?|with |и )(?=\S)(?!кроме|except|but |besides|за исключением)"#) { restarts = true }
        let music = text
        _ = cut(#"(?<!\p{L})(?:a |an |some |the )?(?:kind|sort|type|bit|piece)s? of (?:a |an )?(?=\p{L})"#, with: "a ")
        if music == text { _ = cut(#"(?<!\p{L})\d{1,3}[ -](?:bars?|minutes?|seconds?) of (?:a |an )?(?=\p{L})"#, with: "a ") }
        if music == text { _ = cut(#"(?<!\p{L})(?:a |an |some )?(?:mix|mixture|blend|fusion|combination|crossover)(?: of| between)? (?=\p{L})"#, with: "a ") || cut(#"(?<!\p{L})(?:микс|смесь|смешай|фьюжн|сочетание)\s+(?:из )?(?=\p{L})"#) }
        // What was counted or mixed is a style, or the words stay ("a bit of swing in the hats", "a mix of the drums and bass", "16 bars of silence").
        if music != text {
            let words = sentences(text).first ?? []
            let asked = music.range(of: #"^\s*(?:(?:please|can you|could you|пожалуйста)\s+)*(?:make|create|write|compose|generate|give me|do|сделай|создай|напиши|сочини|смешай|(?:a )?(?:mix|fusion|blend)|микс|смесь)(?!\p{L})"#, options: [.regularExpression, .caseInsensitive]) != nil
            if !asked || !words.contains(where: { isStyle($0.word) || RulesBackingComposer.styleGenre($0.word) != nil || noun($0.word) == .piece }) { text = music }
        }
        _ = cut(#"^\s*((?:please|can you|could you|let's|пожалуйста|можешь)\s+)*(?:do|play|try|perform|сыграй|попробуй|исполни)(?=\s+(?:me )?(?:a|an|some|something|anything|что-нибудь|что-то)\s)"#, with: "make")
        if let found = text.range(of: #"^\s*(?:play|try|сыграй|попробуй|исполни)\s+(?=\p{L}+)"#, options: [.regularExpression, .caseInsensitive]), let next = sentences(String(text[found.upperBound...])).first?.first?.word,
           isStyle(next) || pieceStems.contains(where: next.hasPrefix) { text.replaceSubrange(found, with: "make a ") }
        return (text, restarts)
    }

    private mutating func read(_ sentence: ArraySlice<Word>) {
        guard let first = sentence.first else { return }
        starts = ["start", "begin"].contains(first.word) || first.word.hasPrefix("начн")
        // "I'd like to jam on handpan, create a slow groove": what the person does comes first, the request after it.
        if first.word == "jam" || Self.doings.contains(where: first.word.hasPrefix), let rest = Self.request(in: sentence) { return read(rest) }
        var list = sentence
        russian = list.contains { token in token.word.unicodeScalars.contains { scalar in (0x400...0x4FF).contains(scalar.value) } }
        // "for my podcast, make a calm track", «для йоги сделай спокойный трек»: the verb stands later. «В припеве сделай бит…» names a place.
        if Self.prepositions.contains(first.word), let next = list.indices.dropFirst().first(where: { index in list[index].comma || Self.verb(list[index].word) != .none }) {
            guard !hasPlace(list[..<next]), !pointsAtTheSong(list[..<next]) else { (verb, placed) = (.edit, true); return }
            list = list[next...]
        }
        verb = Self.verb(list.first?.word ?? "")
        if verb != .none { list = list.dropFirst() } else if wished { verb = .wish }                               // "I'd like a choir track"
        if verb == .wish, let next = list.indices.first(where: { index in !Self.fillers.contains(list[index].word) }) {
            // "I want to write a song", «хочу, чтобы ты сделал бит»; "I want to hear the chorus" asks for no music.
            let second = Self.verb(list[next].word)
            if second != .none, second != .wish, !Self.doings.contains(where: list[next].word.hasPrefix) { verb = second; list = list[next...].dropFirst() }
            else if list[..<next].contains(where: { token in ["to", "чтобы"].contains(token.word) }) || Self.isInfinitive(list[next].word) {
                if let rest = Self.request(in: list[next...]) { return read(rest) }                               // «хочу подыграть на хэндпане, сделай подложку»
                (verb, waits) = (.edit, true)
                return
            }
        }
        words = list.drop { token in Self.fillers.contains(token.word) && token.word != "to" && token.word != "чтобы" }
        readNoun()
    }

    /// The clause after a comma that asks for something ("…, make me a backing track").
    private static func request(in list: ArraySlice<Word>) -> ArraySlice<Word>? {
        let rest = list.drop { token in !token.comma }.drop { token in polite.contains(token.word) }
        return rest.first.map { token in [.write, .make, .wish].contains(verb(token.word)) } == true ? rest : nil
    }

    // MARK: A remark about the open song

    /// "Great track. Add strings.", «Хорошая песня, а можно без барабанов», "Sad song, make it happier": the piece in front is the one that plays.
    /// "A sad song, piano and strings" and "a nice track for dinner" describe a new one.
    private func readRemark(_ rest: ArraySlice<ArraySlice<Word>>) -> Remark {
        guard verb == .none, let noun, noun != .inside, noun != .something, !before.isEmpty || !after.isEmpty else { return .none }
        func judges(_ word: String) -> Bool { Self.verdicts.contains(where: word.hasPrefix) }
        let said = (before + after).map(\.word)
        guard after.allSatisfy({ token in judges(token.word) || Self.isSmall(token.word) || Self.degrees.contains(token.word) }),
              !before.contains(where: { token in token.word.hasPrefix("нов") || token.word == "new" || Self.others.contains(where: token.word.hasPrefix) }) else { return .none }
        let judged = said.contains(where: judges)
        if rest.contains(where: { clause in Self.changes(clause, judged: judged) }) { return .change }
        return judged && rest.isEmpty && said.allSatisfy { word in judges(word) || Self.isSmall(word) || Self.degrees.contains(word) } ? .praise : .none
    }

    /// The clause asks for a change of what plays. After a verdict ("great song", «скучный трек») any request does, and so does "but" or "now".
    private static func changes(_ clause: ArraySlice<Word>, judged: Bool) -> Bool {
        if clause.contains(where: { token in isComparative(token.word) || ["too", "слишком", "чересчур"].contains(token.word) }) { return true }
        if judged, let first = clause.first, turns.contains(first.word) { return true }
        guard let index = clause.indices.first(where: { index in !polite.contains(clause[index].word) && !["but", "но"].contains(clause[index].word) }) else { return false }
        let word = clause[index].word, next = index + 1 < clause.endIndex ? clause[index + 1].word : ""
        if judged { return verb(word) != .none || isUnknownVerb(word) || next == "it" || clause.contains { token in ["оват", "овата", "овато", "оваты"].contains(where: token.word.hasSuffix) } }
        return (verb(word) == .edit && !openings.contains(where: word.hasPrefix)) || (isUnknownVerb(word) && ["его", "ее"].contains(next)) || (["slow", "warm"].contains(word) && next == "it")
    }

    /// The parts of a sentence between its commas.
    private static func clauses(_ sentence: ArraySlice<Word>) -> [ArraySlice<Word>] {
        var starts = sentence.indices.filter { index in index == sentence.startIndex || sentence[index].comma }
        starts.append(sentence.endIndex)
        return zip(starts, starts.dropFirst()).map { sentence[$0..<$1] }
    }

    /// «Оживи», «прокачаем», «доделать»: a Russian verb the lists do not hold, by its ending. An adjective, a style, an instrument or an adverb is none.
    private static func isUnknownVerb(_ word: String) -> Bool {
        guard word.count > 3, word.unicodeScalars.allSatisfy({ (0x400...0x4FF).contains($0.value) }), !noVerbs.contains(word), !word.hasSuffix("ость"), !isStyle(word), !isInstrument(word), noun(word) == nil else { return false }
        if ["крой", "строй", "кой"].contains(where: word.hasSuffix), !["какой", "такой"].contains(word), !word.hasSuffix("ской") { return true }
        guard !["ый", "ий", "ой", "ая", "яя", "ую", "юю", "ое", "ее", "ые", "ие"].contains(where: word.hasSuffix) else { return false }
        let bare = ["те", "ся", "сь"].contains(where: word.hasSuffix) ? String(word.dropLast(2)) : word
        return isInfinitive(word) || ["и", "й", "ь", "ем", "им"].contains(where: bare.hasSuffix)
    }

    // MARK: The noun

    /// The noun of a Russian request is its first one («концовку песни», «ритм песни»), of an English one its last ("the song ending", "a guitar and drums song").
    private mutating func readNoun() {
        guard let first = words.first else { return }
        if Self.vague.contains(first.word) { (noun, head, after) = (.something, first.word, clause(words.dropFirst())); return }
        var found: (at: Int, noun: Noun)?, style: Int?, piece: Int?, parts = Set<Int>(), end = words.endIndex
        for index in words.indices {
            let word = words[index].word
            if words[index].comma, found != nil || style != nil { end = index; break }
            if Self.prepositions.contains(word) || (found != nil && Self.relatives.contains(word)) { end = index; break }
            if word == "and", found != nil, index + 1 < words.endIndex, ["a", "an", "the", "some", "then"].contains(words[index + 1].word) { end = index; break }
            var kind = Self.noun(word)
            if verb == .write, word == "hit" || Self.sketches.contains(where: word.hasPrefix) { kind = .piece }     // elsewhere a sketch is a command
            let whole = kind == .piece || kind == .beat || kind == .backing
            if russian, let found, !(whole && found.noun != .inside) { end = index; break }                      // «концовку | песни», «барабаны | техно»; «бэкинг трек» is one name
            if !whole, isStyle(at: index) { style = index; continue }
            guard let kind else { continue }
            if let part = AssistantRoute.sectionKinds.firstIndex(where: { stems in AssistantRoute.has([word], stems) }) { parts.insert(part) }
            if whole { piece = index }
            found = (index, kind)
        }
        if parts.count > 1, let piece { found = (piece, .piece) }                                                 // "a pop song verse chorus bridge" is a form
        // A style is the noun when it ends its phrase ("make melodic techno"); not in "a funk guitar", «трэп хэты», "drums techno".
        if let style, style > (found?.at ?? -1), style == end - 1 || Self.describes(words[style + 1].word),
           !(found?.noun == .inside && found?.at == style - 1 && words[style - 1].word.hasSuffix("s") && words[style - 1].word != "bass") { found = (style, .style) }
        guard let found else { return }
        (noun, head, before, after) = (found.noun, words[found.at].word, words[..<found.at], clause(words[(found.at + 1)...]))
        if isOneMoreLine { noun = .inside }
        guard noun == .piece, let last = before.last?.word else { return }
        if last == "backing" { noun = .backing }
        // "a bass track", "a track of claps" is one line; "a bass and drums track", "a vocal track about love" a piece.
        guard ["track", "tracks"].contains(head) else { return }
        if after.first?.word == "of", !after.contains(where: { token in Self.noun(token.word) == .piece || Self.isStyle(token.word) }) { noun = .inside }
        if Self.lines.contains(last), before.dropLast().last?.word != "and", before.last?.comma != true, !(after.first.map { token in isPurpose(token.word) } ?? false) { noun = .inside }
    }

    /// A wish for one more line of the open song: "I need a second guitar track", "we need a brass track too", "give me a track for vocals", «трек для
    /// второй скрипки». "I want a sad piano track", "make a piano track", "a track for handpan and flute" ask for a piece.
    private var isOneMoreLine: Bool {
        if verb == .none, ["track", "трек"].contains(head), let last = before.last?.word {
            if ["audio", "midi"].contains(last) || before.allSatisfy({ token in ["a", "one", "второй", "третий", "еще", "один", "second", "third", "another"].contains(token.word) }) && !["один", "one", "a"].contains(before.first?.word == last ? last : "") { return true }
        }
        guard verb == .wish, ["track", "tracks"].contains(head) || head.hasPrefix("трек") else { return false }
        let rest = after.map(\.word).filter { word in !["a", "an", "the", "my"].contains(word) }
        if let last = rest.last, ["for", "для"].contains(rest[0]) {
            let second = rest.count == 3 && ["second", "third", "втор", "трет"].contains(where: rest[1].hasPrefix)
            if (rest.count == 2 || second) && ["vocal", "vocals", "voice", "voices", "вокала", "голоса"].contains(last) || (second && Self.isInstrument(last)) { return true }
        }
        guard let last = before.last?.word, Self.isInstrument(last), before.dropLast().allSatisfy({ token in Self.oneMore.contains(token.word) }) else { return false }
        return rest.first.map { word in Self.here.contains(word) } ?? true
    }
    private static func isInstrument(_ word: String) -> Bool { InstrumentRequest.names([word], at: 0) || instruments.contains(word) }
    /// An article, a number, "and", "here": a word that says nothing about the music.
    private static func isSmall(_ word: String) -> Bool { word.first?.isNumber == true || oneMore.contains(word) || here.contains(word) || fillers.contains(word) || prepositions.contains(word) || ["and", "or", "some", "и", "или"].contains(word) }

    /// The words up to the next comma.
    private func clause(_ list: ArraySlice<Word>) -> ArraySlice<Word> { list.prefix { token in !token.comma } }

    private static func noun(_ typed: String) -> Noun? {
        if backings.contains(typed) { return .backing }
        let word = typed.split(separator: "-").last.map(String.init) ?? typed                                     // «техно-трек»; "bass-heavy" names no bass
        let one = word.hasSuffix("s") ? String(word.dropLast()) : word
        if beats.contains(one) { return .beat }
        if pieces.contains(one) { return .piece }
        if insides.contains(one) || insides.contains(word) || insides.contains(typed) { return .inside }
        guard !isAdjective(word) || ["колыбельн", "ударны"].contains(where: word.hasPrefix) else { return nil }
        if backingStems.contains(where: word.hasPrefix) { return .backing }
        if pieceStems.contains(where: word.hasPrefix), !word.hasPrefix("музыкант") { return .piece }
        return insideStems.contains(where: word.hasPrefix) && word != "мелодик" ? .inside : nil
    }

    /// The word at `index` names a style by itself or ends the name of one ("hip hop", "bossa nova"). «Джазовый», "jazzy" only describe.
    private func isStyle(at index: Int) -> Bool {
        let word = words[index].word
        guard !Self.isStyle(word) else { return true }
        guard index > words.startIndex, !words[index].comma else { return false }
        let last = words[index - 1].word
        return StyleBand.exact([last, word])?.words == last + " " + word
    }
    private static func isStyle(_ name: String) -> Bool {
        if ["oldschool", "old-school", "олдскул", "классика", "классику"].contains(name) { return true }
        guard !isAdjective(name), !describingStyles.contains(name) else { return false }
        if !["country", "metal"].contains(name), ["y", "ic", "ive", "al", "ier", "ом"].contains(where: name.hasSuffix) { return false }
        return RulesBackingComposer.styleGenre(name) != nil || StyleBand.exact(RulesBackingComposer.positiveGenreWords(name)) != nil
    }

    // MARK: New or not

    /// The words ask for a new piece of music, not for a change of the open one.
    var isNewSong: Bool {
        // 84: after "start over" any music named is the new song.
        if restarts, noun.map({ $0 != .inside }) == true || !words.isEmpty && (names(aModel: words) || words.contains { token in Self.isStyle(token.word) || Self.isInstrument(token.word) }) { return true }
        // "Start the song with the bass", «начни песню с баса» is about the open one's beginning, «свинг 60%» about its feel, "a new track for violin" about one line.
        if let opening, noun == .piece || noun == .inside, ["with", "с", "со"].contains(opening) { return false }
        if noun == .style, ["swing", "свинг"].contains(head), after.first?.word.first?.isNumber == true, after.dropFirst().first?.word != "bpm" { return false }
        if noun == .piece, verb == .none, ["track", "трек"].contains(head), before.map(\.word).allSatisfy({ ["a", "new", "новый", "еще", "один", "another"].contains($0) }), !before.isEmpty,
           let last = after.last?.word, after.count == 2, ["for", "для"].contains(after.first!.word), InstrumentRequest.names([last], at: 0) { return false }
        // "Another song, but reggae", «другую песню сделай».
        if noun == .piece, ["song", "песню", "песня"].contains(head), before.contains(where: { ["another", "new", "different", "другую", "другая", "новую", "новая"].contains($0.word) }), !before.contains(where: { ["the", "this", "my", "эту", "мою"].contains($0.word) }), verb != .edit { return true }
        guard verb != .edit, remark == .none else { return false }
        let asked = verb != .none, list = before.map(\.word)
        guard let noun else {
            // «Сделай как у Metallica», "write about the sea"; «сделай для йоги спокойный трек».
            guard asked, let first = words.first, !hasPlace(words), !pointsAtTheSong(words) else { return false }
            if names(aModel: words) || (verb == .write && ["about", "про", "о", "об"].contains(first.word)) { return true }
            return Self.purposes.contains(first.word) && !words.contains { token in Self.isComparative(token.word) } && words.dropFirst(2).contains { token in [.piece, .beat, .backing].contains(Self.noun(token.word)) }
        }
        // "Write an intro for my podcast": a small piece of its own.
        let intro = ["intro", "outro", "интро", "аутро", "вступлени"].contains(where: head.hasPrefix) && after.contains { token in Self.elsewhere.contains(where: token.word.hasPrefix) }
        guard noun != .inside || intro else { return false }
        // "How do I export a song", «почему трек тихий» ask; "what a …" does not.
        if !asked, let first = words.first?.word, Self.questions.contains(first), !["a", "an", "some"].contains(words.dropFirst().first?.word ?? "") { return false }
        if fromScratch { return true }
        // "the" may stand in "write the music for a film", "whole" in "a whole song".
        let article = list.contains { word in ["a", "an"].contains(word) }
        guard !list.contains(where: { word in Self.own.contains(word) && !(verb == .write && word == "the") && !(article && ["whole", "entire"].contains(word)) }), !Self.oblique.contains(head) || list.first?.hasPrefix("нов") == true else { return false }
        guard !hasPlace(after), !pointsAtTheSong(after) else { return false }
        if after.indices.contains(where: { index in names(aModel: after[index...]) }) { return asked || noun != .style }
        // «Другая песня», "another song", "one more song please"; "another track" may be one more line.
        if ["song", "tune", "piece"].contains(head), ["another", "next"].contains(list.last ?? "") || (list.last == "more" && list.contains("one")) { return true }
        // "make a longer song" changes the open one; "write a slower song" and "a song that makes me feel better" do not.
        let compared = (before + ([.piece, .backing, .style].contains(noun) ? after.prefix { token in !Self.relatives.contains(token.word) } : after)).contains { token in Self.isComparative(token.word) }
        // 84: "a song with louder choruses", "a slower song for sleeping" too.
        let model = article && noun == .piece && asked && (after.contains { token in token.word == "with" } && !before.contains { Self.isComparative($0.word) } || after.first.map { isPurpose($0.word) } == true)
        guard !compared || (verb == .write && noun == .piece) || model else { return false }
        if !asked, after.contains(where: { token in Self.complaints.contains(token.word) }) { return false }
        let next = after.first?.word, purpose = next.map(isPurpose) ?? false
        if noun == .something {
            guard !after.contains(where: { token in Self.others.contains(where: token.word.hasPrefix) }) else { return false }
            return verb == .write || verb == .make || after.contains { token in Self.purposes.contains(token.word) } || (asked && next != nil) || after.contains { token in Self.isStyle(token.word) }
        }
        // "another beat", «другой бит» stands in for the one that plays; a style or a purpose makes it a new one.
        if noun == .beat, !purpose, !styled, let other = list.first(where: { word in Self.others.contains(where: word.hasPrefix) }) { guard verb == .write, other.hasPrefix("new") || other.hasPrefix("нов") else { return false } }
        if purpose || verb == .write { return true }
        // «Трек мрачным», «песню веселой» changes the open one; «трек электронной музыки» is a new one.
        if russian, let next, ["ым", "им", "ой", "ей"].contains(where: next.hasSuffix) { return after.dropFirst().contains { token in Self.noun(token.word) == .piece } }
        // «Песню в которой…», «в трёх частях», «джем в ля миноре»: of a bare «трек» and «песня» "in" tells a change («трек в миноре»).
        let generic = ["трек", "песн", "музык", "композици", "мелоди"].contains(where: head.hasPrefix) || noun != .piece
        let formed = next == "в" && (!generic || after.dropFirst().prefix(5).contains { token in token.word.hasPrefix("котор") || Self.forms.contains(where: token.word.hasPrefix) || token.word.hasPrefix("частях") })
        if asked { return noun == .style || noun == .backing || styled || !list.isEmpty || formed || next.map(opensADescription) ?? true }
        // Nothing asks for it: "a calm handpan track in D minor", «лоу-фай бит для учебы». «Подложка в до миноре: саксофон, бит…» is how a part is asked for (build 65).
        let described = styled || list.contains { word in !["a", "an", "some", "один", "одну"].contains(word) }
        // "Jazz", "dark techno" may be a wish for the open song; "a slow blues in A", «мелодичный хаус с вокалом» describe a new one.
        // «Оживи песню», «давай прокачаем трек», "jazz up song": a verb nobody taught this reader stands before the piece, and the piece is the open one.
        if !asked, noun != .style, !list.contains(where: { word in word.hasPrefix("нов") || word == "new" }), namesAnUnknownVerb { return false }
        if noun == .style { return !list.contains("little") && !Self.sketches.contains(where: head.contains) && next.map { word in ["in", "в"].contains(word) || opensADescription(word) } ?? false }
        if let next, ["in", "в"].contains(next) { return described || formed || (noun != .backing && !list.isEmpty) }
        if list.contains(where: { word in ["a", "an", "some", "new"].contains(word) || word.hasPrefix("нов") }) || (styled && (noun != .beat || next != nil)) { return true }
        guard described || noun == .backing else { return false }
        if russian, noun == .piece, next == "без" { return true }                                                      // «спокойный трек без барабанов»
        return next.map(opensADescription) ?? (described && (noun == .backing || (russian && noun == .piece)))
    }

    /// A verb before the noun, with no comma between them («осень, трек с дождём»).
    private var namesAnUnknownVerb: Bool {
        if !russian { return ["up", "down", "out", "back"].contains(before.last?.word ?? "") }
        let phrase = before.lastIndex(where: \.comma).map { before[$0...] } ?? before
        return !words[phrase.endIndex].comma && phrase.contains { token in Self.isUnknownVerb(token.word) }
    }

    /// The word after "start the song" / «начни песню».
    private var opening: String? { starts && !before.contains { ["a", "an"].contains($0.word) || $0.word.hasPrefix("new") || $0.word.hasPrefix("нов") } ? after.first?.word : nil }

    /// "a techno beat", «техно-трек».
    private var styled: Bool { before.indices.contains(where: isStyle) || head.contains("-") }

    /// Over a song with nothing in it: the words describe the music that is wanted («грустное пианино, дождь за окном», "I want a handpan and a flute, calm").
    /// An edit ("add strings", "make it jazzier", "in A minor"), a sketch, a question, one line or part of a song and a drum pattern are none.
    var describesASong: Bool {
        guard remark != .change else { return false }
        if let scene = isScene { return scene }
        guard verb != .edit, let first = words.first, !words.contains(where: { token in Self.sketches.contains(where: token.word.contains) }) else { return false }
        let model = names(aModel: words)
        if verb != .none, let noun, noun != .inside {
            return model || (!before.contains { token in Self.own.contains(token.word) } && !hasPlace(after) && !(before + after).contains { token in Self.isComparative(token.word) })
        }
        guard !model else { return true }
        guard verb == .none || verb == .wish, !Self.questions.contains(first.word), !hasPlace(words), !isDrumPattern else { return false }
        if first.word == "как", words.contains(where: { token in Self.isInfinitive(token.word) }) { return false }    // «как добавить бас»
        // "Rock drums bass guitar", "piano chords and a bass line" is a band; "a walking bass line" one line of it.
        func named(_ index: Int) -> Bool { Self.noun(words[index].word) == .inside || (verb == .wish && Self.isInstrument(words[index].word)) }
        let lines = words.indices.filter { index in named(index) && !(index > words.startIndex && named(index - 1) && (words[index - 1].word == "bass" || !words[index - 1].word.hasSuffix("s"))) }
        guard verb == .wish else { return noun != .inside || words.contains(where: \.comma) || lines.count > 1 }
        // "I want strings" asks for one line, "I want a sad piano" for music.
        guard !words.contains(where: { token in Self.own.contains(token.word) || Self.isComparative(token.word) }) else { return false }
        return lines.count > 1 || (lines.count == 1 && noun == nil && words.indices.contains { index in !named(index) && !Self.isSmall(words[index].word) })
    }

    /// Words that begin with "it", «это» or a place, over a song with nothing in it. "It's a birthday song for my mum", «на улице дождь и мне грустно», «в начале
    /// струнные, в конце гонг» describe one; "it's too fast", «в ля миноре», «в припеве громче» are said of a song that is there. Nil: other words.
    private var isScene: Bool? {
        guard let first = sentence.first else { return nil }
        let rest = sentence.dropFirst(), parts = Self.clauses(sentence)
        func music(_ list: ArraySlice<Word>) -> Bool { list.contains { token in Self.noun(token.word) != nil || Self.isInstrument(token.word) || Self.isStyle(token.word) } }
        let changed = rest.contains { token in Self.isComparative(token.word) || Self.verb(token.word) == .edit || ["too", "слишком", "not", "не"].contains(token.word) }
        if ["it", "this", "that", "это"].contains(first.word) {
            guard !changed, let next = rest.first, first.word == "это" || Self.noun(next.word) == nil, !rest.contains(where: { token in Self.verdicts.contains(where: token.word.hasPrefix) }) else { return false }
            return rest.contains { token in ["like", "as", "about", "как", "про", "о"].contains(token.word) || [.piece, .backing, .beat].contains(Self.noun(token.word)) || Self.isStyle(token.word) } || parts.dropFirst().contains(where: music)
        }
        // «У меня хэндпан в ре курд, хочу поджемить».
        if waits { return parts.count > 1 && music(parts[0]) && !parts[0].contains { token in Self.verb(token.word) != .none } }
        guard placed || (words.first?.word == first.word && ["in", "at", "on", "в", "во", "на"].contains(first.word)) else { return nil }
        guard !changed, !rest.contains(where: { token in Self.verb(token.word) != .none || ["minor", "major", "bpm", "минор", "мажор", "бпм"].contains(where: token.word.hasPrefix) }), rest.first?.word.first?.isNumber != true else { return false }
        if placed { return parts.count > 1 && (rest.contains { token in ["начал", "start", "beginning", "first"].contains(where: token.word.hasPrefix) } || rest.filter { token in Self.isPart(token.word) }.count > 1) }
        return names(aModel: words) ? nil : parts.count > 1 || rest.count > 2
    }

    /// "a kick on every beat", «хлопок на 2 и 4»: the drums alone, without a style or another instrument.
    private var isDrumPattern: Bool {
        func pad(_ word: String) -> Bool { Self.pads.contains(word.hasSuffix("s") ? String(word.dropLast()) : word) || Self.padStems.contains(where: word.hasPrefix) }
        return words.contains { token in pad(token.word) } && !words.contains { token in
            !pad(token.word) && (Self.isStyle(token.word) || [.piece, .backing, .inside].contains(Self.noun(token.word)) || (Self.isInstrument(token.word) && !InstrumentRequest.isBeatWord(token.word)))
        }
    }

    /// "with", «на пианино», "at 90", «трек грустный»: what follows the noun describes it.
    private func opensADescription(_ next: String) -> Bool {
        ["о", "об", "с", "со", "на", "из", "где", "with", "at", "from", "of"].contains(next) || Self.describes(next) || Self.isStyle(next) || Self.relatives.contains(next)
    }
    private static func describes(_ word: String) -> Bool { word.first?.isNumber == true || ["ый", "ий", "ую", "юю", "ое", "ая"].contains { ending in word.hasSuffix(ending) } }

    /// "for studying", "to fall asleep to", «под рэп», «про море»; «под вокалом» is where the beat is heard.
    private func isPurpose(_ word: String) -> Bool {
        let second = after.dropFirst().first?.word ?? ""
        if word == "to" { return Self.activities.contains(second) }
        if word == "чтобы" { return Self.isInfinitive(second) }
        return Self.purposes.contains(word) && (word != "под" || !Self.isInstrumental(second))
    }

    /// 84: "like Korn", «как у Metallica», «в духе GoGo Penguin», "in the style of …": how a new song is asked for by its model. A comparison
    /// with the open song («как в начале», "like before", «в стиле припева») is no model: after "like" and «как» a name has to follow.
    private func names(aModel tokens: ArraySlice<Word>) -> Bool {
        let list = tokens.map(\.word)
        for lead in [["в", "духе"], ["в", "стиле"], ["в", "манере"], ["наподобие"], ["вроде"], ["типа"], ["похоже", "на"], ["похожее", "на"], ["похожую", "на"], ["похожий", "на"],
                     ["in", "the", "style"], ["in", "the", "vein"], ["in", "the", "spirit"], ["similar", "to"], ["a", "la"], ["sounding", "like"], ["sounds", "like"]]
        where Array(list.prefix(lead.count)) == lead {
            guard let model = list.dropFirst(lead.count).first(where: { word in word != "of" }) else { return false }
            return !Self.own.contains(model) && !Self.isPart(model)
        }
        guard let first = list.first, ["как", "like"].contains(first), let name = tokens.dropFirst().first(where: { token in !["у", "the"].contains(token.word) }), !Self.isPart(name.word) else { return false }
        return name.typed.first?.isUppercase == true || (russian && name.word.unicodeScalars.allSatisfy { scalar in scalar.value < 0x250 } && name.word.contains { $0.isLetter })
    }

    // MARK: Places

    /// A place in the open song: "for the chorus", «в припеве», "in bar 5", «со второго куплета», «ритм припева». A part of something else is a
    /// purpose ("for the intro of my podcast"), "for 8 bars" a length. "A song with strings in the chorus" describes a new one; "a beat with claps in the
    /// chorus" and «сделай трек с паузой перед припевом», where nothing is said about the track itself, the open one.
    private func hasPlace(_ list: ArraySlice<Word>) -> Bool {
        let beat = noun == .beat && verb != .write && !styled, bare = beat || (verb == .make && before.isEmpty && !head.contains("-") && ["трек", "track", "подложк", "минус", "backing", "аккомпан"].contains(where: head.hasPrefix))
        if russian, noun != nil, let first = list.first, Self.isPart(first.word), !(verb == .write && list.filter { token in Self.isPart(token.word) }.count > 1) { return true }
        for index in list.indices {
            let word = list[index].word, from = ["с", "со"].contains(word)
            if word == "with", !beat { return false }
            // "a track that builds to a drop", «песню, в которой припев громкий»: what follows tells the form of the new piece.
            if from, list[(index + 1)...].first?.word.hasPrefix("повтор") == true { return true }                      // «песню с повтором припева»
            if !beat, noun != nil, noun != .something, Self.relatives.contains(word) || ["which", "whose", "котор"].contains(where: word.hasPrefix) || (index + 1 < list.endIndex && ["which", "котор"].contains(where: list[index + 1].word.hasPrefix)) { return false }
            guard from || Self.places.contains(word) || (word == "из" && bare) || (word == "of" && beat) else { continue }
            for at in list.indices.suffix(from: index + 1).prefix(5) {
                let name = list[at].word, last = list[at - 1].word
                if name == "half", at + 1 < list.endIndex, ["a", "an", "time"].contains(list[at + 1].word) { break }   // "for half an hour"
                if Self.isPart(name) {
                    // "in verse-chorus form", «из двух куплетов и припева», "in three parts" is a form too.
                    if !beat, noun != nil, list[index...].prefix(6).contains(where: { token in Self.forms.contains(where: token.word.hasPrefix) }) || (Self.isCount(last) && (word != "из" || name.hasPrefix("част")))
                        || (word == "из" && list[index...].filter { token in Self.isPart(token.word) }.count > 1) { break }
                    if Self.isBar(name), last.first?.isNumber == true, at < index + 3 || !["first", "last", "these", "перв", "послед", "эти"].contains(where: list[at - 2].word.hasPrefix) { break }
                    if list[index...].contains(where: { token in Self.elsewhere.contains(where: token.word.hasPrefix) }) { return false }
                    if at + 1 < list.endIndex, list[at + 1].word == "of", !list[(at + 2)...].contains(where: { token in Self.noun(token.word) != nil }) { return false }
                    // «Для начала дня», «к концу занятия йогой»: the beginning of something else.
                    if noun != .beat, ["для", "к", "ко", "на"].contains(word), Self.partNames.contains(name) || Self.partStems.contains(where: name.hasPrefix), let next = list[(at + 1)...].first, !Self.prepositions.contains(next.word),
                       !list[(at + 1)...].contains(where: { token in Self.noun(token.word) != nil || Self.isComparative(token.word) || Self.isInstrument(token.word) }), !Self.isAdjective(list.last?.word ?? "") { return false }
                    // "In a smoky bar" is no bar of the song.
                    if Self.isBar(name), ["a", "an"].contains(list[index + 1].word), at > index + 2 { break }
                    // «С большим припевом» describes the piece; «с припева», and «с повтором припева» of a bare track, names a place.
                    if from, Self.isInstrumental(name) || ["интро", "аутро"].contains(name) || (at > index + 1 && (!bare || Self.isInstrument(list[index + 1].word) || Self.isInstrument(last)) && !Self.isAdjective(last)) { break }
                    return true
                }
                if Self.prepositions.contains(name) || Self.noun(name) == .piece { break }
            }
            // «Трек с хэндпаном в начале» describes one; «с барабанами только в припеве» changes this one.
            let part = list[(index + 1)...].prefix { token in !Self.prepositions.contains(token.word) }
            if from, !list.contains(where: { token in token.word == "только" }), !bare || (!beat && part.contains { token in Self.isInstrument(token.word) && !InstrumentRequest.isBeatWord(token.word) }) { return false }
        }
        return false
    }
    private static func isPart(_ word: String) -> Bool {
        isBar(word) || partNames.contains(word) || (noun(word) == .inside && (AssistantRoute.sectionKinds.contains { stems in AssistantRoute.has([word], stems) } || partStems.contains(where: word.hasPrefix)))
    }
    private static func isCount(_ word: String) -> Bool { word.first?.isNumber == true || ["two", "three", "four", "five", "два", "две", "двух", "три", "трех", "четыре", "четырех", "пяти"].contains(word) }
    private static func isBar(_ word: String) -> Bool { ["bar", "bars", "measure", "measures"].contains(word) || word.hasPrefix("такт") }

    /// "for this track", «под эту мелодию», "under the piano", «бит для песни»: what plays already. "For my wife", "for the gym" is a purpose, and a
    /// new song may stand on these chords.
    private func pointsAtTheSong(_ list: ArraySlice<Word>) -> Bool {
        let list = noun == .beat && !styled ? list : list.prefix { token in !Self.relatives.contains(token.word) }
        for index in list.indices.dropLast() where Self.prepositions.contains(list[index].word) {
            let lead = list[index].word, word = list[index + 1].word
            if russian, index + 2 == list.endIndex, ["к", "ко", "для", "под", "в", "во"].contains(lead), [.piece, .beat].contains(Self.noun(word)), !word.hasPrefix("музык") { return true }
            guard Self.own.contains(word) else { continue }
            // "with the drums of Bonham" names a model.
            if let of = list[(index + 2)...].firstIndex(where: { token in token.word == "of" }), of + 1 < list.endIndex, list[of + 1].typed.first?.isUppercase == true { continue }
            guard let name = list[(index + 2)...].first(where: { token in !Self.isAdjective(token.word) })?.word else { return true }
            if noun == .beat, ["under", "over", "behind", "beneath"].contains(lead) { return true }
            guard let kind = Self.noun(name) else { continue }
            if kind == .inside, noun == .piece, ["with", "using", "on", "с", "со", "на", "по"].contains(lead) { continue }
            if word != "the" || kind != .inside || noun == .beat || noun == .something { return true }
        }
        return false
    }

    // MARK: Words

    /// The sentences of a text; a comma is kept, because it may stand between two adjectives ("a sad, slow song").
    private static func sentences(_ text: String) -> [ArraySlice<Word>] {
        text.replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "&", with: " and ").split(whereSeparator: { character in ".;:!?\n–—()".contains(character) }).map { sentence in
            var list: [Word] = []
            for part in sentence.split(separator: ",") {
                let tokens = part.split(whereSeparator: { character in !(character.isLetter || character.isNumber || character == "-") }).filter { token in token != "-" }
                for (index, token) in tokens.enumerated() { list.append(Word(word: token.lowercased(), typed: String(token), comma: index == 0 && !list.isEmpty)) }
            }
            return joined(list)[...]
        }
    }

    /// The names of music with "and" in them are one word: "drum and bass", "rock'n'roll", «ритм энд блюз», "R&B".
    private static func joined(_ list: [Word]) -> [Word] {
        let names = [("drum", "bass", "dnb"), ("d", "b", "dnb"), ("rock", "roll", "rock"), ("rhythm", "blues", "rnb"), ("r", "b", "rnb"), ("country", "western", "country"),
                     ("драм", "бейс", "dnb"), ("драм", "бэйс", "dnb"), ("драм", "бас", "dnb"), ("рок", "ролл", "рок"), ("ритм", "блюз", "rnb"),
                     ("bossa", "nova", "bossa"), ("босса", "нова", "босса"), ("old", "school", "oldschool"), ("олд", "скул", "олдскул")]
        var result: [Word] = [], index = 0
        while index < list.count {
            let link = index + 1 < list.count && ["and", "n", "энд", "н", "и"].contains(list[index + 1].word) ? 2 : 1
            if index + link < list.count, let name = names.first(where: { name in list[index].word == name.0 && list[index + link].word == name.1 }) {
                result.append(Word(word: name.2, typed: list[index].typed, comma: list[index].comma)); index += link + 1
            } else { result.append(list[index]); index += 1 }
        }
        return result
    }

    private static func verb(_ word: String) -> Verb {
        if ["make", "build", "запили", "замути"].contains(word) || ["сдела", "собери", "собрать", "набросай", "накидай"].contains(where: word.hasPrefix) { return .make }
        if ["create", "compose", "write", "generate", "produce", "сочин", "напиш", "написать", "созда", "придума", "сгенерир", "забаца", "сбаца", "сварган", "забабах", "намути", "смастер", "состряпа"].contains(where: word.hasPrefix) { return .write }
        if ["want", "need", "give", "хочу", "хочется", "хотим", "нужен", "нужна", "нужно", "нужны", "надо", "дай", "дайте"].contains(word) { return .wish }
        // «Приглушённый бит» describes one, «приглуши бит» asks for a change.
        let describing = word.count > 5 && ["ый", "ий", "ая", "яя", "ую", "юю", "ое", "ее", "ые", "ие"].contains(where: word.hasSuffix)
        return editVerbs.contains(word) || (!describing && editStems.contains(where: word.hasPrefix)) ? .edit : .none
    }
    private static func isInfinitive(_ word: String) -> Bool { word.count > 3 && ["ать", "ять", "еть", "ить", "уть", "ыть", "ться", "сти"].contains(where: word.hasSuffix) }
    private static func isInstrumental(_ word: String) -> Bool { ["ом", "ем", "ой", "ей", "ами", "ями"].contains(where: word.hasSuffix) }
    private static func isAdjective(_ word: String) -> Bool {
        word.count > 4 && ["ый", "ский", "кий", "гий", "хий", "щий", "ший", "ая", "яя", "ую", "юю", "ое", "ые", "кие", "гие", "хие", "щие", "шие", "ого", "его", "ому", "ему", "ым", "им", "ыми", "ими", "ых", "ной", "вой", "ской", "ово"].contains(where: word.hasSuffix)
    }

    /// «Мрачнее», «потише», "louder". «Летнее», «хорошее», «похожее» only describe.
    static func isComparative(_ word: String) -> Bool {
        let bare = word.hasPrefix("по") ? String(word.dropFirst(2)) : word
        if comparatives.contains(word) || comparatives.contains(bare) { return true }
        guard word.count > 4, word.hasSuffix("ее"), word != "похожее", !["щее", "шее"].contains(where: word.hasSuffix) else { return false }
        return !["летнее", "зимнее", "осеннее", "весеннее", "вечернее", "утреннее", "последнее", "среднее", "древнее", "синее", "раннее", "дальнее", "домашнее", "новогоднее"].contains(word)
    }
    private static let comparatives: Set<String> = ["louder", "quieter", "softer", "harder", "faster", "slower", "longer", "shorter", "darker", "brighter", "warmer", "colder", "heavier", "lighter",
        "higher", "lower", "deeper", "fuller", "thicker", "thinner", "richer", "calmer", "busier", "simpler", "tighter", "looser", "bigger", "smaller", "sadder", "happier", "cleaner", "dirtier",
        "punchier", "groovier", "jazzier", "funkier", "drier", "wetter", "stronger", "smoother", "better", "more", "less",
        "тише", "громче", "ярче", "мягче", "легче", "жестче", "короче", "резче", "проще", "чаще", "реже", "выше", "ниже", "ближе", "дальше", "больше", "меньше", "раньше", "позже", "глубже", "глуше",
        "суше", "чище", "гуще", "тоньше", "толще", "крепче", "шире", "лучше", "четче", "звонче", "богаче", "более", "менее"]

    private static let polite: Set<String> = ["please", "can", "could", "would", "you", "i", "d", "m", "we", "like", "to", "let", "s", "us", "me", "just", "ok", "okay", "hey", "hi", "hello", "now", "then", "so", "well", "also", "thanks", "help", "maybe",
        "пожалуйста", "я", "мы", "мне", "нам", "а", "ну", "и", "давай", "давайте", "можешь", "можете", "можно", "сможешь", "мог", "могла", "бы", "хотел", "хотела", "хотелось", "привет", "ты", "вы", "теперь", "сейчас", "потом", "ладно", "окей", "так", "слушай", "спасибо", "помоги", "просто"]
    private static let fillers: Set<String> = ["to", "you", "me", "us", "мне", "нам", "чтобы", "ты", "вы", "бы", "please", "пожалуйста"]
    private static let prepositions: Set<String> = ["in", "with", "for", "at", "about", "from", "of", "on", "over", "under", "using", "like", "without", "by", "to", "into", "before", "after", "during", "between", "behind", "beneath", "around", "through",
        "в", "во", "с", "со", "под", "для", "про", "о", "об", "на", "из", "как", "без", "у", "по", "за", "где", "типа", "вроде", "наподобие", "чтобы", "что", "к", "ко", "перед", "после", "между", "до", "от", "при", "через", "вместо"]
    private static let places: Set<String> = ["in", "for", "at", "on", "over", "under", "to", "into", "from", "before", "after", "during", "between", "в", "во", "на", "для", "под", "к", "ко", "перед", "после", "между", "до", "от"]
    private static let purposes: Set<String> = ["for", "about", "под", "для", "про", "к", "ко"]
    private static let relatives: Set<String> = ["that", "which", "who", "where", "so", "but", "because", "while", "whose", "whom", "который", "которая", "которую", "которое", "где", "но"]
    private static let vague: Set<String> = ["something", "anything", "что-то", "что-нибудь", "чего-то", "чего-нибудь", "нечто"]
    private static let others = ["another", "different", "other", "else", "new", "друг", "нов", "иной", "иную", "еще"]
    private static let complaints: Set<String> = ["too", "is", "are", "isn", "doesn", "sounds", "feels", "needs", "слишком", "не", "звучит", "нужен", "нужна", "нужно", "нужны", "надо", "кажется", "должен", "должна", "должно", "мешает"]
    /// What people say about music they hear: praise and complaints, «получилась», "sounds".
    private static let verdicts = ["great", "nice", "cool", "good", "awesome", "beautiful", "amazing", "lovely", "perfect", "fantastic", "excellent", "wonderful", "decent", "solid", "interesting", "boring", "dull", "empty", "flat", "weak", "bad", "turned", "came",
        "отличн", "крут", "классн", "хорош", "прикольн", "красив", "супер", "замечательн", "потрясающ", "шикарн", "прекрасн", "офигенн", "неплох", "симпатичн", "огонь", "интересн", "скучн", "пуст", "плоск", "слаб", "вял", "унылы", "унылая", "монотонн", "однообразн", "затянут", "сыроват", "получил", "вышел", "вышла", "вышло"]
    private static let degrees: Set<String> = ["very", "really", "so", "quite", "pretty", "too", "bit", "is", "sounds", "очень", "какой-то", "какая-то", "довольно", "такой", "такая", "просто", "реально", "звучит", "уже"]
    /// How a request turns from the verdict to the change.
    private static let turns: Set<String> = ["but", "now", "just", "can", "could", "но", "теперь", "а", "можно", "можешь", "давай", "сейчас"]
    /// Verbs that also begin a description: "a calm track. Use handpan and cello", «начни с тишины».
    private static let openings = ["use", "keep", "try", "play", "использ", "оставь", "попробу", "играй"]
    /// Words with the ending of a verb that are none.
    private static let noVerbs: Set<String> = ["очень", "почти", "совсем", "опять", "здесь", "есть", "синти", "фанки", "инди", "мини", "эпик", "осень", "ночь", "дождь", "печаль", "любовь", "жизнь", "тень", "путь", "память", "боль", "июнь", "июль", "октябрь", "ноябрь", "декабрь", "январь", "февраль", "апрель", "сентябрь", "море",
        "вечером", "утром", "днем", "летом", "зимой", "весной", "осенью", "ночью", "временем", "мой", "свой", "такой", "какой", "чилли", "джаззи", "лоуфай", "сайфай", "олдскульный", "модерн", "шесть", "семь", "восемь", "девять", "десять", "пять"]
    private static let questions: Set<String> = ["what", "how", "why", "where", "when", "which", "who", "is", "are", "do", "does", "did", "will", "что", "почему", "зачем", "где", "когда", "какой", "какая", "какие", "какое", "кто", "сколько", "чем", "куда", "есть", "умеешь", "знаешь"]
    private static let sketches = ["sketch", "эскиз", "наброс"]
    /// "the track", «эту песню», "my beat": the open song, not a new one.
    private static let own: Set<String> = ["the", "this", "that", "these", "those", "my", "our", "its", "it", "whole", "entire", "all", "every",
        "этот", "эту", "эта", "это", "этой", "этого", "этом", "этим", "эти", "этих", "тот", "ту", "мой", "мою", "моя", "мое", "моей", "моего", "мои", "моих", "наш", "нашу", "наша", "нашей", "весь", "всю", "вся", "всей", "всего", "все", "чтобы", "его", "ее", "же"]
    /// «Сделай треку нормальный бас», «дай песне вступление»: the open song too.
    private static let oblique: Set<String> = ["песне", "песней", "песни", "треку", "трека", "треком", "треке", "композиции", "композицией", "биту", "бита", "битом", "бите", "груву", "грува", "грувом", "груве"]

    /// What a person wants to do themselves: "I want to play along", «хочу записать вокал».
    private static let doings = ["play", "record", "listen", "запис", "сыгра", "игра", "послуш"]
    private static let activities: Set<String> = ["fall", "relax", "unwind", "chill", "study", "sleep", "dance", "drive", "work", "play", "sing", "rap", "run", "train", "cook", "read", "meditate", "breathe", "focus", "listen", "jam", "solo", "improvise", "practice", "practise", "wake", "think", "celebrate"]
    /// "add a melody track", «убери бит в куплете»: the open song changes.
    private static let editVerbs: Set<String> = ["add", "remove", "delete", "replace", "change", "drop", "mute", "unmute", "fix", "move", "take", "put", "bring", "turn", "keep", "use", "try", "set", "switch", "swap", "insert", "place", "leave", "convert", "repeat", "extend",
        "shorten", "lengthen", "cut", "trim", "split", "copy", "paste", "duplicate", "raise", "lower", "increase", "decrease", "reduce", "boost", "rewrite", "rework", "improve", "adjust", "simplify", "finish", "continue", "rename", "record", "export", "save",
        "share", "undo", "redo", "clear", "play", "stop", "show", "hide", "shift", "transpose", "speed", "quantize", "humanize", "listen", "load", "arrange", "polish", "tweak", "liven", "freshen", "fatten", "thicken", "soften", "tighten", "brighten", "darken", "reharmonize", "rearrange", "edit", "modify", "update", "import", "send", "analyze", "merge", "detune"]
    private static let editStems = ["добав", "убери", "убрат", "убира", "удали", "замени", "поменя", "меняй", "измени", "исправ", "передела", "поправ", "перенес", "перевед", "оставь", "остави", "поставь", "постави", "вставь", "встави", "включ", "выключ", "попробу", "использ", "запиш", "запис",
        "сохран", "повтор", "продли", "сократи", "удвой", "укороти", "удлини", "подними", "опусти", "увелич", "уменьш", "ускор", "замедл", "приглуш", "усиль", "ослаб", "перепиш", "перепис", "переработ", "улучш", "доработ", "допиш", "закончи", "продолж", "разнообраз", "упрост",
        "назов", "переимен", "очист", "отмени", "верни", "возьми", "положи", "сдвин", "перемест", "скопир", "дублир", "раздел", "объедин", "примени", "преврат", "преобраз", "смени", "сними", "сведи", "сотри", "загруз", "экспорт", "покаж", "показ", "послуш", "сыграй", "играй", "стоп",
        "ожив", "раскач", "прокач", "встряхн", "освеж", "причеш", "украс", "разукрас", "раскрас", "перекрас", "разбав", "взбодр", "заглуш", "заверш", "утяжел", "смягч", "расшир", "почист", "подчист", "вычист", "выровн", "довед", "довест", "докрут", "подкрут", "подправ", "подтян", "подгон", "подрез",
        "обреж", "обрез", "урез", "разрез", "зацикл", "закольц", "склей", "соедин", "перемеш", "разбей", "дополн", "обогат", "разгруз", "облегч", "успокой", "разгон", "останов", "запуст", "прослуш", "проигра", "импорт", "отправ", "провер", "оцен", "обнов", "обработ", "отшлиф", "отредакт", "отмастер",
        "пересобер", "перестав", "перезап", "аранжир", "переаранж", "гармонизир", "перегармон", "квантуй", "синхронизир", "ремиксуй", "заблокир", "разблокир", "убав", "прибав", "растян", "сожм", "сглад"]

    private static let beats: Set<String> = ["beat", "groove", "shuffle", "бит", "бита", "биту", "битом", "бите", "биты", "битов", "битик", "грув", "грува", "груву", "грувом", "груве", "шаффл"]
    private static let backings: Set<String> = ["backing", "play-along", "playalong", "accompaniment", "минус", "минуса", "бэк-трек", "бэктрек", "бэкинг"]
    private static let backingStems = ["подложк", "минусовк", "аккомпанемент", "аккомпанимент"]
    private static let forms = ["form", "structure", "форм", "структур", "схем"]
    private static let pieces: Set<String> = ["suite", "drone", "song", "track", "tune", "composition", "instrumental", "music", "form", "piece", "ballad", "waltz", "soundtrack", "soundscape", "lullaby", "anthem", "jam", "medley", "theme", "jingle", "banger", "duet", "trio", "quartet", "symphony", "sonata", "etude", "nocturne", "prelude", "hymn", "standard",
        "форма", "форму", "формы", "тема", "тему", "марш", "джем", "хит", "дуэт", "дрон", "трио", "квартет", "концерт", "стандарт"]
    private static let pieceStems = ["песн", "песен", "трек", "композици", "инструментал", "музык", "пьес", "баллад", "вальс", "саундтрек", "колыбельн", "заставк", "джингл", "этюд", "прелюди", "ноктюрн", "сонат", "сюит", "симфони", "гимн"]
    /// "a bass track", "need a melody track": one line of the song.
    private static let lines: Set<String> = ["bass", "drum", "drums", "melody", "chord", "chords", "vocal", "vocals", "harmony", "voice"]
    /// Instruments `InstrumentRequest` doesn't tell, and the words that only count a line or name its kind ("another electric guitar track").
    private static let instruments: Set<String> = ["clap", "claps", "snap", "snaps", "tambourine", "cowbell", "bell", "gong", "synth", "pad", "pads", "lead", "keys", "keyboard", "choir", "хлопков", "хора", "синтезатора", "клавиш"]
    private static let oneMore: Set<String> = ["a", "an", "one", "more", "new", "another", "other", "extra", "additional", "separate", "second", "third", "electric", "acoustic", "clean", "distorted", "muted", "lead", "rhythm", "hang", "live"]
    private static let here: Set<String> = ["here", "there", "too", "also", "as", "well", "now", "please", "здесь", "тут", "там", "тоже", "также", "сейчас", "еще", "пожалуйста"]
    private static let pads: Set<String> = ["kick", "snare", "hat", "hi-hat", "hihat", "clap", "crash", "cymbal", "rimshot"]
    private static let padStems = ["бочк", "бочек", "снэйр", "снейр", "хэт", "хай-хэт", "хлопк", "хлопок", "тарелк", "крэш"]
    /// A line of a song, a part of it, or a quality.
    private static let insides: Set<String> = ["chord", "harmony", "harmonies", "melody", "melodies", "countermelody", "counter-melody", "bass", "bassline", "solo", "riff", "lick", "fill", "drum", "line", "lyric", "word", "vocal", "transition", "ending", "loop", "part", "pattern", "arrangement",
        "rhythm", "chorus", "choruses", "refrain", "verse", "bridge", "intro", "outro", "coda", "drop", "break", "hook", "pre-chorus", "prechorus", "breakdown", "buildup", "build-up", "build", "fade", "fadeout", "fade-out", "fade-in", "finale", "pause", "stop", "section",
        "end", "start", "beginning", "middle", "half", "tempo", "key", "length", "duration", "volume", "loudness", "mix", "mixdown", "master", "mastering", "version", "remix", "sound", "energy", "variation", "change", "feel", "air", "space", "level", "modulation", "crescendo",
        "соло", "кода", "коду", "коды", "длина", "длину", "длины", "конец", "конца", "концу", "конце", "концом", "часть", "части", "частью", "частей", "половина", "половину"]
    private static let insideStems = ["аккорд", "гармони", "мелоди", "бас", "риф", "сбивк", "барабан", "ударны", "парти", "лини", "текст", "слова", "вокал", "переход", "луп", "петл", "дорожк", "подголос", "голос", "паттерн", "рисун", "аранжировк", "мотив", "проигрыш", "фраз",
        "предприпев", "припев", "рефрен", "куплет", "бридж", "интро", "вступлен", "аутро", "концовк", "дроп", "брейк", "хук", "начал", "окончан", "середин", "финал", "кульминац", "пауз", "остановк", "нарастани", "затухани", "фейд", "секци", "вставк",
        "темп", "тональност", "длительност", "продолжительност", "громкост", "звук", "звучани", "энерги", "верси", "вариаци", "вариант", "ремикс", "микс", "мастер", "сведени", "изменени", "воздух", "мощност", "скорост", "ритм", "размер", "настроени", "динамик", "плотност", "драйв", "баланс", "структур"]
    /// Places in a song besides its named parts.
    private static let partNames: Set<String> = ["half", "половина", "половину", "половине", "половины", "end", "ending", "start", "beginning", "middle", "section", "конец", "конца", "концу", "конце", "концом", "часть", "части", "частью", "частей"]
    private static let partStems = ["начал", "окончан", "середин", "финал", "кульминац", "секци"]
    /// What has an intro and an ending but is no song: "for the intro of my podcast", «для концовки фильма».
    private static let elsewhere = ["podcast", "film", "movie", "video", "game", "show", "stream", "vlog", "channel", "clip", "series", "commercial", "wedding", "подкаст", "фильм", "кино", "видео", "ролик", "игр", "шоу", "стрим", "влог", "канал", "клип", "сериал", "мульт", "передач", "презентаци", "свадьб", "спектакл"]
    private static let describingStyles: Set<String> = ["latin", "world", "chill", "indie", "space", "chamber", "drone", "breakdown", "swing", "80s", "90s", "minimal"]
}
