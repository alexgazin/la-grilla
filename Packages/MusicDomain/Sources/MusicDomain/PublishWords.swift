import Foundation

// MARK: - 57 · Title, description and hashtags for sharing

public struct PublishPlan: Codable, Equatable, Sendable {
    public var titles: [String]
    public var description: String
    public var hashtags: [String]
    public init(titles: [String], description: String, hashtags: [String]) { self.titles = titles; self.description = description; self.hashtags = hashtags }
}

public enum PublishWords {
    public struct Result: Equatable, Sendable {
        public var titles: [String]
        public var description: String
        public var hashtags: [String]
        public var language: String
    }

    /// Hashtags as the platforms take them: "#" first, letters, digits and _ only, no repeats
    /// (ignoring case), at most 12, each at most 30 characters with the "#".
    public static func normalize(_ tags: [String]) -> [String] {
        var seen = Set<String>(), result: [String] = []
        for raw in tags {
            let body = String(raw.filter { $0.isLetter || $0.isNumber || $0 == "_" }.prefix(29))
            guard !body.isEmpty, !body.allSatisfy(\.isNumber), seen.insert(body.lowercased()).inserted else { continue }
            result.append("#" + body)
            if result.count == 12 { break }
        }
        return result
    }

    /// The text for the share sheet: title, description, hashtags.
    public static func shareText(title: String?, description: String, hashtags: [String]) -> String {
        [title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", description.trimmingCharacters(in: .whitespacesAndNewlines), hashtags.joined(separator: " ")]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// What the song is, in a few facts the templates (and Claude) use.
    struct Facts {
        var genre: String
        var genreRU: String
        var tag: String
        var mood: String
        var moodRU: String
        var key: String
        var handpan: Bool
        var bpm: Int
    }

    static func facts(_ project: Project) -> Facts {
        let bpm = Int(project.bpm.rounded())
        let handpan = project.scale?.layout != nil
        let preset = project.sections.compactMap { $0.backing?.rhythm }.compactMap(BeatPreset.preset).first
        let genre: (String, String, String)
        if handpan { genre = ("handpan", "хэндпан", "handpan") }
        else if let preset {
            let title = preset.genre.title
            genre = (title.lowercased(), title.lowercased(), title)
        } else {
            switch StyleGuess.guess(project).grooveID {
            case "trap": genre = ("trap", "трэп", "trap")
            case "house": genre = ("house", "хаус", "house")
            case "lofi": genre = ("lo-fi", "лоу-фай", "lofi")
            case "boombap": genre = ("boom bap", "бум-бэп", "boombap")
            case "funk": genre = ("funk", "фанк", "funk")
            default: genre = ("beat", "бит", "beats")
            }
        }
        let mood: (String, String) = bpm < 90 ? (project.minor ? ("calm, moody", "спокойный, задумчивый") : ("calm", "спокойный"))
            : bpm <= 115 ? (project.minor ? ("dark groovy", "тёмный грувовый") : ("groovy", "грувовый"))
            : (project.minor ? ("driving", "напористый") : ("energetic", "энергичный"))
        return Facts(genre: genre.0, genreRU: genre.1, tag: genre.2, mood: mood.0, moodRU: mood.1, key: project.scaleName, handpan: handpan, bpm: bpm)
    }

    /// Titles, a description and hashtags from the genre, key and mood (no network).
    public static func offline(_ project: Project, language: String) -> PublishPlan {
        let facts = facts(project)
        let russian = language == "ru"
        let seed = project.id.uuid.0 &+ project.id.uuid.5 &+ project.id.uuid.9
        var titles = SongNames.suggestions(keyRoot: project.keyRoot, minor: project.minor, bpm: project.bpm, seed: UInt64(seed), russian: russian, count: 3)
        let keyTitle = russian ? "\(facts.key): эскиз" : "\(facts.key) Sketch"
        if !titles.contains(keyTitle) { titles.append(keyTitle) }
        let what = facts.handpan ? (russian ? "набросок для хэндпана" : "handpan sketch") : (russian ? "трек в стиле \(facts.genreRU)" : "\(facts.genre) track")
        let description = russian
            ? "\(facts.moodRU.prefix(1).uppercased() + facts.moodRU.dropFirst()) \(what) в \(facts.key), \(facts.bpm) BPM. Сделано в La Grilla."
            : "\(facts.mood.prefix(1).uppercased() + facts.mood.dropFirst()) \(what) in \(facts.key), \(facts.bpm) BPM. Made in La Grilla."
        var tags = [facts.tag, facts.handpan ? "handpanmusic" : "beatmaking", facts.key.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "♯", with: "sharp").replacingOccurrences(of: "♭", with: "flat"),
                    "\(facts.bpm)bpm", project.minor ? "minorkey" : "majorkey", "lagrilla"]
        tags += russian ? ["музыка", "битмейкинг", "новаямузыка"] : ["newmusic", "producer", "musicproduction"]
        return PublishPlan(titles: titles, description: description, hashtags: normalize(tags))
    }

    /// Checks a plan: trimmed, deduplicated titles (1–5, at most 60 characters), a description of
    /// at most 500 characters, normalized hashtags.
    public static func result(_ plan: PublishPlan, project: Project, language: String) -> (Result, [String]) {
        var repairs: [String] = []
        var seen = Set<String>(), titles: [String] = []
        for raw in plan.titles {
            let title = String(raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"«»“”"))).prefix(60))
            guard !title.isEmpty, seen.insert(title.lowercased()).inserted else { continue }
            titles.append(title)
        }
        if titles.count > 5 { titles = Array(titles.prefix(5)) }
        if titles.isEmpty {
            titles = offline(project, language: language).titles
            repairs.append(NSLocalizedString("The answer had no titles; these come from this iPhone.", comment: "AI repair"))
        }
        var description = plan.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if description.count > 500 { description = String(description.prefix(500)); repairs.append(NSLocalizedString("The description was cut to 500 characters.", comment: "AI repair")) }
        let hashtags = normalize(plan.hashtags)
        if hashtags != plan.hashtags { repairs.append(NSLocalizedString("Hashtags were tidied: # first, no spaces or repeats, at most 12.", comment: "AI repair")) }
        return (Result(titles: titles, description: description, hashtags: hashtags, language: language == "ru" ? "ru" : "en"), repairs)
    }

    /// The song with the words saved for sharing, and renamed when a title is given (one Undo).
    public static func apply(description: String, hashtags: [String], language: String, title: String?, to project: Project) throws -> Project {
        var result = project
        result.publishing = PublishingInfo(description: String(description.prefix(500)), hashtags: normalize(hashtags), language: language == "ru" ? "ru" : "en")
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { result.name = String(title.prefix(120)) }
        try result.validate()
        return result
    }

    static let instructions = """
    TASK: WORDS FOR SHARING A SONG
    Write what goes next to the song when it is shared: title ideas, a short description and hashtags.
    - titles: 3–5 short original titles (at most 40 characters), no quotes, no artist or song names of others.
    - description: one to three sentences, at most 300 characters, about the mood, style and sound; no hype, no emojis.
    - hashtags: 6–10 hashtags without spaces: style, instrument, mood, key or tempo; a few broad ones.
    - Write in the language named on the first line. If lyrics are given, you may use their images, never quote more than a few words.
    """

    static var schema: JSONValue {
        Schema.object([
            "titles": Schema.array(Schema.string("A short title")),
            "description": Schema.string("One to three sentences"),
            "hashtags": Schema.array(Schema.string("A hashtag such as #handpan")),
        ])
    }

    static func content(project: Project, language: String, style: String?, variation: Int, lyrics: Bool) -> [ClaudeContent] {
        let facts = facts(project)
        var lines = [ClaudePipeline.header(task: "words for sharing a song", language: language, variation: variation)]
        lines.append("Style: \(facts.genre), mood \(facts.mood)\(facts.handpan ? ", handpan" : "")")
        lines.append("Song:\n" + SongDigest.text(project, focus: .song, detail: lyrics ? [.backing, .lyrics] : [.backing]))
        if let style, !style.isEmpty { lines.append("Musician usually: " + style) }
        return [.text(lines.joined(separator: "\n"))]
    }
}

/// Words for sharing from the song's music only (never its lyrics).
public enum PublishTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        public var language: String
        public var style: String?
        public var variation: Int
        public init(project: Project, language: String, style: String? = nil, variation: Int = 0) {
            self.project = project; self.language = language; self.style = style; self.variation = variation
        }
    }
    public typealias Plan = PublishPlan
    public typealias Output = PublishWords.Result

    public static let profile = ClaudeTaskProfile(id: "publish", tier: .light, maxTokens: 1000, scopes: [.music])
    public static var instructions: String { PublishWords.instructions }
    public static var schema: JSONValue { PublishWords.schema }
    public static func content(_ input: Input) throws -> [ClaudeContent] {
        PublishWords.content(project: input.project, language: input.language, style: input.style, variation: input.variation, lyrics: false)
    }
    public static func offlinePlan(_ input: Input) -> PublishPlan? { PublishWords.offline(input.project, language: input.language) }
    public static func fixturePlan(_ input: Input) -> PublishPlan {
        PublishPlan(titles: ["Low Tide", "Open Hands", "Low Tide"], description: "Fixture: a calm sketch.", hashtags: ["handpan", "#ambient music", "#Handpan", "#lagrilla"])
    }
    public static func result(_ plan: PublishPlan, input: Input) throws -> ClaudeTaskResult<PublishWords.Result> {
        let (result, repairs) = PublishWords.result(plan, project: input.project, language: input.language)
        return ClaudeTaskResult(output: result, explanation: "", repairs: repairs, baseRevision: input.project.revision)
    }
}

/// The same words, with the lyrics as well (only when the musician ticks "use lyrics").
public enum PublishLyricsTask: ClaudeTask {
    public typealias Input = PublishTask.Input
    public typealias Plan = PublishPlan
    public typealias Output = PublishWords.Result

    public static let profile = ClaudeTaskProfile(id: "publish-lyrics", tier: .light, maxTokens: 1000, scopes: [.music, .lyrics])
    public static var instructions: String { PublishWords.instructions }
    public static var schema: JSONValue { PublishWords.schema }
    public static func content(_ input: Input) throws -> [ClaudeContent] {
        PublishWords.content(project: input.project, language: input.language, style: input.style, variation: input.variation, lyrics: true)
    }
    public static func offlinePlan(_ input: Input) -> PublishPlan? { PublishWords.offline(input.project, language: input.language) }
    public static func fixturePlan(_ input: Input) -> PublishPlan { PublishTask.fixturePlan(input) }
    public static func result(_ plan: PublishPlan, input: Input) throws -> ClaudeTaskResult<PublishWords.Result> {
        try PublishTask.result(plan, input: input)
    }
}
