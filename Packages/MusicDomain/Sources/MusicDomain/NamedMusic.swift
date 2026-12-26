import Foundation

// MARK: - 84 · Music a request names

/// 84 · "Manu Delago, Parasol Peak, handpan, brass" lists only melodic instruments, so the song came without a beat. Words that name an
/// artist or a song ask for that music as it is played, drums included. Quiet music (a meditation, a lullaby) and composers who write
/// without drums bring none; a beat or a drum the words ask for always plays (`InstrumentRequest.wantsRhythm` reads those first).
enum NamedMusic {
    /// Whether the song has a beat because of the music its words name; nil leaves it to their instruments and style.
    static func beat(_ text: String) -> Bool? {
        let (plain, opened) = withoutQuietNames(text), words = InstrumentRequest.words(plain)
        func named() -> Bool { opened || says(words, known) || isNamed(text) }
        if isQuiet(words, named: named()) || says(words, drumless) {
            // "Quiet jazz with a saxophone" has its brushes, "Bach, trap beat" its hats; a quiet ambient or acoustic piece has no drums.
            let others = words.filter { word in !["trance", "транс"].contains(word) && !quietWords.contains { StyleBand.starts([word], key: $0) } }.joined(separator: " ")
            if let genre = RulesBackingComposer.styleGenre(others) { return genre != .acoustic && genre != .world }
            return StyleBand.style(others).map { $0.beat && !stillBands.contains($0.id) && !handpanBands.contains($0.id) } ?? false
        }
        return named() ? true : nil
    }

    /// 84 · Named music without a style of its own ("piano and violin, Gorillaz") plays the beats that suit its instruments: hands and
    /// brushes under a piano or a violin, a rock band's under a distorted guitar, jazz under a trumpet. Nil where nobody or no instrument is named,
    /// or a style is ("cinematic violin, John Williams"; `exact`: `style` asks for the genre again).
    static func genre(for text: String) -> BeatPreset.Genre? {
        let wanted = InstrumentRequest.instruments(in: text).filter { !$0.isKit && $0.family != .bass }
        guard !wanted.isEmpty, StyleBand.exact(RulesBackingComposer.positiveGenreWords(text)) == nil, beat(text) == true else { return nil }
        if wanted.contains(where: { $0.id == "electric-overdrive" }) { return .rock }
        if wanted.contains(where: { $0.family == .brass || $0.id.contains("sax") }) { return .jazz }
        return wanted.contains { $0.family == .synth } ? nil : .acoustic
    }

    // MARK: Lists

    static let quietWords = ["quiet*", "silent", "meditat*", "lullab*", "sleep", "sleepy", "sleeping", "сна", "peaceful*", "serene", "tranquil*", "тих*", "медитац*", "медитатив*", "колыбельн*", "умиротвор*",
                             "безмятежн*", "засыпа*", "убаюк*"] + restPurposes
    /// 84 · What quiet music is for: "music for yoga", «для релаксации». `StyleBand` plays it with the ambient band.
    static let restPurposes = ["yoga", "йога", "йоги", "йогу", "йогой", "spa", "спа", "relaxation", "релакс*"]
    /// A quiet word about one part ("a quiet piano intro", «тихий куплет») or a theme ("about a quiet town") says nothing about the song's sound.
    static let partWords = ["intro*", "verse*", "chorus*", "bridge*", "outro*", "ending*", "start*", "beginning*", "part*", "section*", "first", "then", "вступлен*", "интро", "куплет*",
                            "припев*", "бридж*", "концовк*", "начал*", "начин*", "начн*", "част*", "финал*", "сначала", "потом", "затем",
                            "end", "ends", "конец", "конце", "концу", "заканчив*", "законч*"]
    static let aboutWords: Set<String> = ["about", "про", "о", "об"]
    /// 84 · Named music that is also loud somewhere is not quiet all the way: "quiet handpan, loud brass", «тихо, а потом мощно». A lullaby stays one.
    static let loudWords = ["loud*", "powerful*", "full band", "build", "builds", "building", "climax*", "crescendo", "explo*", "громк*", "громч*", "мощн*", "нараста*", "кульминац*", "взрыв*", "разгон*"]
    static let restWords = ["meditat*", "lullab*", "sleep", "медитац*", "медитатив*", "колыбельн*", "засыпа*", "убаюк*", "сна", "сном"]
    /// Quiet words that open names as well ("Sleep Token", "Quiet Riot", "Silent Hill").
    static let openingWords = ["sleep", "sleeping", "sleepy", "quiet", "silent", "тих*"]
    /// Bands that rest without drums as well.
    static let stillBands: Set<String> = ["ambient", "ballad", "cinematic", "classical", "indian", "near-east"]
    /// Bands of played drums that rest without them only where the words ask for quiet music ("a quiet Manu Delago piece").
    static let handpanBands: Set<String> = ["handpan-band", "secret-heart"]

    /// Names musicians type without capitals, and in Russian letters.
    static let known = ["manu delago", "ману делаго", "мануэл* делаго", "мануэ* делаго", "parasol peak", "hang massive", "ханг массив*", "риддл", "triangular dream", "треугольн* сон*",
                        "bonobo", "бонобо", "tycho", "khruangbin", "хруангбин", "carbon based lifeforms", "yussef dayes", "nubiyan twist", "dhafer youssef", "ibrahim maalouf", "avishai cohen",
                        "tigran hamasyan", "тигран* амасян*", "snarky puppy", "secret heart",
                        "björk", "bjork", "бьорк", "gorillaz", "гориллаз", "coldplay", "колдплей", "nightwish", "slowdive"]   // 84: the last nine
        + MusicStyleProfile.londonNames + MusicStyleProfile.spiritualNames.filter { !$0.contains("jazz") && !$0.contains("джаз") }

    /// Composers and artists whose music has no drums.
    static let drumless = ["einaudi", "эйнауди", "satie", "сати", "debussy", "дебюсси", "chopin", "шопен*", "bach", "бах", "баха", "баху", "бахом", "mozart", "моцарт*", "beethoven", "бетховен*",
                           "schubert", "шуберт*", "vivaldi", "вивальди", "tchaikovsky", "чайковск*", "rachmaninoff", "rachmaninov", "рахманинов*", "ravel", "равел*", "grieg", "yiruma", "йирума",
                           "arnalds", "арнальдс*", "nils frahm", "нильс* фрам*", "max richter", "макс* рихтер*", "arvo part", "arvo pärt", "арво пярт*", "joep beving", "hania rani", "ханя рани",
                           "brian eno", "брайан* ино", "harold budd", "johann johannsson", "steve reich", "стив* райх*", "philip glass", "филип* гласс*",
                           "john williams", "джон* уильямс*", "yann tiersen", "ян* тирсен*"]

    /// 84 · Artists whose names say something else ("Daft Punk", «Кино», "Miles Davis", "Beach House") or nothing at all, and the style their music is
    /// (`PlainRequest` puts it in the name's place). A name of one short word counts with a capital letter only.
    static let artistStyles: [String: String] = {
        let rows: [(String, String)] = [
            ("reggae", "bob marley|боб* марли|marley|марли|peter tosh"), ("house", "daft punk|дафт панк*"), ("dream pop", "beach house|cocteau twins|slowdive"),
            ("jazz", "john coltrane|coltrane|колтрейн*|herbie hancock|norah jones|нор* джонс|thelonious monk|dave brubeck"), ("jazz trio", "bill evans"), ("jazz trumpet", "miles davis|майлз* дэвис*|майлс* дэвис*|chet baker|чет* бейкер*"), ("quiet piano", "nils frahm|нильс* фрам*|ludovico einaudi|людовик* эйнауди|einaudi|эйнауди|hania rani|ханя рани"),
            ("jazz piano", "tigran hamasyan|тигран* амасян*"),
            ("gypsy jazz", "django reinhardt|джанго рейнхардт*"), ("bossa nova sax", "stan getz"), ("bossa nova", "joao gilberto|tom jobim|antonio carlos jobim"), ("country", "johnny cash|джонни кэш*|dolly parton"), ("blues electric guitar", "bb king|b b king|b.b king|би би кинг*"), ("blues", "muddy waters|ben harper"),
            ("hard rock", "jimi hendrix|hendrix|хендрикс*|pink floyd|пинк флойд*|queen|van halen"), ("alternative rock", "coldplay|колдплей*|red hot chili peppers|tame impala|muse|oasis|the beatles|beatles|битлз|сплин*|земфир*|би 2|мумий тролль|агата кристи|агаты кристи|наутилус*"),
            ("post punk", "joy division|the cure|виктор* цо*|цой|цоя|цою|групп* кино|молчат дома"), ("punk", "король и шут|короля и шута|гражданск* оборон*|ддт"), ("metal", "ария|арии|кипелов*|judas priest|system of a down"), ("ska brass", "ленинград"),
            ("synthwave", "depeche mode|депеш мод*|vangelis|вангелис*|kavinsky|the weeknd|тату|new order"), ("electro", "kraftwerk|крафтверк*"), ("dubstep", "skrillex|скриллекс*"), ("edm", "avicii|the prodigy|prodigy|little big|руки вверх|chemical brothers"),
            ("trip hop", "gorillaz|moby|моби"), ("funk", "james brown|джеймс* браун*|michael jackson|майкл* джексон*|earth wind & fire|earth wind fire|earth wind and fire|jamiroquai|bruno mars"), ("soul", "stevie wonder|стив* уандер*|aretha franklin|marvin gaye|sade|amy winehouse"),
            ("disco", "bee gees|abba|абба|donna summer|иван* дорн*"), ("latin", "buena vista social club|celia cruz"), ("flamenco", "gipsy kings|paco de lucia|пако де лусия"), ("tango", "piazzolla|пьяццолл*|пьяццола"),
            ("afrobeat", "fela kuti"), ("reggaeton", "bad bunny|daddy yankee"), ("pop", "billie eilish|taylor swift|adele|dua lipa|abel korzeniowski"), ("hip hop", "house of pain|kendrick lamar|eminem|эминем*|баста|скриптонит*|noize mc|tupac|travis scott"),
            ("lofi dilla", "j dilla"), ("lofi", "nujabes|нуджабес*"), ("trap", "моргенштерн*"), ("downtempo", "boards of canada"), ("garage", "burial"), ("ambient", "aphex twin|афекс твин*"), ("cinematic", "hans zimmer|ханс* циммер*|james horner|john williams|howard shore"),
            ("folk", "михаил* круг*|высоцк*|мельница|bob dylan|боб* дилан*|nick drake"), ("rock", "океан ельзи|океан эльзы|bruce springsteen"),
        ]
        return Dictionary(rows.flatMap { style, names in names.split(separator: "|").map { (String($0), style) } }, uniquingKeysWith: { first, _ in first })
    }()
    private static let artistsByLetter: [Character: [(parts: [String], style: String)]] = Dictionary(grouping: artistStyles.map { (parts: $0.key.split(separator: " ").map(String.init), style: $0.value) }.sorted { $0.parts.count > $1.parts.count }) { $0.parts[0].first! }

    /// The artist named at the start of `words` (lower case): how many words the name takes and its style.
    static func artist(_ words: [String], capital: Bool) -> (length: Int, style: String)? {
        guard let letter = words.first?.first, let names = artistsByLetter[letter] else { return nil }
        return names.first { name in
            name.parts.count <= words.count && (capital || name.parts.count > 1) && name.parts.indices.allSatisfy { StyleBand.starts([words[$0]], key: name.parts[$0]) }
        }.map { ($0.parts.count, $0.style) }
    }

    /// 84 · A name after "in the style of" or «в духе» that says nothing to the rules: no artist they know and no style beside it.
    static func unknownName(_ text: String) -> String? {
        guard StyleBand.exact(RulesBackingComposer.positiveGenreWords(text)) == nil, !says(InstrumentRequest.words(text), known + drumless) else { return nil }
        for phrase in phrases(text) where !phrase.quoted {
            let lower = phrase.words.map { $0.lowercased() }
            for index in lower.indices {
                guard let key = (strongIntroductions + introductions).first(where: { StyleBand.starts(Array(lower[index...]), key: $0) }) else { continue }
                var next = index + key.split(separator: " ").count
                while next < lower.count, kinds.contains(lower[next]) { next += 1 }
                let name = phrase.words[next...].prefix { $0.first?.isUppercase == true || ["of", "and", "the", "и"].contains($0) }
                if let first = name.first, isStrange(first) { return name.joined(separator: " ") }
            }
        }
        return nil
    }

    /// 84 · Names that are ordinary words too: only with a capital, alone between two commas ("Riddle, handpan and strings", not "a riddle for piano").
    static let ordinary: Set<String> = ["riddle", "muse", "queen", "tool", "sting", "oasis", "сплин"]

    /// Words before a name. 84: after the first of them any capitalised word is one, however ordinary ("in the style of Coldplay", «группа Кино»).
    static let strongIntroductions = ["in the style of", "in style of", "style of", "in the spirit of", "in the vein of", "the band", "a band", "в стиле", "в духе", "в манере", "группа", "группы", "группу", "группе", "группой"]
    static let introductions = ["inspired by", "similar to", "sounds like", "sound like", "like", "a la", "à la",
                                "как у", "типа", "похоже на", "похожее на", "похожая на", "похожий на", "наподобие", "вроде", "а-ля", "а ля"]
    /// What a name may follow after them: «в стиле группы Аквариум».
    static let kinds: Set<String> = ["the", "band", "group", "artist", "duo", "группа", "группы", "дуэта", "певца", "певицы", "артиста", "музыканта", "композитора", "ансамбля"]
    /// Capitals that name a people or a feast, no artist: "in the style of Indian music", «в стиле Нового года».
    static let peoples = ["indian", "latin", "africa", "america", "arab", "asia", "europ", "spanish", "russia", "japan", "chin", "persia", "turk", "irish", "scottish", "greek", "jewish", "german", "french", "italian",
                          "brazil", "cuba", "mexic", "korea", "balkan", "nordic", "english", "british", "christm", "halloween", "new", "easter", "русск", "индийск", "арабск", "персидск", "турецк", "ирландск", "японск",
                          "китайск", "испанск", "африканск", "европейск", "греческ", "еврейск", "французск", "итальянск", "кавказск", "восточн", "нов", "рождеств", "пасх", "хэллоуин"]
    /// A run of capitals right after these is a place, a platform or the person the song is for ("for Instagram Reels", «в Нижнем Новгороде»).
    static let placings: Set<String> = ["for", "in", "at", "from", "on", "to", "для", "в", "во", "на", "из", "про", "к", "до", "о", "об"]
    /// A dedication names a person, no artist.
    static let dedications = ["dedicat*", "in memory", "посвящ*", "памяти", "в память"]
    /// Words that give the new song its own title.
    static let titles = ["called", "named", "titled", "title*", "name", "назван*", "назови*", "называ*", "названием", "заголов*"]

    /// Tunings of a handpan and modes: "Low Pygmy", "D Kurd" and «пигми» name no artist.
    static let tunings: Set<String> = Set(ScaleCatalog.all.flatMap { $0.name.lowercased().split { !$0.isLetter }.map(String.init) })
        .union(["lydian", "ionian", "aeolian", "locrian", "sabye", "hirajoshi", "mystic", "oxalis", "sirena", "ysha", "annaziska", "onoleo", "akebono", "romanian", "hungarian", "gypsy", "raga", "low",
                "курд", "амара", "кельтский", "селтик", "пигми", "хиджаз", "интеграл", "эквинокс", "эгейский", "миксолидийский", "дорийский", "фригийский", "лидийский"])

    static let small: Set<String> = ["the", "and", "for", "from", "but", "not", "you", "your", "its", "our", "are", "was", "let", "this", "that", "has", "have", "into", "over", "under", "для", "под", "над", "без",
                                     "что", "или", "это", "этот", "эта", "есть", "пусть", "чтобы", "где", "там", "тут", "она", "оно", "они", "его", "при", "про", "уже", "еще", "все", "весь"]
    /// Words of requests that name nothing, by how they start: moods, parts, tempo, technique, places of a sound.
    static let common = ["accompan", "birthday", "christm", "holiday", "story", "vibe", "wedding", "year", "yoga", "йог", "истори", "новогод", "рождеств", "свадьб", "свадеб", "acoust", "again", "airy", "ambient", "andante", "arpeg", "arrang", "atmosph", "autumn", "backing", "ballad", "bars", "beaut", "bowed", "breath", "bright", "bridge", "build",
                         "calm", "chord", "chorus", "cinema", "classic", "climax", "cold", "composition", "dance", "danc", "dark", "deep", "demo", "dream", "drone", "drop", "duet", "duo", "dynamic", "easy", "electr",
                         "emotion", "ending", "energ", "epic", "ethn", "evening", "every", "experim", "fast", "feel", "film", "fingerpick", "finger", "first", "folk", "forest", "fusion", "gentle", "give", "grand", "happy", "hard", "harmon",
                         "heavy", "high", "home", "hope", "improv", "indian", "instrument", "intense", "intim", "intro", "joy", "key", "late", "latin", "layer", "lead", "light", "live", "long", "loop", "loud",
                         "love", "low", "lyric", "major", "make", "melan", "melod", "middle", "minim", "minor", "modern", "mood", "morning", "motion", "music", "myster", "natur", "natural", "new", "night", "nostalg",
                         "ocean", "only", "open", "orchest", "outro", "part", "pattern", "picking", "piece", "play", "please", "power", "progress", "quiet", "rain", "real", "record", "relax", "repeat", "rhyth", "riff", "road", "romant", "sad",
                         "scale", "sea", "second", "section", "short", "simple", "singer", "slow", "smooth", "soft", "solo", "song", "sound", "space", "spars", "spring", "sketch", "steady", "still", "style", "summer", "sunrise", "sunset", "sunny",
                         "sustain", "tempo", "tender", "tension", "tense", "texture", "then", "theme", "third", "track", "trailer", "trio", "tune", "tuning", "upbeat", "uplift", "verse", "very", "vintage", "vocal", "voice", "warm", "wide", "winter", "with", "without", "write",
                         "ableton", "logic", "garageband", "bpm", "instagram", "reels", "tiktok", "youtube", "spotify", "video", "podcast", "window", "river", "lake", "mountain", "snow", "water", "moon", "stars", "sky", "hour", "moment",
                         "day", "sunday", "heart", "place", "room", "garden", "time", "baby", "york", "west", "east", "north", "south", "african", "american", "arab", "asian", "european", "spanish", "russian", "japanese", "chinese", "persian", "turkish", "iranian", "irish",
                         "акуст", "аккорд", "аранж", "атмосф", "баллад", "бархат", "бридж", "быстр", "вальс", "верх", "весел", "весен", "весн", "вечер", "вокал", "восточн", "вступл", "втор", "гармон", "глубок", "голос", "грув", "груст", "густ",
                         "дуэт", "живо", "жёстк", "жестк", "зим", "игра", "инструм", "интро", "интим", "как", "кинем", "композ", "концовк", "космос", "красив", "куплет", "ладо", "легк", "лет", "лирич", "любо", "мажор", "мантр", "медит", "медлен", "мелод", "мечт",
                         "минор", "минимал", "мистич", "мне", "море", "музык", "мягк", "мрачн", "настро", "начал", "нежн", "низк", "ночн", "ночь", "нужн", "нужен", "осен", "основ", "открыт", "парт", "первы", "перв", "песн", "плавн", "пожалуй", "полёт", "полет",
                         "понемногу", "потом", "похож", "прип", "проигрыш", "прост", "простор", "развит", "рассвет", "рефрен", "ритм", "романт", "русск", "сдела", "светл", "северн", "сильн", "скорост", "сложн", "соло", "солнечн", "создай", "соч", "спокойн",
                         "стил", "стру", "такт", "тембр", "темп", "тепл", "тих", "тональн", "традиц", "трек", "трио", "туман", "тяж", "утр", "фольк", "фон", "фьюж", "характер", "холодн", "хочу", "инстаграм", "рилс", "ютуб", "тикток", "видео", "ролик", "океан", "закат", "восход", "дожд", "окн", "река", "реки", "озер", "горы", "снег", "ветер", "лунн", "звезд", "небо", "сердц", "малыш", "част", "чист", "широк", "экспер", "эмоц", "энерг", "эпич", "этн", "южн", "ярк"]

    // MARK: Reading

    static func says(_ words: [String], _ keys: [String]) -> Bool {
        words.indices.contains { index in
            let tail = Array(words[index...].prefix(4))
            return keys.contains { StyleBand.starts(tail, key: $0) } && !InstrumentRequest.negated(words, at: index)
        }
    }

    /// The whole piece is to be quiet: a quiet word not after "no" or "about" and not about one of its parts. 84: a part may be named before it
    /// («начинается тихо», "starts quiet"), and `named` music that is loud somewhere is quiet only as a lullaby or a meditation.
    static func isQuiet(_ words: [String], named: @autoclosure () -> Bool = false) -> Bool {
        let places = words.indices.filter { index in
            guard isQuietWord(words[index]) || isForSleep(words, at: index), !InstrumentRequest.negated(words, at: index) else { return false }
            let before = words[..<index].reversed().prefix { !InstrumentRequest.isPunctuation($0) }.prefix(4)
            let after = words[(index + 1)...].prefix { !InstrumentRequest.isPunctuation($0) }.prefix(3)
            return !before.contains(where: aboutWords.contains) && !(before.prefix(3) + after).contains { word in partWords.contains { StyleBand.starts([word], key: $0) } }
        }
        guard !places.isEmpty, says(words, loudWords), !places.contains(where: { index in restWords.contains { StyleBand.starts([words[index]], key: $0) } }) else { return !places.isEmpty }
        return !named()
    }
    /// 84: «для сна», «перед сном», no «Треугольный сон».
    private static func isForSleep(_ words: [String], at index: Int) -> Bool { index > 0 && ["сна", "сном"].contains(words[index]) && ["для", "перед", "глубокого", "крепкого"].contains(words[index - 1]) }
    private static func isQuietWord(_ word: String) -> Bool { quietWords.contains { StyleBand.starts([word], key: $0) } }

    /// 84 · A quiet word that opens a name asks for nothing: "Sleep Token", "Quiet Riot", "Sleeping with Sirens", «группа «Тихий час»». "Silent Night",
    /// "Quiet Handpan Music" and "A Quiet Place" are quiet.
    static func withoutQuietNames(_ text: String) -> (text: String, found: Bool) {
        var phrases = phrases(text), found = false
        for place in phrases.indices {
            let words = phrases[place].words, lower = words.map(plain)
            guard let index = words.indices.first(where: { index in words[index].first?.isUppercase == true && openingWords.contains { StyleBand.starts([lower[index]], key: $0) } }) else { continue }
            let introduced = lower[..<index].indices.contains { start in introduction(lower, at: start)?.next == index }
            if phrases[place].quoted {
                guard place > 0, let last = phrases[place - 1].words.last, plain(last).hasPrefix("групп") || last == "band" else { continue }
            } else {
                guard index == 0 || !["a", "an", "my", "our", "мой", "моя", "моей", "наш", "наша"].contains(lower[index - 1]) else { continue }
                var next = index + 1
                while next < words.count, ["with", "of", "the", "and"].contains(words[next]) { next += 1 }
                let run = words[next...].prefix(while: isCapital)
                guard run.first.map(isStrange) ?? (introduced && next == words.count),
                      !run.contains(where: { InstrumentWords.match(plain($0), next: "") != nil || InstrumentRequest.isBeatWord(plain($0)) }) else { continue }
            }
            phrases[place].words.remove(at: index); found = true
        }
        return found ? (phrases.map { $0.words.joined(separator: " ") }.joined(separator: ", "), true) : (text, false)
    }
    private static func plain(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "ё", with: "е") }

    /// A stretch of the request between commas, quotes and full stops, in its own letters.
    struct Phrase: Equatable { var words: [String]; var quoted: Bool; var opens: Bool }

    static func phrases(_ text: String) -> [Phrase] {
        var result: [Phrase] = [], words: [String] = [], word = "", quoted = false, opens = true
        func endWord() { if !word.isEmpty { words.append(word); word = "" } }
        func endPhrase(sentence: Bool = false) {
            endWord()
            if !words.isEmpty { result.append(Phrase(words: words, quoted: quoted, opens: opens)); words = []; opens = false }
            if sentence { opens = true }
        }
        for character in text {
            switch character {
            case "«", "„": endPhrase(); quoted = true
            case "»", "”": endPhrase(); quoted = false
            case "\"", "“": endPhrase(); quoted.toggle()
            case ",", ":", ";", "(", ")", "–", "—", "/", "+": endPhrase()
            case ".", "!", "?", "\n": endPhrase(sentence: true)
            default: if character.isWhitespace { endWord() } else { word.append(character) }
            }
        }
        endPhrase()
        return result
    }

    /// A word that may belong to a name: three letters or more, no instrument, beat, style, chord or common word.
    static func isStrange(_ word: String) -> Bool {
        let lower = plain(word)
        guard lower.filter(\.isLetter).count > 2, !small.contains(lower), !common.contains(where: { lower.hasPrefix($0) }), !isQuietWord(lower),
              !tunings.contains(lower), !InstrumentRequest.isBeatWord(lower), InstrumentWords.match(lower, next: "") == nil, RulesBackingComposer.genre(for: lower) == nil, StyleBand.style(lower) == nil else { return false }
        return (try? Chord.parse(word)) == nil
    }

    static func isCapital(_ word: String) -> Bool { word.first?.isUppercase == true && word.contains(where: \.isLowercase) }
    /// Words a dedication or a plain sentence opens with ("For Anna", «Для Анны»); they belong to no name.
    static let openers: Set<String> = ["for", "to", "with", "in", "on", "at", "my", "by", "from", "of", "and", "для", "под", "на", "про", "об", "ко", "со", "мой", "моя", "мое", "мне", "нам"]
    /// "Handpan And Flute For My Mother": a text that writes all its words large says nothing with its capitals.
    static func isTitleCase(_ phrases: [Phrase]) -> Bool {
        let words = phrases.flatMap(\.words), rest = phrases.flatMap { $0.words.dropFirst() }
        return rest.contains { isCapital($0) && openers.contains($0.lowercased()) } && words.allSatisfy { $0.count < 4 || $0.first?.isLowercase != true }
    }
    static func isLatin(_ word: String) -> Bool { word.unicodeScalars.contains { ("a"..."z").contains(Character($0).lowercased()) } }

    /// 84 · A word after "in the style of" that may be a name though it begins like an ordinary one ("Coldplay", "Nightwish", «Кино», "U2").
    static func isProper(_ word: String) -> Bool {
        let lower = plain(word)
        guard lower.filter(\.isLetter).count > 2 || (lower.count > 1 && lower.contains(where: \.isNumber)), !small.contains(lower), !peoples.contains(where: { lower.hasPrefix($0) }), !isQuietWord(lower), !tunings.contains(lower),
              !InstrumentRequest.isBeatWord(lower), InstrumentWords.match(lower, next: "") == nil, RulesBackingComposer.genre(for: lower) == nil, StyleBand.style(lower) == nil else { return false }
        return (try? Chord.parse(word)) == nil
    }

    /// The words before a name that start at `index` («в стиле группы»), and where the name begins.
    private static func introduction(_ lower: [String], at index: Int) -> (next: Int, strong: Bool)? {
        let tail = Array(lower[index...].prefix(5))
        let strong = strongIntroductions.first { StyleBand.starts(tail, key: $0) }
        guard let key = strong ?? introductions.first(where: { StyleBand.starts(tail, key: $0) }) else { return nil }
        var next = index + key.split(separator: " ").count, isBand = false
        while next < lower.count, kinds.contains(lower[next]) { isBand = isBand || lower[next] != "the"; next += 1 }
        return (next, strong != nil || isBand)
    }

    /// An artist or a song by the way it is written: a name after "in the style of" or «в духе», two capitalised words in a row
    /// ("Parasol Peak"), a title in quotes. 84: a single capitalised word anywhere else is a place, a platform or a word of the sentence ("Bali",
    /// "YouTube", «Закат»), unless it is a name everybody knows (`known`, `ordinary`).
    static func isNamed(_ text: String) -> Bool {
        let phrases = phrases(text), titled = isTitleCase(phrases), russian = text.lowercased().unicodeScalars.contains { (0x0430...0x044F).contains($0.value) }
        for (place, phrase) in phrases.enumerated() {
            let words = phrase.words, lower = words.map(plain)
            guard !lower.contains(where: { InstrumentRequest.negations.contains($0) }), !lower.indices.contains(where: { index in dedications.contains { StyleBand.starts(Array(lower[index...]), key: $0) } }) else { continue }
            if phrase.quoted {
                let before = place > 0 ? phrases[place - 1].words.map(plain) : []
                if before.suffix(2).contains(where: { word in titles.contains { StyleBand.starts([word], key: $0) } }) { continue }
                if words.contains(where: isStrange) || (words.contains(where: isProper) && before.indices.contains { introduction(before, at: $0).map { $0.strong && $0.next == before.count } ?? false }) { return true }
                continue
            }
            for index in words.indices {
                guard let (next, strong) = introduction(lower, at: index), next < words.count else { continue }
                let run = Array(words[next...].prefix { $0.first?.isUppercase == true })
                // "In the style of Bossa Nova" is a style, no artist.
                if !run.isEmpty, StyleBand.style(run.joined(separator: " ")) == nil, run.contains(where: strong && !titled ? isProper : isStrange) { return true }
                if russian, isLatin(words[next]), isStrange(words[next]) { return true }
            }
            if titled { continue }
            // A run of capitalised words, joined by "of" or "the" ("Sons of Kemet").
            var run = 0, strange = false, placed = false
            for (index, word) in (words + [""]).enumerated() {
                if isCapital(word), run > 0 || !openers.contains(lower[index]) {
                    if run == 0 { placed = index > 0 && placings.contains(lower[index - 1]) }
                    run += 1; strange = strange || isStrange(word)
                } else if run > 0, ["of", "the", "and", "de", "van", "von"].contains(word) { continue }
                else { if run > 1, strange, !placed { return true }; run = 0; strange = false }
            }
            if words.count == 1, isCapital(words[0]), ordinary.contains(lower[0]) { return true }
        }
        return false
    }

    // MARK: An answer without a beat

    /// Whether a song of these words has drums: they name a drum or a kit, an artist or a song, or a style that stands on its beat.
    /// A ballad, an ambient or a film piece may do without one.
    static func needsBeat(_ words: String) -> Bool {
        if DrumWish.of(words).asked { return true }
        guard InstrumentRequest.wantsRhythm(words), StyleBand.wantsBeat(words) else { return false }
        if let named = beat(words) { return named }
        if let genre = RulesBackingComposer.styleGenre(words) { return genre != .acoustic && genre != .world }
        return StyleBand.style(words).map { $0.beat && !stillBands.contains($0.id) } ?? false
    }

    /// Quiet music whose beat may take its time: ambient, a ballad, a film piece, classical, Indian and Near Eastern music.
    static func isStill(_ words: String) -> Bool {
        if StyleBand.band(for: words).map({ stillBands.contains($0.id) }) == true { return true }
        return RulesBackingComposer.styleGenre(words) == .acoustic && beat(words) != true
    }

    /// 84 · An answer that left every part without a beat though the words ask for music with drums: the rules' beats come in from the
    /// second part to the one before the last, and a note says so.
    static func withBeat(_ parts: [BackingPlan.Part], brief: BackingBrief, project: Project, repairs: inout [String]) -> [BackingPlan.Part] {
        let words = brief.words
        guard parts.count > 1, parts.allSatisfy({ $0.rhythm == "none" || $0.rhythm.isEmpty }), needsBeat(words) else { return parts }
        let rules = RulesBackingComposer.plan(brief, project: project).sections.filter { $0.rhythm != "none" && !$0.rhythm.isEmpty }
        guard let verse = rules.first(where: { RulesBackingComposer.role(of: $0.name) != .chorus }) ?? rules.first else { return parts }
        let chorus = rules.first { RulesBackingComposer.role(of: $0.name) == .chorus } ?? verse
        var parts = parts
        for index in parts.indices where index > 0 && (index < parts.count - 1 || parts.count == 2) {
            parts[index].rhythm = RulesBackingComposer.role(of: parts[index].name) == .chorus ? chorus.rhythm : verse.rhythm
        }
        repairs.append(InstrumentRequest.asksForBeat(words) ? NSLocalizedString("The words ask for a beat, so the parts after the intro got one.", comment: "AI repair")
                       : NSLocalizedString("The answer had no beat, so the parts after the intro got one that suits the request.", comment: "AI repair"))
        return parts
    }
}
