import Foundation

// MARK: - 84 · The usual tempo of a style
//
// The offline composer set the tempo only for the styles with a profile (London jazz, minimalism, film music) and left every
// other song at the project's: a new project's 120 BPM for lo-fi, trap, drum and bass, a blues and an ambient song alike. A style
// named in the words now plays in its usual range, a few BPM apart from one variation to the next. A tempo the musician writes
// ("77 BPM", «темп 92») is kept as written, and so is the song's own when he asks to keep the key and the tempo.
enum StyleTempo {
    /// The usual range of a band of `StyleBand`: its id, which is a genre's own name for the band of a genre.
    static let bands: [String: ClosedRange<Int>] = [
        // The styles of the table.
        "metal-ballad": 62...82, "rock-ballad": 62...84, "ballad": 58...76, "ska-punk": 154...178, "jazz-trio": 100...148, "big-band": 118...168,
        "bossa": 116...138, "latin": 90...108, "balkan": 100...138, "flamenco": 92...126, "tango": 112...128, "reggae": 68...86, "country": 92...124,
        "celtic": 94...124, "folk": 84...116, "blues": 66...104, "gospel": 70...112, "soul": 72...106, "disco": 114...126, "indian": 72...102,
        "fingerstyle": 84...116, "desert-western": 84...110, "city-pop": 100...116, "k-pop": 100...126, "dream-pop": 84...116, "trip-hop": 72...94,
        "surf": 134...164, "amapiano": 109...115, "nu-metal": 84...110, "metal": 108...160, "hard-rock": 106...138, "grunge": 94...130,
        "alt-rock": 100...136, "punk": 158...184, "indie": 100...130, "ambient": 56...80, "chillout": 76...98, "cinematic": 64...100,
        "classical": 66...108, "edm": 124...130, "near-east": 76...112, "handpan-band": 84...108, "secret-heart": 72...98,
        // The genres.
        "trap": 132...150, "drill": 138...145, "phonk": 122...146, "boomBap": 84...96, "westCoast": 90...100, "lofi": 70...88, "rnb": 66...90,
        "pop": 96...120, "house": 120...127, "techno": 126...136, "garage": 130...135, "dnb": 170...176, "chanson": 84...116, "fado": 66...92, "marching-band": 108...122, "gypsy-jazz": 150...200, "klezmer": 100...138, "delta-blues": 66...104, "bachata": 120...132, "symphonic-metal": 108...160, "bass": 138...142, "reggaeton": 90...99,
        "afro": 98...114, "jersey": 132...141, "funk": 98...116, "rock": 104...136, "synthwave": 88...116, "electro": 112...128, "chiptune": 118...150,
        "jazz": 104...152, "world": 84...112, "acoustic": 78...108,
    ]

    /// Kinds of a style with a tempo of their own (ska and dub share the reggae band).
    private static let kinds: [(band: String, keys: [String], range: ClosedRange<Int>)] = [
        ("reggae", ["ska", "ска"], 126...156), ("reggae", ["dancehall", "дэнсхолл*", "дансхолл*"], 90...104), ("reggae", ["dub", "даб"], 64...80),
        ("country", ["bluegrass", "блюграсс*"], 110...150), ("soul", ["motown", "мотаун*", "northern soul"], 100...122), ("bossa", ["samba", "самб*"], 94...116),
        ("house", ["deep house", "дип хаус*"], 118...124), ("house", ["tech house", "тек хаус*"], 124...128), ("edm", ["trance", "транс"], 130...140),
        ("edm", ["psytrance", "psy trance", "псайтранс*", "псай транс*"], 138...146), ("edm", ["eurodance", "евродэнс*", "евроденс*"], 130...146), ("edm", ["future bass"], 140...160),
        ("edm", ["breakbeat", "брейкбит*", "big beat"], 120...136), ("punk", ["emo", "эмо"], 130...170), ("edm", ["hardstyle", "хардстайл*", "hardbass", "хардбас*", "hardcore techno"], 148...156),
        ("metal", ["doom", "дум", "sludge"], 58...78), ("metal", ["thrash", "трэш*", "треш*", "speed metal"], 160...190), ("rock", ["stoner", "стоунер*"], 84...108), ("rock", ["rockabilly", "рокабилли"], 150...186), ("techno", ["melodic techno", "мелоди* техно", "dub techno", "даб техно"], 118...126),
        ("classical", ["neoclassical", "neo classical", "неокласс*"], 66...84),
        ("synthwave", ["vaporwave", "вейпорвейв*"], 68...92),
        ("latin", ["merengue", "меренг*"], 140...162),
        ("afro", ["zouk", "зук", "kizomba", "кизомб*"], 84...98),
        ("dnb", ["jungle", "джангл*"], 162...172), ("jazz", ["bebop", "be bop", "бибоп*", "би боп"], 160...200),
    ]
    /// 84: ska, whose chords stay between the beats, not reggae's.
    static func isSka(_ text: String) -> Bool {
        let words = RulesBackingComposer.positiveGenreWords(text)
        return words.contains { ["ska", "ска"].contains($0) }
    }

    /// 84: requests without a band of the table: a waltz, a dance track or a groove stayed at the project's tempo in every variation.
    private static let others: [(keys: [String], range: ClosedRange<Int>)] = [
        (["waltz*", "вальс*"], 84...110), (["chanson*", "шансон*"], 90...115), (["bard", "бард*", "romance", "романс*"], 72...98),
        (["ukulele*", "укулеле"], 100...120), (["handpan*", "хэндпан*", "хендпан*"], 80...105), (["christmas", "рождеств*", "новогодн*", "xmas"], 92...124), (["desert", "пустын*"], 84...108),
        (["dance", "танц*"], 118...128), (["народн*"], 85...110), (["groove*", "грув*"], 96...112),
    ]

    private static let ballads = ["ballad*", "баллад*", "lullaby", "lullabies", "колыбельн*"]
    /// Words that ask for a slower or a faster song than the style usually is, and moods that stay inside its range.
    private static let slower = ["slow", "slower", "slowly", "медленн*", "нетороплив*", "downtempo", "даунтемп*", "lazy", "ленив*"]
    private static let faster = ["fast", "faster", "быстр*", "uptempo", "up tempo", "driving", "драйвов*"]
    private static let calm = ["calm", "calmer", "relaxed", "relaxing", "gentle", "спокойн*", "расслаб*", "умиротворен*"]
    private static let lively = ["energetic", "upbeat", "lively", "энергичн*", "бодр*", "зажигательн*"]

    /// A new song's tempo; `range` is nil for one the musician wrote.
    struct Choice: Equatable { var tempo: Int; var range: ClosedRange<Int>? }

    /// The tempo of a new song: the one the words spell, else one of the usual range of the style they name; nil when they name neither.
    /// `last` is the last song's tempo: this one is another.
    static func choice(_ text: String, profile: MusicStyleProfile? = nil, variation: Int, after last: Int? = nil) -> Choice? {
        if let spelled = profile?.tempo ?? MusicStyleProfile.spelledTempo(text) { return Choice(tempo: spelled) }
        guard let range = MusicStyleProfile.italianTempo(InstrumentRequest.words(text)) ?? profile?.tempoRange ?? range(text) else { return nil }
        return Choice(tempo: pick(range, seed: StyleHarmony.seed(text), variation: variation, after: last), range: range)
    }

    /// The range for the words: the style's own, a ballad's, moved by "slow" and "fast".
    static func range(_ text: String) -> ClosedRange<Int>? {
        let words = RulesBackingComposer.positiveGenreWords(text), list = InstrumentRequest.words(text.replacingOccurrences(of: "-", with: " "))
        func names(_ keys: [String]) -> Bool { words.indices.contains { index in keys.contains { StyleBand.starts(Array(words[index...]), key: $0) } } }
        // «не слишком быстро» asks for neither.
        func asks(_ keys: [String]) -> Bool {
            MusicStyleProfile.hits(list, keys).contains { index in !MusicStyleProfile.isAboutPart(list, at: index) && !(index >= 2 && InstrumentRequest.asksAfterAll.contains(list[index - 1]) && InstrumentRequest.negations.contains(list[index - 2])) }
        }
        let slow = asks(slower), fast = asks(faster)
        let style = StyleBand.exact(words)
        var usual = style.flatMap { style in kinds.first { $0.band == style.band.id && names($0.keys) }?.range ?? bands[style.band.id] }
        if names(ballads), style?.band.id.hasSuffix("ballad") != true { usual = 58...78 }
        if usual == nil { usual = others.first { names($0.keys) }?.range ?? RulesBackingComposer.genre(for: text).flatMap { bands[$0.rawValue] } }
        // "Very slow piano", «очень медленный рояль».
        let very = MusicStyleProfile.hits(list, slower).contains { $0 > 0 && ["very", "really", "super", "extremely", "очень", "совсем", "супер"].contains(list[$0 - 1]) }
        guard let usual else { return slow == fast ? nil : slow ? very ? 50...64 : 62...84 : 126...150 }
        let low = usual.lowerBound, high = usual.upperBound, middle = (low + high) / 2, third = (high - low) / 3
        // A slow rock is no rock at its slowest; what is danced to (house, techno, drum and bass) slows down less.
        if slow, !fast, low < 118 { return very ? max(46, low * 5 / 8)...max(56, low * 3 / 4) : max(50, low * 3 / 4)...max(58, low * 19 / 20) }
        if slow != fast { return slow ? max(50, low - low / 8)...(low + third) : (high - third)...min(200, high + high / 8) }
        let mild = asks(calm), quick = asks(lively)
        return mild == quick ? usual : mild ? low...middle : middle...high
    }

    /// How far each variation is from the first, in BPM.
    private static let steps: [Double] = [0, 4, -4, 7, -7, 2, -2, 5]

    /// `tempo` a few BPM away in each variation, inside the range; the first variation keeps it.
    static func moved(_ tempo: Double, in range: ClosedRange<Int>, variation: Int) -> Int {
        let reach = min(1, Double(range.upperBound - range.lowerBound) / 18)
        return min(range.upperBound, max(range.lowerBound, Int((tempo + steps[max(0, variation) % steps.count] * reach).rounded())))
    }

    /// A tempo of the range: near its middle, at a place of its own for every request, and a few BPM away in each variation.
    static func pick(_ range: ClosedRange<Int>, seed: UInt64, variation: Int, after last: Int? = nil) -> Int {
        let base = Double(range.lowerBound) + Double(range.upperBound - range.lowerBound) * [0.5, 0.4, 0.6, 0.35, 0.65][Int(seed % 5)]
        let order = steps.indices.map { moved(base, in: range, variation: max(0, variation) + $0) }
        guard let last else { return order[0] }
        return order.first { abs($0 - last) >= 3 } ?? order.max { abs($0 - last) < abs($1 - last) } ?? order[0]
    }
}
