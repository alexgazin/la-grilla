import Testing
import Foundation
@testable import MusicDomain

/// 60 · Voice 2.0 (group G, architect B2 `SpeechCorpusTests`, A11.2 gate): WER and intent accuracy computed with the
/// app's own normaliser (lower case, ё → е, punctuation stripped, spoken numbers as digits) and parsers (hands-free
/// grammar, then the command palette). With `GRILLA_SPEECH_REPORTS` set (scripts/speech/bench.py), it reads the
/// bench's transcripts, writes metrics.json and holds the default model to the gate; without it, it checks the metric
/// code on a tiny fixture.
struct SpeechCorpusTests {
    struct Item: Decodable {
        var id: String, lang: String, kind: String, condition: String, reference: String, text: String
        var confidence: Double
        /// Round 1: the hands-free ranking of the whitelist (`lg_speech_score`) and its posterior, for command items.
        var scoredText: String?
        var scoredPosterior: Double?
        /// 60-G2: every whitelisted phrase's audio score from `lg_speech_command` (the app's hands-free path).
        var ranked: [RankedPhrase]?
    }

    /// What hands-free hears from an item, as `SpeechEngine.transcribeCommand` does: the choice of
    /// `HandsFreeGrammar.choose` when the whitelist was ranked, else the free text (a clear whitelisted phrase, which
    /// the native side does not rank) with its own confidence. Nil for reports of round 1 (no `ranked`).
    static func handsFreeChoice(_ item: Item) -> (phrase: String, confidence: Double)? {
        guard let ranked = item.ranked, !item.text.isEmpty else { return nil }
        return HandsFreeGrammar.choose(heard: item.text, ranked: ranked, heardConfidence: item.confidence) ?? (item.text, item.confidence)
    }

    /// What the app hears from an item: a hands-free phrase takes the hands-free path (free decoding and the
    /// whitelist ranked on the same encoder pass, then `HandsFreeGrammar.choose`, A11.2); anything else is "Say an
    /// action" (free text into the command palette). Reports of round 1 (no `ranked`) keep the round-1 path.
    static func heardIntent(_ item: Item) -> String {
        if HandsFreeGrammar.parse(item.reference) != nil {
            if item.ranked != nil { return handsFreeChoice(item).map { intent($0.phrase) } ?? "none" }
            if HandsFreeGrammar.parse(item.text) != nil { return intent(item.text) }
            let language: VoiceLanguage = item.lang == "ru" ? .ru : .en
            if let near = HandsFreeGrammar.closest(item.text, language: language), near.similarity >= HandsFreeGrammar.closestSimilarity {
                return intent(near.phrase)
            }
            if !item.text.isEmpty, let scored = item.scoredText, (item.scoredPosterior ?? 0) >= 0.6 { return intent(scored) }
            return intent(item.text)
        }
        return intent(item.text)
    }

    /// Word edit distance (substitutions, insertions, deletions).
    static func edits(_ reference: [String], _ hypothesis: [String]) -> Int {
        if reference.isEmpty { return hypothesis.count }
        if hypothesis.isEmpty { return reference.count }
        var previous = Array(0...hypothesis.count), current = previous
        for i in 1...reference.count {
            current[0] = i
            for j in 1...hypothesis.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (reference[i - 1] == hypothesis[j - 1] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return previous[hypothesis.count]
    }

    /// The action a phrase asks for: a hands-free command, else the palette's best clear match, else none.
    static func intent(_ text: String) -> String {
        if let command = HandsFreeGrammar.parse(text) { return "hands-free:\(command)" }
        let matches = CommandMatcher.rank(VoiceCommandPolicy.query(text))
        if let best = matches.first, best.score >= 0.6 { return "palette:\(best.command.rawValue):\(String(describing: best.argument))" }
        return "none"
    }

    struct Metrics: Codable, Equatable {
        var intentClean = 0.0, intentMusic5 = 0.0, intentMusic0 = 0.0, intentMusic = 0.0
        /// Clean commands split by path: hands-free whitelist and "Say an action" (palette).
        var intentHandsFreeClean = 0.0, intentPaletteClean = 0.0, intentHandsFreeMusic5 = 0.0
        var werRU = 0.0, werEN = 0.0, werCommandsClean = 0.0
        var commandItems = 0, dictationItems = 0, unparsedReferences = 0
        var misheard: [String] = []
        /// 60-G2, the policy's view (`HandsFreePolicy.confidence`): hands-free phrases whose right command would run,
        /// whose wrong command would run (a false run), and palette phrases said during hands-free that would run a
        /// hands-free command (they must not).
        var handsFreeRunsRightClean = 0.0, handsFreeRunsRightMusic5 = 0.0
        var handsFreeWrongRunsClean = 0, handsFreeWrongRunsMusic5 = 0
        var paletteFalseRuns = 0, paletteItems = 0
    }

    static func metrics(_ items: [Item]) -> Metrics {
        var m = Metrics()
        func accuracy(_ subset: [Item]) -> Double {
            var right = 0, total = 0
            for item in subset {
                let expected = intent(item.reference)
                guard expected != "none" else { continue }
                total += 1
                if heardIntent(item) == expected { right += 1 }
            }
            return total > 0 ? Double(right) / Double(total) : 0
        }
        func wer(_ subset: [Item]) -> Double {
            var errors = 0, words = 0
            for item in subset {
                let reference = VoiceText.words(item.reference), hypothesis = VoiceText.words(item.text)
                errors += edits(reference, hypothesis)
                words += reference.count
            }
            return words > 0 ? Double(errors) / Double(words) : 0
        }
        let commands = items.filter { $0.kind == "command" }, dictation = items.filter { $0.kind == "dictation" && $0.condition == "clean" }
        m.commandItems = commands.count
        m.dictationItems = dictation.count
        m.unparsedReferences = Set(commands.filter { intent($0.reference) == "none" }.map(\.reference)).count
        m.intentClean = accuracy(commands.filter { $0.condition == "clean" })
        m.intentMusic5 = accuracy(commands.filter { $0.condition == "music+5" })
        m.intentMusic0 = accuracy(commands.filter { $0.condition == "music+0" })
        m.intentMusic = m.intentMusic5
        let handsFree = commands.filter { HandsFreeGrammar.parse($0.reference) != nil }
        m.intentHandsFreeClean = accuracy(handsFree.filter { $0.condition == "clean" })
        m.intentHandsFreeMusic5 = accuracy(handsFree.filter { $0.condition == "music+5" })
        m.intentPaletteClean = accuracy(commands.filter { HandsFreeGrammar.parse($0.reference) == nil && $0.condition == "clean" })
        m.werRU = wer(dictation.filter { $0.lang == "ru" })
        m.werEN = wer(dictation.filter { $0.lang == "en" })
        m.werCommandsClean = wer(commands.filter { $0.condition == "clean" })
        m.misheard = commands.filter { $0.condition == "clean" && intent($0.reference) != "none" && heardIntent($0) != intent($0.reference) }
            .prefix(60).map { item in "\(item.lang) \(item.reference) → \(item.text) / \(handsFreeChoice(item)?.phrase ?? item.scoredText ?? "")" }
        func runs(_ subset: [Item]) -> (right: Double, wrong: Int) {
            var right = 0, wrong = 0
            for item in subset {
                guard let choice = handsFreeChoice(item), choice.confidence >= HandsFreePolicy.confidence else { continue }
                if intent(choice.phrase) == intent(item.reference) { right += 1 } else { wrong += 1 }
            }
            return (subset.isEmpty ? 0 : Double(right) / Double(subset.count), wrong)
        }
        let clean = runs(handsFree.filter { $0.condition == "clean" }), music = runs(handsFree.filter { $0.condition == "music+5" })
        m.handsFreeRunsRightClean = clean.right
        m.handsFreeWrongRunsClean = clean.wrong
        m.handsFreeRunsRightMusic5 = music.right
        m.handsFreeWrongRunsMusic5 = music.wrong
        let palette = commands.filter { HandsFreeGrammar.parse($0.reference) == nil && $0.ranked != nil && $0.condition != "music+0" }
        m.paletteItems = palette.count
        m.paletteFalseRuns = palette.filter { item in (handsFreeChoice(item)?.confidence ?? 0) >= HandsFreePolicy.confidence }.count
        return m
    }

    @Test func everyCorpusCommandHasAnIntent() {
        // The corpus' command phrases (scripts/speech/make_corpus.py) all mean an action to the app's parsers.
        for phrase in ["стоп", "стой", "играй", "ещё раз", "сначала", "запиши", "отмени", "верни", "хватит слушать", "темп девяносто",
                       "темп сто двадцать", "темп восемьдесят пять", "темп сто сорок", "темп семьдесят два", "громче барабаны", "тише барабаны",
                       "громче бас", "тише бас", "громче голос", "тише мелодия", "громче аккорды", "добавь припев", "открой микшер", "в ля минор",
                       "транспонируй на два", "покажи историю", "включи цикл", "открой ноты", "экспорт", "настройки",
                       "stop", "play", "again", "from the top", "record", "undo", "redo", "stop listening", "tempo ninety",
                       "tempo one hundred twenty", "tempo eighty five", "tempo one forty", "tempo seventy two", "louder drums", "softer drums",
                       "louder bass", "softer bass", "louder vocals", "softer melody", "louder chords", "add chorus", "open the mixer",
                       "key A minor", "transpose up two", "show history", "loop on", "open notes", "export", "settings", "start recording"] {
            #expect(Self.intent(phrase) != "none", "\(phrase)")
        }
        #expect(Self.intent("темп сто двадцать") == "hands-free:tempo(120)")
        #expect(Self.intent("tempo one forty") == "hands-free:tempo(140)")
    }

    @Test func metricCodeOnAFixture() {
        let items = [
            Item(id: "1", lang: "ru", kind: "command", condition: "clean", reference: "темп девяносто", text: "Темп 90.", confidence: 0.9),
            Item(id: "2", lang: "en", kind: "command", condition: "clean", reference: "louder drums", text: "Louder drums!", confidence: 0.9),
            Item(id: "3", lang: "en", kind: "command", condition: "music+5", reference: "stop", text: "Banana.", confidence: 0.5),
            Item(id: "4", lang: "ru", kind: "dictation", condition: "clean", reference: "сделай припев плотнее и добавь струнные",
                 text: "Сделай припев плотней и добавь струнные.", confidence: 0.8),
            Item(id: "5", lang: "en", kind: "dictation", condition: "clean", reference: "add a four bar intro", text: "Add a 4 bar intro.", confidence: 0.9),
        ]
        let m = Self.metrics(items)
        #expect(m.intentClean == 1 && m.intentMusic5 == 0)
        #expect(abs(m.werRU - 1.0 / 6.0) < 1e-9, "one word of six")
        #expect(m.werEN == 0, "spoken numbers are normalised")
        #expect(Self.edits(["a", "b", "c"], ["a", "x", "c", "d"]) == 2)
        // 60-G2: a ranked item takes the app's choice (`HandsFreeGrammar.choose`).
        var ranked = Item(id: "6", lang: "ru", kind: "command", condition: "clean", reference: "громче аккорды", text: "Громче корды.", confidence: 0.4)
        ranked.ranked = [RankedPhrase(phrase: "Громче бас", score: -4.0), RankedPhrase(phrase: "Громче аккорды", score: -4.5),
                         RankedPhrase(phrase: "Верни", score: -6.0)]
        #expect(Self.heardIntent(ranked) == Self.intent("громче аккорды"), "the spelling tips a close audio ranking")
        ranked.text = ""
        #expect(Self.heardIntent(ranked) == "none", "nothing heard, nothing chosen")
        // A clear whitelisted phrase is not ranked: the free text and its confidence stand.
        ranked.text = "Стоп."
        ranked.reference = "стоп"
        ranked.confidence = 0.9
        ranked.ranked = []
        #expect(Self.heardIntent(ranked) == Self.intent("стоп") && Self.handsFreeChoice(ranked)?.confidence == 0.9)
    }

    @Test func gateFromTheBenchReports() throws {
        guard let folder = ProcessInfo.processInfo.environment["GRILLA_SPEECH_REPORTS"] else { return }
        let root = URL(fileURLWithPath: folder)
        var all: [String: Metrics] = [:]
        let files = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".jsonl") }.sorted()
        for file in files {
            let lines = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8).split(separator: "\n")
            let items = lines.compactMap { line -> Item? in
                guard !line.contains("\"summary\":true") else { return nil }
                return try? JSONDecoder().decode(Item.self, from: Data(line.utf8))
            }
            all[file] = Self.metrics(items)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(all).write(to: root.appendingPathComponent("metrics.json"))
        for (file, m) in all.sorted(by: { $0.key < $1.key }) {
            print(String(format: "%@ intent clean %.3f (hands-free %.3f, palette %.3f) music+5 %.3f (hands-free %.3f) music+0 %.3f · WER RU %.3f EN %.3f · %d commands, %d dictation",
                         file, m.intentClean, m.intentHandsFreeClean, m.intentPaletteClean, m.intentMusic5, m.intentHandsFreeMusic5, m.intentMusic0,
                         m.werRU, m.werEN, m.commandItems, m.dictationItems))
            print(String(format: "   hands-free runs right clean %.3f music+5 %.3f · wrong runs %d / %d · palette phrases that would run %d of %d",
                         m.handsFreeRunsRightClean, m.handsFreeRunsRightMusic5, m.handsFreeWrongRunsClean, m.handsFreeWrongRunsMusic5,
                         m.paletteFalseRuns, m.paletteItems))
        }
        // The gate (A11.2, BUILD60 §3): hands-free commands and English dictation on the default model; Russian
        // dictation on the default model or, when it misses, on "Accurate" (the plan's model change).
        if let gate = all["ggml-base-q8_0.jsonl"] {
            #expect(gate.intentHandsFreeClean >= 0.97, "hands-free intent accuracy clean \(gate.intentHandsFreeClean)")
            #expect(gate.intentHandsFreeMusic5 >= 0.92, "hands-free intent accuracy with music \(gate.intentHandsFreeMusic5)")
            #expect(gate.werEN <= 0.12, "English dictation WER \(gate.werEN)")
            // The synthetic corpus only: the real-voice set (`-ruls`) is reported beside it.
            let russian = all.filter { !$0.key.hasSuffix("-ruls.jsonl") && $0.value.dictationItems > 0 && $0.value.werRU > 0 }
                .map(\.value.werRU).min() ?? gate.werRU
            #expect(russian <= 0.22, "Russian dictation WER (best model) \(russian)")
        }
    }
}
