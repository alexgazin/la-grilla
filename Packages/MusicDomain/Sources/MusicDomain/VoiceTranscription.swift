import AudioDSP
import Foundation

// MARK: - 59 · Voice → MIDI v2 vocabulary (architect B1, B3, B4)
//
// The C++ analyzer (`GrillaVoice.h`, group E) delivers frames, onsets and chroma; the Swift side
// (group F) turns them into notes with expression, beatbox hits or chords, estimates key and tempo
// and snaps the result. These are the shared types; group F owns this file and the transcriber.
// No Apple AI, no Speech framework and no CoreML: Claude may tidy the notes afterwards and never
// receives the audio.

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
    /// Shorter than this is "Too short: sing at least one phrase."
    public static let minimumSeconds = 1.0
}

/// Rhythm snapping of the transcribed notes.
public enum RhythmSnap: String, CaseIterable, Codable, Sendable {
    case asSung, soft, sixteenth, eighth, eighthTriplet, songSwing

    /// The grid in ticks (0 = as sung).
    public var grid: Int {
        switch self {
        case .asSung: 0
        case .soft, .sixteenth, .songSwing: 240
        case .eighth: 480
        case .eighthTriplet: 320
        }
    }
    /// How far a note moves toward the grid.
    public var strength: Double { self == .soft ? 0.5 : 1 }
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

/// A bend point of a sung note, in seconds from the note's start (before the note has ticks).
public struct SungBendPoint: Codable, Equatable, Sendable {
    public var seconds: Double
    public var cents: Double
    public init(seconds: Double, cents: Double) { self.seconds = seconds; self.cents = cents }
}

/// A sung vibrato: rate, peak depth and the delay after the note's start.
public struct SungVibrato: Codable, Equatable, Sendable {
    public var rateHz: Double
    public var depthCents: Double
    public var delaySeconds: Double
    public init(rateHz: Double, depthCents: Double, delaySeconds: Double) {
        self.rateHz = rateHz; self.depthCents = depthCents; self.delaySeconds = delaySeconds
    }
}

/// What the voice did inside a note, in seconds; `NoteExpression` once the note is placed in ticks.
public struct SungExpression: Codable, Equatable, Sendable {
    /// Relative to the note's pitch, rising in time, at most `NoteExpression.maximumBendPoints`.
    public var bend: [SungBendPoint]
    public var vibrato: SungVibrato?
    public init(bend: [SungBendPoint] = [], vibrato: SungVibrato? = nil) { self.bend = bend; self.vibrato = vibrato }
    public var isEmpty: Bool { bend.isEmpty && vibrato == nil }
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
    public var expression: SungExpression?
    /// The voice slid into this note from the previous one without a new attack (no onset, no
    /// gap): it is placed overlapping the previous note slightly, so a mono instrument plays it legato.
    public var slurred: Bool
    public static let uncertainBelow = 0.6
    public init(onset: Double, duration: Double, pitch: Int, velocity: Int, confidence: Double,
                expression: SungExpression? = nil, slurred: Bool = false) {
        self.onset = onset; self.duration = duration; self.pitch = pitch; self.velocity = velocity
        self.confidence = confidence; self.expression = expression; self.slurred = slurred
    }
    public var isUnsure: Bool { confidence < Self.uncertainBelow }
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
    /// The class a pad plays back as (nil for other pads).
    public init?(pad: Int) {
        guard let found = Self.allCases.first(where: { $0.pad == pad }) else { return nil }
        self = found
    }
    /// English name; the app localizes it (`Compiler.padNames`).
    public var title: String { Compiler.padNames[pad] }
}

/// One beatbox hit before it becomes a `DrumEvent` of the "Beatbox" take.
public struct TranscribedHit: Equatable, Sendable {
    public var onset: Double
    public var kind: BeatboxClass
    public var velocity: Int
    public var confidence: Double
    /// The class that came second, for "Kick and snare sound alike".
    public var runnerUp: BeatboxClass?
    public init(onset: Double, kind: BeatboxClass, velocity: Int, confidence: Double, runnerUp: BeatboxClass? = nil) {
        self.onset = onset; self.kind = kind; self.velocity = velocity; self.confidence = confidence; self.runnerUp = runnerUp
    }
    public static let uncertainBelow = 0.35
    public var isUnsure: Bool { confidence < Self.uncertainBelow }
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
    /// "Worth checking" below this.
    public static let uncertainBelow = 0.5
    public var isUnsure: Bool { confidence < Self.uncertainBelow }
    /// Three dots of confidence: ●●● from 75 %, ●●○ from 50 %, ●○○ below.
    public var dots: Int { confidence >= 0.75 ? 3 : confidence >= 0.5 ? 2 : 1 }
}

/// An onset of the take: seconds and the onset function's strength.
public struct VoiceOnset: Equatable, Sendable {
    public var time: Double
    public var strength: Double
    public init(time: Double, strength: Double) { self.time = time; self.strength = strength }
}

/// What the analyzer found in a take: 10 ms frames, onsets and (chords mode) chroma.
public struct VoiceSignal: Sendable {
    /// Where the frames came from.
    public enum Source: String, Sendable { case analyzer, fallback, fixture }
    /// Seconds between frames.
    public static let hop = 0.01
    public var frames: [LGVoiceFrame]
    public var onsets: [VoiceOnset]
    /// 12 values per frame (`frames.count × 12`), or empty outside chords mode.
    public var chroma: [Float]
    public var duration: Double
    /// Largest absolute sample of the take and how many samples reached full scale (clipping).
    public var peak: Double
    public var clippedSamples: Int
    public var source: Source
    public init(frames: [LGVoiceFrame], onsets: [VoiceOnset] = [], chroma: [Float] = [], duration: Double,
                peak: Double = 0.5, clippedSamples: Int = 0, source: Source = .analyzer) {
        self.frames = frames; self.onsets = onsets; self.chroma = chroma; self.duration = duration
        self.peak = peak; self.clippedSamples = clippedSamples; self.source = source
    }
    /// The chroma of frame `index` (12 values), or nil.
    public func chroma(at index: Int) -> ArraySlice<Float>? {
        guard index >= 0, (index + 1) * 12 <= chroma.count else { return nil }
        return chroma[(index * 12)..<(index * 12 + 12)]
    }
}

/// What went wrong with a take, for the result notices (design 5.8).
public enum VoiceIssue: String, CaseIterable, Sendable {
    /// No notes, hits or chords (`voice.notice.nothing`).
    case nothing
    /// Many unsure notes or a high noise floor (`voice.notice.noisy`).
    case noisy
    /// The take is very quiet (`voice.notice.quiet`).
    case quiet
    /// Samples reached full scale (`voice.notice.clipped`).
    case clipped
    /// Shorter than a second (`voice.notice.short`).
    case short
    /// Beatbox: kick and snare are hard to tell apart (`voice.notice.confused`).
    case confused
    /// Chords: one note at a time (`voice.notice.monophonic`).
    case monophonic
    /// Chords: the beat from the speaker masks them (`voice.notice.bleed`).
    case bleed
}

/// The tempo of a free take.
public struct TempoEstimate: Equatable, Sendable {
    public var bpm: Double
    /// Seconds of the first beat from the take start.
    public var firstBeat: Double
    /// 0…1.
    public var confidence: Double
    public var beats: [Double]
    public init(bpm: Double, firstBeat: Double, confidence: Double, beats: [Double] = []) {
        self.bpm = bpm; self.firstBeat = firstBeat; self.confidence = confidence; self.beats = beats
    }
    /// The tempo rounded and kept inside the song limits.
    public var songBPM: Int { Int(min(240, max(40, bpm.rounded()))) }
}

/// A key the melody sounds like: a root and a scale (major, natural minor or a `ScaleCatalog` id).
public struct KeyCandidate: Equatable, Sendable, Identifiable {
    public var root: Int
    /// "major", "minor" or a `ScaleCatalog` id ("kurd", "dorian", …).
    public var scale: String
    public var score: Double
    public init(root: Int, scale: String, score: Double) { self.root = root; self.scale = scale; self.score = score }
    public var id: String { "\(root)-\(scale)" }
    public var isMinor: Bool { scale == "minor" || (ScaleCatalog.kind(scale)?.pitchSet().isMinor ?? false) }
    public var intervals: [Int] {
        switch scale {
        case "major": [0, 2, 4, 5, 7, 9, 11]
        case "minor": [0, 2, 3, 5, 7, 8, 10]
        default: ScaleCatalog.kind(scale)?.intervals ?? [0, 2, 4, 5, 7, 9, 11]
        }
    }
    /// "D minor", "F major", "D Kurd" (English; the app localizes the scale word).
    public var name: String {
        let root = Chord.roots[((self.root % 12) + 12) % 12]
        switch scale {
        case "major", "minor": return root + " " + NSLocalizedString(scale, comment: "Key mode")
        default: return root + " " + NSLocalizedString(ScaleCatalog.kind(scale)?.name ?? scale, comment: "Scale")
        }
    }
}

/// Everything one take became, ready for the result screen.
public struct VoiceTranscription: Sendable {
    public var mode: VoiceMode
    public var duration: Double
    public var notes: [TranscribedNote]
    public var hits: [TranscribedHit]
    public var chords: [TranscribedChord]
    public var keys: [KeyCandidate]
    public var tempo: TempoEstimate?
    public var issues: Set<VoiceIssue>
    public var source: VoiceSignal.Source
    public init(mode: VoiceMode, duration: Double, notes: [TranscribedNote] = [], hits: [TranscribedHit] = [],
                chords: [TranscribedChord] = [], keys: [KeyCandidate] = [], tempo: TempoEstimate? = nil,
                issues: Set<VoiceIssue> = [], source: VoiceSignal.Source = .analyzer) {
        self.mode = mode; self.duration = duration; self.notes = notes; self.hits = hits; self.chords = chords
        self.keys = keys; self.tempo = tempo; self.issues = issues; self.source = source
    }
    public var unsureCount: Int {
        switch mode {
        case .melody: notes.filter(\.isUnsure).count
        case .beatbox: hits.filter(\.isUnsure).count
        case .chords: chords.filter(\.isUnsure).count
        }
    }
    public var isEmpty: Bool {
        switch mode {
        case .melody: notes.isEmpty
        case .beatbox: hits.isEmpty
        case .chords: chords.isEmpty
        }
    }
}

extension LGVoiceFrame {
    /// The frame's pitch as a MIDI number (nil when unvoiced).
    public var midi: Double? { f0 > 20 && f0.isFinite ? 69 + 12 * log2(Double(f0) / 440) : nil }
    /// Level in dBFS (RMS).
    public var decibels: Double { 20 * log10(max(1e-6, Double(rms))) }
}

// MARK: - Synthetic takes (tests and UI fixtures)

/// Deterministic synthetic analyzer output: what group E's analyzer reports for an ideal take.
/// Unit tests check the musical logic on it; UI tests (`--voice-fixture=…`) use it instead of a
/// microphone. It is never presented as a real recording (`VoiceSignal.Source.fixture`).
public enum VoiceSynth {
    public struct Note: Sendable {
        public var onset: Double
        public var duration: Double
        /// MIDI pitch, fractional for intonation.
        public var pitch: Double
        /// Level in dBFS.
        public var loudness: Double
        public var vibrato: SungVibrato?
        /// A scoop into the note: starts this many cents off and reaches the pitch after `scoopSeconds`.
        public var scoopCents: Double
        public var scoopSeconds: Double
        /// Glides from the previous note over this many seconds, with no new attack.
        public var slide: Double
        public init(onset: Double, duration: Double, pitch: Double, loudness: Double = -18, vibrato: SungVibrato? = nil,
                    scoopCents: Double = 0, scoopSeconds: Double = 0.08, slide: Double = 0) {
            self.onset = onset; self.duration = duration; self.pitch = pitch; self.loudness = loudness; self.vibrato = vibrato
            self.scoopCents = scoopCents; self.scoopSeconds = scoopSeconds; self.slide = slide
        }
    }

    public struct Hit: Sendable {
        public var time: Double
        public var kind: BeatboxClass
        public var loudness: Double
        public init(time: Double, kind: BeatboxClass, loudness: Double = -14) { self.time = time; self.kind = kind; self.loudness = loudness }
    }

    /// A small deterministic random source (xorshift).
    struct Random {
        var state: UInt64
        init(_ seed: UInt64) { state = (seed &* 0x9E37_79B9_7F4A_7C15) | 1 }
        mutating func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 1_000_000) / 1_000_000
        }
        mutating func gaussian() -> Double { (0..<4).reduce(0) { total, _ in total + next() } - 2 }
    }

    static func frame(time: Double) -> LGVoiceFrame { var frame = LGVoiceFrame(); frame.time = Float(time); return frame }

    /// A sung or hummed melody: frames with pitch (scoops, slides, vibrato, jitter), voicing and level,
    /// and an onset at every note that is attacked (not slid into).
    public static func melody(_ notes: [Note], duration: Double, noise: Double = -62, jitterCents: Double = 3,
                              voicing: ClosedRange<Double> = 0.92...0.98, seed: UInt64 = 1) -> VoiceSignal {
        var random = Random(seed)
        let ordered = notes.sorted { $0.onset < $1.onset }
        let count = Int((duration / VoiceSignal.hop).rounded(.down))
        var frames: [LGVoiceFrame] = []
        frames.reserveCapacity(count)
        var previousLevel = noise
        for index in 0..<count {
            let time = Double(index) * VoiceSignal.hop
            var frame = frame(time: time)
            if let position = ordered.firstIndex(where: { $0.onset <= time && time < $0.onset + $0.duration }) {
                let note = ordered[position], local = time - note.onset
                var pitch = note.pitch
                if note.slide > 0, local < note.slide, position > 0 {
                    pitch = ordered[position - 1].pitch + (note.pitch - ordered[position - 1].pitch) * local / note.slide
                } else if note.scoopCents != 0, local < note.scoopSeconds {
                    pitch += note.scoopCents / 100 * (1 - local / note.scoopSeconds)
                }
                if let vibrato = note.vibrato, local > vibrato.delaySeconds {
                    let ramp = min(1, (local - vibrato.delaySeconds) / 0.1)
                    pitch += vibrato.depthCents / 100 * ramp * sin(2 * Double.pi * vibrato.rateHz * (local - vibrato.delaySeconds))
                }
                pitch += jitterCents / 100 * random.gaussian()
                let attack = note.slide > 0 ? 1 : min(1, 0.3 + local / 0.02)
                let release = min(1, 0.4 + (note.duration - local) / 0.03)
                let level = note.loudness + 20 * log10(max(0.05, attack * release))
                frame.f0 = Float(440 * pow(2, (pitch - 69) / 12))
                frame.voicedProb = Float(voicing.lowerBound + (voicing.upperBound - voicing.lowerBound) * random.next())
                frame.rms = Float(pow(10, level / 20))
                frame.centroid = Float(1_200 + 400 * random.next()); frame.lowRatio = 0.05; frame.highRatio = 0.02; frame.flatness = 0.1
            } else {
                frame.voicedProb = Float(0.03 * random.next())
                frame.rms = Float(pow(10, (noise + 2 * random.gaussian()) / 20))
                frame.centroid = Float(3_000 + 500 * random.next()); frame.lowRatio = 0.1; frame.highRatio = 0.2; frame.flatness = 0.6
            }
            let level = frame.decibels
            frame.flux = Float(max(0, level - previousLevel) / 20)
            previousLevel = level
            frames.append(frame)
        }
        let onsets = ordered.filter { $0.slide <= 0 }.map { VoiceOnset(time: $0.onset, strength: 0.9 + 0.2 * random.next()) }
        return VoiceSignal(frames: frames, onsets: onsets, duration: duration, peak: 0.5, source: .fixture)
    }

    /// The features a synthetic beatbox sound has (group E's corpus: kick sweep, snare noise and
    /// tone, hats above 6 kHz, the open hat ringing 250 ms).
    public static func features(_ kind: BeatboxClass, variation: Double = 0, level: Double = -14) -> BeatboxFeatures {
        let v = 1 + variation
        switch kind {
        case .kick: return BeatboxFeatures(centroid: 220 * v, lowRatio: min(0.95, 0.65 * v), highRatio: 0.02, flatness: 0.12, decay: 0.12 * v, level: level)
        case .snare: return BeatboxFeatures(centroid: 2_400 * v, lowRatio: 0.08, highRatio: 0.12 * v, flatness: min(0.95, 0.55 * v), decay: 0.14, level: level)
        case .closedHat: return BeatboxFeatures(centroid: 7_800 * v, lowRatio: 0.01, highRatio: min(0.95, 0.72 * v), flatness: 0.75, decay: 0.04 * v, level: level)
        case .openHat: return BeatboxFeatures(centroid: 7_600 * v, lowRatio: 0.01, highRatio: min(0.95, 0.7 * v), flatness: 0.78, decay: 0.26 * v, level: level)
        case .rim: return BeatboxFeatures(centroid: 2_000 * v, lowRatio: 0.05, highRatio: 0.1, flatness: 0.15, decay: 0.03, level: level)
        }
    }

    /// A beatbox take: each hit rings with its class's features and decays 12 dB over its decay time.
    public static func beatbox(_ hits: [Hit], duration: Double, noise: Double = -62, seed: UInt64 = 1) -> VoiceSignal {
        var random = Random(seed)
        let count = Int((duration / VoiceSignal.hop).rounded(.down))
        var frames: [LGVoiceFrame] = []
        frames.reserveCapacity(count)
        for index in 0..<count {
            var silent = frame(time: Double(index) * VoiceSignal.hop)
            silent.rms = Float(pow(10, (noise + 2 * random.gaussian()) / 20)); silent.centroid = 3_000; silent.lowRatio = 0.1; silent.highRatio = 0.2; silent.flatness = 0.6
            frames.append(silent)
        }
        let ordered = hits.sorted { $0.time < $1.time }
        for (position, hit) in ordered.enumerated() {
            let sound = features(hit.kind, variation: 0.16 * (random.next() - 0.5), level: hit.loudness)
            let next = position + 1 < ordered.count ? ordered[position + 1].time : duration
            let first = Int((hit.time / VoiceSignal.hop).rounded())
            let last = min(count, Int((min(next, hit.time + sound.decay * 3) / VoiceSignal.hop).rounded()))
            guard first < last else { continue }
            for index in first..<last {
                let local = Double(index - first) * VoiceSignal.hop
                let level = hit.loudness - 12 * local / max(0.01, sound.decay)
                guard level > noise else { break }
                frames[index].rms = Float(pow(10, level / 20))
                frames[index].centroid = Float(sound.centroid); frames[index].lowRatio = Float(sound.lowRatio)
                frames[index].highRatio = Float(sound.highRatio); frames[index].flatness = Float(sound.flatness)
                frames[index].flux = index == first ? 1 : 0
                if hit.kind == .kick { frames[index].f0 = 60; frames[index].voicedProb = 0.4 }
            }
        }
        let onsets = ordered.map { VoiceOnset(time: $0.time, strength: 0.8 + 0.4 * random.next()) }
        return VoiceSignal(frames: frames, onsets: onsets, duration: duration, peak: 0.6, source: .fixture)
    }

    /// An instrument take of chords: chroma of the chord tones with some harmonic bleed and noise,
    /// the bass (slash or root) as the frame pitch, an onset at each chord.
    public static func chords(_ spans: [(onset: Double, duration: Double, chord: Chord)], duration: Double, noise: Double = 0.08,
                              seed: UInt64 = 1) -> VoiceSignal {
        var random = Random(seed)
        let count = Int((duration / VoiceSignal.hop).rounded(.down))
        var frames: [LGVoiceFrame] = []
        var chroma = [Float](repeating: 0, count: count * 12)
        let weights = [1, 0.75, 0.85, 0.6, 0.5, 0.5]
        for index in 0..<count {
            let time = Double(index) * VoiceSignal.hop
            var frame = frame(time: time)
            if let span = spans.first(where: { $0.onset <= time && time < $0.onset + $0.duration }) {
                let local = time - span.onset
                var bins = (0..<12).map { _ in noise * (0.5 + random.next()) }
                let tones = span.chord.effectiveIntervals.map { (span.chord.root + $0) % 12 }
                for (order, tone) in tones.enumerated() {
                    let weight = weights[min(5, order)]
                    bins[tone] += weight; bins[(tone + 7) % 12] += 0.12 * weight
                }
                let peak = bins.max() ?? 1
                for pc in 0..<12 { chroma[index * 12 + pc] = Float(bins[pc] / peak) }
                let bass = span.chord.slashBass ?? span.chord.root
                frame.f0 = Float(440 * pow(2, (Double(40 + (bass + 8) % 12) - 69) / 12))
                frame.voicedProb = 0.6
                frame.rms = Float(pow(10, (-18 - 6 * local) / 20))
                frame.centroid = 900; frame.lowRatio = 0.2; frame.highRatio = 0.03; frame.flatness = 0.2
            } else {
                frame.rms = Float(pow(10, -62.0 / 20)); frame.centroid = 3_000; frame.flatness = 0.6
            }
            frames.append(frame)
        }
        let onsets = spans.map { VoiceOnset(time: $0.onset, strength: 1) }
        return VoiceSignal(frames: frames, onsets: onsets, chroma: chroma, duration: duration, peak: 0.5, source: .fixture)
    }
}

/// The named takes of `--voice-fixture=<name>` (design 12), built from `VoiceSynth`.
public enum VoiceFixtures {
    public static let names = ["melody-vibrato", "melody-free", "beatbox", "beatbox-calibration", "chords", "silence", "noisy", "out-of-range", "long-118s"]

    public struct Fixture: Sendable {
        public var mode: VoiceMode
        public var freeTake: Bool
        public var signal: VoiceSignal
    }

    /// The fixture `name` against a song at `bpm` (tempo-locked fixtures follow it).
    public static func make(_ name: String, bpm: Double) -> Fixture? {
        let beat = 60 / max(40, min(240, bpm))
        switch name {
        case "melody-vibrato": return Fixture(mode: .melody, freeTake: false, signal: melodyVibrato(beat: beat))
        case "melody-free": return Fixture(mode: .melody, freeTake: true, signal: steady(beats: 16, bpm: 96, first: 0.6, pitches: [62, 65, 69, 67]))
        case "beatbox", "beatbox-calibration": return Fixture(mode: .beatbox, freeTake: false, signal: twoBars(beat: beat))
        case "chords":
            let chords = [Chord(root: 9, quality: .minor), Chord(root: 5), Chord(root: 0), Chord(root: 7)]
            let spans = chords.enumerated().map { (onset: 0.05 + Double($0.offset) * 4 * beat, duration: 4 * beat, chord: $0.element) }
            return Fixture(mode: .chords, freeTake: false, signal: VoiceSynth.chords(spans, duration: 16 * beat + 0.2))
        case "silence": return Fixture(mode: .melody, freeTake: false, signal: VoiceSynth.melody([], duration: 4, noise: -70))
        case "noisy":
            let pitches: [Double] = [60, 62, 64, 65, 67, 65, 64, 62]
            let notes = pitches.enumerated().map { VoiceSynth.Note(onset: 0.3 + Double($0.offset) * beat, duration: beat * 0.9, pitch: $0.element) }
            return Fixture(mode: .melody, freeTake: false, signal: VoiceSynth.melody(notes, duration: 8 * beat + 0.6, noise: -30, jitterCents: 45, voicing: 0.5...0.66, seed: 7))
        case "out-of-range":
            let pitches: [Double] = [36, 38, 40, 41, 43, 40]
            let notes = pitches.enumerated().map { VoiceSynth.Note(onset: 0.3 + Double($0.offset) * beat, duration: beat * 0.9, pitch: $0.element) }
            return Fixture(mode: .melody, freeTake: false, signal: VoiceSynth.melody(notes, duration: 6 * beat + 0.6))
        case "long-118s":
            return Fixture(mode: .melody, freeTake: true, signal: steady(beats: 180, bpm: 92, first: 0.4, pitches: [60, 62, 64, 67, 69, 67, 64, 62], duration: 118))
        default: return nil
        }
    }

    static func melodyVibrato(beat: Double) -> VoiceSignal {
        var notes: [VoiceSynth.Note] = []
        var time = 0.5 * beat
        let plan: [(pitch: Double, beats: Double, vibrato: SungVibrato?, scoop: Double)] = [
            (62, 1, nil, 0), (64, 1, nil, 0), (65, 1, nil, 0), (69, 2, SungVibrato(rateHz: 5.5, depthCents: 45, delaySeconds: 0.25), 0),
            (67, 1, nil, -80), (65, 1, nil, 0), (64, 1, nil, 0), (69, 0.5, nil, 0), (69, 0.5, nil, 0),
            (62, 2, SungVibrato(rateHz: 5.8, depthCents: 40, delaySeconds: 0.2), 0),
        ]
        for step in plan {
            notes.append(VoiceSynth.Note(onset: time, duration: step.beats * beat * 0.9, pitch: step.pitch, vibrato: step.vibrato, scoopCents: step.scoop))
            time += step.beats * beat
        }
        return VoiceSynth.melody(notes, duration: time + 0.3)
    }

    static func steady(beats: Int, bpm: Double, first: Double, pitches: [Int], duration: Double? = nil) -> VoiceSignal {
        let beat = 60 / bpm
        let notes = (0..<beats).map { VoiceSynth.Note(onset: first + Double($0) * beat, duration: beat * 0.8, pitch: Double(pitches[$0 % pitches.count])) }
        return VoiceSynth.melody(notes, duration: duration ?? (first + Double(beats) * beat + 0.3))
    }

    static func twoBars(beat: Double) -> VoiceSignal {
        let pattern: [BeatboxClass] = [.kick, .closedHat, .snare, .closedHat, .kick, .closedHat, .snare, .closedHat]
        var hits: [VoiceSynth.Hit] = []
        for bar in 0..<2 {
            for (step, kind) in pattern.enumerated() {
                let last = bar == 1 && step == 7
                hits.append(VoiceSynth.Hit(time: 0.1 + Double(bar * 8 + step) * beat / 2, kind: last ? .openHat : kind))
            }
        }
        return VoiceSynth.beatbox(hits, duration: 0.1 + 8 * beat + 0.4)
    }

    /// Three examples of `kind` for the calibration fixture (slightly different each time).
    public static func calibrationExamples(_ kind: BeatboxClass) -> [BeatboxFeatures] {
        [-0.06, 0, 0.06].map { VoiceSynth.features(kind, variation: $0) }
    }

    /// A plain rendering of a synthetic take for its source recording: sines at the frame pitch,
    /// noise for unvoiced sounds, at the frame levels.
    public static func render(_ signal: VoiceSignal, rate: Double = 48_000) -> [Float] {
        let count = Int(signal.duration * rate)
        var output = [Float](repeating: 0, count: count)
        var phase = 0.0
        var random = VoiceSynth.Random(3)
        let perFrame = Int(rate * VoiceSignal.hop)
        for (index, frame) in signal.frames.enumerated() {
            let start = index * perFrame
            guard start < count else { break }
            let amplitude = Double(frame.rms) * sqrt(2)
            let voiced = frame.f0 > 0 && frame.voicedProb >= 0.5
            for sample in start..<min(count, start + perFrame) {
                if voiced {
                    phase += 2 * Double.pi * Double(frame.f0) / rate
                    if phase > 2 * Double.pi { phase -= 2 * Double.pi }
                    output[sample] = Float(amplitude * sin(phase))
                } else {
                    output[sample] = Float(amplitude * (2 * random.next() - 1))
                }
            }
        }
        return output
    }
}
