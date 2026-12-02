import AudioDSP
import Foundation

// MARK: - 60 · Letters to phones for the guide singer (group G, architect A11.7)
//
// Russian by rule (singing convention: vowels are not reduced): iotated vowels, palatalisation by ь and the soft
// vowels, final devoicing. English from a CMUdict subset (30,000 words, `Resources/Voice/en-lexicon.txt`, BSD),
// with letter-to-sound rules for words it lacks. The phones are `GrillaSing.h`'s set.

/// `LG_PH_*` of `GrillaSing.h`.
public enum SingPhoneCode: Int32, CaseIterable, Sendable {
    case sil = 0, a, e, i, o, u, y, ae, ah, ax, er, ih, uh, ao
    case p, b, t, d, k, g, f, v, s, z, sh, zh, h, ch, ts, sch, m, n, ng, l, r, j, w, th, dh, jh
    public var isVowel: Bool { rawValue >= SingPhoneCode.a.rawValue && rawValue <= SingPhoneCode.ao.rawValue }
}

public struct SungPhone: Equatable, Sendable, CustomStringConvertible {
    public enum Role: Int32, Sendable { case onset = 0, nucleus = 1, coda = 2 }
    public var code: SingPhoneCode
    public var soft: Bool
    public var role: Role
    public init(_ code: SingPhoneCode, soft: Bool = false, role: Role) { self.code = code; self.soft = soft; self.role = role }
    public var description: String { "\(code)\(soft ? "'" : "")" }
    public var kernel: LGSingPhone { LGSingPhone(phone: code.rawValue, soft: soft ? 1 : 0, role: role.rawValue) }
}

/// A syllable to sing on one note: its phones, or a melisma (the previous vowel held).
public struct SungSyllable: Equatable, Sendable {
    public var phones: [SungPhone]
    public var melisma: Bool { phones.isEmpty }
    public init(phones: [SungPhone]) { self.phones = phones }
    public static let hold = SungSyllable(phones: [])
}

/// The English lexicon: "word PH PH …" lines (CMUdict symbols with stress digits).
public struct EnglishLexicon: Sendable {
    let entries: [String: [String]]
    public init(text: String) {
        var entries: [String: [String]] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix(";;;") {
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count >= 2 else { continue }
            entries[parts[0]] = Array(parts.dropFirst())
        }
        self.entries = entries
    }
    public var count: Int { entries.count }
    public func contains(_ word: String) -> Bool { entries[word.lowercased()] != nil }
    public func phones(_ word: String) -> [String]? { entries[word.lowercased()] }
}

public enum G2P {
    /// The language a line is written in: Cyrillic is Russian, Latin is English; nil for anything else
    /// (the guide then sings "oo": "The guide can't sing this language yet").
    public static func language(of text: String) -> VoiceLanguage? {
        var cyrillic = 0, latin = 0, other = 0
        for scalar in text.unicodeScalars where CharacterSet.letters.contains(scalar) {
            switch scalar.value {
            case 0x0400...0x04FF: cyrillic += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: other += 1
            }
        }
        if cyrillic == 0 && latin == 0 { return nil }
        if other > (cyrillic + latin) { return nil }
        return cyrillic >= latin ? .ru : .en
    }

    /// The syllables of a lyric as the notes carry them (`NoteEvent.syllable`): "лю-" "бовь", "to-" "night",
    /// "_" for a melisma. A trailing hyphen joins the next syllable into one word.
    public static func syllables(_ pieces: [String], lexicon: EnglishLexicon?) -> [SungSyllable] {
        var result: [SungSyllable] = []
        var word: [String] = []
        func flush() {
            guard !word.isEmpty else { return }
            let text = word.joined()
            let count = word.count
            let sung = language(of: text) == .en ? english(text, syllables: count, lexicon: lexicon) : russian(text, syllables: count)
            result += sung
            word = []
        }
        for piece in pieces {
            let trimmed = piece.trimmingCharacters(in: .whitespaces)
            if trimmed == "_" || trimmed == "-" || trimmed.isEmpty { flush(); result.append(.hold); continue }
            if trimmed.hasSuffix("-") { word.append(String(trimmed.dropLast())); continue }
            word.append(trimmed)
            flush()
        }
        flush()
        return result
    }

    // MARK: Russian

    static let ruVowels: [Character: SingPhoneCode] = ["а": .a, "о": .o, "у": .u, "ы": .y, "э": .e, "и": .i, "е": .e, "ё": .o, "ю": .u, "я": .a]
    static let iotated: Set<Character> = ["е", "ё", "ю", "я"]
    static let softening: Set<Character> = ["е", "ё", "ю", "я", "и", "ь"]
    static let ruConsonants: [Character: SingPhoneCode] = [
        "б": .b, "в": .v, "г": .g, "д": .d, "ж": .zh, "з": .z, "й": .j, "к": .k, "л": .l, "м": .m, "н": .n, "п": .p, "р": .r,
        "с": .s, "т": .t, "ф": .f, "х": .h, "ц": .ts, "ч": .ch, "ш": .sh, "щ": .sch,
    ]
    static let devoiced: [SingPhoneCode: SingPhoneCode] = [.b: .p, .v: .f, .g: .k, .d: .t, .zh: .sh, .z: .s]
    /// Always hard (ж ш ц) or always soft (ч щ й).
    static let alwaysHard: Set<SingPhoneCode> = [.zh, .sh, .ts]
    static let alwaysSoft: Set<SingPhoneCode> = [.ch, .sch, .j]

    /// Phones of a Russian word, split into `syllables` sung syllables (vowel nuclei; consonants between vowels
    /// go to the next syllable's onset, except a sonorant before another consonant, which closes the previous).
    public static func russian(_ word: String, syllables: Int = 0) -> [SungSyllable] {
        let letters = Array(word.lowercased().filter { $0.isLetter })
        var phones: [(code: SingPhoneCode, soft: Bool)] = []
        for (index, letter) in letters.enumerated() {
            let previous: Character? = index > 0 ? letters[index - 1] : nil
            let next: Character? = index + 1 < letters.count ? letters[index + 1] : nil
            if let vowel = ruVowels[letter] {
                let afterVowelOrStart = previous == nil || ruVowels[previous!] != nil || previous == "ь" || previous == "ъ"
                if iotated.contains(letter), afterVowelOrStart { phones.append((.j, true)) }
                phones.append((vowel, false))
            } else if var consonant = ruConsonants[letter] {
                var soft = next.map { softening.contains($0) } ?? false
                if alwaysHard.contains(consonant) { soft = false }
                if alwaysSoft.contains(consonant) { soft = true }
                // Final devoicing: a voiced obstruent at the end of the word (before a final ь too).
                let last = next == nil || (next == "ь" && index + 2 == letters.count)
                if last, let voiceless = devoiced[consonant] { consonant = voiceless }
                phones.append((consonant, soft))
            }
            // ь and ъ only change their neighbours.
        }
        // Right to left: regressive devoicing before a voiceless obstruent («ло(ш)ка», «подъе(ст)»), and a dental
        // softened before a soft dental («жи(з')нь»).
        let voiceless: Set<SingPhoneCode> = Set(devoiced.values).union([.ts, .ch, .sch, .h])
        let dentals: Set<SingPhoneCode> = [.s, .z, .t, .d, .n]
        for index in stride(from: phones.count - 2, through: 0, by: -1) where !phones[index].code.isVowel && !phones[index + 1].code.isVowel {
            let following = phones[index + 1]
            if voiceless.contains(following.code), let plain = devoiced[phones[index].code] { phones[index].code = plain }
            if dentals.contains(phones[index].code), following.soft, [.n, .t, .d, .s, .z, .l].contains(following.code) { phones[index].soft = true }
        }
        return split(phones, into: syllables)
    }

    static let sonorants: Set<SingPhoneCode> = [.m, .n, .ng, .l, .r, .j, .w]

    /// Splits a phone string into syllables at the vowels.
    static func split(_ phones: [(code: SingPhoneCode, soft: Bool)], into wanted: Int) -> [SungSyllable] {
        let nuclei = phones.indices.filter { phones[$0].code.isVowel }
        guard !nuclei.isEmpty else {
            // No vowel ("вь", "мм"): hum on the consonants.
            return [SungSyllable(phones: phones.map { SungPhone($0.code, soft: $0.soft, role: .coda) })]
        }
        var syllables: [SungSyllable] = []
        var start = 0
        for (n, nucleus) in nuclei.enumerated() {
            var end = phones.count
            if n + 1 < nuclei.count {
                let following = nuclei[n + 1]
                let between = following - nucleus - 1
                // One consonant goes to the next onset; in a cluster a sonorant first closes this syllable.
                var cut = nucleus + 1
                if between >= 2, sonorants.contains(phones[nucleus + 1].code) { cut = nucleus + 2 }
                // A separating ъ/ь: the iotation starts the next syllable, the consonants before it close this one.
                if between >= 2, phones[following - 1].code == .j { cut = following - 1 }
                end = cut
            }
            var sung: [SungPhone] = []
            for index in start..<end {
                let role: SungPhone.Role = index < nucleus ? .onset : index == nucleus ? .nucleus : .coda
                sung.append(SungPhone(phones[index].code, soft: phones[index].soft, role: role))
            }
            syllables.append(SungSyllable(phones: sung))
            start = end
        }
        return fit(syllables, to: wanted)
    }

    /// Matches the syllable count to the notes: extra sung syllables merge into the last note's syllable (its
    /// vowels become codas of a diphthong-like glide), missing ones hold the last vowel.
    static func fit(_ syllables: [SungSyllable], to wanted: Int) -> [SungSyllable] {
        guard wanted > 0, wanted != syllables.count else { return syllables }
        if syllables.count < wanted { return syllables + Array(repeating: .hold, count: wanted - syllables.count) }
        var kept = Array(syllables.prefix(wanted))
        let rest = syllables.dropFirst(wanted).flatMap { $0.phones.map { SungPhone($0.code, soft: $0.soft, role: .coda) } }
        kept[wanted - 1].phones += rest
        return kept
    }

    // MARK: English

    static let arpabet: [String: SingPhoneCode] = [
        "AA": .a, "AE": .ae, "AH": .ah, "AO": .ao, "EH": .e, "ER": .er, "IH": .ih, "IY": .i, "UH": .uh, "UW": .u,
        "B": .b, "CH": .ch, "D": .d, "DH": .dh, "F": .f, "G": .g, "HH": .h, "JH": .jh, "K": .k, "L": .l, "M": .m, "N": .n,
        "NG": .ng, "P": .p, "R": .r, "S": .s, "SH": .sh, "T": .t, "TH": .th, "V": .v, "W": .w, "Y": .j, "Z": .z, "ZH": .zh,
    ]
    /// Diphthongs: the nucleus vowel and its glide.
    static let diphthongs: [String: (SingPhoneCode, SingPhoneCode)] = ["AY": (.a, .j), "AW": (.a, .w), "EY": (.e, .j), "OW": (.o, .w), "OY": (.ao, .j)]

    public static func english(_ word: String, syllables: Int = 0, lexicon: EnglishLexicon?) -> [SungSyllable] {
        let clean = word.lowercased().filter { $0.isLetter || $0 == "'" }
        let symbols = lexicon?.phones(clean) ?? letterToSound(clean)
        var phones: [(code: SingPhoneCode, soft: Bool)] = []
        for symbol in symbols {
            let bare = symbol.filter { $0.isLetter }
            if let pair = diphthongs[bare] { phones.append((pair.0, false)); phones.append((pair.1, false)); continue }
            if bare == "AH", symbol.hasSuffix("0") { phones.append((.ax, false)); continue }
            if let code = arpabet[bare] { phones.append((code, false)) }
        }
        // A glide right after its vowel is part of the nucleus' syllable, never the next onset.
        return splitEnglish(phones, into: syllables)
    }

    static func splitEnglish(_ phones: [(code: SingPhoneCode, soft: Bool)], into wanted: Int) -> [SungSyllable] {
        var marked = phones
        // Offglides of diphthongs (a vowel followed by j/w then a consonant or the end) stay as codas.
        for index in marked.indices.dropFirst() where (marked[index].code == .j || marked[index].code == .w) && marked[index - 1].code.isVowel {
            if index + 1 >= marked.count || !marked[index + 1].code.isVowel { marked[index].soft = false }
        }
        return split(marked, into: wanted)
    }

    /// Letter-to-sound fallback for words the lexicon lacks (simple English rules; editable syllables cover
    /// what they get wrong).
    static func letterToSound(_ word: String) -> [String] {
        let letters = Array(word)
        var out: [String] = []
        var i = 0
        let vowels: Set<Character> = ["a", "e", "i", "o", "u", "y"]
        func magicE(_ at: Int) -> Bool { at + 2 == letters.count - 1 && letters.last == "e" && !vowels.contains(letters[at + 1]) }
        while i < letters.count {
            let c = letters[i]
            let next: Character? = i + 1 < letters.count ? letters[i + 1] : nil
            let pair = next.map { String([c, $0]) } ?? ""
            switch pair {
            case "sh": out.append("SH"); i += 2; continue
            case "ch": out.append("CH"); i += 2; continue
            case "th": out.append("TH"); i += 2; continue
            case "ng": out.append("NG"); i += 2; continue
            case "ck": out.append("K"); i += 2; continue
            case "ph": out.append("F"); i += 2; continue
            case "ee", "ea": out.append("IY1"); i += 2; continue
            case "oo": out.append("UW1"); i += 2; continue
            case "ou", "ow": out.append("AW1"); i += 2; continue
            case "ai", "ay": out.append("EY1"); i += 2; continue
            case "oa": out.append("OW1"); i += 2; continue
            default: break
            }
            switch c {
            case "a": out.append(magicE(i) ? "EY1" : "AE1")
            case "e": if !(i == letters.count - 1 && out.count > 1) { out.append("EH1") }
            case "i": out.append(magicE(i) ? "AY1" : "IH1")
            case "o": out.append(magicE(i) ? "OW1" : "AA1")
            case "u": out.append(magicE(i) ? "UW1" : "AH1")
            case "y": out.append(i == 0 ? "Y" : (i == letters.count - 1 ? "IY0" : "IH1"))
            case "c": out.append(next.map { "eiy".contains($0) } == true ? "S" : "K")
            case "g": out.append(next.map { "eiy".contains($0) } == true && i > 0 ? "JH" : "G")
            case "j": out.append("JH")
            case "q": out.append("K"); out.append("W"); if next == "u" { i += 1 }
            case "x": out.append("K"); out.append("S")
            case "w": out.append("W")
            case "h": out.append("HH")
            case "'": break
            default:
                let upper = String(c).uppercased()
                if arpabet[upper] != nil { out.append(upper) }
            }
            i += 1
        }
        return out
    }
}
