import AVFoundation
import AudioDSP
import Foundation
import MusicDomain

/// 59 · "Hear the instrument while I sing" (architect B5): while a melody take records, group E's
/// causal follower (`lg_voice_follow_*`, YIN at 16 kHz with hysteresis onsets) turns the microphone
/// into note-on, note-off and per-note bend events, and the on-screen keybed's MIDI connection plays
/// them on the target track with MPE (`lg_midi_push`, ±48 semitones per member channel). Monitoring
/// only: the take itself is still analysed in full after Stop. Wired or USB headphones only —
/// Bluetooth lags 150–250 ms and a speaker would leak into the microphone — and the switch is hidden
/// when the device check fails (no follower in this build). No Apple speech or AI is involved.
enum VoiceLiveAvailability: Equatable {
    /// Wired or USB headphones: the switch works.
    case ready
    /// Bluetooth or AirPlay: off, with "Bluetooth lags 150–250 ms. Plug in wired headphones."
    case bluetooth
    /// The speaker: off, with "Put on wired headphones so the mic doesn't hear the instrument."
    case speaker
    /// The device check failed (no follower): the switch is hidden.
    case unsupported

    /// Whether group E's live follower exists in this build (checked once).
    static let followerAvailable: Bool = {
        guard let follower = lg_voice_follow_create(48_000) else { return false }
        lg_voice_follow_destroy(follower)
        return true
    }()

    /// The current route, or `--route-fixture=<bluetooth|wired|speaker>` under UI tests (which also
    /// stands in for the device check there).
    @MainActor static func current(_ audio: AudioController) -> VoiceLiveAvailability {
        let fixture = Build59Launch.current.routeFixture
        guard followerAvailable || fixture != nil else { return .unsupported }
        let kind: AudioRouteKind
        switch fixture {
        case "bluetooth": kind = .bluetooth
        case "wired": kind = .wired
        case "speaker": kind = .speaker
        default: kind = AudioRouteAdvice.kind(portTypes: audio.outputPortTypes)
        }
        switch kind {
        case .wired, .usb: return .ready
        case .bluetooth, .airPlay: return .bluetooth
        case .speaker, .other: return .speaker
        }
    }
}

/// The follower itself, fed on the voice analysis queue (`VoiceAnalysisFeed`); events go to the main actor.
final class VoiceLiveWorker: @unchecked Sendable {
    private let lock = NSLock()
    private var follower: OpaquePointer?
    private var events = [LGVoiceEvent](repeating: LGVoiceEvent(), count: 64)
    private let deliver: @Sendable ([LGVoiceEvent]) -> Void

    init?(inputRate: Double, deliver: @escaping @Sendable ([LGVoiceEvent]) -> Void) {
        guard let follower = lg_voice_follow_create(inputRate) else { return nil }
        self.follower = follower; self.deliver = deliver
    }
    deinit { if let follower { lg_voice_follow_destroy(follower) } }

    /// Mono microphone PCM at the input rate (never on the audio thread).
    func push(_ samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress, !samples.isEmpty else { return }
        lock.lock()
        guard let follower else { lock.unlock(); return }
        let count = events.withUnsafeMutableBufferPointer { Int(lg_voice_follow_push(follower, base, Int32(samples.count), $0.baseAddress, Int32($0.count))) }
        let found = Array(events.prefix(max(0, min(count, events.count))))
        lock.unlock()
        if !found.isEmpty { deliver(found) }
    }

    func close() { lock.lock(); if let follower { lg_voice_follow_destroy(follower) }; follower = nil; lock.unlock() }
}

/// Plays the follower's events on a track through the keybed connection (MPE), and restores the
/// keybed's own MPE choice afterwards.
@MainActor final class VoiceLiveMonitor {
    private let midi: MIDIController
    private let audio: AudioController
    private let track: Track
    private let index: Int
    private var held = Set<Int>()
    private(set) var worker: VoiceLiveWorker?
    private let previousKeys: Bool

    init(midi: MIDIController, audio: AudioController, track: Track, index: Int) {
        self.midi = midi; self.audio = audio; self.track = track; self.index = index
        previousKeys = midi.mpeKeys
    }

    /// The worker for the microphone's format (made when the input starts).
    func makeWorker(inputRate: Double) -> VoiceLiveWorker? {
        guard worker == nil else { return worker }
        midi.mpeKeys = true
        audio.setMPE(true)
        worker = VoiceLiveWorker(inputRate: inputRate) { [weak self] events in
            Task { @MainActor in self?.play(events) }
        }
        return worker
    }

    private func play(_ events: [LGVoiceEvent]) {
        guard worker != nil else { return }
        for event in events {
            let pitch = Int(event.pitch)
            guard (0...127).contains(pitch) else { continue }
            switch event.kind {
            case Int32(LG_VOICE_EVENT_ON):
                if midi.playKey(pitch, down: true, track: track, index: index, velocity: Int(min(127, max(1, event.velocity)))) { held.insert(pitch) }
            case Int32(LG_VOICE_EVENT_OFF):
                if held.remove(pitch) != nil { _ = midi.playKey(pitch, down: false, track: track, index: index) }
            default:
                if held.contains(pitch) { midi.keyExpression(pitch, bend: Double(event.cents) / 100, pressure: 1) }
            }
        }
    }

    /// Releases every note, closes the follower and gives the keybed back its own MPE choice.
    func stop() {
        worker?.close(); worker = nil
        for pitch in held { _ = midi.playKey(pitch, down: false, track: track, index: index) }
        held.removeAll()
        midi.releaseKeyboard()
        midi.mpeKeys = previousKeys
        audio.setMPE(UserDefaults.standard.bool(forKey: "keyboard.mpe") || previousKeys)
    }
}
