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

    private(set) var verb = Verb.none
    private(set) var noun: Noun?
    private var russian = false, fromScratch = false, waits = false, wished = false, head = ""
    /// What follows the verb, and its words before and after the noun (up to the next comma).
    private var words: ArraySlice<Word> = [], before: ArraySlice<Word> = [], after: ArraySlice<Word> = []

    /// The first sentence that asks for something counts: "Dark and slow. Make a techno track."
    init(_ text: String) {
        let sentences = Self.sentences(text)
        for sentence in sentences {
            waits = false
            let start = sentence.prefix { token in Self.polite.contains(token.word) }.map(\.word)
            wished = start.contains(where: { word in word.hasPrefix("хотел") }) || (start.contains("like") && (start.contains("would") || start.contains("d")))
            read(sentence.dropFirst(start.count))
            if !waits, verb != .none || noun != nil { break }
        }
        let plain = sentences.joined().map(\.word).joined(separator: " ")
        fromScratch = plain.contains("from scratch") || plain.contains("с нуля")
    }

    private mutating func read(_ sentence: ArraySlice<Word>) {
        guard let first = sentence.first else { return }
        // "I'd like to jam on handpan, create a slow groove": what the person does comes first, the request after it.
        if first.word == "jam" || Self.doings.contains(where: first.word.hasPrefix), let rest = Self.request(in: sentence) { return read(rest) }
        var list = sentence
        russian = list.contains { token in token.word.unicodeScalars.contains { scalar in (0x400...0x4FF).contains(scalar.value) } }
        // "for my podcast, make a calm track", «для йоги сделай спокойный трек»: the verb stands later. «В припеве сделай бит…» names a place.
        if Self.prepositions.contains(first.word), let next = list.indices.dropFirst().first(where: { index in list[index].comma || Self.verb(list[index].word) != .none }) {
            guard !hasPlace(list[..<next]), !pointsAtTheSong(list[..<next]) else { verb = .edit; return }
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
        guard verb != .edit else { return false }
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
        if fromScratch { return true }
        // "the" may stand in "write the music for a film", "whole" in "a whole song".
        let article = list.contains { word in ["a", "an"].contains(word) }
        guard !list.contains(where: { word in Self.own.contains(word) && !(verb == .write && word == "the") && !(article && ["whole", "entire"].contains(word)) }), !Self.oblique.contains(head) else { return false }
        guard !hasPlace(after), !pointsAtTheSong(after) else { return false }
        if after.indices.contains(where: { index in names(aModel: after[index...]) }) { return asked || noun != .style }
        // "make a longer song" changes the open one; "write a slower song" and "a song that makes me feel better" do not.
        let compared = (before + (noun == .piece ? after.prefix { token in !Self.relatives.contains(token.word) } : after)).contains { token in Self.isComparative(token.word) }
        guard !compared || (verb == .write && noun == .piece) else { return false }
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
        if asked { return noun == .style || noun == .backing || styled || !list.isEmpty || next.map(opensADescription) ?? true }
        // Nothing asks for it: "a calm handpan track in D minor", «лоу-фай бит для учебы». «Подложка в до миноре: саксофон, бит…» is how a part is asked for (build 65).
        let described = styled || list.contains { word in !["a", "an", "some", "один", "одну"].contains(word) }
        // "Jazz", "dark techno" may be a wish for the open song; "a slow blues in A", «мелодичный хаус с вокалом» describe a new one.
        if noun == .style { return !list.contains("little") && !Self.sketches.contains(where: head.contains) && next.map { word in ["in", "в"].contains(word) || opensADescription(word) } ?? false }
        if let next, ["in", "в"].contains(next) { return described || (noun != .backing && !list.isEmpty) }
        if list.contains(where: { word in ["a", "an", "some", "new"].contains(word) || word.hasPrefix("нов") }) || (styled && (noun != .beat || next != nil)) { return true }
        guard described || noun == .backing else { return false }
        return next.map(opensADescription) ?? (described && (noun == .backing || (russian && noun == .piece)))
    }

    /// "a techno beat", «техно-трек».
    private var styled: Bool { before.indices.contains(where: isStyle) || head.contains("-") }

    /// Over a song with nothing in it: the words describe the music that is wanted («грустное пианино, дождь за окном», "I want a handpan and a flute, calm").
    /// An edit ("add strings", "make it jazzier", "in A minor"), a sketch, a question, one line or part of a song and a drum pattern are none.
    var describesASong: Bool {
        guard verb != .edit, let first = words.first, !words.contains(where: { token in Self.sketches.contains(where: token.word.contains) }) else { return false }
        let model = names(aModel: words)
        if verb != .none, let noun, noun != .inside {
            return model || (!before.contains { token in Self.own.contains(token.word) } && !hasPlace(after) && !(before + after).contains { token in Self.isComparative(token.word) })
        }
        guard !model else { return true }
        guard verb == .none || verb == .wish, !Self.questions.contains(first.word), !["it", "this", "that", "это"].contains(first.word), !["in", "at", "в", "на"].contains(first.word), !hasPlace(words), !isDrumPattern else { return false }
        if first.word == "как", words.contains(where: { token in Self.isInfinitive(token.word) }) { return false }    // «как добавить бас»
        // "Rock drums bass guitar", "piano chords and a bass line" is a band; "a walking bass line" one line of it.
        func named(_ index: Int) -> Bool { Self.noun(words[index].word) == .inside || (verb == .wish && Self.isInstrument(words[index].word)) }
        let lines = words.indices.filter { index in named(index) && !(index > words.startIndex && named(index - 1) && (words[index - 1].word == "bass" || !words[index - 1].word.hasSuffix("s"))) }
        guard verb == .wish else { return noun != .inside || words.contains(where: \.comma) || lines.count > 1 }
        // "I want strings" asks for one line, "I want a sad piano" for music.
        guard !words.contains(where: { token in Self.own.contains(token.word) || Self.isComparative(token.word) }) else { return false }
        return lines.count > 1 || (lines.count == 1 && noun == nil && words.indices.contains { index in !named(index) && !Self.isSmall(words[index].word) })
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
        let beat = noun == .beat && verb != .write && !styled, bare = beat || (verb == .make && before.isEmpty && !head.contains("-"))
        if russian, noun != nil, let first = list.first, Self.isPart(first.word), !(verb == .write && list.filter { token in Self.isPart(token.word) }.count > 1) { return true }
        for index in list.indices {
            let word = list[index].word, from = ["с", "со"].contains(word)
            if word == "with", !beat { return false }
            guard from || Self.places.contains(word) || (word == "из" && bare) || (word == "of" && beat) else { continue }
            for at in list.indices.suffix(from: index + 1).prefix(5) {
                let name = list[at].word, last = list[at - 1].word
                if name == "half", at + 1 < list.endIndex, ["a", "an", "time"].contains(list[at + 1].word) { break }   // "for half an hour"
                if Self.isPart(name) {
                    if Self.isBar(name), last.first?.isNumber == true, at < index + 3 || !["first", "last", "these", "перв", "послед", "эти"].contains(where: list[at - 2].word.hasPrefix) { break }
                    if list[index...].contains(where: { token in Self.elsewhere.contains(where: token.word.hasPrefix) }) { return false }
                    if at + 1 < list.endIndex, list[at + 1].word == "of", !list[(at + 2)...].contains(where: { token in Self.noun(token.word) != nil }) { return false }
                    // «С большим припевом» describes the piece; «с припева», and «с повтором припева» of a bare track, names a place.
                    if from, Self.isInstrumental(name) || ["интро", "аутро"].contains(name) || (at > index + 1 && !bare && !Self.isAdjective(last)) { break }
                    return true
                }
                if Self.prepositions.contains(name) || Self.noun(name) == .piece { break }
            }
            if from, !bare { return false }
        }
        return false
    }
    private static func isPart(_ word: String) -> Bool {
        isBar(word) || partNames.contains(word) || (noun(word) == .inside && (AssistantRoute.sectionKinds.contains { stems in AssistantRoute.has([word], stems) } || partStems.contains(where: word.hasPrefix)))
    }
    private static func isBar(_ word: String) -> Bool { ["bar", "bars", "measure", "measures"].contains(word) || word.hasPrefix("такт") }

    /// "for this track", «под эту мелодию», "under the piano", «бит для песни»: what plays already. "For my wife", "for the gym" is a purpose, and a
    /// new song may stand on these chords.
    private func pointsAtTheSong(_ list: ArraySlice<Word>) -> Bool {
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
        if ["create", "compose", "write", "generate", "produce", "сочин", "напиш", "написать", "созда", "придума", "сгенерир"].contains(where: word.hasPrefix) { return .write }
        if ["want", "need", "give", "хочу", "хочется", "хотим", "нужен", "нужна", "нужно", "нужны", "надо", "дай", "дайте"].contains(word) { return .wish }
        return editVerbs.contains(word) || editStems.contains(where: word.hasPrefix) ? .edit : .none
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
    private static let relatives: Set<String> = ["that", "which", "who", "where", "so", "but", "because", "while", "который", "которая", "которую", "которое", "где", "но"]
    private static let vague: Set<String> = ["something", "anything", "что-то", "что-нибудь", "чего-то", "чего-нибудь", "нечто"]
    private static let others = ["another", "different", "other", "else", "new", "друг", "нов", "иной", "иную", "еще"]
    private static let complaints: Set<String> = ["too", "is", "are", "isn", "doesn", "sounds", "feels", "needs", "слишком", "не", "звучит", "нужен", "нужна", "нужно", "нужны", "надо", "кажется", "должен", "должна", "должно", "мешает"]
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
        "share", "undo", "redo", "clear", "play", "stop", "show", "hide", "shift", "transpose", "speed", "quantize", "humanize", "listen"]
    private static let editStems = ["добав", "убери", "убрат", "убира", "удали", "замени", "поменя", "меняй", "измени", "исправ", "передела", "поправ", "перенес", "перевед", "оставь", "остави", "поставь", "постави", "вставь", "встави", "включ", "выключ", "попробу", "использ", "запиш", "запис",
        "сохран", "повтор", "продли", "сократи", "удвой", "укороти", "удлини", "подними", "опусти", "увелич", "уменьш", "ускор", "замедл", "приглуш", "усиль", "ослаб", "перепиш", "перепис", "переработ", "улучш", "доработ", "допиш", "закончи", "продолж", "разнообраз", "упрост",
        "назов", "переимен", "очист", "отмени", "верни", "возьми", "положи", "сдвин", "перемест", "скопир", "дублир", "раздел", "объедин", "примени", "преврат", "преобраз", "смени", "сними", "сведи", "сотри", "загруз", "экспорт", "покаж", "показ", "послуш", "сыграй", "играй", "стоп"]

    private static let beats: Set<String> = ["beat", "groove", "shuffle", "бит", "бита", "биту", "битом", "бите", "биты", "битов", "битик", "грув", "грува", "груву", "грувом", "груве", "шаффл"]
    private static let backings: Set<String> = ["backing", "play-along", "playalong", "accompaniment", "минус", "минуса", "бэк-трек", "бэктрек", "бэкинг"]
    private static let backingStems = ["подложк", "минусовк", "аккомпанемент", "аккомпанимент"]
    private static let pieces: Set<String> = ["song", "track", "tune", "composition", "instrumental", "music", "form", "piece", "ballad", "waltz", "soundtrack", "soundscape", "lullaby", "anthem", "jam", "medley", "theme", "jingle", "banger", "duet", "trio", "quartet", "symphony", "sonata", "etude", "nocturne", "prelude", "hymn", "standard",
        "форма", "форму", "формы", "тема", "тему", "марш", "джем", "хит", "дуэт", "трио", "квартет", "концерт", "стандарт"]
    private static let pieceStems = ["песн", "песен", "трек", "композици", "инструментал", "музык", "пьес", "баллад", "вальс", "саундтрек", "колыбельн", "заставк", "джингл", "этюд", "прелюди", "ноктюрн", "сонат", "симфони", "гимн"]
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
