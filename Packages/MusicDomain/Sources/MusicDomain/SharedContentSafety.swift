import Foundation

// MARK: - 66 · What other people send: filter, block, report (App Review Guideline 1.2)
//
// La Grilla has no server for songs. A remix link carries the song itself, a portable project is a file, and the
// room nearby connects devices side by side after the host lets each one in. Words in them (a title, an author, part
// names, markers, lyrics, a name in the room) were written by someone else. So that text is filtered before it is
// shown, its author can be blocked on this device, and it can be reported to the developer's published contact.
// There are no accounts, so blocking works by the name the person chose; the app says so.

/// A small, on-device filter for words that came from someone else. It masks strong profanity and slurs in English
/// and Russian (first letter kept, the rest "*") and removes invisible direction and control characters that can
/// disguise a name. It is a floor, not a moderation service: reports reach the developer for the rest.
public enum SharedContentFilter {
    /// Words that are masked only when they are the whole word.
    static let exact: Set<String> = [
        "fag", "fags", "nigga", "niggas", "twat", "twats", "wank", "wanker", "wankers",
        "сука", "суки", "суку", "сукой", "сучка", "сучки", "сучара", "педик", "педики", "педика",
    ]
    /// Words that are masked when they start with one of these.
    static let prefixes: [String] = [
        "fuck", "motherfuck", "shit", "bullshit", "cunt", "bitch", "whore", "slut", "faggot", "nigger", "asshole", "dickhead",
        "хуй", "хуе", "хуя", "нахуй", "похуй", "охуе", "охуи", "нихуя", "бляд", "блят", "ебан", "ебат", "ебал", "ебло", "еблан",
        "ебуч", "ебну", "заеб", "наеб", "выеб", "отъеб", "уеб", "доеб", "поеб", "съеб", "мудак", "мудил", "пидор", "пидар",
        "гандон", "гондон", "залуп", "шлюх",
    ]
    /// Roots that are masked anywhere inside a word (no innocent word contains them).
    static let roots: [String] = ["fuck", "пизд", "бляд"]

    /// Invisible characters that reorder or hide text: bidirectional controls, zero-width marks, the BOM.
    static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x2069, 0xFEFF: return true
        default: return false
        }
    }

    /// The text without invisible marks and control characters (line breaks and tabs stay, for lyrics).
    public static func visible(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !isInvisible(scalar) {
            if scalar.properties.generalCategory == .control, scalar != "\n", scalar != "\t" { continue }
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// The form a word is compared in: lower case, "ё" as "е", and common digit and symbol stand-ins as letters.
    static func comparable(_ word: Substring) -> String {
        var result = ""
        for character in word.lowercased() {
            switch character {
            case "ё": result.append("е")
            case "0": result.append("o")
            case "1": result.append("i")
            case "3": result.append("e")
            case "4", "@": result.append("a")
            case "$", "5": result.append("s")
            default: result.append(character)
            }
        }
        return result
    }

    static func isObjectionable(word: Substring) -> Bool {
        let form = comparable(word)
        guard form.count >= 3 else { return false }
        if exact.contains(form) { return true }
        if prefixes.contains(where: { form.hasPrefix($0) }) { return true }
        return roots.contains { form.contains($0) }
    }

    /// The words of a text with their ranges: letters, digits and the stand-ins above.
    static func words(_ text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start: String.Index?
        for index in text.indices {
            let character = text[index]
            let inWord = character.isLetter || character.isNumber || character == "@" || character == "$"
            if inWord { if start == nil { start = index } }
            else if let begin = start { ranges.append(begin..<index); start = nil }
        }
        if let begin = start { ranges.append(begin..<text.endIndex) }
        return ranges
    }

    /// True when the text has a word the filter masks.
    public static func flags(_ text: String) -> Bool {
        let clean = visible(text)
        return words(clean).contains { isObjectionable(word: clean[$0]) }
    }

    /// The text as it is shown: invisible marks removed and masked words as "f***".
    public static func clean(_ text: String) -> String {
        let source = visible(text)
        var result = ""
        var position = source.startIndex
        for range in words(source) where isObjectionable(word: source[range]) {
            result += source[position..<range.lowerBound]
            let word = source[range]
            result += String(word.prefix(1)) + String(repeating: "*", count: max(1, word.count - 1))
            position = range.upperBound
        }
        result += source[position...]
        return result
    }

    /// A received song (remix link) with every free-text field cleaned: its name and credit, part names and lyrics,
    /// markers, track names and notes for co-authors. The music itself is unchanged.
    public static func received(_ project: Project) -> Project {
        var copy = project
        copy.name = clean(copy.name)
        if let credit = copy.remixOf {
            copy.remixOf = RemixCredit(title: clean(credit.title), author: credit.author.map(clean), license: credit.license)
        }
        for index in copy.sections.indices {
            copy.sections[index].name = clean(copy.sections[index].name)
            copy.sections[index].lyrics = copy.sections[index].lyrics.map(clean)
        }
        copy.markers = copy.markers?.map { marker in var marker = marker; marker.text = clean(marker.text); return marker }
        for index in copy.tracks.indices { copy.tracks[index].name = copy.tracks[index].name.map(clean) }
        copy.notes = copy.notes?.map { note in var note = note; note.text = clean(note.text); note.author = clean(note.author); return note }
        return copy
    }
}

/// People blocked on this device, by the name they chose (there are no accounts). A blocked author's remix links
/// don't open, and a blocked name's requests to join the room are declined. Kept in UserDefaults, newest first.
public struct BlockedPeople: Codable, Equatable, Sendable {
    public static let storageKey = "safety.blocked"
    public static let limit = 200

    /// The names as they were shown when blocked, newest first.
    public private(set) var names: [String]

    public init(names: [String] = []) {
        var seen = Set<String>(), kept: [String] = []
        for name in names {
            let shown = Self.shown(name)
            guard !shown.isEmpty, seen.insert(Self.key(shown)).inserted else { continue }
            kept.append(shown)
        }
        self.names = Array(kept.prefix(Self.limit))
    }

    /// A name as it is listed: visible characters, spaces collapsed, at most 60 characters.
    static func shown(_ name: String) -> String {
        let words = SharedContentFilter.visible(name).split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return String(words.joined(separator: " ").prefix(60))
    }

    /// The form two names are compared in: no case, "ё" as "е", spaces collapsed, invisible marks removed.
    public static func key(_ name: String) -> String {
        shown(name).lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    public var isEmpty: Bool { names.isEmpty }

    /// True when `name` (an author or a name in the room) is blocked. Nil and empty names never are.
    public func contains(_ name: String?) -> Bool {
        guard let name else { return false }
        let wanted = Self.key(name)
        return !wanted.isEmpty && names.contains { Self.key($0) == wanted }
    }

    /// Blocks `name`; false when it is empty or already blocked.
    @discardableResult public mutating func block(_ name: String) -> Bool {
        let shown = Self.shown(name)
        guard !shown.isEmpty, !contains(shown) else { return false }
        names.insert(shown, at: 0)
        if names.count > Self.limit { names.removeLast(names.count - Self.limit) }
        return true
    }

    public mutating func unblock(_ name: String) {
        let wanted = Self.key(name)
        names.removeAll { Self.key($0) == wanted }
    }

    public static func load(_ defaults: UserDefaults = .standard, key: String = storageKey) -> BlockedPeople {
        guard let data = defaults.data(forKey: key), let list = try? JSONDecoder().decode(BlockedPeople.self, from: data) else { return BlockedPeople() }
        return BlockedPeople(names: list.names)
    }

    public func save(_ defaults: UserDefaults = .standard, key: String = storageKey) {
        if names.isEmpty { defaults.removeObject(forKey: key); return }
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: key) }
    }
}

/// A report to the developer about something another person sent, or something Claude wrote. It opens the published
/// contact (the support page) with the reason and a short description filled in. It never carries recordings, the
/// project file, the remix link itself or anything the reporter did not see on screen.
public struct ContentReport: Equatable, Sendable {
    public enum Subject: Equatable, Sendable {
        /// A song from a remix link or a shared project: its title and author as shown.
        case song(title: String, author: String?)
        /// Someone in the room nearby: the name they chose.
        case roomParticipant(name: String)
        /// A Claude answer in a feature (for example "Lyrics"): only the feature's name.
        case claudeAnswer(feature: String)
        /// Anything else, from Settings › Shared songs and rooms (the reporter describes it).
        case general
    }

    public enum Reason: String, CaseIterable, Sendable {
        case offensive, harassment, sexual, copyright, other
        /// English text; the app localizes it.
        public var title: String {
            switch self {
            case .offensive: "Offensive or hateful"
            case .harassment: "Harassment or threats"
            case .sexual: "Sexual content"
            case .copyright: "Someone else's work without permission"
            case .other: "Something else"
            }
        }
    }

    /// The developer's published contact for reports and support (App Store support URL).
    public static let contact = URL(string: "https://github.com/alexgazin/la-grilla/issues")!
    /// The form that opens with the report filled in.
    public static let newIssue = URL(string: "https://github.com/alexgazin/la-grilla/issues/new")!
    /// What a reporter may add in their own words.
    public static let noteLimit = 500

    public var subject: Subject
    public var reason: Reason
    public var note: String

    public init(subject: Subject, reason: Reason = .offensive, note: String = "") {
        self.subject = subject; self.reason = reason; self.note = note
    }

    /// The report's title (English: it goes to the developer).
    public var title: String {
        switch subject {
        case .song: "Report: shared song (\(reason.rawValue))"
        case .roomParticipant: "Report: room participant (\(reason.rawValue))"
        case .claudeAnswer: "Report: Claude answer (\(reason.rawValue))"
        case .general: "Report: in the app (\(reason.rawValue))"
        }
    }

    /// The report's text: what, why, the reporter's note and the app version. Names are filtered as on screen.
    public func body(appVersion: String) -> String {
        var lines = ["Reason: \(reason.title)"]
        switch subject {
        case .song(let title, let author):
            lines.append("Song: “\(SharedContentFilter.clean(title))”")
            if let author, !author.isEmpty { lines.append("Shared by: \(SharedContentFilter.clean(author))") }
        case .roomParticipant(let name):
            lines.append("Room participant: \(SharedContentFilter.clean(name))")
        case .claudeAnswer(let feature):
            lines.append("Claude answer in: \(feature)")
        case .general:
            lines.append("About: something in the app")
        }
        let note = SharedContentFilter.visible(self.note).trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { lines += ["", "What happened: " + String(note.prefix(Self.noteLimit))] }
        lines += ["", "App: La Grilla \(appVersion)",
                  "This report contains no recordings, projects or links. Please don't paste private material here."]
        return lines.joined(separator: "\n")
    }

    /// The support form with this report filled in.
    public func url(appVersion: String) -> URL {
        var components = URLComponents(url: Self.newIssue, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "title", value: title), URLQueryItem(name: "body", value: body(appVersion: appVersion)),
                                  URLQueryItem(name: "labels", value: "report")]
        return components?.url ?? Self.contact
    }
}
