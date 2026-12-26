import AudioDSP
import Foundation
import StemsDSP

// MARK: - 61 · The separation runner (BUILD61_ARCHITECT §A1.1, §A1.4; group T)
//
// One job, on a worker thread: a reading pass for the model's normalisation, then segment after segment through the
// engine (group S's `lg_stems_*`, or a fixture engine in tests and UI tests), each finished stretch resampled
// 44.1 → 48 kHz, dithered to Int16 and appended to its stem's CAF. After every segment the files are synced and a
// checkpoint is written (the engine's own state plus ours), so a job that is stopped, killed or expired continues
// from the last finished segment and writes the same bytes an uninterrupted run would. The app (`StemSeparator`)
// decides when to run, pause, stop and resume; nothing here touches the UI or the audio thread.
//
// The resampler and the CAF writer are ours rather than `lg_resampler_*`/`lg_caf_*`: a resumed job must reopen a
// half-written CAF and continue its resampler mid-stream, which needs state we can save and restore.
//
// 84: the loops over samples are `while` loops. In a debug build (every interface test) stepping through a `for … in` range
// took four fifths of the separation's time: 12 s for a chunk of the fixture on an Intel machine.

/// The song as the engine reads it: interleaved stereo at 44.1 kHz, random access by frame.
public protocol StemSourceReading: AnyObject {
    /// Frames at 44.1 kHz (the range of the source the set covers).
    var frames: Int64 { get }
    /// Writes frames [start, start + count) into `buffer` (2 × count floats) with zeros where the source ends;
    /// returns the frames that came from the source. Throws `StemSeparationFailure.gone` when the file vanished.
    func read(from start: Int64, count: Int, into buffer: UnsafeMutablePointer<Float>) throws -> Int
}

/// A source held in memory (tests).
public final class MemoryStemSource: StemSourceReading {
    public let samples: [Float]
    public init(interleaved: [Float]) { samples = interleaved }
    public var frames: Int64 { Int64(samples.count / 2) }
    public func read(from start: Int64, count: Int, into buffer: UnsafeMutablePointer<Float>) throws -> Int {
        buffer.update(repeating: 0, count: count * 2)
        guard count > 0, start >= 0, start < frames else { return 0 }
        let available = Int(min(Int64(count), frames - start))
        samples.withUnsafeBufferPointer { source in
            buffer.update(from: source.baseAddress! + Int(start) * 2, count: available * 2)
        }
        return available
    }
}

/// A synthetic song for the UI fixtures (`--stems-fixture`): a chord pad and a click at `bpm`, computed on demand so a
/// long fixture never sits in memory. Never presented as a real recording.
public final class ProceduralStemSource: StemSourceReading {
    public let frames: Int64
    public let bpm: Double
    public init(seconds: Double, bpm: Double) { frames = StemSeparation.frames44k(seconds: seconds); self.bpm = bpm }
    public func read(from start: Int64, count: Int, into buffer: UnsafeMutablePointer<Float>) throws -> Int {
        buffer.update(repeating: 0, count: count * 2)
        guard count > 0, start >= 0, start < frames else { return 0 }
        let available = Int(min(Int64(count), frames - start))
        let rate = Double(StemSeparation.modelRate), beat = 60 / bpm
        var index = 0
        while index < available {
            let time = Double(start + Int64(index)) / rate
            let phase = time.truncatingRemainder(dividingBy: beat)
            let click = phase < 0.03 ? Float(0.5 * (1 - phase / 0.03)) * Float(sin(2 * Double.pi * 1_000 * time)) : 0
            let pad = Float(0.12 * sin(2 * Double.pi * 220 * time) + 0.08 * sin(2 * Double.pi * 277.18 * time))
            buffer[index * 2] = pad + click
            buffer[index * 2 + 1] = pad * 0.9 + click
            index += 1
        }
        return available
    }
}

// MARK: - Engines

/// A separation engine: the C++ port behind `GrillaStems.h`, or a fixture. Output stems are in model order (drums,
/// bass, other, vocals), stem `s` interleaved stereo at `output + s × capacity × 2`.
public protocol StemEngine: AnyObject {
    var segmentCount: Int { get }
    var segmentFrames: Int { get }
    func segmentStart(_ index: Int) -> Int64
    /// Runs segment `index` on `segmentFrames` interleaved stereo frames; returns the frames that became final.
    func run(_ index: Int, input: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>, capacity: Int) throws -> (first: Int64, count: Int)
    /// The frames still held after the last segment.
    func flush(output: UnsafeMutablePointer<Float>, capacity: Int) throws -> (first: Int64, count: Int)
    /// The engine's checkpoint (the C++ job's state, about 3 MB).
    func save(to url: URL) throws
    /// Seconds the last segment took inside the engine (0 when it does not say).
    var lastSegmentSeconds: Double { get }
}

/// Makes and restores the engine of a job.
public protocol StemEngineFactory: Sendable {
    func make(frames44k: Int64, mean: Float, std: Float) throws -> any StemEngine
    func restore(from url: URL) throws -> any StemEngine
}

/// Group S's HTDemucs port. Every failure to open or create is `StemSeparationFailure.engine`: the caller has already
/// checked the model file's sha256, so a refusal means the engine is not available in this build.
public final class LGStemEngine: StemEngine, @unchecked Sendable {
    private let model: OpaquePointer
    private let job: OpaquePointer
    public let segmentFrames: Int

    public static func options(threads: Int32, attentionRows: Int32) -> LGStemsOptions {
        var options = LGStemsOptions()
        options.threads = threads; options.attentionRows = attentionRows; options.overlap = 0.25; options.memoryLimitBytes = 0
        return options
    }
    /// True when the engine opens `modelURL` (false with the step-0 stub or a model it refuses).
    public static func canOpen(_ modelURL: URL) -> Bool {
        guard let model = lg_stems_open(modelURL.path, 0) else { return false }
        lg_stems_close(model)
        return true
    }

    public init(modelURL: URL, frames44k: Int64, mean: Float, std: Float, options: LGStemsOptions) throws {
        guard let model = lg_stems_open(modelURL.path, 0) else { throw StemSeparationFailure.engine }
        var copy = options
        guard let job = lg_stems_job_create(model, frames44k, mean, std, &copy) else { lg_stems_close(model); throw StemSeparationFailure.memory }
        self.model = model; self.job = job
        segmentFrames = Self.segmentFrames(model)
    }
    public init(modelURL: URL, checkpoint: URL, options: LGStemsOptions) throws {
        guard let model = lg_stems_open(modelURL.path, 0) else { throw StemSeparationFailure.engine }
        var copy = options
        guard let job = lg_stems_job_restore(model, checkpoint.path, &copy) else { lg_stems_close(model); throw StemSeparationFailure.stopped }
        self.model = model; self.job = job
        segmentFrames = Self.segmentFrames(model)
    }
    deinit { lg_stems_job_destroy(job); lg_stems_close(model) }

    private static func segmentFrames(_ model: OpaquePointer) -> Int {
        var info = LGStemsModelInfo()
        return lg_stems_info(model, &info) == 1 && info.segmentFrames > 0 ? Int(info.segmentFrames) : StemSeparation.segmentFrames
    }
    public var segmentCount: Int { Int(lg_stems_job_segments(job)) }
    public func segmentStart(_ index: Int) -> Int64 { lg_stems_job_segment_start(job, Int32(index)) }
    public func run(_ index: Int, input: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>, capacity: Int) throws -> (first: Int64, count: Int) {
        var first: Int64 = 0
        let count = lg_stems_job_run(job, Int32(index), input, output, Int64(capacity), &first)
        guard count >= 0 else { throw StemSeparationFailure.memory }
        return (first, Int(count))
    }
    public func flush(output: UnsafeMutablePointer<Float>, capacity: Int) throws -> (first: Int64, count: Int) {
        var first: Int64 = 0
        let count = lg_stems_job_flush(job, output, Int64(capacity), &first)
        guard count >= 0 else { throw StemSeparationFailure.memory }
        return (first, Int(count))
    }
    public func save(to url: URL) throws {
        guard lg_stems_job_save(job, url.path) == 1 else { throw StemSeparationFailure.space }
    }
    public var lastSegmentSeconds: Double {
        var stats = LGStemsStats()
        return lg_stems_job_stats(job, &stats) == 1 ? stats.lastSegmentSeconds : 0
    }
}

/// The factory of the real engine.
public struct LGStemEngineFactory: StemEngineFactory {
    public let modelURL: URL
    public let threads: Int32
    public let attentionRows: Int32
    public init(modelURL: URL, threads: Int32, attentionRows: Int32) { self.modelURL = modelURL; self.threads = threads; self.attentionRows = attentionRows }
    public func make(frames44k: Int64, mean: Float, std: Float) throws -> any StemEngine {
        try LGStemEngine(modelURL: modelURL, frames44k: frames44k, mean: mean, std: std, options: LGStemEngine.options(threads: threads, attentionRows: attentionRows))
    }
    public func restore(from url: URL) throws -> any StemEngine {
        try LGStemEngine(modelURL: modelURL, checkpoint: url, options: LGStemEngine.options(threads: threads, attentionRows: attentionRows))
    }
}

/// A deterministic stand-in engine for tests and the UI fixtures: each stem is the input times a weight (drums, bass,
/// other, vocals), segments overlap as the real job's do, and each finishes after `secondsPerSegment`. It can fail
/// at a segment with a chosen failure (`oom` → `.memory`).
public final class FixtureStemEngine: StemEngine, @unchecked Sendable {
    public let frames: Int64
    public let segmentFrames: Int
    public let weights: [Float]
    public let secondsPerSegment: Double
    public let failure: (segment: Int, failure: StemSeparationFailure)?
    private var stride: Int { max(1, segmentFrames * 3 / 4) }
    private var next = 0
    public private(set) var lastSegmentSeconds: Double = 0

    public static let standardWeights: [Float] = [0.1, 0.2, 0.3, 0.4]
    public static let instrumentalWeights: [Float] = [0.3, 0.3, 0.399, 0.001]

    public init(frames44k: Int64, segmentFrames: Int = StemSeparation.segmentFrames, weights: [Float] = FixtureStemEngine.standardWeights,
                secondsPerSegment: Double = 0, failure: (segment: Int, failure: StemSeparationFailure)? = nil, next: Int = 0) {
        frames = frames44k; self.segmentFrames = max(16, segmentFrames); self.weights = weights.count == 4 ? weights : Self.standardWeights
        self.secondsPerSegment = secondsPerSegment; self.failure = failure; self.next = next
    }
    public var segmentCount: Int {
        guard frames > 0 else { return 0 }
        guard frames > Int64(segmentFrames) else { return 1 }
        return Int((frames - Int64(segmentFrames) + Int64(stride) - 1) / Int64(stride)) + 1
    }
    public func segmentStart(_ index: Int) -> Int64 { Int64(index * stride) }
    public func run(_ index: Int, input: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>, capacity: Int) throws -> (first: Int64, count: Int) {
        guard index == next, index < segmentCount else { throw StemSeparationFailure.engine }
        if let failure, failure.segment == index { throw failure.failure }
        let started = Date()
        if secondsPerSegment > 0 { Thread.sleep(forTimeInterval: secondsPerSegment) }
        let first = segmentStart(index)
        let end = index + 1 < segmentCount ? segmentStart(index + 1) : frames
        let count = Int(min(Int64(capacity), max(0, end - first)))
        for stem in 0..<4 {
            let block = output + stem * capacity * 2, weight = weights[stem]
            var sample = 0
            while sample < count * 2 { block[sample] = input[sample] * weight; sample += 1 }
        }
        next = index + 1
        lastSegmentSeconds = max(secondsPerSegment, Date().timeIntervalSince(started))
        return (first, count)
    }
    public func flush(output: UnsafeMutablePointer<Float>, capacity: Int) throws -> (first: Int64, count: Int) { (frames, 0) }
    public func save(to url: URL) throws {
        try JSONEncoder().encode(["next": next, "frames": Int(frames)]).write(to: url, options: .atomic)
    }
}

public struct FixtureStemEngineFactory: StemEngineFactory {
    public let segmentFrames: Int
    public let weights: [Float]
    public let secondsPerSegment: Double
    public let failAt: Int?
    public let failure: StemSeparationFailure
    public init(segmentFrames: Int = StemSeparation.segmentFrames, weights: [Float] = FixtureStemEngine.standardWeights, secondsPerSegment: Double = 0,
                failAt: Int? = nil, failure: StemSeparationFailure = .memory) {
        self.segmentFrames = segmentFrames; self.weights = weights; self.secondsPerSegment = secondsPerSegment; self.failAt = failAt; self.failure = failure
    }
    public func make(frames44k: Int64, mean: Float, std: Float) throws -> any StemEngine {
        FixtureStemEngine(frames44k: frames44k, segmentFrames: segmentFrames, weights: weights, secondsPerSegment: secondsPerSegment,
                          failure: failAt.map { ($0, failure) })
    }
    public func restore(from url: URL) throws -> any StemEngine {
        guard let saved = try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: url)), let next = saved["next"], let frames = saved["frames"] else {
            throw StemSeparationFailure.stopped
        }
        return FixtureStemEngine(frames44k: Int64(frames), segmentFrames: segmentFrames, weights: weights, secondsPerSegment: secondsPerSegment,
                                 failure: failAt.map { ($0, failure) }, next: next)
    }
}

// MARK: - Resampling 44.1 → 48 kHz

/// A Kaiser-windowed sinc resampler from 44.1 to 48 kHz (160/147), stereo. `studio` has 128 taps: flat to 20 kHz
/// within ±0.05 dB and about 90 dB of image rejection. `draft` (4 taps) is for the UI fixtures only, whose "stems" are
/// synthetic and must finish quickly in debug builds. Its state (the frames it still needs and the counters) is a
/// small value the checkpoint keeps, so a resumed job continues mid-stream with identical output.
public struct StemResampler: Sendable {
    public enum Quality: String, Codable, Sendable {
        case studio, draft
        var half: Int { self == .studio ? 64 : 2 }
    }
    public struct State: Codable, Equatable, Sendable {
        public var quality: Quality = .studio
        /// Input frames received and output frames produced so far.
        public var consumed: Int64 = 0
        public var produced: Int64 = 0
        /// Interleaved stereo input from `historyStart` to `consumed − 1`.
        public var historyStart: Int64 = 0
        public var history: [Float] = []
        public init(quality: Quality = .studio) { self.quality = quality }
    }
    static let up = 160, down = 147
    static let cutoff = 21_000.0 / 22_050.0
    static let beta = 9.3
    /// `up` phases × `2 × half` coefficients; each phase sums to 1.
    static func makeTable(half: Int) -> [Float] {
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0, k = 1.0
            while term > 1e-12 * sum { term *= (x / (2 * k)) * (x / (2 * k)); sum += term; k += 1 }
            return sum
        }
        let taps = half * 2, denominator = bessel(beta)
        var values = [Float](repeating: 0, count: up * taps)
        for phase in 0..<up {
            var row = [Double](repeating: 0, count: taps), total = 0.0
            for tap in 0..<taps {
                let t = Double(tap - (half - 1)) - Double(phase) / Double(up)
                let x = Double.pi * cutoff * t
                let sinc = abs(t) < 1e-12 ? 1 : sin(x) / x
                let ratio = t / Double(half)
                let window = abs(ratio) >= 1 ? 0 : bessel(beta * (1 - ratio * ratio).squareRoot()) / denominator
                row[tap] = sinc * window
                total += row[tap]
            }
            for tap in 0..<taps { values[phase * taps + tap] = Float(row[tap] / total) }
        }
        return values
    }
    static let studioTable = makeTable(half: Quality.studio.half)
    static let draftTable = makeTable(half: Quality.draft.half)

    public private(set) var state: State
    public init(state: State = State()) { self.state = state }
    public init(quality: Quality) { state = State(quality: quality) }

    /// Appends input frames and returns the output frames that are now complete.
    public mutating func process(_ input: UnsafeBufferPointer<Float>) -> [Float] {
        state.history.append(contentsOf: input)
        state.consumed += Int64(input.count / 2)
        return produce(limit: nil)
    }

    /// Feeds the zeros the last outputs need and returns everything up to `totalOutput` frames.
    public mutating func finish(totalOutput: Int64) -> [Float] {
        guard totalOutput > state.produced else { return [] }
        let lastQ = (totalOutput - 1) * Int64(Self.down) / Int64(Self.up)
        let needed = lastQ + Int64(state.quality.half) + 1 - state.consumed
        if needed > 0 {
            state.history.append(contentsOf: [Float](repeating: 0, count: Int(needed) * 2))
            state.consumed += needed
        }
        return produce(limit: totalOutput)
    }

    private mutating func produce(limit: Int64?) -> [Float] {
        var output: [Float] = []
        let up = Int64(Self.up), down = Int64(Self.down), half = Int64(state.quality.half), taps = state.quality.half * 2
        var n = state.produced
        let historyStart = state.historyStart, consumed = state.consumed
        let table = state.quality == .studio ? Self.studioTable : Self.draftTable
        table.withUnsafeBufferPointer { table in
            state.history.withUnsafeBufferPointer { history in
                while limit.map({ n < $0 }) ?? true {
                    let position = n * down, q = position / up, phase = Int(position % up)
                    guard q + half < consumed else { break }
                    var left: Float = 0, right: Float = 0
                    let base = phase * taps
                    let firstInput = q - (half - 1)
                    // Frames before the song's start are silence.
                    var tap = Int(max(0, -firstInput))
                    while tap < taps {
                        let index = firstInput + Int64(tap)
                        let offset = Int(index - historyStart) * 2
                        let weight = table[base + tap]
                        left += history[offset] * weight
                        right += history[offset + 1] * weight
                        tap += 1
                    }
                    output.append(left); output.append(right)
                    n += 1
                }
            }
        }
        state.produced = n
        // Keep only the frames the next output still needs.
        let nextFirst = max(0, (n * down) / up - (half - 1))
        if nextFirst > state.historyStart {
            let drop = Int(min(nextFirst - state.historyStart, Int64(state.history.count / 2)))
            state.history.removeFirst(drop * 2)
            state.historyStart += Int64(drop)
        }
        return output
    }
}

// MARK: - Int16 CAF files

/// Writes a stem: CAF, LPCM Int16 little-endian, stereo, 48 kHz, with TPDF dither. The dither noise is a function of
/// the frame index (and a seed per stem), so a resumed file is byte-identical to an uninterrupted one. While it is
/// written the data chunk's size says "unknown" (readable as it grows); `finish` writes the real size.
public final class StemCAFWriter {
    public static let headerBytes = 68
    public let url: URL
    public let rate: Double
    public let seed: UInt64
    public private(set) var frames: Int64
    private let handle: FileHandle

    /// Creates the file, or reopens it at `resumeFrames` (anything after them is cut).
    public init(url: URL, rate: Double = Double(StemSeparation.outputRate), seed: UInt64, resumeFrames: Int64 = 0) throws {
        self.url = url; self.rate = rate; self.seed = seed
        let manager = FileManager.default
        let size = (try? manager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        if resumeFrames > 0, size >= Int64(Self.headerBytes) + resumeFrames * 4 {
            handle = try FileHandle(forUpdating: url)
            try handle.truncate(atOffset: UInt64(Self.headerBytes) + UInt64(resumeFrames) * 4)
            try handle.seekToEnd()
            frames = resumeFrames
        } else {
            try? manager.removeItem(at: url)
            guard manager.createFile(atPath: url.path, contents: Self.header(rate: rate, dataBytes: nil)) else { throw StemSeparationFailure.space }
            handle = try FileHandle(forUpdating: url)
            try handle.seekToEnd()
            frames = 0
        }
    }

    static func header(rate: Double, dataBytes: Int64?) -> Data {
        var data = Data()
        func put(_ value: UInt64, _ count: Int) { for index in stride(from: count - 1, through: 0, by: -1) { data.append(UInt8((value >> (8 * UInt64(index))) & 0xFF)) } }
        data.append(contentsOf: Array("caff".utf8)); put(1, 2); put(0, 2)
        data.append(contentsOf: Array("desc".utf8)); put(32, 8)
        put(rate.bitPattern, 8); data.append(contentsOf: Array("lpcm".utf8))
        put(2, 4)      // little-endian integer
        put(4, 4); put(1, 4); put(2, 4); put(16, 4)
        data.append(contentsOf: Array("data".utf8)); put(dataBytes.map { UInt64($0 + 4) } ?? UInt64.max, 8)
        put(0, 4)      // edit count
        return data
    }

    /// Counter-based noise in [0, 1): the same frame and channel always get the same value.
    static func noise(_ seed: UInt64, _ index: UInt64) -> Float {
        var z = seed &+ index &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Float(z >> 40) / Float(1 << 24)
    }

    /// Appends interleaved stereo floats (−1…1).
    public func append(_ interleaved: UnsafeBufferPointer<Float>) throws {
        let count = interleaved.count / 2
        guard count > 0 else { return }
        var samples = [Int16](repeating: 0, count: count * 2)
        let start = UInt64(frames) * 2
        var index = 0
        while index < count * 2 {
            let position = start + UInt64(index)
            let dither = Self.noise(seed, position * 2) - Self.noise(seed, position * 2 + 1)
            let scaled = max(-1, min(1, interleaved[index])) * 32_767 + dither
            samples[index] = Int16(clamping: Int(scaled.rounded())).littleEndian
            index += 1
        }
        try samples.withUnsafeBytes { bytes in try handle.write(contentsOf: Data(bytes)) }
        frames += Int64(count)
    }
    public func append(_ interleaved: [Float]) throws { try interleaved.withUnsafeBufferPointer { try append($0) } }

    public func sync() { try? handle.synchronize() }

    /// Writes the data size, closes the file and returns its size and sha256.
    public func finish() throws -> (bytes: Int64, sha256: String) {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Self.header(rate: rate, dataBytes: frames * 4))
        try handle.synchronize()
        try handle.close()
        let bytes = Int64(Self.headerBytes) + frames * 4
        return (bytes, try AssetIntegrity.sha256(fileAt: url))
    }
    public func close() { try? handle.synchronize(); try? handle.close() }
}

/// Reads stems back (the notes analysis, the levels, tests): any playable 16-bit CAF `lg_take_check` accepts.
public final class StemCAFReader {
    public let url: URL
    public let rate: Double
    public let channels: Int
    public let frames: Int64
    private let dataOffset: Int64
    private let bigEndian: Bool
    private let handle: FileHandle

    public init(url: URL) throws {
        var info = LGTakeInfo()
        guard lg_take_check(url.path, &info) == 1, info.bits == 16, info.isFloat == 0 else { throw ExportError.invalidArchive }
        self.url = url; rate = Double(info.rate); channels = Int(info.channels); frames = info.frames; dataOffset = info.dataOffset
        bigEndian = info.bigEndian == 1
        handle = try FileHandle(forReadingFrom: url)
    }
    deinit { try? handle.close() }

    /// Frames [start, start + count) as interleaved floats (fewer at the end of the file).
    public func read(from start: Int64, count: Int) throws -> [Float] {
        guard start >= 0, start < frames, count > 0 else { return [] }
        let available = Int(min(Int64(count), frames - start))
        try handle.seek(toOffset: UInt64(dataOffset + start * Int64(channels) * 2))
        let data = try handle.read(upToCount: available * channels * 2) ?? Data()
        let values = data.count / 2
        var result = [Float](repeating: 0, count: values)
        data.withUnsafeBytes { raw in
            for index in 0..<values {
                let low = raw[index * 2], high = raw[index * 2 + 1]
                let bits = bigEndian ? UInt16(low) << 8 | UInt16(high) : UInt16(high) << 8 | UInt16(low)
                result[index] = Float(Int16(bitPattern: bits)) / 32_768
            }
        }
        return result
    }
    /// The same frames as a mono mix.
    public func mono(from start: Int64, count: Int) throws -> [Float] {
        let interleaved = try read(from: start, count: count)
        guard channels == 2 else { return interleaved }
        return Swift.stride(from: 0, to: interleaved.count - 1, by: 2).map { (interleaved[$0] + interleaved[$0 + 1]) / 2 }
    }
}

// MARK: - The job

/// What a running job has done (the progress screen and the system's progress).
public struct StemRunProgress: Equatable, Sendable {
    public enum Phase: String, Sendable { case reading, separating, saving }
    public var phase: Phase
    public var done: Int
    public var total: Int
    /// Seconds each finished segment took (the measured ETA).
    public var segmentSeconds: [Double]
    public init(phase: Phase, done: Int, total: Int, segmentSeconds: [Double]) {
        self.phase = phase; self.done = done; self.total = total; self.segmentSeconds = segmentSeconds
    }
}

public enum StemRunOutcome: Equatable, Sendable {
    case finished([StemFile])
    /// Stopped between segments; `done` finished segments are kept.
    case stopped(done: Int, total: Int)
}

/// Everything a job needs to continue: the engine's checkpoint file, the frames written per stem, the resamplers,
/// the levels and the measurements so far.
public struct StemCheckpoint: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var setID: String
    public var layout: StemLayout
    public var frames44k: Int64
    public var mean: Double
    public var std: Double
    public var total: Int
    public var done: Int
    /// The next 44.1 kHz frame the engine hands back.
    public var next44k: Int64
    /// The engine's checkpoint file in the set folder ("job-12.engine").
    public var engineFile: String
    /// Per stem kind (raw value): 48 kHz frames written, the resampler, the levels.
    public var written: [String: Int64]
    public var resamplers: [String: StemResampler.State]
    public var levels: [String: StemLevels]
    public var segmentSeconds: [Double]
}

/// Runs one separation (worker thread). See the file comment.
public final class StemRunner: @unchecked Sendable {
    public let record: StemSetRecord
    /// The set's folder in the stem library.
    public let folder: URL
    private let source: StemSourceReading
    private let factory: StemEngineFactory
    /// `.draft` only for the UI fixtures (synthetic stems that must finish quickly in debug builds).
    private let quality: StemResampler.Quality

    public init(record: StemSetRecord, folder: URL, source: StemSourceReading, factory: StemEngineFactory, quality: StemResampler.Quality = .studio) {
        self.record = record; self.folder = folder; self.source = source; self.factory = factory; self.quality = quality
    }

    public var checkpointURL: URL { folder.appendingPathComponent(StemLibrary.checkpointFile) }
    func url(_ kind: StemKind) -> URL { folder.appendingPathComponent(kind.rawValue + ".caf") }
    static func seed(_ kind: StemKind) -> UInt64 {
        UInt64(StemKind.allCases.firstIndex(of: kind) ?? 0) &* 0x2545_F491_4F6C_DD1D &+ 0x61
    }

    /// The saved checkpoint when it belongs to this job and its files are there.
    public func savedCheckpoint() -> StemCheckpoint? {
        guard let data = try? Data(contentsOf: checkpointURL), let saved = try? JSONDecoder().decode(StemCheckpoint.self, from: data),
              saved.version == StemCheckpoint.currentVersion, saved.setID == record.id, saved.layout == record.layout, saved.frames44k == source.frames,
              FileManager.default.fileExists(atPath: folder.appendingPathComponent(saved.engineFile).path),
              record.layout.kinds.allSatisfy({ kind in (saved.written[kind.rawValue] ?? 0) == 0 || FileManager.default.fileExists(atPath: url(kind).path) })
        else { return nil }
        return saved
    }

    /// Removes the job's files (stems, checkpoint, engine states).
    public func discard() {
        let manager = FileManager.default
        for kind in StemKind.allCases { try? manager.removeItem(at: url(kind)) }
        try? manager.removeItem(at: checkpointURL)
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".engine") {
            try? manager.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Runs (or continues) the job. `shouldStop` is asked before each segment; `pause` returns seconds to wait before
    /// the next one (heat). Throws a `StemSeparationFailure`.
    public func run(progress: (StemRunProgress) -> Void, shouldStop: () -> Bool, pause: () -> Double = { 0 }) throws -> StemRunOutcome {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var checkpoint: StemCheckpoint
        var engine: any StemEngine
        if let saved = savedCheckpoint(), let restored = try? factory.restore(from: folder.appendingPathComponent(saved.engineFile)) {
            checkpoint = saved; engine = restored
        } else {
            discard()
            guard source.frames > 0 else { throw StemSeparationFailure.unreadable }
            var normalizer = StemNormalizer()
            let chunk = 65_536
            var buffer = [Float](repeating: 0, count: chunk * 2)
            var position: Int64 = 0
            progress(StemRunProgress(phase: .reading, done: 0, total: 0, segmentSeconds: []))
            while position < source.frames {
                if shouldStop() { return .stopped(done: 0, total: 0) }
                let read = try buffer.withUnsafeMutableBufferPointer { pointer in try source.read(from: position, count: chunk, into: pointer.baseAddress!) }
                guard read > 0 else { break }
                buffer.withUnsafeBufferPointer { pointer in normalizer.add(stereo: UnsafeBufferPointer(rebasing: pointer[0..<(read * 2)])) }
                position += Int64(read)
            }
            engine = try factory.make(frames44k: source.frames, mean: Float(normalizer.mean), std: Float(normalizer.std))
            guard engine.segmentCount > 0 else { throw StemSeparationFailure.engine }
            let engineFile = "job-0.engine"
            try engine.save(to: folder.appendingPathComponent(engineFile))
            checkpoint = StemCheckpoint(version: StemCheckpoint.currentVersion, setID: record.id, layout: record.layout, frames44k: source.frames,
                                        mean: normalizer.mean, std: normalizer.std, total: engine.segmentCount, done: 0, next44k: 0, engineFile: engineFile,
                                        written: [:], resamplers: [:], levels: [:], segmentSeconds: [])
            try save(checkpoint)
        }
        let kinds = record.layout.kinds
        var writers: [StemKind: StemCAFWriter] = [:]
        defer { for writer in writers.values { writer.close() } }
        for kind in kinds {
            writers[kind] = try StemCAFWriter(url: url(kind), seed: Self.seed(kind), resumeFrames: checkpoint.written[kind.rawValue] ?? 0)
        }
        var resamplers = Dictionary(uniqueKeysWithValues: kinds.map { kind in (kind, StemResampler(state: checkpoint.resamplers[kind.rawValue] ?? .init(quality: quality))) })
        var levels = Dictionary(uniqueKeysWithValues: kinds.map { kind in (kind, checkpoint.levels[kind.rawValue] ?? StemLevels()) })
        let segmentFrames = engine.segmentFrames
        var input = [Float](repeating: 0, count: segmentFrames * 2)
        var output = [Float](repeating: 0, count: segmentFrames * 2 * 4)
        var mixed = [Float](repeating: 0, count: segmentFrames * 2)

        func write(first: Int64, count: Int) throws {
            guard count > 0 else { return }
            guard first == checkpoint.next44k else { throw StemSeparationFailure.engine }
            let usable = Int(min(Int64(count), max(0, checkpoint.frames44k - first)))
            for kind in kinds {
                let chunk: [Float] = output.withUnsafeBufferPointer { out in
                    mixed.withUnsafeMutableBufferPointer { scratch in
                        Self.stem(kind, from: out, capacity: segmentFrames, frames: usable, scratch: scratch)
                        return resamplers[kind]!.process(UnsafeBufferPointer(rebasing: scratch[0..<(usable * 2)]))
                    }
                }
                chunk.withUnsafeBufferPointer { levels[kind]!.add($0) }
                try writers[kind]!.append(chunk)
            }
            checkpoint.next44k = first + Int64(count)
        }

        var index = checkpoint.done
        progress(StemRunProgress(phase: .separating, done: index, total: checkpoint.total, segmentSeconds: checkpoint.segmentSeconds))
        while index < checkpoint.total {
            if shouldStop() { return .stopped(done: index, total: checkpoint.total) }
            let wait = pause()
            if wait > 0 { Thread.sleep(forTimeInterval: wait); if shouldStop() { return .stopped(done: index, total: checkpoint.total) } }
            let start = engine.segmentStart(index)
            _ = try input.withUnsafeMutableBufferPointer { pointer in try source.read(from: start, count: segmentFrames, into: pointer.baseAddress!) }
            let began = Date()
            let result = try input.withUnsafeBufferPointer { inPointer in
                try output.withUnsafeMutableBufferPointer { outPointer in
                    try engine.run(index, input: inPointer.baseAddress!, output: outPointer.baseAddress!, capacity: segmentFrames)
                }
            }
            try write(first: result.first, count: result.count)
            let measured = engine.lastSegmentSeconds > 0 ? engine.lastSegmentSeconds : Date().timeIntervalSince(began)
            index += 1
            for writer in writers.values { writer.sync() }
            let engineFile = "job-\(index).engine", previous = checkpoint.engineFile
            try engine.save(to: folder.appendingPathComponent(engineFile))
            checkpoint.done = index
            checkpoint.engineFile = engineFile
            checkpoint.segmentSeconds.append(measured)
            checkpoint.written = Dictionary(uniqueKeysWithValues: kinds.map { kind in (kind.rawValue, writers[kind]!.frames) })
            checkpoint.resamplers = Dictionary(uniqueKeysWithValues: kinds.map { kind in (kind.rawValue, resamplers[kind]!.state) })
            checkpoint.levels = Dictionary(uniqueKeysWithValues: kinds.map { kind in (kind.rawValue, levels[kind]!) })
            try save(checkpoint)
            if previous != engineFile { try? FileManager.default.removeItem(at: folder.appendingPathComponent(previous)) }
            progress(StemRunProgress(phase: .separating, done: index, total: checkpoint.total, segmentSeconds: checkpoint.segmentSeconds))
        }
        let tail = try output.withUnsafeMutableBufferPointer { pointer in try engine.flush(output: pointer.baseAddress!, capacity: segmentFrames) }
        try write(first: tail.first, count: tail.count)
        progress(StemRunProgress(phase: .saving, done: checkpoint.total, total: checkpoint.total, segmentSeconds: checkpoint.segmentSeconds))
        let expected = StemSeparation.outputFrames(frames44k: checkpoint.frames44k)
        var files: [StemFile] = []
        for kind in kinds {
            let rest = resamplers[kind]!.finish(totalOutput: expected)
            rest.withUnsafeBufferPointer { levels[kind]!.add($0) }
            try writers[kind]!.append(rest)
            let frames = writers[kind]!.frames
            let finished = try writers[kind]!.finish()
            writers[kind] = nil
            files.append(StemFile(kind: kind, file: kind.rawValue + ".caf", frames: frames, sha256: finished.sha256,
                                  peakDB: levels[kind]!.peakDB, rmsDB: levels[kind]!.rmsDB, bytes: finished.bytes))
        }
        try? FileManager.default.removeItem(at: checkpointURL)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(checkpoint.engineFile))
        return .finished(files)
    }

    private func save(_ checkpoint: StemCheckpoint) throws {
        do { try JSONEncoder().encode(checkpoint).write(to: checkpointURL, options: .atomic) } catch { throw StemSeparationFailure.space }
    }

    /// The interleaved frames of `kind` from the engine's output (model order: drums, bass, other, vocals); backing is
    /// drums + bass + other.
    static func stem(_ kind: StemKind, from output: UnsafeBufferPointer<Float>, capacity: Int, frames: Int, scratch: UnsafeMutableBufferPointer<Float>) {
        let count = frames * 2
        func block(_ index: Int) -> Int { index * capacity * 2 }
        switch kind {
        case .backing:
            let first = block(0), second = block(1), third = block(2)
            var sample = 0
            while sample < count { scratch[sample] = output[first + sample] + output[second + sample] + output[third + sample]; sample += 1 }
        case .drums, .bass, .other, .vocals:
            let start = block(StemKind.modelOrder.firstIndex(of: kind) ?? 0)
            var sample = 0
            while sample < count { scratch[sample] = output[start + sample]; sample += 1 }
        }
    }
}
