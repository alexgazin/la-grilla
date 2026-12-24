import Foundation

// MARK: - 84 · What a name covers, and what the musician plays over the song

extension InstrumentRequest {
    /// The recordings a name in a request stands for. An answer that picks one of them plays what the words name ("two guitars": a hollow-body and
    /// a clean one), and a refusal leaves out all of them and nothing else of their shelf: "no flute" keeps the sax, "no harp" the psaltery. A
    /// whole family goes only with a word for one: guitars, strings, brass.
    static func kin(_ reading: Reading, in words: [String]) -> Set<String> {
        let end = min(words.count, reading.index + max(1, reading.length)), name = Array(words[min(reading.index, end)..<end])
        func says(_ stems: String...) -> Bool { name.contains { word in stems.contains { word.contains($0) } } }
        func all(_ fits: (InstrumentEntry) -> Bool) -> Set<String> { Set(InstrumentCatalog.current.all.filter(fits).map(\.id)) }
        func starting(_ prefixes: String...) -> Set<String> { all { entry in prefixes.contains { entry.id.hasPrefix($0) } } }
        let id = reading.entry.id, acoustic: Set<String> = ["steel-guitar", "nylon-guitar-v2"]
        let more: Set<String> = switch id {
        // "Guitar" is any guitar, "acoustic guitar" the steel and the nylon strings, "electric guitar" any electric one.
        case "steel-guitar" where reading.length == 1 && says("guitar", "гитар"): all { $0.family == .guitar }
        case "steel-guitar" where says("acoustic", "акуст"): acoustic
        case "electric-clean" where says("clean", "чист"): ["electric-clean-amp", "electric-di"]
        case "electric-clean" where says("guitar", "гитар") && says("electr", "электр"): all { $0.family == .guitar && !acoustic.contains($0.id) }
        case "electric-overdrive": starting("electric-overdrive", "electric-crunch", "electric-power")
        case "archtop-guitar": ["hollowbody-guitar"]
        // "Keys": any keyboard.
        case "piano-v2" where name.contains(where: keysWords.contains) || says("keys", "keyboard", "клавиш"): all { isKeyboard($0) || $0.id == "fm-piano-tx81z" }
        case "piano-v2": all(isPiano)
        case "grand-steinway": starting("grand-").union(["piano-v2"])
        case "upright-piano": starting("upright-piano", "upright-yamaha")
        case "rhodes": ["fm-piano-tx81z"]
        case "organ-drawbar": starting("organ-")
        case "organ-church": ["organ-renaissance"]
        case "harpsichord": starting("harpsichord")
        case "upright-pizz", "upright-arco", "contrabass": doubleBasses
        case "bass-finger": all { $0.family == .bass && !doubleBasses.contains($0.id) }
        // "Strings", «струнные», "an orchestra": every bowed string but the double bass, which is a bass.
        case "strings-ensemble": all { $0.family == .strings && !doubleBasses.contains($0.id) }
        case "strings-pizz": ["violin-solo-pizz"]
        case "violins": ["violin-solo", "violin-solo-pizz"]
        case "violin-solo": ["violins"]
        case "cellos": ["cello-solo"]
        case "brass-section": all { $0.family == .brass }
        case "trumpet": starting("trumpet")
        case "sax-alto" where !says("alt", "альт"): starting("sax")
        case "concert-flute": ["piccolo"]
        case "recorder": starting("recorder")
        case "concert-harp": ["folk-harp"]
        case "tubular-bells" where !says("tubular", "трубчат"): ["hand-chimes", "glockenspiel", "tex-bell-tree", "tex-nepalese-bells", "tex-sleigh-bells"]
        case "glockenspiel": ["hand-chimes"]
        case "vibes": ["tex-bowed-vibes"]
        case "kalimba": ["kalimba-tanzania"]
        case "mbira": ["nyunga-nyunga"]
        case "psaltery": ["psaltery-bowed"]
        // "Live drums": any drum set but the lo-fi one, whose sound is a machine's.
        case "kit-studio": all { $0.family == .drumKit && $0.id != "kit-lofi" }
        default: []
        }
        return more.union([id])
    }

    /// What the words want in the song, by catalog id: the recordings that count as it.
    static func wantedKin(_ text: String) -> [String: Set<String>] {
        let list = words(text)
        return readings(list).filter { !$0.negated }.reduce(into: [:]) { kins, reading in kins[reading.entry.id, default: []].formUnion(kin(reading, in: list)) }
    }

    /// "Two guitars", «две акустические гитары», "a guitar duo", «дуэт гитар».
    static func namesTwoGuitars(_ text: String) -> Bool {
        let list = words(text)
        func guitar(_ word: String) -> Bool { word.hasPrefix("guitar") || word.hasPrefix("гитар") }
        return list.indices.contains { index in
            guard guitar(list[index]), !negated(list, at: index) else { return false }
            if index + 1 < list.count, ["duo", "duet", "дуэт"].contains(list[index + 1]) { return true }
            let before = list[max(0, index - 4)..<index]
            guard let count = before.lastIndex(where: { ["two", "2", "twin", "both", "couple", "pair", "duo", "duet", "две", "двух", "двумя", "обе", "пара", "пару", "дуэт", "дуэта", "дуэтом"].contains($0) }) else { return false }
            return !list[count..<index].contains { isPunctuation($0) || ["and", "и", "with", "с", "bars", "такта"].contains($0) }
        }
    }

    /// "Keys", «клавиши», and no keyboard by its own name.
    static func namesBareKeys(_ text: String) -> Bool {
        let list = words(text), wanted = readings(list).filter { !$0.negated && isKeyboard($0.entry) }
        return !wanted.isEmpty && wanted.allSatisfy { keysWords.contains(list[$0.index]) && $0.entry.id == "piano-v2" }
    }

    /// "No hand drums", «без ручной перкуссии»: every drum played by hand.
    static func refusedHands(_ words: [String]) -> Set<String> {
        let refused = words.indices.dropFirst().contains { index in
            (words[index - 1] == "hand" || words[index - 1].hasPrefix("ручн")) && ["drum", "percuss", "барабан", "перкусс"].contains { words[index].hasPrefix($0) } && (negated(words, at: index - 1) || negated(words, at: index))
        }
        return refused ? SoftBeats.hands.union([HandDrums.tablaID]) : []
    }

    /// "No woodwinds", «без духовых», "no wind instruments": families the edits' words do not know.
    static func refusedWinds(_ words: [String]) -> Set<InstrumentFamily> {
        for index in words.indices where MusicStyleProfile.isWinds(words, at: index) && negated(words, at: index) {
            // «Медные духовые» are the brass alone, «деревянные духовые» and "woodwinds" leave it.
            if index > 0, ["медн", "brass"].contains(where: { words[index - 1].hasPrefix($0) }) { continue }
            return MusicStyleProfile.isWoodwinds(words, at: index) ? [.woodwinds] : [.woodwinds, .brass]
        }
        return []
    }
}

/// 84 · The instrument the musician plays over the song: «подложка под хэндпан», "a backing track for sax practice", «буду играть на флейте»,
/// "for drummers". It used to be put into the song, under the player's own hands. It stays out now (`InstrumentRequest.Reading.own`): the
/// chords and the lead are played by others, Claude is told, and the preview says so.
enum OwnInstrument {
    /// Words that name something to play over.
    private static let backings = ["backing", "подложк", "подклад", "минус", "бэкинг", "бекинг", "бэк-трек", "бэктрек", "аккомпан", "accompan", "сопровожд", "фонограмм", "play-along", "playalong", "minus-one", "minusovk", "drone", "дрон",
                                   "background", "practice", "practise", "практик", "упражнен", "exercise", "warm-up", "warmup", "разминк"]
    private static let jams: Set<String> = ["jam", "jams", "jamming", "джем", "джема", "джемом", "фон", "фона", "фоном"]
    /// «Песня под гитару», «танец под скрипку»: the instrument plays in the song; so does one other instruments are laid under («струнные под хэндпан»).
    private static let songs = ["песн", "песен", "частуш", "романс", "колыбельн", "баллад", "пен", "пою", "поет", "спет", "спой", "спеть", "стих", "танц", "танец", "вокал", "голос", "song", "ballad", "lullaby",
                                "рэп", "реп", "rap", "ужин", "завтрак", "вечер", "утро", "чай", "кофе", "закат", "рассвет", "прогулк", "отдых", "свидани", "посидел", "ночь", "dinner", "evening", "walk"]   // 84: an occasion
    private static let rooms: Set<String> = ["room", "space", "место", "места", "пространство", "простор", "воздух"]
    /// Small words between «под», "for" or «на» and the instrument.
    private static let small: Set<String> = [
        "the", "a", "an", "some", "own", "live", "solo", "lead", "real", "acoustic", "duo", "duet", "trio", "of", "дуэт", "дуэта", "трио",
        "живой", "живую", "живого", "живое", "живые", "соло", "сольный", "сольную", "сольного", "игру", "игры", "сам", "сама", "одном", "одной", "таком", "такой", "этом", "этой",
    ]
    private static let mine: Set<String> = ["my", "our", "мой", "моя", "мое", "мои", "мою", "моего", "моей", "моему", "моем", "моим", "моими", "моих", "свой", "свою", "своего", "своей", "своему", "своем", "своим", "своих", "свои", "наш", "наши"]
    private static let first: Set<String> = ["i", "i'll", "i'm", "i'd", "i've", "we", "we'll", "me", "myself", "я", "мы", "буду", "будем", "хочу", "хочется", "мне", "сам", "сама", "сами", "чтобы", "чтоб", "могу", "смогу", "можно"]
    private static let plays: Set<String> = ["play", "playing", "solo", "soloing", "improvise", "improvising", "jam", "jamming", "noodle", "practice", "practise", "practicing", "practising", "record", "add", "overdub", "perform"]
    /// "Play", not "a solo", "a jam", "a record": what stands before the word tells.
    private static let verbs: Set<String> = ["i", "i'll", "we", "we'll", "to", "can", "will", "could", "would", "and", "i'd", "might", "gonna"]
    /// "Let the band play the sax", "can you play a handpan": somebody else plays.
    private static let others: Set<String> = ["you", "it", "them", "they", "someone", "somebody", "app", "band", "him", "her", "he", "she", "let", "have", "make", "hear", "ты", "вы", "он", "она", "они", "приложение", "группа"]
    /// "I play", in one word; the infinitives need a «буду», «хочу», «чтобы» beside them (`first`).
    private static let playsRu: Set<String> = ["играю", "сыграю", "поиграю", "наиграю", "импровизирую", "солирую", "джемлю", "подыграю", "запишу", "добавлю", "играем", "сыграем"]
    private static let infinitives: Set<String> = ["играть", "поиграть", "сыграть", "наиграть", "импровизировать", "солировать", "джемить", "поджемить", "подыгрывать", "подыграть", "играл", "играла", "заниматься", "позаниматься", "записать", "практиковать", "практиковаться", "тренироваться", "потренироваться"]

    private static func starts(_ word: String, _ stems: [String]) -> Bool { stems.contains { word.hasPrefix($0) } }

    /// 84 · «Под мой новый хэндпан», "for my D Kurd handpan", "for a lonely violin": a word that only describes the instrument, or its tuning, hides nobody. A
    /// Russian one agrees with it: «для моей любимой хэндпан и флейта» gives the song a handpan.
    private static func describes(_ word: String, _ name: String) -> Bool {
        guard russian(word) else { return describing.contains(word) || NamedMusic.tunings.contains(word) || (word.count == 2 && "abcdefg".contains(word.first!) && "#b♯♭".contains(word.last!)) }
        let cases = [("ой", "иыею"), ("ей", "иыею"), ("ую", "уюь"), ("юю", "уюь"), ("ого", "аяоеи"), ("его", "аяоеи"), ("ом", "еио"), ("ем", "еио")]
        guard RefusedWords.isAdjective(word) || (word.count > 4 && ["ом", "ем"].contains(word.suffix(2))) else { return NamedMusic.tunings.contains(word) }
        return cases.first { word.hasSuffix($0.0) }.map { $0.1.contains(name.last ?? " ") } ?? true
    }
    private static let describing: Set<String> = [
        "new", "old", "favorite", "favourite", "beloved", "dear", "beautiful", "lovely", "little", "small", "big", "lonely", "lone", "single", "soft", "gentle", "warm", "quiet", "mellow", "smooth", "slow", "sad",
        "bluesy", "jazzy", "jazz", "classical", "electric", "vintage", "trusty", "first", "second", "main", "folk", "beginner", "advanced", "amateur", "young", "c", "d", "e", "f", "g", "b",
    ]

    private static let tracks = ["backing", "подложк", "подклад", "минус", "бэкинг", "бекинг", "бэк-трек", "бэктрек", "аккомпан", "accompan", "сопровожд", "фонограмм", "play-along", "playalong", "minus-one", "minusovk"]
    /// The request is for a track to play over: «подложка», "a backing track", «минусовка» (not "backing vocals").
    static func isBacking(_ text: String) -> Bool { names(tracks, in: InstrumentRequest.words(text)) }
    private static func names(_ tracks: [String], in words: [String]) -> Bool {
        words.indices.contains { index in
            isTrack(words, at: index, tracks) && !starts(index + 1 < words.count ? words[index + 1] : "", ["voc", "sing", "вокал", "голос"]) && !InstrumentRequest.negated(words, at: index)
        }
    }
    /// A backing whose tempo or meter is written ("piano backing, 75 BPM, 4/4"): somebody keeps the time in it, softly.
    static func keepsTime(_ text: String) -> Bool {
        isBacking(text) && (MusicStyleProfile.spelledTempo(text) != nil || ["4/4", "3/4", "2/4", "6/8", "12/8"].contains { text.contains($0) })
    }
    /// «Минусовка», "a backing", "minus one".
    private static func isTrack(_ words: [String], at index: Int, _ names: [String]) -> Bool { starts(words[index], names) || (words[index] == "minus" && index + 1 < words.count && words[index + 1] == "one") }
    private static func stops(_ word: String) -> Bool { InstrumentRequest.isPunctuation(word) && word != "," }
    private static func russian(_ word: String) -> Bool { word.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } }

    /// The musician plays what the words name at `index` (an instrument, "bass", "drums").
    static func plays(_ words: [String], at index: Int, length: Int = 1) -> Bool {
        let after = index + length
        func word(_ at: Int) -> String { words.indices.contains(at) ? words[at] : "" }
        // «Мой хэндпан», "my sax": back over the small words to what governs the name.
        var back = index - 1, own = false
        while back >= 0, index - back <= 6, small.contains(words[back]) || mine.contains(words[back]) || describes(words[back], words[index]) { own = own || mine.contains(words[back]); back -= 1 }
        let governs = word(back)
        // «Хэндпан мой», "the sax is mine", "for handpan players", "for sax practice".
        if word(after) == "is", ["mine", "me"].contains(word(after + 1)) { return true }
        if ["мой", "моя", "мое", "мои"].contains(word(after)), !russian(word(after + 1)) || InstrumentRequest.isPunctuation(word(after + 1)) { return true }
        if ["practice", "practise", "practicing", "practising", "training", "lesson", "lessons", "warm-up"].contains(word(after)) { return true }
        if ["player", "players"].contains(word(after)), ["for", "to", "i'm", "am", "i"].contains(governs) || word(after + 1) == "here" { return true }
        // 84: «у меня есть скрипка», "I have a violin", «мой инструмент — хэндпан», "my instrument is the sax".
        if governs == "есть", word(back - 1) == "меня" { return true }
        if governs == "меня", word(back - 1) == "у" { return true }
        if ["have", "own", "got"].contains(governs), ["i", "i've"].contains(word(back - 1)) { return true }
        let named = [":", ",", "is", "это", "—"].contains(governs) ? back - 1 : back
        if ["instrument", "инструмент"].contains(word(named)), mine.contains(word(named - 1)) || mine.contains(word(named - 2)) { return true }
        if governs == ":", word(back - 1) == "one", word(back - 2) == "minus" { return true }
        // "I'm a handpan player", "as a sax player", "a groove for handpan improvisation".
        if ["player", "players", "improvisation", "improvisations", "improv"].contains(word(after)), ["for", "to"].contains(governs) || (["i'm", "am", "as"].contains(governs) && word(after).hasPrefix("player")) { return true }
        // «Подыграй хэндпану», "accompany my sax"; «мой хэндпан в ре миноре, нужен аккомпанемент», "I have a handpan, need a backing track".
        if ["подыграй", "подыграйте", "подыгрывай", "аккомпанируй", "аккомпанируйте"].contains(governs) || (own && starts(governs, ["accompan", "support"])) { return true }
        let near = governs == "есть" ? back - 1 : back, has = (word(near) == "меня" && word(near - 1) == "у") || (["have", "got"].contains(governs) && ["i", "i've", "we", "we've"].contains(word(back - 1)))
        if has || (own && !["with", "с", "со"].contains(governs)), names(tracks, in: words) { return true }
        // «Под мой хэндпан», "for my sax", "room for the flute", «подложка под хэндпан», "a backing track for cello".
        if ["под", "для", "for", "under", "behind", "beneath", "к"].contains(governs) {
            if own { return true }
            var at = back - 1
            while at >= 0, back - at <= 9, !stops(words[at]) {
                let noun = words[at]
                // "Strings as a background for the piano", «струнные как фон для пианино»: another layer of the song.
                if at > 0, starts(noun, backings) || jams.contains(noun), let role = words[..<at].lastIndex(where: { ["as", "как", "качестве"].contains($0) }), at - role <= 4,
                   (max(0, role - 4)..<role).contains(where: { InstrumentRequest.names(words, at: $0) || BackgroundWish.isPad(words, at: $0) || InstrumentRequest.isSynthWord(words[$0]) }) { return false }
                // "A soft pad background for the piano".
                if at > 0, noun == "background" || jams.contains(noun), InstrumentRequest.names(words, at: at - 1) || BackgroundWish.isPad(words, at: at - 1) { return false }
                if isTrack(words, at: at, backings) || jams.contains(noun) || rooms.contains(noun) || (noun == "one" && at > 0 && words[at - 1] == "minus") || (noun == "along" && at > 0 && words[at - 1] == "play") { return true }
                if starts(noun, songs) { return false }
                // What stands right before «под» is laid under the instrument: another layer of the song.
                if governs != "под", InstrumentRequest.isPunctuation(noun) { return false }
                at -= 1
            }
            guard governs == "под" else { return false }
            return !(max(0, back - 3)..<back).contains { InstrumentRequest.names(words, at: $0) || InstrumentRequest.isBassWord(words[$0]) || BackgroundWish.isPad(words, at: $0) }
        }
        // «Буду играть на хэндпане», «сам играю на флейте», «на саксе сыграю сам», "I'm on sax".
        if governs == "на" || governs == "on" {
            var verb = false, person = false, at = back - 1
            while at >= 0, back - at <= 6, !stops(words[at]) {
                let word = words[at]
                if playsRu.contains(word) { return true }
                if others.contains(word) { person = false; verb = false; break }
                if governs == "на" ? infinitives.contains(word) : plays.contains(word) && (word.hasSuffix("ing") || at > 0 && verbs.contains(words[at - 1])) { verb = true }
                // 84: «можно мелодию сыграть на флейте» asks the band.
                if word == "можно", !words[..<at].contains(where: { ["чтобы", "чтоб", "было"].contains($0) }) { at -= 1; continue }
                if first.contains(word) { person = true; if ["i'm", "i'll"].contains(word), governs == "on" { verb = true } }
                at -= 1
            }
            if verb, person { return true }
            // «Подложка под импровизацию на хэндпане», «для игры на флейте», "for improvising on the handpan".
            if ["под", "для", "for"].contains(word(back - 2)), starts(word(back - 1), ["импровиз", "игр", "improvis", "playing"]) || (starts(word(back - 1), ["соло", "solo"]) && names(tracks, in: words)) { return true }
            // "Practising on the handpan", «практика на флейте», «я буду на хэндпане».
            if ["practicing", "practising", "practice", "practise"].contains(word(back - 1)) || starts(word(back - 1), ["практик", "тренировк", "упражнен", "разминк", "заняти"]) { return true }
            if word(back - 1) == "буду" { return true }
            for next in after..<(after + 4) where next < words.count {
                if InstrumentRequest.isPunctuation(words[next]) { break }
                if playsRu.contains(words[next]) || words[next] == "я" { return true }
                if words[next] == "буду", infinitives.contains(word(next + 1)) || infinitives.contains(word(next + 2)) { return true }
                if words[next] == "сам" || words[next] == "сама" { return true }
            }
            return false
        }
        // "I'll play the cello over it", "so I can play sax", "to play handpan over", "for playing the handpan".
        if plays.contains(governs) || (governs == "along" && plays.contains(word(back - 1))) {
            let before = word(back - 1), over = (after..<min(words.count, after + 4)).contains { ["over", "myself", "along", "live", "top"].contains(words[$0]) }
            if ["practice", "practise", "practicing", "practising"].contains(governs) { return true }
            // "I want to play a piano ballad at my wedding" asks for the ballad.
            if ["ballad", "piece", "song", "tune", "concerto"].contains(word(after)) { return false }
            if ["add", "record", "overdub"].contains(governs) { return before == "i'll" || (before == "will" && word(back - 2) == "i") || over }
            if governs.hasSuffix("ing"), ["for", "while", "when"].contains(before) { return true }
            var at = back - 1
            while at >= 0, back - at <= 4, !InstrumentRequest.isPunctuation(words[at]) {
                if others.contains(words[at]) { return false }
                // "My wife will play the flute".
                if first.contains(words[at]) || (at < back - 1 && ["my", "our"].contains(words[at])) { return true }
                at -= 1
            }
            return before == "to" && over
        }
        // «Хэндпан сыграю сам», «флейту запишу сама».
        for next in after..<(after + 3) where next < words.count {
            if InstrumentRequest.isPunctuation(words[next]) { break }
            if ["сыграю", "запишу", "добавлю", "наиграю"].contains(words[next]) { return true }
            if words[next] == "играю", first.contains(word(next + 1)) || first.contains(word(next - 1)) { return true }
        }
        return false
    }

    /// The readings the musician plays, marked and left out of the song. «Подложка под хэндпан и флейту» is for both players; an orchestra, a bass
    /// and drums after the "and" are the backing's.
    static func marked(_ readings: [InstrumentRequest.Reading], in words: [String]) -> [InstrumentRequest.Reading] {
        var readings = readings
        for number in readings.indices where !readings[number].negated {
            let reading = readings[number]
            // "For guitarists", «я саксофонист»: the player is the musician; "with a guitarist" asks for the guitar.
            let person = isPlayer(words[reading.index])
            var own = person ? addressed(words, at: reading.index) : plays(words, at: reading.index, length: reading.length)
            if !own, number > 0, readings[number - 1].own, reading.index > 0, ["и", "или", "and", "or", "/"].contains(words[reading.index - 1]),
               readings[number - 1].index + readings[number - 1].length == reading.index - 1, !reading.entry.isKit, reading.entry.family != .bass,
               !["strings-ensemble", "brass-section"].contains(reading.entry.id) { own = true }
            if own { readings[number].own = true; readings[number].negated = true }
        }
        return readings
    }

    /// Players a request is for: "for drummers", «для гитаристов», "I'm a bass player".
    enum Player: Hashable { case drums, bass, voice, instrument(String) }
    private static let players: [(stems: [String], player: Player)] = [
        (["drummer", "барабанщик", "ударник", "percussionist", "перкуссионист"], .drums), (["bassist", "басист", "контрабасист"], .bass),
        (["singer", "vocalist", "вокалист", "певец", "певц", "певиц"], .voice), (["guitarist", "гитарист"], .instrument("steel-guitar")),
        (["pianist", "keyboardist", "пианист", "клавишник"], .instrument("piano-v2")), (["saxophonist", "саксофонист"], .instrument("sax-alto")),
        (["violinist", "скрипач"], .instrument("violins")), (["cellist", "виолончелист"], .instrument("cellos")),
        (["flutist", "flautist", "флейтист"], .instrument("concert-flute")), (["trumpeter", "трубач"], .instrument("trumpet")),
        (["accordionist", "аккордеонист", "баянист"], .instrument("accordion")), (["harpist", "арфист"], .instrument("concert-harp")), (["handpanist", "хэндпанист", "хендпанист"], .instrument("hang")),
    ]

    private static func isPlayer(_ word: String) -> Bool { players.contains { starts(word, $0.stems) } }
    /// The request is made for the person named at `index`, or by them.
    private static func addressed(_ words: [String], at index: Int) -> Bool {
        func before(_ offset: Int) -> String { index >= offset ? words[index - offset] : "" }
        return (1...3).contains { offset in
            ["for", "для", "под", "i'm", "я"].contains(before(offset)) && (1..<offset).allSatisfy { small.contains(before($0)) || mine.contains(before($0)) || before($0) == "am" }
        }
    }

    static func players(_ words: [String]) -> Set<Player> {
        var found: Set<Player> = []
        for index in words.indices {
            func before(_ offset: Int) -> String { index >= offset ? words[index - offset] : "" }
            guard addressed(words, at: index) || (index + 2 < words.count && ["player", "players"].contains(words[index + 1]) && words[index + 2] == "here") else { continue }
            if let player = players.first(where: { starts(words[index], $0.stems) })?.player { found.insert(player) }
            // "For a bass player", "for a drum player".
            if index + 1 < words.count, ["player", "players"].contains(words[index + 1]) {
                if InstrumentRequest.isBassWord(words[index]) { found.insert(.bass) } else if InstrumentRequest.isBeatWord(words[index]) { found.insert(.drums) }
            }
            // «Минус под вокал», "a backing for vocals", "to sing over".
            if ["вокал", "вокала", "голос", "голоса", "пение", "vocal", "vocals", "voice", "singing"].contains(words[index]),
               words[..<index].contains(where: { starts($0, backings) }) || mine.contains(before(1)) { found.insert(.voice) }
        }
        if words.indices.contains(where: { index in
            index + 1 < words.count && ((words[index] == "to" && words[index + 1] == "sing") || (["буду", "чтобы"].contains(words[index]) && ["петь", "спеть", "напеть", "пел", "пела"].contains(words[index + 1])))
        }) { found.insert(.voice) }
        return found
    }

    /// The musician plays the drums: "for drummers", «под мои барабаны», "I'll play the drums".
    static func playsDrums(_ words: [String]) -> Bool {
        players(words).contains(.drums) || words.indices.contains { index in
            isDrums(words[index]) && !(index > 0 && words[index - 1] == "hang") && plays(words, at: index)
        }
    }
    private static func isDrums(_ word: String) -> Bool { ["drums", "drum", "percussion", "перкуссия", "перкуссию", "перкуссии"].contains(word) || (word.hasPrefix("барабан") && !word.hasPrefix("барабанщ")) || ["ударные", "ударных"].contains(word) }

    static func playsBass(_ words: [String]) -> Bool {
        players(words).contains(.bass) || words.indices.contains { InstrumentRequest.isBassWord(words[$0]) && plays(words, at: $0) }
    }

    /// The instruments the musician plays, by catalog id, once each.
    static func instruments(in text: String) -> [InstrumentEntry] {
        let list = InstrumentRequest.words(text)
        var found: [InstrumentEntry] = []
        for entry in InstrumentRequest.readings(list).filter(\.own).map(\.entry) + players(list).compactMap({ player -> InstrumentEntry? in
            if case .instrument(let id) = player { InstrumentCatalog.entry(id) } else { nil }
        }).sorted(by: { $0.id < $1.id }) where !found.contains(where: { $0.id == entry.id }) { found.append(entry) }
        return found
    }

    /// The recordings the song leaves to the player.
    static func kin(in text: String) -> Set<String> {
        let list = InstrumentRequest.words(text)
        var ids = InstrumentRequest.readings(list).filter(\.own).reduce(into: Set<String>()) { $0.formUnion(InstrumentRequest.kin($1, in: list)) }
        for case .instrument(let id) in players(list) {
            guard let entry = InstrumentCatalog.entry(id) else { continue }
            ids.formUnion(InstrumentRequest.kin(.init(entry: entry, index: 0, length: 1, negated: true), in: [id == "steel-guitar" ? "guitar" : id == "sax-alto" ? "sax" : id]))
        }
        return ids
    }

    /// What Claude reads about it.
    static func lines(_ text: String) -> [String] {
        let own = instruments(in: text), sings = players(InstrumentRequest.words(text)).contains(.voice)
        guard !own.isEmpty || sings else { return [] }
        var does: [String] = []
        if !own.isEmpty { does.append("plays the " + own.map(\.title).joined(separator: " and the ") + " live") }
        if sings { does.append("sings") }
        var line = "The musician " + does.joined(separator: " and ")
        line += " over this song: leave it out of instruments, hook and lines, give the chords another sound and leave room for it (no busy lead)."
        if own.contains(where: { $0.family == .guitar }) { line += " A rhythm guitar may stay where the style stands on one." }
        return [line]
    }

    /// The musician plays or sings the lead, over a backing always: the app adds none of its own (one the words or Claude name plays).
    static func leads(_ text: String) -> Bool {
        let list = InstrumentRequest.words(text)
        return isBacking(text) || players(list).contains(.voice) || instruments(in: text).contains { !$0.isKit && $0.family != .bass }
    }
}
