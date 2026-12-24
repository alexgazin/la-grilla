import Foundation

// MARK: - 84 · The exact style a request names

// The tester's own sentences name a broad genre first and the style he means after it: «Акустика и фингерстайл: … удары по
// корпусу», «Альтернатива и nu/alt-metal … (Falling in Reverse, Korn, Limp Bizkit)». The style named first won, so he got an
// upright piano for the first and plain metal for the second. Now:
// - a broad word ("rock", "acoustic", "electronic", "pop") gives way to a kind of it named after it ("jazz, bossa nova",
//   «акустика, фингерстайл», "electronic ambient");
// - a band or an artist beats a broad word, and a loud band beats another loud style ("metal like Korn" is nu metal);
// - otherwise the style named first wins, as before ("Trap: warm indie pop" is trap, "folk ballad" folk).
extension StyleBand {
    /// A style at one place of the words: one of the table (with the key that named it), or a genre.
    struct Named {
        /// The words that name it, joined ("hard rock"), and how many they are.
        var words: String
        var length: Int
        /// The table's key; empty for a genre word.
        var key: String
        var band: Band
        var genre: BeatPreset.Genre?
        /// It isn't the first style the words name, or it is an artist: the genre words read first do not decide.
        var moved = false
    }

    /// Bands and artists among the table's keys.
    static let artists: Set<String> = [
        "linkin park", "линкин парк*", "korn", "корн", "limp bizkit", "лимп бизкит*", "static x", "статик икс*", "slipknot", "слипкнот*", "system of a down",
        "rage against the machine", "deftones", "дефтонс*", "papa roach", "falling in reverse", "фоллинг ин реверс", "фолинг ин реверс", "bring me the horizon", "bad omens",
        "metallica", "металлика", "rammstein", "рамштайн*", "iron maiden", "айрон мэйден*", "motorhead", "black sabbath", "slayer", "megadeth", "pantera",
        "scorpions", "скорпионс*", "скорпионз*", "ac dc", "acdc", "guns n roses", "guns and roses", "ганс н роузес", "deep purple", "дип перпл",
        "led zeppelin", "лед зеппелин*", "aerosmith", "the offspring", "nirvana", "нирван*", "pearl jam", "soundgarden", "alice in chains",
        "kasabian", "касабиан*", "evanescence", "radiohead", "arctic monkeys", "foo fighters", "ramones", "sex pistols", "green day",
        "dick dale", "дик дейл", "daft punk", "дафт панк*", "massive attack", "portishead", "carbon based lifeforms", "goran bregovic", "anoushka shankar", "ravi shankar",
        "шанкар*", "tommy emmanuel", "andy mckee", "mike dawes", "jon gomm", "hermanos gutierrez", "hermanos gutiérrez", "гутьеррес*", "гутьеррез*",
        "morricone", "моррикон*", "manu delago", "ману делаго", "мануэл* делаго", "мануэ* делаго", "hang massive", "ханг массив*",   // 84: the handpan bands
        "anoushka shankar & manu delago", "anoushka shankar and manu delago", "manu delago & anoushka shankar", "manu delago and anoushka shankar",
        "анушка шанкар и ману делаго", "ману делаго и анушка шанкар",
    ]
    /// Names that are ordinary words too: a band only while nothing softer is named ("ambient nirvana" is ambient).
    /// "Swing" and "emo" too: "house with swing" is house, "emo rap" rap.
    static let commonNames: Set<String> = ["nirvana", "нирван*", "green day", "bad omens", "slayer", "the offspring", "swing", "свинг", "свингов*", "emo", "эмо"]
    /// Keys that name a moment or a mood of a song: they never beat a style named before them ("epic space battle" is epic).
    static let moments: Set<String> = ["breakdown", "брейкдаун*", "space", "космическ*", "drone", "chamber", "камерн*"]
    /// Styles played on loud guitars: any of them gives way to a loud band or artist named after it ("hard rock like Korn").
    static let loud: Set<String> = ["rock", "hard-rock", "metal", "symphonic-metal", "nu-metal", "grunge", "alt-rock", "punk", "ska-punk", "indie"]
    /// Words that say the song borrows another one's notes, not its style ("a jazz cover of Metallica").
    static let borrowing: Set<String> = ["cover", "covers", "tribute", "remix", "кавер", "кавера", "каверы", "трибьют", "ремикс"]

    /// The broad words and the styles that are a kind of them, by band id or by key; an empty set: any style named after it.
    /// Words as the table writes them, matched against the whole name ("rock" is broad, "hard rock" is not).
    private static let broadWords: [(words: [String], kinds: Set<String>)] = [
        (["rock*", "рок*"], ["hard-rock", "metal", "symphonic-metal", "nu-metal", "grunge", "alt-rock", "punk", "ska-punk", "indie", "surf", "dream-pop", "rock-ballad", "metal-ballad", "ballad"]),
        (["metal", "heavy metal", "метал", "металл", "метала", "металом", "метале"], ["nu-metal", "symphonic-metal", "metal-ballad", "ballad"]),
        (["alternative*", "альтернатив*", "alternative music", "альтернатив* музык*"], ["nu-metal", "metal", "grunge", "indie", "punk", "ska-punk", "hard-rock", "dream-pop"]),
        (["punk*", "панк*"], ["ska-punk"]),
        (["indie", "инди"], ["alt-rock", "dream-pop"]),
        (["pop", "поп", "попс*", "популярн*"], ["k-pop", "city-pop", "dream-pop", "indie", "punk", "synthwave", "ballad", "rock-ballad"]),
        (["jazz", "джаз*"], ["jazz-trio", "big-band", "bossa", "gypsy-jazz"]),
        (["folk", "фолк*"], ["celtic", "bluegrass", "блюграсс", "fingerstyle"]),
        (["blues*", "блюз*"], ["desert-western", "delta-blues"]),
        (["latin*", "латин*"], ["bossa", "tango", "flamenco", "reggaeton", "bachata"]),
        (["acoustic*", "акуст*"], ["fingerstyle", "folk", "country", "celtic", "flamenco", "bossa", "latin", "tango", "balkan", "indian", "secret-heart", "handpan-band", "desert-western", "jazz-trio", "gypsy-jazz", "klezmer", "delta-blues", "bachata", "fado", "chanson", "big-band",
                                 "blues", "rock", "hard-rock", "alt-rock", "metal", "nu-metal", "punk", "grunge", "pop", "indie"]),   // 84: with an acoustic guitar
        (["electro*", "электрон*", "edm", "эдм"], ["trip-hop", "amapiano", "chillout", "ambient", "dream-pop", "house", "techno", "garage", "trap", "drill", "phonk", "dnb", "bass", "jersey", "synthwave", "chiptune", "lofi", "metal", "nu-metal"]),
        (["hip hop*", "хип хоп*", "hiphop*", "хипхоп*", "rap", "рэп", "рэпа"], ["trap", "drill", "phonk", "lofi", "westCoast", "trip-hop", "nu-metal"]),
        (["world*", "этно*", "ethnic*"], ["balkan", "celtic", "indian", "secret-heart", "handpan-band", "flamenco", "latin", "bossa", "tango", "reggae", "afro", "desert-western", "folk", "klezmer", "bachata", "fado"]),
        (["house", "хаус*"], ["amapiano"]),
        // A manner, not a style: "jazzy lo-fi", "funky house", "chill trap".
        (["chill", "чил", "чилл", "jazzy", "funky", "soulful", "bluesy", "folky"], []),
        // An instrument: Indian music by itself, a guest in another style ("sitar rock", «ситар и электроника»).
        (["sitar*", "ситар*"], []),
        // 84: a tabla, a tanpura and a string quartet have a music of their own, and are guests in a style named after them ("tabla, jazz", "string quartet, hip-hop"); a purpose is no style.
        (["tabla*", "табл*", "tanpura*", "tampura*", "танпур*", "тампур*", "string quartet", "квартет*", "классик*", "sleep music", "music for sleep*", "музык* для сна"] + NamedMusic.restPurposes, []),
    ]

    /// The styles that are a kind of `named`; nil when it is no broad word.
    private static func kinds(of named: Named) -> Set<String>? {
        // A loose word ("epic", "cinematic") gives way to any style ("epic metal", "cinematic ambient").
        if named.band.yields { return [] }
        let words = named.words.split(separator: " ").map(String.init)
        return broadWords.first { entry in entry.words.contains { key in key.split(separator: " ").count == words.count && starts(words, key: key) } }?.kinds
    }

    /// The table's keys split once, by their first letter: a long description is read word by word.
    private struct Key: Sendable {
        let parts: [(text: String, open: Bool)]
        let text: String
        let entry: Int
    }
    private static let keyIndex: [Character: [Key]] = {
        var index: [Character: [Key]] = [:]
        for (entry, style) in styles.enumerated() {
            for key in style.keys {
                let parts = key.split(separator: " ").map { part in (text: String(part.hasSuffix("*") ? part.dropLast() : part), open: part.hasSuffix("*")) }
                guard let letter = parts.first?.text.first else { continue }
                index[letter, default: []].append(Key(parts: parts, text: key, entry: entry))
            }
        }
        return index
    }()

    /// The style of the table named at a word: the most specific entry, by its longest key.
    static func tableStyle(at index: Int, in words: [String]) -> Named? {
        guard let letter = words[index].first, let keys = keyIndex[letter] else { return nil }
        var best: Key?
        for key in keys where index + key.parts.count <= words.count {
            // 84: the longest name first: "folk metal" is metal, "blues rock" rock.
            if let best, best.parts.count > key.parts.count || (best.parts.count == key.parts.count && best.entry <= key.entry) { continue }
            let fits = key.parts.indices.allSatisfy { offset in
                let word = words[index + offset], part = key.parts[offset]
                return part.open ? word.hasPrefix(part.text) : word == part.text
            }
            if fits { best = key }
        }
        return best.map { key in
            Named(words: words[index..<(index + key.parts.count)].joined(separator: " "), length: key.parts.count, key: key.text, band: styles[key.entry].band)
        }
    }

    /// Every style the words name, in reading order: at each word a style of the table, else a genre.
    static func named(in words: [String]) -> [Named] {
        var found: [Named] = []
        var index = 0
        while index < words.count {
            if let style = tableStyle(at: index, in: words) {
                found.append(style)
            } else if let match = RulesBackingComposer.genre(startingAt: index, in: words) {
                found.append(Named(words: words[index..<(index + match.length)].joined(separator: " "), length: match.length, key: "", band: band(for: match.genre), genre: match.genre))
            } else {
                index += 1
                continue
            }
            index += found[found.count - 1].length
        }
        return found
    }

    /// The style the words mean (`RulesBackingComposer.positiveGenreWords`: what is refused names nothing); nil when they name none.
    static func exact(_ words: [String]) -> Named? {
        guard !words.isEmpty else { return nil }
        var list = named(in: words)
        let first = list.first?.key ?? "", firstWords = list.first?.words ?? ""
        if list.contains(where: { !commonNames.contains($0.key) && !loud.contains($0.band.id) }) { list.removeAll { commonNames.contains($0.key) } }
        if words.contains(where: borrowing.contains), list.contains(where: { !artists.contains($0.key) }) { list.removeAll { artists.contains($0.key) } }
        guard var best = list.first else { return nil }
        // A broad word gives way to a kind of it named later, that one to a kind of its own ("electronic, chill, trap").
        var place = 0, acoustic = false, electronic = false
        while let kinds = kinds(of: best) {
            guard let next = list.indices.first(where: { index in
                guard index > place, !moments.contains(list[index].key) else { return false }
                // "Calm sitar for meditation" is Indian music still.
                if best.key.hasPrefix("sitar") || best.key.hasPrefix("ситар"), list[index].band.id == "ambient" { return false }
                // "Cinematic with a tanpura" is an orchestra over its drone.
                if best.band.yields, ["tanpura", "tampura", "танпур", "тампур"].contains(where: list[index].key.hasPrefix) { return false }
                // "Calm tabla for meditation", «табла, этно», "tabla, acoustic guitar", "an epic tabla" and "string quartet, a slow ballad" keep it.
                if ["tabla", "табл", "string quartet", "квартет"].contains(where: best.key.hasPrefix),
                   list[index].band.yields || ["ambient", "ballad", "acoustic"].contains(list[index].band.id) || StyleBand.kinds(of: list[index])?.contains(best.band.id) == true { return false }
                if kinds.isEmpty { return !(best.band.yields && (list[index].band.yields || !list[index].band.beat)) }
                return kinds.contains(list[index].band.id) || kinds.contains(list[index].key)
            }) else { break }
            acoustic = acoustic || best.words.hasPrefix("acoustic") || best.words.hasPrefix("акуст")
            electronic = electronic || best.band.id == "electro" || best.band.id == "edm"
            best = list[next]
            place = next
        }
        // "Rock, a slow ballad", «Скорпионс, баллада»: the ballad of a loud style keeps its band.
        if loud.contains(best.band.id) || best.band.id == "ballad", best.band.id != "indie", let ballad = list.first(where: { $0.band.id == "ballad" }),
           let style = list.first(where: { loud.contains($0.band.id) && $0.band.id != "indie" }),
           let own = styles.first(where: { $0.band.id == (["metal", "nu-metal"].contains(style.band.id) ? "metal-ballad" : "rock-ballad") }) {
            best = ballad
            best.band = own.band
        } else if !artists.contains(best.key), let artist = list.first(where: { artists.contains($0.key) }) {
            // An artist says more than a broad word; an acoustic song stays acoustic ("acoustic, like Radiohead").
            let wide = kinds(of: best).map { kinds in !(best.words.hasPrefix("acoustic") || best.words.hasPrefix("акуст")) || kinds.contains(artist.band.id) } ?? false
            if wide || (loud.contains(best.band.id) && loud.contains(artist.band.id)) { best = artist }
        }
        if acoustic { best.band = best.band.acoustic }
        if electronic { best.band = best.band.electronic }
        // A genre's band under a longer name ("lofi house") is that genre, whatever the first word says.
        let joined = !best.key.isEmpty && best.length > 1 && BeatPreset.Genre(rawValue: best.band.id) != nil
        best.moved = joined || best.key != first || best.words != firstWords || artists.contains(best.key)
        return best
    }

    /// The words name a style by itself: no manner ("chill", "jazzy") and no loose word ("epic").
    static func namesStyle(_ words: [String]) -> Bool { exact(words).map { kinds(of: $0)?.isEmpty != true } ?? false }

    /// The genre of the style the words mean when the genre word read first is not it: a kind of a broad word, or an artist; nil otherwise.
    static func exactGenre(_ words: [String]) -> BeatPreset.Genre? {
        guard let named = exact(words), named.moved else { return nil }
        // A style without a genre of its own plays the one its words name alone ("ambient": acoustic), else the studio beats (reggae).
        return named.genre ?? named.band.genre ?? BeatPreset.Genre(rawValue: named.band.id) ?? RulesBackingComposer.firstGenre(named.words.split(separator: " ").map(String.init)) ?? .pop
    }
}

extension StyleBand.Band {
    /// The band of an acoustic song: no electric guitar, electric piano or drawbar organ while it has an acoustic sound.
    var acoustic: Self {
        func only(_ sounds: [StyleBand.Sound], _ spare: [StyleBand.Sound]) -> [StyleBand.Sound] {
            let electric: Set<String> = ["electric-clean", "electric-muted", "electric-overdrive", "rhodes", "organ-drawbar"]
            let left = sounds.filter { if case .instrument(let id) = $0 { !electric.contains(id) } else { false } }
            return left.isEmpty ? spare : left
        }
        // 84: an acoustic guitar for the electric one ("acoustic blues", "acoustic rock").
        let guitars = [StyleBand.i("steel-guitar"), StyleBand.i("nylon-guitar-v2")]
        let strums = chords.prefix(2).contains { if case .instrument(let id) = $0 { id.hasPrefix("electric-") || id == "steel-guitar" } else { false } } || ["blues", "pop", "indie"].contains(id)
        if strums { return Self(id, chords: guitars + only(chords, []).filter { !guitars.contains($0) }, bass: only(bass, [StyleBand.i("upright-pizz"), StyleBand.i("bass-finger")]),
                                lead: lead.isEmpty ? [] : only(lead, []), kit: kit, kits: kits, beat: beat, genre: genre, yields: yields, signature: 2) }
        return Self(id, chords: only(chords, guitars), bass: only(bass, [StyleBand.i("upright-pizz"), StyleBand.i("bass-finger")]),
                    lead: lead.isEmpty ? [] : only(lead, []), kit: kit, kits: kits, beat: beat, genre: genre, yields: yields, signature: signature)
    }

    /// The band of an electronic song: its synths come first ("electronic ambient" opens on a pad).
    var electronic: Self {
        func first(_ sounds: [StyleBand.Sound]) -> [StyleBand.Sound] {
            func isSynth(_ sound: StyleBand.Sound) -> Bool { if case .synth = sound { true } else { false } }
            return sounds.filter(isSynth) + sounds.filter { !isSynth($0) }
        }
        return Self(id, chords: first(chords), bass: first(bass), lead: first(lead), kit: kit, kits: kits, beat: beat, genre: genre, yields: yields, signature: signature)
    }
}

extension RulesBackingComposer {
    /// Every genre's names split into words, in the order `styleGenre(_:)` reads them: the style words, then the titles, then the ids.
    private static let genreNames: [(parts: [String], genre: BeatPreset.Genre, whole: Bool)] = {
        let named = styleWords.flatMap { entry in entry.names.map { (parts: genreWords($0), genre: entry.genre, whole: false) } }
        let titles = BeatPreset.Genre.allCases.map { (parts: genreWords($0.title), genre: $0, whole: false) }
        let ids = BeatPreset.Genre.allCases.filter { $0 != .bass }.map { (parts: [$0.rawValue.lowercased()], genre: $0, whole: true) }
        return named + titles + ids
    }()

    /// 84 · The genre whose name starts at `index`, and how many words the name takes.
    static func genre(startingAt index: Int, in words: [String]) -> (genre: BeatPreset.Genre, length: Int)? {
        guard !namesOtherDrums(words, at: index) else { return nil }
        for length in 1...3 where index + length <= words.count {
            let match = genreNames.first { name in
                guard name.parts.count == length else { return false }
                return name.parts.indices.allSatisfy { offset in
                    let word = words[index + offset], part = name.parts[offset]
                    return word == part || (!name.whole && offset == length - 1 && part.count >= 3 && !wholeWordKeys.contains(part) && word.hasPrefix(part))
                }
            }
            if let match { return (match.genre, length) }
        }
        return nil
    }

    /// 84 · The genre the words name first, in reading order.
    static func firstGenre(_ words: [String]) -> BeatPreset.Genre? {
        for index in words.indices { if let match = genre(startingAt: index, in: words) { return match.genre } }
        return nil
    }
}
