import AVFoundation
import Foundation
import MusicDomain
import SpeechDSP
import UIKit

/// 60 · Voice 2.0 (group G, architect A11.2–A11.4, design §21.1): push-to-talk. Our own recognizer (whisper.cpp
/// in `SpeechDSP`, CPU only) turns a phrase into text on the iPhone; the text then takes the same path as typing.
/// No Apple Speech, no CoreML; the audio is never stored or sent anywhere, and Claude gets text only after a tap.
///
/// The microphone comes through the shared `LiveMicrophone` lease (one input graph); the front end resamples to
/// 16 kHz and finds the phrase; a partial decode runs every ~0.8 s and the final one after the phrase ends (tap,
/// release, 1.5 s of quiet or 30 s). UI tests stub the recognizer with `--speech-fixture=<text>`.
@MainActor @Observable final class SpeechEngine {
    enum Phase: Equatable { case idle, listening(VoiceEntry), working(VoiceEntry) }
    enum Failure: Equatable { case microphone, silent, noisy, limit, unknown(String), chord(String) }

    private(set) var phase: Phase = .idle
    /// The words so far (shown muted until the final text replaces them).
    private(set) var partial = ""
    /// The last final text and where it was said.
    private(set) var heard: (entry: VoiceEntry, text: String)?
    private(set) var level: Float = -120
    private(set) var elapsed: Double = 0
    /// The language Auto found in the last phrase.
    private(set) var detectedLanguage: VoiceLanguage?
    var failure: Failure?
    /// "The song is quieter while I listen" (the speaker route while the song plays).
    private(set) var ducked = false
    /// The entry whose download card is open (design §21.1.5).
    var offerEntry: VoiceEntry?

    let store: SpeechModelStore
    @ObservationIgnored private weak var session: Session?
    @ObservationIgnored private let recognizer = SpeechRecognizerBox()
    @ObservationIgnored private var capture: SpeechCapture?
    @ObservationIgnored private var microphone: LiveMicrophone?
    @ObservationIgnored private var lease: UUID?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var onFinal: ((String) -> Void)?
    @ObservationIgnored private var onPartial: ((String) -> Void)?
    @ObservationIgnored private var started = Date()
    @ObservationIgnored private var lastPartial = Date.distantPast
    @ObservationIgnored private var decoding = false
    /// The model the last phrase was given (`loadModel`): "Maximum" decodes once, at the end, and needs no check note.
    @ObservationIgnored private var loadedModel: SpeechModel?
    @ObservationIgnored private var heardModel: SpeechModel?
    @ObservationIgnored private var fixtureTask: Task<Void, Never>?
    @ObservationIgnored private var unloadTimer: Timer?
    @ObservationIgnored private var memoryObserver: NSObjectProtocol?
    @ObservationIgnored private var handsFreeListener: HandsFreeListener?

    /// Hands-free (design §21.2), created on first use.
    var handsFree: HandsFreeListener? {
        if let handsFreeListener { return handsFreeListener }
        guard let session else { return nil }
        let listener = HandsFreeListener(session: session)
        handsFreeListener = listener
        return listener
    }

    init(session: Session) {
        self.session = session
        store = SpeechModelStore()
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.unloadIfIdle(memoryWarning: true) }
        }
        // The guide singer's renders join live playback (A11.7); a finished render resubmits the song.
        GuideVoiceLive.shared.register(cache: GuideVoiceRenderer.shared, takes: { GuideVoiceRenderer.shared.takes(over: $0) }) { [weak session] project in
            GuideVoiceRenderer.shared.prepare(project) { rendered in if rendered { session?.sync() } }
        }
    }

    // MARK: Settings (Settings › Voice)

    static let languageKey = "speech.language", modelKey = "speech.model", seenKey = "speech.seen."
    /// Dictation decodes with at least a 15 s encoder window (the speech gate: Russian WER 0.67 → 0.54 against the
    /// trimmed window); commands keep the trimmed one for speed.
    nonisolated static let dictationAudioContext: Int32 = 768
    var language: VoiceLanguage {
        get { VoiceLanguage(rawValue: UserDefaults.standard.string(forKey: Self.languageKey) ?? "") ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.languageKey) }
    }
    /// The examples under the button show on first use only.
    func firstUse(_ entry: VoiceEntry) -> Bool { !UserDefaults.standard.bool(forKey: Self.seenKey + entry.rawValue) }
    private func markUsed(_ entry: VoiceEntry) { UserDefaults.standard.set(true, forKey: Self.seenKey + entry.rawValue) }

    var listeningEntry: VoiceEntry? { if case .listening(let entry) = phase { return entry }; return nil }
    var workingEntry: VoiceEntry? { if case .working(let entry) = phase { return entry }; return nil }
    func isBusy(_ entry: VoiceEntry) -> Bool { listeningEntry == entry || workingEntry == entry }

    // MARK: Push-to-talk

    /// A tap: starts listening, or ends the phrase when already listening.
    func toggle(_ entry: VoiceEntry, onPartial: ((String) -> Void)? = nil, onFinal: @escaping (String) -> Void) {
        if listeningEntry == entry { finish(); return }
        start(entry, onPartial: onPartial, onFinal: onFinal)
    }

    /// Where the last phrase (or failure) came from, so only that place shows its row.
    private(set) var lastEntry: VoiceEntry?

    func start(_ entry: VoiceEntry, onPartial: ((String) -> Void)? = nil, onFinal: @escaping (String) -> Void) {
        guard phase == .idle else { return }
        lastEntry = entry
        understood[entry] = nil
        heard = nil
        failure = nil
        partial = ""
        guard store.state == .ready else { offerEntry = entry; return }
        markUsed(entry)
        self.onFinal = onFinal
        self.onPartial = onPartial
        let launch = Build60Launch.current
        if launch.speechError == "mic-denied" { failure = .microphone; return }
        if launch.speechFixture != nil || launch.speechError != nil { runFixture(entry, launch: launch); return }
        switch AVAudioApplication.shared.recordPermission {
        case .denied: failure = .microphone
        case .undetermined:
            // 66 · K: after the one-button primer (MicrophonePrimer.swift), then the system alert.
            Task { @MainActor in if await MicrophoneAccess.request() { self.beginCapture(entry) } else { self.failure = .microphone } }
        default: beginCapture(entry)
        }
    }

    /// Ends the phrase and decodes it (the button's second tap, or the end of a hold).
    func finish() {
        guard case .listening(let entry) = phase else { return }
        if fixtureTask != nil { return } // the fixture ends by itself
        stopCapture()
        phase = .working(entry)
        decodeFinal(entry)
    }

    func cancel() {
        fixtureTask?.cancel(); fixtureTask = nil
        stopCapture()
        phase = .idle
        partial = ""
    }

    private func beginCapture(_ entry: VoiceEntry) {
        guard let session, session.ensureAudio() else { failure = .microphone; return }
        guard let owner = session.beginMicrophone(stop: { [weak self] in self?.cancel() }) else { return }
        lease = owner
        let capture = SpeechCapture()
        self.capture = capture
        do {
            microphone = try LiveMicrophone(audio: session.audio, delay: 0, duration: entry.limitSeconds, maximum: max(1, entry.limitSeconds), listenOnly: true,
                                            receiver: { format in capture.receiver(rate: format.sampleRate) },
                                            onFailure: { [weak self] _ in self?.cancel(); self?.failure = .microphone })
        } catch {
            session.endMicrophone(owner); lease = nil; self.capture = nil
            failure = .microphone
            return
        }
        phase = .listening(entry)
        started = Date()
        duck(true)
        loadModel(for: entry)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
    }

    private func stopCapture() {
        timer?.invalidate(); timer = nil
        try? microphone?.stop()
        microphone = nil
        if let lease, let session { session.endMicrophone(lease) }
        lease = nil
        duck(false)
    }

    private func poll() {
        guard case .listening(let entry) = phase, let capture else { return }
        elapsed = Date().timeIntervalSince(started)
        level = capture.level
        let segments = capture.segments()
        // 1.5 s of quiet after speech ends a tapped phrase; 30 s ends any.
        if let last = segments.last, last.closed == 1, last.quietAfter >= 1.5 { finish(); return }
        if elapsed >= entry.limitSeconds { failure = .limit; finish(); return }
        // A partial decode every ~0.8 s while speech goes on ("Maximum" takes seconds per pass: final text only).
        guard loadedModel?.decodesPartials ?? true else { return }
        guard !decoding, Date().timeIntervalSince(lastPartial) > 0.8, let first = segments.first else { return }
        lastPartial = Date()
        let audio = capture.audio(from: max(0, first.start - 0.15))
        guard audio.count > 8_000 else { return }
        decoding = true
        let language = self.language
        Task.detached { [recognizer = self.recognizer] in
            let result = recognizer.transcribe(audio, language: language, prompt: VoicePrompts.dictation(language), audioCtx: 0)
            await MainActor.run {
                self.decoding = false
                guard self.listeningEntry == entry, !result.text.isEmpty else { return }
                self.partial = result.text
                self.onPartial?(result.text)
            }
        }
    }

    private func decodeFinal(_ entry: VoiceEntry) {
        guard let capture else { phase = .idle; return }
        let segments = capture.segments()
        let loud = capture.peakLevel > -30
        guard let first = segments.first else { phase = .idle; failure = loud ? .noisy : .silent; self.capture = nil; return }
        let audio = capture.audio(from: max(0, first.start - 0.2))
        self.capture = nil
        let language = self.language
        let prompt = entry == .commands ? HandsFreeGrammar.prompt(language) : VoicePrompts.dictation(language)
        Task.detached { [recognizer = self.recognizer] in
            // Wait for an in-flight partial decode or the model load (both hold the recognizer's lock).
            let result = recognizer.transcribe(audio, language: language, prompt: prompt, audioCtx: entry == .commands ? 0 : SpeechEngine.dictationAudioContext)
            await MainActor.run { self.deliver(result, entry: entry, loud: loud) }
        }
    }

    private func deliver(_ result: SpeechRecognizerBox.Result, entry: VoiceEntry, loud: Bool) {
        phase = .idle
        partial = ""
        scheduleUnload()
        if result.failed && !store.modelPresent { store.markDamaged(); return }
        guard !result.text.isEmpty else { failure = (loud || result.dropped) ? .noisy : .silent; return }
        detectedLanguage = result.language
        heard = (entry, result.text)
        heardModel = loadedModel
        if entry == .assistant, let session {
            // The same route typed text takes: Claude only after Send, with its price shown first.
            switch AssistantVoice.understand(result.text, project: session.project, selectedSectionID: session.selectedSection) {
            case .onDevice(let text): understood[entry] = String(format: NSLocalizedString("On this iPhone: %@", tableName: "Voice", comment: ""), text)
            case .claude:
                let price = AICost.estimate(ClaudeTaskProfile(id: "voice-request", tier: .heavy, maxTokens: 4000, scopes: [.music])) ?? "Claude"
                understood[entry] = String(format: NSLocalizedString("I'll send it to Claude as text · about %@", tableName: "Voice", comment: ""), price)
            }
        }
        onFinal?(result.text)
    }

    /// What each place understood from its last phrase ("On this iPhone: tempo 90", "Got it: Dm7").
    var understood: [VoiceEntry: String] = [:]

    /// What the last spoken action did, until the search has closed over it (`searchClosed`).
    @ObservationIgnored private var saidAction: (text: String, result: String, undoable: Bool, at: Date)?

    /// "Say an action": the 59 rule runs a clear match at once, with the "Heard …" row and Undo; anything else
    /// stays a list for a tap, or says it did not understand.
    func paletteHeard(_ transcript: String, run: (CommandMatch) -> Void) {
        let matches = CommandMatcher.rank(VoiceCommandPolicy.query(transcript), recent: CommandMemory.recent)
        if let best = VoiceCommandPolicy.autoRun(matches) {
            var result = NSLocalizedString(CommandCatalog.descriptor(best.command).title, comment: "Command")
            if case .bpm(let bpm)? = best.argument { result = String(format: NSLocalizedString("tempo %@", tableName: "Voice", comment: ""), String(bpm)) }
            let edits = session?.history.commits
            run(best)
            // 84: Undo stands only next to an action that changed the song. Next to "play" or "open the mixer" it took back an earlier edit.
            saidAction = (transcript, result, session?.history.commits != edits, Date())
        } else if (matches.first?.score ?? 0) < 0.6 {
            failure = .unknown(transcript)
        }
    }

    /// 84: the search has closed: the "Heard …" row comes now. Glass that joined the console in the same update as the closing sheet
    /// made iOS 26 stop the app (`SDFLayer.finishUpdatingStyle`).
    func searchClosed() {
        guard let said = saidAction else { return }
        saidAction = nil
        guard Date().timeIntervalSince(said.at) < Luz.stay(4) else { return }
        handsFree?.announce(text: said.text, result: said.result, undoable: said.undoable)
    }

    /// "Change by voice": the chord fields change and the chord plays; Apply is still needed.
    func chordHeard(_ transcript: String, current: String) -> String? {
        guard let symbol = SpokenChord.apply(transcript, to: current) else { failure = .chord(transcript); return nil }
        understood[.chord] = String(format: NSLocalizedString("Got it: %@", tableName: "Voice", comment: ""), symbol)
        return symbol
    }

    // MARK: The song is quieter while I listen

    private func duck(_ on: Bool) {
        guard let session, on != ducked else { return }
        let speaker = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
        if on {
            guard speaker, session.audio.playing else { return }
            var quieter = session.project
            quieter.master -= 12
            ducked = session.audio.mix(quieter)
        } else {
            ducked = false
            session.audio.mix(session.project)
        }
    }

    // MARK: The model

    /// Russian dictation (the recognition language, or Auto with the app in Russian): the speech gate decision.
    var russianDictation: Bool {
        SpeechModelChoice.russian(language: language, appLanguage: Bundle.main.preferredLocalizations.first ?? "en")
    }

    /// This iPhone's physical memory: "Maximum" is offered and used on 6 GB iPhones only.
    nonisolated static var deviceMemory: UInt64 { ProcessInfo.processInfo.physicalMemory }

    /// Loads the model this kind of phrase uses (`SpeechModelChoice`): "Maximum", then "Accurate", for Russian
    /// dictation when installed, "Fast" for commands when it is installed, else the chosen one.
    func loadModel(for entry: VoiceEntry) {
        guard let choice = SpeechModelChoice.model(for: entry, russian: russianDictation, chosen: store.model, installed: store.installedModels,
                                                   deviceMemory: SpeechEngine.deviceMemory),
              let url = store.modelURL(choice) else { return }
        loadedModel = choice
        let threads = SpeechModelPolicy.threads(audioRunning: session?.audio.playing == true)
        Task.detached { [recognizer = self.recognizer] in
            let loaded = recognizer.load(url.path, threads: threads)
            await MainActor.run { if !loaded { self.store.markDamaged() } }
        }
    }

    private func scheduleUnload() {
        unloadTimer?.invalidate()
        unloadTimer = Timer.scheduledTimer(withTimeInterval: SpeechModelPolicy.unloadAfterSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.unloadIfIdle(memoryWarning: false) }
        }
    }

    private func unloadIfIdle(memoryWarning: Bool) {
        guard phase == .idle else { return }
        if SpeechModelPolicy.shouldUnload(secondsSinceLastUse: memoryWarning ? 0 : SpeechModelPolicy.unloadAfterSeconds, memoryWarning: memoryWarning) {
            Task.detached { [recognizer = self.recognizer] in recognizer.unload() }
        }
    }

    /// Transcribes one short utterance for hands-free (worker thread), with the command prompt, in one encoder pass
    /// (`lg_speech_command`, A11.2, 60-G2): the free text; unless it is already a clear whitelisted phrase, every
    /// whitelisted phrase ranked against the audio, and `HandsFreeGrammar.choose` adds the free text's spelling. The
    /// chosen phrase comes back with its posterior as the confidence, which `HandsFreePolicy` holds to the threshold
    /// (an unsure command never runs silently).
    nonisolated func transcribeCommand(_ audio: [Float], language: VoiceLanguage) -> SpeechRecognizerBox.Result {
        let heard = recognizer.command(audio, language: language, prompt: HandsFreeGrammar.prompt(language))
        var result = heard.result
        // Only when something was said: ranking always picks a phrase, so silence never reaches it (nothing ranked).
        guard !result.failed, !result.text.isEmpty,
              let choice = HandsFreeGrammar.choose(heard: result.text, ranked: heard.ranked, heardConfidence: result.confidence) else {
            return result
        }
        result.text = choice.phrase
        result.confidence = choice.confidence
        return result
    }

    /// Loads the model for hands-free and measures the whitelist's near-silence term before the first command.
    func ensureModelForHandsFree() {
        guard store.state == .ready else { return }
        loadModel(for: .handsFree)
        let language = self.language
        Task.detached { [recognizer = self.recognizer] in
            // Waits for the model load (both hold the recognizer's lock).
            recognizer.prepareCommands(language: language, prompt: HandsFreeGrammar.prompt(language))
        }
    }

    /// "Check the words: Russian dictation is still learning" under the last dictated phrase (the speech gate
    /// decision): the text is already an editable draft in its field.
    func needsCheckNote(_ entry: VoiceEntry) -> Bool {
        guard let heard, heard.entry == entry else { return false }
        return SpeechModelChoice.needsCheckNote(entry, text: heard.text, model: heardModel)
    }

    // MARK: UI-test fixture (`--speech-fixture=<text>`, `--speech-error=<mic-denied|noisy>`)

    private func runFixture(_ entry: VoiceEntry, launch: Build60Launch) {
        phase = .listening(entry)
        started = Date()
        let text = launch.speechFixture ?? ""
        let noisy = launch.speechError == "noisy"
        fixtureTask = Task { @MainActor in
            let words = text.split(separator: " ").map(String.init)
            var shown: [String] = []
            for word in words {
                try? await Task.sleep(for: .milliseconds(launch.speechSlowly ? 3_000 : 300))
                guard !Task.isCancelled else { return }
                shown.append(word)
                partial = shown.joined(separator: " ")
                onPartial?(partial)
                level = -24
            }
            try? await Task.sleep(for: .milliseconds(words.isEmpty ? 900 : 400))
            guard !Task.isCancelled else { return }
            phase = .working(entry)
            try? await Task.sleep(for: .milliseconds(200))
            fixtureTask = nil
            if noisy { deliver(.init(text: "", confidence: 0, language: language, dropped: true, failed: false), entry: entry, loud: true); return }
            deliver(.init(text: text, confidence: 0.95, language: language == .auto ? .ru : language, dropped: false, failed: false), entry: entry, loud: false)
        }
    }
}

/// The recognizer behind a lock: loaded once, used from worker threads, let go when idle (`GrillaSpeech.h`).
final class SpeechRecognizerBox: @unchecked Sendable {
    struct Result: Sendable { var text: String; var confidence: Double; var language: VoiceLanguage; var dropped: Bool; var failed: Bool }
    private let lock = NSLock()
    private var speech: OpaquePointer?
    private var path: String?

    /// Loads the model file (once per path). False when it is missing or damaged.
    func load(_ modelPath: String, threads: Int32) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if speech != nil, path == modelPath { return true }
        if let speech { lg_speech_free(speech) }
        var config = LGSpeechConfig(threads: threads, useGPU: 0)
        speech = lg_speech_load(modelPath, &config)
        path = speech == nil ? nil : modelPath
        return speech != nil
    }

    /// Hands-free in one encoder pass (`lg_speech_command`): the free text and every whitelisted phrase's audio score
    /// in the language decoded (the fixed whitelist and the four likeliest tempo numbers).
    func command(_ pcm16k: [Float], language: VoiceLanguage, prompt: String) -> (result: Result, ranked: [RankedPhrase]) {
        lock.lock(); defer { lock.unlock() }
        guard let speech, !pcm16k.isEmpty else { return (Result(text: "", confidence: 0, language: language, dropped: false, failed: speech == nil), []) }
        let lists = CommandLists(language: language, prompt: prompt)
        var request = lists.request
        let slots = 4
        var output = [CChar](repeating: 0, count: 4096)
        var scores = [Float](repeating: -1e9, count: lists.longest)
        var numbers = [Int32](repeating: 0, count: slots)
        var numberScores = [Float](repeating: -1e9, count: slots)
        var heard = LGSpeechResult()
        // The C strings must outlive the call.
        let length = withExtendedLifetime(lists) {
            lg_speech_command(speech, pcm16k, Int32(pcm16k.count), &request, &output, Int32(output.count), &heard,
                              &scores, &numbers, &numberScores, Int32(slots))
        }
        guard length >= 0 else { return (Result(text: "", confidence: 0, language: language, dropped: false, failed: true), []) }
        let text = String(decoding: output.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let spoken = VoiceLanguage.fromSpeechCode(heard.language)
        let phrases = HandsFreeGrammar.whitelist(spoken == .ru ? .ru : .en)
        var ranked: [RankedPhrase] = []
        for (index, phrase) in phrases.enumerated() where index < scores.count {
            ranked.append(RankedPhrase(phrase: phrase, score: Double(scores[index])))
        }
        for slot in 0..<slots where numbers[slot] != 0 {
            ranked.append(RankedPhrase(phrase: HandsFreeGrammar.numberPrefix(spoken == .ru ? .ru : .en) + String(numbers[slot]), score: Double(numberScores[slot])))
        }
        let result = Result(text: text.trimmingCharacters(in: .whitespacesAndNewlines), confidence: Double(heard.confidence),
                            language: spoken, dropped: heard.dropped != 0, failed: false)
        return (result, ranked)
    }

    /// Measures the whitelist's near-silence term (`lg_speech_command_prepare`) so the first command does not wait.
    func prepareCommands(language: VoiceLanguage, prompt: String) {
        lock.lock(); defer { lock.unlock() }
        guard let speech else { return }
        let lists = CommandLists(language: language, prompt: prompt)
        var request = lists.request
        _ = withExtendedLifetime(lists) { lg_speech_command_prepare(speech, &request) }
    }

    func unload() {
        lock.lock(); defer { lock.unlock() }
        if let speech { lg_speech_free(speech) }
        speech = nil; path = nil
    }

    var loaded: Bool { lock.lock(); defer { lock.unlock() }; return speech != nil }

    func transcribe(_ pcm16k: [Float], language: VoiceLanguage, prompt: String?, audioCtx: Int32) -> Result {
        lock.lock(); defer { lock.unlock() }
        guard let speech, !pcm16k.isEmpty else { return Result(text: "", confidence: 0, language: language, dropped: false, failed: speech == nil) }
        var output = [CChar](repeating: 0, count: 4096)
        var result = LGSpeechResult()
        let length: Int32 = (prompt ?? "").withCString { promptPointer in
            var request = LGSpeechRequest(language: language.speechCode, prompt: prompt == nil ? nil : promptPointer, grammar: nil,
                                          noSpeechMax: 0, logprobMin: 0, maxTokens: 0, audioCtx: audioCtx)
            return pcm16k.withUnsafeBufferPointer { pcm in
                output.withUnsafeMutableBufferPointer { out in
                    lg_speech_transcribe(speech, pcm.baseAddress, Int32(pcm.count), &request, out.baseAddress, Int32(out.count), &result)
                }
            }
        }
        guard length >= 0 else { return Result(text: "", confidence: 0, language: language, dropped: false, failed: true) }
        let text = String(decoding: output.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return Result(text: text.trimmingCharacters(in: .whitespacesAndNewlines), confidence: Double(result.confidence),
                      language: VoiceLanguage.fromSpeechCode(result.language), dropped: result.dropped != 0, failed: false)
    }
}

/// The hands-free whitelists of both languages as C strings for `LGSpeechCommandRequest`; the strings live as long
/// as this object, so `request` is valid while it is alive.
final class CommandLists {
    private var copies: [UnsafeMutablePointer<CChar>?] = []
    private let english: UnsafeMutablePointer<UnsafePointer<CChar>?>
    private let russian: UnsafeMutablePointer<UnsafePointer<CChar>?>
    let longest: Int
    private(set) var request = LGSpeechCommandRequest()

    init(language: VoiceLanguage, prompt: String) {
        let englishPhrases = HandsFreeGrammar.whitelist(.en), russianPhrases = HandsFreeGrammar.whitelist(.ru)
        longest = max(englishPhrases.count, russianPhrases.count)
        english = .allocate(capacity: englishPhrases.count)
        russian = .allocate(capacity: russianPhrases.count)
        for (index, phrase) in englishPhrases.enumerated() { english[index] = copy(phrase) }
        for (index, phrase) in russianPhrases.enumerated() { russian[index] = copy(phrase) }
        request.language = language.speechCode
        request.prompt = copy(prompt)
        request.english = LGSpeechWhitelist(phrases: UnsafePointer(english), count: Int32(englishPhrases.count), numberPrefix: copy(HandsFreeGrammar.numberPrefix(.en)))
        request.russian = LGSpeechWhitelist(phrases: UnsafePointer(russian), count: Int32(russianPhrases.count), numberPrefix: copy(HandsFreeGrammar.numberPrefix(.ru)))
        request.numberMin = Int32(HandsFreeGrammar.tempoRange.lowerBound)
        request.numberMax = Int32(HandsFreeGrammar.tempoRange.upperBound)
        request.acceptConfidence = Float(HandsFreePolicy.confidence)
        // A branch that trails by more than the spelling can add (plus room) is never chosen: not decoded.
        request.pruneMargin = Float(HandsFreeGrammar.spellingWeight + 1)
    }

    private func copy(_ text: String) -> UnsafePointer<CChar>? {
        let duplicate: UnsafeMutablePointer<CChar>? = strdup(text)
        copies.append(duplicate)
        return duplicate.map { UnsafePointer($0) }
    }

    deinit {
        for duplicate in copies { free(duplicate) }
        english.deallocate()
        russian.deallocate()
    }
}

/// One phrase's audio: the microphone drain worker pushes into the front end; the main actor reads segments,
/// the level and the 16 kHz audio. A lock guards the front end (worker threads only, never the audio thread).
final class SpeechCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var front: OpaquePointer?
    private var peak: Float = -120

    deinit { if let front { lg_front_destroy(front) } }

    func receiver(rate: Double) -> LiveInputReceiver {
        lock.lock()
        if front == nil { front = lg_front_create(rate, 32) }
        lock.unlock()
        return LiveInputReceiver(receive: { [weak self] buffer in
            guard let self, let samples = buffer.floatChannelData?[0] else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            guard let front = self.front else { return }
            _ = lg_front_push(front, samples, nil, Int32(buffer.frameLength))
            self.peak = max(self.peak, lg_front_level(front))
        }, finish: {})
    }

    var level: Float { lock.lock(); defer { lock.unlock() }; return front.map { lg_front_level($0) } ?? -120 }
    var peakLevel: Float { lock.lock(); defer { lock.unlock() }; return peak }

    func segments() -> [LGSpeechSegment] {
        lock.lock(); defer { lock.unlock() }
        guard let front else { return [] }
        var out = [LGSpeechSegment](repeating: LGSpeechSegment(), count: 32)
        let count = out.withUnsafeMutableBufferPointer { lg_front_segments(front, $0.baseAddress, 32) }
        return Array(out.prefix(Int(count)))
    }

    /// 16 kHz audio from `start` (seconds) to now.
    func audio(from start: Float) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        guard let front else { return [] }
        let end = Float(lg_front_time(front))
        let capacity = max(0, Int((end - start) * 16_000) + 16)
        guard capacity > 0 else { return [] }
        var out = [Float](repeating: 0, count: capacity)
        let count = out.withUnsafeMutableBufferPointer { lg_front_audio(front, start, end, $0.baseAddress, Int32(capacity)) }
        return Array(out.prefix(Int(count)))
    }
}
