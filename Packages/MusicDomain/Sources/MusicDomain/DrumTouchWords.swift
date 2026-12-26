import Foundation

// MARK: - 85 · The drums' touch in words, and the one a generated song gets by itself

/// What a request says about ghost strokes, swing and the snare's place, in Russian or English: "ghost notes", «без гоустов», "laid back snare",
/// «снэр чуть вперёд», "more swing", "straight". The same words set a new song's touch and change an open song's. What the touch cannot do
/// ("ghost notes quieter", "the snare comes in later") is not understood here, and goes on to those who can.
struct DrumTouchWords: Equatable, Sendable {
    enum Ghosts: Equatable, Sendable { case none, few, some, many, amount(Double) }
    enum Swing: Equatable, Sendable { case straight, slight, some, more, less, ratio(Double) }

    var ghosts: Ghosts?
    var swing: Swing?
    /// Milliseconds from the grid; 0 puts the snare on it ("no laid back snare").
    var snareOffset: Double?
    /// "The snare is too late": milliseconds from where it is now.
    var snareShift: Double?
    /// Ghost strokes are named, but what is said of them is no setting ("quieter"): nobody may turn down the whole song for it.
    var namesOther = false
    /// Every clause of the request is about the touch.
    var isWhole = false

    var isEmpty: Bool { ghosts == nil && swing == nil && !movesSnare }
    var movesSnare: Bool { snareOffset != nil || snareShift != nil }

    init(_ text: String) {
        let clauses = SongEditParser.normalize(text).split { ",;.!?\n".contains($0) }.map { clause in
            clause.split { !($0.isLetter || $0.isNumber || "-%+'".contains($0)) }.map(String.init)
        }.flatMap { words in words.split { ["and", "plus", "и", "но", "but"].contains($0) }.map(Array.init) }.filter { !$0.isEmpty }
        var understood = 0, last: Wish?
        for clause in clauses {
            let words = Words(clause)
            // "… and swing", «и свинга», "… and the hi-hat": a bare name goes on with what was said before it.
            let bare = last != nil && clause.count <= 3 && !words.has(Self.no + Self.negation)
            let wish = read(words, going: bare ? last : nil)
            if wish != nil || bare && clause.allSatisfy({ word in Self.drums.contains { word.hasPrefix($0) } || Self.small.contains(word) }) { understood += 1 }
            last = wish ?? (bare ? last : nil)
        }
        isWhole = understood > 0 && understood == clauses.count
    }

    // MARK: Words

    /// One clause. Stems of three letters and less are whole words.
    private struct Words {
        let all: [String]
        init(_ all: [String]) { self.all = all }

        func at(_ index: Int, _ stems: [String]) -> Bool { all.indices.contains(index) && stems.contains { $0.count > 3 ? all[index].hasPrefix($0) : all[index] == $0 } }
        func first(_ stems: [String]) -> Int? { all.indices.first { at($0, stems) } }
        func has(_ stems: [String]) -> Bool { first(stems) != nil }
        /// Said up to `reach` words before the word at `index`.
        func before(_ index: Int, _ stems: [String], reach: Int = 3) -> Bool { (max(0, index - reach)..<max(0, index)).contains { at($0, stems) } }
        /// Said up to `reach` words after it.
        func after(_ index: Int, _ stems: [String], reach: Int = 2) -> Bool { (index + 1..<index + 1 + reach).contains { at($0, stems) } }

        /// "80%", «30 процентов»: the number nearest to the word at `index`, one after it first.
        func percent(_ index: Int, not others: [Int]) -> Double? {
            let found = all.indices.compactMap { place -> (place: Int, value: Double)? in
                guard all[place].hasSuffix("%") || at(place + 1, ["%", "percent", "процент"]) else { return nil }
                return Double(all[place].filter { $0 != "%" }).map { (place, $0) }
            }
            func far(_ place: Int, _ from: Int) -> Int { place > from ? place - from : 2 * (from - place) }
            return found.filter { one in !others.contains { far(one.place, $0) < far(one.place, index) } }.min { far($0.place, index) < far($1.place, index) }?.value
        }
    }

    private static let no = ["no", "without", "zero", "без", "никак", "нет", "ноль"]
    private static let negation = ["not", "never", "don't", "don", "dont", "doesn't", "isn't", "aren't", "shouldn't", "не"]
    private static let removal = ["remove", "disable", "delete", "mute", "rid", "убер", "убра", "убир", "выключ", "отключ", "удали", "выруб"]
    private static let more = ["more", "lots", "many", "much", "dense", "heavy", "busy", "больше", "побольше", "много", "плотн", "густ"]
    private static let less = ["less", "fewer", "few", "little", "subtle", "sparse", "меньше", "поменьше", "редк", "чуть", "немного", "слегка"]
    private static let slightly = ["slightly", "little", "bit", "touch", "hair", "чуть", "чуточк", "немного", "слегка", "капельк"]
    private static let strongly = ["very", "really", "way", "far", "heavily", "much", "очень", "сильн", "намного", "заметно"]
    private static let excess = ["too", "слишком", "чересчур"]
    private static let enough = ["enough", "хвата", "достаточно"]
    private static let drums = ["drum", "snare", "hat", "hats", "hi-hat", "hihat", "hi", "percussion", "kick", "cymbal", "барабан", "ударн", "снейр", "снэр", "малый", "малом", "хэт", "хэте", "хэты", "хэтах", "хет", "хай", "хай-х", "перкусс", "тарел", "бочк"]
    private static let small: Set<String> = ["the", "a", "on", "in", "to", "too", "also", "на", "в", "тоже", "it"]
    private static let snare = ["snare", "backbeat", "back-beat", "снейр", "снэр", "снер", "малый", "малого", "бэкбит", "бекбит"]
    private static let behind = ["behind", "late", "later", "drag", "lazy", "оттяжк", "оттян", "позади", "сзади", "запазд", "запозд", "опазд", "поздн", "позже", "попозже", "назад", "отста", "ленив"]
    private static let ahead = ["ahead", "early", "earlier", "push", "rush", "forward", "вперед", "впереди", "раньше", "пораньше", "опереж", "торопит", "спеш"]

    /// What a clause wants of a thing it names.
    private enum Wish { case asked, refused }

    /// Whether the word at `index` is wanted. "Turn off", «убери», "no" and "not" refuse it; "don't remove", «не трогай» leave it as it is: nil.
    private static func wish(_ words: Words, _ index: Int) -> Wish? {
        let denied = words.before(index, negation, reach: 4)
        let off = words.all.indices.contains { place in
            words.all[place] == "off" && (words.at(place - 1, ["turn", "switch", "take", "taken"]) || place > index && place <= index + 3 && place == words.all.count - 1)
        }
        if off || (0..<index).contains(where: { words.at($0, removal) }) { return denied ? nil : .refused }
        if words.before(index, no) { return .refused }
        // «Гоусты не нужны».
        if let after = (index..<words.all.count).first(where: { words.at($0, negation) }), words.after(after, ["need", "нужн", "надо"]) { return .refused }
        guard denied else { return .asked }
        if words.before(index, ["touch", "change", "lose", "трога", "меня", "теря"], reach: 4) { return nil }
        return words.before(index, enough + ["only", "just", "только", "просто", "forget", "забуд", "забыв"], reach: 4) ? .asked : .refused
    }

    // MARK: Reading

    private mutating func read(_ words: Words, going: Wish?) -> Wish? {
        var result: Wish?
        let ghost = Self.ghostWord(words), swung = words.first(["swing", "swung", "свинг"])
        if let ghost, let wish = Self.wish(words, ghost).map({ $0 == .asked ? going ?? $0 : $0 }), let found = Self.ghosts(words, ghost, wish, other: swung) {
            ghosts = found; result = wish
        } else if ghost != nil { namesOther = true }
        if let swung {
            if let wish = Self.wish(words, swung), let found = Self.swing(words, swung, wish, going: going, other: ghost) { swing = found; result = result ?? wish }
        } else if let straight = Self.straightWord(words), let wish = Self.wish(words, straight), !words.before(straight, Self.excess) {
            // "Not straight, swing it."
            swing = wish == .asked ? .straight : .some; result = result ?? .asked
        }
        if let found = Self.snareMove(words) {
            snareOffset = found.isShift ? nil : found.milliseconds; snareShift = found.isShift ? found.milliseconds : nil
            result = result ?? .asked
        }
        return result
    }

    /// "Ghost notes", "ghosted snare", «гоусты», «призрачные ноты», "no ghosts"; not a song about ghosts.
    private static func ghostWord(_ words: Words) -> Int? {
        let strokes = ["note", "stroke", "hit", "hits", "snare", "tap", "taps", "нот", "ноты", "нотки", "нотам", "нотами", "нотах", "нотк", "удар", "снейр", "снэр"]
        return words.all.indices.first { index in
            if words.at(index, ["ghost-note", "ghostnote", "гоуст", "гост-нот", "гостнот", "госты", "гостов", "гостами"]) { return true }
            if words.at(index, ["ghost", "призрачн", "гост"]), words.at(index + 1, strokes) { return true }
            // "Ghosts" alone, among drums or as an amount.
            return words.at(index, ["ghosts", "ghosting"]) && (words.has(drums) || words.before(index, no + more + less + ["add"], reach: 1))
        }
    }

    private static func ghosts(_ words: Words, _ index: Int, _ wish: Wish, other: Int?) -> Ghosts? {
        func said(_ stems: [String]) -> Bool { words.before(index, stems) || words.after(index, stems) }
        let many = said(more), few = words.before(index, less) || words.after(index, ["less", "меньше", "поменьше"]), excess = words.before(index, excess)
        if wish == .refused { return many && (excess || words.before(index, negation)) ? .few : Ghosts.none }
        // Their loudness is the hand's, not a setting.
        if words.has(["quieter", "softer", "louder", "тише", "потише", "громче", "погромче", "мягче"]) { return nil }
        if let percent = words.percent(index, not: other.map { [$0] } ?? []), (0...100).contains(percent) { return .amount(percent / 100) }
        if words.has(enough) || excess && few || said(["мало", "маловато"]) { return .many }
        return many ? excess ? .few : .many : few || excess ? .few : .some
    }

    private static func swing(_ words: Words, _ index: Int, _ wish: Wish, going: Wish?, other: Int?) -> Swing? {
        let many = words.before(index, more + ["harder", "сильн"]) || words.after(index, ["больше", "побольше"], reach: 1), excess = words.before(index, excess)
        if wish == .refused { return many && (excess || words.before(index, negation)) ? .less : .straight }
        // A bare number beside "swing" is a tempo.
        if let percent = words.percent(index, not: other.map { [$0] } ?? []), (50...75).contains(percent) { return .ratio(percent / 100) }
        if words.before(index, ["less", "меньше", "поменьше"]) || many && excess { return .less }
        if many { return .more }
        if words.before(index, ["little", "slight", "touch", "bit", "немного", "чуть", "слегка"]) { return .slight }
        if going == .refused { return .straight }
        // "Swing on the hats", "add swing", «со свингом»; "swing jazz" and "a swing ballad" are kinds of music.
        if words.at(index + 1, ["jazz", "ballad", "band", "track", "song", "tune", "music", "era", "dance", "style", "house", "джаз", "баллад", "бэнд", "музык", "стил"]) { return nil }
        let asks = words.at(index, ["swung", "свингов", "свингу"]) || words.at(index + 1, ["on", "it", "the", "на"])
            || words.before(index, ["add", "with", "want", "give", "put", "make", "need", "apply", "добав", "дай", "сделай", "хочу", "нужен", "со", "с"])
        return asks || going == .asked ? .some : nil
    }

    /// "Straight sixteenths", «ровный бит»; "straight-ahead" is a kind of jazz.
    private static func straightWord(_ words: Words) -> Int? {
        guard let index = words.all.indices.first(where: { words.all[$0] == "straight" || words.at($0, ["ровн"]) }),
              !words.at(index + 1, ["ahead", "up", "to", "from", "into", "out", "after", "bass", "бас", "звук", "голос", "громк"]) else { return nil }
        return words.all[index] == "straight" || words.all.contains { word in ["бит", "ритм", "барабан", "играй", "играть", "грув", "шестнадцат", "восьм", "хэт", "хет"].contains { word.hasPrefix($0) } } ? index : nil
    }

    /// The snare ahead of the beat or behind it. "Late night lofi with a soft snare", "early 90s", «снейр вступает позже» and "push the snare up"
    /// say nothing about its place.
    private static func snareMove(_ words: Words) -> (milliseconds: Double, isShift: Bool)? {
        guard let snare = words.first(snare), !words.at(snare + 1, ["roll", "rolls", "fill", "build", "дроб", "сбив"]),
              !words.has(["mix", "микс", "louder", "volume", "up", "громк", "громч", "come", "coming", "enter", "start", "begin", "вступ", "входит", "появ", "начин", "начн", "верни", "вернуть"]) else { return nil }
        let articles: Set<String> = ["the", "a", "an", "my", "our", "slightly", "little", "bit", "чуть", "немного", "барабан", "барабана"]
        func between(_ index: Int) -> Int { (min(index, snare) + 1..<max(index, snare)).filter { !articles.contains(words.all[$0]) }.count }
        /// Near the snare, and not what a night or a decade is called.
        func fits(_ index: Int) -> Bool {
            let next = words.all.indices.contains(index + 1) ? words.all[index + 1] : ""
            if words.at(index, ["late", "early", "lazy", "поздн", "ленив"]), next.first?.isNumber == true && !next.hasSuffix("ms") && !words.at(index + 2, ["ms", "мс"])
                || ["night", "evening", "summer", "afternoon", "morning", "sunday", "days", "hour", "ночь", "ночн", "вечер", "утро", "утр"].contains(where: { next.hasPrefix($0) }) { return false }
            if words.at(index, ["push", "rush", "drag"]), ["into", "through", "to"].contains(next) { return false }
            return between(index) <= (index > snare ? 4 : 1)
        }
        // "Laid back", "pull the snare back".
        let back = words.all.indices.first { place in
            words.all[place] == "back" && (0..<place).contains { words.at($0, ["laid", "lay", "lays", "lean", "pull", "sit", "sits", "push"]) } && (words.at(place - 1, ["laid"]) || between(place) <= 1)
        } ?? words.first(["laid-back", "laidback"]).flatMap { between($0) <= 1 ? $0 : nil }
        let late = back ?? words.all.indices.first { words.at($0, behind) && fits($0) }
        let early = back != nil ? nil : words.all.indices.first { words.at($0, ahead) && fits($0) }
        guard (late == nil) != (early == nil), let place = late ?? early else {
            // "The snare on the grid".
            return late == nil && early == nil && words.has(["grid", "сетк"]) && wish(words, snare) == .asked ? (0, false) : nil
        }
        let written = words.all.indices.compactMap { index -> Double? in
            if words.at(index + 1, ["ms", "мс", "millisec", "миллисек"]) { return Double(words.all[index].filter { !"+-".contains($0) }) }
            return ["ms", "мс"].first { words.all[index].hasSuffix($0) }.flatMap { Double(words.all[index].dropLast($0.count).filter { !"+-".contains($0) }) }
        }.first
        let way: Double = late != nil ? 1 : -1, denied = words.before(place, negation + no) || words.before(snare, negation + no, reach: 4), excess = words.before(place, excess)
        func size(_ usual: Double) -> Double { min(30, written ?? (words.has(slightly) ? 8 : words.has(strongly) ? 24 : usual)) }
        if words.has(enough) { return (way * (written ?? 10), true) }
        if excess { return denied ? (way * 8, false) : (-way * (written ?? 10), true) }
        return (denied ? 0 : way * size(15), false)
    }

    // MARK: Applying

    /// `touch` with what the words say. `automatic`: the ghosts the style plays by itself; `written`: the swing the drums have now.
    func applied(to touch: DrumTouch, automatic: Double?, written: Double?) -> DrumTouch {
        var result = touch
        if let ghosts {
            let now = touch.ghosts ?? 0
            result.ghosts = switch ghosts {
            case .none: 0
            case .few: automatic == nil && now > 0 && now <= 0.3 ? now / 2 : min(0.3, automatic ?? 0.3)
            case .some: max(0.6, automatic ?? 0, now)
            case .many: max(0.9, now)
            case .amount(let value): value
            }
        }
        if let swing {
            // Sixteenths swing from 0.6; a triplet groove goes on from where it stands.
            let now = touch.swing ?? written ?? 0.5
            let ratio: Double = switch swing {
            case .straight: 0.5
            case .ratio(let value): value
            case .slight: 0.56
            case .some: now >= 0.58 ? now : 0.6
            case .more: max(0.6, now + 0.05)
            case .less: max(0.5, min(0.56, now - 0.05))
            }
            result.swing = min(0.75, max(0.5, (ratio * 100).rounded() / 100))
        }
        if movesSnare { result.snareOffset = min(30, max(-30, snareOffset ?? (touch.snareOffset ?? 0) + (snareShift ?? 0))) }
        return result
    }
}

extension DrumTouch {
    /// How many ghost strokes a player of the style plays on this kit; nil where a machine plays, or nothing.
    static func automatic(words: String, genre: BeatPreset.Genre?, in project: Project) -> Double? {
        guard let drums = project.tracks.first(where: { $0.role == .drums }), !drums.mute, let kit = drums.studioSound, kit != "kit-orchestral",
              AppMusic.patterns(of: drums, in: project).contains(where: { !$0.drums.isEmpty }) else { return nil }
        let text = SongEditParser.normalize(words)
        func has(_ keys: [String]) -> Bool { keys.contains { text.contains($0) } }
        let still = has(["ambient", "эмбиент", "амбиент", "meditat", "медитат", "sleep", "для сна", "drone", "дрон"])
        let quiet = still || has(["ballad", "баллад", "lullaby", "колыбельн", "calm", "спокойн", "new age", "нью-эйдж", "нью эйдж"])
        // Hands go on between the strokes: a dense net, thinner where the music is still.
        guard RecordedKits.isPlayedWithSticks(.kit(kit)) else { return quiet ? 0.6 : 0.8 }
        guard !RecordedKits.namesMachine(words), !has(["mpc", "drum machine", "драм-машин", "драм машин"]) else { return nil }
        // The words' style where the beat's genre has no drummer ("half-time rock" on a beat of trap); then live drums in any style.
        let style = DrumPhrases.styles(words: words, genre: genre)?.first ?? DrumPhrases.styles(words: words, genre: RulesBackingComposer.genre(for: words))?.first ?? ([.lofi, .boomBap].contains(genre) ? "programmed" : genre == .world ? "world" : DrumPhrases.asksForLiveDrums(words) || has(["live percussion", "живая перкусс", "живой перкусс"]) ? "live" : nil)
        guard let style else { return nil }
        // A one drop, a half-time beat and quiet music live from their rests.
        if style == "reggae" || still { return 0.15 }
        if has(["half-time", "half time", "halftime", "халф-тайм", "халфтайм", "хаф-тайм", "полтайма"]) { return 0.25 }
        if kit == "kit-brushes" { return 0.3 }
        if quiet { return 0.25 }
        return switch style {
        case "funk", "soul", "gospel", "neworleans": 0.55
        case "hiphop", "jazz", "afrobeat", "latin", "afrocuban", "blues": 0.5
        case "programmed": 0.3
        case "punk": 0.2
        default: 0.45
        }
    }

    /// The touch of a song the app has just written: the style's ghosts, then what the words say.
    static func give(to project: inout Project, words: String, genre: BeatPreset.Genre?) {
        let automatic = automatic(words: words, genre: genre, in: project)
        project.drumTouch = DrumTouchWords(words).applied(to: DrumTouch(ghosts: automatic), automatic: automatic, written: writtenSwing(of: project)).stored
    }

    /// The words for an open song ("add ghost notes", «снейр чуть назад») change its touch; false when they say nothing of it.
    @discardableResult
    static func change(_ project: inout Project, words: String) -> Bool {
        let wish = DrumTouchWords(words)
        guard !wish.isEmpty else { return false }
        project.drumTouch = wish.applied(to: project.drumTouch ?? DrumTouch(), automatic: nil, written: writtenSwing(of: project)).stored
        return true
    }
}

extension AppMusic {
    /// The ghosts are the app's choice: it leaves strokes the musician played or programmed alone. An amount the musician sets is for all of them.
    static func choseGhosts(_ project: Project) -> Bool { project.drumTouch?.ghosts != nil && (project.appMusic ?? []).contains(ghosts(project)) }

    /// The drum patterns the app's ghosts leave alone: what the musician played, or programmed one stroke after another. A pattern of the beat
    /// library (`template`) and one the app wrote (`beats`) are not theirs.
    static func ownBeats(_ project: Project) -> Set<UUID> {
        choseGhosts(project) ? programmedBeats(project) : []
    }

    /// The drum patterns the musician played or programmed.
    static func programmedBeats(_ project: Project) -> Set<UUID> {
        guard let drums = project.tracks.first(where: { $0.role == .drums }) else { return [] }
        let known = Set(project.appMusic ?? [])
        return Set(patterns(of: drums, in: project).filter { pattern in
            !pattern.drums.isEmpty && (pattern.drums.contains { $0.take != nil } || pattern.template == nil && !known.contains(beats(pattern)))
        }.map(\.id))
    }

    static func ghosts(_ project: Project) -> Int { hash([5, project.drumTouch?.ghosts.map { Int(($0 * 1000).rounded()) } ?? -1]) }
}
