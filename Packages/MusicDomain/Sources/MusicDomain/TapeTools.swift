import Foundation

// MARK: - 72 · «Лента»: tools around the tape loop
//
// Pedals (hands stay on the instrument), a slow journey between two scenes, intervals that stay in the song's key,
// a generator that plays the tape by itself, a Claude task that turns words into knob changes, preset links and a
// speaker → microphone latency probe. Pure Swift: no audio, no UI, builds on Linux.

// MARK: Pedals

/// What a pedal press does.
public enum TapePedalAction: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Record → close the loop and play → overdub → play → overdub …
    case main
    case undo, stop, clear
    /// The tape slows to a stop like a reel.
    case brake
    case nextScene, nextTape, nextPreset
    /// Start or stop capturing the performance.
    case capture
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .main: "Record / play / overdub"
        case .undo: "Undo"
        case .stop: "Stop"
        case .clear: "Clear"
        case .brake: "Brake"
        case .nextScene: "Next scene"
        case .nextTape: "Next tape"
        case .nextPreset: "Next preset"
        case .capture: "Capture"
        }
    }
}

public enum TapePedalGesture: String, Codable, CaseIterable, Sendable, Identifiable {
    case single, double, long
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .single: "Press"
        case .double: "Double press"
        case .long: "Hold"
        }
    }
}

/// Turns raw presses and releases of one pedal into gestures.
///
/// - `long`: the pedal is held for `longSeconds` (0.6 s). Emitted once, while it is still held (from `poll`, or from
///   `release` if nobody polled in time). A long press never also gives a `single`.
/// - `double`: a second press comes within `doubleSeconds` (0.35 s) of the first release. Emitted on the second press.
///   The second press gives neither `single` nor `long`.
/// - `single`: by default emitted once the double window has passed after the release (from `poll`, or from the next
///   `press`). With `immediateSingle` (for the main action, where every millisecond of latency is heard) `single` is
///   emitted at once on the press; a second press within the window then emits `double` as well, and holding emits
///   `long` as well — the app undoes or ignores the first single if it needs to.
///
/// All three calls return the gestures due at that moment, in order. Key auto-repeat (press while held) is ignored.
public struct TapePedalGestureReader: Sendable, Equatable {
    public var longSeconds: TimeInterval
    public var doubleSeconds: TimeInterval
    public var immediateSingle: Bool
    private var down = false
    private var pressedAt: TimeInterval = 0
    private var longSent = false
    private var secondPress = false
    private var releasedAt: TimeInterval?

    public init(immediateSingle: Bool = false, longSeconds: TimeInterval = 0.6, doubleSeconds: TimeInterval = 0.35) {
        self.immediateSingle = immediateSingle; self.longSeconds = longSeconds; self.doubleSeconds = doubleSeconds
    }

    public var isHeld: Bool { down }

    /// When the app should call `poll` next (nil: nothing is pending).
    public var nextDeadline: TimeInterval? {
        if down, !longSent, !secondPress { return pressedAt + longSeconds }
        if !down, let releasedAt { return releasedAt + doubleSeconds }
        return nil
    }

    public mutating func press(at time: TimeInterval) -> [TapePedalGesture] {
        var out = poll(at: time)
        guard !down else { return out }
        down = true; pressedAt = time; longSent = false
        if let released = releasedAt, time - released <= doubleSeconds {
            releasedAt = nil; secondPress = true
            out.append(.double)
        } else {
            releasedAt = nil; secondPress = false
            if immediateSingle { out.append(.single) }
        }
        return out
    }

    public mutating func release(at time: TimeInterval) -> [TapePedalGesture] {
        let out = poll(at: time)
        guard down else { return out }
        down = false
        if !longSent, !secondPress { releasedAt = time }
        secondPress = false
        return out
    }

    public mutating func poll(at time: TimeInterval) -> [TapePedalGesture] {
        var out: [TapePedalGesture] = []
        if down, !longSent, !secondPress, time - pressedAt >= longSeconds {
            longSent = true; out.append(.long)
        }
        if !down, let released = releasedAt, time - released > doubleSeconds {
            releasedAt = nil
            if !immediateSingle { out.append(.single) }
        }
        return out
    }

    public mutating func reset() { down = false; longSent = false; secondPress = false; releasedAt = nil }
}

/// A pedal: a key a Bluetooth page turner sends, or a MIDI control change.
public enum TapePedalInput: Codable, Hashable, Sendable {
    /// "space", "pageDown", "pageUp", "leftArrow", "rightArrow", "upArrow", "downArrow", "return", or one character.
    case key(String)
    /// channel 0…15, or -1 for any channel; controller 0…127.
    case midiCC(channel: Int, controller: Int)

    /// Single characters lower-cased, " " named "space", channels below 0 mean any.
    public var normalized: TapePedalInput {
        switch self {
        case .key(let name):
            if name == " " { return .key("space") }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return .key(trimmed.count == 1 ? trimmed.lowercased() : trimmed)
        case .midiCC(let channel, let controller):
            return .midiCC(channel: channel < 0 ? -1 : min(15, channel), controller: min(127, max(0, controller)))
        }
    }

    public var title: String {
        switch self {
        case .key(let name):
            switch name {
            case "space": return "Space"
            case "pageDown": return "Page down"
            case "pageUp": return "Page up"
            case "leftArrow": return "Left arrow"
            case "rightArrow": return "Right arrow"
            case "upArrow": return "Up arrow"
            case "downArrow": return "Down arrow"
            case "return": return "Return"
            default: return name.uppercased()
            }
        case .midiCC(let channel, let controller):
            return channel < 0 ? "MIDI CC \(controller)" : "MIDI CC \(controller), channel \(channel + 1)"
        }
    }
}

/// Which pedal does what.
public struct TapePedalMap: Codable, Equatable, Sendable {
    public struct Binding: Codable, Hashable, Sendable {
        public var input: TapePedalInput
        public var gesture: TapePedalGesture
        public var action: TapePedalAction
        public init(_ input: TapePedalInput, _ gesture: TapePedalGesture, _ action: TapePedalAction) {
            self.input = input.normalized; self.gesture = gesture; self.action = action
        }
    }
    public var bindings: [Binding]

    public init(bindings: [Binding] = TapePedalMap.defaultBindings) { self.bindings = bindings }

    /// Page turners: right / down / space is the main pedal (double press stops, hold clears); left / up undoes (hold
    /// brakes). MIDI footswitches CC 64–67 on any channel: main, undo, stop, next scene.
    public static let defaultBindings: [Binding] = {
        var result: [Binding] = []
        for key in ["space", "pageDown", "rightArrow", "downArrow"] {
            result += [Binding(.key(key), .single, .main), Binding(.key(key), .double, .stop), Binding(.key(key), .long, .clear)]
        }
        for key in ["pageUp", "leftArrow", "upArrow"] {
            result += [Binding(.key(key), .single, .undo), Binding(.key(key), .long, .brake)]
        }
        for (controller, action) in [(64, TapePedalAction.main), (65, .undo), (66, .stop), (67, .nextScene)] {
            result.append(Binding(.midiCC(channel: -1, controller: controller), .single, action))
        }
        return result
    }()

    /// A MIDI footswitch value: 64 and above is down, below 64 is up.
    public static func isPress(value: Int) -> Bool { value >= 64 }

    /// The action of a gesture on a pedal. An exact binding wins; a MIDI binding on any channel (-1) matches the rest.
    public func action(for input: TapePedalInput, gesture: TapePedalGesture) -> TapePedalAction? {
        let input = input.normalized
        if let exact = bindings.first(where: { $0.input == input && $0.gesture == gesture }) { return exact.action }
        if case .midiCC(_, let controller) = input {
            return bindings.first(where: { $0.input == .midiCC(channel: -1, controller: controller) && $0.gesture == gesture })?.action
        }
        return nil
    }

    /// Whether the pedal does anything on a double press (if not, its single can fire at once).
    public func hasDouble(_ input: TapePedalInput) -> Bool {
        let input = input.normalized
        if bindings.contains(where: { $0.input == input && $0.gesture == .double }) { return true }
        if case .midiCC(_, let controller) = input {
            return bindings.contains(where: { $0.input == .midiCC(channel: -1, controller: controller) && $0.gesture == .double })
        }
        return false
    }

    /// "Press the pedal you want": this gesture on this pedal now does `action`, and no other pedal does `action` with
    /// this gesture any more.
    public mutating func learn(_ input: TapePedalInput, gesture: TapePedalGesture, action: TapePedalAction) {
        let input = input.normalized
        bindings.removeAll { ($0.input == input && $0.gesture == gesture) || ($0.action == action && $0.gesture == gesture) }
        bindings.append(Binding(input, gesture, action))
    }

    public mutating func forget(_ input: TapePedalInput) {
        let input = input.normalized
        bindings.removeAll { $0.input == input }
    }

    public mutating func reset() { bindings = Self.defaultBindings }
}

// MARK: Journey

/// A slow automatic move from scene A to scene B (minutes, not seconds).
public struct TapeJourney: Codable, Equatable, Sendable {
    public enum Shape: String, Codable, CaseIterable, Sendable, Identifiable {
        /// A → B, then it stays on B.
        case once
        /// A → B → A once ("there and back"), then it stays on A.
        case there
        /// A → B → A → B … until stopped.
        case pingPong
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .once: "Once"
            case .there: "There and back"
            case .pingPong: "Back and forth"
            }
        }
    }
    public enum Curve: String, Codable, CaseIterable, Sendable, Identifiable {
        case linear, ease
        public var id: String { rawValue }
        public var title: String { self == .linear ? "Even" : "Gentle" }
    }

    /// Minutes for one way (0.25…30).
    public var minutes: Double
    public var shape: Shape
    public var curve: Curve

    public init(minutes: Double = 2, shape: Shape = .once, curve: Curve = .ease) {
        self.minutes = minutes; self.shape = shape; self.curve = curve
        self = clamped()
    }

    private enum CodingKeys: String, CodingKey { case minutes, shape, curve }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        minutes = (try? c.decodeIfPresent(Double.self, forKey: .minutes)) ?? 2
        shape = (try? c.decodeIfPresent(Shape.self, forKey: .shape)) ?? .once
        curve = (try? c.decodeIfPresent(Curve.self, forKey: .curve)) ?? .ease
        self = clamped()
    }

    public func clamped() -> TapeJourney {
        var journey = self
        journey.minutes = min(30, max(0.25, minutes.isFinite ? minutes : 2))
        return journey
    }

    /// Where between A (0) and B (1) the journey is after `seconds`, and whether it has ended.
    public func position(elapsed seconds: Double) -> (t: Double, finished: Bool) {
        let duration = clamped().minutes * 60
        let u = max(0, seconds.isFinite ? seconds : 0) / duration
        let raw: Double, finished: Bool
        switch shape {
        case .once:
            raw = min(1, u); finished = u >= 1
        case .there:
            raw = u >= 2 ? 0 : u <= 1 ? u : 2 - u; finished = u >= 2
        case .pingPong:
            let phase = u.truncatingRemainder(dividingBy: 2)
            raw = phase <= 1 ? phase : 2 - phase; finished = false
        }
        let t = curve == .ease ? raw * raw * (3 - 2 * raw) : raw
        return (min(1, max(0, t)), finished)
    }

    /// The tape at that moment of the journey.
    public func settings(from a: TapeSettings, to b: TapeSettings, elapsed seconds: Double) -> TapeSettings {
        TapeSettings.blend(a, b, position(elapsed: seconds).t)
    }
}

// MARK: Harmony

/// Head intervals that keep the phrase in the song's key.
public enum TapeHarmony {
    public static let major = [0, 2, 4, 5, 7, 9, 11]
    public static let naturalMinor = [0, 2, 3, 5, 7, 8, 10]

    /// The song's scale (a handpan tuning, a mode) or plain major / natural minor.
    public static func scaleIntervals(minor: Bool, scale: PitchSet?) -> [Int] {
        if let intervals = scale?.intervals, !intervals.isEmpty { return normalized(intervals) }
        return minor ? naturalMinor : major
    }

    /// Pitch classes 0…11, sorted, unique; an empty scale is chromatic (everything fits).
    static func normalized(_ scale: [Int]) -> [Int] {
        let classes = Set(scale.map { (($0 % 12) + 12) % 12 })
        return classes.isEmpty ? Array(0..<12) : classes.sorted()
    }

    /// The share of the scale's notes that land on scale notes again after moving by `semitones`.
    public static func fit(_ semitones: Int, scale: [Int]) -> Double {
        let notes = normalized(scale), set = Set(notes)
        let hits = notes.filter { set.contains((($0 + semitones) % 12 + 12) % 12) }.count
        return Double(hits) / Double(notes.count)
    }

    /// Intervals −24…24 that keep at least `minimumFit` of the phrase in key; always unison and octaves. Sorted.
    public static func safeIntervals(scale: [Int], minimumFit: Double = 0.85) -> [Int] {
        (-24...24).filter { $0 % 12 == 0 || fit($0, scale: scale) >= minimumFit - 1e-9 }
    }

    /// The nearest safe interval (a tie goes to the smaller jump).
    public static func snap(_ semitones: Int, scale: [Int]) -> Int {
        let target = min(24, max(-24, semitones))
        return safeIntervals(scale: scale).min { a, b in
            let da = abs(a - target), db = abs(b - target)
            return da != db ? da < db : abs(a) < abs(b)
        } ?? 0
    }

    /// Every head on a safe interval.
    public static func snapped(_ settings: TapeSettings, scale: [Int]) -> TapeSettings {
        var result = settings.clamped()
        for index in result.heads.indices { result.heads[index].semitones = snap(result.heads[index].semitones, scale: scale) }
        return result
    }
}

// MARK: Generator

extension TapeSettings {
    /// One small musical change (a window moves, a length, an interval, a direction, a pan, a filter, a head on or
    /// off, the space, the drift). `amount` 0…1 sets how big; the same seed gives the same change. Head 1 (index 0)
    /// never turns off and at least two heads stay on. With a scale, new intervals stay in key.
    public func mutated(seed: UInt64, amount: Double = 0.5, scale: [Int]? = nil) -> TapeSettings {
        var random = TapeRandom(seed: seed)
        var s = clamped()
        let size = 0.15 + 0.85 * min(1, max(0, amount.isFinite ? amount : 0.5))
        func swing(_ width: Double) -> Double { (random.unit() * 2 - 1) * width * size }
        var on = s.heads.indices.filter { s.heads[$0].on }
        // Fewer than two heads sound: the change is a head coming in.
        if on.count < 2 {
            if let index = s.heads.indices.first(where: { !s.heads[$0].on }) {
                s.heads[index].on = true
                s.heads[index].level = max(0.3, s.heads[index].level)
                on.append(index)
            }
            return s.clamped()
        }
        let pick = on.randomElement(using: &random)!
        let intervals = scale.map { TapeHarmony.safeIntervals(scale: $0) } ?? [-24, -12, -7, -5, 0, 5, 7, 12, 19, 24]
        switch random.next(below: 9) {
        case 0:
            var head = s.heads[pick]
            head.start = min(max(0, 1 - head.length), max(0, head.start + swing(0.2)))
            s.heads[pick] = head
        case 1:
            let ratios = [1, 0.75, 0.667, 0.618, 0.5, 0.382, 0.333, 0.25].filter { abs($0 - s.heads[pick].length) > 0.01 }
            let length = ratios.randomElement(using: &random) ?? 0.5
            s.heads[pick].length = length
            s.heads[pick].start = min(s.heads[pick].start, max(0, 1 - length))
        case 2:
            let reach = Int((12 + 12 * size).rounded())
            let choices = intervals.filter { abs($0) <= reach && $0 != s.heads[pick].semitones }
            if let semitones = choices.randomElement(using: &random) { s.heads[pick].semitones = semitones }
        case 3:
            let candidates = on.filter { $0 > 0 }
            if let index = candidates.randomElement(using: &random) { s.heads[index].reverse.toggle() }
            else { s.heads[pick].pan = min(1, max(-1, s.heads[pick].pan + swing(0.8))) }
        case 4:
            s.heads[pick].pan = min(1, max(-1, s.heads[pick].pan + swing(0.8)))
        case 5:
            s.heads[pick].filter = min(1, max(-1, s.heads[pick].filter + swing(0.35)))
        case 6:
            let index = 1 + random.next(below: s.heads.count - 1)
            if !s.heads[index].on {
                s.heads[index].on = true
                s.heads[index].level = max(0.25, s.heads[index].level)
            } else if on.count > 2 {
                s.heads[index].on = false
            } else if let off = s.heads.indices.first(where: { !s.heads[$0].on }) {
                s.heads[off].on = true
                s.heads[off].level = max(0.25, s.heads[off].level)
            } else {
                s.heads[pick].pan = min(1, max(-1, s.heads[pick].pan + swing(0.8)))
            }
        case 7:
            if random.next(below: 2) == 0 { s.space = min(1, max(0, s.space + swing(0.25))) }
            else { s.heads[pick].space = min(1, max(0, s.heads[pick].space + swing(0.3))) }
        default:
            s.drift = min(1, max(0, s.drift + swing(0.2)))
        }
        return s.clamped()
    }
}

/// "Play by itself": every few seconds one small change, for a set time.
public struct TapeGenerator: Codable, Equatable, Sendable {
    public var on: Bool
    /// How long it plays (1…60 minutes).
    public var minutes: Double
    /// Seconds between changes (4…60).
    public var everySeconds: Double
    /// How big each change is (0…1).
    public var amount: Double
    public var seed: UInt64

    public init(on: Bool = false, minutes: Double = 10, everySeconds: Double = 12, amount: Double = 0.4, seed: UInt64 = 1) {
        self.on = on; self.minutes = minutes; self.everySeconds = everySeconds; self.amount = amount; self.seed = seed
        self = clamped()
    }

    private enum CodingKeys: String, CodingKey { case on, minutes, everySeconds, amount, seed }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TapeGenerator()
        on = (try? c.decodeIfPresent(Bool.self, forKey: .on)) ?? d.on
        minutes = (try? c.decodeIfPresent(Double.self, forKey: .minutes)) ?? d.minutes
        everySeconds = (try? c.decodeIfPresent(Double.self, forKey: .everySeconds)) ?? d.everySeconds
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? d.amount
        seed = (try? c.decodeIfPresent(UInt64.self, forKey: .seed)) ?? d.seed
        self = clamped()
    }

    public func clamped() -> TapeGenerator {
        var g = self
        g.minutes = min(60, max(1, minutes.isFinite ? minutes : 10))
        g.everySeconds = min(60, max(4, everySeconds.isFinite ? everySeconds : 12))
        g.amount = min(1, max(0, amount.isFinite ? amount : 0.4))
        return g
    }

    /// Changes due after `elapsed` seconds (0 while off); stops counting when the time is up.
    public func step(elapsed: Double) -> Int {
        let g = clamped()
        guard on, elapsed.isFinite, elapsed > 0 else { return 0 }
        return Int(min(elapsed, g.minutes * 60) / g.everySeconds)
    }

    public func finished(elapsed: Double) -> Bool {
        on && elapsed.isFinite && elapsed >= clamped().minutes * 60
    }

    /// The seed of change number `step` (1-based).
    public func seed(step: Int) -> UInt64 { seed &+ UInt64(max(0, step)) &* 0x9E37_79B9_7F4A_7C15 }

    /// `base` after changes `from + 1 … to`.
    public func evolve(_ base: TapeSettings, from: Int = 0, to: Int, scale: [Int]? = nil) -> TapeSettings {
        var result = base
        guard to > from else { return result.clamped() }
        for step in (max(0, from) + 1)...max(1, to) { result = result.mutated(seed: seed(step: step), amount: amount, scale: scale) }
        return result
    }
}

// MARK: Claude assistant

/// Claude's knob changes for the tape. Every knob is optional: only what changes is given.
public struct TapePlan: Codable, Equatable, Sendable {
    public struct HeadChange: Codable, Equatable, Sendable {
        /// 0…3.
        public var index: Int
        public var on: Bool?
        public var start: Double?
        public var length: Double?
        public var semitones: Int?
        public var cents: Double?
        public var reverse: Bool?
        public var pan: Double?
        public var level: Double?
        public var filter: Double?
        public var space: Double?
        /// clean, warm, crush or grains.
        public var character: String?
        public var amount: Double?
        public var feed: Double?
        public var nudge: Int?
        public var walk: Int?
        public init(index: Int, on: Bool? = nil, start: Double? = nil, length: Double? = nil, semitones: Int? = nil, cents: Double? = nil,
                    reverse: Bool? = nil, pan: Double? = nil, level: Double? = nil, filter: Double? = nil, space: Double? = nil,
                    character: String? = nil, amount: Double? = nil, feed: Double? = nil, nudge: Int? = nil, walk: Int? = nil) {
            self.index = index; self.on = on; self.start = start; self.length = length; self.semitones = semitones; self.cents = cents
            self.reverse = reverse; self.pan = pan; self.level = level; self.filter = filter; self.space = space
            self.character = character; self.amount = amount; self.feed = feed; self.nudge = nudge; self.walk = walk
        }
        public var isEmpty: Bool {
            on == nil && start == nil && length == nil && semitones == nil && cents == nil && reverse == nil && pan == nil
                && level == nil && filter == nil && space == nil && character == nil && amount == nil && feed == nil
                && nudge == nil && walk == nil
        }
    }
    public struct GlobalChange: Codable, Equatable, Sendable {
        public var inertia: Double?
        public var feedback: Double?
        public var drift: Double?
        public var wow: Double?
        public var age: Double?
        public var space: Double?
        public var varispeed: Double?
        public var decay: Double?
        public var shimmer: Double?
        public init(inertia: Double? = nil, feedback: Double? = nil, drift: Double? = nil, wow: Double? = nil, age: Double? = nil,
                    space: Double? = nil, varispeed: Double? = nil, decay: Double? = nil, shimmer: Double? = nil) {
            self.inertia = inertia; self.feedback = feedback; self.drift = drift; self.wow = wow; self.age = age
            self.space = space; self.varispeed = varispeed; self.decay = decay; self.shimmer = shimmer
        }
        public var isEmpty: Bool {
            inertia == nil && feedback == nil && drift == nil && wow == nil && age == nil && space == nil && varispeed == nil
                && decay == nil && shimmer == nil
        }
    }
    public var summary: String
    public var heads: [HeadChange]
    public var global: GlobalChange?
    public init(summary: String, heads: [HeadChange] = [], global: GlobalChange? = nil) {
        self.summary = summary; self.heads = heads; self.global = global
    }
}

/// The tape after Claude's (or the offline rules') changes.
public struct TapeAdvice: Equatable, Sendable {
    public var settings: TapeSettings
    public var summary: String
    /// Short lines: "Head 3: octave down, reversed".
    public var changes: [String]
    public init(settings: TapeSettings, summary: String, changes: [String]) {
        self.settings = settings; self.summary = summary; self.changes = changes
    }
}

/// 72 · "Make it darker", "more Basinski": Claude as a tape-music sound designer changes a few knobs, in key.
public enum TapeTask: ClaudeTask {
    public struct Input: Sendable {
        public var request: String
        public var settings: TapeSettings
        public var bpm: Double
        public var keyName: String
        /// Semitones above the key root.
        public var scale: [Int]
        public var language: String
        public init(request: String, settings: TapeSettings, bpm: Double = 90, keyName: String = "D minor",
                    scale: [Int] = TapeHarmony.naturalMinor, language: String = "en") {
            self.request = request; self.settings = settings; self.bpm = bpm; self.keyName = keyName; self.scale = scale
            self.language = language
        }
    }
    public typealias Plan = TapePlan
    public typealias Output = TapeAdvice

    public static let profile = ClaudeTaskProfile(id: "tape", tier: .light, maxTokens: 3000, scopes: [.music], usesPrimer: false)

    public static let instructions = """
    TASK: SOUND DESIGN FOR A TAPE LOOP
    You are a tape-music sound designer in the tradition of Steve Reich, Brian Eno, William Basinski, Robert Fripp, \
    Jon Hassell and Grouper, and you know ambient handpan playing well. A musician has recorded one phrase onto a loop \
    of "tape" that four heads read at once. Change the knobs so the tape sounds the way they ask.

    HEADS (index 0–3; head 0 is the main one and normally stays on)
    - on: whether the head sounds.
    - start, length: the head's window inside the loop as fractions of it (start 0–0.95, length 0.02–1). Windows of \
    different lengths never line up the same way twice (Eno).
    - semitones: musical speed, −24…24 (12 = an octave up and twice as fast). Use only the intervals listed as in key.
    - cents: fine speed, −50…50. Two heads a few cents apart (2–8) drift out of phase and back (Reich).
    - reverse: plays the window backwards.
    - pan: −1 left … 1 right. level: 0…1.
    - filter: −1…1; below 0 a low-pass closes (darker), above 0 a high-pass opens (thinner, brighter); 0 is flat.
    - space: 0…1, the head's send to the reverb.
    - character: clean, warm (tape saturation), crush (fewer bits, broken sampler) or grains (a cloud of short grains \
    from the window); amount: 0…1, how much of it.
    - feed: 0…0.9, how much of the head is written back onto the tape: a tape echo that repeats and changes each pass.
    - nudge: 0…15 sixteenth notes late. walk: 0…16, every this many passes the head moves one more sixteenth later \
    (Clapping Music style step phasing); 0 = never.

    WHOLE TAPE
    - inertia: 0…4 seconds a speed change glides. feedback: 0…0.98 how much of the old pass stays under an overdub.
    - drift: 0…1 heads wander in pitch and pan. wow: 0…1 tape wobble. age: 0…1 old tape: warmer, hiss, soft peaks.
    - space: 0…1 reverb level. varispeed: −12…12 semitones for the whole tape. decay: 0…1 how fast the loop forgets \
    on each pass (Basinski, Frippertronics). shimmer: 0…1 octaves rising inside the reverb.

    RULES
    - Keep changes musical and small: change only the knobs the request needs (usually 2–8), leave out every knob you \
    do not change. Never change a knob to the value it already has.
    - Stay in key: semitones only from the list given. Keep the main head recognisable.
    - summary: one or two sentences in the musician's language saying what you changed and why it sounds that way.
    """

    /// Optional knobs are left out when unchanged; the head index, the summary, the head list and the global object
    /// are always present.
    static func object(_ properties: [String: JSONValue], required: [String]) -> JSONValue {
        .object(["type": .string("object"), "properties": .object(properties),
                 "required": .array(required.sorted().map(JSONValue.string)), "additionalProperties": .bool(false)])
    }

    public static var schema: JSONValue {
        let head = object([
            "index": Schema.int("Head 0–3"),
            "on": Schema.bool(), "start": Schema.number("0–0.95"), "length": Schema.number("0.02–1"),
            "semitones": Schema.int("An interval from the in-key list"), "cents": Schema.number("−50…50"),
            "reverse": Schema.bool(), "pan": Schema.number("−1…1"), "level": Schema.number("0…1"),
            "filter": Schema.number("−1…1"), "space": Schema.number("0…1"),
            "character": Schema.oneOf(TapeCharacter.allCases.map(\.rawValue)), "amount": Schema.number("0…1"),
            "feed": Schema.number("0…0.9"), "nudge": Schema.int("0–15 sixteenths"), "walk": Schema.int("0–16 passes"),
        ], required: ["index"])
        let global = object([
            "inertia": Schema.number("0…4 s"), "feedback": Schema.number("0…0.98"), "drift": Schema.number("0…1"),
            "wow": Schema.number("0…1"), "age": Schema.number("0…1"), "space": Schema.number("0…1"),
            "varispeed": Schema.number("−12…12"), "decay": Schema.number("0…1"), "shimmer": Schema.number("0…1"),
        ], required: [])
        return object([
            "summary": Schema.string("One or two sentences in the musician's language"),
            "heads": Schema.array(head),
            "global": global,
        ], required: ["summary", "heads", "global"])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        var lines = [ClaudePipeline.header(task: "change the tape loop's sound", language: input.language, variation: 0)]
        lines.append("Request: " + String(input.request.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)))
        lines.append("Tempo: \(Int(input.bpm.rounded())) BPM. Key: \(input.keyName).")
        lines.append("Scale (semitones above the root): " + TapeHarmony.normalized(input.scale).map(String.init).joined(separator: " "))
        lines.append("Intervals in key (semitones): " + TapeHarmony.safeIntervals(scale: input.scale).map(String.init).joined(separator: " "))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(data: try encoder.encode(input.settings.clamped()), encoding: .utf8) ?? "{}"
        lines.append("Tape now: " + json)
        return [.text(lines.joined(separator: "\n"))]
    }

    // MARK: Offline rules

    private struct Rule: Sendable {
        var label: String
        var stems: [String]
        var apply: @Sendable (inout TapeSettings, inout Set<Int>) -> Void
    }

    private static func unit(_ x: Double) -> Double { min(1, max(0, x)) }
    private static func signed(_ x: Double) -> Double { min(1, max(-1, x)) }
    private static func each(_ s: inout TapeSettings, _ body: (inout TapeHead) -> Void) {
        for i in s.heads.indices where s.heads[i].on { body(&s.heads[i]) }
    }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    /// A word matches a stem exactly, or contains it when the stem has 4 letters or more.
    static func matches(_ tokens: [String], _ stems: [String]) -> Bool {
        tokens.contains { token in stems.contains { token == $0 || ($0.count >= 4 && token.contains($0)) } }
    }

    /// A head for a new voice: an unused one (not head 0, not one taken by another rule), else the last.
    static func freeHead(_ s: TapeSettings, _ taken: inout Set<Int>) -> Int {
        let index = (1..<s.heads.count).first { !s.heads[$0].on && !taken.contains($0) }
            ?? (1..<s.heads.count).reversed().first { !taken.contains($0) } ?? s.heads.count - 1
        taken.insert(index)
        return index
    }

    private static let rules: [Rule] = {
        return [
            Rule(label: "darker", stems: ["dark", "darker", "темн", "мрачн", "glum", "gloom"]) { s, taken in
                each(&s) { $0.filter = signed($0.filter - 0.3) }
                let i = freeHead(s, &taken)
                s.heads[i].on = true; s.heads[i].semitones = -12; s.heads[i].level = 0.45; s.heads[i].filter = -0.45
                s.age = unit(s.age + 0.25)
            },
            Rule(label: "brighter", stems: ["bright", "светл", "ярче", "ярко"]) { s, _ in
                each(&s) { $0.filter = signed($0.filter + 0.3) }
                s.age = unit(s.age - 0.25)
            },
            Rule(label: "wider", stems: ["wide", "wider", "шире", "широк", "stereo", "стерео"]) { s, _ in
                for i in s.heads.indices where s.heads[i].on {
                    let side: Double = s.heads[i].pan == 0 ? (i % 2 == 0 ? -1 : 1) : (s.heads[i].pan < 0 ? -1 : 1)
                    s.heads[i].pan = side * min(1, abs(s.heads[i].pan) + (i == 0 ? 0.2 : 0.35))
                }
            },
            Rule(label: "more space", stems: ["space", "spacious", "air", "airy", "пространств", "воздух", "простор", "reverb", "реверб"]) { s, _ in
                s.space = unit(s.space + 0.25)
                each(&s) { $0.space = unit($0.space + 0.2) }
            },
            Rule(label: "drier", stems: ["dry", "drier", "dryer", "суше", "сухо", "сухой", "сухим"]) { s, _ in
                s.space = unit(s.space - 0.25); s.shimmer = 0
                each(&s) { $0.space = unit($0.space - 0.2) }
            },
            Rule(label: "slower", stems: ["slow", "медленн", "медлен"]) { s, _ in
                s.varispeed = max(-12, s.varispeed - 5); s.inertia = min(4, s.inertia + 1)
            },
            Rule(label: "faster", stems: ["fast", "quick", "быстр"]) { s, _ in
                s.varispeed = min(12, s.varispeed + 5); s.inertia = max(0, s.inertia - 0.5)
            },
            Rule(label: "calmer", stems: ["calm", "gentle", "peace", "спокойн", "мягч", "нежн"]) { s, _ in
                s.drift = unit(s.drift - 0.2); s.wow = unit(s.wow - 0.2); s.inertia = min(4, s.inertia + 0.8)
                each(&s) { if $0.semitones > 0 { $0.level = unit($0.level - 0.1) }; if $0.character == .crush { $0.character = .clean } }
            },
            Rule(label: "chaos", stems: ["chaos", "chaotic", "crazy", "wild", "madness", "хаос", "безум", "дико", "дикий"]) { s, taken in
                s.drift = unit(s.drift + 0.4); s.wow = unit(s.wow + 0.3)
                let i = freeHead(s, &taken)
                s.heads[i].on = true; s.heads[i].character = .grains; s.heads[i].amount = 0.75
                s.heads[i].level = max(0.3, s.heads[i].level)
            },
            Rule(label: "disintegration", stems: ["basinski", "басинск", "распад", "disintegrat", "crumbl", "рассып"]) { s, _ in
                s.decay = max(s.decay, 0.2); s.age = unit(s.age + 0.4); s.wow = unit(s.wow + 0.2)
                s.heads[0].character = .warm; s.heads[0].amount = max(0.5, s.heads[0].amount)
            },
            Rule(label: "phasing", stems: ["reich", "райх", "phasing", "phase", "фейзинг", "фазинг", "фаз"]) { s, taken in
                taken.insert(1); taken.insert(2)
                s.heads[0].pan = -0.6
                s.heads[1] = TapeHead(start: s.heads[0].start, length: s.heads[0].length, semitones: s.heads[0].semitones,
                                      cents: s.heads[0].cents + 4, pan: 0.6, level: s.heads[0].level, space: s.heads[0].space)
                s.heads[2].on = true; s.heads[2].start = s.heads[0].start; s.heads[2].length = s.heads[0].length
                s.heads[2].semitones = s.heads[0].semitones; s.heads[2].walk = 4; s.heads[2].pan = 0
                s.heads[2].level = max(0.4, min(0.6, s.heads[2].level))
                s.inertia = max(s.inertia, 1.2)
            },
            Rule(label: "Eno loops", stems: ["eno", "эно", "ино"]) { s, taken in
                let starts = [0, 0.1, 0.3, 0.5], lengths = [1, 0.77, 0.61, 0.43]
                for i in s.heads.indices {
                    taken.insert(i)
                    s.heads[i].on = true; s.heads[i].start = starts[i]; s.heads[i].length = lengths[i]
                    if i > 0 { s.heads[i].level = min(s.heads[i].level, 0.6) }
                }
                s.feedback = max(s.feedback, 0.85); s.space = unit(s.space + 0.15)
            },
            Rule(label: "Fripp reels", stems: ["fripp", "фрипп", "frippertronic"]) { s, _ in
                s.feedback = 0.95; s.decay = max(s.decay, 0.12)
                s.heads[1].on = true; s.heads[1].start = 0; s.heads[1].length = 1; s.heads[1].cents = -3
                s.heads[1].pan = 0.5; s.heads[0].pan = -0.5
            },
            Rule(label: "shimmer", stems: ["shimmer", "шиммер", "angel", "ангел", "halo", "ореол", "heaven", "небесн"]) { s, taken in
                s.shimmer = unit(s.shimmer + 0.4); s.space = unit(s.space + 0.2)
                let i = freeHead(s, &taken)
                s.heads[i].on = true; s.heads[i].semitones = 12; s.heads[i].level = 0.3; s.heads[i].filter = 0.3; s.heads[i].space = 0.9
            },
            Rule(label: "echo", stems: ["echo", "echoes", "delay", "эхо", "эха", "дилей"]) { s, _ in
                s.heads[1].on = true; s.heads[1].feed = 0.4; s.heads[1].nudge = 3; s.heads[1].level = max(0.35, s.heads[1].level)
                s.heads[2].on = true; s.heads[2].feed = 0.3; s.heads[2].nudge = 6; s.heads[2].level = max(0.3, s.heads[2].level)
            },
            Rule(label: "grains", stems: ["grain", "grains", "grainy", "cloud", "зерн", "облак", "гранул"]) { s, taken in
                var any = false
                for i in 1..<s.heads.count where s.heads[i].on { s.heads[i].character = .grains; s.heads[i].amount = 0.6; any = true }
                if !any {
                    let i = freeHead(s, &taken)
                    s.heads[i].on = true; s.heads[i].character = .grains; s.heads[i].amount = 0.6; s.heads[i].level = max(0.35, s.heads[i].level)
                }
            },
            Rule(label: "reversed", stems: ["reverse", "reversed", "backward", "backwards", "задом", "наоборот", "реверс"]) { s, taken in
                let i = (1..<s.heads.count).first { s.heads[$0].on && !s.heads[$0].reverse && !taken.contains($0) } ?? freeHead(s, &taken)
                taken.insert(i)
                s.heads[i].on = true; s.heads[i].reverse = true; s.heads[i].level = max(0.3, s.heads[i].level)
            },
            Rule(label: "quieter", stems: ["quiet", "quieter", "soft", "softer", "тише", "тихо"]) { s, _ in
                each(&s) { $0.level = unit($0.level - 0.15) }
            },
            Rule(label: "louder", stems: ["loud", "louder", "громче", "громк"]) { s, _ in
                each(&s) { $0.level = unit($0.level + 0.15) }
            },
        ]
    }()

    /// Words understood on the iPhone (Russian and English), several at once; nil if none is recognised.
    public static func offlinePlan(_ input: Input) -> TapePlan? {
        let words = tokens(input.request)
        let before = input.settings.clamped()
        var s = before, taken = Set<Int>(), labels: [String] = []
        for rule in rules where matches(words, rule.stems) {
            // "less space" is drier, not more space.
            if rule.label == "more space", words.contains(where: { ["less", "меньше"].contains($0) }) {
                s.space = max(0, s.space - 0.25); labels.append("less space"); continue
            }
            rule.apply(&s, &taken); labels.append(rule.label)
        }
        // Octaves: "octave up", "октава вверх", "выше"…
        let octave = words.contains { $0.hasPrefix("octave") || $0.hasPrefix("октав") }
        let up = words.contains { ["up", "higher", "вверх", "выше", "наверх"].contains($0) }
        let down = words.contains { ["down", "lower", "вниз", "ниже"].contains($0) }
        if (octave || words.contains("higher") || words.contains("выше")) && up {
            let i = freeHead(s, &taken)
            s.heads[i].on = true; s.heads[i].semitones = 12; s.heads[i].level = 0.35; s.heads[i].filter = 0.2
            labels.append("octave up")
        }
        if (octave || words.contains("lower") || words.contains("ниже")) && down {
            let i = freeHead(s, &taken)
            s.heads[i].on = true; s.heads[i].semitones = -12; s.heads[i].level = 0.45; s.heads[i].filter = -0.3
            labels.append("octave down")
        }
        guard !labels.isEmpty else { return nil }
        let plan = diff(from: before, to: s.clamped(), summary: "Understood on this iPhone: " + labels.joined(separator: ", ") + ".")
        return plan.heads.isEmpty && (plan.global?.isEmpty ?? true) ? nil : plan
    }

    /// The plan that turns `a` into `b` (only what differs).
    public static func diff(from a: TapeSettings, to b: TapeSettings, summary: String) -> TapePlan {
        let a = a.clamped(), b = b.clamped()
        func changed(_ x: Double, _ y: Double) -> Double? { abs(x - y) > 1e-9 ? y : nil }
        func changed<T: Equatable>(_ x: T, _ y: T) -> T? { x != y ? y : nil }
        var heads: [TapePlan.HeadChange] = []
        for i in a.heads.indices {
            let x = a.heads[i], y = b.heads[i]
            let change = TapePlan.HeadChange(index: i, on: changed(x.on, y.on), start: changed(x.start, y.start), length: changed(x.length, y.length),
                                             semitones: changed(x.semitones, y.semitones), cents: changed(x.cents, y.cents),
                                             reverse: changed(x.reverse, y.reverse), pan: changed(x.pan, y.pan), level: changed(x.level, y.level),
                                             filter: changed(x.filter, y.filter), space: changed(x.space, y.space),
                                             character: changed(x.character, y.character)?.rawValue, amount: changed(x.amount, y.amount),
                                             feed: changed(x.feed, y.feed), nudge: changed(x.nudge, y.nudge), walk: changed(x.walk, y.walk))
            if !change.isEmpty { heads.append(change) }
        }
        let global = TapePlan.GlobalChange(inertia: changed(a.inertia, b.inertia), feedback: changed(a.feedback, b.feedback),
                                           drift: changed(a.drift, b.drift), wow: changed(a.wow, b.wow), age: changed(a.age, b.age),
                                           space: changed(a.space, b.space), varispeed: changed(a.varispeed, b.varispeed),
                                           decay: changed(a.decay, b.decay), shimmer: changed(a.shimmer, b.shimmer))
        return TapePlan(summary: summary, heads: heads, global: global.isEmpty ? nil : global)
    }

    public static func fixturePlan(_ input: Input) -> TapePlan {
        TapePlan(summary: "Fixture: an octave below on head 2 and a little more space.",
                 heads: [.init(index: 1, on: true, semitones: -12, pan: -0.5, level: 0.45, filter: -0.3)],
                 global: .init(space: min(1, input.settings.clamped().space + 0.15)))
    }

    public static func result(_ plan: TapePlan, input: Input) throws -> ClaudeTaskResult<TapeAdvice> {
        let before = input.settings.clamped()
        var after = before, repairs: [String] = [], touched = false
        for change in plan.heads.prefix(16) {
            guard after.heads.indices.contains(change.index) else {
                repairs.append(String(format: NSLocalizedString("A change for head %d was left out: the tape has 4 heads.", comment: "AI repair"), change.index + 1))
                continue
            }
            var head = after.heads[change.index]
            if let v = change.on { head.on = v; touched = true }
            if let v = change.start { head.start = v; touched = true }
            if let v = change.length { head.length = v; touched = true }
            if let v = change.semitones {
                let snapped = TapeHarmony.snap(v, scale: input.scale)
                if snapped != v {
                    repairs.append(String(format: NSLocalizedString("Head %d: %+d semitones became %+d to stay in key.", comment: "AI repair"), change.index + 1, v, snapped))
                }
                head.semitones = snapped; touched = true
            }
            if let v = change.cents { head.cents = v; touched = true }
            if let v = change.reverse { head.reverse = v; touched = true }
            if let v = change.pan { head.pan = v; touched = true }
            if let v = change.level { head.level = v; touched = true }
            if let v = change.filter { head.filter = v; touched = true }
            if let v = change.space { head.space = v; touched = true }
            if let v = change.character {
                if let character = TapeCharacter(rawValue: v.lowercased().trimmingCharacters(in: .whitespaces)) { head.character = character; touched = true }
                else { repairs.append(String(format: NSLocalizedString("An unknown character “%@” was left out.", comment: "AI repair"), String(v.prefix(24)))) }
            }
            if let v = change.amount { head.amount = v; touched = true }
            if let v = change.feed { head.feed = v; touched = true }
            if let v = change.nudge { head.nudge = v; touched = true }
            if let v = change.walk { head.walk = v; touched = true }
            after.heads[change.index] = head
        }
        if let g = plan.global {
            if let v = g.inertia { after.inertia = v; touched = true }
            if let v = g.feedback { after.feedback = v; touched = true }
            if let v = g.drift { after.drift = v; touched = true }
            if let v = g.wow { after.wow = v; touched = true }
            if let v = g.age { after.age = v; touched = true }
            if let v = g.space { after.space = v; touched = true }
            if let v = g.varispeed { after.varispeed = v; touched = true }
            if let v = g.decay { after.decay = v; touched = true }
            if let v = g.shimmer { after.shimmer = v; touched = true }
        }
        guard touched else { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no tape change", comment: "AI composer")) }
        let clamped = after.clamped()
        if clamped != after { repairs.append(NSLocalizedString("Some knobs were moved into their range.", comment: "AI repair")) }
        let summary = String(plan.summary.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        let advice = TapeAdvice(settings: clamped, summary: summary, changes: describe(from: before, to: clamped))
        return ClaudeTaskResult(output: advice, explanation: summary, repairs: repairs, baseRevision: 0)
    }

    /// Short lines for what changed: "Head 3: octave down, reversed", "Tape: more decay, warmer".
    public static func describe(from a: TapeSettings, to b: TapeSettings) -> [String] {
        let a = a.clamped(), b = b.clamped()
        func moved(_ x: Double, _ y: Double) -> Bool { abs(x - y) > 0.005 }
        var lines: [String] = []
        for i in a.heads.indices {
            let x = a.heads[i], y = b.heads[i]
            var parts: [String] = []
            if x.on != y.on { parts.append(y.on ? "on" : "off") }
            if x.semitones != y.semitones { parts.append(y.intervalName.lowercased()) }
            if moved(x.cents, y.cents) { parts.append(String(format: "%+.0f cents", y.cents)) }
            if x.reverse != y.reverse { parts.append(y.reverse ? "reversed" : "forward") }
            if moved(x.start, y.start) || moved(x.length, y.length) { parts.append(String(format: "window %.2f–%.2f", y.start, min(1, y.start + y.length))) }
            if moved(x.pan, y.pan) { parts.append(abs(y.pan) < 0.05 ? "centre" : String(format: "pan %.0f%% %@", abs(y.pan) * 100, y.pan < 0 ? "L" : "R")) }
            if moved(x.level, y.level) { parts.append(y.level > x.level ? "louder" : "quieter") }
            if moved(x.filter, y.filter) { parts.append(y.filter < x.filter ? "darker" : "brighter") }
            if moved(x.space, y.space) { parts.append(y.space > x.space ? "more space" : "less space") }
            if x.character != y.character { parts.append(y.character.title.lowercased()) }
            else if moved(x.amount, y.amount) { parts.append(y.amount > x.amount ? "more \(y.character.title.lowercased())" : "less \(y.character.title.lowercased())") }
            if moved(x.feed, y.feed) { parts.append(y.feed > 0 ? String(format: "echo %.0f%%", y.feed * 100) : "no echo") }
            if x.nudge != y.nudge { parts.append(y.nudge == 0 ? "on the beat" : "\(y.nudge)/16 late") }
            if x.walk != y.walk { parts.append(y.walk == 0 ? "stays put" : "walks every \(y.walk) passes") }
            if !parts.isEmpty { lines.append("Head \(i + 1): " + parts.joined(separator: ", ")) }
        }
        var tape: [String] = []
        if moved(a.inertia, b.inertia) { tape.append(b.inertia > a.inertia ? "slower glide" : "quicker glide") }
        if moved(a.feedback, b.feedback) { tape.append(b.feedback > a.feedback ? "longer layers" : "shorter layers") }
        if moved(a.drift, b.drift) { tape.append(b.drift > a.drift ? "more drift" : "less drift") }
        if moved(a.wow, b.wow) { tape.append(b.wow > a.wow ? "more wobble" : "less wobble") }
        if moved(a.age, b.age) { tape.append(b.age > a.age ? "older" : "newer") }
        if moved(a.space, b.space) { tape.append(b.space > a.space ? "more space" : "less space") }
        if moved(a.varispeed, b.varispeed) { tape.append(String(format: "varispeed %+.0f", b.varispeed)) }
        if moved(a.decay, b.decay) { tape.append(b.decay > a.decay ? "fades faster" : "fades slower") }
        if moved(a.shimmer, b.shimmer) { tape.append(b.shimmer > a.shimmer ? "more shimmer" : "less shimmer") }
        if !tape.isEmpty { lines.append("Tape: " + tape.joined(separator: ", ")) }
        return lines
    }
}

// MARK: Preset links

/// A preset the musician saved.
public struct TapeUserPreset: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var settings: TapeSettings
    public var created: Date

    public init(id: UUID = UUID(), name: String, settings: TapeSettings, created: Date = Date()) {
        self.id = id; self.name = name; self.settings = settings; self.created = created
    }

    private enum CodingKeys: String, CodingKey { case id, name, settings, created }
    /// Presets saved before 72 have no date.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Tape"
        settings = try c.decode(TapeSettings.self, forKey: .settings)
        created = (try? c.decodeIfPresent(Date.self, forKey: .created)) ?? Date(timeIntervalSinceReferenceDate: 0)
    }
}

/// A preset as a short code and a `lagrilla://tape?p=…` link. The code is base64url (no padding) of compact JSON
/// (knobs at their default are left out) followed by a 4-byte checksum, so a damaged link is refused.
public enum TapePresetCode {
    public static let maximumCodeLength = 8192
    public static let maximumNameLength = 40

    private struct Payload: Codable {
        var n: String?
        var s: TapeSettings
    }

    static func checksum(_ bytes: Data) -> [UInt8] {
        var hash: UInt32 = 0x811C_9DC5
        for byte in bytes { hash = (hash ^ UInt32(byte)) &* 0x0100_0193 }
        return [UInt8(hash >> 24), UInt8(hash >> 16 & 0xFF), UInt8(hash >> 8 & 0xFF), UInt8(hash & 0xFF)]
    }

    /// Removes every key whose value is the default (decoders fill them back in).
    static func compact(_ settings: TapeSettings) -> Any {
        let encoder = JSONEncoder()
        func object<T: Encodable>(_ value: T) -> [String: Any] {
            (try? encoder.encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        func strip(_ value: [String: Any], defaults: [String: Any]) -> [String: Any] {
            value.filter { key, v in
                guard let d = defaults[key] else { return true }
                let x = try? JSONSerialization.data(withJSONObject: [v], options: [.sortedKeys])
                let y = try? JSONSerialization.data(withJSONObject: [d], options: [.sortedKeys])
                return x == nil || x != y
            }
        }
        let headDefaults = object(TapeHead())
        var dict = strip(object(settings.clamped()), defaults: object(TapeSettings(heads: [])))
        dict["heads"] = settings.clamped().heads.map { strip(object($0), defaults: headDefaults) }
        return dict
    }

    public static func encode(_ settings: TapeSettings, name: String) -> String {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNameLength))
        let object: [String: Any] = ["n": trimmed, "s": compact(settings)]
        guard let json = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "" }
        let bytes = json + Data(checksum(json))
        return bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The name and the (clamped) tape, or nil for a damaged, foreign or oversized code.
    public static func decode(_ code: String) -> (name: String, settings: TapeSettings)? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximumCodeLength else { return nil }
        var base64 = trimmed.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 = base64.replacingOccurrences(of: "=", with: "")
        guard base64.count % 4 != 1 else { return nil }
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let bytes = Data(base64Encoded: base64), bytes.count > 4 else { return nil }
        let json = bytes.prefix(bytes.count - 4)
        guard Array(bytes.suffix(4)) == checksum(Data(json)),
              let payload = try? JSONDecoder().decode(Payload.self, from: Data(json)) else { return nil }
        let name = String((payload.n ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNameLength))
        return (name.isEmpty ? "Shared tape" : name, payload.s.clamped())
    }

    public static func link(_ settings: TapeSettings, name: String) -> URL {
        URL(string: "lagrilla://tape?p=" + encode(settings, name: name))!
    }

    /// A `lagrilla://tape?p=…` link (nil for any other link).
    public static func parse(_ url: URL) -> (name: String, settings: TapeSettings)? {
        guard url.scheme?.lowercased() == "lagrilla", url.host?.lowercased() == "tape",
              let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "p" })?.value
        else { return nil }
        return decode(code)
    }
}

/// Presets made with handpan players in mind (a D Kurd in a quiet room), using every knob.
public enum TapeArtistPresets {
    private static let made = Date(timeIntervalSince1970: 1_796_000_000)
    private static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "7A9E7200-0000-4000-8000-%012d", n))! }

    public static let handpan: [TapeUserPreset] = [
        TapeUserPreset(id: id(1), name: "Handpan: Slow bloom", settings: TapeSettings(heads: [
            TapeHead(level: 0.75, space: 0.35, character: .warm, amount: 0.3),
            TapeHead(start: 0.1, length: 0.77, semitones: 12, pan: -0.6, level: 0.3, filter: 0.25, space: 0.8),
            TapeHead(start: 0.3, length: 0.61, semitones: -12, pan: 0.5, level: 0.4, filter: -0.45, space: 0.5, character: .warm, amount: 0.4),
            TapeHead(start: 0.5, length: 0.43, semitones: 7, reverse: true, pan: 0.8, level: 0.25, filter: 0.1, space: 0.9, character: .grains, amount: 0.4),
        ], inertia: 2.5, feedback: 0.88, bars: 4, drift: 0.3, wow: 0.1, age: 0.15, space: 0.6, decay: 0.05, shimmer: 0.25), created: made),
        TapeUserPreset(id: id(2), name: "Handpan: Ding and octaves", settings: TapeSettings(heads: [
            TapeHead(level: 0.8, space: 0.3),
            TapeHead(semitones: -12, pan: -0.4, level: 0.5, filter: -0.35, space: 0.35, character: .warm, amount: 0.5),
            TapeHead(semitones: 12, pan: 0.5, level: 0.3, filter: 0.25, space: 0.7, nudge: 2),
            TapeHead(start: 0.5, length: 0.5, semitones: 24, reverse: true, level: 0.15, filter: 0.5, space: 1, character: .grains, amount: 0.3),
        ], inertia: 1.2, feedback: 0.82, drift: 0.15, space: 0.5, shimmer: 0.3), created: made),
        TapeUserPreset(id: id(3), name: "Handpan: Rain on the ring", settings: TapeSettings(heads: [
            TapeHead(level: 0.5, space: 0.3),
            TapeHead(start: 0.05, length: 0.4, semitones: 12, pan: -0.85, level: 0.4, filter: 0.2, space: 0.7, character: .grains, amount: 0.85),
            TapeHead(start: 0.45, length: 0.35, semitones: 7, pan: 0.85, level: 0.4, filter: 0.1, space: 0.7, character: .grains, amount: 0.7, nudge: 3),
            TapeHead(start: 0.7, length: 0.25, semitones: 12, reverse: true, level: 0.2, filter: 0.4, space: 0.9, character: .crush, amount: 0.25, feed: 0.2),
        ], inertia: 1.5, feedback: 0.85, drift: 0.35, wow: 0.05, space: 0.65, shimmer: 0.15), created: made),
        TapeUserPreset(id: id(4), name: "Handpan: Desert phasing", settings: TapeSettings(heads: [
            TapeHead(pan: -0.6, level: 0.75, space: 0.25),
            TapeHead(cents: 5, pan: 0.6, level: 0.75, space: 0.25, walk: 4),
            TapeHead(start: 0.25, length: 0.5, semitones: -12, level: 0.35, filter: -0.5, space: 0.3, character: .warm, amount: 0.5, nudge: 4),
            TapeHead(start: 0.2, length: 0.66, semitones: 7, cents: -3, pan: 0.3, level: 0.25, filter: -0.1, space: 0.6, feed: 0.25, nudge: 6),
        ], inertia: 1.8, feedback: 0.8, bars: 4, drift: 0.2, wow: 0.15, age: 0.2, space: 0.4, decay: 0.03), created: made),
        TapeUserPreset(id: id(5), name: "Handpan: Night cassette", settings: TapeSettings(heads: [
            TapeHead(level: 0.75, filter: -0.3, space: 0.3, character: .warm, amount: 0.6),
            TapeHead(semitones: -12, pan: -0.5, level: 0.45, filter: -0.55, space: 0.3, character: .warm, amount: 0.5, feed: 0.2, nudge: 3),
            TapeHead(start: 0.3, length: 0.4, cents: -12, reverse: true, pan: 0.6, level: 0.35, filter: -0.35, space: 0.6, character: .crush, amount: 0.3),
            TapeHead(on: false),
        ], inertia: 3, feedback: 0.82, drift: 0.3, wow: 0.6, age: 0.7, space: 0.35, decay: 0.12), created: made),
        TapeUserPreset(id: id(6), name: "Handpan: Halo", settings: TapeSettings(heads: [
            TapeHead(level: 0.65, space: 0.5),
            TapeHead(semitones: 12, pan: -0.6, level: 0.35, filter: 0.3, space: 0.95),
            TapeHead(start: 0.25, length: 0.5, semitones: 19, pan: 0.6, level: 0.25, filter: 0.4, space: 1, character: .grains, amount: 0.5),
            TapeHead(start: 0.5, length: 0.5, semitones: 24, reverse: true, level: 0.15, filter: 0.55, space: 1, feed: 0.15, walk: 8),
        ], inertia: 1.5, feedback: 0.9, drift: 0.25, space: 0.8, decay: 0.04, shimmer: 0.65), created: made),
    ]
}

// MARK: Latency probe

/// Measures the round trip speaker → microphone: the app plays `clicks` short bursts and records at the same time;
/// `measure` finds each burst in the recording.
public struct TapeLatencyProbe: Sendable {
    public static let clicks = 8
    public static let spacingSeconds = 0.5
    public static let firstClickSeconds = 0.25
    /// How far after each click its echo is looked for.
    public static let searchSeconds = 0.35

    public struct Result: Equatable, Sendable {
        /// The round trip, or nil when fewer than 4 clicks were heard.
        public var milliseconds: Double?
        /// Clicks heard and kept.
        public var accepted: Int
        /// 0…1: how many clicks were heard and how well they agree.
        public var confidence: Double
        public init(milliseconds: Double?, accepted: Int, confidence: Double) {
            self.milliseconds = milliseconds; self.accepted = accepted; self.confidence = confidence
        }
    }

    /// Frame offsets of the clicks (the first at 0.25 s, then every 0.5 s).
    public static func clickTimes(rate: Double) -> [Int] {
        (0..<clicks).map { Int(((firstClickSeconds + Double($0) * spacingSeconds) * rate).rounded()) }
    }

    /// One click: 2 ms of a 3 kHz tone under a Hann window, peak 0.5.
    public static func click(rate: Double) -> [Float] {
        let count = max(2, Int((0.002 * rate).rounded()))
        let raw = (0..<count).map { i -> Double in
            let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(count - 1))
            return window * sin(2 * Double.pi * 3000 * Double(i) / rate)
        }
        let peak = raw.map(abs).max() ?? 1
        return raw.map { Float($0 / max(peak, 1e-9) * 0.5) }
    }

    /// The whole test signal (clicks in silence), long enough for the last echo.
    public static func signal(rate: Double) -> [Float] {
        let times = clickTimes(rate: rate), burst = click(rate: rate)
        var out = [Float](repeating: 0, count: (times.last ?? 0) + Int(rate * (searchSeconds + 0.15)))
        for t in times { for (i, x) in burst.enumerated() where t + i < out.count { out[t + i] = x } }
        return out
    }

    /// A trailing average of |x| over 0.5 ms.
    static func envelope(_ x: ArraySlice<Float>, rate: Double) -> [Float] {
        let width = max(1, Int(0.0005 * rate))
        var out = [Float](repeating: 0, count: x.count), sum: Float = 0
        let values = Array(x)
        for i in values.indices {
            sum += abs(values[i])
            if i >= width { sum -= abs(values[i - width]) }
            out[i] = sum / Float(width)
        }
        return out
    }

    public static func measure(recording: [Float], rate: Double) -> Result {
        guard rate > 0, rate.isFinite else { return Result(milliseconds: nil, accepted: 0, confidence: 0) }
        let times = clickTimes(rate: rate)
        let noiseStart = max(0, times[0] - Int(0.2 * rate)), noiseEnd = min(recording.count, times[0])
        var floor: Float = 0
        if noiseEnd > noiseStart {
            let env = envelope(recording[noiseStart..<noiseEnd], rate: rate)
            floor = env.reduce(0, +) / Float(env.count)
        }
        let threshold = max(4 * floor, 0.02)
        let template = click(rate: rate)
        var delays: [Double] = []
        for t in times {
            let end = min(recording.count, t + Int(searchSeconds * rate))
            guard end > t else { continue }
            let env = envelope(recording[t..<end], rate: rate)
            guard let crossing = env.firstIndex(where: { $0 > threshold }) else { continue }
            // The detector fires a little after the burst starts; how much depends on how loud it came back. The same
            // detector on the clean click at that loudness says by how much.
            let peak = env[crossing..<min(env.count, crossing + template.count * 2)].max() ?? threshold
            let reference = envelope(ArraySlice(template), rate: rate)
            let referencePeak = reference.max() ?? 1
            let scale = peak / max(referencePeak, 1e-9)
            let offset = reference.firstIndex(where: { $0 * scale > threshold }) ?? 0
            delays.append(Double(crossing - offset) / rate * 1000)
        }
        guard delays.count >= 4 else { return Result(milliseconds: nil, accepted: delays.count, confidence: 0) }
        let center: Double, spread: Double, accepted: Int
        if let estimate = RouteLatencyCalibration.estimate(delays) {
            center = estimate.medianMilliseconds; spread = estimate.spreadMilliseconds; accepted = estimate.accepted
        } else {
            // Fewer than 8 heard: the same median and outlier rule, with a lower bar.
            func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2 }
            let m = median(delays)
            let mad = max(1, median(delays.map { abs($0 - m) }))
            let kept = delays.filter { abs($0 - m) <= 3 * mad }
            guard kept.count >= 4 else { return Result(milliseconds: nil, accepted: kept.count, confidence: 0) }
            let c = median(kept)
            center = (c * 10).rounded() / 10; spread = median(kept.map { abs($0 - c) }); accepted = kept.count
        }
        let confidence = Double(accepted) / Double(clicks) * max(0, 1 - spread / 5)
        return Result(milliseconds: center, accepted: accepted, confidence: min(1, max(0, confidence)))
    }
}
