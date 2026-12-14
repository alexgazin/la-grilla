import Foundation
import Synchronization

// MARK: - 71 · «Лента»: a tape loop read by four heads
//
// One phrase (a handpan, a voice, anything the microphone hears) goes onto a loop of "tape". Four heads read it at
// once, each with its own window (start, length), speed (musical steps plus fine cents), direction, pan, level, a
// one-knob DJ filter and a send to the space (a small reverb). Two heads a few cents apart drift out of phase and back
// (Steve Reich); windows of different lengths never line up the same way twice (Brian Eno). "Inertia" lets a head's
// speed glide like a reel; "Layers" (sound on sound) keeps the old pass under the new one; the tape itself can wobble
// (wow and flutter), age (warmth, hiss, saturation), slow down for everyone (varispeed) and brake to a stop.
//
// Pure DSP on Float buffers: the app runs `process` on the audio thread, the tests run it here. The main thread talks
// to it through a small command queue and plain knob storage; nothing allocates while it plays.

public struct TapeHead: Codable, Equatable, Sendable {
    public var on = true
    /// Window inside the loop, as fractions of it.
    public var start = 0.0
    public var length = 1.0
    /// Musical speed: semitones (−24…24, 12 = an octave up, twice as fast) plus fine cents (−50…50).
    public var semitones = 0
    public var cents = 0.0
    public var reverse = false
    public var pan = 0.0
    public var level = 0.8
    /// −1…1: below 0 a low-pass closes, above 0 a high-pass opens; 0 is flat.
    public var filter = 0.0
    /// How much of the head goes to the space (0…1).
    public var space = 0.3

    public init(on: Bool = true, start: Double = 0, length: Double = 1, semitones: Int = 0, cents: Double = 0,
                reverse: Bool = false, pan: Double = 0, level: Double = 0.8, filter: Double = 0, space: Double = 0.3) {
        self.on = on; self.start = start; self.length = length; self.semitones = semitones; self.cents = cents
        self.reverse = reverse; self.pan = pan; self.level = level; self.filter = filter; self.space = space
    }

    /// Playback rate: 2^(semitones/12 + cents/1200).
    public var speed: Double { pow(2, Double(semitones) / 12 + cents / 1200) }

    public func clamped() -> TapeHead {
        var head = self
        head.start = min(0.95, max(0, start.isFinite ? start : 0))
        head.length = min(1, max(0.02, length.isFinite ? length : 1))
        head.semitones = min(24, max(-24, semitones))
        head.cents = min(50, max(-50, cents.isFinite ? cents : 0))
        head.pan = min(1, max(-1, pan.isFinite ? pan : 0))
        head.level = min(1, max(0, level.isFinite ? level : 0))
        head.filter = min(1, max(-1, filter.isFinite ? filter : 0))
        head.space = min(1, max(0, space.isFinite ? space : 0))
        return head
    }

    /// Semitones as a name a musician reads: "Octave up", "Fifth down", "+3".
    public var intervalName: String {
        switch semitones {
        case 0: "Unison"
        case 12: "Octave up"
        case -12: "Octave down"
        case 24: "Two octaves up"
        case -24: "Two octaves down"
        case 7: "Fifth up"
        case -7: "Fifth down"
        case 5: "Fourth up"
        case -5: "Fourth down"
        case 19: "Octave and a fifth"
        case -19: "Octave and a fifth down"
        default: semitones > 0 ? "+\(semitones)" : "\(semitones)"
        }
    }
}

public struct TapeSettings: Codable, Equatable, Sendable {
    public var heads: [TapeHead]
    /// Seconds a head's speed takes to glide to a new value (0 = at once, up to 4).
    public var inertia = 0.6
    /// Sound on sound: how much of the old pass stays under the new one (0…0.98).
    public var feedback = 0.75
    /// How loud the microphone is heard while it plays (0…1); an acoustic instrument in the room needs none.
    public var monitor = 0.0
    /// Loop length in bars of the song (1…16), or 0 for a free loop that ends when recording stops.
    public var bars = 2
    /// 0…1: each head slowly wanders in pitch (a few cents) and pan by itself.
    public var drift = 0.0
    /// 0…1: the tape wobbles: slow wow and fast flutter.
    public var wow = 0.0
    /// 0…1: old tape: warmer, a little hiss, softer peaks.
    public var age = 0.0
    /// 0…1: how loud the space (a small reverb fed by every head's send) is.
    public var space = 0.35
    /// −12…12 semitones for the whole tape at once (glides with inertia).
    public var varispeed = 0.0
    /// Recording starts by itself at the first sound louder than this (0.005…0.5 of full scale).
    public var threshold = 0.04
    /// Arm instead of recording at once: the first note starts the tape (both hands stay on the instrument).
    public var autoStart = true

    public static let headCount = 4

    public init(heads: [TapeHead] = Array(repeating: TapeHead(), count: TapeSettings.headCount), inertia: Double = 0.6,
                feedback: Double = 0.75, monitor: Double = 0, bars: Int = 2, drift: Double = 0, wow: Double = 0,
                age: Double = 0, space: Double = 0.35, varispeed: Double = 0, threshold: Double = 0.04, autoStart: Bool = true) {
        self.heads = heads; self.inertia = inertia; self.feedback = feedback; self.monitor = monitor; self.bars = bars
        self.drift = drift; self.wow = wow; self.age = age; self.space = space; self.varispeed = varispeed
        self.threshold = threshold; self.autoStart = autoStart
    }

    private enum CodingKeys: String, CodingKey {
        case heads, inertia, feedback, monitor, bars, drift, wow, age, space, varispeed, threshold, autoStart
    }
    /// Older saved presets miss newer knobs: they keep their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TapeSettings(heads: [])
        heads = try c.decodeIfPresent([TapeHead].self, forKey: .heads) ?? []
        inertia = try c.decodeIfPresent(Double.self, forKey: .inertia) ?? d.inertia
        feedback = try c.decodeIfPresent(Double.self, forKey: .feedback) ?? d.feedback
        monitor = try c.decodeIfPresent(Double.self, forKey: .monitor) ?? d.monitor
        bars = try c.decodeIfPresent(Int.self, forKey: .bars) ?? d.bars
        drift = try c.decodeIfPresent(Double.self, forKey: .drift) ?? d.drift
        wow = try c.decodeIfPresent(Double.self, forKey: .wow) ?? d.wow
        age = try c.decodeIfPresent(Double.self, forKey: .age) ?? d.age
        space = try c.decodeIfPresent(Double.self, forKey: .space) ?? d.space
        varispeed = try c.decodeIfPresent(Double.self, forKey: .varispeed) ?? d.varispeed
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? d.autoStart
        self = clamped()
    }

    public func clamped() -> TapeSettings {
        var settings = self
        var heads = Array(self.heads.prefix(Self.headCount)).map { $0.clamped() }
        while heads.count < Self.headCount { heads.append(TapeHead(on: false)) }
        settings.heads = heads
        func unit(_ value: Double) -> Double { min(1, max(0, value.isFinite ? value : 0)) }
        settings.inertia = min(4, max(0, inertia.isFinite ? inertia : 0))
        settings.feedback = min(0.98, max(0, feedback.isFinite ? feedback : 0))
        settings.monitor = unit(monitor)
        settings.bars = min(16, max(0, bars))
        settings.drift = unit(drift)
        settings.wow = unit(wow)
        settings.age = unit(age)
        settings.space = unit(space)
        settings.varispeed = min(12, max(-12, varispeed.isFinite ? varispeed : 0))
        settings.threshold = min(0.5, max(0.005, threshold.isFinite ? threshold : 0.04))
        return settings
    }

    /// Frames of a loop of `bars` 4/4 bars at `bpm` (nil for a free loop).
    public func loopFrames(bpm: Double, rate: Double) -> Int? {
        guard bars > 0, bpm.isFinite, bpm > 0 else { return nil }
        return Int((Double(bars) * 4 * 60 / bpm * rate).rounded())
    }

    /// The way from scene A (t = 0) to scene B (t = 1): knobs glide, pitch moves through the steps between, switches
    /// (reverse, auto start) flip at the middle; a head that is off on one side fades instead of jumping.
    public static func blend(_ a: TapeSettings, _ b: TapeSettings, _ t: Double) -> TapeSettings {
        let a = a.clamped(), b = b.clamped(), t = min(1, max(0, t.isFinite ? t : 0))
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
        var result = t < 0.5 ? a : b
        result.heads = zip(a.heads, b.heads).map { x, y in
            var head = t < 0.5 ? x : y
            head.on = x.on || y.on
            head.level = mix(x.on ? x.level : 0, y.on ? y.level : 0)
            head.start = mix(x.start, y.start); head.length = mix(x.length, y.length)
            let pitch = mix(Double(x.semitones) + x.cents / 100, Double(y.semitones) + y.cents / 100)
            head.semitones = Int(pitch.rounded()); head.cents = (pitch - pitch.rounded()) * 100
            head.pan = mix(x.pan, y.pan); head.filter = mix(x.filter, y.filter); head.space = mix(x.space, y.space)
            return head.clamped()
        }
        result.inertia = mix(a.inertia, b.inertia); result.feedback = mix(a.feedback, b.feedback)
        result.monitor = mix(a.monitor, b.monitor); result.drift = mix(a.drift, b.drift); result.wow = mix(a.wow, b.wow)
        result.age = mix(a.age, b.age); result.space = mix(a.space, b.space); result.varispeed = mix(a.varispeed, b.varispeed)
        result.threshold = mix(a.threshold, b.threshold)
        result.bars = a.bars
        return result.clamped()
    }

    /// "Surprise me": musical intervals, windows in uneven ratios, a wide stereo picture. The same seed gives the same
    /// tape. The loop length (bars) and the recording knobs stay as they are.
    public func surprise(seed: UInt64) -> TapeSettings {
        var random = TapeRandom(seed: seed)
        let intervals = [0, 0, 0, 12, -12, 7, -5, 19, 5, 24, -24]
        let lengths = [1, 0.75, 0.618, 0.5, 0.382, 0.333, 0.25, 0.8, 0.66]
        var result = self
        let pans = [-0.85, -0.35, 0.35, 0.85].shuffled(using: &random)
        result.heads = (0..<Self.headCount).map { index in
            if index == 0 { return TapeHead(start: 0, length: 1, pan: pans[0] * 0.4, level: 0.75, space: 0.25) }
            let semitones = intervals.randomElement(using: &random)!
            let length = lengths.randomElement(using: &random)!
            let higher = semitones > 0
            return TapeHead(on: random.next(below: 6) != 0,
                            start: Double(random.next(below: 9)) / 10 * (1 - length),
                            length: length,
                            semitones: semitones,
                            cents: random.next(below: 3) == 0 ? Double(random.next(below: 13)) - 6 : 0,
                            reverse: random.next(below: 3) == 0,
                            pan: pans[index],
                            level: higher ? 0.35 : semitones < 0 ? 0.5 : 0.6,
                            filter: higher ? 0.25 : semitones < 0 ? -0.4 : Double(random.next(below: 5)) / 10 - 0.2,
                            space: 0.2 + Double(random.next(below: 6)) / 10)
        }
        result.inertia = 0.4 + Double(random.next(below: 20)) / 10
        result.drift = Double(random.next(below: 7)) / 10
        result.wow = Double(random.next(below: 4)) / 10
        result.space = 0.25 + Double(random.next(below: 5)) / 10
        result.feedback = 0.7 + Double(random.next(below: 25)) / 100
        return result.clamped()
    }
}

/// A small, stable generator (SplitMix64), so a seed always gives the same tape on every device.
public struct TapeRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    public mutating func next(below bound: Int) -> Int { Int(next() % UInt64(max(1, bound))) }
    /// 0..<1.
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

/// Ready-made starting points; every one can be changed knob by knob.
public enum TapePreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case unison, phasing, eno, octaves, reverseCloud, generative, shimmer, brokenTape
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .unison: "One head"
        case .phasing: "Phasing"
        case .eno: "Eno loops"
        case .octaves: "Octaves"
        case .reverseCloud: "Reverse cloud"
        case .generative: "Generative"
        case .shimmer: "Shimmer"
        case .brokenTape: "Old cassette"
        }
    }
    public var symbol: String {
        switch self {
        case .unison: "circle"
        case .phasing: "circle.circle"
        case .eno: "circle.hexagongrid"
        case .octaves: "arrow.up.and.down"
        case .reverseCloud: "cloud"
        case .generative: "leaf"
        case .shimmer: "sparkles"
        case .brokenTape: "recordingtape"
        }
    }
    public var detail: String {
        switch self {
        case .unison: "The loop as you played it."
        case .phasing: "Two heads a few cents apart drift out of step and back, like Steve Reich's tape pieces."
        case .eno: "Windows of different lengths that never line up the same way twice."
        case .octaves: "The phrase with an octave below and an octave and a fifth above."
        case .reverseCloud: "Short windows played backwards, slowly, wide in stereo."
        case .generative: "Four heads that wander in pitch and pan by themselves."
        case .shimmer: "Octaves and fifths above, deep in the space: a halo over the phrase."
        case .brokenTape: "A worn cassette: wobble, hiss, warmth, an octave below underneath."
        }
    }
    public var settings: TapeSettings {
        switch self {
        case .unison:
            return TapeSettings(heads: [TapeHead(level: 0.9, space: 0.2), TapeHead(on: false), TapeHead(on: false), TapeHead(on: false)], space: 0.25)
        case .phasing:
            return TapeSettings(heads: [TapeHead(pan: -0.7, level: 0.8, space: 0.2), TapeHead(cents: 4, pan: 0.7, level: 0.8, space: 0.2),
                                        TapeHead(on: false), TapeHead(on: false)], inertia: 1.5, space: 0.25)
        case .eno:
            return TapeSettings(heads: [TapeHead(start: 0, length: 1, pan: -0.4, level: 0.7),
                                        TapeHead(start: 0.1, length: 0.77, pan: 0.5, level: 0.6, filter: -0.3),
                                        TapeHead(start: 0.3, length: 0.61, semitones: 12, pan: -0.8, level: 0.35, filter: 0.2, space: 0.6),
                                        TapeHead(start: 0.5, length: 0.43, semitones: -12, pan: 0.8, level: 0.45, filter: -0.5)],
                                feedback: 0.85, bars: 4, space: 0.45)
        case .octaves:
            return TapeSettings(heads: [TapeHead(level: 0.8), TapeHead(semitones: -12, pan: -0.5, level: 0.55, filter: -0.2),
                                        TapeHead(semitones: 19, pan: 0.5, level: 0.3, filter: 0.3, space: 0.6), TapeHead(on: false)])
        case .reverseCloud:
            return TapeSettings(heads: [TapeHead(level: 0.6), TapeHead(start: 0.2, length: 0.25, semitones: -5, reverse: true, pan: -0.9, level: 0.5, filter: -0.4, space: 0.7),
                                        TapeHead(start: 0.55, length: 0.3, reverse: true, pan: 0.9, level: 0.5, filter: -0.2, space: 0.7),
                                        TapeHead(start: 0.1, length: 0.5, semitones: -12, reverse: true, level: 0.4, filter: -0.6, space: 0.5)],
                                inertia: 2, feedback: 0.9, space: 0.6)
        case .generative:
            return TapeSettings(heads: [TapeHead(pan: -0.3, level: 0.6), TapeHead(start: 0.25, length: 0.5, semitones: 7, pan: 0.6, level: 0.45),
                                        TapeHead(start: 0.6, length: 0.33, semitones: 12, reverse: true, pan: -0.7, level: 0.35, filter: 0.3, space: 0.6),
                                        TapeHead(start: 0.1, length: 0.8, semitones: -12, pan: 0.2, level: 0.45, filter: -0.5)],
                                inertia: 2.5, feedback: 0.9, bars: 4, drift: 0.6, wow: 0.1, space: 0.45)
        case .shimmer:
            return TapeSettings(heads: [TapeHead(level: 0.7, space: 0.4), TapeHead(semitones: 12, pan: -0.6, level: 0.4, filter: 0.2, space: 0.9),
                                        TapeHead(start: 0.25, length: 0.5, semitones: 19, pan: 0.6, level: 0.3, filter: 0.35, space: 1),
                                        TapeHead(start: 0.5, length: 0.5, semitones: 24, reverse: true, level: 0.2, filter: 0.5, space: 1)],
                                inertia: 1.2, feedback: 0.88, drift: 0.25, space: 0.8)
        case .brokenTape:
            return TapeSettings(heads: [TapeHead(level: 0.75, filter: -0.25), TapeHead(semitones: -12, pan: -0.5, level: 0.5, filter: -0.5),
                                        TapeHead(start: 0.3, length: 0.4, cents: -15, reverse: true, pan: 0.6, level: 0.4, filter: -0.3),
                                        TapeHead(on: false)],
                                inertia: 3, feedback: 0.8, drift: 0.3, wow: 0.7, age: 0.75, space: 0.3)
        }
    }
}

/// A synthetic handpan phrase (D Kurd), so the tape can be tried without an instrument or in a quiet room.
public enum TapeDemo {
    /// D3 A3 Bb3 C4 D4 E4 F4 G4 A4 as MIDI notes.
    public static let scale = [50, 57, 58, 60, 62, 64, 65, 67, 69]
    public static func phrase(rate: Double = 48_000, bpm: Double = 90, bars: Int = 2) -> [Float] {
        let beat = 60 / max(30, bpm)
        let frames = Int(Double(max(1, bars)) * 4 * beat * rate)
        var out = [Float](repeating: 0, count: frames)
        // (beat, scale step, velocity): a ding, then a little climbing figure.
        let notes: [(Double, Int, Float)] = [(0, 0, 1), (1, 4, 0.7), (1.5, 5, 0.55), (2, 6, 0.65), (3, 4, 0.6), (3.5, 3, 0.5),
                                             (4, 1, 0.9), (5, 5, 0.6), (5.5, 7, 0.5), (6, 8, 0.55), (6.75, 6, 0.45), (7, 5, 0.5)]
        for (at, step, velocity) in notes {
            let start = Int(at * beat * rate)
            guard start < frames else { continue }
            let frequency = 440 * pow(2, (Double(scale[step]) - 69) / 12)
            let length = min(frames - start, Int(rate * 2.5))
            for i in 0..<length {
                let t = Double(i) / rate
                // A handpan note: fundamental, the octave and the compound fifth, each with its own decay.
                let attack = min(1, t / 0.004)
                let body = sin(2 * .pi * frequency * t) * exp(-t * 1.6)
                    + 0.45 * sin(2 * .pi * frequency * 2 * t) * exp(-t * 2.6)
                    + 0.25 * sin(2 * .pi * frequency * 3 * t) * exp(-t * 4)
                out[start + i] += Float(attack * body) * velocity * 0.32
            }
        }
        return out
    }
}

/// The running tape. One instance per screen; `process` runs on the audio thread, everything else on the main
/// thread. The tape and its spare buffers are allocated once; commands go through a lock-free queue.
public final class TapeLooper: @unchecked Sendable {
    public enum Mode: Int, Sendable { case empty, armed, recording, playing, overdubbing, stopped }
    enum Command: Int { case record = 1, arm, play, stop, clear, overdub, undo, load, restart }

    public let rate: Double
    public let capacity: Int
    public static let headCount = TapeSettings.headCount
    private var tape: UnsafeMutablePointer<Float>
    private var spare: UnsafeMutablePointer<Float>
    private let undo: UnsafeMutablePointer<Float>
    private let knobs: UnsafeMutablePointer<Knobs>
    private let heads: UnsafeMutablePointer<HeadState>
    private let global: UnsafeMutablePointer<Globals>
    private let preroll: UnsafeMutablePointer<Float>
    private let prerollFrames: Int
    private var prerollIndex = 0
    // Commands: a single-producer, single-consumer ring.
    private let commands: UnsafeMutablePointer<Int>
    private let commandWrite = Atomic<Int>(0)
    private let commandRead = Atomic<Int>(0)
    private static let commandSlots = 32
    private let loadFrames = Atomic<Int>(0)
    private let fixedFrames = Atomic<Int>(0)

    // Readouts for the screen (written by the audio thread).
    private let modeValue = Atomic<Int>(Mode.empty.rawValue)
    private let loopValue = Atomic<Int>(0)
    private let writeValue = Atomic<Int>(0)
    private let canUndoValue = Atomic<Bool>(false)
    private let inputPeakBits = Atomic<UInt32>(0)
    private let outputPeakBits = Atomic<UInt32>(0)
    private let positions: UnsafeMutablePointer<Double>

    // Capture of what comes out (the performance), allocated on demand.
    private var captureLeft: UnsafeMutablePointer<Float>?
    private var captureRight: UnsafeMutablePointer<Float>?
    private var captureCapacity = 0
    private let capturing = Atomic<Bool>(false)
    private let capturedFrames = Atomic<Int>(0)

    // Audio-thread state.
    private var mode: Mode = .empty
    private var loopFrames = 0
    private var writeFrame = 0
    private var undoStart = 0, undoCount = 0, undoValid = false
    private var counter = 0
    private var random = TapeRandom(seed: 0x7A9E)
    private var globalSpeed = 1.0
    private var wowPhase = 0.0, flutterPhase = 0.0
    private var ageLeft: Float = 0, ageRight: Float = 0
    private let reverb: TapeSpace

    struct Knobs {
        var on = false
        var start = 0.0, length = 1.0, speed = 1.0, reverse = false
        var pan = 0.0, level = 0.0, filter = 0.0, space = 0.0
    }
    struct HeadState {
        var speed = 1.0, offset = 0.0, gain = 0.0
        var low: Float = 0, highPrev: Float = 0, highOut: Float = 0
        var driftCents = 0.0, driftPan = 0.0, driftVelocity = 0.0
    }
    struct Globals {
        var inertia = 0.6, feedback = 0.75, monitor = 0.0, drift = 0.0, wow = 0.0, age = 0.0, space = 0.35
        var varispeed = 0.0, threshold = 0.04, brake = false, input = 1.0
    }

    public init(rate: Double = 48_000, maximumSeconds: Double = 45) {
        self.rate = rate
        capacity = max(Int(rate * 0.2), Int(rate * maximumSeconds))
        func buffer(_ count: Int) -> UnsafeMutablePointer<Float> {
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count); pointer.initialize(repeating: 0, count: count); return pointer
        }
        tape = buffer(capacity); spare = buffer(capacity); undo = buffer(capacity)
        knobs = .allocate(capacity: Self.headCount); knobs.initialize(repeating: Knobs(), count: Self.headCount)
        heads = .allocate(capacity: Self.headCount); heads.initialize(repeating: HeadState(), count: Self.headCount)
        positions = .allocate(capacity: Self.headCount); positions.initialize(repeating: 0, count: Self.headCount)
        global = .allocate(capacity: 1); global.initialize(to: Globals())
        prerollFrames = max(16, Int(rate * 0.012))
        preroll = buffer(prerollFrames)
        commands = .allocate(capacity: Self.commandSlots); commands.initialize(repeating: 0, count: Self.commandSlots)
        reverb = TapeSpace(rate: rate)
        apply(TapePreset.unison.settings)
    }

    deinit {
        tape.deallocate(); spare.deallocate(); undo.deallocate(); knobs.deallocate(); heads.deallocate()
        positions.deallocate(); global.deallocate(); preroll.deallocate(); commands.deallocate()
        captureLeft?.deallocate(); captureRight?.deallocate()
    }

    // MARK: Main thread

    /// New knobs; heads keep their place and glide to a new speed (inertia).
    public func apply(_ raw: TapeSettings) {
        let settings = raw.clamped()
        let brake = global.pointee.brake, input = global.pointee.input
        global.pointee = Globals(inertia: settings.inertia, feedback: settings.feedback, monitor: settings.monitor, drift: settings.drift,
                                 wow: settings.wow, age: settings.age, space: settings.space, varispeed: settings.varispeed,
                                 threshold: settings.threshold, brake: brake, input: input)
        for index in 0..<Self.headCount {
            let head = settings.heads[index]
            knobs[index] = Knobs(on: head.on, start: head.start, length: head.length, speed: head.speed, reverse: head.reverse,
                                 pan: head.pan, level: head.on ? head.level : 0, filter: head.filter, space: head.space)
        }
    }

    /// Tape stop: the whole tape brakes to a halt (and starts again) with the inertia of a heavy reel.
    public func setBrake(_ on: Bool) { global.pointee.brake = on }
    public var braking: Bool { global.pointee.brake }
    /// Input gain (0…4).
    public func setInputGain(_ gain: Double) { global.pointee.input = min(4, max(0, gain.isFinite ? gain : 1)) }

    /// A loop of fixed length (bars of the song) or nil for a free one.
    public func setLength(frames: Int?) { fixedFrames.store(frames.map { min(capacity, max(Int(rate * 0.1), $0)) } ?? 0, ordering: .relaxed) }

    /// Record now: the first pass from silence, or sound on sound over a loop that exists.
    public func record() { send(.record) }
    /// Wait for the first sound, then record the first pass.
    public func arm() { send(.arm) }
    /// Stop recording (the first pass becomes the loop) and keep playing; from a stop, play from the top.
    public func play() { send(.play) }
    public func stop() { send(.stop) }
    public func clear() { send(.clear) }
    /// Sound on sound over the loop.
    public func overdub() { send(.overdub) }
    /// Takes back the last layer of sound on sound.
    public func undoLayer() { send(.undo) }
    /// Every head back to the start of its window.
    public func restart() { send(.restart) }

    /// A phrase from elsewhere (a file, the demo) becomes the tape; it plays at once. Call it at most once per audio
    /// buffer (the screen loads on a tap).
    public func load(_ samples: [Float]) {
        let count = min(capacity, samples.count)
        guard count > Int(rate * 0.05) else { return }
        // The spare buffer becomes the audio thread's only with the swap the command below asks for.
        samples.withUnsafeBufferPointer { source in spare.update(from: source.baseAddress!, count: count) }
        loadFrames.store(count, ordering: .releasing)
        send(.load)
    }

    private func send(_ command: Command) {
        let write = commandWrite.load(ordering: .relaxed), read = commandRead.load(ordering: .acquiring)
        guard write - read < Self.commandSlots else { return }
        commands[write % Self.commandSlots] = command.rawValue
        commandWrite.store(write + 1, ordering: .releasing)
    }

    public var currentMode: Mode { Mode(rawValue: modeValue.load(ordering: .relaxed)) ?? .empty }
    public var currentLoopFrames: Int { loopValue.load(ordering: .relaxed) }
    public var loopSeconds: Double { Double(currentLoopFrames) / rate }
    public var canUndo: Bool { canUndoValue.load(ordering: .relaxed) }
    /// Where the record head is: a fraction of the loop (or of the planned length while the first pass records).
    public var recordFraction: Double {
        let write = Double(writeValue.load(ordering: .relaxed))
        if currentMode == .recording {
            let fixed = fixedFrames.load(ordering: .relaxed)
            return write / Double(fixed > 0 ? fixed : capacity)
        }
        let loop = currentLoopFrames
        return loop > 0 ? write / Double(loop) : 0
    }
    /// Seconds recorded so far in the first pass.
    public var recordedSeconds: Double { Double(writeValue.load(ordering: .relaxed)) / rate }
    /// Where each head is, as a fraction of the loop (for the ring on screen).
    public func headPositions() -> [Double] { (0..<Self.headCount).map { positions[$0] } }
    /// Peak levels since the last read (0…1), for the meters.
    public func takePeaks() -> (input: Float, output: Float) {
        (Float(bitPattern: inputPeakBits.exchange(0, ordering: .relaxed)), Float(bitPattern: outputPeakBits.exchange(0, ordering: .relaxed)))
    }

    /// The tape drawn as `bins` peaks (the first pass so far while it records).
    public func waveform(bins: Int) -> [Float] {
        let recording = currentMode == .recording
        let fixed = fixedFrames.load(ordering: .relaxed)
        let span = recording ? (fixed > 0 ? fixed : capacity) : currentLoopFrames
        let filled = recording ? min(span, writeValue.load(ordering: .relaxed)) : span
        guard bins > 0, span > 0 else { return Array(repeating: 0, count: max(0, bins)) }
        let stride = max(1, span / (bins * 48))
        return (0..<bins).map { bin in
            let from = span * bin / bins, to = min(filled, span * (bin + 1) / bins)
            guard from < to else { return 0 }
            var peak: Float = 0
            var i = from
            while i < to { peak = max(peak, abs(tape[i])); i += stride }
            return min(1, peak)
        }
    }

    /// The loop as recorded (for printing it or keeping it as a new tape).
    public func loopSamples() -> [Float] {
        let count = currentLoopFrames
        return count > 0 ? Array(UnsafeBufferPointer(start: tape, count: count)) : []
    }

    /// Starts writing what comes out (up to `seconds`); `endCapture` hands it over.
    public func beginCapture(seconds: Double) {
        guard !capturing.load(ordering: .acquiring) else { return }
        captureLeft?.deallocate(); captureRight?.deallocate()
        captureCapacity = max(1, Int(rate * min(600, max(0.05, seconds))))
        captureLeft = .allocate(capacity: captureCapacity); captureRight = .allocate(capacity: captureCapacity)
        capturedFrames.store(0, ordering: .relaxed)
        capturing.store(true, ordering: .releasing)
    }
    public var capturedSeconds: Double { Double(capturedFrames.load(ordering: .relaxed)) / rate }
    public var isCapturing: Bool { capturing.load(ordering: .relaxed) }
    public var captureFull: Bool { captureCapacity > 0 && capturedFrames.load(ordering: .relaxed) >= captureCapacity }
    /// Stops writing. Read with `captured()` once the audio thread has finished its buffer (the runtime waits a beat).
    public func stopCapture() { capturing.store(false, ordering: .releasing) }
    public func captured() -> (left: [Float], right: [Float]) {
        guard !capturing.load(ordering: .acquiring), let left = captureLeft, let right = captureRight else { return ([], []) }
        let count = capturedFrames.load(ordering: .acquiring)
        return (Array(UnsafeBufferPointer(start: left, count: count)), Array(UnsafeBufferPointer(start: right, count: count)))
    }
    /// Frees the capture buffers once nothing writes them.
    public func releaseCapture() {
        guard !capturing.load(ordering: .acquiring) else { return }
        captureLeft?.deallocate(); captureRight?.deallocate(); captureLeft = nil; captureRight = nil; captureCapacity = 0
        capturedFrames.store(0, ordering: .relaxed)
    }

    /// The tape with these knobs, rendered offline for `frames` (a printed loop). Runs on any thread.
    public static func render(_ samples: [Float], settings: TapeSettings, rate: Double, frames: Int) -> (left: [Float], right: [Float]) {
        let looper = TapeLooper(rate: rate, maximumSeconds: max(0.3, Double(samples.count) / rate + 0.1))
        looper.apply(settings)
        looper.load(samples)
        let total = max(0, frames)
        var left = [Float](repeating: 0, count: total), right = [Float](repeating: 0, count: total)
        let block = 512
        var at = 0
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                while at < total {
                    let count = min(block, total - at)
                    looper.process(input: nil, left: l.baseAddress! + at, right: r.baseAddress! + at, frames: count)
                    at += count
                }
            }
        }
        return (left, right)
    }

    // MARK: Audio thread

    private func drainCommands() {
        var read = commandRead.load(ordering: .relaxed)
        let write = commandWrite.load(ordering: .acquiring)
        guard read < write else { return }
        while read < write {
            if let command = Command(rawValue: commands[read % Self.commandSlots]) { perform(command) }
            read += 1
        }
        commandRead.store(read, ordering: .releasing)
    }

    private func perform(_ command: Command) {
        switch command {
        case .record, .overdub:
            if loopFrames == 0 { startFirstPass(prerolled: false) } else { beginOverdub() }
        case .arm:
            if loopFrames == 0 { mode = .armed; prerollIndex = 0; preroll.update(repeating: 0, count: prerollFrames) }
            else { beginOverdub() }
        case .play:
            switch mode {
            case .recording: closeFirstPass()
            case .armed: mode = loopFrames > 0 ? .playing : .empty
            case .overdubbing: mode = .playing
            case .stopped: resetHeads(); writeFrame = 0; mode = .playing
            case .empty, .playing: if loopFrames > 0 { mode = .playing }
            }
        case .stop:
            if mode == .recording { closeFirstPass() }
            mode = loopFrames > 0 ? .stopped : .empty
        case .clear:
            mode = .empty; loopFrames = 0; writeFrame = 0; undoValid = false; undoCount = 0
            tape.update(repeating: 0, count: capacity)
            resetHeads(); reverb.clear()
        case .undo:
            guard undoValid, loopFrames > 0 else { break }
            for i in 0..<undoCount { let at = (undoStart + i) % loopFrames; tape[at] = undo[at] }
            undoValid = false; undoCount = 0
            if mode == .overdubbing { mode = .playing }
        case .load:
            let count = loadFrames.load(ordering: .acquiring)
            guard count > 0 else { break }
            swap(&tape, &spare)
            loopFrames = count; writeFrame = 0; undoValid = false; undoCount = 0
            resetHeads()
            mode = .playing
        case .restart:
            resetHeads(); writeFrame = 0
        }
        publish()
    }

    private func startFirstPass(prerolled: Bool) {
        tape.update(repeating: 0, count: capacity)
        writeFrame = 0
        if prerolled {
            // The few milliseconds before the trigger, so the attack is not cut.
            for i in 0..<prerollFrames { tape[i] = preroll[(prerollIndex + i) % prerollFrames] }
            writeFrame = prerollFrames
        }
        undoValid = false; undoCount = 0
        mode = .recording
    }

    private func beginOverdub() {
        guard loopFrames > 0 else { return }
        if mode != .overdubbing { undoStart = writeFrame; undoCount = 0; undoValid = true }
        if mode == .stopped { resetHeads(); writeFrame = 0; undoStart = 0 }
        mode = .overdubbing
    }

    private func closeFirstPass() {
        let fixed = fixedFrames.load(ordering: .relaxed)
        loopFrames = fixed > 0 ? fixed : max(Int(rate * 0.1), min(writeFrame, capacity))
        writeFrame = 0
        resetHeads()
        mode = .playing
    }

    private func resetHeads() {
        let loop = Double(max(1, loopFrames))
        for index in 0..<Self.headCount {
            let k = knobs[index]
            heads[index].speed = k.speed
            heads[index].offset = k.reverse ? max(0, min(loop, k.length * loop) - 1) : 0
            heads[index].gain = 0
            heads[index].low = 0; heads[index].highPrev = 0; heads[index].highOut = 0
            positions[index] = k.start
        }
        globalSpeed = global.pointee.brake ? 0 : pow(2, global.pointee.varispeed / 12)
    }

    private func publish() {
        modeValue.store(mode.rawValue, ordering: .relaxed)
        loopValue.store(loopFrames, ordering: .relaxed)
        writeValue.store(writeFrame, ordering: .relaxed)
        canUndoValue.store(undoValid && undoCount > 0, ordering: .relaxed)
    }

    /// Mono input in (nil = silence), stereo out. Writes the buffers (does not add to them).
    public func process(input: UnsafePointer<Float>?, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        drainCommands()
        let g = global.pointee
        let monitor = Float(g.monitor), feedback = Float(g.feedback), gain = Float(g.input)
        let threshold = Float(g.threshold)
        let glide = g.inertia <= 0 ? 1.0 : min(1, 4 / (g.inertia * rate))
        let brakeGlide = min(1, 3 / (max(0.35, g.inertia) * rate))
        let levelGlide = 1 - exp(-1 / (0.012 * rate))
        let edge = max(1.0, rate * 0.004)
        let tapeTarget = g.brake ? 0 : pow(2, g.varispeed / 12)
        let wowRate = 2 * Double.pi * 0.55 / rate, flutterRate = 2 * Double.pi * 6.3 / rate
        let ageCoefficient = Float(1 - g.age * 0.78), drive = Float(1 + g.age * 2.2), hiss = Float(g.age * 0.0025)
        let spaceLevel = Float(g.space)
        let fixed = fixedFrames.load(ordering: .relaxed)
        let capture = capturing.load(ordering: .acquiring)
        var captured = capture ? capturedFrames.load(ordering: .relaxed) : 0
        var inputPeak: Float = 0, outputPeak: Float = 0
        for frame in 0..<frames {
            let sample = (input?[frame] ?? 0) * gain
            inputPeak = max(inputPeak, abs(sample))
            var outL = sample * monitor, outR = sample * monitor
            switch mode {
            case .armed:
                if abs(sample) >= threshold {
                    startFirstPass(prerolled: true)
                    tape[writeFrame] = sample; writeFrame += 1
                } else {
                    preroll[prerollIndex] = sample; prerollIndex = (prerollIndex + 1) % prerollFrames
                }
            case .recording:
                if writeFrame < capacity { tape[writeFrame] = sample; writeFrame += 1 }
                if (fixed > 0 && writeFrame >= fixed) || writeFrame >= capacity { closeFirstPass() }
            case .overdubbing:
                if undoValid && undoCount < loopFrames { undo[writeFrame] = tape[writeFrame]; undoCount += 1 }
                tape[writeFrame] = tape[writeFrame] * feedback + sample
                writeFrame = (writeFrame + 1) % loopFrames
            case .playing:
                writeFrame = (writeFrame + 1) % max(1, loopFrames)
            case .empty, .stopped:
                break
            }
            var send: Float = 0
            if mode == .playing || mode == .overdubbing, loopFrames > 0 {
                globalSpeed += (tapeTarget - globalSpeed) * (g.brake || globalSpeed < tapeTarget * 0.9 ? brakeGlide : glide)
                var wobble = 1.0
                if g.wow > 0 {
                    wowPhase += wowRate; flutterPhase += flutterRate
                    if wowPhase > 2 * .pi { wowPhase -= 2 * .pi }
                    if flutterPhase > 2 * .pi { flutterPhase -= 2 * .pi }
                    wobble = 1 + g.wow * (0.006 * sin(wowPhase) + 0.0018 * sin(flutterPhase))
                }
                // A tape that slows also fades, as a stopping reel does.
                let motion = Float(min(1, abs(globalSpeed) * 3))
                let loop = Double(loopFrames)
                let tick = counter & 255 == 0
                for index in 0..<Self.headCount {
                    let k = knobs[index]
                    var head = heads[index]
                    head.gain += (k.level - head.gain) * levelGlide
                    if head.gain < 0.00002 && k.level == 0 { heads[index] = head; continue }
                    if g.drift > 0, tick {
                        // A slow random walk, every 256 frames: a few cents of pitch, some pan.
                        head.driftVelocity = head.driftVelocity * 0.97 + (random.unit() - 0.5) * 0.05 * g.drift
                        head.driftCents = max(-14 * g.drift, min(14 * g.drift, head.driftCents + head.driftVelocity))
                        head.driftPan = max(-0.5, min(0.5, head.driftPan + (random.unit() - 0.5) * 0.03 * g.drift))
                    }
                    let target = k.speed * (g.drift > 0 ? pow(2, head.driftCents / 1200) : 1)
                    head.speed += (target - head.speed) * glide
                    let start = k.start * loop
                    let length = max(64, min(loop, k.length * loop))
                    var offset = head.offset.truncatingRemainder(dividingBy: length)
                    if offset < 0 { offset += length }
                    let at = (start + offset).truncatingRemainder(dividingBy: loop)
                    let index0 = min(loopFrames - 1, Int(at)), fraction = Float(at - Double(index0))
                    let index1 = index0 + 1 < loopFrames ? index0 + 1 : 0
                    var value = tape[index0] + (tape[index1] - tape[index0]) * fraction
                    // A short fade where the window jumps, so the seam does not click.
                    let fromEdge = min(offset, length - offset)
                    if fromEdge < edge { value *= Float(fromEdge / edge) }
                    if k.filter < -0.01 {
                        let coefficient = Float(pow(1 + k.filter, 3) * 0.97 + 0.03)
                        head.low += (value - head.low) * coefficient
                        value = head.low
                    } else if k.filter > 0.01 {
                        let coefficient = Float(1 - pow(k.filter, 2) * 0.96)
                        head.highOut = coefficient * (head.highOut + value - head.highPrev)
                        head.highPrev = value
                        value = head.highOut
                    } else {
                        head.low = value; head.highPrev = value; head.highOut = 0
                    }
                    value *= Float(head.gain) * motion
                    let pan = max(-1, min(1, k.pan + head.driftPan))
                    let angle = (pan + 1) * .pi / 4
                    outL += value * Float(cos(angle))
                    outR += value * Float(sin(angle))
                    send += value * Float(k.space)
                    offset += head.speed * globalSpeed * wobble * (k.reverse ? -1 : 1)
                    offset = offset.truncatingRemainder(dividingBy: length)
                    if offset < 0 { offset += length }
                    head.offset = offset
                    heads[index] = head
                    if tick { positions[index] = (start + offset).truncatingRemainder(dividingBy: loop) / loop }
                }
            }
            counter &+= 1
            if spaceLevel > 0 {
                let wet = reverb.process(send)
                outL += wet.left * spaceLevel; outR += wet.right * spaceLevel
            }
            if g.age > 0 {
                ageLeft += (outL - ageLeft) * ageCoefficient; ageRight += (outR - ageRight) * ageCoefficient
                let hissL = Float(random.unit() * 2 - 1) * hiss, hissR = Float(random.unit() * 2 - 1) * hiss
                outL = tanhf(ageLeft * drive) / drive + hissL
                outR = tanhf(ageRight * drive) / drive + hissR
            }
            // A soft ceiling above −6 dB: four loud heads never clip harshly.
            let l = abs(outL) < 0.5 ? outL : (outL > 0 ? 0.5 + 0.5 * tanhf((outL - 0.5) * 2) : -0.5 - 0.5 * tanhf((-outL - 0.5) * 2))
            let r = abs(outR) < 0.5 ? outR : (outR > 0 ? 0.5 + 0.5 * tanhf((outR - 0.5) * 2) : -0.5 - 0.5 * tanhf((-outR - 0.5) * 2))
            left[frame] = l; right[frame] = r
            outputPeak = max(outputPeak, max(abs(l), abs(r)))
            if capture, captured < captureCapacity, let cl = captureLeft, let cr = captureRight {
                cl[captured] = l; cr[captured] = r; captured += 1
            }
        }
        if capture { capturedFrames.store(captured, ordering: .releasing) }
        if inputPeak > Float(bitPattern: inputPeakBits.load(ordering: .relaxed)) { inputPeakBits.store(inputPeak.bitPattern, ordering: .relaxed) }
        if outputPeak > Float(bitPattern: outputPeakBits.load(ordering: .relaxed)) { outputPeakBits.store(outputPeak.bitPattern, ordering: .relaxed) }
        publish()
    }
}

/// The space: a small stereo reverb of four damped delay lines mixed by a Hadamard matrix (a feedback delay network).
/// Allocated once; `process` never allocates.
final class TapeSpace: @unchecked Sendable {
    private let a: UnsafeMutablePointer<Float>, b: UnsafeMutablePointer<Float>, c: UnsafeMutablePointer<Float>, d: UnsafeMutablePointer<Float>
    private let la: Int, lb: Int, lc: Int, ld: Int
    private var ia = 0, ib = 0, ic = 0, id = 0
    private var da: Float = 0, db: Float = 0, dc: Float = 0, dd: Float = 0
    private let decay: Float = 0.86
    private let damping: Float = 0.4

    init(rate: Double) {
        let scale = rate / 48_000
        func length(_ base: Double) -> Int { max(16, Int(base * scale)) }
        la = length(1687); lb = length(1931); lc = length(2203); ld = length(2557)
        func line(_ count: Int) -> UnsafeMutablePointer<Float> {
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count); pointer.initialize(repeating: 0, count: count); return pointer
        }
        a = line(la); b = line(lb); c = line(lc); d = line(ld)
    }
    deinit { a.deallocate(); b.deallocate(); c.deallocate(); d.deallocate() }

    func clear() {
        a.update(repeating: 0, count: la); b.update(repeating: 0, count: lb); c.update(repeating: 0, count: lc); d.update(repeating: 0, count: ld)
        da = 0; db = 0; dc = 0; dd = 0
    }

    @inline(__always) func process(_ input: Float) -> (left: Float, right: Float) {
        let ya = a[ia], yb = b[ib], yc = c[ic], yd = d[id]
        da += (ya - da) * damping; db += (yb - db) * damping; dc += (yc - dc) * damping; dd += (yd - dd) * damping
        let feed = input * 0.3, k = 0.5 * decay
        a[ia] = feed + (da + db + dc + dd) * k
        b[ib] = feed + (da - db + dc - dd) * k
        c[ic] = feed + (da + db - dc - dd) * k
        d[id] = feed + (da - db - dc + dd) * k
        ia = ia + 1 < la ? ia + 1 : 0; ib = ib + 1 < lb ? ib + 1 : 0
        ic = ic + 1 < lc ? ic + 1 : 0; id = id + 1 < ld ? id + 1 : 0
        return ((ya + yc) * 0.6, (yb + yd) * 0.6)
    }
}

/// 71 · What «Лента» leaves in the song: a stereo audio track with the printed tape, at the bar it was asked for.
public enum TapeTake {
    public static let trackName = "Tape"
    /// The longest print (a performance capture or a printed loop), in seconds.
    public static let maximumSeconds = 180.0
    /// Lengths a printed loop can have, in bars.
    public static let printBars = [2, 4, 8, 16, 32]

    /// Frames for `bars` 4/4 bars at `bpm`, capped at `maximumSeconds`.
    public static func frames(bars: Int, bpm: Double, rate: Double) -> Int {
        let seconds = Double(max(1, bars)) * 4 * 60 / (bpm.isFinite && bpm > 0 ? bpm : 120)
        return Int((min(maximumSeconds, seconds) * rate).rounded())
    }

    /// A new stereo track ("Tape", "Tape 2", …) with the clip at `tick`; nothing else in the song changes.
    @discardableResult
    public static func place(_ record: AudioAssetRecord, name: String = trackName, at tick: Int = 0, in project: inout Project) throws -> UUID {
        guard record.origin == .tape else { throw MusicError.invalidProject }
        let names = Set((project.audioTracks ?? []).map(\.name))
        var title = name, number = 2
        while names.contains(title) { title = "\(name) \(number)"; number += 1 }
        let trackID = try AudioTrackEditing.addTrack(named: title, kind: .instrument, input: .stereo, to: &project)
        try AudioTrackEditing.place(record, on: trackID, at: max(0, tick), latency: 0, in: &project)
        return trackID
    }
}
