import Foundation

// MARK: - 56 · Offline composer

/// Writes a `BackingPlan` on the device, without a network: the same plan Claude writes, from
/// rules. Used when there is no connection or no key, and to suggest a first backing.
public enum RulesBackingComposer {
    /// The genre a style text points to, by name or by common words in English and Russian. Words
    /// match whole words (61: "change" is not "hang", «драма» not «драм»); a word's start may name
    /// it in another form («акустика», «гитарой», "chillout"). An instrument or drum that belongs to
    /// a style counts too ("handpan", "cajon": acoustic). 84: a kind of a broad word, or an artist, says it better
    /// («электроника, хаус»: house).
    public static func genre(for style: String) -> BeatPreset.Genre? {
        let words = positiveGenreWords(style)
        guard !words.isEmpty, let genre = genre(in: words) ?? NamedMusic.genre(for: style) else { return nil }
        return StyleBand.exactGenre(words) ?? genre
    }

    private static func genre(in words: [String]) -> BeatPreset.Genre? {
        // 73 · A style word beats an instrument word: «рок с гитарами» and "rock anthem with big guitars" are rock, not
        // acoustic (the bare word "guitar" is an acoustic sign only when no style is named).
        for entry in styleWords where entry.names.contains(where: { includes(words, key: $0) }) { return entry.genre }
        if let title = titleGenre(words) { return title }
        for entry in styleWords where entry.sounds.contains(where: { includes(words, key: $0) }) {
            // 84: so does a style only the band table knows ("metal guitar" plays the rock beats), and a distorted guitar alone is rock.
            var sound = entry.genre
            if entry.genre == .acoustic, let named = entry.sounds.first(where: { includes(words, key: $0) }), ["guitar", "гитар"].contains(named),
               InstrumentRequest.readings(words).contains(where: { $0.entry.id == "electric-overdrive" }) { sound = .rock }
            guard StyleBand.enabled, let style = StyleBand.exact(words), !style.band.yields else { return sound }
            return style.genre ?? style.band.genre ?? sound
        }
        // 84: a tombak, a darbuka or a kanun and no style word: world music, not the pop every nameless request fell to.
        // A style only the band table knows keeps its own beat, kit and band ("trip hop with a kanun", «метал с удом»). `exact`: `style` asks for the genre again.
        if StyleBand.enabled, let style = StyleBand.exact(words), style.band.id != StyleBand.nearEast.id { return nil }
        let text = words.joined(separator: " ")
        return HandDrums.wants(text) || MissingSounds.namesEast(text) ? .world : nil
    }

    /// 61 · The genre a text names by a style word alone ("lo-fi", «джаз», "ambient"), not by an
    /// instrument or a drum: a request that names only a handpan and a flute names no style.
    public static func styleGenre(_ text: String) -> BeatPreset.Genre? {
        let words = positiveGenreWords(text)
        guard !words.isEmpty else { return nil }
        for entry in styleWords where entry.names.contains(where: { includes(words, key: $0) }) { return entry.genre }
        return titleGenre(words)
    }

    /// Style words per genre, most specific first, and the instruments and drums that point to one.
    static let styleWords: [(genre: BeatPreset.Genre, names: [String], sounds: [String])] = [
        (.acoustic, ["acoustic", "акуст", "ambient", "эмбиент", "ballad", "баллад"],
         ["handpan", "hand pan", "хэндпан", "хендпан", "хэнд пан", "ханг", "hang", "hangdrum", "cajon", "кахон", "frame", "framedrum", "фрейм", "рамочн", "рамн", "tambourine", "тамбурин", "guitar", "гитар"]),
        (.lofi, ["lofi", "lo-fi", "лофи", "лоу-фай", "лоуфай", "ло-фай", "лофай", "chill", "чил"], []),
        (.house, ["house", "хаус"], []), (.techno, ["techno", "техно"], []), (.jazz, ["jazz", "джаз", "bossa", "босса", "босанов", "bebop", "бибоп", "бебоп"], []),
        (.funk, ["funk", "фанк", "disco", "диско"], []), (.rnb, ["r&b", "rnb", "ар-н-би", "арэнби", "арнби", "соул", "soul"], []), (.pop, ["pop", "поп", "попс", "популярн"], []),
        (.rock, ["rock", "рок"], []), (.trap, ["trap", "трэп", "треп", "трап"], []), (.reggaeton, ["reggaeton", "реггетон"], []),
        (.afro, ["afro", "афро"], []), (.synthwave, ["synthwave", "synth wave", "retrowave", "синтвейв", "синт-вейв", "ретровейв", "vaporwave", "вейпорвейв", "darkwave", "dark wave", "дарквейв", "synth pop", "synthpop", "синти поп", "синтипоп", "80s", "80-х", "восьмидесят"], []), (.dnb, ["drum and bass", "drum n bass", "drum&bass", "dnb", "jungle", "джангл", "драм", "днб"], []),
        (.world, ["world", "этно", "ethnic"], []), (.boomBap, ["boom bap", "бум бэп", "бумбэп", "бум бап", "hip-hop", "хип-хоп", "hip hop", "hiphop", "хипхоп", "rap", "рэп", "рэпа"], []),
        // 84: genres whose name the titles below do not give.
        (.bass, ["dubstep", "дабстеп"], []), (.phonk, ["фонк"], []), (.drill, ["дрилл"], []), (.garage, ["гэридж"], []), (.chiptune, ["чиптюн", "8-bit", "восьмибит"], []),
    ]

    /// A genre's own name or id in the words ("Drum & Bass", "UK Garage", "phonk"); the id "bass"
    /// alone is a bass line, not bass music.
    static func titleGenre(_ words: [String]) -> BeatPreset.Genre? {
        BeatPreset.Genre.allCases.first { genre in
            includes(words, key: genre.title) || (genre != .bass && words.contains(genre.rawValue.lowercased()))
        }
    }

    /// 78 · The words of a request that are *wanted*: what a negation reaches ("NO harp, NO R&B, no electronic beats", «без рока»)
    /// is left out, so a style or sound the musician refused never names the genre or the band. A negation covers the words after
    /// it up to a comma, a period, "and", "but", "with", "plus" or four words; "or" carries it on.
    /// 84: and so does a list («без рока, метала и электронных битов»); «рок не нужен» and «вместо рока джаз» leave out the rock (`RefusedWords`).
    static func positiveGenreWords(_ text: String) -> [String] { text.utf8.count > 40 ? wantedWords(text) { wanted(in: text) } : wanted(in: text) }
    private static let wantedWords = ReadOnce<String, [String]>()
    private static func wanted(in text: String) -> [String] {
        // Its own reading of the words (the instrument parser splits "r&b"): letters, digits and "&" make a word, ",.;!?" are breaks.
        var tokens: [String] = []
        var current = ""
        // 84: "hip-hop" and «дип-хауса» are one word to a refusal, any other word is read by its parts.
        func add() {
            tokens += RefusedWords.isCompound(current) ? [current] : current.split(separator: "-").map { InstrumentRequest.spelled(String($0)) }
            current = ""
        }
        // 84: "don't use rock" is "do not use rock", and a new line ends a sentence.
        for character in RefusedWords.spelledOut(PlainRequest.text(text)).lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "n't", with: " not") {
            if character.isLetter || character.isNumber || character == "&" || (character == "-" && !current.isEmpty) { current.append(character); continue }
            add()
            if ",.;!?:/\n".contains(character) { tokens.append(character == ":" ? "," : character == "\n" ? "." : String(character)) }
        }
        add()
        var dropped = Set<Int>()
        let refused = RefusedWords(tokens)
        for index in tokens.indices {
            if refused.place(index) != nil {
                dropped.formUnion(index..<(index + max(1, refused.length(index))))
                if let kind = refused.kind(of: index) { dropped.insert(kind) }
            }
            guard RefusedWords.refuses(tokens, index) else { continue }
            dropped.insert(index)
            // 84: «не только рок», "not just jazz" name the style; «вместо рока джаз» and "take out the vocals" reach what they name.
            var next = index + 1, covered = 0
            if refused.swaps(index) || RefusedWords.omits(tokens, index) || refused.spares(index) || (next < tokens.count && InstrumentRequest.asksAfterAll.contains(tokens[next])) { continue }
            while next < tokens.count, covered < 4, !InstrumentRequest.breaks.contains(tokens[next]) || InstrumentRequest.alternatives.contains(tokens[next]) {
                // "No drums ambient piano" is ambient music.
                if refused.length(next) > 0, refused.place(next) == nil { break }
                dropped.insert(next); covered += 1; next += 1
            }
        }
        // "Lots of space", "leave some space": room for a voice.
        // "My new house, piano", "the end of the world": a place, unless music follows ("a house track", "the house beat").
        func isPlace(_ index: Int) -> Bool {
            guard ["house", "world"].contains(tokens[index]), index > 0, ["my", "our", "your", "his", "her", "the", "a", "new", "old", "this", "whole"].contains(tokens[index - 1]) else { return false }
            return index + 1 == tokens.count || InstrumentRequest.breaks.contains(tokens[index + 1]) || [",", ".", ";", "!", "?", "is", "at", "by", "on", "we", "i"].contains(tokens[index + 1])
        }
        func isRoom(_ index: Int) -> Bool { tokens[index] == "space" && index > 0 && ["of", "some", "more", "much", "leave", "enough"].contains(tokens[index - 1]) }
        // «Группа Кино» is a band, no film music.
        for index in tokens.indices.dropFirst() where tokens[index] == "кино" && tokens[index - 1].hasPrefix("групп") { dropped.insert(index) }
        let kept = tokens.indices.filter { !dropped.contains($0) && !isRoom($0) && !isPlace($0) && !isOther(tokens[$0], next: tokens[($0 + 1)...].first { $0 != "," } ?? "") }.map { tokens[$0] }
        return styleOnly(genreWords(kept.joined(separator: " ")))
    }

    /// 84 · "Hip-hop with an acoustic guitar", «рок с акустической гитарой»: the word is the instrument's, as the style profile reads it too
    /// (`MusicStyleProfile.cues`). It took the style's beat, kit and band away, and house became a ballad with brushes. Without a style ("acoustic
    /// guitar and piano") it still makes an acoustic song.
    static func styleOnly(_ words: [String]) -> [String] {
        let own = words.indices.filter { index in
            guard ["acoustic", "акустич"].contains(where: { words[index].hasPrefix($0) }), index + 1 < words.count else { return false }
            if InstrumentRequest.names(words, at: index + 1) || InstrumentRequest.isBassWord(words[index + 1]) || words[index + 1].hasPrefix("установк") { return true }
            return ["and", "or", "и", "или"].contains(words[index + 1]) && index + 2 < words.count && ["electric", "электр"].contains { words[index + 2].hasPrefix($0) }
        }
        guard !own.isEmpty else { return words }
        let rest = words.indices.filter { !own.contains($0) }.map { words[$0] }
        return StyleBand.namesStyle(rest) ? rest : words
    }

    /// 84 · Style names in the case «без» asks for: a list after it goes on («без рока, метала и панка»).
    static let refusedStyles: Set<String> = ["рока", "метала", "металла", "джаза", "панка", "фанка", "хауса", "блюза", "фолка", "рэпа", "трэпа", "трепа", "трапа", "фая", "лоуфая", "соула", "попа", "гранжа", "эмбиента", "госпела", "дабстепа", "кантри", "регги"]

    /// A style text's words: lower case, ё as е, split at anything but letters, digits and "&".
    static func genreWords(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split { character in !(character.isLetter || character.isNumber || character == "&") }.map(String.init)
    }

    /// Keys only a whole word matches ("hangout" is no hang, "trapped" no trap, «драма» no drum and bass, 84: «попробуй» no pop).
    static let wholeWordKeys: Set<String> = ["hang", "trap", "трэп", "треп", "трап", "драм", "pop", "поп", "frame", "rap", "рэп"]

    /// 84 · Everyday words that begin like a style: "technology" is no techno, "discovery" no disco, «роковая женщина» no rock, «таблица» no tabla.
    static func isOther(_ word: String, next: String = "") -> Bool {
        guard let first = word.first, "tdrhwтдрлм".contains(first) else { return false }
        func starts(_ word: String, _ stems: [String]) -> Bool { stems.contains { word.hasPrefix($0) } }
        if starts(word, ["роков"]) { return starts(next, ["женщин", "ошибк", "любов", "судьб", "случа", "встреч", "ноч", "красот", "день", "дня"]) }
        if word == "metal" || word == "rock" { return starts(next, word == "metal" ? ["bowl", "plate", "gate", "roof", "detector", "fence"] : ["garden", "climb", "bottom"]) }
        // A handpan's trance is a state, not a dance.
        if word == "trance" || word == "транс" { return starts(next, ["meditat", "медитац", "медитат", "state", "journey"]) }
        if word.hasPrefix("латинск") { return starts(next, ["алфавит", "букв", "язык", "шрифт"]) }
        return starts(word, ["technolog", "technic", "техник", "технолог", "технич", "discover", "discount", "discomfort", "discuss", "дискомфорт", "дискусс", "rocket", "рокот", "рокиров", "household", "housewi", "housing", "worldwide", "таблиц", "таблет", "металлург"])
    }

    /// Whether the key's words stand together in `words`; its last word of three letters or more
    /// may start a longer word unless it is a whole-word key.
    static func includes(_ words: [String], key: String) -> Bool {
        let parts = genreWords(key)
        guard !parts.isEmpty, words.count >= parts.count else { return false }
        for start in 0...(words.count - parts.count) {
            let fits = parts.indices.allSatisfy { offset in
                let word = words[start + offset], part = parts[offset]
                if word == part { return offset > 0 || !namesOtherDrums(words, at: start) }
                return offset == parts.count - 1 && part.count >= 3 && !wholeWordKeys.contains(part) && word.hasPrefix(part)
            }
            if fits { return true }
        }
        return false
    }

    /// 84 · «Драм-машина» is a machine, «фрейм-драм», «ханг драм» and "a frame drum and bass" name a hand drum, "a drum and bass guitar" two instruments: no drum and bass;
    /// «Кинг Конг» plays no congas.
    static func namesOtherDrums(_ words: [String], at index: Int) -> Bool {
        let before = index > 0 ? words[index - 1] : "", after = words[(index + 1)...].prefix(3)
        switch words[index] {
        case "драм", "drum":
            if before == "пан" || ["ханг", "хенг", "хэнг", "хэндп", "хендп"].contains(where: { before.hasPrefix($0) }) { return !["н", "n", "энд", "&"].contains(after.first ?? "") }
            return after.first?.hasPrefix("маш") == true || (after.count == 3 && after.last?.hasPrefix("guitar") == true) || ["frame", "hand", "goblet", "hang", "steel", "tongue", "tank", "rav", "фрейм", "хэнд", "стил", "рав"].contains(before)
        case "конг": return before == "кинг"
        default: return false
        }
    }

    /// Texture and bass that suit a genre. 74: with a seed, one of the genre's pairs (`pairs(for:)`);
    /// seed 0 is the classic pair every earlier build chose.
    public static func defaults(for genre: BeatPreset.Genre, seed: UInt64 = 0) -> (texture: ChordTexture, bass: BassStyle) {
        let list = pairs(for: genre)
        guard seed != 0 else { return list[0] }
        var state = seed ^ (UInt64(BeatPreset.Genre.allCases.firstIndex(of: genre) ?? 0) &+ 1) &* 0x9e37_79b9_7f4a_7c15
        return list[Int(FeelDice.splitMix(&state) % UInt64(list.count))]
    }

    /// 74 · Three or four texture and bass pairs that suit a genre, the classic pair first.
    public static func pairs(for genre: BeatPreset.Genre) -> [(texture: ChordTexture, bass: BassStyle)] {
        switch genre {
        case .acoustic: [(.handpan, .ostinato), (.broken, .rootFifth), (.strum, .eighths), (.arpeggio, .rootFifth)]
        case .lofi: [(.pad, .held), (.broken, .syncopated), (.arpeggio, .held), (.pad, .rootFifth)]
        case .trap, .drill, .phonk: [(.pad, .held), (.arpeggio, .held), (.pad, .syncopated), (.broken, .held)]
        case .pop: [(.pulse, .eighths), (.arpeggio, .eighths), (.strum, .rootFifth), (.broken, .syncopated)]
        case .rock: [(.strum, .eighths), (.pulse, .eighths), (.strum, .rootFifth), (.pulse, .octaves)]
        case .house, .techno, .garage, .electro: [(.offbeat, .octaves), (.pulse, .octaves), (.arpeggio, .eighths), (.offbeat, .eighths)]
        case .jazz: [(.broken, .walking), (.arpeggio, .walking), (.offbeat, .walking), (.broken, .syncopated)]
        case .funk, .reggaeton, .afro, .jersey: [(.offbeat, .syncopated), (.pulse, .syncopated), (.strum, .syncopated), (.broken, .syncopated)]
        case .rnb, .boomBap, .westCoast: [(.broken, .syncopated), (.pad, .syncopated), (.arpeggio, .syncopated), (.broken, .rootFifth)]
        case .synthwave, .chiptune: [(.arpeggio, .eighths), (.pulse, .eighths), (.pad, .octaves), (.offbeat, .eighths)]
        case .world: [(.arpeggio, .ostinato), (.handpan, .ostinato), (.broken, .ostinato), (.strum, .rootFifth)]
        case .dnb, .bass: [(.pad, .rootFifth), (.offbeat, .rootFifth), (.pad, .held), (.arpeggio, .rootFifth)]
        }
    }

    /// 58 · How a genre is usually played (the designer's table): machine styles stay on the grid,
    /// club and trap styles move lightly, band styles play naturally, lo-fi, jazz, acoustic and
    /// world loosely. Every genre has an entry (a switch, so a new genre must choose).
    public static func feel(for genre: BeatPreset.Genre) -> FeelLevel {
        switch genre {
        case .techno, .chiptune: .none
        case .trap, .drill, .house, .garage, .dnb, .phonk, .synthwave, .bass, .electro: .light
        case .pop, .rnb, .rock, .funk, .reggaeton, .afro, .boomBap, .westCoast, .jersey: .natural
        case .lofi, .jazz, .acoustic, .world: .loose
        }
    }

    /// 58 · The strumming hand a genre suggests for the strum texture (nil = normal).
    public static func strumHand(for genre: BeatPreset.Genre) -> StrumHand? {
        switch feel(for: genre) {
        case .loose: .lazy
        case .light: .tight
        default: nil
        }
    }

    public enum Role { case intro, verse, chorus, bridge, outro }
    public static func role(of name: String) -> Role {
        let text = name.lowercased()
        if text.contains("intro") || text.contains("вступ") { return .intro }
        // 65: a climax (British jazz, film music) is where a chorus would be.
        if text.contains("chorus") || text.contains("hook") || text.contains("drop") || text.contains("припев") || text.contains("climax") || text.contains("кульминац") { return .chorus }
        if text.contains("bridge") || text.contains("бридж") || text.contains("break") { return .bridge }
        if text.contains("outro") || text.contains("конц") || text.contains("финал") { return .outro }
        return .verse
    }

    /// Scale degrees (indices into the key's seven chords) for a part's role.
    public static func degrees(_ role: Role, minor: Bool) -> [Int] {
        switch (role, minor) {
        case (.verse, false): [0, 4, 5, 3]      // I V vi IV
        case (.chorus, false): [3, 4, 0, 5]     // IV V I vi
        case (.bridge, false): [5, 3, 0, 4]     // vi IV I V
        case (.intro, false): [0, 3]
        case (.outro, false): [3, 0]
        case (.verse, true): [0, 5, 2, 6]       // i VI III VII
        case (.chorus, true): [5, 6, 0, 0]      // VI VII i i
        case (.bridge, true): [3, 5, 2, 6]      // iv VI III VII
        case (.intro, true): [0, 6]
        case (.outro, true): [5, 0]
        }
    }

    public static func energy(_ role: Role) -> SectionEnergy {
        switch role { case .intro, .bridge, .outro: .calm; case .verse: .normal; case .chorus: .dense }
    }

    /// The ready beat of a genre closest to the tempo; `variation` walks through the others.
    /// 84 · `kit`: the song's drums. The cycles of a tabla or a darbuka play on their own kit, and nothing else of the genre does there; any
    /// other kit plays the desert groove where a tabla's cycle came up.
    public static func rhythm(for genre: BeatPreset.Genre, bpm: Double, variation: Int = 0, kit: String? = nil) -> BeatPreset? {
        let own = genre == .world ? HandDrums.beats(on: kit) : []
        let presets = (own.isEmpty ? BeatPreset.presets(genre).filter { ($0.isTabla || !$0.playsOwnKit) && !FilmBeats.ids.contains($0.id) } : own).sorted { fit($0.bpm, bpm) < fit($1.bpm, bpm) }
        guard !presets.isEmpty else { return nil }
        let pick = presets[((variation % presets.count) + presets.count) % presets.count]
        return pick.isTabla && own.isEmpty ? BeatPreset.preset("world-desert") : pick
    }

    /// Distance between a beat's tempo and the song's, counting half and double time as a fit.
    public static func fit(_ beat: Int, _ bpm: Double) -> Double {
        [bpm, bpm * 2, bpm / 2].map { abs(Double(beat) - $0) }.min() ?? .infinity
    }

    /// 84: the key, the tempo or both may be the musician's (`planned`); the chords the words write out are the ones that play (`WrittenChords`).
    public static func plan(_ brief: BackingBrief, project: Project) -> BackingPlan {
        var plan = WrittenChords.applied(to: brief.planned(over: project) { stylePlan($0, project: $1) }, brief: brief, project: project)
        // 84: a name the rules know nothing about is not passed over in silence.
        if let name = NamedMusic.unknownName(brief.words) {
            plan.explanation += " " + String(format: NSLocalizedString("The app's own composer does not know %@: name a style or instruments, or ask Claude.", comment: "Offline composer"), name)
        }
        return plan
    }

    private static func stylePlan(_ brief: BackingBrief, project: Project) -> BackingPlan {
        let request = brief.words
        // 66: how the words want the style played (London jazz: straight drums, a handpan ostinato,
        // a bowed cello on the bass instead of the double bass, modal vamps, a hall); nil plays as before.
        let profile = MusicStyleProfile.resolve(words: request)
        // 65: a style the genres do not name plays its nearest genre (flamenco: acoustic, reggae:
        // its own band over the studio beats) instead of pop.
        // 84: a backing without a style is something to play over: hands and a calm band, no pop song (`SoftBeats`, `StyleBand.calmBandIDs`).
        let genre = profile?.genre ?? genre(for: request) ?? StyleBand.fallbackGenre(for: request) ?? (project.scale?.layout != nil || OwnInstrument.isBacking(request) ? .acoustic : .pop)
        // 61: the instruments the words name go on the tracks; a request that names only melodic
        // instruments ("handpan and bansuri flute") plays without a beat. 65: so does classical.
        // 84: a beat the words ask for plays there too ("a string quartet with a hip-hop beat").
        let beat = DrumWish.of(request).asked || (InstrumentRequest.wantsRhythm(request) && StyleBand.wantsBeat(request))
        // 74: "Try again" (variation > 0) moves on to another texture and bass pair of the genre.
        // 65: the style's own progressions (a blues plays 12-bar verses and choruses), chosen by the
        // request's words; "Try again" moves on to the next one.
        let family = profile?.harmonyFamily ?? StyleHarmony.family(request: request, project: project, genre: genre)
        let ways = pairs(request, family: family, genre: genre, project: project)
        let (texture, bass) = ways[max(0, brief.variation) % ways.count]
        // 65: a new form comes from the style's forms (`StyleForms`), unlike the last songs. 66: shaped
        // by the style profile (its sub-family's forms, tempo range, techniques and band).
        // 84: under a handpan hands play, not a drum kit (`SoftBeats`).
        if brief.form == .free, StyleForms.enabled { return SoftBeats.soften(formPlan(brief, project: project, genre: genre, family: family, beat: beat, profile: profile), words: request, genre: genre, profile: profile, brief: brief, project: project) }
        let verse = family == .blues ? 12 : 8
        var layout: [(name: String, bars: Int)] = project.sections.map { ($0.name, $0.length / barTicks) }
        if brief.form == .free { layout = [("Intro", 4), ("Verse", verse), ("Chorus", verse), ("Verse", verse), ("Chorus", verse), ("Outro", 4)] }
        if brief.form == .append { layout = [(project.sections.contains { role(of: $0.name) == .chorus } ? "Bridge" : "Chorus", 8)] }
        let verseBars = layout.first { StyleHarmony.kind(of: $0.name) == .verse }?.bars
        // A new song free to change its key takes the style's usual mode in the relative key (a
        // trap in A minor instead of C major, a blues in C major instead of A minor).
        // 84: a key the words name comes first (`keyed`), also over parts that stay, while no chords, melody or recording in them hold the old one.
        var keyed = project
        if !brief.keepKeyAndTempo, project.scale == nil {
            let wished = Self.keyed(project, words: request, usualMinor: profile?.prefersMinor ?? family.usualMinor)
            let held = !brief.lockedSections.isEmpty || !(project.audioTracks ?? []).isEmpty || project.patterns.contains { !($0.notes ?? []).isEmpty }
            if brief.form == .free || (brief.form == .keep && wished.named && !held) { keyed = wished.project }
        }
        let harmony = StyleHarmony.song(family, project: keyed, seed: StyleHarmony.seed(request), variation: brief.variation, verseBars: verseBars)
        // 66: a new song free to change its tempo takes the style's range (London jazz 84–118 BPM). 84: every style's (`StyleTempo`).
        let free = brief.form == .free && !brief.keepKeyAndTempo
        let tempo = (free ? StyleTempo.choice(request, profile: profile, variation: brief.variation)?.tempo : nil) ?? Int(project.bpm.rounded())
        let instruments = (profile.map { $0.instruments(in: request) } ?? InstrumentRequest.plan(request)).map { StyleBand.resolvingBareGuitar($0, words: request) }
        let hands = HandDrums.cycles(named: request, bpm: Double(tempo))
        let parts = layout.enumerated().map { index, part -> BackingPlan.Part in
            let partRole = role(of: part.name)
            let calm = partRole == .intro || partRole == .outro
            var chords = harmony.plan(StyleHarmony.kind(of: part.name), bars: part.bars)
            let variation = brief.variation + (partRole == .chorus ? 1 : 0)
            var preset = beat ? HandDrums.turn(hands, variation) ?? rhythm(for: genre, bpm: Double(tempo), variation: variation) : nil
            var partTexture = calm && texture != .handpan ? ChordTexture.pad : texture
            var partBass = calm ? BassStyle.held : bass
            var partEnergy = energy(partRole), partFeel = feel(for: genre)
            // 66: the profile's harmonic rhythm, beat, techniques, density and feel.
            if let profile {
                chords = profile.slowed(chords)
                if beat, hands.isEmpty, let styled = FilmBeats.turn(profile, words: request, variation: variation) ?? profile.rhythm(bpm: Double(tempo), variation: variation) { preset = styled }
                partTexture = profile.texture(partTexture, calm: calm, chordsInstrument: instruments?.chords)
                partBass = profile.bass(partBass, calm: calm)
                partEnergy = profile.energy(partEnergy)
                partFeel = profile.feelLevel(partFeel)
            }
            // 58: the genre's feel, and its hand when the part strums.
            return BackingPlan.Part(name: part.name, bars: part.bars, chords: chords, rhythm: preset?.id ?? "none", bass: partBass.rawValue,
                                    texture: partTexture.rawValue, energy: partEnergy.rawValue, feel: partFeel.rawValue,
                                    strumHand: partTexture == .strum ? strumHand(for: genre)?.rawValue : nil)
        }
        return BackingPlan(title: project.name, tempo: tempo,
                           key: .init(root: ClaudeBacking.roots[keyed.keyRoot], mode: keyed.minor ? "minor" : "major"), sections: parts,
                           explanation: String(format: NSLocalizedString("Offline plan in the %@ style: calm edges, a denser chorus.", comment: "Offline composer"), NSLocalizedString(genre.title, comment: "Genre")),
                           instruments: instruments, styleProfile: MusicStyleProfile.planField(for: request))
    }
}

// MARK: - 56 · Contextual hints

/// One situational suggestion under the tracks: a short text and up to two actions.
public struct HintChip: Equatable, Sendable, Identifiable {
    public enum Action: Equatable, Sendable {
        case repeatBars(sectionID: UUID, source: Int, toBars: Int)
        case placeRhythm(sectionID: UUID, presetID: String)
        case openBacking(sectionID: UUID, page: BackingPage)
        case writeChords(sectionID: UUID, slots: [BackingEditor.ChordSlot])
        case setBacking(sectionID: UUID, backing: SectionBacking)
        case makeNextPart(BackingEditor.NextPart)
        case addOutro
        case export(midi: Bool)
        case compose
        case dismiss
    }
    public enum BackingPage: String, Sendable { case song, rhythm, bass, texture, chords }
    public struct Option: Equatable, Sendable { public var title: String; public var action: Action }

    /// Stable per trigger and part, so "Not now" and "Don't suggest this" can be remembered.
    public var id: String
    /// The trigger kind alone ("repeat-bar", "next-part"…), for "Don't suggest this".
    public var kind: String
    public var symbol: String
    public var text: String
    public var options: [Option]
}

public enum HintEngine {
    /// The most useful suggestion for the part being worked on, or nil.
    /// `dismissed` holds chip ids and kinds the musician swiped away or turned off.
    public static func next(_ project: Project, sectionID: UUID?, dismissed: Set<String> = [], exported: Bool = false) -> HintChip? {
        candidates(project, sectionID: sectionID, exported: exported).first { !dismissed.contains($0.id) && !dismissed.contains($0.kind) }
    }

    static func t(_ key: String, _ args: CVarArg...) -> String { String(format: NSLocalizedString(key, comment: "Hint"), arguments: args) }

    public static func candidates(_ project: Project, sectionID: UUID?, exported: Bool = false) -> [HintChip] {
        var chips: [HintChip] = []
        let hasMusic = project.patterns.contains { !$0.chords.isEmpty || !$0.drums.isEmpty || !($0.notes ?? []).isEmpty }
        if !hasMusic {
            chips.append(HintChip(id: "compose", kind: "compose", symbol: "sparkles", text: t("Describe your song: Claude builds the backing"),
                                  options: [.init(title: t("Compose"), action: .compose), .init(title: t("Templates"), action: .openBacking(sectionID: project.sections[0].id, page: .rhythm))]))
            return chips
        }
        guard let section = project.sections.first(where: { $0.id == sectionID }) ?? project.sections.first else { return chips }
        let id = section.id, name = section.name, bars = section.length / barTicks
        // T1 · repeat bar 1
        if bars == 1, !BackingEditor.firstBarOnlyTracks(project, sectionID: id).isEmpty {
            chips.append(HintChip(id: "repeat-bar-\(id)", kind: "repeat-bar", symbol: "repeat", text: t("Repeat bar 1"),
                                  options: [.init(title: t("4 bars"), action: .repeatBars(sectionID: id, source: 1, toBars: 4)), .init(title: t("8 bars"), action: .repeatBars(sectionID: id, source: 1, toBars: 8))]))
        } else if let lead = BackingEditor.leadingBars(project, sectionID: id) {
            if lead == 1 {
                chips.append(HintChip(id: "repeat-bar-\(id)", kind: "repeat-bar", symbol: "repeat", text: t("Repeat bar 1"),
                                      options: [.init(title: t("4 bars"), action: .repeatBars(sectionID: id, source: 1, toBars: max(4, min(bars, 4)))),
                                                .init(title: bars > 4 ? t("All %d bars", bars) : t("8 bars"), action: .repeatBars(sectionID: id, source: 1, toBars: bars > 4 ? bars : 8))]))
            } else {
                chips.append(HintChip(id: "fill-part-\(id)", kind: "fill-part", symbol: "repeat", text: t("Fill %@ with bars 1–%d", name, lead),
                                      options: [.init(title: t("Fill"), action: .repeatBars(sectionID: id, source: lead, toBars: bars))]))
            }
        }
        let chords = BackingEditor.chordSlots(project, sectionID: id)
        let drums = !Arrangement.materialize(project, track: project.tracks[1], section: section).drums.isEmpty
        // T3 · chords without a beat
        if !chords.isEmpty, !drums, project.tracks[1].locked != true {
            let usedGenre = project.sections.compactMap { $0.backing?.rhythm }.compactMap(BeatPreset.preset).first?.genre
            let preset = usedGenre.flatMap { RulesBackingComposer.rhythm(for: $0, bpm: project.bpm, kit: HandDrums.kit(of: project)) }
                ?? BeatPreset.library.filter { !$0.playsOwnKit && !FilmBeats.ids.contains($0.id) }.min { RulesBackingComposer.fit($0.bpm, project.bpm) < RulesBackingComposer.fit($1.bpm, project.bpm) }
            if let preset {
                chips.append(HintChip(id: "add-rhythm-\(id)", kind: "add-rhythm", symbol: "metronome", text: t("Add a beat: %@ fits %d BPM", NSLocalizedString(preset.title, comment: "Beat"), Int(project.bpm.rounded())),
                                      options: [.init(title: t("Use"), action: .placeRhythm(sectionID: id, presetID: preset.id)), .init(title: t("More…"), action: .openBacking(sectionID: id, page: .rhythm))]))
            }
        }
        // T4 · a beat without chords
        if chords.isEmpty, drums, project.tracks[0].locked != true {
            let slots = RulesBackingComposer.degrees(RulesBackingComposer.role(of: name), minor: project.minor).map { BackingEditor.ChordSlot(ScaleChords.degree($0, in: project), beats: 4) }
            chips.append(HintChip(id: "add-chords-\(id)", kind: "add-chords", symbol: "pianokeys", text: t("Add chords %@, 1 bar each", slots.map(\.chord.symbol).joined(separator: " ")),
                                  options: [.init(title: t("Use"), action: .writeChords(sectionID: id, slots: slots)), .init(title: t("Pick…"), action: .openBacking(sectionID: id, page: .chords))]))
        }
        // T5 · make the backing move
        if !chords.isEmpty, drums, section.backing?.bass == nil, section.backing?.texture == nil {
            let genre = section.backing?.rhythm.flatMap(BeatPreset.preset)?.genre ?? .pop
            let pick = RulesBackingComposer.defaults(for: genre)
            var backing = section.backing ?? SectionBacking(); backing.bass = pick.bass; backing.texture = pick.texture
            chips.append(HintChip(id: "move-\(id)", kind: "move", symbol: "waveform.path", text: t("Make it move: %@ + %@", NSLocalizedString(pick.bass.title, comment: "Bass style"), NSLocalizedString(pick.texture.title, comment: "Texture")),
                                  options: [.init(title: t("Use"), action: .setBacking(sectionID: id, backing: backing)), .init(title: t("Bass…"), action: .openBacking(sectionID: id, page: .bass))]))
        }
        // T6 · what comes next
        if bars >= 4, let next = BackingEditor.nextPart(project, after: id) {
            let up = next.energy == .dense ? "↑" : next.energy == .calm ? "↓" : "→"
            var options: [HintChip.Option] = [.init(title: NSLocalizedString(next.name, comment: "Section name") + " " + up, action: .makeNextPart(next))]
            if next.name == "Chorus" {
                options.append(.init(title: t("New chords"), action: .makeNextPart(next.with(.newChords))))
                options.append(.init(title: NSLocalizedString("Bridge", comment: "Section name") + " ↓", action: .makeNextPart(next.with(.bridge))))
            }
            options.append(.init(title: t("Stay"), action: .dismiss))
            chips.append(HintChip(id: "next-part-\(id)", kind: "next-part", symbol: "arrow.right.circle", text: t("%@ is ready. Next?", name), options: options))
        }
        // T7 · a chorus as busy as the verse
        if RulesBackingComposer.role(of: name) == .chorus, (section.backing?.resolvedEnergy ?? .normal) != .dense,
           let verse = project.sections.first(where: { RulesBackingComposer.role(of: $0.name) == .verse }),
           (verse.backing?.resolvedEnergy ?? .normal) == (section.backing?.resolvedEnergy ?? .normal) {
            var backing = section.backing ?? SectionBacking(); backing.energy = .dense
            chips.append(HintChip(id: "denser-\(id)", kind: "denser", symbol: "chart.bar.fill", text: t("Make %@ denser than the verse?", name),
                                  options: [.init(title: t("Denser"), action: .setBacking(sectionID: id, backing: backing))]))
        }
        // T8 · an ending
        if project.sections.count >= 3, !project.sections.contains(where: { RulesBackingComposer.role(of: $0.name) == .outro }),
           project.length + 4 * barTicks <= 64 * barTicks, project.sections.count < maximumSections {
            chips.append(HintChip(id: "outro", kind: "outro", symbol: "flag.checkered", text: t("Finish with a calm 4-bar outro"),
                                  options: [.init(title: t("Add outro"), action: .addOutro)]))
        }
        // T9 · export
        if !exported, project.sections.count >= 3, project.length >= 16 * barTicks {
            chips.append(HintChip(id: "export", kind: "export", symbol: "square.and.arrow.up", text: t("The song is shaped. Export?"),
                                  options: [.init(title: "MIDI", action: .export(midi: true)), .init(title: "WAV", action: .export(midi: false))]))
        }
        return chips
    }

    /// Appends a calm four-bar outro that rests on the key's home chord.
    public static func addOutro(_ name: String, in project: inout Project) throws {
        try SectionEditing.append(name: name, bars: 4, to: &project)
        let id = project.sections[project.sections.count - 1].id
        try BackingEditor.writeChords([.init(ScaleChords.degree(project.minor ? 5 : 3, in: project), beats: 8), .init(ScaleChords.degree(0, in: project), beats: 8)], sectionID: id, fill: false, in: &project)
        if let last = project.sections.dropLast().last?.backing?.rhythm, let preset = BeatPreset.preset(last) {
            try BackingEditor.placeRhythm(preset, at: .init(sectionID: id), in: &project)
        }
        try BackingEditor.update([id], in: &project) { $0.texture = .pad; $0.bass = .held; $0.energy = .calm }
    }
}

extension BeatPreset {
    /// 80 · The words ask for a tabla or Indian music (not after "no"): the parts play the tabla cycles.
    static func asksForTabla(_ words: String) -> Bool {
        let list = RulesBackingComposer.positiveGenreWords(words)
        return list.contains { word in
            ["tabla", "табла", "таблу", "таблы", "табле", "таблой", "bayan", "raga", "раги", "рага", "shankar", "hindustani", "bollywood", "болливуд"].contains(word)
                || ["ситар", "sitar", "индийск", "шанкар", "хиндустан"].contains { word.hasPrefix($0) }
        }
    }

    /// 82 · Written stroke by stroke for `kit-tabla`: no other kit has its pads, so a style or the loops never pick it.
    var isTabla: Bool { id.hasPrefix("tabla-") }

    /// 84 · A cycle written for one kit (the tabla's, the darbuka's): a hint, a style profile or the loops never pick it for another.
    public var playsOwnKit: Bool { HandDrums.isOwn(id) }

    /// The tabla cycle for part `index` at a song's tempo: the slow fusion groove under 92 BPM, tintal when it is fast.
    static func tabla(part index: Int, bpm: Double) -> String {
        if bpm < 92 { return index % 3 == 1 ? "tabla-keherwa" : "tabla-fusion" }
        return bpm > 112 ? (index % 2 == 0 ? "tabla-tintal" : "tabla-keherwa") : (index % 3 == 2 ? "tabla-tintal" : "tabla-keherwa")
    }
}
