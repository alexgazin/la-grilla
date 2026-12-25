import Foundation

// MARK: - 66 · How a style is played

/// How the musician wants a style played, read from the request's words (English and Russian) and
/// from Claude's plan when there is one: the style's family and sub-family, modifiers that change
/// the result ("acoustic", "minimal", "British"), the feel, density, tempo range, space, harmonic
/// rhythm and kit, instruments swapped for others ("cello instead of double bass", «виолончель
/// вместо контрабаса») and how a part is played (picking, arco, long tones).
///
/// Tester feedback on build 64 (a handpan player): «современный акустический джаз, минимализм,
/// перебор хэндпана, духовые, виолончель вместо контрабаса» — modern acoustic London jazz in the
/// spirit of Portico Quartet, GoGo Penguin or Mammal Hands — played as American swing or hip-hop:
/// the double bass he refused played the bass line, the cello became a lead, «духовые» was not read,
/// the drums swung and the harmony was a ii–V–I. «Я хотел английский джаз, а получился американский».
///
/// Two layers: `cues(_:)` holds only what the words say; `resolved()` adds the sub-family's and the
/// modifiers' defaults. Claude's plan fills what the words leave open (`adopt`), the words win.
/// Every engine reads the profile field by field, so a request that names none of this
/// (`isNeutral`) plays exactly as before. Only 4/4 plays: a 6/8 or 12/8 wish becomes a shuffle
/// feel, any other meter stays 4/4 with a note.
///
/// The groove, texture and form engines read the hooks at the end (`feelHook`, `densityHook`,
/// `kitHook`, `spaceHook`, `isAcoustic`, `isElectronic`, `energy`, `swing`, `tempoCenter`) for
/// their own `GrooveSpec`, `TextureSpec` and form types.
public struct MusicStyleProfile: Codable, Equatable, Sendable {
    /// Sub-families the family alone does not tell apart.
    public enum SubFamily: String, Codable, CaseIterable, Sendable {
        /// Modern British / London jazz (Portico Quartet, GoGo Penguin, Mammal Hands): straight or
        /// broken drums, never swing or boom bap; piano or handpan ostinatos; airy modal vamps; sax
        /// long tones; arco bass or cello.
        case londonJazz
        /// Minimalism (Reich, Glass, Frahm): repeated patterns, slow harmony, a hall.
        case minimalism
        /// Spiritual / modal jazz: long vamps on one chord, a pizzicato ostinato bass, hand percussion.
        case spiritualJazz
        /// Nordic / ECM jazz: sparse, brushes, arco bass, long notes, a hall.
        case nordicJazz
        /// UK broken beat (West London): syncopated kick and snare, Rhodes stabs.
        case brokenBeat
        /// Neo-soul: a lazy swing, Rhodes, extended chords.
        case neoSoul
        /// Cinematic: half-time, dense, a hall.
        case cinematic
    }

    /// Words that change the result.
    public enum Modifier: String, Codable, CaseIterable, Sendable {
        case acoustic, minimal, british, modern, lofi, electronic, live, dark, bright, cinematic
    }

    /// The groove under the parts.
    public enum Feel: String, Codable, CaseIterable, Sendable {
        case straight8, straight16, swing, shuffle, broken, halfTime, afro, latin
    }

    public enum Density: String, Codable, CaseIterable, Sendable { case sparse, medium, dense }
    public enum Space: String, Codable, CaseIterable, Sendable { case dry, room, hall, plate }
    /// How often the chords change: fast (two a bar or more), bar, slow (two bars), still (a vamp).
    public enum HarmonicRhythm: String, Codable, CaseIterable, Sendable { case fast, bar, slow, still }
    /// `noKit` ("none"): no drums at all.
    public enum Kit: String, Codable, CaseIterable, Sendable { case brushes, acoustic, handPercussion, cajon, lofi, electronic, orchestral, noKit = "none" }
    public enum Role: String, Codable, CaseIterable, Sendable { case chords, bass, lead, drums }
    public enum Technique: String, Codable, CaseIterable, Sendable { case picking, arco, pizzicato, brushes, longTones, stabs }
    /// "slow", «медленный»: the lower part of the sub-family's tempo range; "fast" the upper.
    public enum Pace: String, Codable, CaseIterable, Sendable { case slow, fast }

    /// One instrument in place of another: the substitute takes the replaced one's role.
    public struct Substitution: Codable, Equatable, Sendable {
        /// The catalog id replaced ("upright-pizz"), or "" for a role word ("instead of the bass").
        public var replaced: String
        public var role: Role
        /// The catalog id that plays the role ("cello-solo").
        public var instrument: String
        public var technique: Technique?
        public init(replaced: String, role: Role, instrument: String, technique: Technique? = nil) {
            self.replaced = replaced; self.role = role; self.instrument = instrument; self.technique = technique
        }
    }

    /// How a role is played, with the instrument the words name for it.
    public struct Voice: Codable, Equatable, Sendable {
        public var role: Role
        public var instrument: String?
        public var technique: Technique?
        public init(role: Role, instrument: String? = nil, technique: Technique? = nil) {
            self.role = role; self.instrument = instrument; self.technique = technique
        }
    }

    public var family: StyleHarmony.Family?
    public var subFamily: SubFamily?
    /// The genre the offline engines play (a sub-family's nearest).
    public var genre: BeatPreset.Genre?
    /// In `Modifier.allCases` order.
    public var modifiers: [Modifier] = []
    public var feel: Feel?
    public var density: Density?
    /// A tempo the words spell ("92 BPM").
    public var tempo: Int?
    public var tempoRange: ClosedRange<Int>?
    public var pace: Pace?
    /// A meter the words ask for that the app does not play ("3/4", «вальс»); the song stays in 4/4.
    public var askedMeter: String?
    public var space: Space?
    public var harmonicRhythm: HarmonicRhythm?
    public var kit: Kit?
    public var substitutions: [Substitution] = []
    public var voices: [Voice] = []
    public var prefersMinor: Bool?

    public init() {}

    /// The only meter the project plays.
    public var meter: String { "4/4" }

    public func has(_ modifier: Modifier) -> Bool { modifiers.contains(modifier) }

    /// True when the words name none of this: every engine then plays as before.
    public var isNeutral: Bool {
        subFamily == nil && modifiers.isEmpty && feel == nil && density == nil && tempo == nil && pace == nil && askedMeter == nil
            && space == nil && harmonicRhythm == nil && kit == nil && substitutions.isEmpty && voices.isEmpty
    }

    /// Whether generators read style profiles: with the style bands (on in the app and in tests, off
    /// under UI tests unless `--sound-defaults=59`), so older UI tests see the songs they always saw.
    public static var enabled: Bool { StyleBand.enabled }

    // MARK: Reading the words

    /// The profile of a request: what the words say with the sub-family's and modifiers' defaults.
    public static func read(_ text: String) -> MusicStyleProfile { cues(text).resolved() }

    /// The profile engines use: the words, then what Claude's plan fills in, then the defaults; nil
    /// when profiles are off or the result names nothing (`isNeutral`).
    public static func resolve(words: String, plan: StyleProfilePlan? = nil, repairs: inout [String]) -> MusicStyleProfile? {
        guard enabled else { return nil }
        var profile = cues(words)
        if let plan { profile.adopt(plan, words: words, repairs: &repairs) }
        let resolved = profile.resolved()
        return resolved.isNeutral ? nil : resolved
    }

    /// `resolve` without a plan or notes.
    public static func resolve(words: String) -> MusicStyleProfile? {
        var notes: [String] = []
        return resolve(words: words, plan: nil, repairs: &notes)
    }

    static func words(_ text: String) -> [String] { InstrumentRequest.words(text) }

    /// The word indices where one of `keys` starts (whole words; "x*" a word's start; several
    /// words a phrase), not after a negation and, unless `inside`, not inside an instrument's name.
    static func hits(_ words: [String], _ keys: [String], skip: Set<Int> = [], negated wantNegated: Bool = false) -> [Int] {
        words.indices.filter { index in
            guard !skip.contains(index), !InstrumentRequest.isPunctuation(words[index]) else { return false }
            let tail = Array(words[index...])
            guard keys.contains(where: { StyleBand.starts(tail, key: $0) }) else { return false }
            return InstrumentRequest.negated(words, at: index) == wantNegated
        }
    }

    static func says(_ words: [String], _ keys: [String], skip: Set<Int> = []) -> Bool { !hits(words, keys, skip: skip).isEmpty }

    // Word lists, English and Russian (ё reads as е).
    static let modifierWords: [(Modifier, [String])] = [
        (.acoustic, ["acoustic*", "unplugged", "акустическ*", "акустик*"]),
        (.minimal, ["minimal*", "минимал*", "sparse", "разреженн*", "аскетичн*"]),
        (.british, ["british", "english", "england", "london*", "uk", "britain", "британск*", "английск*", "англия", "лондонск*", "лондон*"]),
        (.modern, ["modern", "contemporary", "современн*", "модерн*"]),
        (.lofi, ["lo-fi", "lofi", "lo fi", "лофай", "лоу-фай", "лоуфай"]),
        (.electronic, ["electronic", "electronica", "электронн*", "электроник*"]),
        (.live, ["live", "живой", "живая", "живое", "живые", "живом", "живым", "живых", "живую"]),
        (.dark, ["dark", "darker", "noir", "gloomy", "мрачн*", "темн*", "нуар"]),
        (.bright, ["bright", "sunny", "uplifting", "светл*", "солнечн*", "радостн*"]),
        (.cinematic, ["cinematic", "filmic", "soundtrack*", "кинематограф*", "саундтрек*"]),
    ]
    static let languageWords = ["lyric", "word", "text", "language", "vocal", "текст", "слов", "язык", "вокал"]
    static let londonNames = ["portico*", "gogo", "gogo penguin", "go go penguin", "mammal hands", "ezra collective", "sons of kemet", "kokoroko",
                              "nubya*", "shabaka*", "yussef*", "портико", "гого", "мамал*"]
    static let traditionalJazz = ["swing*", "свинг*", "bebop", "be-bop", "бибоп*", "бебоп*", "big band", "биг бэнд", "биг бенд", "бигбэнд",
                                  "dixieland", "диксиленд*", "hard bop", "хард боп", "trad jazz", "new orleans", "нью орлеан*", "standards", "стандарт*"]
    static let brokenBeatWords = ["broken beat*", "broken-beat*", "брокен бит*", "брокен-бит*", "брокенбит*", "bruk", "брук", "west london",
                                  "4hero", "bugz in the attic", "kaidi tatham"]
    static let neoSoulWords = ["neo soul", "neo-soul", "neosoul", "нео соул", "нео-соул", "неосоул", "glasper", "badu", "d'angelo", "dangelo",
                               "dilla", "дилла", "глaспер"]
    static let spiritualNames = ["spiritual jazz", "духовн* джаз*", "modal jazz", "модальн* джаз*", "coltrane", "колтрейн*", "kamasi*",
                                 "камаси*", "pharoah*", "фароа*", "sun ra", "сан ра"]
    static let spiritualWords = ["spiritual", "духовн*", "modal", "модальн*", "transcendent*", "медитативн*"]
    static let nordicNames = ["ecm", "garbarek", "гарбарек*", "esbjorn*", "e.s.t", "tord gustavsen", "jan johansson", "nordic jazz",
                              "скандинавск* джаз*", "северн* джаз*", "норвежск* джаз*"]
    static let nordicWords = ["nordic", "scandinavian", "norwegian", "swedish", "скандинавск*", "нордическ*", "норвежск*", "шведск*", "северн*"]
    static let minimalismWords = ["minimalism", "minimalist", "минимализм*", "минималист*", "steve reich", "reich", "philip glass", "nils frahm",
                                  "райх*", "гласс*", "фрам"]
    static let clubWords = ["techno", "техно", "house", "хаус", "edm", "эдм", "trance", "транс"]

    static let feelWords: [(Feel, [String])] = [
        (.shuffle, ["shuffle*", "шаффл*", "шафл*"]),
        (.swing, ["swing*", "swung", "свинг*", "triplet feel"]),
        (.broken, ["broken beat*", "broken rhythm*", "broken groove*", "broken drums", "брокен*", "ломан* бит*", "ломан* ритм*", "ломан* грув*",
                   "2-step", "2step", "two step", "breakbeat*", "брейкбит*"]),
        (.halfTime, ["half-time", "half time", "halftime", "халф-тайм", "халфтайм", "халф тайм", "половинн* темп*"]),
        (.straight16, ["sixteenths", "16ths", "straight 16*", "шестнадцат*"]),
        (.straight8, ["straight", "straight 8*", "straight eighth*", "even eighths", "прям* восьм*", "ровн* восьм*", "ровн* ритм*", "прям* ритм*",
                      "ровн* грув*", "прям* грув*", "без свинга"]),
        (.afro, ["afro*", "афро*"]),
        (.latin, ["latin*", "латин*", "bossa*", "босса*", "samba", "самб*", "clave", "клаве"]),
    ]
    static let compoundMeters = ["6/8", "12/8", "шесть восьмых", "двенадцать восьмых"]
    static let otherMeters = ["3/4", "5/4", "7/4", "7/8", "5/8", "9/8"]
    static let meterWords = ["waltz*", "вальс*", "трехдольн*", "три четверти"]
    static let sparseWords = ["sparse", "airy", "воздушн*", "много воздуха", "скуп*", "разреженн*", "просторн*", "few notes", "немного нот"]
    static let denseWords = ["dense", "busy", "lush", "плотн*", "насыщенн*", "густ*", "пышн*", "wall of sound"]
    static let slowWords = ["slow", "slower", "медленн*", "нетороплив*", "downtempo", "даунтемпо", "lazy", "ленив*"]
    static let fastWords = ["fast", "faster", "quick", "быстр*", "uptempo", "up-tempo", "driving", "драйвов*"]
    static let spaceWords: [(Space, [String])] = [
        (.plate, ["plate", "плейт*"]),
        (.dry, ["dry", "сух*", "close-mic*"]),
        (.hall, ["hall", "зал*", "cathedral", "собор*", "church", "церк*", "spacious", "reverb*", "реверб*", "atmospheric", "атмосферн*"]),
        (.room, ["room", "комнат*", "intimate", "интимн*"]),
    ]
    static let harmonicWords: [(HarmonicRhythm, [String])] = [
        (.still, ["one chord", "single chord", "один аккорд", "одном аккорде", "drone", "дрон*", "vamp*", "вамп*", "static harmony",
                  "статичн* гармони*"]),
        (.slow, ["slow chords", "slow harmony", "slow changes", "long chords", "медленн* смен*", "редк* смен*", "долг* аккорд*", "длинн* аккорд*"]),
        (.fast, ["fast chords", "fast changes", "busy chords", "chord changes", "быстр* смен*", "bebop", "бибоп*", "бебоп*"]),
    ]
    static let kitWords: [(Kit, [String])] = [
        (.electronic, ["drum machine", "drum-machine", "драм машин*", "драм-машин*", "machine drums", "electronic drums", "электронн* барабан*",
                       "электронн* ударн*", "808", "909"]),
        (.acoustic, ["acoustic kit", "acoustic drum*", "live drum*", "живые барабан*", "живые ударн*", "живых барабан*", "живых ударн*"]),
        (.handPercussion, ["hand percussion", "hand drums", "ручн* перкусс*", "shaker*", "шейкер*"]),
    ]
    static let techniqueWords: [(Technique, [String])] = [
        (.picking, ["перебор*", "picking", "picked", "fingerpick*", "finger-pick*", "fingerstyle", "arpeggi*", "арпеджи*", "ostinato*", "остинато",
                    "broken chord*"]),
        (.arco, ["arco", "арко", "смычк*", "bowed", "bow"]),
        (.pizzicato, ["pizz*", "пиццикато", "щипк*", "plucked"]),
        (.brushes, ["brush*", "щетк*", "щеточ*"]),
        (.longTones, ["long tones", "long notes", "long-tone*", "held notes", "sustained", "долг* нот*", "длинн* нот*", "протяжн*", "тянущ*", "тягуч*"]),
        (.stabs, ["stab", "stabs", "staccato", "стаккато", "отрывист*", "стаб", "стабы", "стабов", "стабами"]),
    ]
    /// «духовые», "winds": wind instruments without a name; a jazz profile plays a tenor sax.
    static func isWinds(_ word: String) -> Bool {
        (word.hasPrefix("духов") && !word.hasPrefix("духовн")) || ["winds", "woodwinds", "woodwind"].contains(word)
    }
    /// 84: "a wind quintet", "wind instruments", not "wind chimes".
    static func isWinds(_ words: [String], at index: Int) -> Bool {
        isWinds(words[index]) || (words[index] == "wind" && index + 1 < words.count && ["instrument", "quintet", "quartet", "trio", "ensemble", "section"].contains { words[index + 1].hasPrefix($0) })
    }
    /// 84: "Woodwinds", «деревянные духовые» are no brass.
    static func isWoodwinds(_ words: [String], at index: Int) -> Bool { words[index].hasPrefix("woodwind") || (index > 0 && words[index - 1].hasPrefix("деревянн")) }

    /// What the words say, without defaults.
    public static func cues(_ text: String) -> MusicStyleProfile { cueStore.read(text) { (spelledCues(text), also: []) } }
    private static let cueStore = WordsStore<MusicStyleProfile>()

    private static func spelledCues(_ text: String) -> MusicStyleProfile {
        var profile = MusicStyleProfile()
        let list = words(text)
        guard !list.isEmpty else { return profile }
        let readings = InstrumentRequest.readings(list)
        var named = Set<Int>()
        for reading in readings { named.formUnion(reading.index..<(reading.index + reading.length)) }
        profile.family = StyleHarmony.family(for: text)

        // Modifiers ("acoustic guitar" is an instrument, "in English" a language).
        var modifiers: [Modifier] = []
        for (modifier, keys) in modifierWords {
            let found = hits(list, keys, skip: named).filter { index in
                guard modifier == .british else { return true }
                let before = index > 0 ? list[index - 1] : "", after = index + 1 < list.count ? list[index + 1] : ""
                return !["in", "на", "по"].contains(before) && !languageWords.contains { after.hasPrefix($0) }
            }
            if !found.isEmpty { modifiers.append(modifier) }
        }
        // A modifier that restates the family says nothing new ("lo-fi" on lo-fi).
        modifiers.removeAll { modifier in
            switch modifier {
            case .lofi: profile.family == .lofi
            case .electronic: profile.family == .electronic || profile.family == .synthwave
            case .cinematic: profile.family == .cinematic
            default: false
            }
        }

        // The sub-family.
        let jazz = profile.family == .jazz || says(list, ["jazz*", "джаз*"])
        let handpan = readings.contains { (!$0.negated || $0.own) && $0.entry.id == "hang" }
        let has = { (modifier: Modifier) in modifiers.contains(modifier) }
        if says(list, brokenBeatWords) { profile.subFamily = .brokenBeat }
        else if says(list, neoSoulWords) { profile.subFamily = .neoSoul }
        else if says(list, spiritualNames) || (jazz && says(list, spiritualWords)) { profile.subFamily = .spiritualJazz }
        else if says(list, nordicNames) || (jazz && says(list, nordicWords)) { profile.subFamily = .nordicJazz }
        else if says(list, londonNames)
                    || (jazz && !says(list, traditionalJazz) && (has(.british) || has(.minimal) || handpan || (has(.modern) && has(.acoustic)) || has(.cinematic))) {
            profile.subFamily = .londonJazz
        } else if says(list, minimalismWords), !says(list, clubWords) { profile.subFamily = .minimalism }
        else if profile.family == .cinematic { profile.subFamily = .cinematic }
        profile.modifiers = Modifier.allCases.filter(modifiers.contains)
        profile.genre = profile.subFamily?.genre ?? RulesBackingComposer.genre(for: text) ?? StyleBand.fallbackGenre(for: text)

        // Feel and meter: "no swing" is straight.
        if !hits(list, ["swing*", "свинг*"], negated: true).isEmpty { profile.feel = .straight8 }
        for (feel, keys) in feelWords where profile.feel == nil && says(list, keys, skip: named) {
            // 84: latin house and latin trap are house and trap.
            if feel == .latin, says(list, clubWords + ["trap", "трэп*"]) { continue }
            profile.feel = feel
        }
        if let index = hits(list, compoundMeters).first {
            profile.askedMeter = list[index]
            if profile.feel == nil || profile.feel == .straight8 { profile.feel = .shuffle }
        } else if let index = hits(list, otherMeters).first ?? hits(list, meterWords).first {
            profile.askedMeter = list[index]
        } else if let found = text.lowercased().range(of: #"(?<!\p{L})(?:in (?:a )?(?:three|five|seven|nine|eleven)(?: (?:time|eight|four))?|на (?:три|пять|семь)(?: восьмых| четверт(?:и|ей))?|в размере \p{L}+ \p{L}+)(?=\s*(?:$|[,.;!?\n]))"#, options: .regularExpression) {
            // 84: "rock in seven".
            profile.askedMeter = String(text.lowercased()[found])
        }

        if says(list, sparseWords) { profile.density = .sparse } else if says(list, denseWords) { profile.density = .dense }
        profile.tempo = spelledTempo(text)
        func paced(_ keys: [String]) -> Bool { says(list, keys) && !hits(list, keys).allSatisfy { isAboutPart(list, at: $0) } }
        if paced(slowWords) { profile.pace = .slow } else if paced(fastWords) { profile.pace = .fast }
        if profile.tempo == nil, let italian = italianTempo(list) { profile.tempoRange = italian }
        for (space, keys) in spaceWords where profile.space == nil && says(list, keys, skip: named) { profile.space = space }
        if !hits(list, ["reverb*", "реверб*"], negated: true).isEmpty { profile.space = .dry }
        for (rhythm, keys) in harmonicWords where profile.harmonicRhythm == nil && says(list, keys) && !(rhythm == .still && AskedForm(text).barsPerChord != nil) { profile.harmonicRhythm = rhythm }
        for (kit, keys) in kitWords where profile.kit == nil && says(list, keys) { profile.kit = kit }
        if InstrumentRequest.refusesRhythm(text) { profile.kit = .noKit }

        // Instruments swapped for others, then what plays the wind part, then techniques.
        profile.substitutions = substitutions(list, readings: readings)
        let windsAt = list.indices.filter { isWinds(list, at: $0) && !InstrumentRequest.negated(list, at: $0) }
        if !windsAt.isEmpty, profile.substitutions.allSatisfy({ $0.role != .lead }) {
            let namedWind = readings.contains { !$0.negated && ($0.entry.family == .brass || $0.entry.family == .woodwinds) }
            let jazzy = profile.subFamily.map { $0 != .cinematic } ?? false
                || [.jazz, .soul, .funk, .lofi, .bossa, .latin].contains(profile.family ?? .pop)
            profile.voices.append(Voice(role: .lead, instrument: namedWind ? nil : (jazzy ? "sax-tenor" : windsAt.allSatisfy { isWoodwinds(list, at: $0) } ? "clarinet" : "brass-section")))
        }
        let assigned = profile.instruments(in: text) ?? BackingPlan.Instruments()
        for (technique, keys) in techniqueWords {
            for index in hits(list, keys) {
                profile.attach(technique, at: index, words: list, readings: readings, winds: windsAt, assigned: assigned)
            }
        }
        if profile.technique(for: .drums) == .brushes, profile.kit == nil { profile.kit = .brushes }
        return profile
    }

    /// A tempo the text spells ("92 BPM", «темп 92»), 40–240. 84: also "at 100", «темп около 90», "100 beats per minute", and a number that ends its phrase
    /// beside a style («свинг 160», "lofi, 80"); "for 90 seconds", "at 60%" and "bars 1 to 60" are none.
    static func spelledTempo(_ text: String) -> Int? {
        guard text.contains(where: \.isNumber) else { return nil }
        let lower = text.lowercased()
        let bare = tempoPatterns.count - 1
        for (place, pattern) in tempoPatterns.enumerated() {
            guard let match = pattern.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
                  let range = Range(match.range(at: 1), in: lower), let value = Int(lower[range]), (place < bare ? 40...240 : 60...200).contains(value) else { continue }
            if place == bare {
                let before = lower[..<range.lowerBound].split { !($0.isLetter || $0.isNumber) }.last.map(String.init) ?? ""
                guard !notTempo.contains(before), ![808, 909].contains(value), StyleBand.exact(RulesBackingComposer.positiveGenreWords(text)) != nil else { continue }
            }
            return value
        }
        return nil
    }
    /// 85 · What makes a number a tempo: "bpm", «ударов», «92 удара в минуту», «104 удара/мин», "beats per minute". The track builder and the song forms read it too.
    static let perMinute = #"(?:bpms?|бпм(?:ов)?|уд\.?\s*(?:/|в)\s*мин(?:ут[а-я]*)?|удар[а-я]*\s*(?:/|в)\s*мин(?:ут[а-я]*)?|ударов|beats?\s+(?:per|a)\s+min(?:ute)?)(?!\p{L})"#
    /// 85 · «В минуту 92 удара».
    static let minuteFirst = #"(?<!\p{L})в\s+минуту\s+([+-]?\d{2,3}(?:[.,]\d+)?)\s*удар"#
    private static let tempoPatterns: [NSRegularExpression] = {
        let no = #"(?![\d:/]|[.,]\d|\s*(?:%|percent|процент|hz|гц|db|дб|ms|мс|bars?\b|measures?\b|sec|min(?!or)|hours?\b|years?\b|degree|градус|st\b|nd\b|rd\b|th\b|s\b|-?х\b|-?е\b|такт|сек|мин(?!ор)|час|лет|год|раз))"#
        return [#"(?<![\d.,])(\d{2,3})(?:[.,]\d{1,2})?\s*(?:"# + perMinute + #"|уд\.)"#, minuteFirst,
                #"(?:tempo|темп[а-я]{0,2}|bpm|бпм)\s*(?:of|is|at|about|around|roughly|approximately|около|примерно|где-то|в районе|порядка|под|на|=|:|~|-|–|—|\s)*\s*(\d{2,3})(?:[.,]\d{1,2})?"# + no,
                #"(?<![\p{L}\d])(?:at|в\s+темпе|~|≈)\s*(?:about\s+|around\s+|около\s+)?(\d{2,3})"# + no,
                #"(?<![\p{L}\d.,:/#-])(\d{2,3})(?=\s*(?:$|[,;\n!]|\.(?!\d)))"#].map { try! NSRegularExpression(pattern: $0) }
    }()
    private static let notTempo: Set<String> = ["for", "last", "first", "to", "of", "in", "the", "no", "opus", "op", "bar", "bars", "swing", "about", "from", "until", "и", "по", "до", "с", "на", "за", "такт", "такты", "первые", "последние", "номер", "из"]

    /// 84 · The Italian words for a tempo, and its usual range.
    private static let italian: [([String], ClosedRange<Int>)] = [
        (["largo", "grave", "lento", "ларго", "ленто"], 48...62), (["adagio", "адажио"], 58...72), (["andante", "анданте"], 74...96), (["moderato", "модерато"], 98...114),
        (["allegretto", "аллегретто"], 108...122), (["allegro", "аллегро"], 122...148), (["vivace", "виваче"], 148...168), (["presto", "престо"], 168...190),
    ]
    static func italianTempo(_ words: [String]) -> ClosedRange<Int>? {
        for index in words.indices { if let row = italian.first(where: { $0.0.contains(words[index]) }), !InstrumentRequest.negated(words, at: index) { return row.1 } }
        return nil
    }

    /// 84 · "House with slow strings", "techno with a slow build": the word is about that part, the style keeps its tempo.
    static func isAboutPart(_ words: [String], at index: Int) -> Bool {
        let head = words[..<index].reversed().prefix { !InstrumentRequest.isPunctuation($0) }.prefix(3)
        guard head.contains(where: { ["with", "and", "с", "со", "и", "over", "под"].contains($0) }) else { return false }
        return words[(index + 1)...].prefix { !InstrumentRequest.isPunctuation($0) }.prefix(2).enumerated().contains { offset, word in
            InstrumentRequest.names(words, at: index + 1 + offset) || BackgroundWish.pads.contains(word)
                || ["build", "attack", "fade", "intro", "outro", "melod", "arpeg", "chord", "rise", "solo", "нараст", "атак", "вступл", "интро", "мелод", "арпед", "аккорд", "соло"].contains { word.hasPrefix($0) }
        } && StyleBand.exact(RulesBackingComposer.positiveGenreWords(words.joined(separator: " "))) != nil
    }

    // MARK: Substitutions

    /// Words that put the instrument before them in place of the one after ("X instead of Y").
    static let insteadMarkers: [[String]] = [["instead", "of"], ["rather", "than"], ["in", "place", "of"], ["in", "lieu", "of"],
                                             ["вместо"], ["заместо"], ["взамен"]]
    /// Words that put the instrument after "with" in place of the one named first ("replace Y with X").
    static let replaceStems = ["replac", "swap", "substitut", "switch", "exchang", "замени", "заменя", "поменя", "смени"]
    static let withWords: Set<String> = ["with", "by", "for", "to", "на"]
    static let fillers: Set<String> = ["usual", "typical", "standard", "обычное", "обычный", "обычную", "the", "a", "an", "my", "our", "this", "that", "мой", "мою", "моего", "мои", "свой", "свою", "этот", "эту"]
    /// The double basses, and the cellos, count as one instrument when one is replaced or refused.
    static let groups: [Set<String>] = [["upright-pizz", "upright-arco", "contrabass"], ["cellos", "cello-solo", "cello"]]

    /// Whether two catalog ids are the same instrument for a swap ("cello" and "cello-solo").
    static func same(_ a: String, _ b: String) -> Bool {
        a == b || groups.contains { $0.contains(a) && $0.contains(b) }
    }

    /// What a replaced word names: an instrument (with its role) or a role word ("bass", «клавиши»).
    struct Target { var index: Int; var length: Int; var entry: InstrumentEntry?; var role: Role }

    static func roleWord(_ word: String) -> Role? {
        if word == "bass" || word == "bassline" || word == "basses" || (word.hasPrefix("бас") && !word.hasPrefix("басн")) { return .bass }
        if InstrumentRequest.isBeatWord(word) { return .drums }
        if ["keys", "chords"].contains(word) || word.hasPrefix("клавиш") || word.hasPrefix("аккорд") { return .chords }
        if ["melody", "lead"].contains(word) || word.hasPrefix("мелоди") || word == "лид" { return .lead }
        return nil
    }

    /// The role an instrument plays on its own: a kit the drums, a double bass or bass the bass, a
    /// chord instrument the chords, anything else the lead.
    static func role(of entry: InstrumentEntry) -> Role {
        if entry.isKit { return .drums }
        if entry.family == .bass || groups[0].contains(entry.id) || entry.roles == [.bass] { return .bass }
        // `roles` is a set: membership, never `.first`, whose order changes from run to run.
        if entry.roles.contains(.harmony) { return .chords }
        return .lead
    }

    /// The instrument or role word starting within a few words after `start` (articles skipped).
    static func target(after start: Int, in words: [String], readings: [InstrumentRequest.Reading]) -> Target? {
        var index = start
        while index < words.count, index - start < 3 {
            let word = words[index]
            if InstrumentRequest.isPunctuation(word) { return nil }
            if let reading = readings.first(where: { $0.index == index }) {
                return Target(index: index, length: reading.length, entry: reading.entry, role: role(of: reading.entry))
            }
            if let role = roleWord(word) { return Target(index: index, length: 1, entry: nil, role: role) }
            if !fillers.contains(word) { return nil }
            index += 1
        }
        return nil
    }

    /// The instrument ending just before `marker` (a comma, «а», "but" may stand between).
    static func substitute(before marker: Int, in words: [String], readings: [InstrumentRequest.Reading]) -> InstrumentRequest.Reading? {
        var back = marker - 1
        while back >= 0, marker - back <= 3 {
            let word = words[back]
            if let reading = readings.first(where: { $0.index + $0.length - 1 == back }) { return reading }
            guard [",", "а", "but", "но"].contains(word) || fillers.contains(word) else { return nil }
            back -= 1
        }
        return nil
    }

    /// "cello instead of double bass", «виолончель вместо контрабаса», «вместо контрабаса
    /// виолончель», "replace the double bass with a cello", «замени контрабас на виолончель»,
    /// "cello, not double bass", «виолончель, а не контрабас». The substitute plays the replaced
    /// one's role (a cello on the bass plays the bass line, bowed); "X, not Y" only when X can play it.
    static func substitutions(_ words: [String], readings: [InstrumentRequest.Reading]) -> [Substitution] {
        var found: [Substitution] = []
        func add(_ substitute: InstrumentEntry, for target: Target, literal: Bool) {
            var role = target.role
            let fits: Bool
            switch role {
            case .drums: fits = substitute.isKit
            case .bass: fits = substitute.roles.contains(.bass) || substitute.family == .bass
            case .chords: fits = substitute.roles.contains(.harmony)
            case .lead: fits = !substitute.isKit
            }
            if !fits {
                guard literal, !substitute.isKit, target.role != .drums else { return }
                role = Self.role(of: substitute)
            }
            guard !found.contains(where: { $0.role == role }) else { return }
            if let replaced = target.entry, same(replaced.id, substitute.id) { return }
            var instrument = substitute.id
            // A cello on the bass line is one cello, not the section.
            if role == .bass, groups[1].contains(instrument), StyleBand.available("cello-solo", role: .bass) { instrument = "cello-solo" }
            let bowed = role == .bass && substitute.family == .strings && !substitute.id.contains("pizz")
            found.append(Substitution(replaced: target.entry?.id ?? "", role: role, instrument: instrument, technique: bowed ? .arco : nil))
        }
        var index = 0
        while index < words.count {
            let word = words[index]
            if let marker = insteadMarkers.first(where: { marker in
                index + marker.count <= words.count && marker.indices.allSatisfy { words[index + $0] == marker[$0] }
            }) {
                if let target = target(after: index + marker.count, in: words, readings: readings) {
                    if let before = substitute(before: index, in: words, readings: readings) {
                        add(before.entry, for: target, literal: true)
                    } else if let after = Self.target(after: target.index + target.length, in: words, readings: readings), let entry = after.entry {
                        add(entry, for: target, literal: true)
                    }
                }
                index += marker.count
                continue
            }
            // 84: «пианино замени на арфу», "the piano replaced by a harp": the one that goes stands before the verb.
            let last = index + 1 < words.count && withWords.contains(words[index + 1]) ? readings.first { $0.index + $0.length == index } : nil
            if replaceStems.contains(where: word.hasPrefix),
               let target = last.map({ Target(index: $0.index, length: $0.length + 1, entry: $0.entry, role: role(of: $0.entry)) }) ?? target(after: index + 1, in: words, readings: readings) {
                var next = target.index + target.length
                while next < words.count, next - (target.index + target.length) < 2, !withWords.contains(words[next]) { next += 1 }
                if next < words.count, withWords.contains(words[next]), let with = Self.target(after: next + 1, in: words, readings: readings),
                   let entry = with.entry {
                    add(entry, for: target, literal: true)
                }
            }
            if ["not", "не"].contains(word), index > 0, [",", "а", "but", "но"].contains(words[index - 1]),
               let target = target(after: index + 1, in: words, readings: readings),
               let before = substitute(before: index, in: words, readings: readings) {
                add(before.entry, for: target, literal: false)
            }
            index += 1
        }
        return found
    }

    /// Whether a substitution replaces this catalog id.
    public func replaces(_ id: String) -> Bool {
        substitutions.contains { !$0.replaced.isEmpty && Self.same($0.replaced, id) }
    }

    public func substitution(for role: Role) -> Substitution? { substitutions.first { $0.role == role } }

    /// How a role is played: its substitution's technique, else its voice's.
    public func technique(for role: Role) -> Technique? {
        substitution(for: role)?.technique ?? voices.first { $0.role == role }?.technique
    }

    /// A technique word goes to the instrument within three words of it (before or after, no
    /// punctuation between): «перебор хэндпана», "bowed cello", "handpan picking"; with none, to its
    /// usual role (picking and stabs the chords, arco and pizzicato the bass, long tones the lead,
    /// brushes the drums).
    mutating func attach(_ technique: Technique, at index: Int, words: [String], readings: [InstrumentRequest.Reading], winds: [Int],
                         assigned: BackingPlan.Instruments) {
        func between(_ a: Int, _ b: Int) -> Bool {
            let range = min(a, b) < max(a, b) ? (min(a, b) + 1)..<max(a, b) : 0..<0
            return range.contains { InstrumentRequest.isPunctuation(words[$0]) }
        }
        let near = readings.filter { reading in
            !reading.negated && reading.index != index && !(reading.index..<(reading.index + reading.length)).contains(index)
                && abs(reading.index - index) <= 3 && !between(reading.index, index)
                && !(reading.entry.id == "strings-pizz" && technique == .pizzicato) && !(reading.entry.id == "kit-brushes" && technique == .brushes)
        }.min { abs($0.index - index) < abs($1.index - index) }
        let windNear = winds.contains { abs($0 - index) <= 3 && !between($0, index) }
        // A technique word that is itself an instrument ("pizzicato strings", "brushes") with no other
        // instrument near is that instrument.
        if near == nil, !windNear, readings.contains(where: { ($0.index..<($0.index + $0.length)).contains(index) }) { return }
        var role: Role
        if let near {
            if let swap = substitutions.firstIndex(where: { Self.same($0.instrument, near.entry.id) }) {
                substitutions[swap].technique = technique
                return
            }
            let slots: [(Role, String?)] = [(.chords, assigned.chords), (.bass, assigned.bass), (.lead, assigned.melody), (.drums, assigned.drums)]
            role = slots.first { $0.1.map { Self.same($0, near.entry.id) } ?? false }?.0 ?? Self.role(of: near.entry)
        } else if windNear {
            role = .lead
        } else {
            switch technique {
            case .picking, .stabs: role = .chords
            case .arco, .pizzicato: role = .bass
            case .longTones: role = .lead
            case .brushes: role = .drums
            }
        }
        if let swap = substitutions.firstIndex(where: { $0.role == role }) {
            if substitutions[swap].technique == nil || technique != .arco { substitutions[swap].technique = technique }
            return
        }
        let slot: String? = switch role { case .chords: assigned.chords; case .bass: assigned.bass; case .lead: assigned.melody; case .drums: assigned.drums }
        if let voice = voices.firstIndex(where: { $0.role == role }) {
            if voices[voice].technique == nil { voices[voice].technique = technique }
            if voices[voice].instrument == nil, near != nil { voices[voice].instrument = slot }
        } else {
            voices.append(Voice(role: role, instrument: near != nil ? slot : nil, technique: technique))
        }
    }

    // MARK: Instruments

    /// The instruments a request names, one per track of a new song, with its substitutions: a
    /// substitute on the replaced one's role (pinned, before anything else), the replaced one left
    /// out, an unnamed wind part on the lead; then the rest as `InstrumentRequest.roles` places them.
    /// Nil when it names none.
    public func instruments(in text: String) -> BackingPlan.Instruments? {
        var wanted = BackingPlan.Instruments()
        for swap in substitutions where wanted[keyPath: swap.role.slot] == nil { wanted[keyPath: swap.role.slot] = swap.instrument }
        for voice in voices { if let id = voice.instrument, wanted[keyPath: voice.role.slot] == nil { wanted[keyPath: voice.role.slot] = id } }
        // "pizzicato cello": the word is how the cello plays, not the pizzicato strings.
        let plucked = substitutions.contains { $0.technique == .pizzicato }
            || voices.contains { $0.technique == .pizzicato && $0.instrument != nil && $0.instrument != "strings-pizz" }
        for entry in InstrumentRequest.instruments(in: text) {
            if replaces(entry.id) || substitutions.contains(where: { Self.same($0.instrument, entry.id) }) { continue }
            if voices.contains(where: { $0.instrument.map { Self.same($0, entry.id) } ?? false }) { continue }
            if plucked && entry.id == "strings-pizz" { continue }
            if entry.isKit {
                if wanted.drums == nil { wanted.drums = entry.id }
            } else if InstrumentRequest.isBass(entry) {
                if wanted.bass == nil { wanted.bass = entry.id }
            } else if entry.roles.contains(.harmony), wanted.chords == nil, !MissingSounds.sings(entry, among: InstrumentRequest.instruments(in: text)) {
                wanted.chords = entry.id
            } else if wanted.melody == nil {
                wanted.melody = entry.id
            }
        }
        let none = wanted.chords == nil && wanted.bass == nil && wanted.melody == nil && wanted.drums == nil
        return none ? nil : wanted
    }

    // MARK: Defaults

    struct Defaults {
        var feel: Feel?, density: Density, range: ClosedRange<Int>, space: Space, harmonic: HarmonicRhythm, kit: Kit, minor: Bool?
        var voices: [(Role, Technique)]
    }

    /// A sub-family's defaults ("minimal" thins London jazz and moves it into a hall).
    static func defaults(_ sub: SubFamily, minimal: Bool) -> Defaults {
        switch sub {
        case .londonJazz:
            Defaults(feel: .straight8, density: minimal ? .sparse : .medium, range: 84...118, space: minimal ? .hall : .room, harmonic: .slow,
                     kit: minimal ? .brushes : .acoustic, minor: true, voices: [(.chords, .picking), (.bass, .pizzicato), (.lead, .longTones)])
        case .minimalism:
            Defaults(feel: .straight8, density: .sparse, range: 70...112, space: .hall, harmonic: .slow, kit: .handPercussion, minor: nil,
                     voices: [(.chords, .picking), (.bass, .longTones), (.lead, .longTones)])
        case .spiritualJazz:
            Defaults(feel: nil, density: .medium, range: 70...110, space: .hall, harmonic: .still, kit: .handPercussion, minor: true,
                     voices: [(.bass, .pizzicato), (.lead, .longTones)])
        case .nordicJazz:
            Defaults(feel: .straight8, density: .sparse, range: 60...92, space: .hall, harmonic: .slow, kit: .brushes, minor: true,
                     voices: [(.bass, .arco), (.lead, .longTones)])
        case .brokenBeat:
            Defaults(feel: .broken, density: .medium, range: 112...128, space: .room, harmonic: .bar, kit: .acoustic, minor: true,
                     voices: [(.chords, .stabs)])
        case .neoSoul:
            Defaults(feel: .swing, density: .medium, range: 72...94, space: .plate, harmonic: .bar, kit: .lofi, minor: nil, voices: [])
        case .cinematic:
            Defaults(feel: .halfTime, density: .dense, range: 60...100, space: .hall, harmonic: .slow, kit: .orchestral, minor: true, voices: [])
        }
    }

    static let machineGenres: Set<BeatPreset.Genre> = [.trap, .drill, .phonk, .house, .techno, .garage, .dnb, .bass, .reggaeton, .jersey, .electro,
                                                       .synthwave, .chiptune]

    /// The profile with the sub-family's and the modifiers' defaults filled in where the words and
    /// Claude left a field open.
    public func resolved() -> MusicStyleProfile {
        var profile = self
        if let sub = subFamily {
            let base = Self.defaults(sub, minimal: has(.minimal))
            profile.feel = profile.feel ?? base.feel
            profile.density = profile.density ?? base.density
            profile.tempoRange = profile.tempoRange ?? base.range
            profile.space = profile.space ?? base.space
            profile.harmonicRhythm = profile.harmonicRhythm ?? base.harmonic
            profile.kit = profile.kit ?? base.kit
            profile.prefersMinor = profile.prefersMinor ?? base.minor
            for (role, technique) in base.voices {
                if let swap = profile.substitutions.firstIndex(where: { $0.role == role }) {
                    if profile.substitutions[swap].technique == nil { profile.substitutions[swap].technique = technique }
                } else if let voice = profile.voices.firstIndex(where: { $0.role == role }) {
                    if profile.voices[voice].technique == nil { profile.voices[voice].technique = technique }
                } else {
                    profile.voices.append(Voice(role: role, technique: technique))
                }
            }
        }
        if has(.british), profile.feel == nil, [.jazz, .hipHop, .lofi, .soul, .modal].contains(profile.family ?? .pop) { profile.feel = .straight8 }
        if has(.minimal) {
            profile.density = profile.density ?? .sparse
            profile.harmonicRhythm = profile.harmonicRhythm ?? .slow
        }
        if has(.lofi) {
            profile.kit = profile.kit ?? .lofi
            profile.space = profile.space ?? .dry
        }
        if has(.electronic) { profile.kit = profile.kit ?? .electronic }
        if isAcoustic {
            if profile.kit == .electronic { profile.kit = .acoustic }
            if profile.kit == nil, profile.genre.map(Self.machineGenres.contains) ?? true { profile.kit = .acoustic }
        }
        if has(.cinematic) {
            profile.space = profile.space ?? .hall
            profile.density = profile.density ?? .dense
            profile.harmonicRhythm = profile.harmonicRhythm ?? .slow
        }
        if has(.dark) { profile.prefersMinor = true }
        if has(.bright), !has(.dark) { profile.prefersMinor = false }
        if let range = profile.tempoRange, let pace = profile.pace, self.tempoRange == nil {
            let middle = (range.lowerBound + range.upperBound) / 2
            profile.tempoRange = pace == .slow ? range.lowerBound...middle : middle...min(240, range.upperBound + range.upperBound / 8)
        }
        return profile
    }

    // MARK: What the engines read

    /// Recorded instruments and kits only: "acoustic" or "live", and not "electronic".
    public var isAcoustic: Bool { (has(.acoustic) || has(.live)) && !has(.electronic) }
    /// "electronic", a drum machine.
    public var isElectronic: Bool { has(.electronic) || kit == .electronic }

    /// The harmony family the profile plays (London, minimalist, spiritual and Nordic jazz: modal vamps).
    public var harmonyFamily: StyleHarmony.Family? { subFamily?.harmony }

    /// The track builder's groove for the sub-family (London jazz: jazz; neo-soul: hip-hop).
    public var sketchStyle: SketchStyle? { subFamily?.sketchStyle }

    /// The texture a part plays: picking an arpeggiated ostinato (the handpan texture on a handpan),
    /// stabs short offbeat chords, long tones and arco a pad; otherwise `fallback`.
    public func texture(_ fallback: ChordTexture, calm: Bool, chordsInstrument: String?) -> ChordTexture {
        switch technique(for: .chords) {
        case .picking?:
            if chordsInstrument == "hang" { return .handpan }
            // Bowed strings, brass and winds hold their chords; they pick nothing.
            if let entry = InstrumentCatalog.entry(chordsInstrument), [.strings, .brass, .woodwinds].contains(entry.family), !entry.id.contains("pizz") {
                return fallback
            }
            return .arpeggio
        case .stabs?: return calm ? .pad : .offbeat
        case .longTones?, .arco?: return .pad
        case .pizzicato?: return .pulse
        default: return fallback
        }
    }

    /// The bass a part plays: arco and long tones long notes (held in a calm part, root and fifth
    /// otherwise), pizzicato a plucked ostinato (walking under a swing), picking an ostinato.
    public func bass(_ fallback: BassStyle, calm: Bool) -> BassStyle {
        switch technique(for: .bass) {
        case .arco?, .longTones?: return calm ? .held : .rootFifth
        case .pizzicato?: return calm ? .held : (feel == .swing ? .walking : .ostinato)
        case .picking?: return .ostinato
        case .stabs?: return .syncopated
        default: return fallback
        }
    }

    /// How freely the parts are played: a straight acoustic profile naturally, a swing or lo-fi one
    /// loosely, an electronic one lightly; otherwise `fallback`.
    public func feelLevel(_ fallback: FeelLevel) -> FeelLevel {
        if isElectronic { return .light }
        switch feel {
        case .swing?, .shuffle?: return .loose
        case .straight8?, .straight16?, .broken?, .halfTime?, .afro?, .latin?: return has(.lofi) ? .loose : (fallback == .none ? .light : .natural)
        case nil: return fallback
        }
    }

    /// A part's energy: a sparse profile plays one step calmer.
    public func energy(_ energy: SectionEnergy) -> SectionEnergy {
        guard density == .sparse else { return energy }
        switch energy { case .dense: return .normal; case .normal: return .calm; case .calm: return .calm }
    }

    /// The groove a ready beat plays.
    public static func feel(of preset: BeatPreset) -> Feel {
        let id = preset.id
        if id.contains("bossa") || id.contains("samba") || id.contains("latin") || preset.genre == .reggaeton { return .latin }
        if preset.genre == .afro || id.contains("afro") { return .afro }
        if id.contains("twelve-eight") || id.contains("shuffle") { return .shuffle }
        if [.garage, .dnb, .jersey].contains(preset.genre) || id.contains("broken") || id.contains("2step") { return .broken }
        if [.trap, .drill, .phonk].contains(preset.genre) || id.contains("half") || id.contains("downtempo") { return .halfTime }
        if preset.swing > 0.52 { return .swing }
        return .straight8
    }

    /// The ready beats a sub-family plays, in order of preference.
    public var curatedBeats: [String] {
        switch subFamily {
        case .londonJazz?:
            feel == .broken ? ["acoustic-downtempo", "garage-2step"]
                : ["acoustic-handpan-pulse", "acoustic-cajon-pop", "acoustic-frame-dumtak", "jazz-bossa", "world-desert"]
        case .minimalism?: ["acoustic-shaker-only", "acoustic-handpan-pulse", "acoustic-frame-dumtak"]
        case .spiritualJazz?: ["world-desert", "acoustic-frame-dumtak", "jazz-bossa", "afro-bounce"]
        case .nordicJazz?: ["acoustic-ballad-brushes", "acoustic-shaker-only", "acoustic-handpan-pulse"]
        case .brokenBeat?: ["garage-2step", "acoustic-downtempo", "dnb-liquid"]
        case .neoSoul?: ["rnb-neo", "boombap-dusty", "lofi-study", "boombap-jazzy"]
        // 84: film music has its own drums, unless a club style is named with it ("epic trap").
        case .cinematic?: genre.map(Self.machineGenres.contains) == true ? [] : FilmBeats.order
        case nil: []
        }
    }

    /// Whether a ready beat suits the profile: a sub-family's own beat, or one of its feel (and, for a
    /// sub-family, of its genres); never a club or trap beat under an acoustic profile.
    public func fits(_ preset: BeatPreset) -> Bool {
        if curatedBeats.contains(preset.id) { return true }
        if isAcoustic && Self.machineGenres.contains(preset.genre) { return false }
        guard let feel else { return true }
        let groove = Self.feel(of: preset)
        let same = groove == feel || (feel == .straight16 && groove == .straight8) || (feel == .shuffle && groove == .swing)
            || (feel == .swing && groove == .shuffle)
        if !curatedBeats.isEmpty { return same && [.jazz, .acoustic, .world].contains(preset.genre) }
        return same
    }

    /// Whether the profile chooses the beat (a sub-family, a feel, or "acoustic").
    public var shapesBeat: Bool { !curatedBeats.isEmpty || feel != nil || isAcoustic }

    /// The ready beat closest to the tempo that suits the profile (`variation` walks the others);
    /// nil when the profile leaves the beat to the genre.
    /// 67: `like` is a beat being replaced: with no beat of the profile's genre, the feel picks only
    /// among the beats of `like`'s genre (a chillout beat never turns into punk because the plan
    /// said "straight 16ths"); none there takes a quiet beat with the feel; none at all keeps `like` (nil).
    public func rhythm(bpm: Double, variation: Int = 0, like: BeatPreset? = nil) -> BeatPreset? {
        guard shapesBeat else { return nil }
        var pool = curatedBeats.compactMap(BeatPreset.preset)
        if pool.isEmpty {
            let all = BeatPreset.library.filter { !$0.playsOwnKit && !FilmBeats.ids.contains($0.id) && fits($0) }
            let own = all.filter { $0.genre == genre }
            pool = !own.isEmpty ? own : feel == nil ? [] : like.map { like in all.filter { $0.genre == like.genre } } ?? all
            // 67: none of `like`'s genre has the feel: any beat that has it, but never a loud one
            // (rock, funk, chiptune) for a quieter beat, so a chillout chorus never plays drum'n'bass
            // against a half-time feel and never turns into punk.
            if pool.isEmpty, let like, feel != nil {
                let loud: Set<BeatPreset.Genre> = [.rock, .funk, .chiptune]
                pool = loud.contains(like.genre) ? all : all.filter { !loud.contains($0.genre) && !Self.machineGenres.contains($0.genre) || $0.genre == like.genre }
            }
        }
        guard !pool.isEmpty else { return nil }
        let order = Dictionary(uniqueKeysWithValues: pool.enumerated().map { ($0.element.id, $0.offset) })
        let sorted = pool.sorted { a, b in
            let fa = RulesBackingComposer.fit(a.bpm, bpm), fb = RulesBackingComposer.fit(b.bpm, bpm)
            return fa != fb ? fa < fb : (order[a.id] ?? 0) < (order[b.id] ?? 0)
        }
        return sorted[((variation % sorted.count) + sorted.count) % sorted.count]
    }

    /// The tempo a new song takes: the spelled one, else the middle of the range when `bpm` is
    /// outside it; nil keeps `bpm`.
    public func tempo(for bpm: Double) -> Int? {
        if let tempo { return tempo }
        guard let range = tempoRange, !range.contains(Int(bpm.rounded())) else { return nil }
        return (range.lowerBound + range.upperBound) / 2
    }

    /// Claude's tempo checked against the profile: the spelled tempo wins; one outside a
    /// sub-family's range moves to its nearest end (noted).
    public func tempo(claude asked: Int, repairs: inout [String]) -> Int {
        if let tempo { return tempo }
        guard subFamily != nil, let range = tempoRange, !range.contains(asked) else { return asked }
        let moved = min(range.upperBound, max(range.lowerBound, asked))
        // The WholeSong table takes only %@ placeholders (Build60ContractTests).
        repairs.append(WholeSongStrings.t("The tempo was moved to %@ BPM to fit the style.", String(moved)))
        return moved
    }

    /// The catalog kit the profile asks for (nil: a drum machine, none, or the style's own).
    public var kitID: String? {
        let id: String? = switch kit {
        case .brushes?: "kit-brushes"
        case .acoustic?: "kit-studio"
        case .handPercussion?: "kit-hand-percussion"
        case .cajon?: "kit-cajon"
        case .lofi?: "kit-lofi"
        case .orchestral?: "kit-orchestral"
        case .electronic?, .noKit?, nil: nil
        }
        return id.flatMap { StyleBand.available($0, role: .drums) ? $0 : nil }
    }

    /// Bars a chord of the builder's one-chord-a-bar cycle lasts (slow 2, still 4).
    public var barsPerChord: Int { (minimumBeats ?? 4) / 4 }

    /// A one-chord-a-bar cycle for a harmony family in a key ("Cm9 Cm9 F F"), picked by `pick`.
    public static func sketchChords(family: StyleHarmony.Family, root: Int, minor: Bool, pick: UInt64) -> String {
        StyleHarmony.sketchBars(family: family, minor: minor, pick: Int(pick % 997))
            .map { Chord(root: ((root + $0.0) % 12 + 12) % 12, quality: $0.1).symbol }.joined(separator: " ")
    }

    /// The fewest beats a chord lasts for the harmonic rhythm (nil: as written).
    var minimumBeats: Int? {
        switch harmonicRhythm { case .bar?: 4; case .slow?: 8; case .still?: 16; case .fast?, nil: nil }
    }

    /// The chords of a part at the profile's harmonic rhythm: a loop that repeats is played once,
    /// stretched; otherwise neighbouring chords merge (the first sounds on). The part's length stays.
    public func slowed(_ chords: [BackingPlan.ChordStep]) -> [BackingPlan.ChordStep] {
        guard let minimum = minimumBeats, let shortest = chords.map(\.beats).min(), shortest > 0, shortest < minimum else { return chords }
        var factor = 1
        while factor < 4, shortest * factor < minimum { factor *= 2 }
        // The shortest loop the chords repeat.
        let symbols = chords.map { "\($0.symbol):\($0.beats)" }
        let period = (1...chords.count).first { length in
            chords.count % length == 0 && symbols.indices.allSatisfy { symbols[$0] == symbols[$0 % length] }
        } ?? chords.count
        let repeats = chords.count / period
        if repeats >= factor, repeats % factor == 0 {
            let loop = chords.prefix(period).map { BackingPlan.ChordStep(symbol: $0.symbol, beats: $0.beats * factor) }
            return Array(Array(repeating: loop, count: repeats / factor).joined())
        }
        var merged: [BackingPlan.ChordStep] = []
        for step in chords {
            if let last = merged.last, last.beats < minimum { merged[merged.count - 1].beats += step.beats } else { merged.append(step) }
        }
        if merged.count > 1, let last = merged.last, last.beats < minimum {
            merged.removeLast()
            merged[merged.count - 1].beats += last.beats
        }
        return merged
    }

    /// A plan's part played the profile's way: a beat that contradicts its feel gives way to one that
    /// suits it (`beatChanged`), the chords' and bass's techniques set the texture and bass style.
    public func aligned(_ part: BackingPlan.Part, index: Int, bpm: Double, chordsInstrument: String?) -> (part: BackingPlan.Part, beatChanged: Bool) {
        var part = part
        var changed = false
        if part.rhythm != "none", let preset = BeatPreset.preset(part.rhythm), !fits(preset),
           let better = rhythm(bpm: bpm, variation: index, like: preset), better.id != preset.id {
            part.rhythm = better.id
            changed = true
        }
        let calm = part.energy == SectionEnergy.calm.rawValue
        if technique(for: .chords) != nil, let texture = ChordTexture(rawValue: part.texture) {
            let wanted = self.texture(texture, calm: calm, chordsInstrument: chordsInstrument)
            let close: Set<ChordTexture> = wanted == .arpeggio || wanted == .handpan ? [.arpeggio, .handpan, .broken] : [wanted]
            if !close.contains(texture) { part.texture = wanted.rawValue }
        }
        if technique(for: .bass) != nil, let bass = BassStyle(rawValue: part.bass) {
            let wanted = self.bass(bass, calm: calm)
            let close: Set<BassStyle> = switch technique(for: .bass) {
            case .arco?, .longTones?: [.held, .rootFifth]
            case .pizzicato?: [.held, .walking, .ostinato, .rootFifth]
            default: [wanted]
            }
            if !close.contains(bass) { part.bass = wanted.rawValue }
        }
        return (part, changed)
    }

    /// A plan's parts played the profile's way (`aligned`; a chorus may take the next beat), with the
    /// harmonic rhythm only when the words spell it (Claude's chords stay otherwise), and notes for
    /// changed beats, swapped instruments and a meter the app does not play.
    static func align(_ parts: [BackingPlan.Part], style: MusicStyleProfile, words: String, bpm: Double, chords: String?,
                      namesBeats: @autoclosure () -> Bool = true, repairs: inout [String]) -> [BackingPlan.Part] {
        let spelled = cues(words).harmonicRhythm != nil
        var changed: [String] = []
        let result = parts.map { part -> BackingPlan.Part in
            let variation = RulesBackingComposer.role(of: part.name) == .chorus ? 1 : 0
            var (aligned, beat) = style.aligned(part, index: variation, bpm: bpm, chordsInstrument: chords)
            if beat, !changed.contains(part.name) { changed.append(part.name) }
            if spelled, aligned.chords.reduce(0, { $0 + $1.beats }) == part.bars * 4 { aligned.chords = style.slowed(aligned.chords) }
            return aligned
        }
        if !changed.isEmpty, namesBeats() { repairs += changed.map { WholeSongStrings.t("%@: the beat was changed to fit the style's feel.", $0) } }
        repairs += style.substitutionNotes.filter { !repairs.contains($0) }
        if let note = style.meterNote, !repairs.contains(note) { repairs.append(note) }
        return result
    }

    /// A generated song finished the profile's way: an acoustic profile plays no synths (a stand-in
    /// or a band synth gives way to a recorded instrument for its part), among `tracks` (all of them
    /// when nil: the musician's own tracks keep their synths). The space and the room are the
    /// texture's (`textureSpec(_:words:)`, `Texture.apply`). 84: what the `words` refuse plays nothing here either.
    public func finish(_ project: inout Project, tracks: Set<UUID>? = nil, words: String = "") {
        guard isAcoustic else { return }
        let jazz = subFamily == .londonJazz || family == .jazz, soulful = [.jazz, .modal, .soul].contains(harmonyFamily ?? family ?? .pop)
        Self.record(&project, tracks: tracks, words: words, instruments: [
            .bass: (substitution(for: .bass).map { [$0.instrument] } ?? []) + ["upright-pizz", "bass-finger", "bass-flatwound", "cellos"].filter { !replaces($0) },
            .chords: jazz ? ["grand-steinway", "rhodes", "archtop-guitar"] : ["piano-v2", "nylon-guitar-v2", "strings-ensemble"],
            .lead: soulful ? ["sax-tenor", "concert-flute", "vibes"] : ["concert-flute", "violin-solo", "vibes"],
            .layer: ["strings-ensemble", "concert-flute", "vibes"],
        ])
    }

    /// 84 · Words that refuse synthesizers ("no synths", «без синтезаторов»): the built-in synths among `tracks` give way to recorded
    /// instruments for their parts, as in an acoustic style.
    static func finishWithoutSynths(_ project: inout Project, tracks: Set<UUID>? = nil, words: String) {
        let refused = InstrumentRequest.synthRefusal(words)
        guard !refused.isEmpty else { return }
        var instruments: [AudibleArrangement.Part: [String]] = [:]
        if refused.contains(.bass) { instruments[.bass] = ["bass-finger", "bass-flatwound", "cellos"] }
        if refused.contains(.chords) { instruments[.chords] = ["rhodes", "piano-v2", "electric-clean", "strings-ensemble"] }
        if refused.contains(.lead) { instruments[.lead] = ["concert-flute", "electric-clean", "vibes"]; instruments[.layer] = ["strings-ensemble", "vibes", "concert-flute"] }
        record(&project, tracks: tracks, words: words, instruments: instruments)
    }

    /// Puts the first recorded instrument of its part's list the words do not refuse on each of `tracks` that plays a built-in synth.
    private static func record(_ project: inout Project, tracks: Set<UUID>?, words: String, instruments: [AudibleArrangement.Part: [String]]) {
        for index in project.tracks.indices where tracks?.contains(project.tracks[index].id) ?? true {
            let track = project.tracks[index]
            guard track.role != .drums, track.locked != true, track.instrumentSample == nil, let synth = track.synth,
                  AudibleArrangement.isStandIn(synth) || SynthPatch.presets.contains(where: { $0.patch == synth }) else { continue }
            let list = instruments[AudibleArrangement.part(of: index, in: project)] ?? []
            guard let id = list.first(where: { InstrumentCatalog.entry($0)?.core != nil && !InstrumentRequest.refuses($0, in: words) }) else { continue }
            try? project.setInstrument(id, track: index)
        }
    }

    // MARK: Hooks for the groove, texture and form engines

    /// The groove (`GrooveSpec`): straight eighths unless the profile says otherwise.
    public var feelHook: Feel { feel ?? (swing > 0.52 ? .swing : .straight8) }
    /// How much plays (`TextureSpec`, the form's thinning).
    public var densityHook: Density { density ?? .medium }
    /// The kit (`GrooveSpec`): the profile's, else a drum machine for an electronic one, else an acoustic kit.
    public var kitHook: Kit { kit ?? (isElectronic ? .electronic : .acoustic) }
    /// The space (`TextureSpec`).
    public var spaceHook: Space { space ?? (isElectronic ? .dry : .room) }
    /// 0…1: how hard the arrangement pushes (sparse and minimal low, dense and cinematic high).
    public var energy: Double {
        var value = 0.5
        switch density { case .sparse?: value -= 0.25; case .dense?: value += 0.25; default: break }
        if has(.minimal) { value -= 0.1 }
        if has(.cinematic) || subFamily == .cinematic { value += 0.1 }
        if pace == .fast { value += 0.1 } else if pace == .slow { value -= 0.1 }
        return min(1, max(0, value))
    }
    /// The swing ratio (0.5 straight, 0.66 a full triplet swing).
    public var swing: Double {
        switch feel { case .swing?: 0.62; case .shuffle?: 0.66; case .broken?: 0.54; default: 0.5 }
    }
    /// The tempo the profile centres on (the spelled one, else the range's middle).
    public var tempoCenter: Int? { tempo ?? tempoRange.map { ($0.lowerBound + $0.upperBound) / 2 } }
}

// MARK: - Sub-families

extension MusicStyleProfile.SubFamily {
    /// The harmony family: modal vamps for the jazz sub-families and minimalism.
    public var harmony: StyleHarmony.Family {
        switch self {
        case .londonJazz, .minimalism, .spiritualJazz, .nordicJazz: .modal
        case .brokenBeat, .neoSoul: .soul
        case .cinematic: .cinematic
        }
    }

    /// The genre the offline engines play.
    public var genre: BeatPreset.Genre? {
        switch self {
        case .londonJazz, .spiritualJazz, .nordicJazz: .jazz
        case .minimalism: .acoustic
        case .brokenBeat, .neoSoul: .rnb
        case .cinematic: nil
        }
    }

    /// The track builder's groove.
    public var sketchStyle: SketchStyle? {
        switch self {
        case .londonJazz, .minimalism, .spiritualJazz, .nordicJazz: .jazz
        case .neoSoul: .hipHop
        case .brokenBeat, .cinematic: nil
        }
    }

    /// Who plays the sub-family (the cinematic band stays `StyleBand`'s own).
    var band: StyleBand.Band? {
        let i = StyleBand.i
        switch self {
        case .londonJazz:
            return StyleBand.Band("london-jazz", chords: [i("grand-steinway"), i("piano-v2")], bass: [i("upright-arco"), i("upright-pizz")],
                                  lead: [i("sax-tenor"), i("trumpet")], kit: "kit-studio", genre: .jazz)
        case .minimalism:
            return StyleBand.Band("minimalism", chords: [i("concert-marimba"), i("grand-steinway"), i("vibes")], bass: [i("upright-arco"), i("cellos")],
                                  lead: [i("clarinet")], kit: "kit-hand-percussion", genre: .acoustic)
        case .spiritualJazz:
            return StyleBand.Band("spiritual-jazz", chords: [i("grand-steinway"), i("concert-harp")], bass: [i("upright-pizz")], lead: [i("sax-tenor")],
                                  kit: "kit-hand-percussion", genre: .jazz)
        case .nordicJazz:
            return StyleBand.Band("nordic-jazz", chords: [i("grand-steinway")], bass: [i("upright-arco"), i("upright-pizz")],
                                  lead: [i("sax-tenor"), i("trumpet-muted")], kit: "kit-brushes", genre: .jazz)
        case .brokenBeat:
            return StyleBand.Band("broken-beat", chords: [i("rhodes")], bass: [i("bass-finger"), StyleBand.synthBass], lead: [i("sax-tenor")],
                                  kit: "kit-studio", genre: .rnb)
        case .neoSoul:
            return StyleBand.Band("neo-soul", chords: [i("rhodes")], bass: [i("bass-flatwound"), i("bass-finger")], kit: "kit-lofi", genre: .rnb)
        case .cinematic:
            return nil
        }
    }
}

extension MusicStyleProfile.Role {
    /// The profile role of a track role.
    public init(_ track: TrackRole) {
        switch track { case .harmony: self = .chords; case .bass: self = .bass; case .melody: self = .lead; case .drums: self = .drums }
    }

    /// The track role.
    public var track: TrackRole {
        switch self { case .chords: .harmony; case .bass: .bass; case .lead: .melody; case .drums: .drums }
    }

    var slot: WritableKeyPath<BackingPlan.Instruments, String?> {
        switch self { case .chords: \.chords; case .bass: \.bass; case .lead: \.melody; case .drums: \.drums }
    }

    /// The note that says what plays instead of what.
    func note(_ instrument: String, instead replaced: String) -> String {
        switch self {
        case .chords: WholeSongStrings.t("Chords: %@ instead of %@", instrument, replaced)
        case .bass: WholeSongStrings.t("Bass: %@ instead of %@", instrument, replaced)
        case .lead: WholeSongStrings.t("Lead: %@ instead of %@", instrument, replaced)
        case .drums: WholeSongStrings.t("Drums: %@ instead of %@", instrument, replaced)
        }
    }
}

extension StyleHarmony.Family: Codable {}

// MARK: - Claude's part of the profile

/// The profile as Claude writes it in a backing, song or track plan: plain strings with enums ("" =
/// leave it to the app, which reads the musician's words). The app checks every value and lists
/// each correction; the musician's own words win over the answer.
public struct StyleProfilePlan: Codable, Equatable, Sendable {
    public struct Swap: Codable, Equatable, Sendable {
        /// The instrument replaced (an id or short English name), or "" for a whole role.
        public var replace: String
        /// The instrument that plays instead.
        public var with: String
        /// chords | bass | lead | drums: the replaced instrument's role, which the substitute plays.
        public var role: String
        public var technique: String
        public init(replace: String, with: String, role: String, technique: String = "") {
            self.replace = replace; self.with = with; self.role = role; self.technique = technique
        }
    }
    public struct Voice: Codable, Equatable, Sendable {
        public var role: String
        public var instrument: String
        public var technique: String
        public init(role: String, instrument: String = "", technique: String = "") {
            self.role = role; self.instrument = instrument; self.technique = technique
        }
    }
    /// A sub-family (londonJazz…) or "".
    public var family: String
    public var feel: String
    public var kit: String
    public var space: String
    public var density: String
    public var harmonicRhythm: String
    public var substitutions: [Swap]
    public var voices: [Voice]

    public init(family: String = "", feel: String = "", kit: String = "", space: String = "", density: String = "", harmonicRhythm: String = "",
                substitutions: [Swap] = [], voices: [Voice] = []) {
        self.family = family; self.feel = feel; self.kit = kit; self.space = space; self.density = density; self.harmonicRhythm = harmonicRhythm
        self.substitutions = substitutions; self.voices = voices
    }

    /// Nothing chosen: the app reads the words.
    public static let empty = StyleProfilePlan()

    static func values<T: RawRepresentable & CaseIterable>(_ type: T.Type) -> [String] where T.RawValue == String {
        [""] + T.allCases.map(\.rawValue)
    }

    /// The schema of the `styleProfile` field (every property required; "" for none).
    public static var schema: JSONValue {
        let roles = MusicStyleProfile.Role.allCases.map(\.rawValue)
        let technique = Schema.oneOf(values(MusicStyleProfile.Technique.self))
        return Schema.object([
            "family": Schema.oneOf(values(MusicStyleProfile.SubFamily.self), description: "Sub-family from STYLE PROFILE, or \"\""),
            "feel": Schema.oneOf(values(MusicStyleProfile.Feel.self)),
            "kit": Schema.oneOf(values(MusicStyleProfile.Kit.self)),
            "space": Schema.oneOf(values(MusicStyleProfile.Space.self)),
            "density": Schema.oneOf(values(MusicStyleProfile.Density.self)),
            "harmonicRhythm": Schema.oneOf(values(MusicStyleProfile.HarmonicRhythm.self)),
            "substitutions": Schema.array(Schema.object([
                "replace": Schema.string("The instrument replaced, or \"\" for a whole role"),
                "with": Schema.string("The instrument that plays instead"),
                "role": Schema.oneOf(roles), "technique": technique,
            ]), description: "Instruments the musician swaps: X plays Y's part"),
            "voices": Schema.array(Schema.object([
                "role": Schema.oneOf(roles), "instrument": Schema.string("An instrument id, or \"\""), "technique": technique,
            ]), description: "How a role is played"),
        ], description: "How the style is played; \"\" leaves a field to the app")
    }
}

extension MusicStyleProfile {
    /// The profile as a plan field (what the offline and fixture plans carry).
    public var plan: StyleProfilePlan {
        StyleProfilePlan(family: subFamily?.rawValue ?? "", feel: feel?.rawValue ?? "", kit: kit?.rawValue ?? "", space: space?.rawValue ?? "",
                         density: density?.rawValue ?? "", harmonicRhythm: harmonicRhythm?.rawValue ?? "",
                         substitutions: substitutions.map { StyleProfilePlan.Swap(replace: $0.replaced, with: $0.instrument, role: $0.role.rawValue,
                                                                                  technique: $0.technique?.rawValue ?? "") },
                         voices: voices.map { StyleProfilePlan.Voice(role: $0.role.rawValue, instrument: $0.instrument ?? "",
                                                                     technique: $0.technique?.rawValue ?? "") })
    }

    /// The plan field for a request (empty while profiles are off), for offline and fixture plans.
    public static func planField(for words: String) -> StyleProfilePlan {
        enabled ? read(words).plan : .empty
    }

    /// Claude's choices where the words leave a field open; an unknown value is noted and the words
    /// are read instead. A swap or a voice the words already give is kept as the words say.
    mutating func adopt(_ plan: StyleProfilePlan, words: String, repairs: inout [String]) {
        func value<T: RawRepresentable>(_ text: String, _ type: T.Type) -> T? where T.RawValue == String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let found = T(rawValue: trimmed) { return found }
            repairs.append(WholeSongStrings.t("The style value “%@” is unknown; the description is read instead.", String(trimmed.prefix(24))))
            return nil
        }
        let named = subFamily
        if subFamily == nil, let sub = value(plan.family, SubFamily.self) {
            subFamily = sub
            genre = sub.genre ?? genre
        }
        // A sub-family the words name keeps its swing or straight feel (London jazz never swings).
        if feel == nil, let asked = value(plan.feel, Feel.self) {
            let swung: Set<Feel> = [.swing, .shuffle]
            let clash = named.flatMap { Self.defaults($0, minimal: has(.minimal)).feel }.map { swung.contains($0) != swung.contains(asked) } ?? false
            if !clash { feel = asked }
        }
        kit = kit ?? value(plan.kit, Kit.self)
        space = space ?? value(plan.space, Space.self)
        density = density ?? value(plan.density, Density.self)
        harmonicRhythm = harmonicRhythm ?? value(plan.harmonicRhythm, HarmonicRhythm.self)
        for swap in plan.substitutions.prefix(4) {
            guard let role = value(swap.role, Role.self), substitution(for: role) == nil,
                  let found = InstrumentCatalog.repair(swap.with, role: role.track) else { continue }
            let replaced = InstrumentCatalog.repair(swap.replace)?.entry.id ?? ""
            var instrument = found.entry.id
            if role == .bass, Self.groups[1].contains(instrument), StyleBand.available("cello-solo", role: .bass) { instrument = "cello-solo" }
            if !replaced.isEmpty, Self.same(replaced, instrument) { continue }
            let bowed = role == .bass && found.entry.family == .strings && !instrument.contains("pizz")
            substitutions.append(Substitution(replaced: replaced, role: role, instrument: instrument,
                                              technique: value(swap.technique, Technique.self) ?? (bowed ? .arco : nil)))
            voices.removeAll { $0.role == role }
        }
        for voice in plan.voices.prefix(4) {
            guard let role = value(voice.role, Role.self), substitution(for: role) == nil,
                  !voices.contains(where: { $0.role == role }) else { continue }
            let instrument = voice.instrument.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil
                : InstrumentCatalog.repair(voice.instrument, role: role.track)?.entry.id
            let technique = value(voice.technique, Technique.self)
            guard instrument != nil || technique != nil else { continue }
            voices.append(Voice(role: role, instrument: instrument, technique: technique))
        }
    }

    /// The notes that say what plays instead of what ("Bass: Cello instead of Upright bass").
    public var substitutionNotes: [String] {
        substitutions.compactMap { swap in
            guard let instrument = InstrumentCatalog.entry(swap.instrument) else { return nil }
            let replaced = InstrumentCatalog.entry(swap.replaced)?.localizedTitle ?? swap.role.rawValue
            return swap.role.note(instrument.localizedTitle, instead: replaced)
        }
    }

    /// The note for a meter the app does not play, or nil.
    public var meterNote: String? {
        askedMeter.map { WholeSongStrings.t("Only 4/4 plays here: %@ became a 4/4 feel.", $0) }
    }
}

// MARK: - The primer's lines

extension MusicStyleProfile {
    /// The STYLE PROFILE section of `ClaudePrimer` (static: the primer stays byte-stable).
    public static let primerSection = """
    STYLE PROFILE (styleProfile in a plan; "" leaves a field to the app, which reads the musician's words)
    - family: londonJazz (modern British/London jazz: Portico Quartet, GoGo Penguin, Mammal Hands; straight or broken drums, never swing \
    or boom bap; piano or handpan ostinatos; airy modal vamps i9, IVmaj7#11, bVImaj7, bVIIsus4, about two bars a chord, no ii-V-I; sax long \
    tones; arco bass or cello), minimalism (Reich, Glass: repeated patterns, slow harmony, a hall), spiritualJazz (modal vamps on one chord, \
    pizzicato ostinato bass, hand percussion), nordicJazz (ECM: sparse, brushes, arco bass, long notes, a hall), brokenBeat (West London: \
    syncopated kick and snare, Rhodes stabs), neoSoul (lazy swing, Rhodes, extended chords), cinematic (half-time, dense, a hall).
    - English, British or London jazz (английский, британский, лондонский джаз) is londonJazz, never American swing or hip-hop.
    - feel: straight8|straight16|swing|shuffle|broken|halfTime|afro|latin. kit: brushes|acoustic|handPercussion|cajon|lofi|electronic|orchestral|none. \
    space: dry|room|hall|plate. density: sparse|medium|dense. harmonicRhythm: fast|bar|slow|still.
    - A modifier changes the result: acoustic means recorded instruments and an acoustic or brushed kit, no synths; minimal sparse parts \
    and space; lo-fi a dry lo-fi kit; dark a minor key; electronic synths and a drum machine.
    - substitutions: honour "X instead of Y", «X вместо Y», "replace Y with X", "X, not Y" literally: X plays Y's part (role \
    chords|bass|lead|drums) and Y does not play; a cello instead of a double bass plays the bass line, bowed (technique arco).
    - voices: how a role plays: picking (перебор: an arpeggiated ostinato; the handpan texture on a handpan, arpeggio otherwise), arco \
    (long bowed notes), pizzicato (a plucked ostinato, walking under swing), brushes, longTones (held notes), stabs (short offbeat chords). \
    Духовые or winds: a tenor sax lead in jazz.
    - Only 4/4 plays: 6/8 or 12/8 becomes a shuffle feel; any other meter stays 4/4.
    """
}
