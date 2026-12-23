import AVFoundation
import Foundation
import MusicDomain
import SpeechDSP
import UIKit

/// 60 · Voice 2.0 (group G, design §21.2, manager decisions BUILD60 §3): hands-free. Only with wired or USB headphones
/// (no echo canceller in 60; over Bluetooth the iPhone may put the headphones in call mode, so hands-free stays off
/// there and says why), while the song plays or records and 30 s after Stop; no wake word by default: a command counts
/// only when said on its own, with a pause before and after. While a vocal records, only "stop" and "again" at
/// confidence ≥ 0.9, and "stop" cuts itself out of the take. Every command gets the "Heard …" row with Undo.
///
/// The microphone is the vocal studio's input graph: group A's sink node pushes into `InputFanOut`; this listener
/// drains its slot on a worker, finds isolated phrases with the front end and decodes them with the command prompt.
/// A vocal take's own input feeds the fan-out; otherwise a listen-only microphone does (A2DP output, no HFP), and it
/// gives way to anything that takes the microphone lease (a take, push-to-talk, Voice → MIDI, the tuner).
@MainActor @Observable final class HandsFreeListener {
    static let enabledKey = "speech.handsFree"
    enum Status: Equatable { case off, listening, hearing, pausedNoHeadphones, pausedBluetooth }
    struct Heard: Equatable { var text: String; var result: String; var undoable: Bool; var id = UUID() }

    private(set) var status: Status = .off
    private(set) var heard: Heard?
    /// "Didn't catch that; say it again?" (at most once every 10 s).
    private(set) var unsure = false
    /// A take that "stop" ended had the word cut out (`speech.trimmed`).
    private(set) var trimmedTake = false
    /// Notices shown once a session.
    var showIntro = false
    var showHeadphones = false
    /// "Hands-free needs wired headphones" (Bluetooth output), once a session.
    var showBluetooth = false
    /// The glyph flashes lime when a command is recognised.
    private(set) var flash = false
    @ObservationIgnored private(set) var shownOffOnce = false

    @ObservationIgnored private weak var session: Session?
    @ObservationIgnored private var worker: HandsFreeWorker?
    @ObservationIgnored private var stoppedAt: Date?
    @ObservationIgnored private var wasPlaying = false
    @ObservationIgnored private var lastUnsure = Date.distantPast
    @ObservationIgnored private var lastCommand = Date()
    @ObservationIgnored private var introShown = false
    @ObservationIgnored private var headphonesShown = false
    @ObservationIgnored private var bluetoothShown = false
    /// The listen-only microphone and its lease, while nothing else holds the input.
    @ObservationIgnored private var microphone: LiveMicrophone?
    @ObservationIgnored private var lease: UUID?
    /// After the input failed (no permission, a route change), the next try waits a little.
    @ObservationIgnored private var listenRetry = Date.distantPast
    @ObservationIgnored private var fixtureDelivered = false
    @ObservationIgnored private var timer: Timer?

    init(session: Session) {
        self.session = session
        if Build60Launch.current.speechHandsFree { UserDefaults.standard.set(true, forKey: Self.enabledKey) }
        else if Luz.uiTesting { UserDefaults.standard.set(false, forKey: Self.enabledKey) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: enabledKey)
        NotificationCenter.default.post(name: .handsFreeChanged, object: nil)
    }

    /// Wired or USB headphones (`--route-fixture` under UI tests): the built-in mic then hears the musician, not the
    /// song. Bluetooth headphones do not count in 60 (manager decision, BUILD60 §3).
    static func headphones(_ audio: AudioController) -> Bool { MonitorInput.listening(audio) == .headphones }

    var context: HandsFreeContext {
        let playing = session?.audio.playing == true
        let recordingVocal = VocalRecording.active
        return HandsFreeContext(headphones: session.map { Self.headphones($0.audio) } ?? false, playing: playing, recordingVocal: recordingVocal,
                                secondsSinceStop: playing ? nil : stoppedAt.map { Date().timeIntervalSince($0) })
    }

    private func tick() {
        guard let session else { return }
        let playing = session.audio.playing
        if wasPlaying && !playing { stoppedAt = Date() }
        if playing { stoppedAt = nil }
        wasPlaying = playing
        guard Self.enabled, UIApplication.shared.applicationState == .active else { stop(); status = .off; return }
        let active = playing || session.recording || (stoppedAt.map { Date().timeIntervalSince($0) < HandsFreePolicy.listenAfterStopSeconds } ?? false)
        guard active else { stop(); status = .off; return } // asleep: 30 s after Stop, or before the song ever played
        guard Self.headphones(session.audio) else {
            stop()
            if MonitorInput.listening(session.audio) == .bluetooth {
                status = .pausedBluetooth
                if !bluetoothShown { bluetoothShown = true; showBluetooth = true }
            } else {
                status = .pausedNoHeadphones
                if !headphonesShown { headphonesShown = true; showHeadphones = true }
            }
            return
        }
        if !introShown { introShown = true; showIntro = true }
        if Date().timeIntervalSince(lastCommand) > HandsFreePolicy.idleTimeoutSeconds { Self.setEnabled(false); return }
        if status != .hearing { status = .listening }
        start()
        listenIfIdle()
        deliverFixtureIfAny()
    }

    private func start() {
        guard worker == nil, Build60Launch.current.speechFixture == nil, let session else { return }
        session.speech.ensureModelForHandsFree()
        let worker = HandsFreeWorker(engine: session.speech, language: session.speech.language) { [weak self] heard in
            Task { @MainActor in self?.handle(heard.utterance, onset: heard.onset) }
        } onSpeech: { [weak self] speaking in
            Task { @MainActor in if self?.status == .listening || self?.status == .hearing { self?.status = speaking ? .hearing : .listening } }
        }
        guard worker.start() else { return }
        self.worker = worker
    }

    private func stop() { worker?.stop(); worker = nil; releaseMicrophone() }

    /// The listen-only microphone (architect A11.4's listen purpose): only while the worker listens, nothing else
    /// holds the microphone lease and no take feeds the fan-out. A take or push-to-talk takes the lease and stops it.
    private func listenIfIdle() {
        guard worker != nil, microphone == nil, let session, !session.microphoneInUse, !VocalRecording.active, Date() >= listenRetry,
              session.speech.store.state == .ready, AVAudioApplication.shared.recordPermission == .granted else { return }
        guard session.ensureAudio(), let owner = session.beginMicrophone(stop: { [weak self] in self?.releaseMicrophone() }) else { return }
        lease = owner
        do {
            microphone = try LiveMicrophone(audio: session.audio, delay: 0, duration: 600, maximum: 600, listenOnly: true, shareWithListeners: true,
                                            receiver: { _ in LiveInputReceiver(receive: { _ in }, finish: {}) },
                                            onFailure: { [weak self] _ in self?.listenFailed() })
        } catch {
            listenFailed()
        }
    }

    private func listenFailed() {
        listenRetry = Date().addingTimeInterval(10)
        releaseMicrophone()
    }

    private func releaseMicrophone() {
        try? microphone?.stop()
        microphone = nil
        if let lease { session?.endMicrophone(lease) }
        lease = nil
    }

    /// UI tests: the fixture is heard once, 1.2 s after listening starts.
    private func deliverFixtureIfAny() {
        guard !fixtureDelivered, let text = Build60Launch.current.speechFixture, Build60Launch.current.speechHandsFree else { return }
        fixtureDelivered = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            handle(HeardUtterance(text: text, confidence: 0.95, start: 1, end: 1.6, quietBefore: 1, quietAfter: 1), onset: Date().addingTimeInterval(-0.8))
        }
    }

    /// `onset`: when the word began (wall clock), for trimming a vocal take that "stop" ended.
    func handle(_ utterance: HeardUtterance, onset: Date) {
        guard let session else { return }
        switch HandsFreePolicy.decide(utterance, context: context) {
        case .ignore: break
        case .unsure:
            guard Date().timeIntervalSince(lastUnsure) > HandsFreePolicy.unsureIntervalSeconds else { return }
            lastUnsure = Date()
            unsure = true
            Task { @MainActor in try? await Task.sleep(for: .seconds(Luz.stay(3))); unsure = false }
        case .run(let command):
            lastCommand = Date()
            let recordingVocal = context.recordingVocal
            if command == .stop && recordingVocal {
                // The vocal take ends 0.1 s before the word began (group A's take controller observes this).
                NotificationCenter.default.post(name: .handsFreeStopTake, object: nil, userInfo: ["onset": onset])
                trimmedTake = true
                // 84: read after the "Heard …" row has gone, then it goes too. It stayed over the transport until the app was closed.
                Task { @MainActor in try? await Task.sleep(for: .seconds(Luz.stay(8))); trimmedTake = false }
            }
            let result = session.runHandsFree(command)
            heard = Heard(text: utterance.text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?")), result: result, undoable: command.changesTheSong)
            flash = true
            let shown = heard?.id
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400)); flash = false
                try? await Task.sleep(for: .seconds(Luz.stay(3.6))); if heard?.id == shown { heard = nil; shownOffOnce = true }
            }
            if command == .stopListening { status = .off }
        }
    }

    /// The "Heard …" row for a spoken palette action (design §21.1.3).
    func announce(text: String, result: String, undoable: Bool) {
        heard = Heard(text: text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?")), result: result, undoable: undoable)
        let shown = heard?.id
        Task { @MainActor in try? await Task.sleep(for: .seconds(Luz.stay(4))); if heard?.id == shown { heard = nil } }
    }

    func dismissHeard() { heard = nil; shownOffOnce = true }
    func undoHeard() { session?.undo(); heard = nil; shownOffOnce = true }
}

extension Notification.Name {
    static let handsFreeChanged = Notification.Name("LaGrilla.handsFreeChanged")
    /// "stop" heard while a vocal records: userInfo["onset"] is the Date the word began (wall clock, from the speech front end's
    /// timeline); group A's take controller ends the take at `HandsFreePolicy.trimmedTakeEnd` (0.1 s before it).
    static let handsFreeStopTake = Notification.Name("LaGrilla.handsFreeStopTake")
}

/// Whether a vocal take is recording now. Group A's take controller sets it (the vocal studio owns recording);
/// hands-free then hears only "stop" and "again".
@MainActor enum VocalRecording {
    static var active = false
}

/// The worker side: drains the shared input slot every 50 ms, feeds the front end and decodes each isolated
/// short phrase once. Never the audio thread: the sink's real-time block only copies into `InputFanOut`.
final class HandsFreeWorker: @unchecked Sendable {
    private let engine: SpeechEngine
    private let language: VoiceLanguage
    private let onHeard: @Sendable ((utterance: HeardUtterance, onset: Date)) -> Void
    private let onSpeech: @Sendable (Bool) -> Void
    private let queue = DispatchQueue(label: "com.alexgazin.LaGrilla.hands-free", qos: .userInitiated)
    private var slot: Int?
    private var front: OpaquePointer?
    private var rate = 0.0
    private var timer: DispatchSourceTimer?
    private var handled = Set<Int>()
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 16_384)

    init(engine: SpeechEngine, language: VoiceLanguage, onHeard: @escaping @Sendable ((utterance: HeardUtterance, onset: Date)) -> Void, onSpeech: @escaping @Sendable (Bool) -> Void) {
        self.engine = engine; self.language = language; self.onHeard = onHeard; self.onSpeech = onSpeech
    }
    deinit { scratch.deallocate(); if let front { lg_front_destroy(front) } }

    func start() -> Bool {
        guard let slot = InputFanOut.shared.open() else { return false }
        self.slot = slot
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(50), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.drain() }
        self.timer = timer
        timer.resume()
        return true
    }

    func stop() {
        timer?.cancel(); timer = nil
        if let slot { InputFanOut.shared.close(slot) }
        slot = nil
    }

    private func drain() {
        guard let slot else { return }
        while true {
            let (count, inputRate) = InputFanOut.shared.drain(slot, into: scratch, capacity: 16_384)
            guard count > 0 else { break }
            if front == nil || inputRate != rate {
                if let front { lg_front_destroy(front) }
                front = lg_front_create(inputRate, 12)
                rate = inputRate
                handled = []
            }
            if let front { _ = lg_front_push(front, scratch, nil, Int32(count)) }
        }
        guard let front else { return }
        var segments = [LGSpeechSegment](repeating: LGSpeechSegment(), count: 16)
        let found = Int(segments.withUnsafeMutableBufferPointer { lg_front_segments(front, $0.baseAddress, 16) })
        onSpeech(found > 0 && segments[found - 1].closed == 0)
        for segment in segments.prefix(found) where segment.closed == 1 && segment.quietAfter >= Float(HandsFreePolicy.quietAroundSeconds) {
            let key = Int(segment.start * 100)
            guard !handled.contains(key) else { continue }
            handled.insert(key)
            let utterance = HeardUtterance(text: "", confidence: 0, start: Double(segment.start), end: Double(segment.end),
                                           quietBefore: Double(segment.quietBefore), quietAfter: Double(segment.quietAfter))
            guard HandsFreePolicy.isIsolated(utterance) else { continue }
            // When the word began on the wall clock: the front end has heard `lg_front_time` seconds so far.
            let onset = Date().addingTimeInterval(-(lg_front_time(front) - Double(segment.start)))
            // 0.3 s of the quiet around the word on each side (an isolated command has ≥ 0.35 s): the recognizer
            // hears the word with the pauses it was measured with (60-G2 speech gate).
            let length = Int((segment.end - segment.start) * 16_000) + 12_800
            var audio = [Float](repeating: 0, count: length)
            let copied = audio.withUnsafeMutableBufferPointer { lg_front_audio(front, max(0, segment.start - 0.3), segment.end + 0.3, $0.baseAddress, Int32(length)) }
            guard copied > 0 else { continue }
            let result = engine.transcribeCommand(Array(audio.prefix(Int(copied))), language: language)
            var heard = utterance
            heard.text = result.text
            heard.confidence = result.confidence
            if !result.text.isEmpty { onHeard((heard, onset)) }
        }
    }
}
