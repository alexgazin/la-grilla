import Foundation

// MARK: - 61 · Stems: the data of a separation (BUILD61_ARCHITECT §A1.2, §A1.4, §A1.5; group T owns this file)
//
// The shared types, the segment plan, the budgets by device class, the ETA rounding, the space formula, the job
// state machine, the source checks and the model pack's entry. The runner that uses them is `StemRunner.swift`;
// the app drives it from `AudioRuntime/StemSeparator.swift`.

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
    /// The lane name in the app's language (`Stems.strings`; English where the table is missing, as in tests).
    public var title: String { NSLocalizedString(titleKey, tableName: "Stems", bundle: .main, value: titleKey, comment: "Stem name") }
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
    /// The file's size in bytes (header included), so a project record can name it exactly. Nil in step-0 records.
    public var bytes: Int64?
    public init(kind: StemKind, file: String, frames: Int64, sha256: String, peakDB: Double, rmsDB: Double, bytes: Int64? = nil) {
        self.kind = kind; self.file = file; self.frames = frames; self.sha256 = sha256; self.peakDB = peakDB; self.rmsDB = rmsDB; self.bytes = bytes
    }
    /// Seconds at the library's 48 kHz.
    public var seconds: Double { Double(frames) / Double(StemSeparation.outputRate) }
}

/// Tempo, key, chords and loudest bars found in the stems (used to build the song).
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
    /// The chord draft of other + bass (seconds of the set), with the confidence the 59 review shows.
    public var chords: [StemChord]?
    /// The vocals stem is almost silent: it sounds like an instrumental (design §1.5 notice).
    public var instrumental: Bool?
    public init(bpm: Double? = nil, firstBeat: Double? = nil, beats: [Double]? = nil, keys: [StemKeyCandidate]? = nil, loudest: Double? = nil,
                chords: [StemChord]? = nil, instrumental: Bool? = nil) {
        self.bpm = bpm; self.firstBeat = firstBeat; self.beats = beats; self.keys = keys; self.loudest = loudest
        self.chords = chords; self.instrumental = instrumental
    }
    /// A tempo the grid can follow (40…240 BPM).
    public var steadyBPM: Double? {
        guard let bpm, bpm.isFinite, (40...240).contains(bpm) else { return nil }
        return bpm
    }
}

public struct StemKeyCandidate: Codable, Equatable, Sendable {
    public var root: Int
    public var minor: Bool
    public var confidence: Double
    public init(root: Int, minor: Bool, confidence: Double) { self.root = root; self.minor = minor; self.confidence = confidence }
}

/// One chord of the draft: where it sounds in the set (seconds) and how sure the transcriber is.
public struct StemChord: Codable, Equatable, Sendable {
    public var onset: Double
    public var duration: Double
    public var chord: Chord
    public var confidence: Double
    public init(onset: Double, duration: Double, chord: Chord, confidence: Double) {
        self.onset = onset; self.duration = duration; self.chord = chord; self.confidence = confidence
    }
}

/// Where a separation stands (design §1.2 rows, §1.5).
public enum StemJobState: Codable, Equatable, Sendable {
    case queued
    case waitingForModel
    case separating(done: Int, total: Int)
    case ready
    case stopped(at: Int, total: Int)
    case failed(reason: String)
    /// "Remove stems (keep the original)": the files are gone, the source stays and can be separated again.
    case removed

    /// Whole percent of the segments done (0 when nothing has started).
    public var percent: Int {
        switch self {
        case .separating(let done, let total), .stopped(let done, let total): StemSeparation.percent(done: done, total: total)
        case .ready: 100
        case .queued, .waitingForModel, .failed, .removed: 0
        }
    }
    /// True while a job holds the runner (separating or waiting for the model).
    public var isActive: Bool {
        switch self {
        case .separating, .waitingForModel: true
        case .queued, .ready, .stopped, .failed, .removed: false
        }
    }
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

    /// The stem of `kind`, when the set has it.
    public func stem(_ kind: StemKind) -> StemFile? { stems.first { $0.kind == kind } }
    /// True when every stem of the layout is on disk (as far as the record knows).
    public var isComplete: Bool { state == .ready && layout.kinds.allSatisfy { stem($0) != nil } }
    /// Bytes the stems take (their recorded sizes, else the formula).
    public var stemBytes: Int64 {
        stems.reduce(0) { total, stem in total + (stem.bytes ?? StemSeparation.stemBytes(seconds: stem.seconds)) }
    }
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
    /// The source sha256 and the model of the set.
    public var source: String { String(set.split(separator: "/").first ?? "") }
    public var model: String { let parts = set.split(separator: "/"); return parts.count > 1 ? String(parts[1]) : "" }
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
        return segments(frames: frames44k(seconds: seconds))
    }
    /// Frames of `seconds` at the model's 44.1 kHz (rounded up).
    public static func frames44k(seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int64((seconds * Double(modelRate)).rounded(.up))
    }
    /// Frames at 48 kHz that `frames44k` become (rounded to the nearest frame): the length of every stem file.
    public static func outputFrames(frames44k: Int64) -> Int64 {
        guard frames44k > 0 else { return 0 }
        return (frames44k * 160 + 73) / 147
    }
    /// Bytes of one stem (Int16 stereo at 48 kHz, 192,000 B/s) plus its CAF header.
    public static func stemBytes(seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int64((seconds * Double(outputRate)).rounded(.up)) * 4 + 4_096
    }
    /// Whole percent of `done` of `total` segments.
    public static func percent(done: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        return max(0, min(100, done * 100 / total))
    }

    /// Whether a source of `seconds` can be separated as it is (design §1.3 errors "Too short", "Longer than 10 minutes").
    public enum SourceCheck: Equatable, Sendable { case ok, tooShort, tooLong }
    public static func check(seconds: Double) -> SourceCheck {
        guard seconds.isFinite, seconds >= minimumSeconds else { return .tooShort }
        return seconds > maximumSeconds ? .tooLong : .ok
    }
}

// MARK: - Device classes, budgets and time (architect A1.4, design §1.5 "Time estimate")

/// The iPhone classes of the time estimate and the memory budget. The design shows three ranges for a 3-minute song;
/// the separation's own measurement replaces them after three segments.
public enum StemDeviceClass: String, Codable, CaseIterable, Sendable {
    /// A13–A14 (iPhone 11, SE 2, 12): "about 3–6 min".
    case slow
    /// A15–A16 (iPhone 13, 14, 15): "about 2–3 min".
    case standard
    /// A17 and newer (iPhone 15 Pro, 16, 17): "about 1–2 min".
    case fast

    /// The class of a device from its machine identifier ("iPhone12,1") and its memory. iPads, Macs and simulators
    /// go by memory.
    public static func from(identifier: String, physicalMemory: UInt64) -> StemDeviceClass {
        let gigabytes = Double(physicalMemory) / 1_073_741_824
        if identifier.hasPrefix("iPhone"), let major = Int(identifier.dropFirst("iPhone".count).split(separator: ",").first ?? "") {
            switch major {
            case ...13: return .slow        // iPhone 11 and SE 2 (12,x), iPhone 12 (13,x)
            case 14, 15: return .standard   // iPhone 13 and SE 3 (14,x), iPhone 14 and 15 (14,7…15,5)
            default: return .fast           // iPhone 15 Pro (16,x), 16 (17,x), 17 (18,x)
            }
        }
        return gigabytes >= 7.5 ? .fast : gigabytes >= 5.5 ? .standard : .slow
    }

    /// Minutes for a 3-minute song before anything is measured (design §1.5).
    public var minutesForThreeMinutes: ClosedRange<Int> {
        switch self {
        case .slow: 3...6
        case .standard: 2...3
        case .fast: 1...2
        }
    }
    /// The range for a song of `seconds`, scaled by its length (at least 1 minute, the top above the bottom).
    public func estimateMinutes(seconds: Double) -> ClosedRange<Int> {
        let base = minutesForThreeMinutes
        guard seconds.isFinite, seconds > 0 else { return base }
        let scale = seconds / 180
        let low = max(1, Int((Double(base.lowerBound) * scale).rounded(.down)))
        let high = max(low + 1, Int((Double(base.upperBound) * scale).rounded(.up)))
        return low...high
    }
    /// Peak footprint budget of a job (architect A1.4).
    public var footprintBudgetBytes: Int64 {
        switch self {
        case .slow: 350_000_000
        case .standard: 450_000_000
        case .fast: 600_000_000
        }
    }
    /// Worker threads (2 performance cores on A13–A18); one under heat or Low Power Mode.
    public func threads(lowPower: Bool, thermalSerious: Bool) -> Int32 { lowPower || thermalSerious ? 1 : 2 }
}

/// "Separation is slower than usual on this iPhone" (`stems.notice.slow-device`): A13 class or 3 GB of memory.
public enum StemBudget {
    /// Kept free beyond the job's footprint before it may start (the 59 instrument headroom).
    public static let headroomBytes: Int64 = 350_000_000
    /// Attention rows by default and after "Not enough memory" (slower, smaller).
    public static let attentionRows: Int32 = 256
    public static let smallAttentionRows: Int32 = 128

    public static func slowNotice(_ deviceClass: StemDeviceClass, physicalMemory: UInt64) -> Bool {
        deviceClass == .slow || Double(physicalMemory) / 1_073_741_824 < 3.5
    }
    /// True when a job may start with `availableBytes` of memory (`os_proc_available_memory`).
    public static func memoryFits(availableBytes: Int64, deviceClass: StemDeviceClass, smallChunks: Bool = false) -> Bool {
        let budget = smallChunks ? deviceClass.footprintBudgetBytes * 3 / 4 : deviceClass.footprintBudgetBytes
        return availableBytes >= budget + headroomBytes
    }
}

/// Time left, honest: the class range until three segments are measured, then the measured mean × the segments
/// left, rounded to 10 s under a minute and to 30 s above (no second-by-second countdown; design §1.5).
public enum StemETA {
    public static let measuredAfter = 3

    /// Seconds left, or nil while the time is still the class estimate.
    public static func remainingSeconds(done: Int, total: Int, segmentSeconds: [Double]) -> Double? {
        let measured = segmentSeconds.filter { $0.isFinite && $0 > 0 }
        guard done >= measuredAfter, measured.count >= measuredAfter, total > done else { return total > 0 && done >= total ? 0 : nil }
        let recent = measured.suffix(8)
        let mean = recent.reduce(0, +) / Double(recent.count)
        return mean * Double(total - done)
    }
    /// The rounding of the design: 10 s steps under a minute (never 0 while work is left), 30 s steps above.
    public static func rounded(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        if seconds < 60 { return max(10, Int((seconds / 10).rounded()) * 10) }
        return max(60, Int((seconds / 30).rounded()) * 30)
    }
}

/// Room for a separation (design §1.3 "Not enough space"; the 59 pack rule): the stems, the model when it is not
/// installed yet, and 500 MB to spare.
public enum StemSpace {
    public static let reserveBytes: Int64 = 500_000_000

    public static func stemsBytes(seconds: Double, layout: StemLayout) -> Int64 {
        StemSeparation.stemBytes(seconds: seconds) * Int64(layout.kinds.count)
    }
    public static func requiredBytes(seconds: Double, layout: StemLayout, modelBytes: Int64?) -> Int64 {
        stemsBytes(seconds: seconds, layout: layout) + max(0, modelBytes ?? 0) + reserveBytes
    }
    public static func fits(seconds: Double, layout: StemLayout, modelBytes: Int64?, freeBytes: Int64) -> Bool {
        freeBytes >= requiredBytes(seconds: seconds, layout: layout, modelBytes: modelBytes)
    }
}

/// Why a song could not be read or separated (design §1.3 and §1.5 error tables; `stems.error.<kind>`).
public enum StemSeparationFailure: String, Error, Codable, CaseIterable, Sendable {
    /// Apple Music and other protected files.
    case protected
    /// AVFoundation could not read it as audio.
    case unreadable
    /// A video without sound.
    case noAudio = "no-audio"
    /// Shorter than 10 s.
    case short
    /// Longer than 10 minutes (take a part).
    case long
    /// Not enough space for the stems, the model and the reserve.
    case space
    /// Not enough memory (retry with smaller chunks).
    case memory
    /// iOS stopped it (continue from the last finished segment).
    case stopped
    /// The song file vanished while it ran.
    case gone
    /// The model files are damaged (download again).
    case model
    /// The separation engine refused a healthy model (not available in this build).
    case engine

    /// The accessibility identifier of the error card.
    public var identifier: String { "stems.error." + rawValue }
}

/// The job's state machine (design §1.2 rows): queued → waiting for the model → separating → stopped → resumed →
/// ready, or failed; ready → removed (the source stays) → separating again.
public struct StemJobMachine: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        /// Separation asked for; `modelReady` false waits for the download.
        case start(modelReady: Bool, total: Int)
        /// The model finished installing.
        case modelReady
        /// Segments finished so far (only forward, by one or more).
        case progress(done: Int)
        /// "Stop", the system's cancel or the app going away: finished segments are kept.
        case stop
        /// "Continue" from `done` finished segments (the checkpoint's count).
        case resume(done: Int, modelReady: Bool)
        /// The last segment and the files are finished.
        case finish
        case fail(String)
        /// "Remove stems (keep the original)".
        case removeStems
    }

    public private(set) var state: StemJobState
    /// Segments of the job (known from `start`).
    public private(set) var total: Int
    /// Finished segments the job continues from when the model arrives.
    public private(set) var done: Int

    public init(state: StemJobState = .queued) {
        self.state = state
        switch state {
        case .separating(let done, let total), .stopped(let done, let total): self.done = done; self.total = total
        default: done = 0; total = 0
        }
    }

    /// Applies `event`; false (and no change) when it does not apply in the current state.
    @discardableResult public mutating func send(_ event: Event) -> Bool {
        switch (state, event) {
        case (.queued, .start(let ready, let count)), (.removed, .start(let ready, let count)), (.failed, .start(let ready, let count)):
            guard count > 0 else { return false }
            total = count; done = 0
            state = ready ? .separating(done: 0, total: count) : .waitingForModel
        case (.waitingForModel, .modelReady):
            state = .separating(done: done, total: total)
        case (.separating(let now, let count), .progress(let next)):
            guard next > now, next <= count else { return false }
            done = next; state = .separating(done: next, total: count)
        case (.separating(let now, let count), .stop):
            done = now; state = .stopped(at: now, total: count)
        case (.waitingForModel, .stop):
            state = .stopped(at: done, total: total)
        case (.stopped(_, let count), .resume(let from, let ready)):
            guard from >= 0, from <= count else { return false }
            total = count; done = from
            state = ready ? .separating(done: from, total: count) : .waitingForModel
        case (.failed, .resume(let from, let ready)):
            guard total > 0, from >= 0, from <= total else { return false }
            done = from
            state = ready ? .separating(done: from, total: total) : .waitingForModel
        case (.separating(let now, let count), .finish):
            guard now == count else { return false }
            done = count; state = .ready
        case (.separating, .fail(let reason)), (.waitingForModel, .fail(let reason)), (.queued, .fail(let reason)), (.stopped, .fail(let reason)):
            state = .failed(reason: reason)
        case (.ready, .removeStems), (.stopped, .removeStems), (.failed, .removeStems):
            done = 0; state = .removed
        default:
            return false
        }
        return true
    }
}

// MARK: - Levels and the input normalisation

/// Peak and RMS of a stem as it is written (`StemFile.peakDB`, `rmsDB`).
public struct StemLevels: Codable, Equatable, Sendable {
    public private(set) var peak: Float = 0
    public private(set) var sumSquares: Double = 0
    public private(set) var samples: Int64 = 0
    public init() {}
    public mutating func add(_ buffer: UnsafeBufferPointer<Float>) {
        var squares = 0.0, top = peak
        for value in buffer { let magnitude = abs(value); if magnitude > top { top = magnitude }; squares += Double(value) * Double(value) }
        peak = top; sumSquares += squares; samples += Int64(buffer.count)
    }
    public static func decibels(_ amplitude: Double) -> Double { amplitude > 1e-6 ? 20 * log10(amplitude) : -120 }
    public var peakDB: Double { Self.decibels(Double(peak)) }
    public var rmsDB: Double { samples > 0 ? Self.decibels((sumSquares / Double(samples)).squareRoot()) : -120 }
}

/// The model's input normalisation (architect A1.3): mean and standard deviation of the source's mono mix over the
/// whole source, found in the reading pass (Welford, so the order of chunks never changes the result much).
public struct StemNormalizer: Codable, Equatable, Sendable {
    public private(set) var count: Int64 = 0
    public private(set) var mean: Double = 0
    public private(set) var m2: Double = 0
    public init() {}
    /// Adds interleaved stereo frames.
    public mutating func add(stereo buffer: UnsafeBufferPointer<Float>) {
        var index = 0
        while index + 1 < buffer.count {
            let value = (Double(buffer[index]) + Double(buffer[index + 1])) / 2
            count += 1
            let delta = value - mean
            mean += delta / Double(count)
            m2 += delta * (value - mean)
            index += 2
        }
    }
    /// The unbiased standard deviation (as `torch.std`), never below 1e-5 so silence cannot divide by zero.
    public var std: Double { count > 1 ? max(1e-5, (m2 / Double(count - 1)).squareRoot()) : 1 }
}

/// 61 · The stems model pack (integrator decision, BUILD61 §3): one `kind: "model"` entry in the existing
/// `packs.json`, id `stems-model`, installed by `ModelPacks` like the speech models (verify, move into
/// `Models/stems-model/v1/`, never decoded). `minAppBuild` 61, so build 60 never offers it. The sha256 and sizes
/// below are group S's exported `.lgdm` (84,046,464 bytes); the server's entry answers first.
public enum StemsModel {
    public static let packID = "stems-model"
    public static let modelID = "htdemucs-4s"
    public static let version = 1
    public static let file = "htdemucs-4s.lgdm"
    /// About 81 MB of f16 weights (design: "Download 81 MB · uses 81 MB").
    public static let placeholderBytes: Int64 = 81_000_000
    public static let placeholderSha256 = String(repeating: "0", count: 64)
    /// Group S's export of the HTDemucs v4 checkpoint (`scripts/stems/README.md`): file size and sha256.
    public static let modelBytes: Int64 = 84_046_464
    public static let modelSha256 = "6d559157107769372dbe73c4626d0d3fe7eb32e29347cc15b16642044e30d156"
    /// The model card's licence line (pack detail, Settings › About, docs/STEMS.md).
    public static let credit = "HTDemucs v4 (Demucs, Meta AI researchers), MIT, in our own C++ port. Trained on MUSDB18-HQ and about 800 further songs its authors did not disclose."

    public static var defaultPack: SoundPack {
        let model = ModelInfo(engine: "StemsDSP", engineVersion: "1", file: file, sha256: modelSha256, bytes: modelBytes, languages: [],
                              parameters: 41_984_456, quantization: "f16", licence: "MIT", memoryBytes: 200_000_000)
        return SoundPack(id: packID, version: version, instruments: [], downloadBytes: model.bytes, installBytes: model.bytes, manifestSha256: "",
                         minAppBuild: 61, file: "\(packID)-v\(version).lgdm", archiveSha256: model.sha256,
                         titles: ["en": "Stem separation", "ru": "Разделение на стемы"], credits: [credit], licences: ["MIT"],
                         kind: ModelPacks.kind, model: model)
    }

    /// The entry to use: the server's model entry for `stems-model` that this build may install, else ours.
    public static func pack(in modelCatalog: [SoundPack], appBuild: Int) -> SoundPack {
        modelCatalog.first { $0.id == packID && ModelPacks.isModel($0) && $0.minAppBuild <= appBuild } ?? defaultPack
    }
    /// True while the sha256 is still the placeholder (the weights are not exported yet): nothing can be downloaded.
    public static func isPlaceholder(_ pack: SoundPack) -> Bool { pack.model?.sha256 == placeholderSha256 }
}
