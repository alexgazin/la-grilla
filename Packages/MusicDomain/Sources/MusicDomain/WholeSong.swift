import Foundation

// MARK: - 60 · "Whole song in one tap" (architect A5; group C)
//
// Three heavy Claude calls (song plan, guide melodies, lyrics draft) plus rules for sound, mix and
// master, through the existing relay; an offline rules version is free. Everything lands as one undo
// and "Sing" opens the vocal studio (`Session.openVocalStudio(arm:)`). Claude never receives audio,
// takes or sung notes. Step 0: the plan schemas (static, no per-request enums, as `ClaudeTask`
// requires) and the pipeline's steps; group C writes the tasks, the fitting and the state machine.

/// The plan Claude writes first: form with roles, chords, rhythm, bass, texture, energy, feel,
/// players, instruments (catalog ids), vocal range and guide sound.
public struct WholeSongPlan: Codable, Equatable, Sendable {
    /// complexity 0…4, intensity 0…4, fills none|few|some|many, vocalSpace off|gentle|strong.
    public struct Players: Codable, Equatable, Sendable {
        public var complexity: Int
        public var intensity: Int
        public var fills: String
        public var vocalSpace: String
    }
    public struct Part: Codable, Equatable, Sendable {
        public var name: String
        /// intro|verse|prechorus|chorus|bridge|solo|outro
        public var role: String
        public var bars: Int
        public var chords: [BackingPlan.ChordStep]
        public var rhythm: String
        public var bass: String
        public var texture: String
        public var energy: String
        public var feel: String?
        public var strumHand: String?
        /// 74 · The chord instrument this part plays when it differs from the song's (a catalog id); "" or nil =
        /// the song's. Required in the schema; optional here so plans written before 74 still read.
        public var instrument: String? = nil
        public var players: Players?
        public var sings: Bool
    }
    /// Range like "A3", "E5"; guide choir|lead|piano.
    public struct Vocal: Codable, Equatable, Sendable {
        public var low: String
        public var high: String
        public var guide: String
    }
    public var title: String
    public var tempo: Int
    public var key: BackingPlan.Key
    /// "" or a `ScaleCatalog` id.
    public var scale: String
    public var parts: [Part]
    public var instruments: BackingPlan.Instruments?
    public var vocal: Vocal
    public var explanation: String
    /// 66 · How the style is played (`StyleProfilePlan`). Required in the schema; optional here so
    /// plans written before 66 still read.
    public var styleProfile: StyleProfilePlan? = nil
}

/// One guide line for the first part of each singing role (≤ 4 roles, ≤ 32 bars), in the 57 note-line
/// grammar; the app copies it to the repeats.
public struct GuideMelodyPlan: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        /// Part index from 1.
        public var part: Int
        /// Song bars.
        public var bars: [MelodyBarLine]
    }
    public var lines: [Line]
    public var explanation: String
}

/// Lines per singing part with syllable targets from the guide's phrases; the chorus is written once.
/// Only a draft (manager decision D4): the musician's own words go to Claude only when they ask.
public struct LyricsDraftPlan: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public var text: String
        public var syllables: Int
    }
    public struct Part: Codable, Equatable, Sendable {
        public var part: Int
        public var lines: [Line]
    }
    public var title: String
    public var parts: [Part]
    public var explanation: String
}

/// The pipeline: idle → plan → melody → lyrics → sound → guide → ready, or failed at a step.
public enum WholeSongStep: String, Codable, CaseIterable, Sendable {
    case plan, melody, lyrics, sound, guide
    /// The steps that call Claude (the others are rules on this iPhone).
    public var usesClaude: Bool { self == .plan || self == .melody || self == .lyrics }
}

public enum WholeSongState: Equatable, Sendable {
    case idle
    case working(WholeSongStep)
    case ready
    case failed(WholeSongStep, retryable: Bool)
    case stopped
}

// MARK: - Strings

/// 60 · Text from `WholeSong.strings` (group C's table; `Localizable.strings` is frozen in 60).
/// Every literal key passed here is checked against the RU and EN tables by `WholeSongTests`.
public enum WholeSongStrings {
    public static let table = "WholeSong"
    /// The localized text of `key`, formatted with `args` when there are any.
    public static func t(_ key: String, _ args: CVarArg...) -> String {
        let text = NSLocalizedString(key, tableName: table, comment: "Whole song")
        return args.isEmpty ? text : String(format: text, arguments: args)
    }
}

// MARK: - The request

/// The mood chips of the request (design §5.2).
public enum WholeSongMood: Int, CaseIterable, Sendable {
    case bright, sad, energetic, calm, dreamy, bold
    /// English name, also the key the app localizes (`WholeSong.strings`).
    public var title: String {
        switch self {
        case .bright: "Bright"
        case .sad: "Sad"
        case .energetic: "Energetic"
        case .calm: "Calm"
        case .dreamy: "Dreamy"
        case .bold: "Bold"
        }
    }
    /// Minor for the darker moods (the rules version; Claude decides for itself).
    var minor: Bool { self == .sad || self == .dreamy || self == .bold }
}

/// The language of the words: Russian, English, or no words (no lyrics step).
public enum WholeSongLanguage: Int, CaseIterable, Sendable {
    case russian, english, none
    public var title: String {
        switch self {
        case .russian: "Russian"
        case .english: "English"
        case .none: "No words"
        }
    }
    /// The iPhone's language: Russian when it runs in Russian, else English.
    public static func device(_ preferred: String) -> WholeSongLanguage { preferred.hasPrefix("ru") ? .russian : .english }
    var promptName: String { self == .russian ? "Russian" : "English" }
}

/// A melody the song keeps exactly (Voice 2.0's sung idea, A11.6): its notes go to the first part
/// of `role` and its repeats byte for byte, Claude never rewrites them, and the other parts answer
/// it. Notes count ticks from the part's first downbeat (a pickup is negative).
public struct WholeSongLockedMelody: Equatable, Sendable {
    public var notes: [NoteEvent]
    public var role: String
    public var bars: Int
    public init(notes: [NoteEvent], role: String = "chorus", bars: Int) { self.notes = notes; self.role = role; self.bars = bars }
}

/// What the musician asks for. Never stored in a song.
public struct WholeSongBrief: Equatable, Sendable {
    /// The description in their words ("warm indie pop about summer by the sea").
    public var text: String
    public var genre: BeatPreset.Genre?
    public var mood: WholeSongMood?
    public var language: WholeSongLanguage
    /// "Lyrics draft" (only with Claude, and not with "No words").
    public var lyrics: Bool
    /// "Guide melody on the “oo” choir".
    public var guide: Bool
    /// "Another version".
    public var variation: Int
    /// The sung idea the song keeps exactly (nil = Claude writes every melody).
    public var lockedMelody: WholeSongLockedMelody?
    /// Voice 2.0 (group G): the hummed idea itself; it fills `lockedMelody` when that is not given.
    public var sungIdea: SungIdea?
    /// 65: the last songs for a similar request; a new song's form differs from them (`StyleForms`).
    public var recent: [GenerationFingerprint] = []
    /// 67: the packs that play on this iPhone (`BackingBrief.installedPacks`).
    public var installedPacks: Set<String> = []
    /// 65 · "Guide vocal (sketch voice)": the guide singer sings the melody in front of the band (`VocalTopline`):
    /// Claude's lyrics draft where there is one, "la" and "loo" elsewhere; by rules, a singable topline. Off by default.
    public var vocal: Bool
    public init(text: String = "", genre: BeatPreset.Genre? = nil, mood: WholeSongMood? = nil, language: WholeSongLanguage = .english,
                lyrics: Bool = true, guide: Bool = true, variation: Int = 0, lockedMelody: WholeSongLockedMelody? = nil, sungIdea: SungIdea? = nil,
                vocal: Bool = false) {
        self.text = text; self.genre = genre; self.mood = mood; self.language = language; self.lyrics = lyrics; self.guide = guide
        self.variation = variation; self.sungIdea = sungIdea; self.vocal = vocal
        self.lockedMelody = lockedMelody ?? sungIdea.map(WholeSongLockedMelody.init(idea:))
    }
    /// True when the song gets words.
    public var writesLyrics: Bool { lyrics && language != .none }
    /// The description as requests carry it.
    var description: String { MusicianWords.sent(text) }
    /// The genre the rules and the sound follow: the chip, else the description's words.
    public var resolvedGenre: BeatPreset.Genre? { genre ?? RulesBackingComposer.genre(for: text) }
}

// MARK: - A song in the making

/// A sample the song needs staged before it is applied (the guide's choir pad).
public struct WholeSongSound: Sendable {
    public var asset: SampleAsset
    public var data: Data
}

/// The candidate song after each step, with what the next steps need.
public struct WholeSongDraft: Sendable {
    public var project: Project
    public var title: String
    public var genre: BeatPreset.Genre?
    /// One role and one "the voice sings" per section.
    public var roles: [String]
    public var sings: [Bool]
    /// The singer's range (MIDI), inside E3–D6.
    public var vocalRange: ClosedRange<Int>
    /// choir | lead | piano.
    public var guideSound: String
    /// The melody track the guide plays (nil before the melody step).
    public var guideTrack: UUID?
    /// The parts with words (Claude's draft fitted to the guide).
    public var lyricParts: [Int] = []
    public var fit: [LyricFit.Mark] = []
    public var repairs: [String]
    public var explanation: String
    public var sounds: [WholeSongSound] = []
    /// The role whose melody is the musician's own (A11.6).
    public var lockedRole: String?
    /// 61 · The catalog instrument the plan asked for the melody ("concert-flute"): the guide plays
    /// it instead of the choir pad. Nil keeps the guide sound.
    public var melodyInstrument: String? = nil
    /// 68 · Tracks on a recorded stand-in until the chosen instrument's pack plays (`PackUpgrade`).
    public var upgrades: [PackUpgrade] = []

    /// The first part of each singing role (≤ 4 roles, ≤ 32 bars), the parts the guide melody is
    /// written for; the locked role is left out (its notes are the musician's).
    public var melodyTargets: [Int] {
        var seen: Set<String> = [], targets: [Int] = [], bars = 0
        for index in roles.indices where sings[index] && !seen.contains(roles[index]) && roles[index] != lockedRole {
            seen.insert(roles[index])
            let length = project.sections[index].length / barTicks
            guard targets.count < 4, bars + length <= 32 else { continue }
            targets.append(index); bars += length
        }
        return targets
    }

    /// The parts that repeat part `index` (same role, later in the song).
    public func repeats(of index: Int) -> [Int] {
        roles.indices.filter { $0 > index && roles[$0] == roles[index] }
    }

    /// The guide track's index in the project.
    public var guideIndex: Int? { guideTrack.flatMap { id in project.tracks.firstIndex { $0.id == id } } }

    /// The guide notes of a part, ticks from its first bar: the part's own pattern as written (ids,
    /// expression and syllables kept), else what plays there.
    public func guideNotes(part: Int) -> [NoteEvent] {
        guard let index = guideIndex, project.sections.indices.contains(part) else { return [] }
        let section = project.sections[part], track = project.tracks[index]
        if let clip = track.clips.first(where: { $0.start == section.start && $0.length == section.length && $0.offset == 0 && $0.muted != true }),
           let pattern = project.patterns.first(where: { $0.id == clip.patternID }), pattern.length == section.length {
            return (pattern.notes ?? []).sorted { $0.tick < $1.tick }
        }
        return (Arrangement.materialize(project, track: track, section: section).notes ?? []).sorted { $0.tick < $1.tick }
    }
}

// MARK: - Plan → song (SongPlanTask's result)

public enum WholeSongBuilder {
    public static let roles = ["intro", "verse", "prechorus", "chorus", "bridge", "solo", "outro"]
    public static let guideSounds = ["choir", "lead", "piano"]
    /// Where the guide melody may sit: E3–D6 (`MelodyWriting.range`).
    public static let vocalLimit = MelodyWriting.range
    public static let maxParts = ClaudeBacking.maxParts, maxBars = ClaudeBacking.maxBars

    /// The song the plan describes: form, chords, rhythms, bass, textures, energy, feel, players,
    /// instruments, key and scale, checked and repaired (each repair listed). Throws when nothing
    /// usable is left.
    public static func draft(_ plan: WholeSongPlan, brief: WholeSongBrief) throws -> WholeSongDraft {
        var repairs: [String] = []
        // 84: in three steps, for the stack of a background thread (`ClaudeBacking.written`).
        let (parts, base, request) = try asked(plan, repairs: &repairs)
        let candidate = try composed(request, brief: brief, base: base)
        return try finished(plan, brief: brief, parts: parts, base: base, candidate: candidate, repairs: &repairs)
    }

    /// The plan within its limits: its parts, the empty song in its key and tempo, and what the backing composer is asked for.
    private static func asked(_ plan: WholeSongPlan, repairs: inout [String]) throws -> (parts: [WholeSongPlan.Part], base: Project, request: BackingPlan) {
        let title = String(plan.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let tempo = min(220, max(50, plan.tempo))
        if tempo != plan.tempo { repairs.append(String(format: NSLocalizedString("Tempo %d BPM was moved into 50–220.", comment: "AI repair"), plan.tempo)) }
        let root = ClaudeBacking.roots.firstIndex(of: plan.key.root) ?? 9
        if ClaudeBacking.roots.firstIndex(of: plan.key.root) == nil { repairs.append(WholeSongStrings.t("The key %@ is unknown; the song is in A.", String(plan.key.root.prefix(8)))) }
        // At most 8 parts and 64 bars, a part 1–16 bars.
        var parts: [WholeSongPlan.Part] = []
        var total = 0
        if plan.parts.count > maxParts { repairs.append(String(format: NSLocalizedString("Only the first %d parts were used.", comment: "AI repair"), maxParts)) }
        for var part in plan.parts.prefix(maxParts) {
            let bars = min(16, max(1, part.bars))
            if bars != part.bars { repairs.append(String(format: NSLocalizedString("%@ was given %d bars.", comment: "AI repair"), part.name, bars)) }
            part.bars = bars
            guard total + bars <= maxBars else { repairs.append(WholeSongStrings.t("%@ did not fit in 64 bars and was left out.", part.name)); continue }
            total += bars
            let role = part.role.lowercased()
            if !roles.contains(role) {
                part.role = roleName(RulesBackingComposer.role(of: part.name))
                repairs.append(WholeSongStrings.t("%@: the role “%@” is unknown and became %@.", part.name, String(role.prefix(16)), part.role))
            } else { part.role = role }
            parts.append(part)
        }
        guard let first = parts.first else { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no parts", comment: "AI composer")) }
        var base = Project(name: title.isEmpty ? "Whole song" : title, bars: first.bars)
        base.bpm = Double(tempo); base.keyRoot = root; base.minor = plan.key.mode == "minor"
        if !plan.scale.isEmpty {
            if let kind = ScaleCatalog.kind(plan.scale) { try ScaleEditing.setScale(kind, in: &base) }
            else { repairs.append(WholeSongStrings.t("The scale “%@” is unknown; the song stays in its key.", String(plan.scale.prefix(24)))) }
        }
        // 61: the melody instrument goes on the guide track the melody step adds, not on a new track here.
        var instruments = plan.instruments
        instruments?.melody = nil
        let backing = BackingPlan(title: base.name, tempo: tempo, key: .init(root: ClaudeBacking.roots[root], mode: base.minor ? "minor" : "major"),
                                  sections: parts.map(backingPart), explanation: plan.explanation, instruments: instruments,
                                  styleProfile: plan.styleProfile)
        return (parts, base, backing)
    }

    private static func composed(_ backing: BackingPlan, brief: WholeSongBrief, base: Project) throws -> ClaudeBacking.Result {
        let style = [brief.genre.map(\.title), brief.description].compactMap { $0 }.joined(separator: " ")
        // 65: the band of the style plays the chords and bass; the guide is the song's melody.
        var backingBrief = BackingBrief(style: style, mood: brief.mood?.title ?? "", keepKeyAndTempo: true, form: .free, variation: brief.variation)
        backingBrief.addsLead = false
        backingBrief.installedPacks = brief.installedPacks
        backingBrief.recent = brief.recent  // 74: the band's sounds differ from the last songs' (`Variety`)
        return try ClaudeBacking.candidate(backing, brief: backingBrief, project: base)
    }

    /// The composed song with its players, the singer's range and guide, and which parts are sung.
    private static func finished(_ plan: WholeSongPlan, brief: WholeSongBrief, parts: [WholeSongPlan.Part], base: Project, candidate: ClaudeBacking.Result, repairs: inout [String]) throws -> WholeSongDraft {
        repairs += candidate.repairs
        let melodyInstrument = self.melodyInstrument(plan.instruments?.melody, brief: brief, repairs: &repairs)
        var project = candidate.project
        project.name = base.name
        // 60: session players on in every part (manager D8: "Whole song" turns them on).
        for (index, part) in parts.enumerated() where index < project.sections.count {
            let players = sessionPlayers(part, repairs: &repairs)
            try BackingEditor.update([project.sections[index].id], in: &project) { $0.players = players }
        }
        let range = vocalRange(plan.vocal, repairs: &repairs)
        let guide = guideSounds.contains(plan.vocal.guide) ? plan.vocal.guide : "choir"
        if guide != plan.vocal.guide { repairs.append(WholeSongStrings.t("The guide sound “%@” is unknown; the choir sings it.", String(plan.vocal.guide.prefix(16)))) }
        var sings = parts.map(\.sings)
        if !sings.contains(true) {
            // A song to sing over needs a part to sing: the verses and choruses.
            sings = parts.map { ["verse", "prechorus", "chorus", "bridge"].contains($0.role) }
            repairs.append(WholeSongStrings.t("No part was marked as sung, so the verses and choruses are."))
        }
        // A11.6: the musician's melody belongs to its role; a song without that role keeps it in the first sung part.
        var lockedRole = brief.lockedMelody?.role
        if let role = lockedRole, !zip(parts, sings).contains(where: { $0.0.role == role && $0.1 }) {
            lockedRole = zip(parts, sings).first { $0.1 }?.0.role
            repairs.append(WholeSongStrings.t("Your melody has no %@ here, so it goes to the first sung part.", role))
        }
        // 84: the parts with their players, the key and the tempo are the app's, but for what the request names.
        AppMusic.record(&project, since: candidate.project, chose: [.form, .chords, .key, .tempo], given: .given(by: brief.text, in: project))
        try project.validate()
        var draft = WholeSongDraft(project: project, title: base.name, genre: brief.resolvedGenre ?? project.studioGenre, roles: parts.map(\.role), sings: sings,
                                   vocalRange: range, guideSound: guide, repairs: MelodyWriting.unique(repairs),
                                   explanation: String(plan.explanation.prefix(400)), lockedRole: lockedRole, melodyInstrument: melodyInstrument)
        draft.upgrades = candidate.upgrades
        return draft
    }

    /// 61 · The plan's melody instrument checked against the catalog (a kit is no melody): an id
    /// the catalog lacks is repaired or dropped (each listed), and a stand-in says so ("No bansuri
    /// in the library — the concert flute plays").
    static func melodyInstrument(_ asked: String?, brief: WholeSongBrief, repairs: inout [String]) -> String? {
        let value = (asked ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.lowercased() != "none" else { return nil }
        guard let found = InstrumentCatalog.repair(value, role: .melody), !found.entry.isKit else {
            repairs.append(String(format: NSLocalizedString("Claude suggested “%@”; there isn’t one, so the track keeps its sound.", comment: "AI repair"), String(value.prefix(32))))
            return nil
        }
        let note = InstrumentRequest.standInNote(forAsked: value, id: found.entry.id)
        if found.repaired, note == nil {
            repairs.append(String(format: NSLocalizedString("Claude suggested “%@”; there isn’t one, so it used %@.", comment: "AI repair"), String(value.prefix(32)), found.entry.localizedTitle))
        }
        repairs += InstrumentRequest.standInKeys(in: brief.text, playing: [found.entry.id]).map { InstrumentRequest.note($0) } + [note].compactMap { $0 }
        return found.entry.id
    }

    /// A plan part as the backing composer's part. The schema asks every part for a strumming
    /// hand; it only matters for the strum texture, so elsewhere it is dropped without a repair.
    static func backingPart(_ part: WholeSongPlan.Part) -> BackingPlan.Part {
        BackingPlan.Part(name: part.name, bars: part.bars, chords: part.chords, rhythm: part.rhythm, bass: part.bass, texture: part.texture,
                         energy: part.energy, feel: part.feel, strumHand: part.texture == ChordTexture.strum.rawValue ? part.strumHand : nil,
                         instrument: part.instrument)
    }

    static func roleName(_ role: RulesBackingComposer.Role) -> String {
        switch role { case .intro: "intro"; case .verse: "verse"; case .chorus: "chorus"; case .bridge: "bridge"; case .outro: "outro" }
    }

    /// The part's players: complexity and intensity 0–4 become 0…1 for drums, bass and keys.
    static func sessionPlayers(_ part: WholeSongPlan.Part, repairs: inout [String]) -> SessionPlayers {
        guard let wanted = part.players else {
            return SessionPlayers(drums: PlayerAxes(), bass: PlayerAxes(), keys: PlayerAxes(), fills: FillSettings(amount: .few), vocalSpace: part.sings ? .gentle : .off)
        }
        let complexity = min(4, max(0, wanted.complexity)), intensity = min(4, max(0, wanted.intensity))
        if complexity != wanted.complexity || intensity != wanted.intensity { repairs.append(WholeSongStrings.t("%@: the players were moved into 0–4.", part.name)) }
        let fills = FillAmount(rawValue: wanted.fills) ?? .few
        if FillAmount(rawValue: wanted.fills) == nil { repairs.append(WholeSongStrings.t("%@: fills “%@” are unknown; a few fills play.", part.name, String(wanted.fills.prefix(16)))) }
        let space = VocalSpace(rawValue: wanted.vocalSpace) ?? (part.sings ? .gentle : .off)
        if VocalSpace(rawValue: wanted.vocalSpace) == nil { repairs.append(WholeSongStrings.t("%@: room for the voice “%@” is unknown.", part.name, String(wanted.vocalSpace.prefix(16)))) }
        let axes = PlayerAxes(complexity: Double(complexity) / 4, intensity: Double(intensity) / 4)
        return SessionPlayers(drums: axes, bass: axes, keys: axes, fills: FillSettings(amount: fills), vocalSpace: space)
    }

    /// The singer's range in E3–D6, at least an octave wide.
    static func vocalRange(_ vocal: WholeSongPlan.Vocal, repairs: inout [String]) -> ClosedRange<Int> {
        let fallback = 57...76
        guard let low = NoteLine.pitch(vocal.low), let high = NoteLine.pitch(vocal.high), low < high else {
            repairs.append(WholeSongStrings.t("The vocal range was unclear; the guide sits in A3–E5."))
            return fallback
        }
        var clampedLow = max(vocalLimit.lowerBound, low), clampedHigh = min(vocalLimit.upperBound, high)
        if clampedHigh - clampedLow < 12 { clampedHigh = min(vocalLimit.upperBound, clampedLow + 12); clampedLow = max(vocalLimit.lowerBound, clampedHigh - 12) }
        if clampedLow != low || clampedHigh != high { repairs.append(WholeSongStrings.t("The vocal range was moved into E3–D6.")) }
        return clampedLow...clampedHigh
    }
}

// MARK: - Guide melodies (GuideMelodyTask's result)

public enum WholeSongMelody {
    /// The guide melody written over its parts and copied to their repeats; the locked melody
    /// (A11.6) goes to its role byte for byte. Each fix is listed once.
    public static func apply(_ plan: GuideMelodyPlan, to draft: WholeSongDraft, lockedMelody: WholeSongLockedMelody?) throws -> WholeSongDraft {
        var result = draft
        var repairs: [String] = []
        let targets = draft.melodyTargets
        var byPart: [Int: [NoteEvent]] = [:]
        for line in plan.lines.prefix(16) {
            let index = line.part - 1
            guard targets.contains(index) else {
                repairs.append(WholeSongStrings.t("Part %@ is not one the melody was asked for; it was skipped.", String(line.part))); continue
            }
            guard byPart[index] == nil else { repairs.append(WholeSongStrings.t("Part %@ was written twice; the first melody was kept.", String(line.part))); continue }
            let section = draft.project.sections[index]
            let bars = (section.start / barTicks)...((section.start + section.length) / barTicks - 1)
            let parsed = MelodyWriting.parse(line.bars, bars: bars, project: draft.project, loop: true)
            repairs += parsed.repairs
            byPart[index] = fold(parsed.notes, into: draft.vocalRange, project: draft.project, repairs: &repairs)
        }
        for index in targets where byPart[index] == nil {
            repairs.append(WholeSongStrings.t("%@ had no melody, so it has none.", draft.project.sections[index].name))
        }
        var project = draft.project
        try project.addMelody(name: WholeSongStrings.t("Guide melody"))
        let track = project.tracks.count - 1
        // 61: the plan's melody instrument plays the guide ("handpan and bansuri flute": the flute).
        if let id = draft.melodyInstrument { try? project.setInstrument(id, track: track) }
        var written: [Int: [NoteEvent]] = [:]
        for (index, notes) in byPart {
            written[index] = notes
            for copy in draft.repeats(of: index) { written[copy] = repeated(notes, length: project.sections[copy].length) }
        }
        var exactPart: Int?
        if let locked = lockedMelody, let role = draft.lockedRole, let first = draft.roles.firstIndex(of: role) {
            // A11.6: the musician's notes, exactly; repeats get the same notes (new ids).
            let length = project.sections[first].length
            let inside = locked.notes.filter { $0.tick >= 0 && $0.tick < length }
            if inside.count < locked.notes.count { repairs.append(WholeSongStrings.t("Notes of your melody outside %@ were left out.", project.sections[first].name)) }
            written[first] = inside
            exactPart = first
            for copy in draft.repeats(of: first) { written[copy] = repeated(inside, length: project.sections[copy].length) }
        }
        // 84: the app's own lines are remembered as such, the musician's (the locked role) never.
        let theirs = lockedMelody == nil ? [] : Set(draft.roles.indices.filter { draft.lockedRole != nil && draft.roles[$0] == draft.lockedRole })
        for (index, notes) in written where !theirs.contains(index) { place(notes, part: index, track: track, in: &project, exact: false) }
        AppMusic.record(&project, since: draft.project)
        for (index, notes) in written where theirs.contains(index) { place(notes, part: index, track: track, in: &project, exact: index == exactPart) }
        project.removeUnusedPatterns()
        try project.validate()
        result.project = project
        result.guideTrack = project.tracks[track].id
        result.repairs = MelodyWriting.unique(draft.repairs + repairs)
        return result
    }

    /// Notes moved by octaves into the singer's range (a handpan keeps its own notes).
    static func fold(_ notes: [NoteEvent], into range: ClosedRange<Int>, project: Project, repairs: inout [String]) -> [NoteEvent] {
        guard project.instrumentPitches == nil else { return notes }
        var moved = false
        let folded = notes.map { note -> NoteEvent in
            var copy = note
            while copy.pitch < range.lowerBound, copy.pitch + 12 <= 127 { copy.pitch += 12 }
            while copy.pitch > range.upperBound, copy.pitch - 12 >= range.lowerBound { copy.pitch -= 12 }
            if copy.pitch != note.pitch { moved = true }
            return copy
        }
        if moved { repairs.append(WholeSongStrings.t("Some notes were moved by an octave into the singer's range.")) }
        return folded
    }

    /// A part's notes for a repeat of `length` ticks: cut, or looped when the repeat is longer.
    static func repeated(_ notes: [NoteEvent], length: Int) -> [NoteEvent] {
        guard let span = notes.map({ $0.tick + $0.duration }).max(), span > 0 else { return [] }
        let period = max(barTicks, (span + barTicks - 1) / barTicks * barTicks)
        var result: [NoteEvent] = []
        var offset = 0
        while offset < length {
            for note in notes where note.tick + offset < length {
                var copy = note
                copy.id = UUID(); copy.tick += offset
                copy.duration = min(copy.duration, length - copy.tick)
                result.append(copy)
            }
            offset += period
        }
        return result
    }

    /// Writes a part's notes (ticks from its first bar) on the guide track; `exact` keeps them as
    /// they are (the musician's own melody), otherwise they are written like any generated melody.
    static func place(_ notes: [NoteEvent], part: Int, track: Int, in project: inout Project, exact: Bool) {
        let section = project.sections[part]
        var pattern = Pattern(length: section.length)
        pattern.notes = exact ? notes : notes.map { note in
            var copy = note
            copy.duration = max(1, min(note.duration, section.length - note.tick))
            copy.velocity = min(127, max(1, note.velocity))
            return copy
        }
        BeatMachine.place(pattern, on: track, section: section, in: &project)
    }
}

// MARK: - The words (LyricsDraftTask's result)

public enum WholeSongLyrics {
    /// The draft's lines fitted to the guide (LyricFit): words go to `Section.lyrics`, syllables onto
    /// the guide notes. A chorus written once is sung in every chorus. Lines that do not fit are
    /// marked, never rewritten.
    public static func apply(_ plan: LyricsDraftPlan, to draft: WholeSongDraft) throws -> WholeSongDraft {
        guard let track = draft.guideIndex else { throw GeneratorError.noMelody }
        var result = draft
        var repairs: [String] = []
        var lines: [Int: [String]] = [:]
        for part in plan.parts.prefix(16) {
            let index = part.part - 1
            guard draft.roles.indices.contains(index), draft.sings[index] else {
                repairs.append(WholeSongStrings.t("Words for part %@ were left out: nobody sings there.", String(part.part))); continue
            }
            guard lines[index] == nil else { continue }
            let text = part.lines.prefix(24).map { String($0.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces).prefix(120)) }.filter { !$0.isEmpty }
            if !text.isEmpty { lines[index] = text }
        }
        // A chorus (any role) written once: its repeats sing the same words.
        for index in draft.roles.indices where draft.sings[index] && lines[index] == nil {
            if let source = draft.roles.indices.first(where: { $0 < index && draft.roles[$0] == draft.roles[index] && lines[$0] != nil }), draft.roles[index] == "chorus" || draft.roles[index] == "prechorus" {
                lines[index] = lines[source]
            }
        }
        guard !lines.isEmpty else { throw GeneratorError.emptyAnswer }
        var project = draft.project
        var marks: [LyricFit.Mark] = []
        for index in lines.keys.sorted() {
            guard let text = lines[index] else { continue }
            let notes = draft.guideNotes(part: index)
            // A11.6: the musician's own melody never bends to the words; its lines are only marked.
            let own = draft.lockedRole != nil && draft.roles[index] == draft.lockedRole
            let fitted = LyricFit.fit(lines: text, to: notes, part: index, bends: !own)
            marks += fitted.marks
            if !notes.isEmpty && !own { WholeSongMelody.place(fitted.notes, part: index, track: track, in: &project, exact: true) }
            project.sections[index].lyrics = String(text.joined(separator: "\n").prefix(4000))
        }
        project.removeUnusedPatterns()
        AppMusic.record(&project, since: draft.project)   // 84: words edited after this are the musician's
        try project.validate()
        result.project = project
        result.lyricParts = lines.keys.sorted()
        result.fit = marks
        result.repairs = MelodyWriting.unique(draft.repairs + repairs)
        let title = plan.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { result.title = String(title.prefix(60)); result.project.name = result.title }
        return result
    }
}

// MARK: - Sound, mix and guide (rules on this iPhone)

public enum WholeSongRules {
    /// The loudness the song is mixed for (`MasterTarget.streaming`).
    public static let target = MasterTarget.streaming

    /// Sound and mix by rules: the genre's studio room with glue and the limiter, and, when
    /// "Recorded instruments by genre" is on, the genre's recorded instruments on tracks the plan
    /// left without a sound. Master target −14 LUFS (streaming).
    /// 65 · R: `words` is the request's style (as the plan's backing read it): its texture's bed goes
    /// under the guide, every part takes its place and the room its space (`Texture`).
    public static func sound(_ draft: WholeSongDraft, defaults: SoundDefaults, words: String = "") -> WholeSongDraft {
        var result = draft
        var project = draft.project
        project.setStudioMix(StudioMix.preset(for: draft.genre ?? project.studioGenre))
        if defaults.instruments, let genre = draft.genre { defaults.applyGenreInstruments(genre, to: &project) }
        if defaults.studioMix { defaults.applyStudioSounds(to: &project) }
        // 65: a bass or melody still without a sound gets a stand-in synth, and the parts take the
        // generated-song levels (the guide sets its own just after).
        // 84: "no synths" plays recorded instruments there.
        if !InstrumentRequest.synthRefusal(words).isEmpty { AudibleArrangement.voice(&project); MusicStyleProfile.finishWithoutSynths(&project, words: words) }
        AudibleArrangement.finish(&project)
        var texture = words.isEmpty ? TextureSpec.preset(for: draft.genre ?? project.studioGenre) : TextureSpec.preset(words: words)
        // 66: shaped by the request's style profile (`MusicStyleProfile.textureSpec`).
        if let profile = MusicStyleProfile.resolve(words: words) { texture = profile.textureSpec(texture, words: words) }
        let dressed = Set(project.tracks.map(\.id))
        Texture.apply(texture, to: &project, scope: .init(tracks: [], vocal: draft.guideTrack))
        // 66: the bed rests where the style's form rests the lead (an ostinato intro stays the chords
        // alone), as in a backing (`StyleForms.restAdded`).
        if StyleForms.enabled, !words.isEmpty { StyleForms.restAdded(&project, brief: BackingBrief(style: words, form: .free), since: dressed) }
        // 84: a bed nobody asked for is named in the notes.
        if !BackgroundWish(words).asked {
            result.repairs = MelodyWriting.unique(result.repairs + project.tracks.filter { !dressed.contains($0.id) && Texture.isBed($0) }.map(Texture.note(for:)))
        }
        // 64: an electronic beat with no recorded kit plays its synthesized machine (808, 909…),
        // staged with the song, never the built-in kit.
        if RecordedKits.enabled, let pads = try? RecordedKits.addMachine(to: &project, fallback: (draft.genre ?? project.studioGenre).flatMap(RecordedKits.machine(for:))) {
            result.sounds += pads.map { WholeSongSound(asset: $0.asset, data: $0.data) }
        }
        // 84: the sounds, the bed and its rests are the app's too; a melody the musician sang stays theirs.
        AppMusic.record(&project, since: draft.project, chose: .form)
        result.project = project
        return result
    }

    /// 64 · The sounds of `draft` its drum track plays (a machine's pads), kept when the guide's change.
    public static func drumSounds(_ draft: WholeSongDraft) -> [WholeSongSound] {
        let pads = Set(draft.project.tracks.filter { $0.role == .drums }.flatMap { ($0.padSamples ?? [:]).values })
        return draft.sounds.filter { pads.contains($0.asset) }
    }

    /// The guide: the melody on the "oo" choir pad (or a lead or keys, as the plan asks), a little
    /// under the band; muted when the musician turned the guide off.
    public static func guide(_ draft: WholeSongDraft, brief: WholeSongBrief) throws -> WholeSongDraft {
        guard let index = draft.guideIndex else { return draft }
        var result = draft
        // 61: a guide the plan gave a catalog instrument keeps it (no choir pad to stage).
        if let id = draft.melodyInstrument, result.project.tracks[index].studioSound == id {
            result.project.tracks[index].gain = -9
            result.project.tracks[index].mute = !brief.guide
            if brief.vocal { vocal(&result, track: index) }
            result.sounds = drumSounds(draft)
            AppMusic.record(&result.project, since: draft.project, chose: .form)
            try result.project.validate()
            return result
        }
        let synth: FactorySynth = switch draft.guideSound { case "lead": .analogLead; case "piano": .fmEPiano; default: .choir }
        let made = try synth.asset()
        result.project.tracks[index].instrumentSample = made.asset
        result.project.tracks[index].studioSound = nil
        result.project.tracks[index].synth = nil
        result.project.tracks[index].gain = -9
        result.project.tracks[index].mute = !brief.guide
        if brief.vocal { vocal(&result, track: index) }
        result.sounds = drumSounds(draft) + [WholeSongSound(asset: made.asset, data: made.data)]
        AppMusic.record(&result.project, since: draft.project, chose: .form)
        try result.project.validate()
        return result
    }

    /// 65 · "Guide vocal (sketch voice)": the guide track becomes the song's vocal (`VocalTopline.dress`): the guide
    /// singer sings it in front of the band, the words where Claude's draft gave them and "la", "loo" elsewhere.
    static func vocal(_ draft: inout WholeSongDraft, track index: Int) {
        let parts = VocalTopline.parts(roles: draft.roles, sings: draft.sings)
        VocalTopline.dress(&draft.project, track: index, roles: Dictionary(parts.map { ($0.section, $0.role) }, uniquingKeysWith: { first, _ in first }))
    }

    /// The guide on or off in the preview ("turn it off once you've recorded your voice").
    public static func setGuide(_ on: Bool, in draft: inout WholeSongDraft) {
        guard let index = draft.guideIndex else { return }
        draft.project.tracks[index].mute = !on
    }

    /// Another instrument on a track of the preview (an id from the catalog the track can play).
    public static func setInstrument(_ id: String, track index: Int, in draft: inout WholeSongDraft) throws {
        guard draft.project.tracks.indices.contains(index) else { throw MusicError.invalidProject }
        if draft.project.tracks[index].role == .drums { try draft.project.setKit(id) } else { try draft.project.setInstrument(id, track: index) }
    }

    /// "Sing over it": an audio track "Voice" for the lead vocal, Clean vocal processing and 20 %
    /// room (design §5.5). The vocal studio arms it (`Session.openVocalStudio(arm:)`).
    public static func addVoiceTrack(to project: inout Project) throws {
        let id = try AudioTrackEditing.addTrack(named: WholeSongStrings.t("Voice"), to: &project)
        guard let index = project.audioTracks?.firstIndex(where: { $0.id == id }) else { return }
        project.audioTracks?[index].kind = .vocal
        project.audioTracks?[index].inserts = VocalChainPreset.clean.chain
        project.audioTracks?[index].sends = AudioSends(room: 0.20, delay: 0)
        AudioTrackEditing.normalize(&project)
        try project.validate()
    }

    /// The candidate moved onto the new empty project (its id, revision and, when the musician
    /// typed one, its name), so applying it is one history step and one Undo brings the empty
    /// project back. Always a new project (manager decision: never over a song with music).
    public static func rebase(_ candidate: Project, onto empty: Project, name: String? = nil) -> Project {
        var result = candidate
        result.id = empty.id
        result.revision = empty.revision
        result.schemaVersion = result.requiredSchemaVersion
        let typed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !typed.isEmpty { result.name = String(typed.prefix(60)) }
        return result
    }

    /// The first chorus (else the first sung part), where "Sing over it" starts.
    public static func singingStart(_ draft: WholeSongDraft) -> Int? {
        draft.roles.firstIndex(of: "chorus") ?? draft.sings.firstIndex(of: true)
    }
}

// MARK: - The run: steps, rows, sources and spend

/// One "Build the song": the steps in order, who does each (Claude or this iPhone), what Claude
/// cost, and the candidate so far. A pure state machine; the app runs the requests.
public struct WholeSongRun: Sendable {
    public enum Engine: Sendable, Equatable { case claude, iphone }
    public enum Source: Sendable, Equatable { case claude, iphone }

    public private(set) var brief: WholeSongBrief
    public private(set) var engine: Engine
    public private(set) var state: WholeSongState = .idle
    public private(set) var sources: [WholeSongStep: Source] = [:]
    public private(set) var usage: [ClaudeUsage] = []
    public private(set) var draft: WholeSongDraft?
    /// The words did not come; the song is built without them (design §5.6).
    public private(set) var lyricsFailed = false
    /// The song before its words, so "Different lyrics" fits the new words to the guide as written.
    public private(set) var melodyDraft: WholeSongDraft?

    public init(brief: WholeSongBrief, engine: Engine) { self.brief = brief; self.engine = engine }

    /// The steps of this run: the lyrics only with Claude and words.
    public var steps: [WholeSongStep] {
        WholeSongStep.allCases.filter { $0 != .lyrics || (engine == .claude && brief.writesLyrics) || sources[.lyrics] != nil || lyricsFailed }
    }
    public var current: WholeSongStep? { if case .working(let step) = state { step } else { nil } }
    public var isReady: Bool { state == .ready }
    /// Who does (or did) a step.
    public func source(of step: WholeSongStep) -> Source {
        sources[step] ?? (step.usesClaude && engine == .claude ? .claude : .iphone)
    }
    public func isDone(_ step: WholeSongStep) -> Bool { sources[step] != nil }

    /// Starts the first step.
    @discardableResult public mutating func start() -> WholeSongStep? {
        state = .working(.plan)
        return .plan
    }

    /// A step finished: its draft, who made it and what Claude cost. Returns the next step, or nil
    /// when the song is ready.
    @discardableResult public mutating func complete(_ step: WholeSongStep, draft: WholeSongDraft, source: Source, usage: ClaudeUsage? = nil) -> WholeSongStep? {
        guard current == step else { return current }
        self.draft = draft
        if step == .melody { melodyDraft = draft }
        sources[step] = source
        if let usage { self.usage.append(usage) }
        return advance()
    }

    /// A step failed. The words failing is not fatal: the song goes on without them.
    @discardableResult public mutating func fail(_ step: WholeSongStep, retryable: Bool = true) -> WholeSongStep? {
        guard current == step else { return current }
        if step == .lyrics {
            lyricsFailed = true
            return advance()
        }
        state = .failed(step, retryable: retryable)
        return nil
    }

    /// Claude spent tokens on a request whose answer could not be used.
    public mutating func spent(_ usage: ClaudeUsage) { self.usage.append(usage) }

    /// "Retry step": the failed step again, with Claude.
    @discardableResult public mutating func retry() -> WholeSongStep? {
        guard case .failed(let step, _) = state else { return nil }
        state = .working(step)
        return step
    }

    /// "Finish on this iPhone": the failed step and the rest by rules, without words.
    @discardableResult public mutating func finishOnIPhone() -> WholeSongStep? {
        guard case .failed(let step, _) = state else { return nil }
        engine = .iphone
        state = .working(step)
        return step
    }

    /// "Different lyrics": the words again (a new variation), then the rules steps after them.
    @discardableResult public mutating func againLyrics() -> WholeSongStep? {
        guard state == .ready || state == .stopped, engine == .claude, brief.writesLyrics, draft != nil else { return nil }
        brief.variation += 1
        lyricsFailed = false
        for step in [WholeSongStep.lyrics, .sound, .guide] { sources[step] = nil }
        if let melodyDraft { draft = melodyDraft }
        state = .working(.lyrics)
        return .lyrics
    }

    /// "Stop": nothing is applied.
    public mutating func stop() { if !isReady { state = .stopped } }

    /// The guide on or off: the ready song now and the guide step of any later pass.
    public mutating func setGuide(_ on: Bool) {
        brief.guide = on
        adjust { WholeSongRules.setGuide(on, in: &$0) }
    }

    /// A change the preview makes to the ready song (the guide on or off, a track's instrument).
    public mutating func adjust(_ change: (inout WholeSongDraft) throws -> Void) rethrows {
        guard var edited = draft else { return }
        try change(&edited)
        draft = edited
    }

    private mutating func advance() -> WholeSongStep? {
        guard let next = steps.first(where: { sources[$0] == nil && !($0 == .lyrics && lyricsFailed) }) else {
            state = .ready
            return nil
        }
        state = .working(next)
        return next
    }

    /// Dollars spent on Claude in this run.
    public var spent: Double { usage.reduce(0) { $0 + $1.dollars } }
    public var requests: Int { usage.count }
    public var tokens: Int { usage.reduce(0) { $0 + $1.inputTokens + $1.outputTokens + $1.cacheReadTokens + $1.cacheWriteTokens } }

    /// The kinds of data Claude gets in this run, asked for once before the first request.
    public var scopes: ClaudeDataScope {
        guard engine == .claude else { return [] }
        var scope: ClaudeDataScope = [.music, .notes]
        if brief.writesLyrics { scope.insert(.words) }
        return scope
    }
}

/// The six lines of "Build the song" (design §5.3). Form, chords and instruments come from the plan.
public enum WholeSongRow: Int, CaseIterable, Sendable {
    case form, chords, instruments, melody, lyrics, mix
    public var step: WholeSongStep {
        switch self {
        case .form, .chords, .instruments: .plan
        case .melody: .melody
        case .lyrics: .lyrics
        case .mix: .sound
        }
    }
    /// English key in `WholeSong.strings`.
    public var title: String {
        switch self {
        case .form: "Form and tempo"
        case .chords: "Chords"
        case .instruments: "Instruments"
        case .melody: "Melody"
        case .lyrics: "Lyrics draft"
        case .mix: "Mix"
        }
    }
    /// The row under which a failed step's "Retry" and "Finish on this iPhone" sit (its last row).
    public static func failureRow(_ step: WholeSongStep) -> WholeSongRow {
        switch step {
        case .plan: .instruments
        case .melody: .melody
        case .lyrics: .lyrics
        case .sound, .guide: .mix
        }
    }
    public enum Status: Sendable, Equatable { case waiting, working, done, failed }
}

extension WholeSongRun {
    /// The rows this run shows (no lyrics row without words).
    public var rows: [WholeSongRow] { WholeSongRow.allCases.filter { $0 != .lyrics || steps.contains(.lyrics) } }

    public func status(_ row: WholeSongRow) -> WholeSongRow.Status {
        let steps: [WholeSongStep] = row == .mix ? [.sound, .guide] : [row.step]
        if row == .lyrics && lyricsFailed { return .failed }
        if case .failed(let step, _) = state, steps.contains(step) { return .failed }
        if steps.allSatisfy(isDone) { return .done }
        if let current, steps.contains(current) { return .working }
        return .waiting
    }

    /// Who does a row's work, said in words on the row ("Claude" or "iPhone").
    public func source(of row: WholeSongRow) -> Source { source(of: row.step) }
}

// MARK: - What it costs

/// The price of a whole song, from a token budget per request (the measured costs in
/// `docs/ai/CLAUDE_COMPOSER.md`: a heavy Opus request ≈ $0.023–0.053; a cached repeat about a
/// quarter). Shown before the run, summed from `ClaudeUsage` while it runs and after.
public enum WholeSongCost {
    public struct Estimate: Equatable, Sendable {
        /// Requests: the steps, plus one retry.
        public var requests: ClosedRange<Int>
        public var low: Double
        public var high: Double
    }

    /// Tokens of the shared primer (about 3.5 characters a token: ids and numbers are dense).
    static var primerTokens: Int { ClaudePrimer.text.utf8.count * 2 / 7 }
    static func instructionTokens(_ step: WholeSongStep) -> Int {
        switch step {
        case .plan: SongPlanTask.instructions.utf8.count * 2 / 7
        case .melody: GuideMelodyTask.instructions.utf8.count * 2 / 7
        case .lyrics: LyricsDraftTask.instructions.utf8.count * 2 / 7
        case .sound, .guide: 0
        }
    }
    /// The request itself (the description, the song digest, the phrases) and a typical answer.
    static func budget(_ step: WholeSongStep) -> (content: Int, output: Int) {
        switch step {
        case .plan: (350, 1_400)
        case .melody: (1_100, 1_500)
        case .lyrics: (650, 650)
        case .sound, .guide: (0, 0)
        }
    }

    /// One request: the primer read from the cache or written to it (the first request of a song),
    /// the task's own block written the first time, the answer typical or half as long again.
    public static func request(_ step: WholeSongStep, model: ClaudeModelChoice, writesPrimer: Bool, long: Bool) -> Double {
        guard step.usesClaude else { return 0 }
        let price = model.pricePerMillion
        let (content, output) = budget(step)
        let primer = Double(primerTokens) * (writesPrimer ? price.input * 1.25 : model.cacheReadPerMillion)
        let block = Double(instructionTokens(step)) * (long ? price.input * 1.25 : model.cacheReadPerMillion)
        let answer = Double(output) * (long ? 1.5 : 1) * price.output
        return (primer + block + Double(content) * price.input + answer) / 1_000_000
    }

    /// The price of a song before it starts: low with everything cached and typical answers, high
    /// with the caches written and long answers.
    public static func estimate(model: ClaudeModelChoice, lyrics: Bool) -> Estimate {
        let steps: [WholeSongStep] = lyrics ? [.plan, .melody, .lyrics] : [.plan, .melody]
        let low = steps.reduce(0) { $0 + request($1, model: model, writesPrimer: false, long: false) }
        let high = steps.enumerated().reduce(0) { $0 + request($1.element, model: model, writesPrimer: $1.offset == 0, long: true) }
        return Estimate(requests: steps.count...(steps.count + 1), low: low, high: high)
    }

    /// The worst case with one retry of the dearest step (the primer is cached by then).
    public static func withRetry(model: ClaudeModelChoice, lyrics: Bool) -> Double {
        let steps: [WholeSongStep] = lyrics ? [.plan, .melody, .lyrics] : [.plan, .melody]
        let retry = steps.map { request($0, model: model, writesPrimer: false, long: true) }.max() ?? 0
        return estimate(model: model, lyrics: lyrics).high + retry
    }
}

// MARK: - What each row says when done

public enum WholeSongSummary {
    /// "Verse · Chorus · Verse · Chorus · Bridge · Chorus · 92 BPM · D minor".
    public static func form(_ project: Project) -> String {
        (project.sections.map(\.name) + ["\(Int(project.bpm.rounded())) BPM", project.keyName]).joined(separator: " · ")
    }

    /// "Verse: Dm · B♭ · F · C" (the first sung part).
    public static func chords(_ draft: WholeSongDraft) -> String {
        let index = draft.sings.firstIndex(of: true) ?? 0
        guard draft.project.sections.indices.contains(index) else { return "" }
        let section = draft.project.sections[index]
        let symbols = BackingEditor.chordSlots(draft.project, sectionID: section.id).prefix(6).map(\.chord.symbol)
        return section.name + ": " + symbols.joined(separator: " · ")
    }

    /// "Electric piano, soft bass, brushes": what each track plays.
    public static func instruments(_ project: Project) -> String {
        let names = project.tracks.map { track -> String in
            if let entry = InstrumentCatalog.entry(track.studioSound) { return entry.localizedTitle }
            return track.displayName
        }
        return MelodyWriting.unique(names).joined(separator: ", ")
    }

    /// "Chorus: notes 32, A3–D5".
    public static func melody(_ draft: WholeSongDraft) -> String {
        let index = draft.roles.firstIndex(of: "chorus") ?? draft.melodyTargets.first ?? 0
        let notes = draft.guideNotes(part: index)
        guard let low = notes.map(\.pitch).min(), let high = notes.map(\.pitch).max(), draft.project.sections.indices.contains(index) else { return "" }
        return WholeSongStrings.t("%@: notes %@, %@–%@", draft.project.sections[index].name, String(notes.count), SongDigest.pitchName(low), SongDigest.pitchName(high))
    }

    /// "Parts with words: 3 · lines: 18".
    public static func lyrics(_ draft: WholeSongDraft) -> String {
        let lines = draft.lyricParts.reduce(0) { $0 + (draft.project.sections[$1].lyrics?.split(separator: "\n").count ?? 0) }
        return WholeSongStrings.t("Parts with words: %@ · lines: %@", String(draft.lyricParts.count), String(lines))
    }

    /// "Studio, room: A little · −14 LUFS".
    public static func mix(_ project: Project) -> String {
        let room = project.studioMix?.room ?? project.proposedStudioMix.room
        let lufs = String(format: "%.0f", WholeSongRules.target.lufs).replacingOccurrences(of: "-", with: "−")
        return WholeSongStrings.t("Studio, room: %@ · %@ LUFS", NSLocalizedString(room.title, comment: "Studio room"), lufs)
    }

    /// "3:12": the song's length at its tempo.
    public static func duration(_ project: Project) -> String {
        let seconds = Int((Double(project.length) / Double(ppq) * 60 / max(1, project.bpm)).rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
