import Foundation
import AudioDSP

// MARK: - 61 · Mastering 2.0 (BUILD61_ARCHITECT §A5.1–§A5.4; group M owns this file)
//
// `Project.mastering` (nil = the classic master: 58 glue, master gain and limiter). While it is set the kernel's
// master stage (`GrillaMaster2.h`) replaces the glue and the limiter, live and in exports, and ends in a C++ port of
// `TruePeakCeiling`. The make-up gain comes from the offline measurement and is stored, so live equals export.
//
// Step 0 holds the model, its validation and the kernel call sites (`applyMastering`), which send nothing while
// mastering is nil (bit-identical). Group M adds the targets' numbers, the glue/studio-mix single value, the
// measurement and its staleness, the two-pass gain, the match gain and the settings sent to the stage.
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
/// after a later edit).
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
}

public extension Project {
    /// 61 · The master stage's settings, live and in exports, next to `applyDynamics`. A song without mastering sends
    /// nothing, so the kernel keeps its classic master (bit-identical); group M fills the settings for the rest.
    /// `includeMaster` false (stems, isolated tracks) leaves mastering off, as with the glue.
    @discardableResult
    func applyMastering(to kernel: OpaquePointer, includeMaster: Bool = true) -> Bool {
        guard mastering != nil, includeMaster else { return true }
        var settings = LGMaster2()
        settings.enabled = 0   // step 0: the stage is not ported yet; group M sends the song's settings
        return lg_master2(kernel, &settings) == 1
    }
}
