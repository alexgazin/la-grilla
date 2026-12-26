import Foundation

// MARK: - 57 · Mixing in words

/// "Drums quieter, more space", "бас громче, аккорды левее": mix changes from Russian or English
/// words, as song actions of mix kinds (track gain and pan, master tweaks, space, limiter).
public enum MixWords {
    public struct Parsed: Equatable, Sendable {
        public var actions: [SongAction]
        /// Parts of the request that were not understood.
        public var unknown: [String]
    }

    enum Lexicon {
        static let drums = ["drum", "барабан", "ударн", "бит", "kick", "бочк", "snare", "hats", "hihat", "хэт", "хет", "перкус", "percussion", "beat"]
        static let bass = ["bass", "бас"]
        static let chords = ["chord", "аккорд", "harmony", "гармон", "keys", "клавиш", "pad", "пэд", "piano", "пианин", "фортепиан"]
        static let melody = ["melod", "мелод", "lead", "лид", "flute", "флейт", "handpan", "хэндпан", "ханг", "solo", "соло"]
        static let louder = ["louder", "loud", "boost", "raise", "громче", "погромче", "громк", "прибав", "подними", "поднять", "усиль"]
        static let quieter = ["quieter", "softer", "quiet", "lower", "тише", "потише", "тихо", "убав", "приглуш", "опусти", "ослаб"]
        static let much = ["much", "lot", "намного", "гораздо", "сильно", "сильнее", "значительно"]
        static let bit = ["bit", "slightly", "little", "touch", "чуть", "немного", "слегка", "капельк", "чуточк"]
        static let brighter = ["brighter", "bright", "crisper", "ярче", "звонче", "светлее"]
        static let warmer = ["warmer", "warm", "darker", "теплее", "тепл", "темнее", "глуше"]
        static let space = ["space", "spacious", "reverb", "echo", "wet", "простор", "пространств", "реверб", "эхо", "объем", "воздух"]
        static let less = ["less", "fewer", "меньше", "убер", "убра", "без", "no"]
        static let drier = ["drier", "dry", "суше", "сух"]
        static let left = ["left", "левее", "влево", "слева", "налево", "лев"]
        static let right = ["right", "правее", "вправо", "справа", "направо"]
        static let center = ["center", "centre", "middle", "центр", "посередин", "середин"]
        static let wider = ["wider", "wide", "stereo", "шире", "широк", "стерео"]
        static let narrower = ["narrower", "mono", "моно"]
        static let filler: Set<String> = ["the", "a", "an", "my", "our", "мои", "наши", "все", "all"]
        static let limiter = ["limiter", "limit", "лимитер", "лимит"]
        /// 58: «как в студии», «студийно», "studio mix".
        static let studio = ["studio", "студи"]
        static let off = ["off", "no", "without", "disable", "выключ", "отключ", "убер", "без", "сними"]
        static let spaces: [(String, [String])] = [("hall", ["hall", "зал"]), ("plate", ["plate", "плейт", "пластин"]), ("room", ["room", "комнат"]), ("spring", ["spring", "пружин"])]
        static let joiners: Set<String> = ["and", "then", "plus", "also", "и", "а", "потом", "затем", "плюс", "также"]
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "." || $0 == "%") }).map(String.init)
    }

    static func has(_ words: [String], _ stems: [String]) -> Bool { words.contains { word in stems.contains { stem in word.hasPrefix(stem) } } }

    /// dB written in the clause ("+2 dB", "на 3 дб", "−4db"), as a size.
    static func decibels(_ words: [String]) -> Double? {
        for (index, word) in words.enumerated() {
            let unitAfter = index + 1 < words.count && ["db", "дб", "децибел"].contains { words[index + 1].hasPrefix($0) }
            var token = word
            var unitInside = false
            for unit in ["db", "дб"] where token.hasSuffix(unit) { token = String(token.dropLast(unit.count)); unitInside = true }
            guard unitAfter || unitInside, let value = Double(token.replacingOccurrences(of: ",", with: ".")) else { continue }
            return abs(value)
        }
        return nil
    }

    public static func parse(_ text: String, project: Project) -> [SongAction] { understand(text, project: project).actions }

    public static func understand(_ text: String, project: Project) -> Parsed {
        var actions: [SongAction] = [], unknown: [String] = []
        var clauses: [[String]] = []
        for sentence in text.components(separatedBy: CharacterSet(charactersIn: ",;.!?\n")) {
            var current: [String] = []
            for word in words(sentence) {
                if Lexicon.joiners.contains(word) { if !current.isEmpty { clauses.append(current); current = [] }; continue }
                current.append(word)
            }
            if !current.isEmpty { clauses.append(current) }
        }
        // 85: "ghost notes", «снейр с оттяжкой», "more swing": how the drums are played (`DrumTouch`).
        func played(_ touch: DrumTouchWords) -> [SongAction] {
            let new = touch.applied(to: project.drumTouch ?? DrumTouch(), automatic: nil, written: DrumTouch.writtenSwing(of: project))
            return [(touch.ghosts != nil, "ghosts", new.ghosts), (touch.swing != nil, "swing", new.swing), (touch.movesSnare, "snare", new.snareOffset ?? 0)]
                .compactMap { said, value, amount in said ? amount.map { SongAction(kind: "setDrumTouch", value: value, amount: $0) } : nil }
        }
        let hasDrums = SongActionResolver.track("drums", in: project) != nil, all = DrumTouchWords(text)
        if hasDrums, all.isWhole { return Parsed(actions: played(all), unknown: []) }
        var carried: [String] = []
        for clause in clauses {
            var targets = carried
            for (role, stems) in [("drums", Lexicon.drums), ("bass", Lexicon.bass), ("chords", Lexicon.chords), ("melody", Lexicon.melody)] where has(clause, stems) && !targets.contains(role) {
                targets.append(role)
            }
            let before = actions.count, notesBefore = unknown.count
            let touch = DrumTouchWords(clause.joined(separator: " "))
            if hasDrums, !touch.isEmpty {
                actions += played(touch)
                carried = []
                continue
            }
            if touch.namesOther {
                unknown.append(clause.joined(separator: " "))
                carried = []
                continue
            }
            let scale = has(clause, Lexicon.much) ? 2.0 : has(clause, Lexicon.bit) ? 0.5 : 1.0
            func track(_ role: String) -> Int? { SongActionResolver.track(role, in: project) }
            func pan(_ role: String, by delta: Double?, to value: Double? = nil) {
                guard let index = track(role) else { unknown.append(String(format: NSLocalizedString("No %@ track in this song.", comment: "Mix words"), NSLocalizedString(role.capitalized, comment: "Track role"))); return }
                let target = value ?? min(1, max(-1, project.tracks[index].pan + (delta ?? 0)))
                actions.append(SongAction(kind: "trackPan", value: role, amount: (target * 100).rounded() / 100))
            }
            let drier = has(clause, Lexicon.drier) || (has(clause, Lexicon.space) && has(clause, Lexicon.less))
            let roomier = !drier && has(clause, Lexicon.space) && !Lexicon.spaces.contains(where: { has(clause, $0.1) })
            if VocalMixWords.mentionsVoice(clause), let preset = VocalMixWords.preset(for: clause.joined(separator: " ")) {
                // 60: «голос как на радио», "warmer vocal", "lo-fi vocal": the vocal track's chain preset.
                if SongActionResolver.vocalTrack(in: project) != nil { actions.append(SongAction(kind: "setVocalChain", value: preset.rawValue)) }
                else { unknown.append(WholeSongStrings.t("No vocal track in this song.")) }
            } else if has(clause, Lexicon.studio) {
                // 58: the studio mix on (the song's room, or its genre's; "drier"/"more space" in
                // the same words pick Dry/Spacious) or off ("studio off", «без студии»).
                let room: StudioRoom = drier ? .dry : roomier ? .spacious : project.proposedStudioMix.room
                actions.append(SongAction(kind: "setStudioMix", value: has(clause, Lexicon.off) ? "off" : room.rawValue))
            } else if has(clause, Lexicon.limiter) {
                actions.append(SongAction(kind: "setLimiter", value: has(clause, Lexicon.off) ? "off" : "on"))
            } else {
                for (value, stems) in Lexicon.spaces where has(clause, stems) { actions.append(SongAction(kind: "setSpace", value: value)) }
                let louder = has(clause, Lexicon.louder) || clause.contains("up"), quieter = has(clause, Lexicon.quieter) || clause.contains("down")
                if louder != quieter {
                    let size = min(6, decibels(clause) ?? 3 * scale)
                    if targets.isEmpty {
                        let tweak = louder ? "louder" : "quieter"
                        for _ in 0..<(scale > 1 ? 2 : 1) { actions.append(SongAction(kind: "masterTweak", value: tweak)) }
                    } else {
                        for role in targets {
                            if track(role) == nil { unknown.append(String(format: NSLocalizedString("No %@ track in this song.", comment: "Mix words"), NSLocalizedString(role.capitalized, comment: "Track role"))); continue }
                            actions.append(SongAction(kind: "trackGain", value: role, amount: louder ? size : -size))
                        }
                    }
                }
                if has(clause, Lexicon.brighter) { actions.append(SongAction(kind: "masterTweak", value: "brighter")) }
                if has(clause, Lexicon.warmer) { actions.append(SongAction(kind: "masterTweak", value: "warmer")) }
                // 58: with the studio mix on, «суше» and «просторнее» move its room a step (two for
                // "much"); at the end of the scale, and without the studio, the master echo moves.
                let steps = scale > 1 ? 2 : 1
                if drier {
                    if let room = project.studioMix?.room, room != .dry {
                        actions.append(SongAction(kind: "setStudioMix", value: (steps > 1 ? room.drier.drier : room.drier).rawValue))
                    } else {
                        for _ in 0..<steps { actions.append(SongAction(kind: "masterTweak", value: "drier")) }
                    }
                } else if roomier {
                    if let room = project.studioMix?.room, room != .spacious {
                        actions.append(SongAction(kind: "setStudioMix", value: (steps > 1 ? room.roomier.roomier : room.roomier).rawValue))
                    } else {
                        for _ in 0..<steps { actions.append(SongAction(kind: "masterTweak", value: "moreSpace")) }
                    }
                }
                let roles = targets.isEmpty ? ["chords"] : targets
                if has(clause, Lexicon.left) { for role in roles { pan(role, by: -0.3 * scale) } }
                else if has(clause, Lexicon.right) { for role in roles { pan(role, by: 0.3 * scale) } }
                else if has(clause, Lexicon.center) { for role in roles { pan(role, by: nil, to: 0) } }
                if has(clause, Lexicon.wider) {
                    pan("chords", by: nil, to: -0.35 * min(2, scale))
                    if track("melody") != nil { pan("melody", by: nil, to: 0.35 * min(2, scale)) }
                } else if has(clause, Lexicon.narrower) {
                    pan("chords", by: nil, to: 0)
                    if track("melody") != nil { pan("melody", by: nil, to: 0) }
                }
            }
            if actions.count == before && unknown.count == notesBefore {
                let names = Lexicon.drums + Lexicon.bass + Lexicon.chords + Lexicon.melody
                let other = clause.filter { word in !Lexicon.filler.contains(word) && !names.contains { stem in word.hasPrefix(stem) } }
                if other.isEmpty && !targets.isEmpty {
                    // Only part names: they belong to the next change ("drums and bass louder").
                    carried = targets
                    continue
                }
                unknown.append(clause.joined(separator: " "))
            }
            carried = []
        }
        return Parsed(actions: actions, unknown: unknown)
    }

    /// The song with the actions applied in order (those that don't fit are skipped).
    public static func candidate(_ actions: [SongAction], project: Project) -> Project {
        var result = project
        _ = SongActionResolver.apply(actions, to: &result)
        return result
    }
}

// MARK: - 60 · Mixing a voice in words

/// "Как на радио", "теплее", "lo-fi vocal": the vocal chain preset a phrase about a voice names
/// (architect A1.6). `VocalChainPreset.named(_:)` (group V) answers first; this RU/EN table covers
/// what it leaves. In the vocal inspector every phrase is about the voice; in the song's "Mix in
/// words" a clause needs a word for the voice («голос», "vocal") so "warmer" alone stays the master's.
public enum VocalMixWords {
    /// Stems that name the voice.
    static let voice = ["vocal", "voice", "singer", "вокал", "голос", "пени", "певц", "певиц"]
    /// Stems per preset, most specific first (a phrase naming two takes the first in this list).
    static let table: [(VocalChainPreset, [String])] = [
        (.lofi, ["lofi", "lo-fi", "лофи", "лоу-фай", "винтаж", "vintage", "кассет", "tape", "грязн", "dirty", "old-school"]),
        (.radio, ["radio", "радио", "телефон", "phone", "megaphone", "мегафон", "рупор"]),
        (.rap, ["rap", "рэп", "реп", "hip-hop", "хип-хоп", "читк", "punchy", "напорист", "агрессив", "aggressive", "upfront"]),
        (.pop, ["pop", "поп", "brighter", "bright", "ярче", "ярк", "блестящ", "glossy", "shiny", "airy", "воздушн"]),
        (.warm, ["warm", "тепл", "мягч", "мягк", "smooth", "бархат", "velvet", "уютн", "cozy"]),
        (.clean, ["clean", "чист", "чище", "natural", "естествен", "прозрачн", "transparent"]),
    ]

    static func words(_ phrase: String) -> [String] { MixWords.words(phrase) }

    /// True when the words name the voice.
    public static func mentionsVoice(_ words: [String]) -> Bool { MixWords.has(words, voice) }

    /// The preset a phrase names, or nil.
    public static func preset(for phrase: String) -> VocalChainPreset? {
        if let named = VocalChainPreset.named(phrase) { return named }
        let tokens = words(phrase)
        // «как на радио» before «ярче»: the most specific preset wins.
        return table.first { MixWords.has(tokens, $0.1) }?.0
    }
}

// MARK: - 57 · Mixing in words with Claude

public struct MixWordsPlan: Codable, Equatable, Sendable {
    public var explanation: String
    public var actions: [SongAction]
    public init(explanation: String, actions: [SongAction]) { self.explanation = explanation; self.actions = actions }
}

public struct MixWordsResult: Sendable {
    public var project: Project
    public var actions: [SongAction]
    public var rows: [String]
}

public enum MixWordsTask: ClaudeTask {
    public struct Input: Sendable {
        public var text: String
        public var project: Project
        public var language: String
        public var variation: Int
        public init(text: String, project: Project, language: String, variation: Int = 0) {
            self.text = text; self.project = project; self.language = language; self.variation = variation
        }
    }
    public typealias Plan = MixWordsPlan
    public typealias Output = MixWordsResult

    public static let profile = ClaudeTaskProfile(id: "mix-words", tier: .light, maxTokens: 4000, scopes: [.music])

    public static let instructions = """
    TASK: MIX CHANGES FROM WORDS
    Turn the musician's words about the mix into song actions of mix kinds only: trackGain (a change in dB, −6…6), \
    trackPan (the new pan, −1 left … 1 right), masterTweak, setSpace, setLimiter, setStudioMix, setVocalChain; and setDrumTouch for how the drums are played.
    - setStudioMix: value dry|little|spacious turns the studio mix on with that shared room (glue and the limiter come with it); \
    value off turns it off. "Like a studio", "finished", "polished" → the room in the Studio line; "drier"/"more space" with the studio on → one room step.
    - setVocalChain: only when there is a Vocal line and the words are about the voice: clean, pop (bright, airy), rap (upfront, \
    punchy), warm, radio (narrow, like a phone) or lofi (dark, saturated).
    - Small steps: 1.5–3 dB for "a bit" or a plain "louder", up to 6 dB for "much".
    - Tracks are named chords, drums, bass or melody N, exactly as in the Mix line; a name in brackets is what the musician calls that track ("the flute" → the track named Flute). Answer with the id before the bracket.
    - explanation: one short sentence.
    """

    public static var schema: JSONValue {
        Schema.object(["explanation": Schema.string("One short sentence in the musician's language"), "actions": Schema.array(SongAction.schema)])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let project = input.project
        var lines = [ClaudePipeline.header(task: "mix changes from words", language: input.language, variation: input.variation)]
        lines.append("Request: " + MusicianWords.sent(input.text))
        lines.append(SongDigest.text(project, focus: .song, detail: [.mix]))
        let fx = project.masterFX ?? MasterFX()
        lines.append("Master: space \(fx.space?.title.lowercased() ?? "room"), echo \(String(format: "%.2f", fx.delayWet)), limiter \(fx.limiter == true ? "on" : "off")")
        let studio = project.studioMix.map { "on, room \($0.room.rawValue)" } ?? "off (its room would be \(project.proposedStudioMix.room.rawValue))"
        lines.append("Studio: " + studio)
        // 60: the vocal track's processing, only when the song has a recorded voice (never its audio).
        if let index = SongActionResolver.vocalTrack(in: project), let track = project.audioTracks?[index] {
            lines.append("Vocal: processing \(track.inserts?.preset?.rawValue ?? (track.inserts == nil ? "none" : "custom"))")
        }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> MixWordsPlan? {
        let actions = MixWords.parse(input.text, project: input.project)
        return actions.isEmpty ? nil : MixWordsPlan(explanation: NSLocalizedString("Understood on this iPhone.", comment: "Mix words"), actions: actions)
    }

    public static func fixturePlan(_ input: Input) -> MixWordsPlan {
        MixWordsPlan(explanation: "Fixture: drums a little softer and more space.", actions: [SongAction(kind: "trackGain", value: "drums", amount: -3), SongAction(kind: "masterTweak", value: "moreSpace")])
    }

    public static func result(_ plan: MixWordsPlan, input: Input) throws -> ClaudeTaskResult<MixWordsResult> {
        try input.project.validate()
        var candidate = input.project, applied: [SongAction] = [], rows: [String] = [], repairs: [String] = []
        for var action in plan.actions.prefix(10) {
            guard action.isMix || action.kind == "setDrumTouch" else { repairs.append(String(format: NSLocalizedString("Not a mix change, left out: %@", comment: "AI repair"), action.describe(in: input.project))); continue }
            if action.kind == "trackGain" {
                let clamped = min(6, max(-6, action.amount))
                if clamped != action.amount { repairs.append(String(format: NSLocalizedString("A change of %+.1f dB was moved into ±6 dB.", comment: "AI repair"), action.amount)); action.amount = clamped }
            }
            if action.kind == "trackPan" { action.amount = min(1, max(-1, action.amount)) }
            if action.kind == "setStudioMix", !SongAction.studioMixValues.contains(action.value) {
                // 58: Claude names a room only; an unknown one ("huge") becomes the song's room.
                let room = candidate.proposedStudioMix.room
                repairs.append(String(format: NSLocalizedString("An unknown room “%@” was replaced with “%@”.", comment: "AI repair"),
                                      String(action.value.prefix(24)), NSLocalizedString(room.title, comment: "Studio room")))
                action.value = room.rawValue
            }
            do { try SongActionResolver.apply(action, to: &candidate); applied.append(action); rows.append(action.describe(in: input.project)) }
            catch { repairs.append(String(format: NSLocalizedString("Skipped: %@", comment: "AI repair"), action.describe(in: input.project))) }
        }
        guard !applied.isEmpty else { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no mix change", comment: "AI composer")) }
        return ClaudeTaskResult(output: MixWordsResult(project: candidate, actions: applied, rows: rows), explanation: String(plan.explanation.prefix(300)), repairs: repairs, baseRevision: input.project.revision)
    }
}
