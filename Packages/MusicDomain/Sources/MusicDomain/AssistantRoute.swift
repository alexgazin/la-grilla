import Foundation

// MARK: - 59 · Where the Assistant sends a request

/// Exact commands stay on this iPhone (free, offline); edits of the song and new songs described
/// in words go to Claude. A pure function of the words and the song, so the order is testable.
public enum AssistantRoute: Equatable, Sendable {
    /// A command the rules on this iPhone do exactly: tempo, key, chords, jazz up, a sketch, a `Song:` form.
    case command
    /// Transpose the whole song by semitones (free, one Undo).
    case transpose(Int)
    /// An edit of the open song the parser on this iPhone understands (free, one Undo).
    case localEdit
    /// A song form with bars or chords the offline arranger reads exactly (Build a track).
    case offlineBuilder
    /// The music changed in words: Claude's bar edit over these song bars (0-based, inclusive).
    case claudeEdit(ClosedRange<Int>)
    /// Only the mix: the words this iPhone knows first, then Claude's mix task.
    case claudeMix
    /// A new song or track: the Claude composer with the words prefilled.
    case composer

    /// True for the routes that ask Claude.
    public var usesClaude: Bool {
        switch self {
        case .claudeEdit, .claudeMix, .composer: true
        case .command, .transpose, .localEdit, .offlineBuilder: false
        }
    }

    public static func route(_ text: String, project: Project, selectedSectionID: UUID?) -> AssistantRoute {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return .command }
        // 1. A detailed song form (parts with bars or chords): the offline arranger reads it exactly.
        if SongFormBrief.recognizes(request) {
            return (try? TrackBrief().suggesting(request)) != nil ? .offlineBuilder : .composer
        }
        // 2. Transpose, an exact command of its own.
        if let semitones = transposition(request) { return .transpose(semitones) }
        // 3. An edit the parser on this iPhone fully understands (or asks which part).
        let section = selectedSectionID ?? project.sections.first?.id
        if SongEditParser.intent(request, project: project) == .edit {
            let plan = SongEditParser.plan(request, project: project, selectedSectionID: section)
            if plan.needsClarification && plan.problems.isEmpty { return .localEdit }
            // 65: a plan that changes nothing you can hear (the drums of a bar that only plays a fill)
            // is no local edit; Claude reads the words instead.
            if plan.isApplicable {
                guard let candidate = try? SongEditor.apply(plan, to: project) else { return .localEdit }
                if SongEditDiff.audible(before: project, after: candidate) { return .localEdit }
            }
        }
        // 4. The Assistant's own commands: tempo, key, chords, jazz up, a sketch.
        if let section, commandWorks(request, project: project, sectionID: section) { return .command }
        // 5. Words for Claude.
        if isNewSong(request) { return .composer }
        if isMixOnly(request, project: project) { return .claudeMix }
        // 84: a song with nothing in it has nothing to edit: words that ask for no single line describe the new song.
        let blank = !project.patterns.contains { !$0.chords.isEmpty || !$0.drums.isEmpty || !($0.notes ?? []).isEmpty } && (project.audioTracks ?? []).isEmpty
        if blank, !asksForALine(request) { return .composer }
        return .claudeEdit(bars(for: request, project: project, selectedSectionID: section))
    }

    // MARK: Exact commands

    /// "transpose up 2", «транспонируй на 2»: the semitones, or nil.
    public static func transposition(_ text: String) -> Int? {
        let lower = text.lowercased()
        guard ["transpos", "транспон"].contains(where: { stem in lower.contains(stem) }) else { return nil }
        let match = CommandMatcher.rank(text).first { candidate in candidate.command == .transpose }
        guard case .semitones(let value)? = match?.argument else { return nil }
        return value
    }

    /// The Assistant's own commands answer (or ask how chords fill a part). A real error on an
    /// understood command is shown here too, unless the words ask for a new song.
    static func commandWorks(_ text: String, project: Project, sectionID: UUID) -> Bool {
        do {
            _ = try AssistantEngine.propose(text, project: project, sectionID: sectionID)
            return true
        } catch AssistantError.ambiguous {
            return true
        } catch AssistantError.unsupported {
            return false
        } catch {
            return !isNewSong(text)
        }
    }

    // MARK: Words

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: { character in !(character.isLetter || character.isNumber || character == "-") }).map(String.init)
    }

    static func has(_ words: [String], _ stems: [String]) -> Bool {
        words.contains { word in stems.contains { stem in word.hasPrefix(stem) } }
    }

    static let creationVerbs = ["create", "compose", "write", "generate", "сочини", "напиши", "создай", "сгенерируй", "придумай", "сочинить", "написать", "создать"]
    static let makeVerbs = ["make", "сделай", "сделать"]
    static let songNouns = ["song", "track", "tune", "beat", "instrumental", "groove", "composition", "form",
                            "песн", "трек", "бит", "композици", "инструментал", "грув", "форм"]
    static let newPhrases = ["new song", "new track", "from scratch", "новую песню", "новая песня", "новый трек", "новую композицию", "с нуля", "в стиле", "in the style"]
    /// 84: music to play over: a new song, not an edit («подложка под хэндпан», "a backing for sax", «минусовка»).
    static let backingNouns = ["backing", "play-along", "playalong", "accompaniment", "подложк", "минусовк", "аккомпанемент", "аккомпанимент"]
    static let wishVerbs = ["want", "need", "give", "хочу", "хочется", "хотим", "нужен", "нужна", "нужно", "нужны", "надо", "дай", "дайте"]
    private static let politeWords: Set<String> = ["please", "can", "could", "would", "you", "i", "d", "we", "like", "to", "let", "s", "us", "me", "just", "ok", "hey", "hi",
                                                   "пожалуйста", "мне", "нам", "а", "ну", "и", "давай", "давайте", "можешь", "можете", "мог", "бы", "хотел", "хотела", "хотелось", "привет", "ты"]
    /// One line of a song, or something in it: "write chords", «напиши бас в стиле фанк».
    static let lineNouns = ["chord", "harmon", "melod", "bass", "solo", "riff", "lick", "fill", "drum", "line", "lyric", "words", "vocal", "transition", "ending", "loop",
                            "аккорд", "гармони", "мелоди", "бас", "соло", "рифф", "риф", "сбивк", "барабан", "ударн", "партию", "партия", "лини", "текст", "слова", "вокал", "переход", "луп", "петл"]
    private static let prepositions: Set<String> = ["in", "with", "for", "at", "about", "from", "of", "on", "over", "under", "using", "like", "without", "by", "to",
                                                    "в", "во", "с", "со", "под", "для", "про", "о", "об", "на", "из", "как", "без", "у", "по", "за", "где", "типа", "вроде", "наподобие", "чтобы", "что"]
    /// "add a melody track", «убери бит в куплете»: the open song changes.
    private static let editVerbs = ["add", "remove", "delete", "replace", "change", "drop", "mute", "fix", "move", "take", "put", "turn", "keep",
                                    "добав", "убери", "убрат", "удали", "замени", "поменя", "измени", "исправ", "передела", "поправ", "перенес", "оставь", "поставь"]
    /// "the track", «эту песню», "my beat": the open song, not a new one.
    private static let ownWords: Set<String> = ["the", "this", "that", "these", "my", "our", "its", "it", "whole", "entire", "all", "every",
                                                "этот", "эту", "эта", "это", "этой", "этого", "мой", "мою", "моя", "моей", "наш", "нашу", "весь", "всю", "вся", "всей", "чтобы", "его", "ее"]
    private static let comparatives: Set<String> = ["louder", "quieter", "softer", "harder", "faster", "slower", "longer", "shorter", "darker", "brighter", "warmer", "colder", "heavier", "lighter",
        "higher", "lower", "deeper", "fuller", "thicker", "thinner", "richer", "calmer", "busier", "simpler", "tighter", "looser", "bigger", "smaller", "sadder", "happier", "cleaner", "dirtier",
        "punchier", "groovier", "jazzier", "funkier", "drier", "wetter", "better", "more", "less",
        "тише", "громче", "ярче", "мягче", "легче", "жестче", "короче", "резче", "проще", "чаще", "реже", "выше", "ниже", "ближе", "дальше", "больше", "меньше", "раньше", "позже", "глубже", "глуше",
        "суше", "чище", "гуще", "тоньше", "толще", "крепче", "шире", "лучше", "четче", "звонче", "богаче"]
    static func isComparative(_ word: String) -> Bool {
        let bare = word.hasPrefix("по") ? String(word.dropFirst(2)) : word
        return comparatives.contains(word) || comparatives.contains(bare) || (word.count > 4 && word.hasSuffix("ее"))
    }

    /// The words of each clause with the letters as they were typed (a capital letter tells a name).
    private static func clauses(_ text: String) -> [[(word: String, typed: String)]] {
        text.replacingOccurrences(of: "ё", with: "е").split(whereSeparator: { character in ",.;:!?\n–—()".contains(character) }).map { clause in
            clause.split(whereSeparator: { character in !(character.isLetter || character.isNumber || character == "-") })
                .map { (word: $0.lowercased(), typed: String($0)) }
        }.filter { !$0.isEmpty }
    }

    /// 84: the words ask for one line or one part of a song and name no song: "write jazz chords", «сочини припев в стиле рок». A band
    /// ("rock drums bass guitar") or a form ("intro, verse, chorus") is a song.
    static func asksForALine(_ text: String) -> Bool {
        let list = words(text)
        guard !has(list, songNouns), !has(list, backingNouns), let clause = clauses(text).first?.map(\.word) else { return false }
        let parts = sectionKinds.filter { kind in has(list, kind) }
        let object = clause.prefix { word in !prepositions.contains(word) }
        let lines = object.filter { word in has([word], lineNouns) }
        return (1...2).contains(lines.count) && parts.count < 2 || (parts.count == 1 && has(Array(object), parts[0]))
    }

    /// 84: "like Korn", «как у Metallica», «в духе GoGo Penguin», "in the style of …": how a new song is asked for by its model. A comparison
    /// with the open song («как в начале», "like before") is no model: after "like" and «как» a name has to follow.
    private static func names(aModel tokens: ArraySlice<(word: String, typed: String)>, russian: Bool) -> Bool {
        let list = tokens.map(\.word)
        for lead in [["в", "духе"], ["в", "стиле"], ["в", "манере"], ["наподобие"], ["вроде"], ["типа"], ["похоже", "на"], ["похожее", "на"], ["похожую", "на"], ["похожий", "на"],
                     ["in", "the", "style"], ["in", "the", "vein"], ["in", "the", "spirit"], ["similar", "to"], ["a", "la"], ["sounding", "like"], ["that", "sounds", "like"]]
        where Array(list.prefix(lead.count)) == lead { return list.count > lead.count }
        guard let first = list.first, ["как", "like"].contains(first) else { return false }
        guard let name = tokens.dropFirst().first(where: { token in token.word != "у" }) else { return false }
        guard !sectionKinds.contains(where: { kind in has([name.word], kind) }) else { return false }
        return name.typed.first?.isUppercase == true || (russian && name.word.unicodeScalars.allSatisfy { scalar in scalar.value < 0x250 } && name.word.contains { $0.isLetter })
    }

    /// 84: what follows «сделай», "make", «хочу», or a request without a verb, asks for a new song: «подложку под хэндпан», "a track like Korn",
    /// «трек в духе GoGo Penguin», "something like Portico Quartet"; not «бит пожестче», "the beat harder", «трек мрачным».
    private static func namesNewMusic(_ tokens: ArraySlice<(word: String, typed: String)>, asked: Bool, russian: Bool) -> Bool {
        let nouns = songNouns + backingNouns + ["music", "музык"]
        var rest = tokens
        guard let first = rest.first else { return false }
        if ["something", "anything", "что-то", "что-нибудь", "чего-нибудь"].contains(first.word) {
            rest = rest.dropFirst()
            if names(aModel: rest, russian: russian) { return true }
        } else if asked, names(aModel: rest, russian: russian) { return true }
        guard let at = rest.prefix(6).firstIndex(where: { token in has([token.word], nouns) }) else { return false }
        let before = rest[rest.startIndex..<at].map(\.word)
        guard !before.contains(where: { word in ownWords.contains(word) || prepositions.contains(word) || ["and", "и", "plus"].contains(word) }) else { return false }
        let last = rest[at...].prefix { token in has([token.word], nouns) }.indices.last ?? at
        let after = rest[rest.index(after: last)...]
        let backing = rest[at...last].contains { token in has([token.word], backingNouns) }
        let article = before.contains { word in ["a", "an", "some", "another", "new"].contains(word) || word.hasPrefix("нов") || word.hasPrefix("друг") }
        if article, asked { return true }
        guard !(before + after.map(\.word)).contains(where: isComparative) else { return false }
        guard let next = after.first?.word else { return asked || article || (backing && !before.isEmpty) }
        if names(aModel: after, russian: russian) { return true }
        // «трек грустный», «песню грустную» asks for one; «трек грустным», «трек в миноре» changes the open one.
        let made = ["под", "для", "про", "for", "about"].contains(next)
        guard !made else { return true }
        guard asked || article || backing else { return false }
        // "make a backing in D minor", "handpan backing in D minor" ask for a new one. «Подложка в до миноре: саксофон, бит…» with nothing before it is
        // how the tester asks for the chosen part (build 65), and "the song in D minor" is the open one in another key.
        if backing, ["in", "в"].contains(next) { return (asked || before.contains { !["a", "an", "some"].contains($0) }) && !after.dropFirst().prefix(2).contains { token in sectionKinds.contains { kind in has([token.word], kind) } } }
        return ["о", "об", "с", "со", "на", "из", "где", "with", "at", "from", "of"].contains(next) || next.first?.isNumber == true
            || ["ый", "ий", "ую", "юю", "ое"].contains { ending in next.hasSuffix(ending) } || RulesBackingComposer.genre(for: next) != nil
    }

    /// A request for new music: «сочини трек в стиле лоу-фай», "write a song: verse–chorus".
    public static func isNewSong(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let russian = lower.unicodeScalars.contains { scalar in (0x400...0x4FF).contains(scalar.value) }
        let list = words(text)
        guard let first = list.first else { return false }
        let noun = has(list, songNouns), genre = RulesBackingComposer.genre(for: text) != nil
        let line = asksForALine(text)
        let tokens = clauses(text).first { clause in clause.contains { token in !politeWords.contains(token.word) } }.map { clause in clause.drop { token in politeWords.contains(token.word) } } ?? []
        let verb = tokens.first?.word ?? first
        if [first, verb].contains(where: { word in creationVerbs.contains { stem in word.hasPrefix(stem) } }) {
            return noun || has(list, backingNouns) || (!line && (genre || namesNewMusic(tokens.dropFirst(), asked: true, russian: russian)))
        }
        guard !line, !editVerbs.contains(where: { stem in verb.hasPrefix(stem) }) else { return false }
        let part = tokens.contains { token in sectionKinds.contains { kind in has([token.word], kind) } }
        if !part, newPhrases.contains(where: { candidate in lower.contains(candidate) }), noun || makeVerbs.contains(verb) { return true }
        if makeVerbs.contains(verb) || wishVerbs.contains(verb) { return namesNewMusic(tokens.dropFirst(), asked: true, russian: russian) }
        return namesNewMusic(tokens, asked: false, russian: russian)
    }

    static let mixStems = ["mix", "микс", "свед", "мастер", "master", "громкост", "volume", "loudness", "панорам", "panning", "эквал", "компресс", "compress", "reverb", "реверб", "лимитер", "limiter"]

    /// Only the mix: words this iPhone fully reads as mix changes, or plain mixing words.
    public static func isMixOnly(_ text: String, project: Project) -> Bool {
        guard namedSections(text, project: project).isEmpty else { return false }
        let parsed = MixWords.understand(text, project: project)
        if !parsed.actions.isEmpty && parsed.unknown.isEmpty { return true }
        let list = words(text)
        return has(list, mixStems) || list.contains("eq")
    }

    // MARK: Scope

    static let sectionKinds: [[String]] = [
        ["pre-chorus", "prechorus", "предприпев"], ["chorus", "refrain", "припев", "рефрен"], ["verse", "куплет"],
        ["bridge", "бридж"], ["intro", "интро", "вступлен"], ["outro", "аутро", "концовк", "coda", "кода"],
        ["drop", "дроп"], ["break", "брейк"], ["hook", "хук"],
    ]
    static let songWords = ["song", "песн", "track", "трек", "whole", "entire", "everywhere", "весь", "всю", "везде"]

    /// Indices of the parts the words name, by name or by kind (chorus, «припев»…).
    public static func namedSections(_ text: String, project: Project) -> [Int] {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        return project.sections.indices.filter { index in
            let name = project.sections[index].name.lowercased().replacingOccurrences(of: "ё", with: "е")
            if let kind = sectionKinds.first(where: { stems in stems.contains { stem in name.contains(stem) } }) {
                return kind.contains { stem in lower.contains(stem) }
            }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count >= 3 && lower.contains(trimmed)
        }
    }

    /// The bars a Claude edit works on: the whole song when the words name it, the one part they
    /// name, else the selected part.
    public static func bars(for text: String, project: Project, selectedSectionID: UUID?) -> ClosedRange<Int> {
        let total = max(1, project.length / barTicks)
        let whole = 0...(total - 1)
        if has(words(text), songWords) { return whole }
        let named = namedSections(text, project: project)
        if named.count > 1 { return whole }
        let index = named.first ?? project.sections.firstIndex { section in section.id == selectedSectionID } ?? 0
        guard project.sections.indices.contains(index) else { return whole }
        let section = project.sections[index]
        let first = section.start / barTicks
        return first...max(first, (section.start + section.length) / barTicks - 1)
    }
}
