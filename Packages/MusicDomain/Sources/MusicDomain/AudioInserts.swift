import Foundation

// MARK: - 60 · The audio track's insert chain and sends (architect A1.1, A1.6; group V)
//
// Every field is optional: a track without `inserts` is dry (the 54 sound), and a track without
// `sends` does not reach the studio room, so songs made before 60 keep their bytes. The kernel strip
// (`LGAudioLane`, group K) runs them in a fixed order: high-pass → [live tune] → EQ → de-esser →
// compressor → saturation → fader and pan, with post-fader sends to the room and the tempo delay.
// `AudioTrackKernel.Strip` maps a chain to the kernel.

/// The six starting points of the chain sheet (Clean, Pop, Rap, Warm, Radio, Lo-fi). The "wide
/// double" is a doubling button (`DoubleSettings`), not a preset; the vocoder and the talkbox are the
/// grid's last row (`VocalPresetTile`).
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

    /// The preset's values (architect A1.6). The make-up gains are calibrated in CI
    /// (`AudioInsertsTests`): each preset on the synthetic corpus voice lands within ±1 LU of Clean
    /// at the same fader. The architect's starting values were Clean +3, Pop +6, Rap +8, Warm +4,
    /// Radio +10, Lo-fi +6 dB.
    public var parameters: VocalChainParameters {
        switch self {
        case .clean:
            VocalChainParameters(highPassHz: 80, eq: nil,
                                 deesser: DeEsser(frequency: 6_500, thresholdDB: -30, maxReductionDB: 4),
                                 compressor: Compressor(thresholdDB: -20, ratio: 2, attackMs: 10, releaseMs: 120, makeupDB: Self.makeup[.clean]!),
                                 saturation: 0, room: 0.10, delay: 0)
        case .pop:
            VocalChainParameters(highPassHz: 100, eq: Self.eq([EQBand(.bell, 300, -2, 1), EQBand(.bell, 3_500, 2.5, 1), EQBand(.highShelf, 10_000, 3)]),
                                 deesser: DeEsser(frequency: 6_500, thresholdDB: -32, maxReductionDB: 8),
                                 compressor: Compressor(thresholdDB: -22, ratio: 4, attackMs: 3, releaseMs: 100, makeupDB: Self.makeup[.pop]!),
                                 saturation: 0.10, room: 0.18, delay: 0.10)
        case .rap:
            VocalChainParameters(highPassHz: 110, eq: Self.eq([EQBand(.bell, 250, -3, 1), EQBand(.bell, 4_000, 3, 1), EQBand(.highShelf, 9_000, 2)]),
                                 deesser: DeEsser(frequency: 6_000, thresholdDB: -30, maxReductionDB: 9),
                                 compressor: Compressor(thresholdDB: -24, ratio: 6, attackMs: 2, releaseMs: 60, makeupDB: Self.makeup[.rap]!),
                                 saturation: 0.15, room: 0.06, delay: 0.05)
        case .warm:
            VocalChainParameters(highPassHz: 70, eq: Self.eq([EQBand(.bell, 200, 2, 1), EQBand(.bell, 4_000, -1, 1), EQBand(.highShelf, 8_000, -3)]),
                                 deesser: DeEsser(frequency: 5_000, thresholdDB: -28, maxReductionDB: 4),
                                 compressor: Compressor(thresholdDB: -22, ratio: 2.5, attackMs: 10, releaseMs: 160, makeupDB: Self.makeup[.warm]!),
                                 saturation: 0.20, room: 0.20, delay: 0.08)
        case .radio:
            VocalChainParameters(highPassHz: 300, eq: Self.eq([EQBand(.bell, 1_500, 4, 1), EQBand(.lowPass, 5_000)]),
                                 deesser: DeEsser(frequency: 5_500, thresholdDB: -30, maxReductionDB: 6),
                                 compressor: Compressor(thresholdDB: -26, ratio: 8, attackMs: 1, releaseMs: 50, makeupDB: Self.makeup[.radio]!),
                                 saturation: 0.35, room: 0.05, delay: 0)
        case .lofi:
            VocalChainParameters(highPassHz: 200, eq: Self.eq([EQBand(.lowPass, 6_000), EQBand(.bell, 900, 2, 1)]),
                                 deesser: nil,
                                 compressor: Compressor(thresholdDB: -24, ratio: 4, attackMs: 5, releaseMs: 150, makeupDB: Self.makeup[.lofi]!),
                                 saturation: 0.45, room: 0.25, delay: 0.15)
        }
    }

    /// Calibrated make-up gains in dB (see `parameters`); Clean keeps the architect's +3 as the
    /// reference.
    static let makeup: [VocalChainPreset: Double] = [.clean: 3, .pop: 5.9, .rap: 8.0, .warm: 4.9, .radio: 10.8, .lofi: 8.3]

    /// The chain a preset starts from (its own values filled in, so later edits override them).
    public var chain: AudioInsertChain {
        let values = parameters
        return AudioInsertChain(preset: self, highPassHz: values.highPassHz, eq: values.eq, deesser: values.deesser,
                                compressor: values.compressor, saturation: values.saturation)
    }

    /// The preset's sends to the studio room and the tempo delay.
    public var sends: AudioSends { AudioSends(room: parameters.room, delay: parameters.delay) }

    /// "Mix by words" for a vocal ("как на радио", "теплее", "lo-fi vocal"): the preset a RU or EN
    /// phrase names, or nil. Matching is on whole words or word stems, case- and ё-insensitive, so
    /// "сделай голос теплее" is Warm and "popular" is nothing. Group C calls it from `MixWords`.
    public static func named(_ phrase: String) -> VocalChainPreset? {
        let text = phrase.lowercased().replacingOccurrences(of: "ё", with: "е")
        let words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // Lo-fi is spelt many ways ("lo-fi", "lo fi", "lofi", "лоу-фай"): a word or two words joined.
        let pairs = zip(words, words.dropFirst()).map { $0 + $1 }
        if (words + pairs).contains(where: { ["lofi", "лофай", "лоуфай", "лоуфи"].contains($0) }) { return .lofi }
        func has(_ stems: [String], exact: [String] = []) -> Bool {
            words.contains { word in exact.contains(word) || stems.contains { word.hasPrefix($0) } }
        }
        for (preset, stems, exact) in Self.wordTable where has(stems, exact: exact) { return preset }
        return nil
    }

    /// Word stems (prefix match) and exact words of each preset, checked in order (radio before pop,
    /// so "поп-радио" reads as the radio sound).
    static let wordTable: [(VocalChainPreset, [String], [String])] = [
        (.radio, ["радио", "radio", "телефон", "telephone", "мегафон", "megaphone", "рация", "walkie"], ["phone", "am", "эфир"]),
        (.lofi, ["винтаж", "vintage", "кассет", "cassette", "магнитофон", "пластинк", "vinyl"], ["tape", "old", "старый", "старая", "старое"]),
        (.rap, ["рэп", "хипхоп", "hiphop", "trap", "трэп", "punch", "агрессив", "aggress", "плотн", "drill", "дрилл"], ["rap", "реп", "hip", "хип"]),
        (.warm, ["тепл", "warm", "мягч", "мягк", "soft", "smooth", "бархат", "velvet", "уютн", "cosy", "cozy"], []),
        (.pop, ["попс", "glossy", "блест", "ярк", "ярч", "bright", "shiny", "радиохит"], ["pop", "поп"]),
        (.clean, ["чист", "clean", "clear", "натурал", "natural", "разборчив", "прозрач", "transparent", "честн", "honest"], ["dry", "сухо"]),
    ]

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

/// 60 · The inspector's 2 × 4 preset grid (manager decision): the six chains, then the vocoder and
/// the talkbox. The "wide double" stays a separate doubling button.
public enum VocalPresetTile: String, CaseIterable, Sendable {
    case clean, pop, rap, warm, radio, lofi, vocoder, talkbox

    /// The chain it sets: its own preset, or Clean under the vocoder and the talkbox (a steady,
    /// clear modulator is what makes the synth speak).
    public var chain: VocalChainPreset {
        switch self {
        case .clean, .vocoder, .talkbox: .clean
        case .pop: .pop
        case .rap: .rap
        case .warm: .warm
        case .radio: .radio
        case .lofi: .lofi
        }
    }

    /// The vocoder insert it switches on (nil for the six chains).
    public var vocoder: VocoderPresetValues? {
        switch self {
        case .vocoder: .vocoder
        case .talkbox: .talkbox
        default: nil
        }
    }

    /// The design's identifier (§15): `fx.preset.clean-vocal`, `fx.preset.pop`, …
    public var identifier: String { "fx.preset." + (self == .clean ? "clean-vocal" : rawValue) }
    /// The OpenArt cover in the asset catalog.
    public var art: String { "preset-" + (self == .clean ? "clean-vocal" : rawValue) }
    /// The English name; the app localizes it from `Vocal.strings`.
    public var title: String {
        switch self {
        case .vocoder: "Vocoder"
        case .talkbox: "Talkbox"
        default: chain.title
        }
    }
}

/// 60 · The vocoder and talkbox presets as the kernel's `LGVocoder` takes them (group K implements the
/// insert, group G owns `AudioTrack.vocoder` and maps these values onto it). The field names and
/// meanings are `LGVocoder`'s: `enabled, mode, bands, carrier, sourceTrack, fixedPitch, wave;
/// formantShift, sibilance, mix, attackMs, releaseMs`. The carrier is the song's chords played by our
/// own synth, so live equals export.
public struct VocoderPresetValues: Equatable, Sendable {
    /// `LGVocoder.mode`: 0 channel vocoder, 1 talkbox (LPC envelope on the carrier).
    public var mode: Int32
    /// Analysis bands (8–32) of the channel vocoder; the talkbox ignores them.
    public var bands: Int32
    /// `LGVocoder.carrier`: 0 the notes of `sourceTrack` (the chord track), 1 live keys, 2 a fixed note.
    public var carrier: Int32
    /// −1 = the song's chord (harmony) track.
    public var sourceTrack: Int32
    /// MIDI pitch of the fixed-note carrier ("robot").
    public var fixedPitch: Int32
    /// `LGVocoder.wave`: 0 saw, 1 pulse, 2 supersaw.
    public var wave: Int32
    /// Semitones the formants move (−12…12).
    public var formantShift: Float
    /// 0…1: how much of the voice's own "s" and "t" passes through, for the words.
    public var sibilance: Float
    /// 0…1 wet share.
    public var mix: Float
    public var attackMs: Float
    public var releaseMs: Float

    /// The vocoder tile: the song's chords on a bright supersaw, 20 bands, clear consonants.
    public static let vocoder = VocoderPresetValues(mode: 0, bands: 20, carrier: 0, sourceTrack: -1, fixedPitch: 48, wave: 2,
                                                    formantShift: 0, sibilance: 0.6, mix: 1, attackMs: 5, releaseMs: 40)
    /// The talkbox tile: a saw shaped by the voice's mouth (LPC), quicker envelope.
    public static let talkbox = VocoderPresetValues(mode: 1, bands: 0, carrier: 0, sourceTrack: -1, fixedPitch: 48, wave: 0,
                                                    formantShift: 0, sibilance: 0.4, mix: 1, attackMs: 2, releaseMs: 20)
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
    /// The static curve (soft knee, then the ratio) plus the make-up: the output level of a steady
    /// input at `inputDB`. The kernel's compressor follows the same curve.
    public func outputDB(_ inputDB: Double) -> Double {
        let over = inputDB - thresholdDB
        let knee = max(0, kneeDB)
        let gained: Double
        if 2 * over < -knee { gained = inputDB }
        else if knee > 0, 2 * abs(over) <= knee { gained = inputDB + (1 / ratio - 1) * pow(over + knee / 2, 2) / (2 * knee) }
        else { gained = thresholdDB + over / ratio }
        return gained + makeupDB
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

    /// True when the chain no longer equals its preset ("Clean vocal · edited"; the A/B switch does
    /// not count).
    public var isEdited: Bool {
        guard let preset else { return false }
        var plain = self
        plain.bypass = nil
        return plain != preset.chain
    }

    /// True when nothing in the chain processes the sound (the kernel then plays the lane dry).
    public var isNeutral: Bool {
        bypass == true || (highPassHz == nil && !(eq?.enabled == true && eq!.bands.contains(where: \.enabled))
                           && (deesser?.maxReductionDB ?? 0) == 0 && (compressor?.ratio ?? 1) <= 1 && (saturation ?? 0) == 0)
    }
}

/// Post-fader sends (0…1). Nil on old tracks (dry); a track made in 60 gets `AudioSends()`, whose nil
/// `room` follows the studio's table for its kind (`Project.roomSend(audioTrack:)`).
public struct AudioSends: Codable, Equatable, Sendable {
    public var room: Double?
    public var delay: Double?
    public init(room: Double? = nil, delay: Double? = nil) { self.room = room; self.delay = delay }
    public func validate() throws {
        for value in [room, delay].compactMap({ $0 }) { guard value.isFinite, (0...1).contains(value) else { throw MusicError.invalidProject } }
    }
}

public extension AudioTrackEditing {
    /// 60 · Starts the track's chain from `preset` ("Restore preset" too): its inserts and sends. Nil
    /// is "No processing": the inserts go, the sends stay. One edit, so one undo in the app.
    static func setPreset(_ preset: VocalChainPreset?, track trackID: UUID, in project: inout Project) throws {
        guard let index = project.audioTracks?.firstIndex(where: { $0.id == trackID }) else { throw AudioTrackError.missingTake }
        if let preset {
            project.audioTracks![index].inserts = preset.chain
            project.audioTracks![index].sends = preset.sends
        } else {
            project.audioTracks![index].inserts = nil
        }
        normalize(&project)
    }

    /// 60 · Sets the track's chain, sends, live tune or double (one edit each); nil removes it.
    static func setInserts(_ chain: AudioInsertChain?, track trackID: UUID, in project: inout Project) throws {
        try chain?.validate()
        try update60(trackID, in: &project) { $0.inserts = chain }
    }
    static func setSends(_ sends: AudioSends?, track trackID: UUID, in project: inout Project) throws {
        try sends?.validate()
        try update60(trackID, in: &project) { $0.sends = sends }
    }
    static func setTune(_ tune: LiveTuneSettings?, track trackID: UUID, in project: inout Project) throws {
        try tune?.validate()
        try update60(trackID, in: &project) { $0.tune = tune }
    }
    static func setDouble(_ double: DoubleSettings?, track trackID: UUID, in project: inout Project) throws {
        try double?.validate()
        try update60(trackID, in: &project) { $0.double = double }
    }
    /// The input the next take records (earlier takes keep theirs).
    static func setInput(_ input: InputChannels?, track trackID: UUID, in project: inout Project) throws {
        try update60(trackID, in: &project) { $0.input = input }
    }
    static func setKind(_ kind: AudioTrackKind?, track trackID: UUID, in project: inout Project) throws {
        try update60(trackID, in: &project) { $0.kind = kind }
    }

    private static func update60(_ trackID: UUID, in project: inout Project, _ change: (inout AudioTrack) -> Void) throws {
        guard let index = project.audioTracks?.firstIndex(where: { $0.id == trackID }) else { throw AudioTrackError.missingTake }
        change(&project.audioTracks![index])
        normalize(&project)
    }
}
