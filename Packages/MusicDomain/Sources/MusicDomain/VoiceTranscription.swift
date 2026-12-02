import Foundation

// MARK: - 59 · Voice → MIDI v2 vocabulary (architect B1, B3, B4)
//
// The C++ analyzer (`GrillaVoice.h`, group E) delivers frames, onsets and chroma; the Swift side
// (group F) turns them into notes with expression, beatbox hits or chords, estimates key and tempo
// and snaps the result. These are the shared types; group F owns this file and the transcriber.
// No Apple AI and no CoreML: Claude may tidy the notes afterwards and never receives the audio.

/// What the take becomes.
public enum VoiceMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Singing, humming or whistling → notes with bends and vibrato on a melodic track.
    case melody
    /// "Boom", "ka", "ts" → a "Beatbox" drum take.
    case beatbox
    /// Guitar or piano into the mic → chords on the chord track (and an optional note draft).
    case chords

    public var id: String { rawValue }
    /// The analyzer mode (`LG_VOICE_MELODY`, `LG_VOICE_BEATBOX`, `LG_VOICE_CHORDS`).
    public var kernelMode: Int32 {
        switch self {
        case .melody: 0
        case .beatbox: 1
        case .chords: 2
        }
    }
    /// `Localizable.strings` key of the segment title ("voice.mode.melody", …).
    public var titleKey: String { "voice.mode." + rawValue }
}

/// Takes are analysed while recording, up to this long (Float32 mono at 48 kHz stays under the
/// 32 MB asset cap). `AudioAssetRecord.validate` accepts takes of this length plus a margin.
public enum VoiceTake {
    public static let maximumSeconds = 120.0
}

/// Rhythm snapping of the transcribed notes.
public enum RhythmSnap: String, CaseIterable, Codable, Sendable {
    case asSung, soft, sixteenth, eighth, eighthTriplet, songSwing
}

/// Pitch snapping: to semitones, to the song's key or scale, or long notes onto chord tones.
public enum PitchSnap: String, CaseIterable, Codable, Sendable {
    case semitone, scale, chordTones
}

/// What expression the notes keep.
public enum ExpressionSnap: String, CaseIterable, Codable, Sendable {
    case bendsAndVibrato, vibratoOnly, flat
}

public struct TranscriptionOptions: Codable, Equatable, Sendable {
    public var mode: VoiceMode
    public var rhythm: RhythmSnap
    public var pitch: PitchSnap
    public var expression: ExpressionSnap
    /// Seconds added to every onset (the existing "timing offset").
    public var offsetSeconds: Double
    /// A take with no beat: estimate the tempo and offer it to the song.
    public var freeTake: Bool
    public init(mode: VoiceMode = .melody, rhythm: RhythmSnap = .asSung, pitch: PitchSnap = .semitone,
                expression: ExpressionSnap = .bendsAndVibrato, offsetSeconds: Double = 0, freeTake: Bool = false) {
        self.mode = mode; self.rhythm = rhythm; self.pitch = pitch; self.expression = expression
        self.offsetSeconds = offsetSeconds; self.freeTake = freeTake
    }
}

/// One note found in a melody take, before it becomes a `NoteEvent`.
public struct TranscribedNote: Equatable, Sendable {
    /// Seconds from the take start.
    public var onset: Double
    public var duration: Double
    public var pitch: Int
    public var velocity: Int
    /// 0…1; below `uncertainBelow` the UI marks it "unsure".
    public var confidence: Double
    /// Bends relative to `pitch` and vibrato, in seconds until the notes are placed in ticks.
    public var expression: NoteExpression?
    public static let uncertainBelow = 0.6
    public init(onset: Double, duration: Double, pitch: Int, velocity: Int, confidence: Double, expression: NoteExpression? = nil) {
        self.onset = onset; self.duration = duration; self.pitch = pitch; self.velocity = velocity
        self.confidence = confidence; self.expression = expression
    }
}

/// The beatbox sounds and the pads they play.
public enum BeatboxClass: String, CaseIterable, Codable, Sendable {
    case kick, snare, closedHat, openHat, rim

    /// The drum pad (`Compiler.padNames`): kick 0, snare 1, closed hat 2, open hat 3, rim 5.
    public var pad: Int {
        switch self {
        case .kick: 0
        case .snare: 1
        case .closedHat: 2
        case .openHat: 3
        case .rim: 5
        }
    }
}

/// One beatbox hit before it becomes a `DrumEvent` of the "Beatbox" take.
public struct TranscribedHit: Equatable, Sendable {
    public var onset: Double
    public var kind: BeatboxClass
    public var velocity: Int
    public var confidence: Double
    public init(onset: Double, kind: BeatboxClass, velocity: Int, confidence: Double) {
        self.onset = onset; self.kind = kind; self.velocity = velocity; self.confidence = confidence
    }
}

/// One chord found in an instrument take, with its two runners-up.
public struct TranscribedChord: Equatable, Sendable {
    public var onset: Double
    public var duration: Double
    public var chord: Chord
    public var confidence: Double
    public var alternatives: [(chord: Chord, confidence: Double)]
    public init(onset: Double, duration: Double, chord: Chord, confidence: Double, alternatives: [(chord: Chord, confidence: Double)] = []) {
        self.onset = onset; self.duration = duration; self.chord = chord; self.confidence = confidence; self.alternatives = alternatives
    }
    public static func == (left: TranscribedChord, right: TranscribedChord) -> Bool {
        left.onset == right.onset && left.duration == right.duration && left.chord == right.chord && left.confidence == right.confidence
            && left.alternatives.map(\.chord) == right.alternatives.map(\.chord) && left.alternatives.map(\.confidence) == right.alternatives.map(\.confidence)
    }
}
