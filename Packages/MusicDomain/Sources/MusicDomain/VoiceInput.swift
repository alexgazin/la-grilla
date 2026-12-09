import Foundation

// MARK: - 60 · Voice 2.0 (group G, architect A11.3, design §21)
//
// Speech is recognised on the iPhone by our own recognizer (whisper.cpp, MIT; the weights are a model pack). It
// writes text only, and the text takes the same paths as typing: the phrase parsers on this iPhone first, Claude
// only as text and only after a tap. Nothing here hears audio; these are pure functions of words.

/// The recognition language (Settings › Voice). Auto picks Russian or English, never another language.
public enum VoiceLanguage: String, CaseIterable, Codable, Sendable {
    case auto, ru, en
    /// `LG_SPEECH_AUTO / LG_SPEECH_RU / LG_SPEECH_EN` of `GrillaSpeech.h`.
    public var speechCode: Int32 { switch self { case .auto: 0; case .en: 1; case .ru: 2 } }
    public static func fromSpeechCode(_ code: Int32) -> VoiceLanguage { code == 2 ? .ru : code == 1 ? .en : .auto }
    /// "RU" / "EN" on the listening strip; nil while Auto has not heard a phrase yet.
    public var badge: String? { switch self { case .auto: nil; case .ru: "RU"; case .en: "EN" } }
}

/// Where push-to-talk was pressed (design §21.1.1).
public enum VoiceEntry: String, CaseIterable, Sendable {
    case assistant, commands, chord, wholeSong, handsFree
    /// The design's identifier of the talk button.
    public var identifier: String {
        switch self {
        case .assistant: "speech.talk.assistant"
        case .commands: "speech.talk.commands"
        case .chord: "speech.talk.chord"
        case .wholeSong: "song.dictate"
        case .handsFree: "speech.hands-free.indicator"
        }
    }
    /// Longest phrase in seconds before listening stops by itself ("30 seconds: I stopped").
    public var limitSeconds: Double { self == .handsFree ? HandsFreePolicy.maximumCommandSeconds : 30 }
    /// Free text that lands in a field (the Assistant's request, Whole Song's description), as opposed to commands.
    public var isDictation: Bool { self == .assistant || self == .wholeSong }
}

/// Text normalisation shared by the parsers and the accuracy gate: lower case, ё → е, punctuation stripped,
/// spoken numbers as digits, single spaces.
public enum VoiceText {
    public static func normalize(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let kept = String(lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "#" || scalar == "-" || scalar == "+" { return Character(scalar) }
            return " "
        })
        // A hyphen between words ("ninety-two") stays for the number reader; a loose one goes.
        let numbered = SpokenNumbers.normalize(kept)
        let words = numbered.split(separator: " ").map { word -> String in
            let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            return trimmed.contains(where: { $0.isLetter }) ? trimmed.replacingOccurrences(of: "-", with: " ") : trimmed
        }
        return words.joined(separator: " ").split(separator: " ").joined(separator: " ")
    }

    /// Words of the normalised text.
    public static func words(_ text: String) -> [String] { normalize(text).split(separator: " ").map(String.init) }
}

// MARK: - Hands-free commands

/// The parts a level command can name ("louder drums", «тише бас»).
public enum VoicePart: String, CaseIterable, Codable, Sendable {
    case drums, bass, chords, melody, voice
    /// The MIDI track role it changes; nil for the voice (audio tracks).
    public var trackRole: TrackRole? {
        switch self { case .drums: .drums; case .bass: .bass; case .chords: .harmony; case .melody: .melody; case .voice: nil }
    }
    /// English key in `Voice.strings`.
    public var titleKey: String {
        switch self { case .drums: "drums"; case .bass: "bass"; case .chords: "chords"; case .melody: "melody"; case .voice: "voice" }
    }
}

/// One whitelisted hands-free command (design §21.2.1). None of them is destructive, and none asks Claude.
public enum HandsFreeCommand: Equatable, Sendable {
    case stop, play, again, record
    case tempo(Int)
    /// ±3 dB on every track of a part.
    case level(VoicePart, Double)
    case undo, redo, stopListening

    /// While a vocal is being recorded only these work: the rest of the words belong to the take.
    public var worksWhileRecordingVocal: Bool { self == .stop || self == .again }
    /// One Undo step.
    public var changesTheSong: Bool {
        switch self { case .tempo, .level: true; default: false }
    }
}

/// The words of the hands-free whitelist, Russian and English. A phrase counts only when it is the whole
/// utterance (a short isolated command), so «стоп» in the middle of a sung line never stops anything.
public enum HandsFreeGrammar {
    static let stop: Set = ["стоп", "стой", "остановись", "останови", "stop", "pause", "пауза"]
    static let play: Set = ["играй", "играть", "плей", "старт", "play", "start"]
    static let again: Set = ["еще раз", "сначала", "заново", "again", "from top", "1 more time", "once more"]
    static let record: Set = ["запиши", "записывай", "запись", "record", "start recording"]
    static let undo: Set = ["отмени", "отмена", "отменить", "undo"]
    static let redo: Set = ["верни", "вернуть", "redo"]
    static let stopListening: Set = ["хватит слушать", "перестань слушать", "не слушай", "stop listening"]
    static let tempoWords: Set = ["темп", "tempo", "bpm", "бпм"]
    static let louder: Set = ["громче", "louder", "up"]
    static let softer: Set = ["тише", "softer", "quieter", "down"]
    static let partWords: [VoicePart: Set<String>] = [
        .drums: ["барабаны", "барабан", "ударные", "drums", "drum"],
        .bass: ["бас", "басы", "bass"],
        .chords: ["аккорды", "гармония", "клавиши", "chords", "harmony", "keys"],
        .melody: ["мелодия", "мелодию", "лид", "melody", "lead"],
        .voice: ["голос", "вокал", "voice", "vocal", "vocals"],
    ]
    /// Politeness and verbs that do not change the command.
    static let fillers: Set = ["пожалуйста", "please", "сделай", "make", "the", "turn", "a", "bit", "чуть", "немного", "ok", "окей"]

    /// Level change of one command in dB.
    public static let levelStep = 3.0

    /// The command a whole utterance says, or nil.
    public static func parse(_ text: String) -> HandsFreeCommand? {
        var words = VoiceText.words(text).filter { !fillers.contains($0) }
        // "стоп стоп", "stop, stop": a repeated word is still one command.
        words = words.reduce(into: [String]()) { result, word in if result.last != word { result.append(word) } }
        guard !words.isEmpty, words.count <= 4 else { return nil }
        let phrase = words.joined(separator: " ")
        if stopListening.contains(phrase) { return .stopListening }
        if stop.contains(phrase) { return .stop }
        if play.contains(phrase) { return .play }
        if again.contains(phrase) { return .again }
        if record.contains(phrase) { return .record }
        if undo.contains(phrase) { return .undo }
        if redo.contains(phrase) { return .redo }
        if let tempo = tempo(words) { return .tempo(tempo) }
        if let level = level(words) { return level }
        return nil
    }

    /// "темп 90", "tempo 92", "90 bpm".
    static func tempo(_ words: [String]) -> Int? {
        guard words.count == 2 else { return nil }
        let numbers = words.compactMap { Int($0) }
        guard numbers.count == 1, words.contains(where: { tempoWords.contains($0) }), let value = numbers.first,
              (40...240).contains(value) else { return nil }
        return value
    }

    /// "громче барабаны", "drums louder", «тише бас».
    static func level(_ words: [String]) -> HandsFreeCommand? {
        guard words.count == 2 else { return nil }
        let direction: Double? = words.contains(where: { louder.contains($0) }) ? 1 : words.contains(where: { softer.contains($0) }) ? -1 : nil
        guard let direction else { return nil }
        for part in VoicePart.allCases where words.contains(where: { partWords[part]?.contains($0) == true }) {
            return .level(part, direction * levelStep)
        }
        return nil
    }

    /// The GBNF grammar hands-free decodes with (architect A11.2): the output is always a whitelisted phrase, so
    /// lyrics and noise cannot turn into a different command. Whisper writes a leading space and a capital first
    /// letter; numbers come as digits. Greedy grammar decoding is myopic (the gate saw «громче барабаны» forced
    /// into «Верни»), so hands-free ranks the whole whitelist with `lg_speech_command` instead (60-G2); the grammar
    /// stays available.
    public static func gbnf(_ language: VoiceLanguage) -> String {
        func alternatives(_ phrases: [String]) -> String { phrases.map { "\"\($0)\"" }.joined(separator: " | ") }
        let number = "number ::= [1-2]? [0-9] [0-9]"
        switch language {
        case .ru:
            let fixed = ["Стоп", "Стой", "Играй", "Ещё раз", "Еще раз", "Сначала", "Заново", "Запиши", "Отмени", "Верни", "Хватит слушать"]
            return """
            root ::= " " command [.!]?
            command ::= \(alternatives(fixed)) | tempo | level
            tempo ::= "Темп " number
            level ::= ("Громче" | "Тише") " " part
            part ::= \(alternatives(["барабаны", "бас", "аккорды", "мелодия", "голос"]))
            \(number)
            """
        case .en, .auto:
            let fixed = ["Stop", "Play", "Again", "From the top", "One more time", "Record", "Start recording", "Undo", "Redo", "Stop listening"]
            return """
            root ::= " " command [.!]?
            command ::= \(alternatives(fixed)) | tempo | level
            tempo ::= "Tempo " number
            level ::= ("Louder" | "Softer" | "Quieter") " " part
            part ::= \(alternatives(["drums", "bass", "chords", "melody", "vocals", "voice"]))
            \(number)
            """
        }
    }

    /// The whitelisted phrases as Whisper writes them, ranked against the audio (`lg_speech_command`, A11.2): the fixed
    /// commands with the synonyms people say («Стой», "Pause"), every level command, and "tempo N" for each tempo
    /// number the free text heard (the native ranking adds every number 40…240 itself, `numberPrefix`). The fixed
    /// part is shared with the speech gate as scripts/speech/candidates-<ru|en>.txt.
    public static func candidates(_ language: VoiceLanguage, heard: String = "") -> [String] {
        var phrases = whitelist(language)
        let numbers = VoiceText.words(heard).compactMap { Int($0) }.filter { tempoRange.contains($0) }
        for number in Set(numbers).sorted() { phrases.append(numberPrefix(language) + String(number)) }
        return phrases
    }

    /// The fixed whitelist hands-free ranks (60-G2): every command once, plus the distinct words people say for stop,
    /// again and record on their own («Стой», «Заново», "Pause", "Start recording"), so they are not forced into
    /// another command. Synonyms of a part or a direction ("Quieter drums", «Тише ударные») land on the same command
    /// anyway, by sound and spelling, and every extra phrase costs decoding time and a confuser (the gate measured
    /// this list better than one with every synonym).
    public static func whitelist(_ language: VoiceLanguage) -> [String] {
        let ru = language == .ru
        let fixed = ru ? ["Стоп", "Стой", "Пауза", "Играй", "Ещё раз", "Сначала", "Заново", "Запиши", "Отмени", "Верни", "Хватит слушать"]
                       : ["Stop", "Pause", "Play", "Again", "From the top", "One more time", "Record", "Start recording", "Undo", "Redo", "Stop listening"]
        let parts = ru ? ["барабаны", "бас", "аккорды", "мелодия", "голос"] : ["drums", "bass", "chords", "melody", "vocals"]
        let directions = ru ? ["Громче", "Тише"] : ["Louder", "Softer"]
        return fixed + directions.flatMap { direction in parts.map { part in direction + " " + part } }
    }

    /// Tempo commands go from 40 to 240 BPM.
    public static let tempoRange = 40...240
    /// "Темп " / "Tempo ": the number phrases of the whitelist.
    public static func numberPrefix(_ language: VoiceLanguage) -> String { language == .ru ? "Темп " : "Tempo " }

    /// How much the free text's spelling counts beside the audio score in `choose` (60-G2 speech gate).
    public static let spellingWeight = 3.0
    /// A free text decoded with at least `otherPhraseConfidence` whose spelling is this far from the chosen phrase is
    /// another phrase ("Show history.", «Открой микс.»), not a misheard command: the choice stays unsure.
    public static let otherPhraseSimilarity = 0.3
    public static let otherPhraseConfidence = 0.5

    /// Hands-free's choice (A11.2, 60-G2): every whitelisted phrase's audio score (`lg_speech_command`: log-probability
    /// with half the decoder's own liking for the phrase taken off, per √token) plus `spellingWeight` × how close the
    /// free text is to it by spelling, turned into a posterior over the phrases. The best phrase and its posterior,
    /// which `HandsFreePolicy` holds to the confidence threshold; capped at 0.5 ("Didn't catch that") when the free
    /// text, decoded with `heardConfidence`, is clearly another phrase. Nil when nothing was said (empty free text) or
    /// nothing was ranked.
    public static func choose(heard: String, ranked: [RankedPhrase], heardConfidence: Double = 0) -> (phrase: String, confidence: Double)? {
        let free = Array(VoiceText.normalize(heard))
        let scored = ranked.filter { $0.score > -1e8 }
        guard !free.isEmpty, !scored.isEmpty else { return nil }
        let similarities = scored.map { entry -> Double in
            let target = Array(VoiceText.normalize(entry.phrase))
            return 1 - Double(editDistance(free, target)) / Double(max(free.count, target.count, 1))
        }
        let totals = zip(scored, similarities).map { pair in pair.0.score + spellingWeight * pair.1 }
        guard let peak = totals.max(), let best = totals.firstIndex(of: peak) else { return nil }
        let sum = totals.reduce(0) { partial, total in partial + exp(total - peak) }
        var confidence = 1 / sum
        if similarities[best] < otherPhraseSimilarity && heardConfidence >= otherPhraseConfidence { confidence = min(confidence, 0.5) }
        return (scored[best].phrase, confidence)
    }

    /// The whitelisted phrase closest to a misheard free text by spelling ("Икрай" → «Играй», "Тем 140" →
    /// «Темп 140», "Lighter drums" → "Louder drums") and the similarity 0…1 (1 − edit distance / length). The speech
    /// gate found this first step, before ranking the audio, the most reliable fallback.
    public static func closest(_ text: String, language: VoiceLanguage) -> (phrase: String, similarity: Double)? {
        let heard = Array(VoiceText.normalize(text))
        guard !heard.isEmpty, language != .auto else { return nil }
        var best: (String, Double)?
        for candidate in candidates(language, heard: text) {
            let target = Array(VoiceText.normalize(candidate))
            let similarity = 1 - Double(editDistance(heard, target)) / Double(max(heard.count, target.count, 1))
            if similarity > (best?.1 ?? -1) { best = (candidate, similarity) }
        }
        return best.map { (phrase: $0.0, similarity: $0.1) }
    }

    /// The minimum similarity `closest` needs to count.
    public static let closestSimilarity = 0.5

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count), current = previous
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count { current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// The decoder's vocabulary prompt for hands-free and the palette: the command words in both languages.
    public static func prompt(_ language: VoiceLanguage) -> String {
        switch language {
        case .ru: "Стоп. Играй. Ещё раз. Запиши. Темп 90. Громче барабаны. Тише бас. Отмени. Верни. Хватит слушать."
        case .en: "Stop. Play. Again. Record. Tempo 90. Louder drums. Softer bass. Undo. Redo. Stop listening."
        case .auto: "Стоп. Темп 90. Громче барабаны. Stop. Tempo 90. Louder drums."
        }
    }
}

/// One whitelisted phrase and its audio score from `lg_speech_command` (higher is better; not a probability).
public struct RankedPhrase: Codable, Equatable, Sendable {
    public var phrase: String
    public var score: Double
    public init(phrase: String, score: Double) { self.phrase = phrase; self.score = score }
}

/// What the microphone heard as one utterance, with the pauses the front end measured around it.
public struct HeardUtterance: Equatable, Sendable {
    public var text: String
    /// exp(mean token log-probability) of the recognizer, 0…1.
    public var confidence: Double
    public var start: Double, end: Double
    public var quietBefore: Double, quietAfter: Double
    public init(text: String, confidence: Double, start: Double = 0, end: Double = 1, quietBefore: Double = 1, quietAfter: Double = 1) {
        self.text = text; self.confidence = confidence; self.start = start; self.end = end; self.quietBefore = quietBefore; self.quietAfter = quietAfter
    }
    public var seconds: Double { max(0, end - start) }
}

/// The state hands-free listens in.
public struct HandsFreeContext: Equatable, Sendable {
    public var headphones: Bool
    public var playing: Bool
    public var recordingVocal: Bool
    /// Seconds since the transport stopped (nil while it plays, or before it ever played).
    public var secondsSinceStop: Double?
    public init(headphones: Bool, playing: Bool, recordingVocal: Bool = false, secondsSinceStop: Double? = nil) {
        self.headphones = headphones; self.playing = playing; self.recordingVocal = recordingVocal; self.secondsSinceStop = secondsSinceStop
    }
}

public enum HandsFreeDecision: Equatable, Sendable {
    case run(HandsFreeCommand)
    /// It sounded like a command, but not clearly enough: "Didn't catch that; say it again?".
    case unsure
    case ignore
}

/// The manager's rules for hands-free (BUILD60 §3): headphones only, no wake word by default, only isolated short
/// commands, while a vocal records only "stop" and "again" at confidence ≥ 0.9, listening for 30 s after Stop.
public enum HandsFreePolicy {
    public static let listenAfterStopSeconds = 30.0
    public static let quietAroundSeconds = 0.35
    public static let minimumCommandSeconds = 0.2
    public static let maximumCommandSeconds = 2.5
    public static let confidence = 0.6
    public static let recordingConfidence = 0.9
    /// "Didn't catch that" at most this often.
    public static let unsureIntervalSeconds = 10.0
    /// Hands-free stops after this long without a command (architect A11.4).
    public static let idleTimeoutSeconds = 600.0

    /// Whether the microphone listens at all now: with headphones, while the song plays or records and for
    /// 30 seconds after Stop.
    public static func listens(_ context: HandsFreeContext) -> Bool {
        guard context.headphones else { return false }
        if context.playing || context.recordingVocal { return true }
        guard let since = context.secondsSinceStop else { return false }
        return since < listenAfterStopSeconds
    }

    /// A short phrase said on its own, with a pause before and after.
    public static func isIsolated(_ heard: HeardUtterance) -> Bool {
        heard.quietBefore >= quietAroundSeconds && heard.quietAfter >= quietAroundSeconds
            && heard.seconds >= minimumCommandSeconds && heard.seconds <= maximumCommandSeconds
    }

    public static func decide(_ heard: HeardUtterance, context: HandsFreeContext) -> HandsFreeDecision {
        guard listens(context), isIsolated(heard) else { return .ignore }
        guard let command = HandsFreeGrammar.parse(heard.text) else { return .ignore }
        if context.recordingVocal {
            // Lyrics are full of command words: only "stop" and "again", and only when clearly said.
            guard command.worksWhileRecordingVocal else { return .ignore }
            return heard.confidence >= recordingConfidence ? .run(command) : .ignore
        }
        if heard.confidence >= confidence { return .run(command) }
        return heard.confidence >= confidence * 0.5 ? .unsure : .ignore
    }

    /// Where a take that "stop" ended should end: 0.1 s before the word began, so the word is not in the take.
    /// Times are seconds on the same clock (the take's start and the command's onset).
    public static func trimmedTakeEnd(takeStart: Double, commandOnset: Double, recordedEnd: Double) -> Double {
        min(recordedEnd, max(takeStart, commandOnset - 0.1))
    }
}

// MARK: - Push-to-talk: the palette and the Assistant

/// "Say an action" (design §21.1.3): the 59 rule. A clear match (score ≥ 0.9) runs at once with one Undo,
/// except deleting a take, anything that opens Claude, and leaving the song; otherwise the list stays for a tap.
public enum VoiceCommandPolicy {
    public static let autoRunScore = 0.9
    static let neverAutoRun: Set<CommandID> = [.deleteLastTake, .newProject, .projects, .trash, .aiComposer, .mixWords, .explainSong, .publishText]

    public static func autoRun(_ matches: [CommandMatch]) -> CommandMatch? {
        guard let best = matches.first, best.score >= autoRunScore, !neverAutoRun.contains(best.command) else { return nil }
        // A missing value would open a sheet instead of acting: list it instead.
        if CommandCatalog.descriptor(best.command).parameter != nil, best.argument == nil { return nil }
        return best
    }

    /// The palette's query for a transcript: digits for spoken numbers ("темп девяносто два" → "темп 92").
    public static func query(_ transcript: String) -> String {
        SpokenNumbers.normalize(transcript.trimmingCharacters(in: .whitespacesAndNewlines)).trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
    }
}

/// What the Assistant will do with a spoken request (design §21.1.3, the `speech.understood` row).
public enum VoiceUnderstanding: Equatable, Sendable {
    /// The rules on this iPhone do it, free: "On this iPhone: tempo 90".
    case onDevice(String)
    /// It goes to Claude as text, and only after Send: "I'll send it to Claude as text · about $0.004".
    case claude
}

public enum AssistantVoice {
    /// Routes the transcript exactly as typed text is routed (`AssistantRoute`), so a spoken request never
    /// reaches Claude by itself.
    public static func understand(_ transcript: String, project: Project, selectedSectionID: UUID?) -> VoiceUnderstanding {
        let text = VoiceCommandPolicy.query(transcript)
        let route = AssistantRoute.route(text, project: project, selectedSectionID: selectedSectionID)
        return route.usesClaude ? .claude : .onDevice(text)
    }
}

// MARK: - Chords by voice

/// "Change by voice" in the chord editor (design §21.1.3): «ре минор септ», "D minor seven", «сделай мажор»,
/// "add the ninth", «бас ми». Returns the new chord symbol (checked by `Chord.parse`), or nil.
public enum SpokenChord {
    static let letters: [String: String] = ["c": "C", "d": "D", "e": "E", "f": "F", "g": "G", "a": "A", "b": "B", "h": "B",
                                            "си": "B", "до": "C", "ре": "D", "ми": "E", "фа": "F", "соль": "G", "ля": "A",
                                            "see": "C", "dee": "D", "gee": "G", "bee": "B", "ay": "A"]
    static let sharpWords: Set = ["диез", "sharp", "#"]
    static let flatWords: Set = ["бемоль", "flat"]

    public static func apply(_ transcript: String, to current: String) -> String? {
        let words = VoiceText.words(transcript)
        guard !words.isEmpty else { return nil }
        var root: String?, rootIndex = -1
        // «сделай мажор», "add the ninth", "make it minor": an edit of the current chord, not a new root.
        let editing = ["сделай", "добавь", "добавить", "поставь", "make", "add", "change"].contains(words[0])
        for (index, word) in words.enumerated() where !editing {
            if index > 0, ["бас", "bass", "over"].contains(words[index - 1]) { continue }
            if word == "a", index != 0 { continue } // the English article
            if let letter = letters[word] { root = letter; rootIndex = index; break }
            // "am", "f#m", "eb" typed or heard as one token
            if let first = word.first.map(String.init), let letter = letters[first], word.count <= 4, word.count > 1,
               (try? Chord.parse(letter + word.dropFirst())) != nil {
                return validated(letter + word.dropFirst())
            }
        }
        var symbol: String
        var modifiers = words
        if let root {
            var name = root
            if rootIndex + 1 < words.count, sharpWords.contains(words[rootIndex + 1]) { name += "#" }
            if rootIndex + 1 < words.count, flatWords.contains(words[rootIndex + 1]) { name += "b" }
            symbol = name + quality(words) + extensionSuffix(words, base: quality(words))
            modifiers = []
        } else {
            guard let parsed = try? Chord.parse(current) else { return nil }
            symbol = parsed.symbol
        }
        // Edits of the current chord: «сделай мажор», "make it minor", "add the ninth", «бас ми».
        if !modifiers.isEmpty {
            guard let edited = edit(symbol, words: modifiers) else { return nil }
            symbol = edited
        }
        if let bass = bassNote(words) { symbol = symbol.split(separator: "/").first.map(String.init).map { $0 + "/" + bass } ?? symbol }
        return validated(symbol)
    }

    static func validated(_ symbol: String) -> String? {
        guard let chord = try? Chord.parse(symbol) else { return nil }
        return chord.symbol
    }

    static func quality(_ words: [String]) -> String {
        let has = { (set: Set<String>) in words.contains(where: { set.contains($0) }) }
        let minor = has(["минор", "minor", "минорный", "moll", "min", "m"])
        if has(["уменьшенный", "diminished", "dim"]) { return "dim" }
        if has(["увеличенный", "augmented", "aug"]) { return "aug" }
        if has(["sus", "сус", "задержание"]) { return words.contains(where: { $0 == "2" }) ? "sus2" : "sus4" }
        return minor ? "m" : ""
    }

    static func extensionSuffix(_ words: [String], base: String) -> String {
        let has = { (set: Set<String>) in words.contains(where: { set.contains($0) }) }
        let seventh = has(["септ", "септаккорд", "seven", "seventh", "7"])
        let majorSeventh = has(["мажорный", "maj", "major"]) && seventh && base == ""
        if has(["девять", "nine", "ninth", "нона", "9"]) { return base == "m" ? "9" : (majorSeventh ? "maj9" : "9") }
        if majorSeventh { return "maj7" }
        if seventh { return base == "dim" ? "7" : "7" }
        return ""
    }

    static func edit(_ symbol: String, words: [String]) -> String? {
        guard let chord = try? Chord.parse(symbol) else { return nil }
        let rootName = Chord.roots[chord.root]
        let has = { (set: Set<String>) in words.contains(where: { set.contains($0) }) }
        if has(["мажор", "major", "мажорный"]) { return rootName }
        if has(["минор", "minor", "минорный"]) { return rootName + "m" }
        if has(["девятую", "девятая", "ninth", "nine", "9"]) { return rootName + (chord.quality == .minor || chord.quality == .m7 ? "m9" : "add9") }
        if has(["септ", "септиму", "seventh", "seven", "7"]) { return rootName + (chord.quality == .minor ? "m7" : "7") }
        if bassNote(words) != nil { return symbol }
        return nil
    }

    static func bassNote(_ words: [String]) -> String? {
        for (index, word) in words.enumerated() where ["бас", "bass", "over"].contains(word) && index + 1 < words.count {
            if let letter = letters[words[index + 1]] {
                var name = letter
                if index + 2 < words.count, sharpWords.contains(words[index + 2]) { name += "#" }
                if index + 2 < words.count, flatWords.contains(words[index + 2]) { name += "b" }
                return name
            }
        }
        return nil
    }
}

// MARK: - Dictation vocabulary

public enum VoicePrompts {
    /// A static prompt of the app's music vocabulary for free dictation (chord symbols, part names, command
    /// words), so "припев" and "Dm7" come out spelled as the app writes them.
    public static func dictation(_ language: VoiceLanguage) -> String {
        switch language {
        case .ru: "Припев, куплет, бридж, интро. Аккорды Am, Dm7, G, C. Темп 90. Сделай припев плотнее и добавь струнные."
        case .en: "Chorus, verse, bridge, intro. Chords Am, Dm7, G, C. Tempo 90. Make the chorus fuller and add strings."
        case .auto: "Припев, куплет, chorus, verse. Am, Dm7, G, C. Темп 90, tempo 90."
        }
    }
}
