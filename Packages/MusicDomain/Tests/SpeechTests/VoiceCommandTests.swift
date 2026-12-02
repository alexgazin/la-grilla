import Testing
import Foundation
@testable import MusicDomain

/// 60 · Voice 2.0 (group G, architect B2 `VoiceCommandTests`): transcripts take the paths typed text takes; the
/// hands-free whitelist and the manager's rules; destructive or Claude routes never run by themselves.
struct VoiceCommandTests {
    @Test func spokenNumbersBecomeDigits() {
        #expect(SpokenNumbers.normalize("темп девяносто два") == "темп 92")
        #expect(SpokenNumbers.normalize("tempo ninety-two") == "tempo 92")
        #expect(SpokenNumbers.normalize("сто двадцать восемь ударов") == "128 ударов")
        #expect(SpokenNumbers.normalize("one hundred and twenty") == "120")
        #expect(SpokenNumbers.normalize("tempo one forty") == "tempo 140")
        #expect(SpokenNumbers.normalize("tempo one twenty five") == "tempo 125")
        #expect(SpokenNumbers.normalize("транспонируй на два") == "транспонируй на 2")
        #expect(SpokenNumbers.normalize("темп 90") == "темп 90")
        #expect(SpokenNumbers.normalize("три тысячи") == "3 тысячи")
        #expect(SpokenNumbers.firstNumber(in: "сделай темп восемьдесят пять") == 85)
        #expect(SpokenNumbers.normalize("сделай припев плотнее") == "сделай припев плотнее", "Words without numbers stay")
    }

    @Test func handsFreeWhitelistInBothLanguages() {
        #expect(HandsFreeGrammar.parse("Стоп.") == .stop)
        #expect(HandsFreeGrammar.parse("стоп стоп") == .stop)
        #expect(HandsFreeGrammar.parse("Stop!") == .stop)
        #expect(HandsFreeGrammar.parse("Играй") == .play)
        #expect(HandsFreeGrammar.parse("Ещё раз") == .again)
        #expect(HandsFreeGrammar.parse("from the top") == .again)
        #expect(HandsFreeGrammar.parse("Запиши") == .record)
        #expect(HandsFreeGrammar.parse("Темп девяносто") == .tempo(90))
        #expect(HandsFreeGrammar.parse("tempo one hundred twenty") == .tempo(120))
        #expect(HandsFreeGrammar.parse("90 bpm") == .tempo(90))
        #expect(HandsFreeGrammar.parse("Громче барабаны") == .level(.drums, 3))
        #expect(HandsFreeGrammar.parse("тише бас") == .level(.bass, -3))
        #expect(HandsFreeGrammar.parse("softer bass") == .level(.bass, -3))
        #expect(HandsFreeGrammar.parse("louder vocals") == .level(.voice, 3))
        #expect(HandsFreeGrammar.parse("сделай барабаны громче") == .level(.drums, 3))
        #expect(HandsFreeGrammar.parse("Отмени") == .undo)
        #expect(HandsFreeGrammar.parse("верни") == .redo)
        #expect(HandsFreeGrammar.parse("Хватит слушать") == .stopListening)
        #expect(HandsFreeGrammar.parse("stop listening") == .stopListening)
        // Not commands: lyrics, long phrases, out-of-range tempo, anything else.
        #expect(HandsFreeGrammar.parse("стоп этот поезд в никуда") == nil)
        #expect(HandsFreeGrammar.parse("темп тысяча") == nil)
        #expect(HandsFreeGrammar.parse("удали дубль") == nil, "Destructive commands are never hands-free")
        #expect(HandsFreeGrammar.parse("сделай припев плотнее и добавь струнные") == nil)
        #expect(HandsFreeGrammar.parse("") == nil)
    }

    @Test func managersRulesForHandsFree() {
        let isolated = HeardUtterance(text: "стоп", confidence: 0.95, start: 10, end: 10.5, quietBefore: 0.6, quietAfter: 0.5)
        let headphones = HandsFreeContext(headphones: true, playing: true)
        #expect(HandsFreePolicy.decide(isolated, context: headphones) == .run(.stop))
        // Only with headphones.
        #expect(HandsFreePolicy.decide(isolated, context: HandsFreeContext(headphones: false, playing: true)) == .ignore)
        // Only an isolated short phrase: «стоп» in the middle of a line does nothing.
        var inLine = isolated; inLine.quietBefore = 0.1
        #expect(HandsFreePolicy.decide(inLine, context: headphones) == .ignore)
        var long = isolated; long.end = 13.2
        #expect(HandsFreePolicy.decide(long, context: headphones) == .ignore)
        // Listening goes on 30 s after Stop, then sleeps.
        #expect(HandsFreePolicy.decide(isolated, context: HandsFreeContext(headphones: true, playing: false, secondsSinceStop: 12)) == .run(.stop))
        #expect(HandsFreePolicy.decide(isolated, context: HandsFreeContext(headphones: true, playing: false, secondsSinceStop: 31)) == .ignore)
        #expect(HandsFreePolicy.decide(isolated, context: HandsFreeContext(headphones: true, playing: false)) == .ignore)
        // While a vocal records: only stop and again, at confidence ≥ 0.9.
        let recording = HandsFreeContext(headphones: true, playing: true, recordingVocal: true)
        #expect(HandsFreePolicy.decide(isolated, context: recording) == .run(.stop))
        var unsure = isolated; unsure.confidence = 0.85
        #expect(HandsFreePolicy.decide(unsure, context: recording) == .ignore)
        var tempo = isolated; tempo.text = "темп девяносто"
        #expect(HandsFreePolicy.decide(tempo, context: recording) == .ignore, "Lyrics are full of command words")
        #expect(HandsFreePolicy.decide(tempo, context: headphones) == .run(.tempo(90)))
        var again = isolated; again.text = "ещё раз"
        #expect(HandsFreePolicy.decide(again, context: recording) == .run(.again))
        // Middling confidence while playing asks again.
        var middling = isolated; middling.confidence = 0.4
        #expect(HandsFreePolicy.decide(middling, context: headphones) == .unsure)
    }

    /// 60 integration (the speech gate decision, BUILD60 §3: hands-free intent 95.2 % against 97 %): hands-free stays
    /// headphones-only, and no command under the confidence threshold runs: it is "unsure" (asked again) or ignored.
    /// While a vocal records, only "stop" and "again" at ≥ 0.9. A command that runs and changes the song is undoable.
    @Test func nothingRunsSilentlyUnderTheThreshold() throws {
        let phrases = ["стоп", "играй", "ещё раз", "запиши", "темп девяносто", "громче барабаны", "отмени", "верни", "хватит слушать",
                       "stop", "play", "again", "record", "tempo ninety", "louder drums", "undo", "redo", "stop listening"]
        let playing = HandsFreeContext(headphones: true, playing: true)
        let recording = HandsFreeContext(headphones: true, playing: true, recordingVocal: true)
        func heard(_ text: String, _ confidence: Double) -> HeardUtterance {
            HeardUtterance(text: text, confidence: confidence, start: 4, end: 4.6, quietBefore: 0.6, quietAfter: 0.6)
        }
        for phrase in phrases {
            let command = try #require(HandsFreeGrammar.parse(phrase), "\(phrase) is a command")
            for step in 0..<12 {
                let low = Double(step) * HandsFreePolicy.confidence / 12
                let decision = HandsFreePolicy.decide(heard(phrase, low), context: playing)
                #expect(decision == .unsure || decision == .ignore, "\(phrase) at \(low) never runs")
                #expect(HandsFreePolicy.decide(heard(phrase, low), context: recording) == .ignore)
                let middle = HandsFreePolicy.confidence + Double(step) * (HandsFreePolicy.recordingConfidence - HandsFreePolicy.confidence) / 12
                #expect(HandsFreePolicy.decide(heard(phrase, middle), context: recording) == .ignore, "\(phrase) at \(middle) during a take")
            }
            let sure = HandsFreePolicy.decide(heard(phrase, 0.95), context: playing)
            #expect(sure == .run(command))
            if case .tempo = command { #expect(command.changesTheSong, "Undo for \(phrase)") }
            if case .level = command { #expect(command.changesTheSong, "Undo for \(phrase)") }
            #expect(HandsFreePolicy.decide(heard(phrase, 0.95), context: recording) == (command.worksWhileRecordingVocal ? .run(command) : .ignore))
            // No headphones (Bluetooth counts as none in 60): nothing at all.
            #expect(HandsFreePolicy.decide(heard(phrase, 0.99), context: HandsFreeContext(headphones: false, playing: true)) == .ignore)
        }
    }

    @Test func stopTrimsItselfFromTheTake() {
        // The take started at 2 s; "stop" began at 14.30 s; recording ended at 15.1 s.
        let end = HandsFreePolicy.trimmedTakeEnd(takeStart: 2, commandOnset: 14.3, recordedEnd: 15.1)
        #expect(abs(end - 14.2) < 1e-9)
        #expect(HandsFreePolicy.trimmedTakeEnd(takeStart: 2, commandOnset: 2.05, recordedEnd: 3) == 2, "Never before the take's start")
    }

    @Test func paletteAutoRunKeepsThe59Rule() {
        let tempo = CommandMatcher.rank(VoiceCommandPolicy.query("темп девяносто"))
        #expect(VoiceCommandPolicy.autoRun(tempo)?.command == .tempo)
        #expect(VoiceCommandPolicy.autoRun(tempo)?.argument == .bpm(90))
        let english = CommandMatcher.rank(VoiceCommandPolicy.query("tempo ninety two"))
        #expect(VoiceCommandPolicy.autoRun(english)?.argument == .bpm(92))
        // Deleting a take never runs by voice, even on a perfect match.
        let delete = [CommandMatch(command: .deleteLastTake, argument: nil, score: 1.4)]
        #expect(VoiceCommandPolicy.autoRun(delete) == nil)
        #expect(VoiceCommandPolicy.autoRun([CommandMatch(command: .aiComposer, argument: nil, score: 1.2)]) == nil, "Claude only after a tap")
        // A weak match stays a list.
        #expect(VoiceCommandPolicy.autoRun(CommandMatcher.rank("banana")) == nil)
        // A command that needs a value it did not get opens nothing by itself.
        #expect(VoiceCommandPolicy.autoRun([CommandMatch(command: .tempo, argument: nil, score: 1.0)]) == nil)
    }

    @Test func assistantRoutesSpeechLikeTyping() {
        let project = Project.demo()
        let section = project.sections.first?.id
        #expect(AssistantVoice.understand("темп девяносто", project: project, selectedSectionID: section) == .onDevice("темп 90"))
        if case .claude = AssistantVoice.understand("сделай припев грустнее и добавь струнные", project: project, selectedSectionID: section) {} else {
            Issue.record("A request in words goes to Claude, only after Send")
        }
    }

    @Test func chordsByVoice() {
        #expect(SpokenChord.apply("D minor seven", to: "C") == "Dm7")
        #expect(SpokenChord.apply("ре минор септ", to: "C") == "Dm7")
        #expect(SpokenChord.apply("ля минор", to: "C") == "Am")
        #expect(SpokenChord.apply("фа диез мажор", to: "C") == "F♯")
        #expect(SpokenChord.apply("сделай мажор", to: "Am") == "A")
        #expect(SpokenChord.apply("make it minor", to: "G") == "Gm")
        #expect(SpokenChord.apply("add the ninth", to: "C") == "Cadd9")
        #expect(SpokenChord.apply("бас ми", to: "C") == "C/E")
        #expect(SpokenChord.apply("banana", to: "C") == nil)
    }

    @Test func voiceTextNormalisation() {
        #expect(VoiceText.normalize("Ещё раз, пожалуйста!") == "еще раз пожалуйста")
        #expect(VoiceText.normalize("Tempo ninety-two.") == "tempo 92")
        #expect(VoiceText.normalize("  Сделай   «припев»  громче ") == "сделай припев громче")
    }

    @Test func handsFreeLaunchArguments() {
        let launch = Build60Launch(arguments: ["--uitesting", "--speech-fixture=темп 90", "--speech-hands-free", "--speech-error=noisy"])
        #expect(launch.speechFixture == "темп 90" && launch.speechHandsFree && launch.speechError == "noisy")
        #expect(launch.speechPack == "fast", "UI tests get a ready model by default")
        #expect(Build60Launch(arguments: ["--speech-fixture="]).speechFixture == "", "Empty = nothing heard")
        #expect(Build60Launch(arguments: []).speechPack == nil && !Build60Launch(arguments: []).speechHandsFree)
        #expect(SpeechPackState.fixture("downloading") == .downloading(0.42) && SpeechPackState.fixture("damaged") == .damaged)
    }

    @Test func scoringCandidatesAreTheWhitelistAndMatchTheGate() throws {
        for language in [VoiceLanguage.ru, .en] {
            let candidates = HandsFreeGrammar.candidates(language)
            #expect(candidates == HandsFreeGrammar.whitelist(language))
            #expect(candidates.count == 21)
            #expect(candidates.allSatisfy { HandsFreeGrammar.parse($0) != nil }, "Every candidate is a command")
            #expect(Set(candidates).count == candidates.count, "No phrase twice")
            #expect(HandsFreeGrammar.parse(HandsFreeGrammar.numberPrefix(language) + "120") == .tempo(120))
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../../../scripts/speech/candidates-\(language.rawValue).txt").standardized
            let file = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
            #expect(file == candidates, "scripts/speech/candidates-\(language.rawValue).txt is the app's list")
        }
        #expect(HandsFreeGrammar.candidates(.ru, heard: "Темп 92.").last == "Темп 92")
        #expect(HandsFreeGrammar.candidates(.en, heard: "Tempo ninety").last == "Tempo 90")
        #expect(HandsFreeGrammar.parse(HandsFreeGrammar.candidates(.en, heard: "tempo 300").last ?? "") != .tempo(300))
        #expect(HandsFreeGrammar.gbnf(.ru).contains("root ::=") && HandsFreeGrammar.gbnf(.en).contains("\"Stop listening\""))
    }

    @Test func handsFreeChoiceCombinesAudioAndSpelling() {
        // 60-G2: the audio ranking decides a clear case even when the free text is garbled…
        let clear = [RankedPhrase(phrase: "Стоп", score: -1.0), RankedPhrase(phrase: "Играй", score: -9.0), RankedPhrase(phrase: "Верни", score: -8.0)]
        let stop = HandsFreeGrammar.choose(heard: "Стопп.", ranked: clear)
        #expect(stop?.phrase == "Стоп" && (stop?.confidence ?? 0) > 0.9)
        // …the spelling tips a close one ("Lighter chords" is nearer "Louder chords" than "Play")…
        let close = [RankedPhrase(phrase: "Play", score: -5.0), RankedPhrase(phrase: "Louder chords", score: -5.3)]
        #expect(HandsFreeGrammar.choose(heard: "Lighter chords.", ranked: close)?.phrase == "Louder chords")
        // …an even ranking stays unsure, so the policy asks again instead of running it…
        let even = [RankedPhrase(phrase: "Undo", score: -6.0), RankedPhrase(phrase: "Redo", score: -6.0)]
        let unsure = HandsFreeGrammar.choose(heard: "Do.", ranked: even)
        #expect((unsure?.confidence ?? 1) < HandsFreePolicy.confidence)
        let context = HandsFreeContext(headphones: true, playing: true)
        #expect(HandsFreePolicy.decide(HeardUtterance(text: unsure?.phrase ?? "", confidence: unsure?.confidence ?? 0), context: context) != .run(.undo))
        // …a clearly decoded other phrase ("Show history." is no "Play") stays unsure however the whitelist ranks…
        let other = [RankedPhrase(phrase: "Play", score: -1.0), RankedPhrase(phrase: "Stop", score: -9.0)]
        let notACommand = HandsFreeGrammar.choose(heard: "Show history.", ranked: other, heardConfidence: 0.8)
        #expect(notACommand?.phrase == "Play" && (notACommand?.confidence ?? 1) <= 0.5)
        #expect((HandsFreeGrammar.choose(heard: "Show history.", ranked: other, heardConfidence: 0.3)?.confidence ?? 0) > 0.9,
                "a garbled, unsure free text leaves the audio ranking in charge")
        // …and nothing heard, or nothing ranked, chooses nothing.
        #expect(HandsFreeGrammar.choose(heard: "", ranked: clear) == nil)
        #expect(HandsFreeGrammar.choose(heard: "Стоп", ranked: []) == nil)
        #expect(HandsFreeGrammar.choose(heard: "Стоп", ranked: [RankedPhrase(phrase: "Стоп", score: -1e9)]) == nil)
    }

    @Test func promptsMatchTheCorpusGenerator() throws {
        // scripts/speech/prompts.json feeds the corpus and the bench; the app's prompts must be the same text.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../scripts/speech/prompts.json").standardized
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [String: String]]
        #expect(json?["commands"]?["ru"] == HandsFreeGrammar.prompt(.ru))
        #expect(json?["commands"]?["en"] == HandsFreeGrammar.prompt(.en))
        #expect(json?["dictation"]?["ru"] == VoicePrompts.dictation(.ru))
        #expect(json?["dictation"]?["en"] == VoicePrompts.dictation(.en))
    }
}
