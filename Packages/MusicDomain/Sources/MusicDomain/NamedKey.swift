import Foundation

// MARK: - 84 · A key named in words

/// A key the words of a request name: "in D minor", «в до миноре», "B flat major", «фа-диез минор», "the key of Am", "a waltz in G".
///
/// The letter A needs care. "A minor song", "in a minor key" and "a major drop after the break" name a mode and no note; "in a minor" and "house, a minor,
/// 124 BPM" name the note. A small "a", or one that opens a sentence, is the article when a noun follows in the same phrase.
///
/// A handpan is often named by its tuning ("D Kurd", "F# low pygmy") or with the number of its notes ("D minor 9"): that is its key too. A note alone
/// ("techno in F") says nothing about the mode: the words, the chords on that note, the handpan and the style do (`openMode`).
struct NamedKey: Hashable, Sendable {
    var root: Int, minor: Bool

    /// The first key the words name, read with the letters as they were typed.
    static func first(in text: String) -> NamedKey? { all(in: text).first }

    /// Every key the words name, in their order.
    static func all(in text: String) -> [NamedKey] {
        let source = text as NSString
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String {
            match.range(at: index).location == NSNotFound ? "" : source.substring(with: match.range(at: index))
        }
        var found: [(place: Int, key: NamedKey)] = []
        // "Handpan D minor 9", «хэндпан ре минор 9»: the number counts the notes of the instrument.
        let pan = !SongFormBrief.matches(handpan, text).isEmpty
        for match in SongFormBrief.matches(spelled, text) {
            let rest = source.substring(from: NSMaxRange(match.range))
            guard inKey(match, in: source) || !SongFormBrief.matches("^" + noChordKind, rest).isEmpty || (pan && !SongFormBrief.matches(#"^[ \t-]*(?:[89]|1\d|2\d)(?!\d)"#, rest).isEmpty) else { continue }
            let note = group(match, 1)
            if note.lowercased() == "a", isArticle(at: match.range.location, before: NSMaxRange(match.range), in: source) { continue }
            if note.lowercased() == "до", isTo(source.substring(with: match.range), after: source.substring(to: match.range.location)) { continue }
            guard let root = pitch(note, sign: group(match, 2)) else { continue }
            found.append((match.range.location, NamedKey(root: root, minor: ["minor", "минор"].contains(group(match, 3).lowercased()))))
        }
        for match in SongFormBrief.matches(tuned, text) {
            guard group(match, 1) != "a", let root = pitch(group(match, 1), sign: group(match, 2)) else { continue }
            let name = group(match, 3).lowercased()
            found.append((match.range.location, NamedKey(root: root, minor: !["aegean", "эгей", "mixolyd", "миксолид", "lydian", "лидий", "ionian", "ионий", "sabye"].contains(where: name.hasPrefix))))
        }
        let letters = Set(SongFormBrief.matches(partLetters, text).flatMap { source.substring(with: $0.range).filter { "ABCD".contains($0) } }.map(String.init))
        for match in SongFormBrief.matches(short, text) + (pan ? SongFormBrief.matches(afterPan, text) + SongFormBrief.matches(beforePan, text) : []) {
            let note = group(match, 1), sign = group(match, 2), mode = group(match, 3).trimmingCharacters(in: .whitespaces)
            guard let root = pitch(note, sign: sign) else { continue }
            if mode.isEmpty {
                // "Louder in B" after "part A … part B …" is the part; "the last chorus in D" the key of that chorus.
                if sign.isEmpty, letters.contains(note) { continue }
                if !SongFormBrief.matches(#"(?:chorus|bridge|drop|break|intro|outro|solo|coda|ending|припев|бридж|дроп|интро|аутро|соло|код[аеу]|концовк[аеу])\s*$"#, source.substring(to: match.range.location)).isEmpty { continue }
            }
            found.append((match.range.location, NamedKey(root: root, minor: ["m", "min"].contains(mode) || (mode.isEmpty && openMode(root, in: text, pan: pan)))))
        }
        for match in SongFormBrief.matches(german, text) {
            // «Песня в d-moll», "cis-moll", «C-dur»: B is B flat there and H is B.
            let name = group(match, 1).lowercased(), letter = String(name.prefix(1))
            guard let natural = letter == "b" ? 10 : pitch(letter, sign: "") else { continue }
            let sign = name.hasSuffix("is") ? 1 : name.count > 1 ? -1 : 0
            found.append((match.range.location, NamedKey(root: (natural + sign + 12) % 12, minor: ["moll", "моль"].contains(group(match, 2).lowercased()))))
        }
        // "Handpan backing, Dm, slow", «подложка Dm»: the one chord of the words, with nothing that makes it a chord, is the key.
        if found.isEmpty {
            let alone = SongFormBrief.matches(#"(?<![\p{L}\d#♯♭/–—-])(?-i:([A-H](?:[#♯b♭])?)m)(?![\p{L}\d#♯♭/–—+-]| I\b)"#, text)
            if alone.count == 1, let match = alone.first, let root = pitch(group(match, 1), sign: ""), WrittenChords.lines(text).isEmpty,
               SongFormBrief.matches(#"(?:chords?|аккорд[а-яё]*|on|over|to|after|before|на|под|после|перед)\s*:?\s*$"#, source.substring(to: match.range.location)).isEmpty { found.append((match.range.location, NamedKey(root: root, minor: true))) }
        }
        // "E dorian", "D Kurd handpan", «ми дорийский».
        for match in SongFormBrief.matches(modal, text) {
            guard let root = pitch(group(match, 1), sign: group(match, 2)), let mode = mode(named: group(match, 3)), !found.contains(where: { $0.place == match.range.location }) else { continue }
            found.append((match.range.location, NamedKey(root: root, minor: mode)))
        }
        return found.sorted { $0.place < $1.place }.map(\.key)
    }

    /// Whether a key named by its note alone is minor: a mode somewhere in the words, else the chords they write ("in A, chords: Am F C G"), a handpan (most are
    /// tuned to a minor scale), the style's usual mode, a dark or sad mood; else major.
    private static func openMode(_ root: Int, in text: String, pan: Bool) -> Bool {
        if let mode = ChordKeyFinder.mode(in: text) { return mode }
        let chords = WrittenChords.lines(text, root: root).filter { $0.minor == nil }.flatMap { $0.steps.map(\.chord) }
        if !chords.isEmpty {
            if let home = chords.lazy.filter({ (($0.root % 12) + 12) % 12 == root }).compactMap(ChordKeyFinder.isMinor).first { return home }
            // Power chords on the note leave it open ("rock in E, chords: E5 G5 A5 E5"): a riff over them is major or minor by the style alone.
            if chords.contains(where: { (($0.root % 12) + 12) % 12 == root }), chords.allSatisfy({ ChordKeyFinder.isMinor($0) == nil }) { return styleMinor(text) }
            return ChordKeyFinder.score(chords, root: root, minor: true) > ChordKeyFinder.score(chords, root: root, minor: false)
        }
        if pan { return true }
        return styleMinor(text)
    }

    /// The style's usual mode, or minor for a dark or sad mood.
    private static func styleMinor(_ text: String) -> Bool {
        if let usual = MusicStyleProfile.resolve(words: text)?.prefersMinor ?? StyleHarmony.family(for: text)?.usualMinor { return usual }
        return !SongFormBrief.matches(#"(?<!\p{L})(?:dark(?!wave)|sad|gloomy|melanchol|mournful|metal|doom|мрачн|т[её]мн|грустн|печальн|меланхол|тоскл|метал)"#, text).isEmpty
    }

    /// "House in D minor chord stabs", «лоу-фай, ля минор аккорды на родесе»: the key, and chords in it. "On a D minor chord", «ре минорные аккорды» name a chord.
    private static func inKey(_ match: NSTextCheckingResult, in text: NSString) -> Bool {
        let rest = text.substring(from: NSMaxRange(match.range)), head = text.substring(to: match.range.location)
        guard !SongFormBrief.matches(#"^[ \t-]*(?:chords?\b|аккорд)"#, rest).isEmpty else { return false }
        return !SongFormBrief.matches(#"(?<![\p{L}\d])(?:in|в)\s+$"#, head).isEmpty || !SongFormBrief.matches(#"(?:минор|мажор)е?$"#, text.substring(with: match.range)).isEmpty
    }

    private static let german = #"(?<![\p{L}\d])((?:[cdfg]|h|a|e)is|(?:d|g|c)es|[ae]s|[a-h])[ -]?(moll|dur|моль|дур)(?![\p{L}\d])"#
    private static let handpan = #"(?<![\p{L}])(?:hand[ -]?pan|hang(?![\p{L}])|pantam|х[эе]ндпан|ханг(?!а?р)|пантам)|(?:minor|major|(?:минор|мажор)[а-яё]*)[ \t-]+\d+[ \t-]*(?:notes?|tones?|нот|тон)"#
    /// "D Kurd", "C# amara 9", "F# low pygmy", «ре курд», "in D dorian".
    private static let tuned = #"(?<![\p{L}\d♯#♭])([a-h](?:[#♯b♭])?|до|ре|ми|фа|соль|ля|си)"# + sharpOrFlat
        + #"[\s-]+(?:(?:low|high|mini|celtic|лоу|низк[а-яё]*)\s+)?(kurd|курд|pygmy|пигми|celtic|кельтск|amara|амара|integral|интеграл|hijaz|хиджаз|equinox|эквинокс|aegean|эгейск|sabye|annaziska|аннациска|dorian|дорийск|phrygian|фригийск|aeolian|эолийск|mixolyd|миксолид|lydian|лидийск|ionian|ионийск)"#
    /// "Handpan in D" is `short`; "handpan Dm, 80 bpm", «ханг ре», "a Dm handpan" name the key beside the instrument. "A handpan" is the article.
    private static let afterPan = #"(?<=(?:handpan|hang|pantam|хэндпан|хендпан|ханг|пантам)[ :]{1,2})((?-i:[A-H](?:[#♯b♭])?)|до|ре|ми|фа|соль|ля|си)"# + sharpOrFlat
        + #"(?-i:(m|min))?(?=\s*(?:$|[.;!?()\n]|[,–—](?!\s*(?-i:[A-H])(?:[#♯b♭]|m|\d|maj|sus|\s*(?:$|[,–—]))))|\s+(?:\d|(?:with|at|for|and|с|со|на|для|и)(?![\p{L}\d])))"#
    private static let beforePan = #"(?<![\p{L}\d♯#♭])((?-i:[B-H](?:[#♯b♭])?|A[#♯b♭]|A(?=m)))"# + sharpOrFlat + #"(?-i:(m|min))?(?=\s+(?:handpan|hang|pantam|х[эе]ндпан|ханг|пантам))"#
    /// The parts of a song named by letters.
    private static let partLetters = #"(?<!\p{L})(?:parts?|sections?|част[ьи]|секци[яи])[\s,:–—-]+(?-i:[A-D])(?![\p{L}\d#♯♭])(?:(?:\s*,\s*|\s+(?:and|и)\s+)(?-i:[A-D])(?![\p{L}\d#♯♭]))*|(?-i:(?<![\p{L}\d])A[ABCD]{2,}(?![\p{L}\d]))"#

    /// What makes "minor" or "major" the name of a chord and no key: "D minor seven", "major sevenths", «минорные септаккорды». "In D minor 6/8" and
    /// "in minor, chords: Am F" stay keys.
    static let noChordKind = #"(?![ \t-]*(?:(?:6|7|9|11|13)(?![\d/]|[ \t-]*(?:bars?|measures?|bpm|min|sec|parts?|sections?|times|notes?|tones?|такт|бпм|мин|сек|част|раз|нот|тон))|(?:third|sixth)s?\b(?![ \t]+(?:part|section|verse|chorus))"#
        + #"|seven(?:ths?)?\b|nin(?:e|ths?)\b|triads?|терци|секст|септ|нон[аы]|трезвуч|(?:chords?\b|аккорд[а-яё]*(?![а-яё]))(?![ \t]*[:=]|[ \t]+(?-i:[A-G]))))"#
    private static let sharpOrFlat = #"(?:[\s-]*(sharp|flat|диез|бемоль))?"#
    private static let spelled = #"(?<![\p{L}\d♯#♭])([a-h](?:[#♯b♭])?|до|ре|ми|фа|соль|ля|си)"# + sharpOrFlat
        + #"[\s-]*(?:(?:natural|harmonic|melodic|натуральн[а-яё]*|гармоническ[а-яё]*|мелодическ[а-яё]*)\s+)?(minor|major|минор|мажор)(?:е|а|у|ом|ный|ная|ное|ную|ной|ном)?(?![\p{L}\d])"#
    /// "in Am", "key: F#m", "a waltz in G", «блюз в ля»: a capital letter, and the phrase ends there.
    private static let short = #"(?<![\p{L}\d])(?:in|key(?:\s+of)?|в|тональност[ьи])(?:\s*[:=]\s*|\s+)((?-i:[A-H](?:[#♯b♭])?)|до|ре|ми|фа|соль|ля|си)"# + sharpOrFlat
        + #"(?-i:(m|\s?min|\s?maj))?(?=\s*(?:$|[.,;:!?()\n–—])|\s+(?:\d|(?:with|at|for|and|by|about|please|с|со|на|для|и|про|пожалуйста)(?![\p{L}\d])(?!\s+(?-i:[A-H])(?!\p{L}))))"#

    private static let modal = #"(?<![\p{L}\d♯#♭'’])((?-i:[A-H](?:[#♯b♭])?)|до|ре|ми|фа|соль|ля|си)"# + sharpOrFlat + #"(?-i:m)?[\s-]+(?:low\s+)?(\p{L}+)"#

    /// Scales and handpan tunings by the start of their names, minor or major by their third.
    private static let modes: [(stems: [String], minor: Bool, church: Bool)] = [
        (["dorian", "дорийск"], true, true), (["phrygian", "фригийск"], true, true), (["mixolydian", "миксолид"], false, true), (["lydian", "лидийск"], false, true), (["locrian", "локрийск"], true, true),
        (["aeolian", "эолийск"], true, false), (["ionian", "ионийск"], false, false),
        (["kurd", "курд", "amara", "амара", "celtic", "кельтск", "pygmy", "пигми", "hijaz", "хиджаз", "integral", "интеграл", "equinox", "эквинокс", "annaziska"], true, false), (["sabye", "oxalis", "aegean", "эгейск"], false, false),
    ]
    private static func mode(named word: String) -> Bool? { let word = word.lowercased(); return modes.first { $0.stems.contains { word.hasPrefix($0) } }?.minor }

    /// 84 · A mode the song cannot follow note for note ("E dorian"): it has major and minor keys only, and a note says which one plays.
    static func note(_ text: String) -> String? {
        for match in SongFormBrief.matches(modal, text) {
            let source = text as NSString, word = source.substring(with: match.range(at: 3)).lowercased()
            guard let mode = modes.first(where: { $0.church && $0.stems.contains { word.hasPrefix($0) } }), let key = first(in: text) else { continue }
            return String(format: NSLocalizedString("Songs here are in major or minor: %@ plays as %@.", comment: "AI repair"), source.substring(with: match.range), MusicalNotation.keyTonic(key.root, minor: mode.minor) + " " + NSLocalizedString(mode.minor ? "minor" : "major", comment: "Key mode"))
        }
        return nil
    }

    /// 85: «от мажора до минора», «от ля мажора до минора»: «до» is "to" there and names no C. «От ля мажора до до минора» says both.
    static func isTo(_ key: String, after head: String) -> Bool {
        !SongFormBrief.matches(#"^до\s+(?:минора|мажора)$"#, key).isEmpty && !SongFormBrief.matches(#"(?<!\p{L})(?:от|из|с|со)\s+(?:(?:[\p{L}-]+\s+){0,3}(?:минора|мажора)\s+|(?:минора|мажора)\s+и\s+)$"#, head).isEmpty
    }

    private static func pitch(_ note: String, sign: String) -> Int? {
        let names = ["до": 0, "ре": 2, "ми": 4, "фа": 5, "соль": 7, "ля": 9, "си": 11, "c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11, "h": 11]
        let note = note.lowercased(), signs = ["sharp": 1, "диез": 1, "flat": -1, "бемоль": -1]
        guard let root = names[note] ?? names[String(note.prefix(1))] else { return nil }
        let written = names[note] != nil ? 0 : ["#", "♯"].contains(note.dropFirst()) ? 1 : -1
        return (root + written + (signs[sign.lowercased()] ?? 0) + 12) % 12
    }

    private static func isArticle(at start: Int, before end: Int, in text: NSString) -> Bool {
        let head = text.substring(to: start).trimmingCharacters(in: .whitespaces)
        if text.substring(with: NSRange(location: start, length: 1)) == "A", let last = head.last, !".!?\n«\"".contains(last) { return false }
        let phrase = text.substring(from: end).prefix { character in !",.;:!?()\n–—".contains(character) }.lowercased()
        let words = phrase.split(whereSeparator: { character in !(character.isLetter || character.isNumber) }).map(String.init)
            .prefix { word in !joints.contains(word) && word.first?.isNumber != true }
        return words.prefix(4).contains { word in nouns.contains(word) || nouns.contains(String(word.dropLast(word.hasSuffix("s") ? 1 : 0))) }
    }
    private static let joints: Set<String> = ["with", "at", "for", "and", "but", "or", "in", "on", "to", "over", "by", "from", "about", "using", "without", "like", "please", "is", "of"]
    private static let nouns: Set<String> = ["key", "mode", "mood", "feel", "feeling", "tone", "tonality", "scale", "way", "vibe", "sound", "character", "color", "colour", "flavor", "flavour", "song", "tune", "track", "piece", "number",
        "beat", "groove", "drop", "chorus", "verse", "bridge", "intro", "outro", "section", "part", "progression", "sequence", "interval", "pentatonic", "melody", "theme", "hook", "line", "riff", "pad", "loop", "ballad", "blues", "waltz",
        "lullaby", "anthem", "jam", "backing", "instrumental", "composition", "arrangement", "harmony", "lift", "change", "turn", "twist", "touch", "ending", "finale", "climax", "break", "build", "style", "breakdown", "buildup", "energy", "city", "miracle", "moment", "hit", "role", "detail", "difference", "transition", "variation", "crescendo", "impact", "label", "shift", "fall"]
}

// MARK: - 84 · The key of a new song by rules

extension RulesBackingComposer {
    /// The song in the key its new form is written in, when that key is free. The words name it ("handpan backing in D minor"), or write chords that spell
    /// it, or name only its mode ("a minor song"); else the style's usual mode. Without a note the song goes to the relative key, as before.
    /// `named`: the key is the musician's own, and the last songs' keys do not move it.
    static func keyed(_ project: Project, words: String, usualMinor: Bool?) -> (project: Project, named: Bool) {
        var keyed = project
        let mode = ChordKeyFinder.mode(in: words)
        if let key = NamedKey.first(in: words) ?? writtenKey(words, mode: mode) {
            keyed.keyRoot = key.root; keyed.minor = key.minor
            return (keyed, true)
        }
        if let minor = mode ?? usualMinor, minor != project.minor {
            keyed.keyRoot = (project.keyRoot + (minor ? 9 : 3)) % 12
            keyed.minor = minor
        }
        return (keyed, false)
    }

    /// The key of the chords the words write out ("chords: Dm Bb F C").
    private static func writtenKey(_ words: String, mode: Bool?) -> NamedKey? {
        let lines = WrittenChords.lines(words, root: 0, minor: mode ?? false), chords = lines.flatMap { $0.steps.map(\.chord) }
        // Degrees ("I V vi IV") name a mode and no note.
        guard chords.count > 1, lines[0].minor == nil else { return nil }
        return ChordKeyFinder.key(of: chords, mode: mode).map { NamedKey(root: $0.root, minor: $0.minor) }
    }
}
