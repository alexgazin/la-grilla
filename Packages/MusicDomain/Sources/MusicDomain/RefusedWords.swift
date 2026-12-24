import Foundation

// MARK: - 84 · What the words leave out

/// 84 · What a text leaves out: "no drums", «без таблы и дарбуки», "no kanun, sitar or oud", «контрабас не нужен», "anything but a tabla", "a cello
/// instead of a piano". Every word looks at the ones beside it, so what stands at a place is read once.
final class RefusedWords {
    let words: [String]
    /// What a word names: a catalog instrument (`id`), another layer of a song or a style, and in how many words; `length` 0 for any other word.
    /// `stops`: an instrument or the beat, which a refusal does not reach past.
    private struct Name { var id: String?, length = 0, stops = false, isStyle = false }
    private var names: [Name?]
    /// Where the word stands that leaves out the one at a place, and the last refusing word up to it in its sentence; -1 for none.
    private var places: [Int?], refusers: [Int?]

    init(_ words: [String]) {
        self.words = words
        names = Array(repeating: nil, count: words.count)
        places = Array(repeating: nil, count: words.count)
        refusers = places
    }

    private static let known = ReadOnce<[String], [Int]>()
    /// Where the word stands that leaves out the one at `index` ("no", «без», the «не» of «не надо»); nil when it is wanted.
    static func place(_ words: [String], at index: Int) -> Int? {
        guard mayRefuse(words, at: index) else { return nil }
        let place = known(words) { let text = RefusedWords(words); return words.indices.map { text.place($0) ?? -1 } }[index]
        return place < 0 ? nil : place
    }
    /// A word before it in its sentence, or soon after it, leaves something out: most texts refuse nothing.
    private static func mayRefuse(_ words: [String], at index: Int) -> Bool {
        if words[(index + 1)...].prefix(8).contains(where: later.contains) { return true }
        var back = index - 1
        while back >= 0, words[back] == "," || !InstrumentRequest.isPunctuation(words[back]) {
            if refuses(words, back) { return true }
            back -= 1
        }
        return false
    }

    func place(_ index: Int) -> Int? {
        if let known = places[index] { return known < 0 ? nil : known }
        guard !InstrumentRequest.isPunctuation(words[index]) else { return nil }
        // The second word of a name goes with the first: "no string orchestra", «без трубчатых колоколов». "No upright bass" leaves the others.
        if !InstrumentRequest.isBassWord(words[index]), let first = [index - 1, index - 2].first(where: { $0 >= 0 && name($0).stops && name($0).length > index - $0 }) {
            let place = place(first)
            places[index] = place ?? -1
            return place
        }
        // A list is read from its first item on: each one goes on where the one before it was left out.
        var list = [index]
        while refuser(index) >= 0, places[list[list.count - 1]] == nil, let item = itemBefore(list[list.count - 1]) { list.append(item.start) }
        for item in list.reversed() where places[item] == nil { places[item] = after(item) ?? inList(item) ?? before(item) ?? -1 }
        return places[index].flatMap { $0 < 0 ? nil : $0 }
    }

    /// How many words the name at `index` takes, 0 for a word that names nothing.
    func length(_ index: Int) -> Int { name(index).length }
    /// The word that describes the refused item at `index` goes with it: «без рока и электронных битов», «электронные биты не нужны».
    func kind(of index: Int) -> Int? { index > 0 && Self.isAdjective(words[index - 1]) && (after(index) != nil || itemBefore(index) != nil) ? index - 1 : nil }

    private func at(_ index: Int) -> String { words.indices.contains(index) ? words[index] : "" }
    private func ends(_ index: Int) -> Bool { !words.indices.contains(index) || InstrumentRequest.isPunctuation(words[index]) }

    private func refuser(_ index: Int) -> Int {
        guard index >= 0, words[index] == "," || !InstrumentRequest.isPunctuation(words[index]) else { return -1 }
        if let known = refusers[index] { return known }
        var start = index
        while start > 0, refusers[start - 1] == nil { start -= 1 }
        var last = start > 0 ? refusers[start - 1] ?? -1 : -1
        for place in start...index {
            if words[place] != ",", InstrumentRequest.isPunctuation(words[place]) { last = -1 } else if Self.refuses(words, place) { last = place }
            refusers[place] = last
        }
        return last
    }

    private func name(_ index: Int) -> Name {
        if let known = names[index] { return known }
        let found = Self.read(words, at: index)
        names[index] = found
        return found
    }
    private static func read(_ words: [String], at index: Int) -> Name {
        let word = words[index]
        guard !InstrumentRequest.isPunctuation(word) else { return Name() }
        if let found = InstrumentRequest.match(words, at: index) {
            // «Медных духовых», "string orchestra", «струнного квартета» are one name.
            let next = index + found.length, isWhole = next < words.count && !InstrumentRequest.isPunctuation(words[next])
                && (MusicStyleProfile.isWinds(words[next]) || ["инструмент", "quartet", "quintet", "квартет", "квинтет"].contains { words[next].hasPrefix($0) } || InstrumentRequest.match(words, at: next)?.entry.id == found.entry.id)
            return Name(id: found.entry.id, length: found.length + (isWhole ? 1 : 0), stops: true)
        }
        if InstrumentRequest.isBeatWord(word) {
            // "No rhythm guitar" is no word about the beat: the guitar is the one refused.
            if InstrumentRequest.isRhythmGuitar(words, at: index) { return Name() }
            // "Drum and bass" is a style.
            let style = isCompound(word) || word.hasPrefix("drum'n") ? 1 : word == "drum" ? styleLength(words, at: index) : 0
            return Name(length: max(1, style), stops: style == 0, isStyle: style > 0)
        }
        if let drive = InstrumentRequest.distortedGuitar(words, at: index) {
            // «Дисторшн баса» is one thing, "distortion on the drums" is not.
            let isBass = drive == 0 && index + 1 < words.count && (InstrumentRequest.isBassWord(words[index + 1]) || InstrumentRequest.isBeatWord(words[index + 1]))
            return Name(length: isBass ? 2 : 1, stops: true)
        }
        let isBass = InstrumentRequest.isBassWord(word), isLayer = isBass || InstrumentRequest.keysWords.contains(word) || isWish(word) || layers.contains { word.hasPrefix($0) }
        if isLayer || InstrumentRequest.isSynthWord(word) || BackgroundWish.isPad(words, at: index) || MusicStyleProfile.isWinds(words, at: index) || isLine(word) {
            guard index + 1 < words.count, !InstrumentRequest.isPunctuation(words[index + 1]) else { return Name(length: 1) }
            // "No bass handpan cello", "no vocals jazz", «без вокала рок»: they are over where another instrument or a style begins; "no bass clarinet",
            // "no vocal jazz" and "no bass house" are one name.
            let isOne = !isLayer || (isBass && bassNames.contains { words[index + 1].hasPrefix($0) }), isWhole = isRussian(word) ? !isAdjective(word) : word.hasSuffix("s") && !isBass || isWish(word)
            return Name(length: 1, stops: (!isOne && InstrumentRequest.match(words, at: index + 1) != nil) || (isWhole && styleLength(words, at: index + 1) > 0))
        }
        let style = styleLength(words, at: index)
        return style == 0 && isCompound(word) ? Name(length: 1, isStyle: true) : Name(length: style, isStyle: style > 0)
    }
    private static func styleLength(_ words: [String], at index: Int) -> Int {
        StyleBand.tableStyle(at: index, in: words)?.length ?? RulesBackingComposer.genre(startingAt: index, in: words)?.length ?? (RulesBackingComposer.refusedStyles.contains(words[index]) ? 1 : 0)
    }
    /// "Hip-hop", «дип-хаус», «инди-рока»: a word of several parts is a style where one of them is.
    static func isCompound(_ word: String) -> Bool {
        guard word.contains("-") else { return false }
        let parts = word.split(separator: "-").map(String.init)
        return parts.count > 1 && !parts.contains(where: InstrumentRequest.negations.contains) && parts.indices.contains { styleLength(parts, at: $0) > 0 }
    }
    /// How many words the item at `index` takes: a style may have two names («инди рок», "jazz rock"), and a sound a word for what of it ("string section",
    /// «гитарного соло», "808 bass").
    private func size(_ index: Int) -> Int {
        let own = name(index), next = index + own.length
        guard own.length > 0, next < words.count else { return own.length }
        if own.isStyle { return own.length + (name(next).isStyle ? name(next).length : 0) }
        return own.length + (Self.sections.contains { words[next].hasPrefix($0) } || (words[index] == "808" && InstrumentRequest.isBassWord(words[next])) ? 1 : 0)
    }
    private static let sections = ["section", "band", "ensemble", "trio", "pad", "line", "riff", "lick", "solo", "part", "chord", "sound", "sample", "loop", "stab", "секци", "групп", "ансамбл", "трио", "пэд", "лини", "риф", "соло", "парти", "аккорд", "звук", "сэмпл", "семпл", "луп", "перебор", "запил"]
    /// Other layers a refusal may begin its list with: «без вокала и саксофона», "no effects or pads".
    private static let layers = ["vocal", "voice", "singing", "вокал", "голос", "пени", "effect", "эффект", "chord", "аккорд", "arpeggi", "арпедж", "noise", "шум", "sample", "сэмпл", "семпл", "background", "фон"]
    /// What else people want none of: "no copyright jazz" is jazz, "no intro piano ballad" a piano ballad.
    private static func isWish(_ word: String) -> Bool { ["lyric", "words", "singing", "copyright", "intro", "outro", "autotune", "reverb", "swear", "rush", "frill", "nonsense", "слов", "текст", "вступлен", "концовк", "интро", "аутро", "автотюн", "ревер", "спешк", "остановк", "пауз", "сомнен", "изыск"].contains { word.hasPrefix($0) } }
    /// What a bass is besides the song's bass line: "bass clarinet", «басовая флейта».
    private static let bassNames = ["guitar", "drum", "line", "clarinet", "flute", "recorder", "sax", "trombone", "synth", "гитар", "барабан", "лини", "кларнет", "флейт", "труб", "синт"]
    /// What belongs to the sound of an instrument: "piano with no reverb and drums", «барабаны без тарелок и пианино» want the second.
    private static func isTrait(_ word: String) -> Bool {
        !word.hasPrefix("аккордео") && ["cymbal", "hat", "hi-hat", "fill", "pedal", "vibrato", "reverb", "effect", "noise", "strum", "chord", "тарел", "сбив", "педал", "вибрато", "ревер", "эффект", "шум", "аккорд", "бой", "боя"].contains { word.hasPrefix($0) }
    }
    /// So does its drive: "guitar without distortion and piano", «гитара без дисторшна и пианино».
    private func isDrive(_ index: Int) -> Bool { name(index).length == 1 && ["distortion", "overdrive", "дисторш", "овердрайв", "перегруз"].contains { words[index].hasPrefix($0) } }
    /// The same, but not before a bare "and": "no solo and bass guitar" wants the bass; «без соло, баса и барабанов» leaves out all three.
    private static func isLine(_ word: String) -> Bool { ["solo", "соло", "melod", "мелод", "lead", "лид"].contains { word.hasPrefix($0) } }

    // MARK: A word that leaves out

    /// More words that leave out what follows them.
    private static let leaving: Set<String> = ["sans", "w/o", "doesn't", "shouldn't", "вместо", "заместо", "взамен", "исключением"]
    private static let omitting: Set<String> = [
        "exclude", "excluding", "excluded", "omit", "omitting", "omitted", "skip", "skipping", "remove", "removing", "removed", "disable", "delete", "ditch", "lose", "forget", "hate",
        "исключи", "исключите", "исключить", "исключая", "исключен", "исключена", "исключено", "исключены", "убери", "уберите", "убрать", "убрав", "убирай", "убирайте", "убирать",
        "удали", "удалите", "удалить", "удаляй", "удаляйте", "удалять", "выкинь", "выкиньте", "выкинуть", "выруби", "вырубите", "вырубить", "избегай", "избегайте", "избегать", "избегая", "забудь", "забудьте", "ненавижу",
    ]
    /// Words that need the one before them: "leave out", "take out", "turn off", "get rid of", "steer clear of", "tired of", "stay away from", «откажись от», «устал от».
    private static let omittingPairs: [String: [String]] = ["out": ["leav", "tak"], "off": ["turn", "switch"], "of": ["rid", "clear", "tired", "sick"], "from": ["away", "refrain", "free"], "от": ["отка", "уста"], "stand": ["can't", "cannot"]]
    /// "I hate you", "lose ourselves in the drums", "love and hate with a piano" and «забудь обо всем» speak of no sound.
    private static let nobody: Set<String> = ["you", "me", "him", "her", "us", "them", "it", "everything", "still", "with", "in", "to", "тебя", "меня", "его", "ее", "нас", "вас", "это", "обо"]
    static func omits(_ words: [String], _ index: Int) -> Bool {
        let next = index + 1 < words.count ? words[index + 1] : ""
        guard !nobody.contains(next), !next.hasSuffix("self"), !next.hasSuffix("selves") else { return false }
        // "Stay away from the drums", not "far away from home".
        if let pairs = omittingPairs[words[index]], index > 0 { return pairs.contains { words[index - 1].hasPrefix($0) } && (words[index - 1] != "away" || (index > 1 && ["stay", "keep", "steer", "shy", "well"].contains(words[index - 2]))) }
        return omitting.contains(words[index]) && !["love and hate", "nothing to lose"].contains(words[max(0, index - 2)...index].joined(separator: " "))
    }
    /// In an edit of a song that is there, «тут нет скрипки» asks for one. For the beat (`verbs` false), the parser itself takes out what "remove the drums in
    /// the chorus" names, and "the drums don't play" and «барабаны не нравятся» are complaints.
    static func inEdit(_ words: [String], at index: Int, verbs: Bool = true) -> Bool {
        guard let place = place(words, at: index) else { return verbs && isTakenOut(words, index) }
        return !["нет", "нету"].contains(words[place]) && (verbs || !(omits(words, place) || (place + 1 < words.count && ["play", "играет", "играют", "нравится", "нравятся", "люблю"].contains(words[place + 1]))))
    }
    /// "Take the violin out in the chorus", "switch the strings off please": here a part of the song or anything else may follow.
    private static func isTakenOut(_ words: [String], _ index: Int) -> Bool {
        words[..<index].suffix(3).contains { ["take", "turn", "switch", "leave"].contains($0) } && words[(index + 1)...].prefix(2).contains { ["out", "off"].contains($0) }
    }
    /// «Тут нет барабанов, добавь», «почему нет баса» and «нет скрипки, хочу скрипку» ask for what is not there; «нет пианино, хочу гитару» does not.
    static func asksBack(_ words: [String], for thing: Int) -> Bool {
        func sound(_ index: Int) -> String? {
            let name = read(words, at: index)
            return name.length == 0 || name.isStyle ? nil : name.id ?? (InstrumentRequest.isBeatWord(words[index]) ? "beat" : String(words[index].prefix(3)))
        }
        return words.indices.contains { place in
            guard DrumWish.wishes.contains(where: { words[place].hasPrefix($0) }), place == 0 || !InstrumentRequest.negations.contains(words[place - 1]) else { return false }
            if ["почему", "где"].contains(words[place]) { return true }
            let clause = words[(place + 1)...].indices.prefix { !InstrumentRequest.isPunctuation(words[$0]) }
            return clause.lazy.compactMap(sound).first.map { $0 == sound(thing) } ?? (place > thing)
        }
    }
    /// "Can't live without drums", "not the same without drums", «не обойтись без барабанов», «без барабанов никуда», «без барабанов никак»: they are a must.
    static func isMust(_ words: [String], _ index: Int) -> Bool {
        guard ["without", "без"].contains(words[index]) else { return false }
        let before = Array(words[..<index].reversed().prefix(5).prefix { !InstrumentRequest.isPunctuation($0) }), after = words[(index + 1)...].prefix(6).prefix { !InstrumentRequest.isPunctuation($0) }
        if ["not", "never", "не", "нельзя", "никуда", "никак", "куда"].contains(before.first) || after.contains(where: ["никуда", "никак"].contains) { return true }
        if ["live", "do", "go", "same", "complete"].contains(before.first) { return before.contains { ["can't", "cannot", "no", "not", "never", "isn't", "wouldn't"].contains($0) } }
        return (before.prefix(1) + after).contains { $0.hasPrefix("обой") } && (before.dropFirst().first == "не" || after.contains("не"))
    }
    /// How sounds stand to each other: "drums that do not overpower the handpan", «скрипка не громче хэндпана», "not over the piano"; and words that
    /// encourage: "don't be afraid of loud drums", «не жалей барабанов».
    private static let beside = [
        "overpower", "overshadow", "overwhelm", "drown", "mask", "cover", "distract", "clash", "interfer", "compet", "bury", "buri", "fight", "dominat", "doubl", "losing", "lost", "louder", "quieter", "higher", "lower",
        "глуш", "заглуш", "перебива", "перебьют", "перекр", "меша", "отвлека", "спорит", "спорят", "забива", "подавля", "давил", "давит", "давят", "лезл", "лезут", "теря", "утон", "дублир", "повторя", "конкурир", "громче", "тише", "выше",
        "ниже", "поверх", "вместо",
        "afraid", "shy", "worry", "hesitat", "overdo", "overload", "complicat", "бойся", "бойтесь", "жале", "стесня", "эконом", "перегруж", "усложн",
    ]
    /// The word keeps the sound that follows it though "not" stands before it.
    /// After "no" and «без» only what is done to the sound: "without drowning the handpan", «без заглушения хэндпана»; "no dominating guitars" and «без
    /// заглушенных гитар» are guitars.
    static func keeps(_ words: [String], _ index: Int, after refusal: String) -> Bool {
        // "No harmon mute trumpet" names a mute.
        if words[index] == "mute", ["no", "without"].contains(refusal), index == 0 || words[index - 1] != "to" { return false }
        if keeping.contains(words[index]) || ["than", "over", "top", "чем"].contains(words[index]) { return true }
        guard beside.contains(where: { words[index].hasPrefix($0) }) else { return false }
        return !["no", "without", "без"].contains(refusal) || words[index].hasSuffix("ия") || words[(index + 1)...].prefix(2).contains { articles.contains($0) || ["my", "your", "our"].contains($0) }
    }

    /// Verbs whose refusal keeps the sound: "don't lose the bass", «не надо убирать барабаны».
    static let keeping: Set<String> = omitting.union([
        "drop", "mute", "touch", "change", "replace", "stop", "leave", "хватает", "забывай", "забывайте", "забывать", "теряй", "теряйте", "терять", "выключай", "выключайте", "выключать",
        "трогай", "трогайте", "трогать", "меняй", "меняйте", "менять", "заменяй", "заменяйте", "заменять",
    ])

    /// "Don't skip the drums", «никогда не убирай барабаны».
    private static func isNegated(_ words: [String], _ verb: Int) -> Bool {
        words[..<verb].reversed().prefix(3).prefix { !InstrumentRequest.isPunctuation($0) }.contains { InstrumentRequest.negations.contains($0) || ["never", "никогда", "нельзя"].contains($0) }
    }

    /// "More rock than jazz", «скорее рок, чем джаз» name the rock, "less jazz than rock" too.
    private static func outweighs(_ words: [String], _ index: Int) -> Bool {
        let before = max(0, index - 6)..<index
        return index + 1 < words.count && styleLength(words, at: index + 1) > 0 && before.contains { styleLength(words, at: $0) > 0 }
            && !before.contains { ["less", "fewer", "меньше", "поменьше"].contains(words[$0]) }
    }

    /// The words `refuses` looks closer at.
    private static let refusing = InstrumentRequest.negations.union(omitting).union(omittingPairs.keys).union(leaving).union(["but", "than", "чем", "less", "fewer", "меньше", "поменьше", "minus", "without", "без", "нет", "нету", "nothing", "ничего", "never"])
    /// The word at `index` leaves out what follows it: "no", «без», "instead of", "rather than", "anything but".
    static func refuses(_ words: [String], _ index: Int) -> Bool {
        guard refusing.contains(words[index]) else { return false }
        let word = words[index], last = index > 0 ? words[index - 1] : "", next = index + 1 < words.count ? words[index + 1] : ""
        // "Why not add a piano", «почему бы не добавить пианино».
        if ["not", "не"].contains(word), last == "why" || (last == "бы" && index > 1 && words[index - 2] == "почему") { return false }
        // "Don't skip the drums" keeps them.
        if omits(words, index) { return !isNegated(words, index) }
        switch word {
        // "Anything but jazz", "any style but rock".
        case "but": return ["anything", "everything", "all"].contains(last) || (index > 1 && ["any", "all"].contains(words[index - 2]) && ["style", "genre", "instrument", "sound"].contains { last.hasPrefix($0) })
        case "вместо": return last != "не"
        case "of": return (["instead", "free"].contains(last) || (["place", "lieu"].contains(last) && index > 1 && words[index - 2] == "in")) && !["that", "this", "it", "them"].contains(next)
        case "than": return last == "other" || words[..<index].reversed().prefix(6).prefix { !InstrumentRequest.isPunctuation($0) }.contains("rather") || outweighs(words, index)
        case "чем": return outweighs(words, index)
        // "Less rock, more jazz"; "less drums" are drums.
        case "less", "fewer", "меньше", "поменьше": return index + 1 < words.count && styleLength(words, at: index + 1) > 0 && last != "or" && !InstrumentRequest.negations.contains(last)
        case "minus": return !next.isEmpty && next != "one"
        case "without", "без": return !isMust(words, index)
        // «Нет ничего лучше пианино», «слов нет, пианино».
        case "нет", "нету": return next != "ничего" && !isGenitive(last) && !asksBack(words, for: words.indices.first { $0 > index && read(words, at: $0).length > 0 } ?? index)
        // "Nothing electronic", «ничего ритмичного»; "nothing fancy", "nothing beats a piano" and "nothing but drums" refuse no sound.
        case "nothing", "ничего": return (InstrumentRequest.isBeatWord(next) && next != "beats") || InstrumentRequest.isArtificial(next) || InstrumentRequest.isSynthWord(next)
        case "never": return DrumWish.fillers.contains(next)
        default: return InstrumentRequest.negations.contains(word) || leaving.contains(word)
        }
    }

    /// Up to two words may stand between it and the name, and any number of small ones ("no need for a tabla", «не хочу больше слышать гитару»). A break
    /// or another name ends it: «без ударных: живой хэндпан» leaves out the drums, not the handpan; "or" carries it on.
    private func before(_ index: Int) -> Int? {
        let place = refuser(index - 1)
        guard place >= 0, index - place <= 6, !spares(place) else { return nil }
        // «Не с гитарой, а со скрипкой», "not with a guitar".
        let start = ["with", "с", "со"].contains(at(place + 1)) ? place + 2 : place + 1
        guard start <= index else { return nil }
        let between = start..<index
        // "Don't forget to add a tabla", «не только гитара», "not the only guitar".
        if between.contains(where: { Self.keeps(words, $0, after: words[place]) || Self.omits(words, $0) })
            || between.prefix(["to", "the"].contains(at(place + 1)) ? 2 : 1).contains(where: { InstrumentRequest.asksAfterAll.contains(words[$0]) })
            // "No singing just piano", «без остановки играет пианино», "not complete without a piano".
            || between.contains(where: { ["just", "only", "только", "просто", "лишь", "играет", "играют", "звучит", "звучат"].contains(words[$0]) || Self.isMust(words, $0) }) { return nil }
        guard between.lazy.filter({ !DrumWish.fillers.contains(self.words[$0]) }).count < 3,
              !between.contains(where: { InstrumentRequest.breaks.contains(words[$0]) || (name($0).stops && !InstrumentRequest.alternatives.contains(words[$0 + 1])) }) else { return nil }
        // «Не громкая скрипка» is a violin, and so is «не громко скрипка»; «не громкая скрипка, а флейта» is none.
        if words[place] == "не", start < index, Self.isRussian(words[start]), Self.isAdjective(words[start]) || (words[start].hasSuffix("о") && !Self.needs.contains(words[start]) && !["должно", "было", "слышно"].contains(words[start])),
           name(start).length == 0, !name(index).isStyle, !isReplaced(index) { return nil }
        // «Без спешки джаз» wants it: the word stands in another case than «без» asks for.
        if words[place] == "без", start < index, Self.isRussian(words[index]), !mayBeGenitive(index) { return nil }
        // One thing takes the place of another: «вместо рока джаз», "instead of electronic drums live ones".
        if swaps(place) {
            if Self.isRussian(words[index]), !mayBeGenitive(index) { return nil }
            if between.contains(where: { name($0).isStyle ? Self.isRussian(words[$0]) && !Self.isAdjective(words[$0]) : name($0).length > 0 || Self.isThing(words[$0]) }) { return nil }
        }
        return place
    }

    /// «Не пианино, а орган», «не громкая скрипка, а флейта».
    private func isReplaced(_ index: Int) -> Bool {
        let end = index + max(1, name(index).length), join = at(end) == "," ? end + 1 : end
        return at(join) == "а" && words[(join + 1)...].indices.prefix { !InstrumentRequest.isPunctuation(words[$0]) }.contains { name($0).stops }
    }

    /// The refusing word at `index` names what is replaced: it reaches one name.
    func swaps(_ index: Int) -> Bool { ["of", "вместо", "заместо", "взамен"].contains(words[index]) }

    /// The "except" at `index` takes its word out of a refusal: "no drums except a tabla", «ничего, кроме таблы».
    func spares(_ index: Int) -> Bool {
        // "Remove everything but the piano"; "no drums, anything but a tabla" refuses both.
        if words[index] == "but", index > 1 { return InstrumentRequest.negations.contains(words[index - 2]) || Self.omitting.contains(words[index - 2]) || Self.omittingPairs[words[index - 2]] != nil }
        guard ["except", "кроме", "than"].contains(words[index]), at(index - 1) != "rather" else { return false }
        return words[..<(at(index - 1) == "," ? index - 1 : index)].reversed().prefix { !InstrumentRequest.isPunctuation($0) }.contains { InstrumentRequest.negations.contains($0) || Self.omitting.contains($0) || ["nothing", "none", "ничего", "никого"].contains($0) }
    }

    private static let nots: Set<String> = ["не", "not", "aren't", "isn't", "shouldn't", "mustn't", "won't", "don't", "doesn't"], nones: Set<String> = ["no", "none", "нет"]
    private static let needs: Set<String> = ["надо", "нужно", "нужен", "нужна", "нужны", "нада", "хочу", "хотим", "хочется", "требуется", "требуются", "добавляй", "добавлять", "используй", "использовать", "ставь", "ставить",
                                             "needed", "wanted", "necessary", "required", "welcome", "used"]
    /// The same, where nothing follows: "drums should not play", «пианино не нравится»; "the bass should not play too loud" keeps it.
    private static let plays: Set<String> = ["play", "allowed", "играют", "играет", "нравится", "нравятся", "люблю", "подходит", "подходят", "включай", "включать", "будет"]
    /// "Drums are unnecessary", "with the piano removed", «барабаны тут лишние», «пианино убрать»; "a piano to forget" is no refusal.
    private static let needless: Set<String> = omitting.filter { isRussian($0) || $0.hasSuffix("ed") }.union([
        "unnecessary", "unwanted", "forbidden", "banned", "лишний", "лишняя", "лишнее", "лишние", "нежелателен", "нежелательна", "нежелательно", "нежелательны", "запрещен", "запрещена", "запрещено", "запрещены",
    ])
    /// Words that may leave out what stands before them, and those that leave out a whole list.
    private static let verdicts = nots.union(needless), later = verdicts.union(nones).union(["out", "off", "ни"])

    /// A refusal right after the word: «контрабас не нужен», «ударных не должно быть», "strings are not needed", "tabla: no", «пианино: не надо», "leave the
    /// drums out"; «томбак и дарбука не нужны» refuses both. «Бас не надо менять» and «барабаны не должны быть громкими» refuse nothing.
    func after(_ index: Int) -> Int? { after(index, joined: false) }
    private func after(_ index: Int, joined: Bool) -> Int? {
        if let comma = [index + 1, index + 2].first(where: { [",", "?"].contains(at($0)) }), Self.nones.contains(at(comma + 1)), at(comma + 1) != "нет" || !InstrumentRequest.isBeatWord(words[index]),
           ends(comma + 2), name(index).length == comma - index { return comma + 1 }
        let end = index + max(1, name(index).length)
        if at(end) == ",", Self.nots.contains(at(end + 1)), Self.needs.contains(at(end + 2)), ends(end + 3) { return end + 1 }
        if ["left", "taken"].contains(at(end)), at(end + 1) == "out", ends(end + 2) { return end }
        // "Piano yes, drums no", "turn the piano off".
        if ["no", "off"].contains(at(end)), ends(end + 1) { return end }
        // «Пианино не нужно, барабаны тоже».
        if ["тоже", "too", "either"].contains(at(end)), ends(end + 1), Self.needs.contains(at(index - 2)), Self.nots.contains(at(index - 3)) { return index - 3 }
        if let out = [index + 1, index + 2].first(where: { at($0) == "out" }), max(1, name(index).length) == out - index, ends(out + 1) || InstrumentRequest.breaks.contains(at(out + 1)),
           let verb = (max(0, index - 3)..<index).last(where: { words[$0].hasPrefix("leav") || words[$0].hasPrefix("tak") || words[$0] == "keep" }) { return Self.isNegated(words, verb) ? nil : out }
        var next = end
        while next < words.count, next - end < 3 {
            let word = words[next]
            // «Томбак, дарбука и бубен не нужны»; «хэндпан, бас и барабаны не нужны» wants the handpan.
            let goesOn = word == "," && next + 1 < words.count && ((isHandDrum(index) && isHandDrum(next + 1)) || isSentence(index))
            if !joined, goesOn || ["и", "или", "and", "or"].contains(word), next + 1 < words.count, words[(next + 2)...].prefix(goesOn ? 8 : 3).contains(where: Self.verdicts.contains), name(next + 1).length > 0,
               Self.isGenitive(words[index]) == Self.isGenitive(words[next + 1]) { return after(next + 1, joined: !goesOn) }
            if InstrumentRequest.isPunctuation(word) || InstrumentRequest.breaks.contains(word) { return nil }
            // «Барабаны нельзя убирать» keeps them.
            if ["нельзя", "never", "cannot", "can't"].contains(word) { return nil }
            if Self.needless.contains(word) ? ends(next + 1) : word == "ни" && at(next + 1) == "к" && at(next + 2) == "чему" { return next }
            if Self.nots.contains(word) {
                // «Чтобы барабанов не было»; «тут барабанов не было, добавь» wants them.
                if ends(next + 2), Self.plays.contains(at(next + 1)) || (at(next + 1) == "было" && words[..<index].contains { ["чтобы", "чтоб"].contains($0) }) { return next }
                if at(next + 1).hasPrefix("долж") { return (at(next - 1) == "быть" && ends(next + 2)) || (at(next + 2) == "быть" && ends(next + 3)) ? next : nil }
                // "Drums should not be used", "are not to be there".
                let verb = next + 1 + words[(next + 1)...].prefix(2).prefix { ["to", "be"].contains($0) }.count, last = at(verb + 1)
                guard Self.needs.contains(at(verb)) || (verb > next + 1 && ["there", "heard"].contains(at(verb))) else { return nil }
                return (["ть", "ти", "ться", "чь"].contains { last.hasSuffix($0) } && !Self.needs.contains(last)) || last == "to" ? nil : next
            }
            next += 1
        }
        return nil
    }

    /// The list around `index` opens a sentence or follows a style, and other words name what plays: "Handpan and cello. Piano, bass and drums are not
    /// needed." «Хэндпан, бас и барабаны не нужны» names nothing else, so it wants the handpan.
    private func isSentence(_ index: Int) -> Bool {
        var start = index, before = itemBefore(index)
        while let item = before, item.join == ",", isSound(item.start) { start = item.start; before = itemBefore(start) }
        guard isSound(index), start == 0 || (words[start - 1] == "," ? before.map { name($0.start).isStyle } ?? false : InstrumentRequest.isPunctuation(words[start - 1])) else { return false }
        let refusal = words[index...].firstIndex(where: Self.verdicts.contains) ?? words.count
        return (0..<start).contains { name($0).stops } || (refusal..<words.count).contains { name($0).stops }
    }
    private func isSound(_ index: Int) -> Bool { name(index).length > 0 && !name(index).isStyle }
    /// The word at `index` names a thing of its own rather than a kind of the next one: "no synths or drums".
    func isItem(_ index: Int) -> Bool { name(index).length > 0 || Self.isThing(words[index]) }

    // MARK: A list

    /// Refusing words whose list may end with "and": after an instrument that is wanted, a verb also after a style ("rock, avoid piano, synths and strings").
    private static let listing: Set<String> = ["without", "w/o", "sans", "minus"], leavingOut: Set<String> = ["avoid", "avoiding"]
    /// Nobody refuses more things in one breath.
    private static let longest = 12
    private static let articles: Set<String> = ["a", "an", "the"]
    private static let joins: Set<String> = [",", "or", "nor", "/", "and", "и", "или", "ни"]
    /// A word for a sound nobody asks for in one breath with a refusal: "no harp, R&B, distorted bass or electronic beats", not "no drums, warm piano or organ".
    private static func isHarsh(_ word: String) -> Bool { InstrumentRequest.isKitQualifier(word) || InstrumentRequest.bassQualifiers.contains(word) }

    /// What stands before the word at `index` in a list: where its name starts, the word that joins the two, and between them an article and a word that
    /// says how the item sounds ("no tabla or Indian drums", «без таблы и индийских барабанов»).
    private func itemBefore(_ index: Int) -> (start: Int, join: String, comma: Bool, article: String?, adjective: String?)? {
        var end = index - 1, article: String?, adjective: String?
        // «Инди рока», «дип хауса», "jazz rock".
        if end > 0, name(index).isStyle, name(end).isStyle || (name(end).length == 0 && Self.isRussian(words[index]) && Self.isGenitive(words[index]) && Self.isPlain(words[end])) { end -= 1 }
        if end > 0, Self.isAdjective(words[end]) { adjective = words[end]; end -= 1 }
        if end > 0, Self.articles.contains(words[end]) { article = words[end]; end -= 1 }
        guard end > 0, Self.joins.contains(words[end]) else { return nil }
        let join = words[end]
        // "Kanun, sitar, or oud".
        let comma = join != "," && words[end - 1] == ","
        if comma { end -= 1 }
        guard end > 0 else { return nil }
        for start in max(0, end - 4)..<end where name(start).length == end - start || (!name(start).isStyle && size(start) == end - start) { return (start, join, comma, article, adjective) }
        // A thing the library does not know («без таблы, бубенцов и ситара», "no bells, chimes or sitar"); right after «без» any word is one.
        return Self.isThing(words[end - 1]) || at(end - 2) == "без" ? (end - 1, join, comma, article, adjective) : nil
    }
    private static func isRussian(_ word: String) -> Bool { word.unicodeScalars.first.map { $0.value >= 0x400 } ?? false }
    private static func isThing(_ word: String) -> Bool {
        word.count > 4 && (isRussian(word) ? ["ов", "ев", "ей"].contains { word.hasSuffix($0) } : word.hasSuffix("s")) && !DrumWish.fillers.contains(word) && !InstrumentRequest.asksAfterAll.contains(word)
    }
    private static let caseEndings = ["ого", "его", "ой", "ей", "ых", "их"], otherEndings = ["ую", "юю", "ый", "ий", "ое", "ее", "ые", "ие", "ая", "яя"]
    static func isAdjective(_ word: String) -> Bool {
        isRussian(word) ? word.count > 3 && (caseEndings + otherEndings).contains { word.hasSuffix($0) } : isPlain(word)
    }
    private static func isPlain(_ word: String) -> Bool {
        word.count > 2 && !joins.contains(word) && !InstrumentRequest.breaks.contains(word) && !InstrumentRequest.negations.contains(word) && !DrumWish.fillers.contains(word) && !InstrumentRequest.asksAfterAll.contains(word)
    }

    /// What a refusal asks of a Russian name: «без томбака», «не надо дарбуку», «не нужны томбак и дарбука», «не нужны барабаны»; nothing after «не нужен
    /// томбак» and after a list that "and" has closed: «не нужны гитара и скрипка, флейта» wants the flute.
    private enum Asked { case genitive, object, subjects, plural, nothing }

    /// A refusal goes on along a list. An "or" joins whatever stands beside it, and the commas lead to it ("no kanun, sitar or oud"). After
    /// "and" only a bare layer goes on: "no bass and drums", "no strings and sax", not "no drums and a flute" nor "no drums and flute". A Russian
    /// item keeps the case the refusal asks for: «без томбака, дарбуки и бубна», «не надо дарбуку и томбак»; «без ударных и хэндпан» wants the handpan.
    private func inList(_ index: Int) -> Int? {
        guard refuser(index) >= 0, let item = itemBefore(index), let place = place(item.start) else { return nil }
        // "Without a guitar and a piano" goes on, "no guitar, a piano" does not.
        guard item.article == nil || item.article == at(item.start - 1) || ["or", "nor", "/"].contains(item.join) else { return nil }
        let word = words[index], first = name(item.start), own = name(index)
        switch item.join {
        case "or", "nor", "/": return own.length > 0 || Self.isThing(word) ? place : nil
        case "and":
            let next = at(index + max(1, size(index)))
            // "No oud, and a flute" is no list of two.
            guard !item.comma || itemBefore(item.start) != nil, item.adjective == nil, first.length > 0, !Self.isLine(words[item.start]), !Self.isLine(words[item.start + max(1, size(item.start)) - 1]), !Self.isWish(words[item.start]),
                  !(Self.isTrait(words[item.start]) || isDrive(item.start)) || (own.id == nil && !DrumWish.isWhole(word)), !InstrumentRequest.onlyAfter.contains(next) else { return nil }
            // "No pop and rock"; "no rock and piano" wants the piano.
            let bare = first.isStyle || own.isStyle ? first.isStyle && own.isStyle
                : InstrumentRequest.isBassWord(word) || InstrumentRequest.isBeatWord(word) || InstrumentRequest.isSynthWord(word) || BackgroundWish.isPad(words, at: index) || (own.stops && (!InstrumentRequest.isBeatWord(words[item.start]) || (place < index && (Self.omits(words, place) || Self.leavingOut.contains(words[place])))))
            return bare && (next.isEmpty || InstrumentRequest.breaks.contains(next) || (isHandDrum(index) && isHandDrum(item.start))) ? place : nil
        default:
            // "No pop, acoustic guitar or piano" names a style nobody wants and two instruments somebody does.
            if item.join == ",", item.adjective.map(Self.isHarsh) ?? true || (first.isStyle && own.isStyle), !first.isStyle || own.isStyle || itemBefore(item.start) != nil, goesOn(index, from: item.start, at: place) { return place }
            let verb = at(place + 1), start = words[item.start], isClosed = item.join == "," && ["и", "или"].contains(itemBefore(item.start)?.join)
            var opening = item.start
            while let first = itemBefore(opening), first.start > place { opening = first.start }
            let isPlural = ["ы", "и", "ые", "ие"].contains { words[opening].hasSuffix($0) }
            // «Не гитара, пианино и барабаны» leaves out the guitar.
            let isBare = words[place] == "не" && opening == place + 1 && item.join == ","
            let asked: Asked = !Self.omits(words, place) && (words[place] != "не" || Self.isGenitive(start)) ? .genitive : isClosed || isBare ? .nothing
                : verb == "нужны" ? (isPlural ? .plural : .subjects) : verb.hasPrefix("нужн") || verb == "нужен" ? .nothing : .object
            // «Не нужны барабаны, фолк, скрипка», «не джаз, бас и пианино» and «не хочу техно, пианино и барабаны» name the song's style and sounds; «не надо
            // арфы, R&B и электронных битов» none.
            let mixes = asked == .genitive || (asked == .object && opening > place + 1 && (own.isStyle || !name(opening).isStyle))
            guard item.join != "," || mixes || own.isStyle == first.isStyle else { return nil }
            return stands(index, after: item.start, as: asked, mixes: mixes, joined: item.join != ",", adjective: item.adjective) ? place : nil
        }
    }

    private func isHandDrum(_ index: Int) -> Bool { name(index).id.map(HandDrums.isHand) ?? false }

    /// The item after the join at `index`, past an article and a word that says how it sounds.
    private func item(after index: Int) -> (start: Int, adjective: String?)? {
        let start = Self.articles.contains(at(index + 1)) ? index + 2 : index + 1
        guard start < words.count else { return nil }
        if name(start).length > 0 || Self.isThing(words[start]) { return (start, nil) }
        return start + 1 < words.count && Self.isAdjective(words[start]) && name(start + 1).length > 0 ? (start + 1, words[start]) : nil
    }

    /// An English list goes on to an "or"; one of nothing but the same hand drums also to an "and" ("without tombak, daf and riq"), and so does one after
    /// what is wanted ("handpan without drums, bass and synths"). "No drums, ambient or jazz" says what is wanted, and so may "no drums, bass and piano".
    private func goesOn(_ index: Int, from first: Int, at place: Int) -> Bool {
        guard name(index).length > 0 || Self.isThing(words[index]) else { return false }
        let refuser = place
        var place = index, mixed = name(first).isStyle
        for _ in 0..<Self.longest {
            mixed = mixed || !name(place).isStyle
            var end = place + max(1, size(place))
            if at(end) == ",", ["or", "nor", "and"].contains(at(end + 1)) { end += 1 }
            let join = at(end), next = item(after: end)
            if ["or", "nor"].contains(join) { return mixed || next.map { !name($0.start).isStyle } ?? true }
            guard let next else { return false }
            if join == "and", isHandDrum(first), let kit = name(first).id, name(place).id == kit, name(next.start).id == kit { return true }
            let isVerb = Self.omits(words, refuser), takes = isVerb || Self.leavingOut.contains(words[refuser]), last = next.start + max(1, size(next.start))
            // "Remove the drums, the bass and the harp, jazz with a sax": other words say what plays. "Remove the drums and the bass, harp and flute" has
            // closed its list, and "I hate drums, a harp and a flute" wants what has an article.
            if join == "and", takes || Self.listing.contains(words[refuser]), !Self.isTrait(words[first]), !isDrive(first), ends(last), !["and", "or"].contains(itemBefore(first)?.join),
               !Self.articles.contains(at(next.start - 1)) || at(next.start - 1) == at(first - 1),
               (0..<refuser).contains(where: { (name($0).stops || (takes && name($0).isStyle)) && self.place($0) == nil }) || (isVerb && (last..<words.count).contains { name($0).length > 0 }) { return true }
            guard [",", "/"].contains(join), next.adjective.map(Self.isHarsh) ?? true || (name(place).isStyle && name(next.start).isStyle) else { return false }
            place = next.start
        }
        return false
    }

    // MARK: A refusal above a list

    /// "W/o drums", "w/strings"; "R&B", "r'n'b", «рнб», "rhythm and blues" and "D&B" are one word each («арнби» keeps the ending: «без ритм-н-блюза»); "gtr"
    /// is a guitar, "pno" and «фоно» are a piano, "no bass drum" says nothing of the bass, and «не перегруженная гитара» is a clean one. Each by the sign
    /// that tells it.
    private static let shortForms = [("ass drum", #"\b(no|without|an?|the|any|big|deep|soft|heavy|loud) bass drum\b"#, "$1 kick"), ("gtr", #"\be-?gtr(s?)\b"#, "electric guitar$1"), ("gtr", #"\bgtr(s?)\b"#, "guitar$1"), ("/", #"\bw/o(ut)?\b"#, "without"), ("/", #"\bw/"#, "with "), ("&", #"\b(r|d)&b\b"#, "$1nb"), ("&", #"\br & b\b"#, "rnb"),
                                      ("'n'", #"\b(r|d) ?'n' ?b\b"#, "$1nb"), ("’n’", #"\b(r|d) ?’n’ ?b\b"#, "$1nb"),
                                      ("lues", #"\brhythm[ -]?(and|&|['’]?n['’]?)[ -]?blues\b"#, "rnb"), ("блюз", #"\bритм[ -]?(энд|&|н|и)[ -]?блюз(а|у|е|ом)?\b"#, "арнби$2"),
                                      ("р", #"\bр-?[н&]-?б\b"#, "арнби"), (" and b", #"\br and b\b"#, "rnb"), ("pno", #"\bpno\b"#, "piano"), ("оно", #"\bфоно\b"#, "фортепиано"),
                                      ("ерегруженн", #"\bне ?перегруженн"#, "чист"), ("distorted", #"\b(not|non)[ -]distorted\b"#, "undistorted")]
    /// 84 · A text with its short forms written out. "Avoid: tabla, sitar, oud" and «Не нужны:» with the items below it, line by line, refuse every item, so
    /// the refusal is said before each and the colon goes; "w/ strings" is "with strings". "No drums: handpan and flute" names what it refuses, and its
    /// colon ends that.
    static func spelledOut(_ text: String) -> String {
        var text = text
        let plain = text.lowercased()
        for (sign, short, long) in shortForms where plain.contains(sign) { text = text.replacingOccurrences(of: short, with: long, options: [.regularExpression, .caseInsensitive]) }
        let pieces = text.components(separatedBy: ":")
        var spelled = pieces[0]
        for index in pieces.indices.dropFirst() {
            let piece = pieces[index]
            guard opensList(pieces[index - 1]), let start = piece.firstIndex(where: { !$0.isWhitespace }) else { spelled += ":" + piece; continue }
            let lines = piece[..<start].contains(where: \.isNewline)
            var end = piece.endIndex
            if lines {
                // To an empty line, or to the first line without the dash that the others have.
                var line = start
                while let next = piece[line...].firstIndex(where: \.isNewline) {
                    line = piece.index(after: next)
                    guard let first = piece[line...].first(where: { $0.isNewline || !$0.isWhitespace }), !first.isNewline, !dashes.contains(piece[start]) || dashes.contains(first) else { end = next; break }
                }
            } else if let stop = piece[start...].firstIndex(where: { ".!?;".contains($0) || $0.isNewline }) { end = stop }
            // "Avoid: tabla, sitar, tempo: 90": the words before the next colon are a heading of their own.
            if end == piece.endIndex, index + 1 < pieces.count { end = piece[start...].lastIndex { lines ? $0.isNewline : $0 == "," } ?? start }
            var list = String(piece[start..<end])
            for join in [" and ", " и ", " & "] where !list.lowercased().contains("drum" + join + "bass") { list = list.replacingOccurrences(of: join, with: ", ", options: .caseInsensitive) }
            let items = list.split { $0 == "," || $0.isNewline }.map { $0.drop { $0.isWhitespace || $0.isNumber || dashes.contains($0) || ".)".contains($0) } }
            spelled += " " + items.filter { !$0.isEmpty }.map { "no \($0)" }.joined(separator: ", ") + piece[end...]
        }
        return spelled
    }
    private static let dashes = "-–—•*·"
    /// Words that may stand between a refusal and the colon of its list: "things I do not want in this song:", «не использовать такие инструменты:».
    private static let headings: Set<String> = [
        "do", "be", "it", "is", "are", "my", "in", "this", "that", "these", "those", "there", "following", "should", "must", "contain", "what", "song", "track", "music",
        "должно", "должны", "быть", "было", "звучать", "в", "этой", "этом", "песне", "треке", "эти", "такие", "следующие", "следующих", "из",
    ]
    private static func opensList(_ text: String) -> Bool {
        let words = SongEditParser.tokens(String(text.suffix(80))).map(\.text), clause = Array(words[(words.lastIndex(where: InstrumentRequest.isPunctuation).map { $0 + 1 } ?? 0)...])
        // "Nothing except:" and «ничего, кроме:» want the list.
        guard let place = clause.indices.last(where: { refuses(clause, $0) }), !RefusedWords(words).spares(words.count - clause.count + place) else { return false }
        return clause[(place + 1)...].allSatisfy { word in
            !["more", "больше"].contains(word) && (DrumWish.fillers.contains(word) || needs.contains(word) || headings.contains(word) || ["instrument", "sound", "thing", "инструмент", "звук"].contains { word.hasPrefix($0) })
        }
    }

    // MARK: Russian cases

    /// Nouns whose «-а» is a thing that is wanted («гитара», «акустика») and whose «-ы» says nothing («гитары»). Any other name in «-а» or «-я» stands in
    /// the case of «без» («томбака», «баса», «рока»).
    private static let feminine = [
        "гитар", "скрипк", "скрипок", "скрипочк", "электрух", "флейт", "труб", "туб", "арф", "лир", "маримб", "калимб", "мбир", "валторн", "виолончел", "виол", "свирел", "окарин", "волынк", "волынок", "жалейк", "жалеек",
        "балалайк", "балалаек", "мандолин", "мандол", "гамб", "концертин", "домр", "домбр", "лютн", "лютен", "кор", "пип", "баглам", "цитр", "каманч", "кяманч", "челест", "гармошк", "гармошек", "гармоник", "мелодик", "клавиатур", "зурн",
        "дарбук", "дойр", "табл", "танпур", "тампур", "конг", "перкусси", "ударк", "бочк", "бочек", "тарелк", "тарелок", "секци", "лини", "групп", "установк", "установок", "машин", "щетк", "щеток", "чаш", "шкатулк", "мелоди", "парти",
        "электроник", "акустик", "альтернатив", "альтернативк", "латин", "текстур", "йог", "классик", "музык", "этник", "лирик", "романтик", "медитаци", "баллад", "босс", "нов", "самб", "румб", "сальс", "кумби", "бачат", "раг", "металлик",
    ]
    /// Names that look the same in every case, or whose «-а» is also a plural.
    private static let unchanged: Set<String> = ["пианино", "фортепиано", "фортепьяно", "пиано", "банджо", "укулеле", "пикколо", "бонго", "кото", "бузуки", "саранги", "эрху", "диджериду", "бансури", "колокола", "голоса", "соло",
                                                 "кантри", "регги", "рэгги", "техно", "диско", "лофи", "ска", "инди", "танго", "фламенко", "латино", "барокко", "рокабилли", "арэнби", "арнби", "ар-н-би"]

    /// The word of the item at `index` that stands in its case: «медных духовых», «электрогитары с дисторшном».
    private func head(_ index: Int) -> String {
        let item = words[index..<min(words.count, index + max(1, size(index)))]
        return words[max(index + 1, item.firstIndex { ["с", "со"].contains($0) } ?? item.endIndex) - 1]
    }
    /// The word stands in the case «без» asks for and in no other («барабанов», «гитар», «томбака»).
    private static func isGenitive(_ word: String) -> Bool {
        if ["ов", "ев", "ей", "ых", "их", "клавиш"].contains(where: { word.hasSuffix($0) }) || feminine.contains(where: { word.hasSuffix($0) }) { return true }
        return "ая".contains(word.last ?? " ") && (word.count < 5 || !["ая", "яя"].contains(where: word.hasSuffix)) && !unchanged.contains(word) && !isFeminine(word)
    }
    private static func isFeminine(_ word: String) -> Bool { let stem = word.dropLast(); return feminine.contains { stem.hasSuffix($0) } }
    /// The name at `index` may stand in that case: «вместо гитары», «вместо пианино».
    private func mayBeGenitive(_ index: Int) -> Bool {
        let word = head(index)
        return Self.isGenitive(word) || Self.unchanged.contains(word) || "ыи".contains(word.last ?? " ") || ["ого", "его", "ой"].contains { word.hasSuffix($0) }
    }

    /// «Без баса и соло пианино» wants the piano; «без баса и соло гитары» no solo.
    private func isSoloist(_ index: Int) -> Bool {
        guard words[index] == "соло", index + 1 < words.count, name(index + 1).id != nil else { return false }
        return !Self.isGenitive(words[index + 1]) && !"ыи".contains(words[index + 1].last ?? " ")
    }

    /// The item at `index` stands in the case its refusal asks for. A form that says nothing («гитары», «пианино»; «томбак» after «не надо») is left
    /// out where «и» joins it. After a comma the rest of the list decides: «без ситара, таблы и уда», «не используй пианино, бас и кларнет», but «без ударных,
    /// гитары и бас». After a word nobody knows only a sure form counts: «без спешки, гитары и пианино».
    private func stands(_ index: Int, after start: Int, as asked: Asked, mixes: Bool, joined: Bool, adjective: String?) -> Bool {
        var index = index, joined = joined, adjective = adjective, isClosed = false
        let first = words[start], isTrait = Self.isTrait(first), isKnown = !isTrait && !Self.isWish(first) && (name(start).length > 0 || Self.isThing(first) || Self.isFeminine(first) || Self.isGenitive(first))
        for _ in 0..<Self.longest {
            let length = size(index), word = head(index), last = word.last ?? " ", russian = Self.isRussian(word), feminine = Self.isFeminine(word)
            if isSoloist(index) { return false }
            if length == 0 { return adjective == nil && Self.isThing(word) && russian }
            if length > 1, russian, words[index] != word { adjective = words[index] }
            // Nobody counts styles: «без самбы, босса-новы и электронной музыки».
            if russian, Self.isGenitive(word) || (name(index).isStyle && ((feminine && "ыи".contains(last)) || Self.caseEndings.contains { word.hasSuffix($0) })) { return true }
            // «Без арфы, R&B и электронных битов»: the words around a foreign one say what it is.
            var open = !russian || Self.unchanged.contains(word) || ("ыи".contains(last) && feminine)
            if russian, asked != .genitive {
                if feminine, "ую".contains(last) { return true }
                open = asked != .object || !(feminine && "ая".contains(last))
            } else if russian, let adjective { return open && Self.caseEndings.contains { adjective.hasSuffix($0) } }
            // «Пианино без эффектов и скрипки» has no violin, «гитара без дисторшна и пианино» a piano.
            guard open, !joined || !russian else { return open && !((isTrait || isDrive(start)) && Self.unchanged.contains(word)) }
            let end = index + length
            if isClosed { return isKnown && asked != .nothing }
            guard [",", "и", "или", "ни"].contains(at(end)), let next = item(after: end), mixes || name(next.start).isStyle == name(index).isStyle else {
                return isKnown && (asked == .subjects || (asked == .genitive && russian && ends(end) && !Self.unchanged.contains(word)))
            }
            index = next.start; joined = false; adjective = next.adjective; isClosed = at(end) != ","
        }
        return false
    }
}

/// 84 · What a text was read as: one song asks for the same words in a hundred places, and a long request takes milliseconds to read. A test's own
/// catalog is read afresh.
final class ReadOnce<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var known: [Key: Value] = [:]
    func callAsFunction(_ key: Key, _ read: () -> Value) -> Value {
        guard InstrumentCatalog.current.all.count == InstrumentCatalog.shipped.all.count else { return read() }
        if let value = lock.withLock({ known[key] }) { return value }
        let value = read()
        lock.withLock {
            if known.count > 63 { known.removeAll() }
            known[key] = value
        }
        return value
    }
}
