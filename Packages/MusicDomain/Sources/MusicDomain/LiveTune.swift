import AudioDSP
import Foundation

// MARK: - 60 · Live tune on an audio track (architect A2.2, A2.4; group V)
//
// The kernel insert (`LGLiveTune`, written by group T, wired by group K) snaps the lane to the song's
// scale (`Project.pitchClasses`: the key, a `PitchSet` or one of the 9 handpan layouts), to the
// chord tones of the chord track, or to every semitone. Nil on a track = off, bit-identical; a new
// vocal track starts with it off too (manager decision D1).

public enum TuneScale: String, Codable, CaseIterable, Sendable { case song, chordTones, chromatic }
/// The singer's range sets the detector's lowest pitch, and so the constant look-ahead: low 70 Hz
/// (14.3 ms), mid 100 Hz (10 ms), high 150 Hz (6.7 ms).
public enum VoiceRange: String, Codable, CaseIterable, Sendable {
    case low, mid, high
    public var minimumHz: Double {
        switch self {
        case .low: 70
        case .mid: 100
        case .high: 150
        }
    }
}

public struct LiveTuneSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var scale: TuneScale
    /// 0 natural … 1 robot.
    public var speed: Double
    /// 0…1; nil = 0.5.
    public var keepVibrato: Double?
    /// Nil = mid.
    public var range: VoiceRange?
    /// Formant shift in semitones (−12…12); nil = 0.
    public var formant: Double?
    /// Wet share (0…1); nil = 1.
    public var mix: Double?
    /// Monitor through the tune while recording ("Hear with tuning", manager decision D1); nil = true.
    public var onMonitor: Bool?
    public init(enabled: Bool = false, scale: TuneScale = .song, speed: Double = 0.5, keepVibrato: Double? = nil, range: VoiceRange? = nil,
                formant: Double? = nil, mix: Double? = nil, onMonitor: Bool? = nil) {
        self.enabled = enabled; self.scale = scale; self.speed = speed; self.keepVibrato = keepVibrato; self.range = range
        self.formant = formant; self.mix = mix; self.onMonitor = onMonitor
    }
    public func validate() throws {
        guard speed.isFinite, (0...1).contains(speed) else { throw MusicError.invalidProject }
        for value in [keepVibrato, mix].compactMap({ $0 }) { guard value.isFinite, (0...1).contains(value) else { throw MusicError.invalidProject } }
        if let formant { guard formant.isFinite, (-12...12).contains(formant) else { throw MusicError.invalidProject } }
    }
}

public extension Project {
    /// 60 · Sends each audio track's live tune (`lg_audio_tune`) and the chord track's tone masks
    /// (`lg_tune_chords`, staged with `revision` like the note curves) to a live or offline kernel.
    /// Live playback calls it next to `applyNoteCurves`, the export too, so both tune the same way.
    /// Step 0: sends nothing and succeeds; group V fills it. A song without tuned tracks must keep
    /// sending nothing (bit-identical).
    @discardableResult func applyAudioTune(to kernel: OpaquePointer, revision: Int) -> Bool {
        true
    }
}
