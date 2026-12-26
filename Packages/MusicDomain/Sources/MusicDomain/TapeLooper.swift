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

/// 72: what a head does to its sound on the way out.
public enum TapeCharacter: String, Codable, CaseIterable, Sendable, Identifiable {
    /// As recorded.
    case clean
    /// Tape saturation: thicker, rounder peaks.
    case warm
    /// Fewer bits and a lower sample rate: a broken sampler.
    case crush
    /// A cloud of short grains from random places inside the window.
    case grains
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .clean: "Clean"
        case .warm: "Warm"
        case .crush: "Crushed"
        case .grains: "Grains"
        }
    }
    public var symbol: String {
        switch self {
        case .clean: "waveform"
        case .warm: "flame"
        case .crush: "square.grid.3x3"
        case .grains: "aqi.medium"
        }
    }
}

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
    /// 72: the head's character and how much of it (0…1).
    public var character = TapeCharacter.clean
    public var amount = 0.5
    /// 72: how much of the head is written back onto the tape at the record head (0…0.9): a tape echo that repeats
    /// and changes with every pass.
    public var feed = 0.0
    /// 72: the head starts this many sixteenth notes late (0…15), on the loop's beat grid.
    public var nudge = 0
    /// 72: every this many passes of the loop the head moves one more sixteenth later (0 = never, 1…16): phasing in
    /// steps, the way "Clapping Music" moves.
    public var walk = 0

    public init(on: Bool = true, start: Double = 0, length: Double = 1, semitones: Int = 0, cents: Double = 0,
                reverse: Bool = false, pan: Double = 0, level: Double = 0.8, filter: Double = 0, space: Double = 0.3,
                character: TapeCharacter = .clean, amount: Double = 0.5, feed: Double = 0, nudge: Int = 0, walk: Int = 0) {
        self.on = on; self.start = start; self.length = length; self.semitones = semitones; self.cents = cents
        self.reverse = reverse; self.pan = pan; self.level = level; self.filter = filter; self.space = space
        self.character = character; self.amount = amount; self.feed = feed; self.nudge = nudge; self.walk = walk
    }

    private enum CodingKeys: String, CodingKey {
        case on, start, length, semitones, cents, reverse, pan, level, filter, space, character, amount, feed, nudge, walk
    }
    /// Heads saved by build 71 miss the 72 knobs: they keep their defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TapeHead()
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? d.on
        start = try c.decodeIfPresent(Double.self, forKey: .start) ?? d.start
        length = try c.decodeIfPresent(Double.self, forKey: .length) ?? d.length
        semitones = try c.decodeIfPresent(Int.self, forKey: .semitones) ?? d.semitones
        cents = try c.decodeIfPresent(Double.self, forKey: .cents) ?? d.cents
        reverse = try c.decodeIfPresent(Bool.self, forKey: .reverse) ?? d.reverse
        pan = try c.decodeIfPresent(Double.self, forKey: .pan) ?? d.pan
        level = try c.decodeIfPresent(Double.self, forKey: .level) ?? d.level
        filter = try c.decodeIfPresent(Double.self, forKey: .filter) ?? d.filter
        space = try c.decodeIfPresent(Double.self, forKey: .space) ?? d.space
        character = (try? c.decodeIfPresent(TapeCharacter.self, forKey: .character)) ?? d.character
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? d.amount
        feed = try c.decodeIfPresent(Double.self, forKey: .feed) ?? d.feed
        nudge = try c.decodeIfPresent(Int.self, forKey: .nudge) ?? d.nudge
        walk = try c.decodeIfPresent(Int.self, forKey: .walk) ?? d.walk
        self = clamped()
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
        head.amount = min(1, max(0, amount.isFinite ? amount : 0.5))
        head.feed = min(0.9, max(0, feed.isFinite ? feed : 0))
        head.nudge = min(15, max(0, nudge))
        head.walk = min(16, max(0, walk))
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
    /// 72: loop length in beats (1…32); overrides `bars` when above 0, so two tapes can run 3 against 4 or 5 against 7.
    public var beats = 0
    /// 72: while the loop plays, every pass keeps this much less of the old sound (0 = forever, 1 = gone in a few
    /// passes): the loop slowly forgets, as Fripp and Eno's tape delays did.
    public var decay = 0.0
    /// 72: octaves rising inside the space (0…1): the space itself shimmers.
    public var shimmer = 0.0
    /// 72: sound on sound stops by itself after one pass.
    public var onePass = false
    /// 72: where a free loop is allowed to end: anywhere, on a beat, or on a bar of the song's tempo.
    public var closeOn = TapeClose.free
    /// 72: bars of clicks before recording starts (0…2).
    public var countIn = 0
    /// 72: how loud the click is while recording (0 = off).
    public var click = 0.0
    /// 72: the first pass waits for the next bar of the song (or of the first tape).
    public var sync = false

    public static let headCount = 4

    public init(heads: [TapeHead] = Array(repeating: TapeHead(), count: TapeSettings.headCount), inertia: Double = 0.6,
                feedback: Double = 0.75, monitor: Double = 0, bars: Int = 2, drift: Double = 0, wow: Double = 0,
                age: Double = 0, space: Double = 0.35, varispeed: Double = 0, threshold: Double = 0.04, autoStart: Bool = true,
                beats: Int = 0, decay: Double = 0, shimmer: Double = 0, onePass: Bool = false, closeOn: TapeClose = .free,
                countIn: Int = 0, click: Double = 0, sync: Bool = false) {
        self.heads = heads; self.inertia = inertia; self.feedback = feedback; self.monitor = monitor; self.bars = bars
        self.drift = drift; self.wow = wow; self.age = age; self.space = space; self.varispeed = varispeed
        self.threshold = threshold; self.autoStart = autoStart
        self.beats = beats; self.decay = decay; self.shimmer = shimmer; self.onePass = onePass; self.closeOn = closeOn
        self.countIn = countIn; self.click = click; self.sync = sync
    }

    private enum CodingKeys: String, CodingKey {
        case heads, inertia, feedback, monitor, bars, drift, wow, age, space, varispeed, threshold, autoStart
        case beats, decay, shimmer, onePass, closeOn, countIn, click, sync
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
        beats = try c.decodeIfPresent(Int.self, forKey: .beats) ?? d.beats
        decay = try c.decodeIfPresent(Double.self, forKey: .decay) ?? d.decay
        shimmer = try c.decodeIfPresent(Double.self, forKey: .shimmer) ?? d.shimmer
        onePass = try c.decodeIfPresent(Bool.self, forKey: .onePass) ?? d.onePass
        closeOn = (try? c.decodeIfPresent(TapeClose.self, forKey: .closeOn)) ?? d.closeOn
        countIn = try c.decodeIfPresent(Int.self, forKey: .countIn) ?? d.countIn
        click = try c.decodeIfPresent(Double.self, forKey: .click) ?? d.click
        sync = try c.decodeIfPresent(Bool.self, forKey: .sync) ?? d.sync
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
        settings.beats = min(32, max(0, beats))
        settings.decay = unit(decay)
        settings.shimmer = unit(shimmer)
        settings.countIn = min(2, max(0, countIn))
        settings.click = unit(click)
        return settings
    }

    /// 72: beats in one pass of the loop (`beats`, else 4 per bar), nil for a free loop.
    public var loopBeats: Int? { beats > 0 ? beats : bars > 0 ? bars * 4 : nil }

    /// Frames of a loop of `bars` 4/4 bars (or `beats` beats) at `bpm` (nil for a free loop).
    public func loopFrames(bpm: Double, rate: Double) -> Int? {
        guard let beats = loopBeats, bpm.isFinite, bpm > 0 else { return nil }
        return Int((Double(beats) * 60 / bpm * rate).rounded())
    }

    /// 72: the same tape with only head `index` sounding (a stem of that head). The space stays, so the stem sounds
    /// as it did in the mix.
    public func solo(head index: Int) -> TapeSettings {
        var result = clamped()
        for i in result.heads.indices where i != index { result.heads[i].on = false; result.heads[i].level = 0 }
        return result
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
            head.amount = mix(x.amount, y.amount); head.feed = mix(x.feed, y.feed)
            return head.clamped()
        }
        result.inertia = mix(a.inertia, b.inertia); result.feedback = mix(a.feedback, b.feedback)
        result.monitor = mix(a.monitor, b.monitor); result.drift = mix(a.drift, b.drift); result.wow = mix(a.wow, b.wow)
        result.age = mix(a.age, b.age); result.space = mix(a.space, b.space); result.varispeed = mix(a.varispeed, b.varispeed)
        result.threshold = mix(a.threshold, b.threshold)
        result.decay = mix(a.decay, b.decay); result.shimmer = mix(a.shimmer, b.shimmer); result.click = mix(a.click, b.click)
        result.bars = a.bars; result.beats = a.beats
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

/// 72: where a free loop may end when recording stops.
public enum TapeClose: String, Codable, CaseIterable, Sendable, Identifiable {
    case free, beat, bar
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .free: "Anywhere"
        case .beat: "On a beat"
        case .bar: "On a bar"
        }
    }
    /// `frames` rounded to the nearest beat or bar (never below one of them); free leaves it as it is.
    public func round(_ frames: Int, beatFrames: Double) -> Int {
        guard self != .free, beatFrames.isFinite, beatFrames >= 1 else { return frames }
        let unit = self == .bar ? beatFrames * 4 : beatFrames
        let count = max(1, (Double(frames) / unit).rounded())
        return Int((count * unit).rounded())
    }
}

/// 72 · Up to three tapes at once, each with its own length (3 against 4, 5 against 7) and its own four heads.
/// The selected tape is the one the big button, the scenes and the knobs work on.
public struct TapeDeck: Codable, Equatable, Sendable {
    public static let maximumTapes = 3
    public var tapes: [TapeSettings]
    public var levels: [Double]
    public var muted: [Bool]
    public var selected = 0

    public init(tapes: [TapeSettings] = [TapeSettings()], levels: [Double]? = nil, muted: [Bool]? = nil, selected: Int = 0) {
        self.tapes = tapes; self.levels = levels ?? tapes.map { _ in 1 }; self.muted = muted ?? tapes.map { _ in false }
        self.selected = selected
    }

    public func clamped() -> TapeDeck {
        var deck = self
        deck.tapes = Array(tapes.prefix(Self.maximumTapes)).map { $0.clamped() }
        if deck.tapes.isEmpty { deck.tapes = [TapeSettings()] }
        deck.levels = deck.tapes.indices.map { i in i < levels.count && levels[i].isFinite ? min(1.5, max(0, levels[i])) : 1 }
        deck.muted = deck.tapes.indices.map { i in i < muted.count ? muted[i] : false }
        deck.selected = min(deck.tapes.count - 1, max(0, selected))
        return deck
    }

    public var current: TapeSettings {
        get { tapes[min(tapes.count - 1, max(0, selected))] }
        set { tapes[min(tapes.count - 1, max(0, selected))] = newValue.clamped() }
    }

    /// A new tape that plays against the others: an uneven length (3, 5 or 7 beats … ) so the patterns cross.
    public mutating func addTape() {
        guard tapes.count < Self.maximumTapes else { return }
        var tape = TapePreset.unison.settings
        tape.beats = tapes.count == 1 ? 3 : 5
        tape.bars = 0
        tape.sync = true
        tapes.append(tape); levels.append(0.9); muted.append(false)
        selected = tapes.count - 1
    }

    public mutating func removeTape(_ index: Int) {
        guard tapes.count > 1, tapes.indices.contains(index) else { return }
        tapes.remove(at: index); levels.remove(at: index); muted.remove(at: index)
        selected = min(selected, tapes.count - 1)
    }

    /// How the lengths line up: the least common multiple of the tapes' beats (nil if a tape is free).
    public var cycleBeats: Int? {
        var result = 1
        for tape in tapes {
            guard let beats = tape.loopBeats else { return nil }
            func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
            result = result / gcd(result, beats) * beats
        }
        return result
    }
}

/// Ready-made starting points; every one can be changed knob by knob.
public enum TapePreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case unison, phasing, eno, octaves, reverseCloud, generative, shimmer, brokenTape
    /// 72
    case fripp, disintegration, clapping, grainCloud, tapeEcho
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
        case .fripp: "Two reels"
        case .disintegration: "Disintegration"
        case .clapping: "Step phasing"
        case .grainCloud: "Grain cloud"
        case .tapeEcho: "Tape echo"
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
        case .fripp: "infinity"
        case .disintegration: "aqi.low"
        case .clapping: "hands.clap"
        case .grainCloud: "aqi.medium"
        case .tapeEcho: "dot.radiowaves.right"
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
        case .fripp: "Play on and on: every pass layers onto the last and slowly fades, like two tape machines side by side."
        case .disintegration: "The loop wears away a little on every pass: warmer, quieter, crumbling."
        case .clapping: "The same phrase twice; the second one moves a sixteenth later every few passes until they meet again."
        case .grainCloud: "Heads break the phrase into small grains from random places: a cloud instead of a line."
        case .tapeEcho: "Heads behind the record head feed back onto the tape: echoes that repeat and darken."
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
        case .fripp:
            return TapeSettings(heads: [TapeHead(pan: -0.5, level: 0.75, space: 0.35), TapeHead(start: 0, length: 1, cents: -3, pan: 0.5, level: 0.6, filter: -0.15, space: 0.45),
                                        TapeHead(on: false), TapeHead(on: false)],
                                inertia: 1, feedback: 0.92, bars: 0, space: 0.4, autoStart: false, beats: 0, decay: 0.12, onePass: false)
        case .disintegration:
            return TapeSettings(heads: [TapeHead(level: 0.8, filter: -0.2, space: 0.35, character: .warm, amount: 0.4),
                                        TapeHead(semitones: -12, pan: -0.4, level: 0.35, filter: -0.5, space: 0.5),
                                        TapeHead(start: 0.4, length: 0.3, pan: 0.6, level: 0.3, filter: -0.3, space: 0.7, character: .crush, amount: 0.35),
                                        TapeHead(on: false)],
                                inertia: 2, feedback: 0.85, bars: 4, wow: 0.35, age: 0.6, space: 0.5, decay: 0.18)
        case .clapping:
            return TapeSettings(heads: [TapeHead(pan: -0.6, level: 0.8, space: 0.15), TapeHead(pan: 0.6, level: 0.8, space: 0.15, walk: 4),
                                        TapeHead(on: false), TapeHead(on: false)], inertia: 0, space: 0.2)
        case .grainCloud:
            return TapeSettings(heads: [TapeHead(level: 0.55, space: 0.3),
                                        TapeHead(start: 0.1, length: 0.6, pan: -0.8, level: 0.45, space: 0.7, character: .grains, amount: 0.6),
                                        TapeHead(start: 0.3, length: 0.5, semitones: 12, pan: 0.8, level: 0.3, filter: 0.2, space: 0.8, character: .grains, amount: 0.8),
                                        TapeHead(start: 0, length: 0.8, semitones: -12, level: 0.35, filter: -0.4, space: 0.6, character: .grains, amount: 0.3)],
                                inertia: 2, feedback: 0.85, drift: 0.4, space: 0.6, shimmer: 0.2)
        case .tapeEcho:
            return TapeSettings(heads: [TapeHead(level: 0.8, space: 0.2),
                                        TapeHead(start: 0, length: 1, pan: -0.5, level: 0.45, filter: -0.2, space: 0.3, feed: 0.45, nudge: 3),
                                        TapeHead(start: 0, length: 1, pan: 0.5, level: 0.35, filter: -0.35, space: 0.4, character: .warm, amount: 0.5, feed: 0.3, nudge: 6),
                                        TapeHead(on: false)],
                                inertia: 0.8, feedback: 0.8, wow: 0.25, age: 0.3, space: 0.3)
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

/// 72 · The song's beat grid while the tape screen is open: a bar counter every tape can wait for (sync, count-in), the
/// click, and where in the song a capture started. One per engine; the audio thread moves it once per buffer, after
/// every tape has played that buffer. With no song playing under the tapes, the first tape to start recording sets
/// bar 1 at its first note.
public final class TapeClock: @unchecked Sendable {
    public let rate: Double
    private let beatBits = Atomic<UInt64>(0.5.bitPattern)
    private let beatsPerBarValue = Atomic<Int>(4)
    private let positionValue = Atomic<Int>(0)
    private let lockedValue = Atomic<Bool>(false)
    private let clickBits = Atomic<UInt32>(Float(0).bitPattern)
    // Audio thread.
    private var position = 0
    private var clickPhase = -1
    private var clickAccent = false

    public init(rate: Double = 48_000, bpm: Double = 120) {
        self.rate = rate
        setTempo(bpm)
    }

    // MARK: Main thread

    public func setTempo(_ bpm: Double, beatsPerBar: Int = 4) {
        let safe = bpm.isFinite && bpm >= 20 ? min(400, bpm) : 120
        beatBits.store((60 / safe * rate).bitPattern, ordering: .relaxed)
        beatsPerBarValue.store(min(12, max(1, beatsPerBar)), ordering: .relaxed)
    }
    public var beatFrames: Double { Double(bitPattern: beatBits.load(ordering: .relaxed)) }
    public var barFrames: Double { beatFrames * Double(beatsPerBarValue.load(ordering: .relaxed)) }
    public var bpm: Double { 60 * rate / beatFrames }
    /// How loud the click is (0…1).
    public func setClick(_ level: Double) { clickBits.store(Float(min(1, max(0, level.isFinite ? level : 0))).bitPattern, ordering: .relaxed) }
    /// Frames since bar 1 (as of the last buffer).
    public var framesFromStart: Int { positionValue.load(ordering: .relaxed) }
    /// Bars since bar 1, as a fraction (0 = the first downbeat).
    public var bars: Double { Double(framesFromStart) / barFrames }
    /// True while something keeps the grid (the song under the tapes, or a tape that plays).
    public var isLocked: Bool { lockedValue.load(ordering: .relaxed) }

    // MARK: Audio thread

    /// The grid is kept by the song or by a playing tape (set by the engine once per buffer).
    public func setLocked(_ locked: Bool) { lockedValue.store(locked, ordering: .relaxed) }
    public var locked: Bool { lockedValue.load(ordering: .relaxed) }
    /// Bar 1 starts `frame` frames into the buffer now playing.
    public func align(at frame: Int) { position = -frame; positionValue.store(position, ordering: .relaxed) }
    /// Puts the grid at a place in the song (the backing song starts there).
    public func seek(frames: Int) { position = frames; positionValue.store(position, ordering: .relaxed) }
    /// Frames from `frame` in this buffer to the next downbeat of every `beats` beats (0 when it is right there).
    public func framesToNext(beats: Int, from frame: Int = 0) -> Int {
        let unit = beatFrames * Double(max(1, beats))
        let now = Double(position + frame)
        var next = (now / unit).rounded(.up) * unit
        if next - now < 0.5 { next = now }
        return max(0, Int((next - now).rounded()))
    }
    public var beatsPerBar: Int { beatsPerBarValue.load(ordering: .relaxed) }

    /// Adds the click (when `active`) and moves the grid on by `frames`.
    public func advance(left: UnsafeMutablePointer<Float>?, right: UnsafeMutablePointer<Float>?, frames: Int, active: Bool) {
        let level = Float(bitPattern: clickBits.load(ordering: .relaxed))
        if active, level > 0, let left, let right {
            let beat = beatFrames, perBar = beatsPerBar
            let length = Int(rate * 0.025)
            for frame in 0..<frames {
                let at = Double(position + frame)
                if at >= 0 {
                    let inBeat = at.truncatingRemainder(dividingBy: beat)
                    if inBeat < 1 {
                        clickPhase = 0
                        clickAccent = Int(at / beat) % perBar == 0
                    }
                }
                if clickPhase >= 0 {
                    let t = Double(clickPhase) / rate
                    let pitch = clickAccent ? 1_760.0 : 1_320.0
                    let value = Float(sin(2 * .pi * pitch * t) * exp(-t * 180)) * level * (clickAccent ? 0.5 : 0.32)
                    left[frame] += value; right[frame] += value
                    clickPhase += 1
                    if clickPhase >= length { clickPhase = -1 }
                }
            }
        } else {
            clickPhase = -1
        }
        position += frames
        positionValue.store(position, ordering: .relaxed)
    }
}

/// The running tape. One instance per tape on screen; `process` runs on the audio thread, everything else on the main
/// thread. The tape and its spare buffers (stereo) are allocated once; commands go through a lock-free queue.
public final class TapeLooper: @unchecked Sendable {
    /// 72 adds `counting`: waiting for the bar (sync) or clicking the count-in before the first pass.
    public enum Mode: Int, Sendable { case empty, armed, recording, playing, overdubbing, stopped, counting }
    enum Command: Int { case record = 1, arm, play, stop, clear, overdub, undo, load, restart, echo }

    public let rate: Double
    public let capacity: Int
    public static let headCount = TapeSettings.headCount
    /// The song's grid, when there is one (the app's engine); offline renders have none.
    public let clock: TapeClock?
    /// The first tape sets bar 1 when nothing else keeps the grid.
    public let leadsClock: Bool
    private var tape: UnsafeMutablePointer<Float>
    private var tapeR: UnsafeMutablePointer<Float>
    private var spare: UnsafeMutablePointer<Float>
    private var spareR: UnsafeMutablePointer<Float>
    private let undo: UnsafeMutablePointer<Float>
    private let undoR: UnsafeMutablePointer<Float>
    private let knobs: UnsafeMutablePointer<Knobs>
    private let heads: UnsafeMutablePointer<HeadState>
    private let global: UnsafeMutablePointer<Globals>
    private let preroll: UnsafeMutablePointer<Float>
    private let prerollR: UnsafeMutablePointer<Float>
    private let prerollFrames: Int
    private var prerollIndex = 0
    // Commands: a single-producer, single-consumer ring.
    private let commands: UnsafeMutablePointer<Int>
    private let commandWrite = Atomic<Int>(0)
    private let commandRead = Atomic<Int>(0)
    private static let commandSlots = 32
    private let loadFrames = Atomic<Int>(0)
    private let fixedFrames = Atomic<Int>(0)
    private let latencyFrames = Atomic<Int>(0)

    // Readouts for the screen (written by the audio thread).
    private let modeValue = Atomic<Int>(Mode.empty.rawValue)
    private let loopValue = Atomic<Int>(0)
    private let writeValue = Atomic<Int>(0)
    private let canUndoValue = Atomic<Bool>(false)
    private let inputPeakBits = Atomic<UInt32>(0)
    private let outputPeakBits = Atomic<UInt32>(0)
    private let pendingValue = Atomic<Int>(0)
    private let passValue = Atomic<Int>(0)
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
    private var overdubFrames = 0
    private var pendingFrames = 0
    private var passes = 0
    private var countedIn = false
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
        var character = TapeCharacter.clean, amount = 0.5, feed = 0.0, nudge = 0, walk = 0
    }
    struct HeadState {
        var speed = 1.0, offset = 0.0, gain = 0.0
        var low: Float = 0, highPrev: Float = 0, highOut: Float = 0
        var lowR: Float = 0, highPrevR: Float = 0, highOutR: Float = 0
        var driftCents = 0.0, driftPan = 0.0, driftVelocity = 0.0
        var holdL: Float = 0, holdR: Float = 0, holdCount = 0
        var grainA = 0.0, grainB = 0.0, grainPhase = 0.0
        var steps = 0
    }
    struct Globals {
        var inertia = 0.6, feedback = 0.75, monitor = 0.0, drift = 0.0, wow = 0.0, age = 0.0, space = 0.35
        var varispeed = 0.0, threshold = 0.04, brake = false, input = 1.0
        var decay = 0.0, shimmer = 0.0, onePass = false, closeOn = TapeClose.free, countIn = 0, sync = false, beats = 0
    }

    public init(rate: Double = 48_000, maximumSeconds: Double = 45, clock: TapeClock? = nil, leadsClock: Bool = false) {
        self.rate = rate
        self.clock = clock
        self.leadsClock = leadsClock
        capacity = max(Int(rate * 0.2), Int(rate * maximumSeconds))
        func buffer(_ count: Int) -> UnsafeMutablePointer<Float> {
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count); pointer.initialize(repeating: 0, count: count); return pointer
        }
        tape = buffer(capacity); tapeR = buffer(capacity); spare = buffer(capacity); spareR = buffer(capacity)
        undo = buffer(capacity); undoR = buffer(capacity)
        knobs = .allocate(capacity: Self.headCount); knobs.initialize(repeating: Knobs(), count: Self.headCount)
        heads = .allocate(capacity: Self.headCount); heads.initialize(repeating: HeadState(), count: Self.headCount)
        positions = .allocate(capacity: Self.headCount); positions.initialize(repeating: 0, count: Self.headCount)
        global = .allocate(capacity: 1); global.initialize(to: Globals())
        prerollFrames = max(16, Int(rate * 0.012))
        preroll = buffer(prerollFrames); prerollR = buffer(prerollFrames)
        commands = .allocate(capacity: Self.commandSlots); commands.initialize(repeating: 0, count: Self.commandSlots)
        reverb = TapeSpace(rate: rate)
        apply(TapePreset.unison.settings)
    }

    deinit {
        tape.deallocate(); tapeR.deallocate(); spare.deallocate(); spareR.deallocate(); undo.deallocate(); undoR.deallocate()
        knobs.deallocate(); heads.deallocate()
        positions.deallocate(); global.deallocate(); preroll.deallocate(); prerollR.deallocate(); commands.deallocate()
        captureLeft?.deallocate(); captureRight?.deallocate()
    }

    // MARK: Main thread

    /// New knobs; heads keep their place and glide to a new speed (inertia).
    public func apply(_ raw: TapeSettings) {
        let settings = raw.clamped()
        let brake = global.pointee.brake, input = global.pointee.input
        global.pointee = Globals(inertia: settings.inertia, feedback: settings.feedback, monitor: settings.monitor, drift: settings.drift,
                                 wow: settings.wow, age: settings.age, space: settings.space, varispeed: settings.varispeed,
                                 threshold: settings.threshold, brake: brake, input: input,
                                 decay: settings.decay, shimmer: settings.shimmer, onePass: settings.onePass, closeOn: settings.closeOn,
                                 countIn: settings.countIn, sync: settings.sync, beats: settings.loopBeats ?? 0)
        for index in 0..<Self.headCount {
            let head = settings.heads[index]
            knobs[index] = Knobs(on: head.on, start: head.start, length: head.length, speed: head.speed, reverse: head.reverse,
                                 pan: head.pan, level: head.on ? head.level : 0, filter: head.filter, space: head.space,
                                 character: head.character, amount: head.amount, feed: head.on ? head.feed : 0,
                                 nudge: head.nudge, walk: head.walk)
        }
    }

    /// Tape stop: the whole tape brakes to a halt (and starts again) with the inertia of a heavy reel.
    public func setBrake(_ on: Bool) { global.pointee.brake = on }
    public var braking: Bool { global.pointee.brake }
    /// Input gain (0…4).
    public func setInputGain(_ gain: Double) { global.pointee.input = min(4, max(0, gain.isFinite ? gain : 1)) }
    /// 72: the round trip from the speaker to the microphone: sound on sound is written this much earlier, so a new
    /// layer lands on the beat it was played to.
    public func setLatency(frames: Int) { latencyFrames.store(min(Int(rate * 0.5), max(0, frames)), ordering: .relaxed) }
    public var latency: Int { latencyFrames.load(ordering: .relaxed) }

    /// A loop of fixed length (bars of the song) or nil for a free one.
    public func setLength(frames: Int?) { fixedFrames.store(frames.map { min(capacity, max(Int(rate * 0.1), $0)) } ?? 0, ordering: .relaxed) }

    /// Record now: the first pass from silence (after the count-in or at the next bar when asked), or sound on sound
    /// over a loop that exists.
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
    /// 72 · Two reels: an empty loop of the set length (6 s when free) that records all the time, every pass layered
    /// on the one before and fading with `feedback` and `decay`.
    public func echo() { send(.echo) }

    /// A phrase from elsewhere (a file, the demo, a track) becomes the tape; it plays at once. Call it at most once per
    /// audio buffer (the screen loads on a tap).
    public func load(_ samples: [Float]) { load(left: samples, right: samples) }
    public func load(left: [Float], right: [Float]) {
        let count = min(capacity, left.count, right.isEmpty ? left.count : right.count)
        guard count > Int(rate * 0.05) else { return }
        // The spare buffers become the audio thread's only with the swap the command below asks for.
        left.withUnsafeBufferPointer { source in spare.update(from: source.baseAddress!, count: count) }
        if right.count >= count {
            right.withUnsafeBufferPointer { source in spareR.update(from: source.baseAddress!, count: count) }
        } else {
            spareR.update(from: spare, count: count)
        }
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
    /// 84: the audio thread has taken everything that was asked of the tape, so `currentMode` says what came of it. It does so with the next
    /// buffer, or when a resting engine runs again.
    public var settled: Bool { commandRead.load(ordering: .acquiring) == commandWrite.load(ordering: .relaxed) }
    public var loopSeconds: Double { Double(currentLoopFrames) / rate }
    public var canUndo: Bool { canUndoValue.load(ordering: .relaxed) }
    /// 72: seconds until recording starts (count-in or the next bar); 0 when not counting.
    public var secondsToStart: Double { Double(pendingValue.load(ordering: .relaxed)) / rate }
    /// 72: passes of the loop since it started playing.
    public var passCount: Int { passValue.load(ordering: .relaxed) }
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
            while i < to { peak = max(peak, max(abs(tape[i]), abs(tapeR[i]))); i += stride }
            return min(1, peak)
        }
    }

    /// The loop as recorded, folded to mono (for printing it or keeping it as a new tape).
    public func loopSamples() -> [Float] {
        let count = currentLoopFrames
        guard count > 0 else { return [] }
        return (0..<count).map { (tape[$0] + tapeR[$0]) * 0.5 }
    }
    /// 72: the loop as recorded, both channels.
    public func loopStereo() -> (left: [Float], right: [Float]) {
        let count = currentLoopFrames
        guard count > 0 else { return ([], []) }
        return (Array(UnsafeBufferPointer(start: tape, count: count)), Array(UnsafeBufferPointer(start: tapeR, count: count)))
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

    /// The tape with these knobs, rendered offline for `frames` (a printed loop or one head's stem). Runs on any thread.
    public static func render(_ samples: [Float], settings: TapeSettings, rate: Double, frames: Int) -> (left: [Float], right: [Float]) {
        render(left: samples, right: samples, settings: settings, rate: rate, frames: frames)
    }
    public static func render(left source: [Float], right sourceRight: [Float], settings: TapeSettings, rate: Double, frames: Int) -> (left: [Float], right: [Float]) {
        let looper = TapeLooper(rate: rate, maximumSeconds: max(0.3, Double(source.count) / rate + 0.1))
        looper.apply(settings)
        looper.load(left: source, right: sourceRight)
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

    /// The mode as the audio thread sees it (for the engine's click and grid).
    public var audioMode: Mode { mode }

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
            if loopFrames == 0 {
                if mode == .counting { mode = .empty; pendingFrames = 0 } else { beginFirstPass() }
            } else { beginOverdub() }
        case .arm:
            if loopFrames == 0 {
                mode = .armed; prerollIndex = 0
                preroll.update(repeating: 0, count: prerollFrames); prerollR.update(repeating: 0, count: prerollFrames)
            } else { beginOverdub() }
        case .play:
            switch mode {
            case .recording: closeFirstPass()
            case .armed, .counting: mode = loopFrames > 0 ? .playing : .empty; pendingFrames = 0
            case .overdubbing: mode = .playing
            case .stopped: resetHeads(); writeFrame = 0; mode = .playing
            case .empty, .playing: if loopFrames > 0 { mode = .playing }
            }
        case .stop:
            if mode == .recording { closeFirstPass() }
            pendingFrames = 0
            mode = loopFrames > 0 ? .stopped : .empty
        case .clear:
            mode = .empty; loopFrames = 0; writeFrame = 0; undoValid = false; undoCount = 0; pendingFrames = 0; passes = 0; countedIn = false
            tape.update(repeating: 0, count: capacity); tapeR.update(repeating: 0, count: capacity)
            resetHeads(); reverb.clear()
        case .undo:
            guard undoValid, loopFrames > 0 else { break }
            for i in 0..<undoCount {
                let at = (undoStart + i) % loopFrames
                tape[at] = undo[at]; tapeR[at] = undoR[at]
            }
            undoValid = false; undoCount = 0
            if mode == .overdubbing { mode = .playing }
        case .load:
            let count = loadFrames.load(ordering: .acquiring)
            guard count > 0 else { break }
            swap(&tape, &spare); swap(&tapeR, &spareR)
            loopFrames = count; writeFrame = 0; undoValid = false; undoCount = 0; passes = 0
            resetHeads()
            mode = .playing
        case .restart:
            resetHeads(); writeFrame = 0
        case .echo:
            if loopFrames == 0 {
                let fixed = fixedFrames.load(ordering: .relaxed)
                loopFrames = min(capacity, fixed > 0 ? fixed : Int(rate * 6))
                tape.update(repeating: 0, count: capacity); tapeR.update(repeating: 0, count: capacity)
                writeFrame = 0; passes = 0
                resetHeads()
                if leadsClock, let clock, !clock.locked { clock.align(at: 0) }
            }
            undoValid = false; undoCount = 0
            overdubFrames = Int.min / 2
            mode = .overdubbing
        }
        publish()
    }

    /// The first pass: at once, or after the count-in / at the next bar of the song's grid.
    private func beginFirstPass() {
        let g = global.pointee
        guard let clock, g.countIn > 0 || (g.sync && clock.locked) else { startFirstPass(prerolled: false); return }
        var delay: Int
        if g.countIn > 0 {
            if clock.locked {
                delay = clock.framesToNext(beats: clock.beatsPerBar) + Int((Double(g.countIn) * clock.barFrames).rounded())
            } else {
                // Nothing keeps the grid yet: bar 1 of the count-in starts now.
                clock.align(at: 0)
                countedIn = true
                delay = Int((Double(g.countIn) * clock.barFrames).rounded())
            }
        } else {
            delay = clock.framesToNext(beats: clock.beatsPerBar)
        }
        // The microphone hears the downbeat this much later.
        delay += latencyFrames.load(ordering: .relaxed)
        if delay <= 0 { startFirstPass(prerolled: false); countedIn = false; return }
        pendingFrames = delay
        mode = .counting
    }

    private func startFirstPass(prerolled: Bool, at frame: Int = 0) {
        // The first tape sets bar 1 at its first note when nothing keeps the grid (and no count-in set it already).
        if leadsClock, let clock, !clock.locked, !countedIn { clock.align(at: frame) }
        countedIn = false
        tape.update(repeating: 0, count: capacity); tapeR.update(repeating: 0, count: capacity)
        writeFrame = 0
        if prerolled {
            // The few milliseconds before the trigger, so the attack is not cut.
            for i in 0..<prerollFrames {
                tape[i] = preroll[(prerollIndex + i) % prerollFrames]; tapeR[i] = prerollR[(prerollIndex + i) % prerollFrames]
            }
            writeFrame = prerollFrames
        }
        undoValid = false; undoCount = 0; passes = 0
        mode = .recording
    }

    private func beginOverdub() {
        guard loopFrames > 0 else { return }
        if mode == .stopped { resetHeads(); writeFrame = 0 }
        if mode != .overdubbing {
            let latency = latencyFrames.load(ordering: .relaxed) % loopFrames
            undoStart = (writeFrame - latency + loopFrames) % loopFrames; undoCount = 0; undoValid = true
        }
        overdubFrames = 0
        mode = .overdubbing
    }

    private func closeFirstPass() {
        let fixed = fixedFrames.load(ordering: .relaxed)
        var length = fixed > 0 ? fixed : max(Int(rate * 0.1), min(writeFrame, capacity))
        if fixed == 0, let clock, global.pointee.closeOn != .free {
            length = min(capacity, global.pointee.closeOn.round(length, beatFrames: clock.beatFrames))
            if length > writeFrame {
                // The loop ends a little after the last note: the rest of the beat is silence.
                for i in writeFrame..<length { tape[i] = 0; tapeR[i] = 0 }
            }
        }
        loopFrames = length
        writeFrame = 0
        passes = 0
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
            heads[index].lowR = 0; heads[index].highPrevR = 0; heads[index].highOutR = 0
            heads[index].steps = 0
            heads[index].grainA = 0; heads[index].grainB = 0; heads[index].grainPhase = 0
            positions[index] = k.start
        }
        globalSpeed = global.pointee.brake ? 0 : pow(2, global.pointee.varispeed / 12)
    }

    private func publish() {
        modeValue.store(mode.rawValue, ordering: .relaxed)
        loopValue.store(loopFrames, ordering: .relaxed)
        writeValue.store(writeFrame, ordering: .relaxed)
        canUndoValue.store(undoValid && undoCount > 0, ordering: .relaxed)
        pendingValue.store(mode == .counting ? pendingFrames : 0, ordering: .relaxed)
        passValue.store(passes, ordering: .relaxed)
    }

    @inline(__always) private func read(_ buffer: UnsafeMutablePointer<Float>, _ at: Double) -> Float {
        let loop = loopFrames
        var position = at.truncatingRemainder(dividingBy: Double(loop))
        if position < 0 { position += Double(loop) }
        let index0 = min(loop - 1, Int(position)), fraction = Float(position - Double(index0))
        let index1 = index0 + 1 < loop ? index0 + 1 : 0
        return buffer[index0] + (buffer[index1] - buffer[index0]) * fraction
    }

    @inline(__always) private static func soft(_ value: Float) -> Float {
        abs(value) < 0.9 ? value : (value > 0 ? 0.9 + 0.1 * tanhf((value - 0.9) * 10) : -0.9 - 0.1 * tanhf((-value - 0.9) * 10))
    }

    /// Mono input in (nil = silence), stereo out. Writes the buffers (does not add to them).
    public func process(input: UnsafePointer<Float>?, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        process(input: input, inputRight: nil, left: left, right: right, frames: frames)
    }

    /// 72: stereo input (`inputRight` nil = the same as the left), stereo out.
    public func process(input: UnsafePointer<Float>?, inputRight: UnsafePointer<Float>?, left: UnsafeMutablePointer<Float>,
                        right: UnsafeMutablePointer<Float>, frames: Int) {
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
        let keep = Float(1 - g.decay * 0.4)
        let fixed = fixedFrames.load(ordering: .relaxed)
        let latency = latencyFrames.load(ordering: .relaxed)
        let capture = capturing.load(ordering: .acquiring)
        var captured = capture ? capturedFrames.load(ordering: .relaxed) : 0
        var inputPeak: Float = 0, outputPeak: Float = 0
        reverb.shimmer = Float(g.shimmer)
        // Sixteenths of the loop (for nudge and walk): its beats, else the song's beat, else a bar of the loop.
        let loopBeats = g.beats
        for frame in 0..<frames {
            let sampleL = (input?[frame] ?? 0) * gain
            let sampleR = (inputRight?[frame] ?? input?[frame] ?? 0) * gain
            inputPeak = max(inputPeak, max(abs(sampleL), abs(sampleR)))
            var outL = sampleL * monitor, outR = sampleR * monitor
            var wrapped = false
            switch mode {
            case .counting:
                pendingFrames -= 1
                if pendingFrames <= 0 { startFirstPass(prerolled: false, at: frame) }
            case .armed:
                if max(abs(sampleL), abs(sampleR)) >= threshold {
                    startFirstPass(prerolled: true, at: frame)
                    tape[writeFrame] = sampleL; tapeR[writeFrame] = sampleR; writeFrame += 1
                } else {
                    preroll[prerollIndex] = sampleL; prerollR[prerollIndex] = sampleR
                    prerollIndex = (prerollIndex + 1) % prerollFrames
                }
            case .recording:
                if writeFrame < capacity { tape[writeFrame] = sampleL; tapeR[writeFrame] = sampleR; writeFrame += 1 }
                if (fixed > 0 && writeFrame >= fixed) || writeFrame >= capacity { closeFirstPass() }
            case .overdubbing:
                // What the microphone hears now was played `latency` frames ago: it goes there.
                let at = (writeFrame - latency % loopFrames + loopFrames) % loopFrames
                if undoValid && undoCount < loopFrames { undo[at] = tape[at]; undoR[at] = tapeR[at]; undoCount += 1 }
                tape[at] = Self.soft(tape[at] * feedback * keep + sampleL); tapeR[at] = Self.soft(tapeR[at] * feedback * keep + sampleR)
                writeFrame += 1
                if writeFrame >= loopFrames { writeFrame = 0; wrapped = true }
                overdubFrames += 1
                if g.onePass, overdubFrames >= loopFrames { mode = .playing }
            case .playing:
                if keep < 1 { tape[writeFrame] *= keep; tapeR[writeFrame] *= keep }
                writeFrame += 1
                if writeFrame >= max(1, loopFrames) { writeFrame = 0; wrapped = true }
            case .empty, .stopped:
                break
            }
            if wrapped { passes += 1 }
            var sendL: Float = 0, sendR: Float = 0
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
                let sixteenth = loopBeats > 0 ? loop / Double(loopBeats * 4) : (clock.map { $0.beatFrames / 4 } ?? loop / 16)
                let sixteenthsInLoop = max(1, Int((loop / sixteenth).rounded()))
                let tick = counter & 255 == 0
                var feedL: Float = 0, feedR: Float = 0
                for index in 0..<Self.headCount {
                    let k = knobs[index]
                    var head = heads[index]
                    if wrapped, k.walk > 0, passes % k.walk == 0 {
                        // One sixteenth later; the head fades in again so the jump does not click.
                        head.steps = (head.steps + 1) % sixteenthsInLoop
                        head.gain = 0
                    }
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
                    let late = Double(k.nudge + head.steps) * sixteenth
                    let at = start + offset - late
                    var valueL: Float, valueR: Float
                    if k.character == .grains {
                        // Two overlapping grains, each from a random place in the window, with a Hann envelope.
                        let grainSeconds = 0.03 + (1 - k.amount) * 0.22
                        head.grainPhase += 1 / (grainSeconds * rate)
                        if head.grainPhase >= 1 {
                            head.grainPhase -= 1
                            head.grainA = random.unit() * length
                        }
                        let phaseB = head.grainPhase < 0.5 ? head.grainPhase + 0.5 : head.grainPhase - 0.5
                        if abs(phaseB) < 1 / (grainSeconds * rate) { head.grainB = random.unit() * length }
                        let moving = head.speed * globalSpeed * (k.reverse ? -1 : 1)
                        head.grainA += moving; head.grainB += moving
                        let envA = Float(0.5 - 0.5 * cos(2 * .pi * head.grainPhase))
                        let envB = Float(0.5 - 0.5 * cos(2 * .pi * phaseB))
                        valueL = read(tape, start + head.grainA) * envA + read(tape, start + head.grainB) * envB
                        valueR = read(tapeR, start + head.grainA) * envA + read(tapeR, start + head.grainB) * envB
                    } else {
                        valueL = read(tape, at); valueR = read(tapeR, at)
                        // A short fade where the window jumps, so the seam does not click.
                        let fromEdge = min(offset, length - offset)
                        if fromEdge < edge { let fade = Float(fromEdge / edge); valueL *= fade; valueR *= fade }
                    }
                    if k.filter < -0.01 {
                        let coefficient = Float(pow(1 + k.filter, 3) * 0.97 + 0.03)
                        head.low += (valueL - head.low) * coefficient; head.lowR += (valueR - head.lowR) * coefficient
                        valueL = head.low; valueR = head.lowR
                    } else if k.filter > 0.01 {
                        let coefficient = Float(1 - pow(k.filter, 2) * 0.96)
                        head.highOut = coefficient * (head.highOut + valueL - head.highPrev); head.highPrev = valueL
                        head.highOutR = coefficient * (head.highOutR + valueR - head.highPrevR); head.highPrevR = valueR
                        valueL = head.highOut; valueR = head.highOutR
                    } else {
                        head.low = valueL; head.highPrev = valueL; head.highOut = 0
                        head.lowR = valueR; head.highPrevR = valueR; head.highOutR = 0
                    }
                    switch k.character {
                    case .warm:
                        let k1 = Float(1 + k.amount * 5), makeUp = Float(1 + k.amount * 0.6)
                        valueL = tanhf(valueL * k1) / k1 * makeUp; valueR = tanhf(valueR * k1) / k1 * makeUp
                    case .crush:
                        let hold = 1 + Int(k.amount * 14)
                        if head.holdCount <= 0 { head.holdL = valueL; head.holdR = valueR; head.holdCount = hold }
                        head.holdCount -= 1
                        let steps = Float(pow(2, 12 - k.amount * 9))
                        valueL = (head.holdL * steps).rounded() / steps; valueR = (head.holdR * steps).rounded() / steps
                    case .clean, .grains:
                        break
                    }
                    let level = Float(head.gain) * motion
                    valueL *= level; valueR *= level
                    // Equal-power pan of the middle; what differs between the channels (a stereo recording) stays.
                    let pan = max(-1, min(1, k.pan + head.driftPan))
                    let angle = (pan + 1) * .pi / 4
                    let middle = (valueL + valueR) * 0.5, side = (valueL - valueR) * 0.5
                    let l = middle * Float(cos(angle)) + side * 0.7071
                    let r = middle * Float(sin(angle)) - side * 0.7071
                    outL += l; outR += r
                    sendL += l * Float(k.space); sendR += r * Float(k.space)
                    if k.feed > 0 { feedL += l * Float(k.feed); feedR += r * Float(k.feed) }
                    offset += head.speed * globalSpeed * wobble * (k.reverse ? -1 : 1)
                    offset = offset.truncatingRemainder(dividingBy: length)
                    if offset < 0 { offset += length }
                    head.offset = offset
                    heads[index] = head
                    if tick {
                        var shown = (start + offset - late).truncatingRemainder(dividingBy: loop)
                        if shown < 0 { shown += loop }
                        positions[index] = shown / loop
                    }
                }
                if feedL != 0 || feedR != 0 {
                    // The heads that feed the tape write behind the record head: a tape echo that repeats every pass.
                    let at = writeFrame
                    tape[at] = Self.soft(tape[at] + feedL); tapeR[at] = Self.soft(tapeR[at] + feedR)
                }
            }
            counter &+= 1
            if spaceLevel > 0 {
                let wet = reverb.process((sendL + sendR) * 0.5)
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
/// 72: `shimmer` feeds the reverb's tail back an octave up, so the space rises. Allocated once; `process` never
/// allocates.
final class TapeSpace: @unchecked Sendable {
    private let a: UnsafeMutablePointer<Float>, b: UnsafeMutablePointer<Float>, c: UnsafeMutablePointer<Float>, d: UnsafeMutablePointer<Float>
    private let la: Int, lb: Int, lc: Int, ld: Int
    private var ia = 0, ib = 0, ic = 0, id = 0
    private var da: Float = 0, db: Float = 0, dc: Float = 0, dd: Float = 0
    private let decay: Float = 0.86
    private let damping: Float = 0.4
    var shimmer: Float = 0
    private let octave: TapeOctaver
    private var lastWet: Float = 0

    init(rate: Double) {
        let scale = rate / 48_000
        func length(_ base: Double) -> Int { max(16, Int(base * scale)) }
        la = length(1687); lb = length(1931); lc = length(2203); ld = length(2557)
        func line(_ count: Int) -> UnsafeMutablePointer<Float> {
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: count); pointer.initialize(repeating: 0, count: count); return pointer
        }
        a = line(la); b = line(lb); c = line(lc); d = line(ld)
        octave = TapeOctaver(rate: rate)
    }
    deinit { a.deallocate(); b.deallocate(); c.deallocate(); d.deallocate() }

    func clear() {
        a.update(repeating: 0, count: la); b.update(repeating: 0, count: lb); c.update(repeating: 0, count: lc); d.update(repeating: 0, count: ld)
        da = 0; db = 0; dc = 0; dd = 0; lastWet = 0; octave.clear()
    }

    @inline(__always) func process(_ input: Float) -> (left: Float, right: Float) {
        let ya = a[ia], yb = b[ib], yc = c[ic], yd = d[id]
        da += (ya - da) * damping; db += (yb - db) * damping; dc += (yc - dc) * damping; dd += (yd - dd) * damping
        var feed = input * 0.3
        if shimmer > 0 { feed += octave.process(lastWet) * shimmer * 0.55 }
        let k = 0.5 * decay
        a[ia] = feed + (da + db + dc + dd) * k
        b[ib] = feed + (da - db + dc - dd) * k
        c[ic] = feed + (da + db - dc - dd) * k
        d[id] = feed + (da - db - dc + dd) * k
        ia = ia + 1 < la ? ia + 1 : 0; ib = ib + 1 < lb ? ib + 1 : 0
        ic = ic + 1 < lc ? ic + 1 : 0; id = id + 1 < ld ? id + 1 : 0
        let left = (ya + yc) * 0.6, right = (yb + yd) * 0.6
        lastWet = (left + right) * 0.5
        return (left, right)
    }
}

/// 72 · An octave up for the shimmer: two read taps run through a short delay line at twice the speed, crossfaded so
/// the jumps are not heard.
final class TapeOctaver: @unchecked Sendable {
    private let line: UnsafeMutablePointer<Float>
    private let size: Int
    private let window: Double
    private var write = 0
    private var phase = 0.0

    init(rate: Double) {
        size = 1 << 13
        window = min(Double(size - 4), rate * 0.06)
        line = .allocate(capacity: size); line.initialize(repeating: 0, count: size)
    }
    deinit { line.deallocate() }
    func clear() { line.update(repeating: 0, count: size); phase = 0 }

    @inline(__always) func process(_ input: Float) -> Float {
        line[write] = input
        // The delay shrinks by one frame per frame: the taps read at twice the speed.
        phase += 1 / window
        if phase >= 1 { phase -= 1 }
        let phaseB = phase < 0.5 ? phase + 0.5 : phase - 0.5
        func tap(_ p: Double) -> Float {
            let delay = (1 - p) * window + 2
            var at = Double(write) - delay
            if at < 0 { at += Double(size) }
            let i0 = Int(at) & (size - 1), i1 = (i0 + 1) & (size - 1)
            let f = Float(at - Double(Int(at)))
            return line[i0] + (line[i1] - line[i0]) * f
        }
        let gainA = Float(sin(.pi * phase)), gainB = Float(sin(.pi * phaseB))
        write = (write + 1) & (size - 1)
        return tap(phase) * gainA * gainA + tap(phaseB) * gainB * gainB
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
