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

public extension LiveTuneSettings {
    /// Retune time of `speed`: 400 ms at 0 (natural) down to 0 ms at 1 (robot), on a square curve so
    /// the fast end has room.
    var retuneMs: Double { 400 * pow(1 - max(0, min(1, speed)), 2) }

    /// The highest pitch the detector follows for the singer's range.
    var maximumHz: Double {
        switch range ?? .mid {
        case .low: 700
        case .mid: 1_000
        case .high: 1_300
        }
    }

    /// The kernel's insert (`LGLiveTune`) for a track of `project`: the song's scale as a 12-bit
    /// pitch-class mask (C = bit 0; a handpan layout's scale too), chord tones from `lg_tune_chords`
    /// with the scale where no chord sounds, or every semitone.
    func kernel(in project: Project) -> LGLiveTune {
        let mask: Int32 = scale == .chromatic ? 0xFFF : LiveTuneSettings.mask(project.pitchClasses)
        return LGLiveTune(enabled: enabled ? 1 : 0, applyOnPlayback: 1, applyOnMonitor: (onMonitor ?? true) ? 1 : 0, pitchClassMask: mask,
                          followChords: scale == .chordTones ? 1 : 0, retuneMs: Float(retuneMs), keepVibrato: Float(keepVibrato ?? 0.5),
                          minHz: Float((range ?? .mid).minimumHz), maxHz: Float(maximumHz), formantSemitones: Float(formant ?? 0), mix: Float(mix ?? 1),
                          referenceHz: 440)
    }

    /// Bit n set for each pitch class n.
    static func mask(_ classes: Set<Int>) -> Int32 {
        classes.reduce(Int32(0)) { $0 | (Int32(1) << Int32((($1 % 12) + 12) % 12)) }
    }
}

public extension Project {
    /// 60 · The chord track as the live tune's chord masks (the section's key shift applied), for
    /// `lg_tune_chords`, in ticks from `rangeStart` (an export of a range starts its clock there).
    func tuneChords(rangeStart: Int = 0) -> [LGTuneChord] {
        ChordTones.timeline(self).compactMap { span -> LGTuneChord? in
            let start = max(0, span.range.lowerBound - rangeStart), end = span.range.upperBound - rangeStart
            guard end > start else { return nil }
            let classes = ChordTones.pitchClasses(span.chord).tones.map { $0 + span.transpose }
            return LGTuneChord(tick: Int32(start), duration: Int32(end - start), pitchClassMask: LiveTuneSettings.mask(Set(classes)))
        }.prefix(4_096).map { $0 }
    }

    /// 60 · Sends each audio track's live tune (`lg_audio_tune`) and the chord track's tone masks
    /// (`lg_tune_chords`, staged with `revision` like the note curves) to a live or offline kernel.
    /// Live playback calls it next to `applyNoteCurves`, the export too, so both tune the same way.
    /// Every lane without an enabled tune gets NULL (off, bit-identical; a reused live kernel is
    /// switched back), so a song without tuned tracks sounds exactly as before. The chord masks go
    /// only while a track follows the chords, in ticks from `rangeStart` (an export passes its range's
    /// start). The kernel's answers do not fail the caller: a lane the kernel cannot tune plays dry.
    @discardableResult func applyAudioTune(to kernel: OpaquePointer, revision: Int, rangeStart: Int = 0) -> Bool {
        let tracks = (audioTracks ?? []).prefix(AudioTrackEditing.kernelLanes)
        for lane in 0..<AudioTrackEditing.kernelLanes {
            if lane < tracks.count, let tune = tracks[lane].tune, tune.enabled {
                var value = tune.kernel(in: self)
                _ = lg_audio_tune(kernel, Int32(lane), &value)
            } else {
                _ = lg_audio_tune(kernel, Int32(lane), nil)
            }
        }
        // 60 · Voice 2.0 (group G's settings, group K's insert): each lane's vocoder or talkbox, NULL when off
        // (bit-identical). Its "song's chords" carrier plays the chord tones sent below.
        for lane in 0..<AudioTrackEditing.kernelLanes {
            if lane < tracks.count, let vocoder = tracks[lane].vocoder, vocoder.enabled {
                var value = vocoder.kernel(sourceTrack: vocoderSourceTrack(vocoder.carrier) ?? 0, keyRoot: keyRoot)
                _ = lg_audio_vocoder(kernel, Int32(lane), &value)
            } else {
                _ = lg_audio_vocoder(kernel, Int32(lane), nil)
            }
        }
        let vocoderChords = tracks.contains { $0.vocoder?.enabled == true && $0.vocoder?.carrier == .chords }
        if vocoderChords || tracks.contains(where: { $0.tune?.enabled == true && $0.tune?.scale == .chordTones }) {
            let chords = tuneChords(rangeStart: rangeStart)
            _ = chords.withUnsafeBufferPointer { lg_tune_chords(kernel, $0.baseAddress, Int32($0.count), Int32(clamping: revision)) }
        }
        return true
    }
}
