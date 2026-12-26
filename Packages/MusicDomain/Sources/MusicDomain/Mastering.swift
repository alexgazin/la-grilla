import Foundation
import AudioDSP

// MARK: - 61 · Mastering 2.0 (BUILD61_ARCHITECT §A5.1–§A5.4; group M owns this file)
//
// `Project.mastering` (nil = the classic master: 58 glue, master gain and limiter). While it is set the kernel's
// master stage (`GrillaMaster2.h`) replaces the glue and the limiter, live and in exports, and ends in a C++ port of
// `TruePeakCeiling`. The make-up gain comes from the offline measurement (`MasteringAnalysis.swift`) and is stored,
// so live equals export. A song without mastering sends a disabled setting, which the kernel never engages for
// (bit-identical).
public struct Mastering: Codable, Equatable, Sendable {
    /// Where the song is going (design §5.2): −14, −16, −9 and −16 LUFS; `.custom` uses `customLUFS`.
    public enum Target: String, Codable, CaseIterable, Sendable { case streaming, appleMusic, club, podcast, custom }
    public enum Glue: Int, Codable, CaseIterable, Sendable { case off, soft, medium, dense }
    public enum Character: String, Codable, CaseIterable, Sendable { case neutral, warm, bright, dense, spacious }

    public var target: Target
    /// −20…−6 LUFS, only with `.custom`.
    public var customLUFS: Double?
    /// −3…−0.1 dBTP (−1 for every target; manager decision D9 keeps the club at −1).
    public var ceilingDBTP: Double
    public var glue: Glue
    /// 0…1.5, 1 = as is.
    public var width: Double
    /// Mono below 120 Hz.
    public var bassMono: Bool
    public var character: Character
    /// 0…1.
    public var characterAmount: Double
    /// Make-up from the measurement (−12…+18 dB); stored, so live equals export.
    public var gainDB: Double
    public var measured: MasteringMeasurement?

    public init(target: Target = .streaming, customLUFS: Double? = nil, ceilingDBTP: Double = -1, glue: Glue = .soft, width: Double = 1,
                bassMono: Bool = false, character: Character = .neutral, characterAmount: Double = 0.5, gainDB: Double = 0,
                measured: MasteringMeasurement? = nil) {
        self.target = target; self.customLUFS = customLUFS; self.ceilingDBTP = ceilingDBTP; self.glue = glue; self.width = width
        self.bassMono = bassMono; self.character = character; self.characterAmount = characterAmount; self.gainDB = gainDB; self.measured = measured
    }

    public func validate() throws {
        guard ceilingDBTP.isFinite, (-3 ... -0.1).contains(ceilingDBTP), width.isFinite, (0...1.5).contains(width),
              characterAmount.isFinite, (0...1).contains(characterAmount), gainDB.isFinite, (-12...18).contains(gainDB) else { throw MusicError.invalidProject }
        if let customLUFS { guard target == .custom, customLUFS.isFinite, (-20 ... -6).contains(customLUFS) else { throw MusicError.invalidProject } }
        else if target == .custom { throw MusicError.invalidProject }
        try measured?.validate()
    }
}

/// The offline measurement a mastering setting was made from, stamped with the song's revision ("Measure again"
/// after a later edit). The numbers describe the mastered song (B); `matchDB` gives the song before (A).
public struct MasteringMeasurement: Codable, Equatable, Sendable {
    public var revision: Int
    public var integratedLUFS: Double
    public var truePeakDBTP: Double
    /// EBU 3342 loudness range, LU.
    public var loudnessRange: Double
    /// −1…1.
    public var correlation: Double
    /// Song ticks where the loudest 8 bars start.
    public var loudestTick: Int
    /// LUFS(B) − LUFS(A) for the matched A/B (attenuate-only).
    public var matchDB: Double
    public init(revision: Int, integratedLUFS: Double, truePeakDBTP: Double, loudnessRange: Double, correlation: Double, loudestTick: Int, matchDB: Double) {
        self.revision = revision; self.integratedLUFS = integratedLUFS; self.truePeakDBTP = truePeakDBTP; self.loudnessRange = loudnessRange
        self.correlation = correlation; self.loudestTick = loudestTick; self.matchDB = matchDB
    }
    public func validate() throws {
        guard revision >= 0, integratedLUFS.isFinite, integratedLUFS >= -120, integratedLUFS <= 10, truePeakDBTP.isFinite, truePeakDBTP <= 20,
              loudnessRange.isFinite, loudnessRange >= 0, loudnessRange <= 100, correlation.isFinite, (-1...1).contains(correlation),
              loudestTick >= 0, loudestTick < songTickLimit, matchDB.isFinite, abs(matchDB) <= 60 else { throw MusicError.invalidProject }
    }
    /// The loudness of the song before mastering (A).
    public var beforeLUFS: Double { integratedLUFS - matchDB }
}

// MARK: - Targets, glue and character in numbers

public extension Mastering.Target {
    /// The four the screen offers, in its order (design §5.2).
    static let offered: [Mastering.Target] = [.streaming, .appleMusic, .club, .podcast]
    /// The integrated loudness each target aims at; nil for `.custom` (its own `customLUFS`).
    var lufs: Double? {
        switch self {
        case .streaming: -14
        case .appleMusic: -16
        case .club: -9
        case .podcast: -16
        case .custom: nil
        }
    }
    /// I15's target for the same place.
    var classic: MasterTarget? {
        switch self {
        case .streaming: .streaming
        case .appleMusic: .appleMusic
        case .club: .club
        case .podcast: .podcast
        case .custom: nil
        }
    }
    init(_ classic: MasterTarget) {
        switch classic {
        case .streaming: self = .streaming
        case .appleMusic: self = .appleMusic
        case .club: self = .club
        case .podcast: self = .podcast
        }
    }
}

public extension Mastering.Glue {
    /// Per band (low, mid, high): dB under the band's own slow loudness, ratio, attack and release (ms). Off keeps
    /// the bands summed with no gain (ratio 1).
    struct Band: Equatable, Sendable { public let threshold: Float, ratio: Float, attack: Float, release: Float }
    var bands: [Band] {
        switch self {
        case .off: return Array(repeating: Band(threshold: 4, ratio: 1, attack: 20, release: 200), count: 3)
        case .soft: return [Band(threshold: 3, ratio: 1.5, attack: 30, release: 300), Band(threshold: 3, ratio: 1.5, attack: 20, release: 200),
                            Band(threshold: 3, ratio: 1.5, attack: 10, release: 150)]
        case .medium: return [Band(threshold: 4, ratio: 2, attack: 25, release: 250), Band(threshold: 4, ratio: 2, attack: 15, release: 180),
                              Band(threshold: 4, ratio: 2, attack: 8, release: 120)]
        case .dense: return [Band(threshold: 6, ratio: 3, attack: 20, release: 200), Band(threshold: 6, ratio: 3, attack: 10, release: 150),
                             Band(threshold: 6, ratio: 3, attack: 5, release: 100)]
        }
    }
}

public extension Mastering.Character {
    /// Low shelf (180 Hz), mid bell (1 kHz) and high shelf (5 kHz) in dB at full amount: Warm softens the top,
    /// Bright clarifies vocals and cymbals, Dense adds body, Spacious adds air (design §5.5).
    var shape: (low: Double, mid: Double, high: Double) {
        switch self {
        case .neutral: (0, 0, 0)
        case .warm: (2, 0, -2.5)
        case .bright: (0, 1, 3)
        case .dense: (1, 2.5, 0)
        case .spacious: (-0.5, -1.5, 2)
        }
    }
}

public extension Mastering {
    /// The crossovers of the 3-band glue; bass mono applies below the low one (design: "below 120 Hz").
    static let lowCrossoverHz: Float = 120
    static let highCrossoverHz: Float = 4000
    /// More squeezing than this sounds bad: the gain stops here and says so (I15's rule).
    static let squeezeLimitDB = 6.0
    /// The make-up range the kernel accepts.
    static let gainRange: ClosedRange<Double> = -12...18

    /// A fresh setting for a target: soft glue (medium for the club), bass in the centre, neutral character.
    static func suggested(for target: Target) -> Mastering {
        Mastering(target: target, ceilingDBTP: -1, glue: target == .club ? .medium : .soft, width: 1, bassMono: true,
                  character: .neutral, characterAmount: 0.5)
    }

    /// The loudness this setting aims at.
    var targetLUFS: Double { target.lufs ?? customLUFS ?? -14 }

    /// True when the stored measurement no longer describes the song ("Measure again").
    func needsMeasuring(in project: Project) -> Bool { measured.map { $0.revision != project.revision } ?? true }

    /// The kernel's settings: the master stage engaged with these values, the ceiling held after `faderDB` (the
    /// project's master gain, which the kernel applies after the stage).
    func kernelSettings(faderDB: Double) -> LGMaster2 {
        var s = LGMaster2()
        s.lowHz = Self.lowCrossoverHz; s.highHz = Self.highCrossoverHz
        let bands = glue.bands
        s.thresholdDB = (bands[0].threshold, bands[1].threshold, bands[2].threshold)
        s.ratio = (bands[0].ratio, bands[1].ratio, bands[2].ratio)
        s.attackMs = (bands[0].attack, bands[1].attack, bands[2].attack)
        s.releaseMs = (bands[0].release, bands[1].release, bands[2].release)
        let shape = character.shape, amount = max(0, min(1, characterAmount))
        s.lowShelfDB = Float(shape.low * amount); s.midDB = Float(shape.mid * amount); s.highShelfDB = Float(shape.high * amount)
        s.width = Float(max(0, min(1.5, width))); s.bassMono = bassMono ? 1 : 0
        s.gainDB = Float(max(Self.gainRange.lowerBound, min(Self.gainRange.upperBound, gainDB)))
        s.ceilingDBTP = Float(max(-3, min(-0.1, ceilingDBTP)))
        s.faderDB = Float(faderDB.isFinite ? max(-61, min(6, faderDB)) : -61)
        s.enabled = 1
        return s
    }
}

// MARK: - The two-pass gain, the matched A/B and the one glue value

/// A5.3: g₀ = target − LUFS(before); render; correct once by the difference.
public enum MasteringGain {
    public static func first(target: Double, before: Double) -> Double {
        guard before.isFinite else { return 0 }
        return clamp(target - before)
    }
    public static func corrected(_ gain: Double, target: Double, measured: Double) -> Double {
        guard measured.isFinite else { return gain }
        return clamp(gain + target - measured)
    }
    /// Close enough to stop measuring again (the passes aim well inside the ±0.5 LU promise).
    public static func settled(target: Double, measured: Double) -> Bool { abs(measured - target) <= 0.25 }
    static func clamp(_ gain: Double) -> Double { max(Mastering.gainRange.lowerBound, min(Mastering.gainRange.upperBound, gain)) }
}

/// A5.4: the live A/B at matched loudness. The kernel takes LUFS(B) − LUFS(A) and only attenuates the louder side
/// (StudioMixAudition's rule), so nothing is ever turned up into the ceiling.
public enum MasteringAudition {
    /// The match the kernel receives (0 = compare as is).
    public static func matchDB(after: Double, before: Double) -> Double {
        guard after.isFinite, before.isFinite else { return 0 }
        return max(-24, min(24, after - before))
    }
    /// The linear gains A and B play at for a match: the louder side comes down, the quieter stays.
    public static func gains(matchDB: Double) -> (a: Double, b: Double) {
        (matchDB < 0 ? pow(10, matchDB / 20) : 1, matchDB > 0 ? pow(10, -matchDB / 20) : 1)
    }
    /// The 58 rule: when the sides cannot be matched within 0.5 LU (a match beyond what the measurement knows),
    /// the screen says they play as they are.
    public static func isMatched(matchDB: Double) -> Bool { matchDB.isFinite && abs(matchDB) <= 24 }
}

public extension Project {
    /// One glue value with two entry points (A5.1): while mastering is on the studio-mix glue toggle edits
    /// `mastering.glue` (off ↔ soft, a denser choice counts as on); without mastering it edits `studioMix.glue`.
    var masterGlueOn: Bool { mastering.map { $0.glue != .off } ?? (studioMix?.glue == true) }

    mutating func setMasterGlue(_ on: Bool) {
        if var value = mastering {
            if on != (value.glue != .off) { value.glue = on ? .soft : .off }
            mastering = value
        } else if var mix = studioMix {
            mix.glue = on
            studioMix = mix
        }
    }

    /// 61 · The master stage's settings, live and in exports, next to `applyDynamics`. A song without mastering (or
    /// `includeMaster` false: stems and isolated tracks, as with the glue) sends a disabled setting: a kernel that never
    /// engaged stays bit-identical, and one that was mastering lets go over 20 ms back to the classic master.
    /// `revision` (84): the submit these settings belong to. A song that waits for the next bar brings its master with it; without the
    /// revision its make-up gain (often 10 to 18 dB) came on up to a bar before its own faders, over the song that still played.
    @discardableResult
    func applyMastering(to kernel: OpaquePointer, includeMaster: Bool = true, revision: Int = 0) -> Bool {
        var settings = LGMaster2()
        if includeMaster, let mastering { settings = mastering.kernelSettings(faderDB: master) }
        return lg_master2_at(kernel, &settings, Int32(revision)) == 1
    }
}
