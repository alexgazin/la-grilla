import Foundation

// MARK: - 84 · The form a request writes in words
//
// "16 bars, piano", «две минуты, рок», "three parts", "no intro", "verse chorus verse chorus bridge chorus" and "one chord every two bars" were read by
// nobody: every new song had the style's own form. The parts of the plan (the composer's or an answer's) are now chosen, repeated and cut to it.
struct AskedForm: Equatable {
    var bars: Int?, seconds: Double?, count: Int?, barsPerChord: Int?
    var order: [StyleHarmony.PartKind] = []
    var noIntro = false, noOutro = false, noBridge = false, bridge = false
    var isEmpty: Bool { self == AskedForm() }

    private static let numbers = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "twelve": 12, "sixteen": 16, 
                                  "один": 1, "одна": 1, "одну": 1, "два": 2, "две": 2, "двух": 2, "три": 3, "трех": 3, "четыре": 4, "четырех": 4, "пять": 5, "пяти": 5, "шесть": 6, "восемь": 8, "шестнадцать": 16]
    private static let number = #"(\d{1,3}|one|two|three|four|five|six|eight|twelve|sixteen|один|одн[ау]|два|две|двух|три|трех|четыре|четырех|пять|пяти|шесть|восемь|шестнадцать)"#
    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }
    /// "First 4 bars", "from bar 8", "16 bars of intro" and "every two bars" are no length of the song.
    private static let length = pattern(#"(?<!\p{L})(?<!(?:first|after|last|every|next|from|until|each|перв\p{L}{2}|после|последни\p{L}|кажды\p{L}|через|intro|verse|chorus|bridge|outro|соло|solo|куплет|припев|интро) )"#
        + number + #"[\s-]*(?:bars?|measures?|такт\p{L}*)(?!\p{L})(?!\s*(?:of |для |на )?(?:the |a )?(?:intro|outro|solo|drums?|break|fill|each|per|build|silence|bass|verse|chorus|вступлен|интро|соло|на аккорд|тишин|бас|барабан|куплет|припев))"#)
    private static let time = pattern(#"(?<!\p{L})(?<!(?:after|first|last|через|после|первые|every|within) )(?:"# + number + #"[\s-]*)?(minutes?|mins?|минут[ауы]?|мин|seconds?|secs?|секунд[ауы]?|сек)(?!\p{L})"#)
    private static let clock = pattern(#"(?<![\d:/])(\d):([0-5]\d)(?![\d:]|\s*[ap]m\b)"#)
    private static let parts = pattern(#"(?<!\p{L})(?:"# + number + #"\s+(?:\p{L}+\s+)?(?:parts|sections|част(?:и|ей|ями))|(one|single)[\s-](?:part|section))(?!\p{L})"#)
    private static let perChord = pattern(#"(?:one\s+chord\s+(?:every|per|for|each)\s+|(?:chords?\s+)?chang\p{L}*\s+(?:chords?\s+)?every\s+|один\s+аккорд\s+(?:на|в|кажды\p{L})\s+|аккорд\p{L}*\s+меня\p{L}+\s+(?:раз\s+в|кажды\p{L})\s+)(?:"# + number + #"[\s-]*)?(?:bars?|measures?|такт\p{L}*)"#)
    private static let named = pattern(#"(?<!\p{L})(intro|verse|pre-?chorus|chorus|bridge|solo|outro|break|интро|вступление|куплет|предприпев|припев|бридж|соло|аутро|концовка|брейк)(?!\p{L})"#)

    init() {}
    init(_ words: String) {
        let text = words.lowercased().replacingOccurrences(of: "ё", with: "е")
        func matches(_ expression: NSRegularExpression) -> [[String?]] {
            expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
                (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
            }
        }
        func value(_ word: String?) -> Int? { word.flatMap { Int($0) ?? Self.numbers[$0] } }
        // A part by part form ("verse 8 bars, chorus 8 bars") is the arranger's.
        let lengths = matches(Self.length)
        if lengths.count == 1, let bars = value(lengths[0][1]), (2...128).contains(bars), !(bars == 12 && ["blues", "блюз"].contains(where: text.contains)) { self.bars = bars }
        if bars == nil {
            if let match = matches(Self.clock).first, let minutes = value(match[1]), let rest = value(match[2]), minutes * 60 + rest >= 10, minutes < 8 { seconds = Double(minutes * 60 + rest) }
            let times = matches(Self.time).filter { $0[1] != nil || $0[2]?.hasPrefix("минут") == true }
            if times.count == 1, let unit = times[0][2] {
                let amount = Double(value(times[0][1]) ?? 1) * (unit.hasPrefix("s") || unit.hasPrefix("с") ? 1 : 60)
                if (5...600).contains(amount) { seconds = amount }
            }
        }
        if let match = matches(Self.parts).first, let count = value(match[1] ?? match[2] ?? "one"), (1...8).contains(count) { self.count = count }
        if let match = matches(Self.perChord).first { let bars = value(match[1]) ?? 1; if (1...8).contains(bars) { barsPerChord = bars } }
        order = Self.order(in: text)
        noIntro = ["no intro", "without an intro", "without intro", "без вступления", "без интро", "skip the intro"].contains(where: text.contains)
        noOutro = ["no outro", "without an outro", "without outro", "без аутро", "без концовки"].contains(where: text.contains)
        if order.first == .intro { noIntro = false }
        noBridge = ["no bridge", "without a bridge", "without bridge", "без бриджа"].contains(where: text.contains)
        bridge = !noBridge && ["with a bridge", "with bridge", "с бриджем"].contains(where: text.contains)
    }

    /// Three or more part names in a row ("verse chorus verse chorus bridge chorus", «куплет, припев, куплет»).
    private static func order(in text: String) -> [StyleHarmony.PartKind] {
        let source = text as NSString
        var best: [String] = [], run: [String] = [], end = 0
        for match in named.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let between = match.range.location >= end ? source.substring(with: NSRange(location: end, length: match.range.location - end)) : ""
            if !run.isEmpty, between.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) || $0 == ":" }), !["and", "и", "then", "потом"].contains(between.trimmingCharacters(in: .whitespacesAndNewlines)) { run = [] }
            run.append(source.substring(with: match.range)); end = NSMaxRange(match.range)
            if run.count > best.count { best = run }
        }
        return best.count >= 3 && Set(best).count > 1 ? best.map(StyleHarmony.kind(of:)) : []
    }

    /// The plan's parts in the form the words write; `limit` parts and `most` bars at most.
    func fitted(_ parts: [BackingPlan.Part], bpm: Double, limit: Int, most: Int) -> [BackingPlan.Part] {
        guard !isEmpty, !parts.isEmpty else { return parts }
        var result = parts
        func kind(_ part: BackingPlan.Part) -> StyleHarmony.PartKind { StyleHarmony.kind(of: part.name) }
        if noIntro, result.count > 1, kind(result[0]) == .intro { result.removeFirst() }
        if noOutro, result.count > 1, kind(result[result.count - 1]) == .outro { result.removeLast() }
        func isBridge(_ part: BackingPlan.Part) -> Bool { part.name.lowercased().hasPrefix("bridge") }
        if noBridge, result.contains(where: { !isBridge($0) }) { result.removeAll(where: isBridge) }
        if bridge, !result.contains(where: isBridge), let place = result.lastIndex(where: { ![.intro, .verse, .chorus, .outro].contains(kind($0)) || $0.name.lowercased().hasPrefix("solo") }) { result[place].name = "Bridge" }
        if !order.isEmpty {
            var seen: [StyleHarmony.PartKind: Int] = [:]
            result = order.prefix(limit).map { wanted in
                let own = parts.filter { kind($0) == wanted }, turn = seen[wanted, default: 0]; seen[wanted] = turn + 1
                var part = own.isEmpty ? parts.first { kind($0) == (wanted == .chorus ? .bridge : .verse) } ?? parts[min(1, parts.count - 1)] : own[min(turn, own.count - 1)]
                part.name = Self.name(wanted) + (turn > 0 && wanted != .chorus ? " \(turn + 1)" : "")
                if own.isEmpty { part.energy = wanted == .chorus ? SectionEnergy.dense.rawValue : [.intro, .outro, .bridge].contains(wanted) ? SectionEnergy.calm.rawValue : part.energy }
                return part
            }
        }
        // The parts a short song keeps first: a verse, a chorus, then what is new in it.
        func chosen(_ stop: ([Int]) -> Bool) -> [Int] {
            let kinds = result.map(kind)
            var ranked = [kinds.firstIndex(of: .verse), kinds.firstIndex(of: .chorus)].compactMap { $0 }
            ranked += result.indices.filter { !ranked.contains($0) && ![.intro, .outro].contains(kinds[$0]) }
            ranked += result.indices.filter { !ranked.contains($0) }
            var kept: [Int] = []
            for index in ranked where !stop(kept) { kept.append(index) }
            return kept.sorted()
        }
        if let count, order.isEmpty {
            if result.count > count { result = chosen { $0.count >= count }.map { result[$0] } }
            result = Self.longer(result, limit: limit) { $0.count >= count }
        }
        let target = bars ?? seconds.map { max(2, Int(($0 * bpm / 240 / 4).rounded()) * 4) }
        if let target {
            let total = min(target, most)
            func sum(_ list: [BackingPlan.Part]) -> Int { list.reduce(0) { $0 + $1.bars } }
            if sum(result) > total {
                if order.isEmpty, count == nil { let from = result; result = chosen { $0.reduce(0) { $0 + from[$1].bars } >= total }.map { from[$0] } }
                // What is over goes from the longest part, four bars at a time while they can.
                while sum(result) > total, let index = result.indices.max(by: { result[$0].bars < result[$1].bars }), result[index].bars > 1 {
                    result[index].bars -= min(sum(result) - total, result[index].bars > 4 ? 4 : 1)
                }
            } else {
                if count == nil, order.isEmpty { result = Self.longer(result, limit: limit) { sum($0) >= total } }
                while sum(result) > total, let last = result.indices.last(where: { result[$0].bars > 1 && ![.intro, .outro].contains(kind(result[$0])) }) { result[last].bars -= min(sum(result) - total, result[last].bars - 1) }
                while sum(result) < total, let index = result.indices.min(by: { result[$0].bars < result[$1].bars }), result[index].bars < 16 { result[index].bars += min(total - sum(result), 4, 16 - result[index].bars) }
            }
        }
        if let each = barsPerChord {
            for index in result.indices {
                var symbols: [String] = []
                for step in result[index].chords where step.symbol != symbols.last { symbols.append(step.symbol) }
                guard !symbols.isEmpty else { continue }
                let slots = max(1, (result[index].bars + each - 1) / each)
                result[index].chords = (0..<slots).map { .init(symbol: symbols[$0 % symbols.count], beats: min(each, result[index].bars - $0 * each) * 4) }
            }
        }
        for index in result.indices { result[index].chords = Self.covering(result[index].chords, bars: result[index].bars) }
        return result
    }

    /// The song again from its first full part, before an ending, until `enough`.
    private static func longer(_ parts: [BackingPlan.Part], limit: Int, enough: ([BackingPlan.Part]) -> Bool) -> [BackingPlan.Part] {
        var result = parts
        let again = parts.filter { ![.intro, .outro].contains(StyleHarmony.kind(of: $0.name)) }, source = again.isEmpty ? parts : again
        var turn = 0
        while result.count < limit, !enough(result) {
            let ends = result.count > 1 && StyleHarmony.kind(of: result[result.count - 1].name) == .outro
            result.insert(source[turn % source.count], at: result.count - (ends ? 1 : 0)); turn += 1
        }
        return result
    }

    /// Chords no longer than the part.
    private static func covering(_ chords: [BackingPlan.ChordStep], bars: Int) -> [BackingPlan.ChordStep] {
        var left = bars * 4, result: [BackingPlan.ChordStep] = []
        for step in chords where left > 0 { result.append(.init(symbol: step.symbol, beats: min(left, step.beats))); left -= step.beats }
        return result
    }

    private static func name(_ kind: StyleHarmony.PartKind) -> String {
        switch kind {
        case .intro: "Intro"
        case .chorus: "Chorus"
        case .bridge: "Bridge"
        case .outro: "Outro"
        default: "Verse"
        }
    }
}
