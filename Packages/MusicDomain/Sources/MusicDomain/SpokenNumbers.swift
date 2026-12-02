import Foundation

/// 60 · Voice 2.0 (group G, architect A11.3): numbers as people say them, in Russian and English, turned into
/// digits before the phrase parsers read the words: «девяносто два» → "92", "ninety-two" → "92",
/// «сто двадцать восемь» → "128", "one hundred and twenty" → "120". Digits stay as they are. 0…999.
public enum SpokenNumbers {
    private static let units: [String: Int] = [
        "ноль": 0, "один": 1, "одна": 1, "одну": 1, "два": 2, "две": 2, "три": 3, "четыре": 4, "пять": 5, "шесть": 6,
        "семь": 7, "восемь": 8, "девять": 9, "десять": 10, "одиннадцать": 11, "двенадцать": 12, "тринадцать": 13,
        "четырнадцать": 14, "пятнадцать": 15, "шестнадцать": 16, "семнадцать": 17, "восемнадцать": 18, "девятнадцать": 19,
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "двадцать": 20, "тридцать": 30, "сорок": 40, "пятьдесят": 50, "шестьдесят": 60, "семьдесят": 70,
        "восемьдесят": 80, "девяносто": 90,
        "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let hundreds: [String: Int] = [
        "сто": 100, "двести": 200, "триста": 300, "четыреста": 400, "пятьсот": 500, "шестьсот": 600, "семьсот": 700,
        "восемьсот": 800, "девятьсот": 900,
    ]

    /// The value of one number word, for callers that read single words ("на два").
    public static func value(of word: String) -> Int? {
        let w = word.lowercased().replacingOccurrences(of: "ё", with: "е")
        return units[w] ?? tens[w] ?? hundreds[w] ?? Int(w)
    }

    /// Replaces every run of number words with its digits; everything else is kept (lower-cased words are not
    /// required: the words are matched case-insensitively and the rest of the text is left untouched).
    public static func normalize(_ text: String) -> String {
        // Hyphens join English tens and units ("ninety-two"); split them so the words read one by one.
        let spaced = text.replacingOccurrences(of: "-", with: " - ")
        let tokens = spaced.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var out: [String] = []
        var i = 0
        while i < tokens.count {
            if let (number, used) = readNumber(tokens, from: i) {
                out.append(String(number))
                i += used
            } else {
                out.append(tokens[i])
                i += 1
            }
        }
        return out.joined(separator: " ").replacingOccurrences(of: " - ", with: "-")
    }

    /// The first number in the text (spoken or digits), if any.
    public static func firstNumber(in text: String) -> Int? {
        for word in normalize(text).split(whereSeparator: { !$0.isNumber }) { if let n = Int(word) { return n } }
        return nil
    }

    private static func clean(_ token: String) -> (word: String, trailing: String) {
        var word = token.lowercased().replacingOccurrences(of: "ё", with: "е")
        var trailing = ""
        while let last = word.last, ".,!?;:".contains(last) { trailing = String(last) + trailing; word.removeLast() }
        return (word, trailing)
    }

    /// Reads "сто двадцать восемь", "one hundred and twenty", "ninety - two" starting at `start`.
    private static func readNumber(_ tokens: [String], from start: Int) -> (Int, Int)? {
        var total = 0, used = 0, matched = false
        var stage = 0 // 0: nothing, 1: hundreds read, 2: tens read, 3: units read
        var i = start
        while i < tokens.count {
            let (word, trailing) = clean(tokens[i])
            if word == "-" || ((word == "and" || word == "и") && matched && stage < 3) {
                // a joiner only counts when a number word follows
                if i + 1 < tokens.count, isNumberWord(clean(tokens[i + 1]).word) { i += 1; used += 1; continue }
                break
            }
            if let h = hundreds[word], stage == 0 { total += h; stage = 1 }
            else if word == "hundred", matched, stage >= 2 || (stage == 0 && total > 0), total < 10 { total *= 100; stage = 1 }
            else if let t = tens[word], stage <= 1 { total += t; stage = 2 }
            else if let u = units[word], stage <= 2, !(stage == 2 && u >= 10) {
                total += u; stage = 3
                // "one hundred": a unit followed by "hundred"
                if i + 1 < tokens.count, clean(tokens[i + 1]).word == "hundred", total < 10 { i += 1; used += 1; total *= 100; stage = 1 }
                // "one forty", "one twenty five" (tempo talk): a unit 1–2 before tens or a teen means hundreds.
                else if i + 1 < tokens.count, trailing.isEmpty, (1...2).contains(total), start == i,
                        let next = tens[clean(tokens[i + 1]).word] ?? units[clean(tokens[i + 1]).word].flatMap({ $0 >= 10 ? $0 : nil }) {
                    total = total * 100 + next; stage = next >= 20 ? 2 : 3; i += 1; used += 1
                }
            }
            else { break }
            matched = true
            used += 1
            i += 1
            if !trailing.isEmpty { break }
        }
        guard matched else { return nil }
        // Do not swallow a lone joiner at the end.
        return (total, used)
    }

    private static func isNumberWord(_ word: String) -> Bool {
        units[word] != nil || tens[word] != nil || hundreds[word] != nil || word == "hundred"
    }
}
