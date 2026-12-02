import Foundation

// MARK: - 61 · Stems: the data of a separation (BUILD61_ARCHITECT §A1.2, §A1.4, §A1.5; group T owns this file)
//
// Step 0 holds the shared types, the segment plan (pure math every group may read) and the model pack's entry.
// Group T adds the budgets by device class, the ETA rounding, the space formula and the job state machine.

/// What a stem holds. `backing` = drums + bass + other ("Vocals + backing").
public enum StemKind: String, Codable, CaseIterable, Sendable {
    case vocals, drums, bass, other, backing
    /// The four the model writes, in model order (drums, bass, other, vocals: `lg_stems_job_run`).
    public static let modelOrder: [StemKind] = [.drums, .bass, .other, .vocals]
    /// The order of the lanes in a new song and in the stems panel (design §1.6).
    public static let laneOrder: [StemKind] = [.vocals, .drums, .bass, .other]
    /// `Stems.strings` key of the lane name ("Vocals", "Drums", "Bass", "Other", "Backing").
    public var titleKey: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// The cover art (design §1.6); backing shares "other".
    public var art: String { "stem-" + (self == .backing ? "other" : rawValue) }
    /// The Luz colour of its lane (0 harmony, 1 drums, 2 bass, 3 mint): vocals mint, drums, bass, other and backing harmony.
    public var color: Int {
        switch self {
        case .vocals: 3
        case .drums: 1
        case .bass: 2
        case .other, .backing: 0
        }
    }
}

/// "4 stems" or "Vocals + backing" (design §1.3, `stems.mode.0…1`).
public enum StemLayout: String, Codable, CaseIterable, Sendable {
    case four, vocalsAndBacking
    public var kinds: [StemKind] { self == .four ? StemKind.laneOrder : [.vocals, .backing] }
}

/// Seconds of the source a set covers (a range when the song is longer than a project holds).
public struct StemRange: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) { self.start = start; self.end = end }
    public var duration: Double { end - start }
    /// "0.000-222.500": the folder name of the range in the stem library.
    public var folderName: String { String(format: "%.3f-%.3f", start, end) }
    public func validate() throws {
        guard start.isFinite, end.isFinite, start >= 0, end > start, end - start <= AudioAssetRecord.audio2MaximumDuration else { throw MusicError.invalidProject }
    }
}

/// One stem file of a set (Int16 stereo 48 kHz CAF in the stem library).
public struct StemFile: Codable, Equatable, Sendable {
    public var kind: StemKind
    /// The file name inside the set's folder ("vocals.caf").
    public var file: String
    public var frames: Int64
    public var sha256: String
    public var peakDB: Double
    public var rmsDB: Double
    public init(kind: StemKind, file: String, frames: Int64, sha256: String, peakDB: Double, rmsDB: Double) {
        self.kind = kind; self.file = file; self.frames = frames; self.sha256 = sha256; self.peakDB = peakDB; self.rmsDB = rmsDB
    }
}

/// Tempo, key and loudest bars found in the stems (used to build the song; group T).
public struct StemAnalysis: Codable, Equatable, Sendable {
    public var bpm: Double?
    /// Seconds of the source where the first downbeat falls.
    public var firstBeat: Double?
    /// Beat times in seconds (at most 4,000).
    public var beats: [Double]?
    /// Key candidates, best first: root 0…11 and minor.
    public var keys: [StemKeyCandidate]?
    /// Seconds where the loudest 8 bars start.
    public var loudest: Double?
    public init(bpm: Double? = nil, firstBeat: Double? = nil, beats: [Double]? = nil, keys: [StemKeyCandidate]? = nil, loudest: Double? = nil) {
        self.bpm = bpm; self.firstBeat = firstBeat; self.beats = beats; self.keys = keys; self.loudest = loudest
    }
}

public struct StemKeyCandidate: Codable, Equatable, Sendable {
    public var root: Int
    public var minor: Bool
    public var confidence: Double
    public init(root: Int, minor: Bool, confidence: Double) { self.root = root; self.minor = minor; self.confidence = confidence }
}

/// Where a separation stands (design §1.2 rows, §1.5).
public enum StemJobState: Codable, Equatable, Sendable {
    case queued
    case waitingForModel
    case separating(done: Int, total: Int)
    case ready
    case stopped(at: Int, total: Int)
    case failed(reason: String)
}

/// A separated song: what the stem library keeps in `stemset.json`.
public struct StemSetRecord: Codable, Equatable, Identifiable, Sendable {
    /// "<source sha256>/<model>/<range>".
    public var id: String
    public var sourceSha256: String
    public var title: String
    public var sourceExtension: String
    public var sourceBytes: Int64
    public var sourceDuration: Double
    public var range: StemRange
    public var layout: StemLayout
    /// "htdemucs-4s" and the model pack's version.
    public var model: String
    public var modelVersion: Int
    /// 48000.
    public var rate: Int
    public var stems: [StemFile]
    public var analysis: StemAnalysis?
    public var state: StemJobState
    public var createdAt: Date
    public init(sourceSha256: String, title: String, sourceExtension: String, sourceBytes: Int64, sourceDuration: Double, range: StemRange,
                layout: StemLayout, model: String = StemsModel.modelID, modelVersion: Int = StemsModel.version, rate: Int = StemSeparation.outputRate,
                stems: [StemFile] = [], analysis: StemAnalysis? = nil, state: StemJobState = .queued, createdAt: Date = Date()) {
        self.id = StemSetRecord.makeID(source: sourceSha256, model: model, range: range)
        self.sourceSha256 = sourceSha256; self.title = title; self.sourceExtension = sourceExtension; self.sourceBytes = sourceBytes
        self.sourceDuration = sourceDuration; self.range = range; self.layout = layout; self.model = model; self.modelVersion = modelVersion
        self.rate = rate; self.stems = stems; self.analysis = analysis; self.state = state; self.createdAt = createdAt
    }
    public static func makeID(source: String, model: String, range: StemRange) -> String { "\(source)/\(model)/\(range.folderName)" }
}

/// Which stem a song's lane or recording plays: by source, model and kind, never by the stem's own sha256 (BLAS
/// kernels differ between chips, so a re-separation may round differently; architect A1.2).
public struct StemRef: Codable, Hashable, Sendable {
    /// `StemSetRecord.id`.
    public var set: String
    public var kind: StemKind
    public init(set: String, kind: StemKind) { self.set = set; self.kind = kind }
    public func validate() throws {
        let parts = set.split(separator: "/", omittingEmptySubsequences: false)
        guard set.count <= 200, parts.count == 3, parts[0].utf8.count == 64, parts[0].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              !parts[1].isEmpty, !parts[2].isEmpty else { throw MusicError.invalidProject }
    }
}

public enum StemSeparation {
    /// The model's rate and the stem library's (the live engine asks for 48 kHz).
    public static let modelRate = 44_100
    public static let outputRate = 48_000
    /// One segment at 44.1 kHz (HTDemucs' native 7.8 s) and the stride with 25 % overlap.
    public static let segmentFrames = 343_980
    public static let strideFrames = segmentFrames * 3 / 4
    /// Shorter sources are refused (design §1.3 "Too short") and longer ones take a range (10 minutes).
    public static let minimumSeconds = 10.0
    public static let maximumSeconds = 600.0

    /// Segments for `frames` of 44.1 kHz source: a 3-minute song has 31 (design: "chunk 12 of 31").
    public static func segments(frames: Int64) -> Int {
        guard frames > 0 else { return 0 }
        let segment = Int64(segmentFrames), stride = Int64(strideFrames)
        guard frames > segment else { return 1 }
        return Int((frames - segment + stride - 1) / stride) + 1
    }
    public static func segments(seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return segments(frames: Int64((seconds * Double(modelRate)).rounded(.up)))
    }
    /// Bytes of one stem (Int16 stereo at 48 kHz, 192,000 B/s) plus its CAF header.
    public static func stemBytes(seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int64((seconds * Double(outputRate)).rounded(.up)) * 4 + 4_096
    }
}

/// 61 · The stems model pack (integrator decision, BUILD61 §3): one `kind: "model"` entry in the existing
/// `packs.json`, id `stems-model`, installed by `ModelPacks` like the speech models (verify, move into
/// `Models/stems-model/v1/`, never decoded). `minAppBuild` 61, so build 60 never offers it. The sha256 and sizes
/// below are placeholders until group S exports the `.lgdm` and group T uploads it; the server's entry answers first.
public enum StemsModel {
    public static let packID = "stems-model"
    public static let modelID = "htdemucs-4s"
    public static let version = 1
    public static let file = "htdemucs-4s.lgdm"
    /// About 81 MB of f16 weights (design: "Download 81 MB · uses 81 MB").
    public static let placeholderBytes: Int64 = 81_000_000
    public static let placeholderSha256 = String(repeating: "0", count: 64)
    /// The model card's licence line (pack detail, Settings › About, docs/STEMS.md).
    public static let credit = "HTDemucs v4 (Demucs, Meta AI researchers) and the demucs.cpp port, MIT. Trained on MUSDB18-HQ and about 800 further songs its authors did not disclose."

    public static var defaultPack: SoundPack {
        let model = ModelInfo(engine: "StemsDSP", engineVersion: "1", file: file, sha256: placeholderSha256, bytes: placeholderBytes, languages: [],
                              parameters: 41_000_000, quantization: "f16", licence: "MIT", memoryBytes: 350_000_000)
        return SoundPack(id: packID, version: version, instruments: [], downloadBytes: model.bytes, installBytes: model.bytes, manifestSha256: "",
                         minAppBuild: 61, file: "\(packID)-v\(version).lgdm", archiveSha256: model.sha256,
                         titles: ["en": "Stem separation", "ru": "Разделение на стемы"], credits: [credit], licences: ["MIT"],
                         kind: ModelPacks.kind, model: model)
    }
}
