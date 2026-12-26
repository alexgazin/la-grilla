import Foundation

// MARK: - 57 · The AI task layer

/// What a task may send to Claude. Each kind needs the musician's consent once.
public struct ClaudeDataScope: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// Key, tempo, parts, chords, templates and mix settings.
    public static let music = ClaudeDataScope(rawValue: 1)
    /// Melody and phrase pitches.
    public static let notes = ClaudeDataScope(rawValue: 2)
    /// Lyrics.
    public static let lyrics = ClaudeDataScope(rawValue: 4)
    /// A photo the musician picks.
    public static let image = ClaudeDataScope(rawValue: 8)
    /// The on-device summary of the musician's usual choices.
    public static let styleMemory = ClaudeDataScope(rawValue: 16)
    /// 60 · "Words": Claude writes a lyrics draft from the description, genre, mood and language
    /// ("Whole song"). The musician's own lyrics are the separate `.lyrics` kind and go only when
    /// they ask a feature that reads them (manager decision D4).
    public static let words = ClaudeDataScope(rawValue: 32)
    public static let all: ClaudeDataScope = [.music, .notes, .lyrics, .image, .styleMemory, .words]

    /// English names for the consent sheet; the app localizes them (60's lines from `WholeSong.strings`).
    public var titles: [String] {
        var result: [String] = []
        if contains(.music) { result.append("Key, tempo, parts, chords and styles") }
        if contains(.notes) { result.append("Melody notes") }
        // 60: said honestly now that Claude also writes words: your own lyrics go only when you ask.
        if contains(.lyrics) { result.append("Your lyrics, only for the feature you ask") }
        if contains(.image) { result.append("The photo you pick") }
        if contains(.styleMemory) { result.append("A summary of your usual choices") }
        if contains(.words) { result.append("Words: Claude writes a lyrics draft from your description; your own lyrics are not sent") }
        return result
    }
}

/// Heavy tasks use the model chosen in Settings; light ones use the fast model.
public enum ClaudeTier: Sendable { case heavy, light }

public struct ClaudeTaskProfile: Sendable {
    public var id: String
    public var tier: ClaudeTier
    public var maxTokens: Int
    public var scopes: ClaudeDataScope
    /// Whether the shared cached primer goes first (catalogs, grammars, actions).
    public var usesPrimer: Bool
    /// "medium" asks for more thinking on Opus/Sonnet (explain, doctor, photos).
    public var deeper: Bool
    public init(id: String, tier: ClaudeTier, maxTokens: Int, scopes: ClaudeDataScope, usesPrimer: Bool = true, deeper: Bool = false) {
        self.id = id; self.tier = tier; self.maxTokens = min(16000, maxTokens); self.scopes = scopes; self.usesPrimer = usesPrimer; self.deeper = deeper
    }
}

public enum ClaudeContent: Sendable, Equatable {
    case text(String)
    case image(Data, mediaType: String)
}

public struct ClaudeTaskResult<Output: Sendable>: Sendable {
    public var output: Output
    public var explanation: String
    /// Every correction made to the answer (English; the app localizes).
    public var repairs: [String]
    public var baseRevision: Int
    public init(output: Output, explanation: String, repairs: [String] = [], baseRevision: Int) {
        self.output = output; self.explanation = explanation; self.repairs = repairs; self.baseRevision = baseRevision
    }
}

/// One AI feature: how to ask Claude, what shape the answer has, how it becomes music, and the
/// rules-based plan used offline and in UI tests.
public protocol ClaudeTask {
    associatedtype Input: Sendable
    associatedtype Plan: Codable & Sendable
    associatedtype Output: Sendable
    static var profile: ClaudeTaskProfile { get }
    /// The task's own instructions (static text, cached after the primer).
    static var instructions: String { get }
    /// The JSON schema of `Plan` (static: no per-request enums or ids).
    static var schema: JSONValue { get }
    /// The user turn: the request and only the song data it needs.
    static func content(_ input: Input) throws -> [ClaudeContent]
    /// The same kind of plan from rules, when there is no network or key (nil if none).
    static func offlinePlan(_ input: Input) -> Plan?
    /// A deterministic plan for UI tests.
    static func fixturePlan(_ input: Input) -> Plan
    /// Checks and repairs the plan and builds the result.
    static func result(_ plan: Plan, input: Input) throws -> ClaudeTaskResult<Output>
}

public enum ClaudePipeline {
    /// The model a task runs on.
    public static func model(for profile: ClaudeTaskProfile, chosen: ClaudeModelChoice, everyTask: Bool) -> ClaudeModelChoice {
        profile.tier == .light && !everyTask ? .fast : chosen
    }

    static func effort(_ profile: ClaudeTaskProfile, model: ClaudeModelChoice) -> String {
        model == .fast ? "medium" : profile.deeper ? "medium" : "low"
    }

    /// A task's system prompt, in order: the safety preamble (66: the same for every task), the
    /// shared primer when the task uses it, and the task's own instructions. All of it is static,
    /// so the whole prefix is cached; the preamble rides on the next block's cache mark.
    public static func system<T: ClaudeTask>(_ task: T.Type) -> [[String: Any]] {
        var system: [[String: Any]] = [ClaudeSafety.block]
        if T.profile.usesPrimer { system.append(["type": "text", "text": ClaudePrimer.text, "cache_control": ["type": "ephemeral"]]) }
        system.append(["type": "text", "text": T.instructions, "cache_control": ["type": "ephemeral"]])
        return system
    }

    /// The system prompt's text, blocks joined in order (what Claude reads first).
    public static func systemText<T: ClaudeTask>(_ task: T.Type) -> String {
        system(task).compactMap { $0["text"] as? String }.joined(separator: "\n\n")
    }

    /// The Messages API request for a task.
    public static func body<T: ClaudeTask>(_ task: T.Type, input: T.Input, model: ClaudeModelChoice) throws -> Data {
        let system = system(task)
        var content: [[String: Any]] = []
        for part in try T.content(input) {
            switch part {
            case .image(let data, let mediaType):
                content.insert(["type": "image", "source": ["type": "base64", "media_type": mediaType, "data": data.base64EncodedString()]], at: 0)
            case .text(let text):
                content.append(["type": "text", "text": text])
            }
        }
        var body: [String: Any] = [
            "model": model.rawValue,
            "max_tokens": T.profile.maxTokens,
            "system": system,
            "messages": [["role": "user", "content": content]],
            "output_config": ["effort": effort(T.profile, model: model), "format": ["type": "json_schema", "schema": T.schema.foundation]],
        ]
        if model.supportsFallbacks { body["fallbacks"] = "default" }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    /// Reads a Messages API response into the task's result.
    public static func decode<T: ClaudeTask>(_ task: T.Type, data: Data, input: T.Input) throws -> (ClaudeTaskResult<T.Output>, ClaudeUsage) {
        let (json, usage) = try ClaudeComposerResponse.parse(data)
        let plan: T.Plan
        do { plan = try JSONDecoder().decode(T.Plan.self, from: json) }
        catch { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("unexpected answer format", comment: "AI composer")) }
        return (try T.result(plan, input: input), usage)
    }

    /// A Messages API response wrapping a plan, for UI tests and canned domain tests.
    public static func envelope<P: Encodable>(_ plan: P, model: ClaudeModelChoice = .best, stop: String = "end_turn") throws -> Data {
        let text = String(data: try JSONEncoder().encode(plan), encoding: .utf8) ?? "{}"
        return try JSONSerialization.data(withJSONObject: [
            "model": model.rawValue, "stop_reason": stop,
            "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]],
            "usage": ["input_tokens": 600, "output_tokens": 900, "cache_read_input_tokens": 5200],
        ])
    }

    /// The first lines of every user turn.
    public static func header(task: String, language: String, variation: Int) -> String {
        var lines = ["Answer language: \(language == "ru" ? "Russian" : "English")", "Task: \(task)"]
        if variation > 0 { lines.append("Give a different answer from before (variation \(variation)).") }
        return lines.joined(separator: "\n")
    }
}

/// The shared instructions every music task starts with: the app's rules, the grammars and the
/// catalogs. Built only from static catalogs, so it is byte-identical across tasks and requests
/// and Claude reads it from the cache.
public enum ClaudePrimer {
    public static let text: String = {
        let rhythms = BeatPreset.library.map { "\($0.id) (\($0.genre.title), \($0.bpm) BPM\($0.swing > 0.52 ? ", swing" : ""))" }.joined(separator: "; ")
        let textures = ChordTexture.allCases.map { "\($0.rawValue): \($0.summary)" }.joined(separator: "; ")
        let basses = BassStyle.allCases.map { "\($0.rawValue): \($0.summary)" }.joined(separator: "; ")
        let scales = ScaleCatalog.all.map { "\($0.id) (\($0.name): \($0.intervals.map(String.init).joined(separator: " ")))" }.joined(separator: "; ")
        // 59: the recorded instruments and kits by id (shipped catalog only, so the cached primer
        // stays byte-identical across requests).
        let instruments = InstrumentCatalog.shipped.claudeLine
        return """
        You help musicians in La Grilla, an iPhone sketching app. You never write audio. You answer with a plan in the \
        app's own vocabulary; the app checks it, plays it with its own engines and lets the musician change every \
        choice. Answer only with JSON matching the schema.

        THE APP
        - Meter 4/4. A bar has 4 beats. A song has at most 16 parts and 64 bars; a part has 1–16 bars.
        - Tracks: one chord track, one drum track (16 pads), one bass that follows the chords, up to 5 melody tracks.
        - Parts and bars are counted from 1. Part 1 is the first part; bar 1 is the first bar of the song.
        - Write in the language named on the first line of the request. Keep explanations short and concrete.

        CHORD SYMBOLS
        A root A–G, optional # or b, then a quality: (none)=major, m, 7, maj7, m7, 6, m6, 9, add9, sus2, sus4, dim, aug, m7b5, \
        dim7, 7sus4, maj9, m9, 11, m11, 13, 7b9, 7#9, 6/9, madd9, mMaj7, 9sus4, maj7#11, with an optional /bass note. \
        Examples: Dm, Bbmaj7, F#m7b5, Gsus4, C/E, Em9, A7#9. A chord step is {symbol, beats}.

        HARMONY (the style asked decides the chords; chords the musician keeps are copied exactly)
        - Write the style's own progressions. Never fall back on the I–V–vi–IV loop unless the style is plain pop or \
        the musician asks; a new style or another variation gets new chords, not the song's old ones.
        - Verse and chorus differ (other chords or another order); a prechorus lifts toward the chorus; a bridge goes \
        somewhere new (relative key, bVI, bVII, iv); intro and outro borrow a few of the song's chords.
        - Idioms: jazz ii–V–I with 7ths, 9ths, 13ths, turnarounds I–vi–ii–V, minor iim7b5–V7b9–i; bossa maj7, m7, 9 \
        with chromatic dominants; blues 12 bars of dominant 7ths (I7 IV7 I7 I7, IV7 IV7 I7 I7, V7 IV7 I7 V7); funk \
        one- or two-chord vamps of m7, 9, 7#9; soul and R&B maj7, m9, 11, IVmaj7–iii7–vi7; lo-fi maj7–m7 cycles with \
        9ths; rock I–bVII–IV, i–bVI–bVII; synthwave vi–IV–I–V, i–bVI–bIII–bVII; electronic, house and trap short minor \
        loops (i–bVI, i–bVII–bVI, i–bII); reggae I–IV, i–iv; flamenco i–bVII–bVI–V and the Phrygian bII; ambient and \
        handpan drones, sus2, add9, modal moves (Dorian i–IV, Lydian I–II); bard song, chanson and romance harmonic \
        minor i–iv–V7–i with I7 to iv; folk and country I–IV–V with II7; cinematic i–bVI–bIII–bVII and minor iv in \
        major; latin i–iv–V7 and ii–V montunos.
        - A "Musician usually" line tells habits (tempo, sounds, forms), never the chords: the style asked comes first.

        NOTE LINES (melodies)
        One bar per line of tokens "pitch:beats" separated by spaces, e.g. "D4:1 F4:0.5 A4:0.5 r:1 G4:1". Pitch is a letter, \
        optional # or b, and an octave (C4 = middle C). beats: 0.25, 0.5, 0.75, 1, 1.5, 2, 3 or 4; "t" means a triplet third \
        of a beat. "r" is a rest. A bar's beats add up to 4.

        SONG ACTIONS
        {kind, part, fromBar, toBar, value, amount}: setEnergy (value calm|normal|dense), setTexture (value texture id), \
        setBass (value bass id), setRhythm (value rhythm id), setChords (value "Dm 8, Bb 4"), addTransition (value \
        fill-crash|riser|stop|sweep-down|sweep-up|toms), removeTransition, repeatBars (fromBar..toBar, amount = times), \
        addOutro, setTempo (amount BPM), setScale (value scale id), trackGain (value chords|drums|bass|melody N, \
        the track id as the request names it, amount dB −6…6), trackPan (value the same track id, amount −1…1), masterTweak (value louder|quieter|brighter|warmer|moreSpace|drier), \
        setSpace (value room|hall|plate|spring|none), setLimiter (value on|off), \
        setStudioMix (value dry|little|spacious|off: one room, gentle glue and the limiter), \
        setInstrument (value "<track id> <instrument id>", e.g. "chords strings-ensemble" or "melody 2 trumpet": the whole \
        track's sound, an id from INSTRUMENTS that is not a kit), setKit (value a drumKit or percussion id from INSTRUMENTS: \
        the drum track's recorded kit), setComplexity (value drums|bass|keys|all, amount 0…1: how busy that session player \
        plays the part; part 0 = every part), setIntensity (value drums|bass|keys|all, amount 0…1: how hard it plays), setFills \
        (value none|few|some|many, amount 0…1: how complex the fills are), setVocalSpace (value off|gentle|strong), \
        setVocalChain (value clean|pop|rap|warm|radio|lofi: the processing of the song's recorded vocal), \
        setDrumTouch (how the whole song's drums are played: value ghosts, amount 0…1 quiet strokes between the main ones; value \
        swing, amount 0.5 straight…0.75; value snare, amount −30 ahead…30 behind the beat in ms). Unused fields: \
        part 0, bars 0, value "", amount 0.

        PART ROLES: intro, verse, prechorus, chorus, bridge, solo, outro. The chorus carries the hook and is the densest \
        part; a prechorus lifts into it; a bridge contrasts; intro and outro are calm.

        PLAYERS (session players of a part): complexity 0–4 (0 plain, 2 as written, 4 busy: syncopation, ghost notes, \
        passing notes), intensity 0–4 (0 soft, 4 hard), fills none|few|some|many (only at phrase ends), vocalSpace \
        off|gentle|strong (the players play softer and sparser where the voice sings and answer in its gaps).

        RHYTHMS (drum beats, the song keeps its tempo): \(rhythms)

        TEXTURES (how the chord track plays): \(textures)

        BASS STYLES (notes always from the chord that sounds): \(basses)

        ENERGY: calm thins drums, bass and texture; normal plays them as written; dense fills them in.

        FEEL (how freely a part is played): none = exactly on the grid; light = slight drift; natural = snare a touch \
        behind, chords roll; loose = wider drift, lazy strum. strumHand (strum texture only): tight|normal|lazy.

        \(MusicStyleProfile.primerSection)

        SCALES (semitones above the key root; handpan tunings keep every note playable on the instrument): \(scales)
        When a song has a scale, keep chords and notes inside it.

        INSTRUMENTS (recorded sounds by id: English name, family; a track plays one, the drum track a drumKit or \
        percussion kit; pick only ids from this list, never sound settings): \(instruments)
        """
    }()
}
