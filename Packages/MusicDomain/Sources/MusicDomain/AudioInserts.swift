import Foundation

// MARK: - 60 · The audio track's insert chain and sends (architect A1.1, A1.6; group V)
//
// Every field is optional: a track without `inserts` is dry (the 54 sound), and a track without
// `sends` does not reach the studio room, so songs made before 60 keep their bytes. The kernel strip
// (`LGAudioLane`, group K) runs them in a fixed order: high-pass → [live tune] → EQ → de-esser →
// compressor → saturation → fader and pan, with post-fader sends to the room and the tempo delay.
// Step 0 holds the data and its limits; group V maps it to the kernel (`AudioTrackKernel`).

/// The six starting points of the chain sheet (Clean, Pop, Rap, Warm, Radio, Lo-fi). The "wide
/// double" is a doubling button (`DoubleSettings`), not a preset.
public enum VocalChainPreset: String, Codable, CaseIterable, Sendable {
    case clean, pop, rap, warm, radio, lofi

    /// The design's English name; the app localizes it from `Vocal.strings`.
    public var title: String {
        switch self {
        case .clean: "Clean vocal"
        case .pop: "Pop"
        case .rap: "Rap"
        case .warm: "Warm"
        case .radio: "Radio"
        case .lofi: "Lo-fi"
        }
    }

    /// The preset's values (architect A1.6). Values only: group V calibrates the make-up gains so
    /// every preset lands within ±1 LU of Clean on the corpus voice.
    public var parameters: VocalChainParameters {
        switch self {
        case .clean:
            VocalChainParameters(highPassHz: 80, eq: nil,
                                 deesser: DeEsser(frequency: 6_500, thresholdDB: -30, maxReductionDB: 4),
                                 compressor: Compressor(thresholdDB: -20, ratio: 2, attackMs: 10, releaseMs: 120, makeupDB: 3),
                                 saturation: 0, room: 0.10, delay: 0)
        case .pop:
            VocalChainParameters(highPassHz: 100, eq: Self.eq([EQBand(.bell, 300, -2, 1), EQBand(.bell, 3_500, 2.5, 1), EQBand(.highShelf, 10_000, 3)]),
                                 deesser: DeEsser(frequency: 6_500, thresholdDB: -32, maxReductionDB: 8),
                                 compressor: Compressor(thresholdDB: -22, ratio: 4, attackMs: 3, releaseMs: 100, makeupDB: 6),
                                 saturation: 0.10, room: 0.18, delay: 0.10)
        case .rap:
            VocalChainParameters(highPassHz: 110, eq: Self.eq([EQBand(.bell, 250, -3, 1), EQBand(.bell, 4_000, 3, 1), EQBand(.highShelf, 9_000, 2)]),
                                 deesser: DeEsser(frequency: 6_000, thresholdDB: -30, maxReductionDB: 9),
                                 compressor: Compressor(thresholdDB: -24, ratio: 6, attackMs: 2, releaseMs: 60, makeupDB: 8),
                                 saturation: 0.15, room: 0.06, delay: 0.05)
        case .warm:
            VocalChainParameters(highPassHz: 70, eq: Self.eq([EQBand(.bell, 200, 2, 1), EQBand(.bell, 4_000, -1, 1), EQBand(.highShelf, 8_000, -3)]),
                                 deesser: DeEsser(frequency: 5_000, thresholdDB: -28, maxReductionDB: 4),
                                 compressor: Compressor(thresholdDB: -22, ratio: 2.5, attackMs: 10, releaseMs: 160, makeupDB: 4),
                                 saturation: 0.20, room: 0.20, delay: 0.08)
        case .radio:
            VocalChainParameters(highPassHz: 300, eq: Self.eq([EQBand(.bell, 1_500, 4, 1), EQBand(.lowPass, 5_000)]),
                                 deesser: DeEsser(frequency: 5_500, thresholdDB: -30, maxReductionDB: 6),
                                 compressor: Compressor(thresholdDB: -26, ratio: 8, attackMs: 1, releaseMs: 50, makeupDB: 10),
                                 saturation: 0.35, room: 0.05, delay: 0)
        case .lofi:
            VocalChainParameters(highPassHz: 200, eq: Self.eq([EQBand(.lowPass, 6_000), EQBand(.bell, 900, 2, 1)]),
                                 deesser: nil,
                                 compressor: Compressor(thresholdDB: -24, ratio: 4, attackMs: 5, releaseMs: 150, makeupDB: 6),
                                 saturation: 0.45, room: 0.25, delay: 0.15)
        }
    }

    /// The chain a preset starts from (its own values filled in, so later edits override them).
    public var chain: AudioInsertChain {
        let values = parameters
        return AudioInsertChain(preset: self, highPassHz: values.highPassHz, eq: values.eq, deesser: values.deesser,
                                compressor: values.compressor, saturation: values.saturation)
    }

    /// The preset's sends to the studio room and the tempo delay.
    public var sends: AudioSends { AudioSends(room: parameters.room, delay: parameters.delay) }

    /// "Mix by words" for a vocal ("как на радио", "теплее", "lo-fi vocal"). Step 0: nil for every
    /// phrase; group V fills the RU and EN table, group C calls it from `MixWords`.
    public static func named(_ phrase: String) -> VocalChainPreset? { nil }

    /// A 58 four-band EQ with `bands` first and the rest switched off.
    static func eq(_ bands: [EQBand]) -> StudioEQ {
        var eq = StudioEQ()
        for index in eq.bands.indices {
            if index < bands.count { eq.bands[index] = bands[index] } else { eq.bands[index].enabled = false }
        }
        return eq
    }
}

/// One row of the preset table (architect A1.6).
public struct VocalChainParameters: Equatable, Sendable {
    public var highPassHz: Double
    public var eq: StudioEQ?
    public var deesser: DeEsser?
    public var compressor: Compressor
    public var saturation: Double
    /// Room and delay sends (0…1).
    public var room: Double
    public var delay: Double
}

/// A dynamic de-esser: frequency 3–10 kHz, threshold −50…0 dB, at most 0…12 dB of reduction.
public struct DeEsser: Codable, Equatable, Sendable {
    public var frequency: Double
    public var thresholdDB: Double
    public var maxReductionDB: Double
    public init(frequency: Double, thresholdDB: Double, maxReductionDB: Double) {
        self.frequency = frequency; self.thresholdDB = thresholdDB; self.maxReductionDB = maxReductionDB
    }
    public func validate() throws {
        guard frequency.isFinite, (3_000...10_000).contains(frequency), thresholdDB.isFinite, (-50...0).contains(thresholdDB),
              maxReductionDB.isFinite, (0...12).contains(maxReductionDB) else { throw MusicError.invalidProject }
    }
}

/// A feed-forward compressor: threshold −60…0 dB, ratio 1–20, attack 0.1–100 ms, release 10–1000 ms,
/// soft knee 0–24 dB, make-up 0–24 dB.
public struct Compressor: Codable, Equatable, Sendable {
    public var thresholdDB: Double
    public var ratio: Double
    public var attackMs: Double
    public var releaseMs: Double
    public var kneeDB: Double
    public var makeupDB: Double
    public init(thresholdDB: Double, ratio: Double, attackMs: Double, releaseMs: Double, kneeDB: Double = 6, makeupDB: Double) {
        self.thresholdDB = thresholdDB; self.ratio = ratio; self.attackMs = attackMs; self.releaseMs = releaseMs; self.kneeDB = kneeDB; self.makeupDB = makeupDB
    }
    public func validate() throws {
        guard thresholdDB.isFinite, (-60...0).contains(thresholdDB), ratio.isFinite, (1...20).contains(ratio), attackMs.isFinite, (0.1...100).contains(attackMs),
              releaseMs.isFinite, (10...1_000).contains(releaseMs), kneeDB.isFinite, (0...24).contains(kneeDB), makeupDB.isFinite, (0...24).contains(makeupDB)
        else { throw MusicError.invalidProject }
    }
}

/// The track's processing. Nil fields are off; `preset` records the starting point (its values are
/// copied into the fields, which the musician may then change).
public struct AudioInsertChain: Codable, Equatable, Sendable {
    public var preset: VocalChainPreset?
    /// 20…400 Hz.
    public var highPassHz: Double?
    /// The 58 four-band model, reused.
    public var eq: StudioEQ?
    public var deesser: DeEsser?
    public var compressor: Compressor?
    /// 0…1.
    public var saturation: Double?
    /// Everything off while true (the A/B "before").
    public var bypass: Bool?
    public init(preset: VocalChainPreset? = nil, highPassHz: Double? = nil, eq: StudioEQ? = nil, deesser: DeEsser? = nil,
                compressor: Compressor? = nil, saturation: Double? = nil, bypass: Bool? = nil) {
        self.preset = preset; self.highPassHz = highPassHz; self.eq = eq; self.deesser = deesser
        self.compressor = compressor; self.saturation = saturation; self.bypass = bypass
    }
    public func validate() throws {
        if let highPassHz { guard highPassHz.isFinite, (20...400).contains(highPassHz) else { throw MusicError.invalidProject } }
        try eq?.validate()
        try deesser?.validate()
        try compressor?.validate()
        if let saturation { guard saturation.isFinite, (0...1).contains(saturation) else { throw MusicError.invalidProject } }
    }
}

/// Post-fader sends (0…1). Nil on old tracks (dry); a track made in 60 gets `AudioSends()`, whose nil
/// `room` follows the studio's table for its kind (`StudioMix.roomSend(audioTrack:)`, group V).
public struct AudioSends: Codable, Equatable, Sendable {
    public var room: Double?
    public var delay: Double?
    public init(room: Double? = nil, delay: Double? = nil) { self.room = room; self.delay = delay }
    public func validate() throws {
        for value in [room, delay].compactMap({ $0 }) { guard value.isFinite, (0...1).contains(value) else { throw MusicError.invalidProject } }
    }
}
