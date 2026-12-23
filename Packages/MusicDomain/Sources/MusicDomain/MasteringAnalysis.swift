import Foundation
import AudioDSP

// MARK: - 61 · Mastering 2.0: "Measure the whole song" (BUILD61_ARCHITECT §A5.3–§A5.4; group M)
//
// Two offline renders, then everything else from them without rendering again:
// 1. the song as it exports without mastering ("A · Before"): its loudness, peak, range and width;
// 2. the master stage's input: the same song with no glue, no limiter and the fader at −20 dB (so nothing clips),
//    kept in a temporary 24-bit file.
// Each proposal then runs the C++ master stage over that input exactly as the kernel will (`lg_master2_offline_*`,
// the same code, followed by the fader), measures the result (`lg_loudness_*`, BS.1770-4 and EBU 3342) and
// corrects the gain once (A5.3); choosing another target or turning a control re-runs only this step. The stored
// gain is what the kernel plays live and in exports, so live equals export.

/// What a measurement says about one version of the song.
public struct LoudnessReport: Equatable, Sendable {
    public var integratedLUFS: Double
    public var truePeakDBTP: Double
    /// EBU 3342, LU.
    public var loudnessRange: Double
    /// −1…1 (1 = mono, below 0 parts cancel in mono).
    public var correlation: Double
    public var samplePeakDBFS: Double
    /// Song ticks where the loudest 8 bars start.
    public var loudestTick: Int
    public init(integratedLUFS: Double, truePeakDBTP: Double, loudnessRange: Double, correlation: Double, samplePeakDBFS: Double, loudestTick: Int) {
        self.integratedLUFS = integratedLUFS; self.truePeakDBTP = truePeakDBTP; self.loudnessRange = loudnessRange
        self.correlation = correlation; self.samplePeakDBFS = samplePeakDBFS; self.loudestTick = loudestTick
    }
    /// The song is silent (nothing above the absolute gate).
    public var isSilent: Bool { !integratedLUFS.isFinite || integratedLUFS <= -70 }
    /// "dense" under 4 LU, "lively" up to 10, "very dynamic" above (design §5.4).
    public enum Dynamics: String, Sendable { case dense, lively, veryDynamic }
    public var dynamics: Dynamics { loudnessRange < 4 ? .dense : loudnessRange <= 10 ? .lively : .veryDynamic }
    /// Holds up in mono (correlation not below 0).
    public var holdsUpInMono: Bool { correlation >= 0 }
}

/// A measured song, ready for proposals.
public struct MasteringSource: Sendable {
    /// The song's revision when it was measured.
    public var revision: Int
    /// The song as it exports without mastering.
    public var before: LoudnessReport
    /// The master stage's input (24-bit WAV, the fader at `inputFaderDB`); nil for UI fixtures, which use a model.
    public var masterInput: URL?
    public var inputFaderDB: Double
    /// The project's master gain when measured (the kernel applies it after the stage).
    public var faderDB: Double
    public var bpm: Double
    public var lengthTicks: Int
    /// A fixture's model of how the song responds (nil for a real measurement).
    public var fixture: MasteringFixture?
    public init(revision: Int, before: LoudnessReport, masterInput: URL?, inputFaderDB: Double = MasteringMeasure.inputFaderDB, faderDB: Double,
                bpm: Double, lengthTicks: Int, fixture: MasteringFixture? = nil) {
        self.revision = revision; self.before = before; self.masterInput = masterInput; self.inputFaderDB = inputFaderDB
        self.faderDB = faderDB; self.bpm = bpm; self.lengthTicks = lengthTicks; self.fixture = fixture
    }
    /// Removes the temporary input file.
    public func discard() { if let masterInput { try? FileManager.default.removeItem(at: masterInput) } }
}

/// The one-line advice under the controls (design §5.7), most important first.
public enum MasteringAdvice: String, Equatable, Sendable {
    case silent, tooLoud = "too-loud", mono, quiet, louder, quieter, ready
}

/// A setting with its gain and measurement filled, and what it does.
public struct MasteringProposal: Equatable, Sendable {
    public var mastering: Mastering
    public var after: LoudnessReport
    public var before: LoudnessReport
    /// The true-peak ceiling's deepest reduction (dB).
    public var squeezeDB: Double
    /// The make-up the target asked for before the squeeze limit (the advice says when it stopped short).
    public var wantedGainDB: Double
    public var advice: MasteringAdvice
    /// LUFS(B) − LUFS(A) for the matched A/B.
    public var matchDB: Double { MasteringAudition.matchDB(after: after.integratedLUFS, before: before.integratedLUFS) }
}

public enum MasteringError: Error, Equatable { case silent, unreadable, renderFailed }

// MARK: - Streaming loudness (the C++ analysis)

/// BS.1770-4 integrated loudness, EBU 3342 range, true peak, correlation, streamed in chunks (`lg_loudness_*`).
public final class LoudnessAnalysis {
    private let meter: OpaquePointer
    public let rate: Double
    public init?(rate: Double) {
        guard let meter = lg_loudness_create(rate) else { return nil }
        self.meter = meter; self.rate = rate
    }
    deinit { lg_loudness_destroy(meter) }
    public func push(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) { _ = lg_loudness_push(meter, left, right, Int32(count)) }
    public func push(left: [Float], right: [Float], count: Int) {
        left.withUnsafeBufferPointer { l in right.withUnsafeBufferPointer { r in push(left: l.baseAddress!, right: r.baseAddress!, count: count) } }
    }
    public var result: LGLoudnessResult {
        var out = LGLoudnessResult()
        _ = lg_loudness_result(meter, &out)
        return out
    }
    /// The K-weighted mean square of every 100 ms.
    public var blocks: [Float] {
        let count = Int(lg_loudness_blocks(meter, nil, 0))
        guard count > 0 else { return [] }
        var values = [Float](repeating: 0, count: count)
        _ = values.withUnsafeMutableBufferPointer { lg_loudness_blocks(meter, $0.baseAddress, Int64(count)) }
        return values
    }

    /// The report, with the loudest 8 bars found in the 100 ms blocks.
    public func report(bpm: Double, lengthTicks: Int) -> LoudnessReport {
        let r = result
        return LoudnessReport(integratedLUFS: r.integratedLUFS, truePeakDBTP: r.truePeakDBTP, loudnessRange: r.loudnessRange,
                              correlation: r.correlation, samplePeakDBFS: r.samplePeakDBFS,
                              loudestTick: Self.loudestTick(blocks: blocks, blockSeconds: 0.1, bpm: bpm, lengthTicks: lengthTicks))
    }

    /// Where the 8 bars with the highest mean loudness start (bar-aligned, inside the song).
    public static func loudestTick(blocks: [Float], blockSeconds: Double, bpm: Double, lengthTicks: Int) -> Int {
        let barTicks = 4 * ppq, bars = max(1, lengthTicks / barTicks)
        guard bpm > 0, !blocks.isEmpty, bars > 8 else { return 0 }
        let secondsPerBar = 4 * 60 / bpm
        var energy = [Double](repeating: 0, count: bars)
        for (index, value) in blocks.enumerated() {
            let bar = Int(Double(index) * blockSeconds / secondsPerBar)
            if bar < bars { energy[bar] += Double(value) }
        }
        var best = 0, bestSum = -1.0, window = energy[0..<8].reduce(0, +)
        for start in 0...(bars - 8) {
            if start > 0 { window += energy[start + 7] - energy[start - 1] }
            if window > bestSum { bestSum = window; best = start }
        }
        return min(best * barTicks, max(0, songTickLimit - 1))
    }
}

// MARK: - Reading the renders in chunks

/// A 16/24-bit stereo PCM WAV read a chunk at a time (a long song never sits in memory as floats).
struct WAVChunks {
    let handle: FileHandle
    let rate: Int
    let bits: Int
    let frames: Int
    private(set) var position = 0

    init(_ url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        let head = try handle.read(upToCount: 4096) ?? Data()
        guard head.count > 44, String(decoding: head[0..<4], as: UTF8.self) == "RIFF" else { throw MasteringError.unreadable }
        func u16(_ o: Int) -> Int { Int(head[o]) | Int(head[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        var offset = 12, channels = 2, rate = 48_000, bits = 24, found: (Int, Int)?
        while offset + 8 <= head.count {
            let id = String(decoding: head[offset..<offset + 4], as: UTF8.self), size = u32(offset + 4)
            if id == "fmt " { channels = u16(offset + 10); rate = u32(offset + 12); bits = u16(offset + 22) }
            if id == "data" { found = (offset + 8, size); break }
            offset += 8 + size + (size & 1)
        }
        guard let (start, size) = found, channels == 2, bits == 16 || bits == 24 else { throw MasteringError.unreadable }
        self.rate = rate; self.bits = bits; frames = size / (2 * bits / 8)
        try handle.seek(toOffset: UInt64(start))
    }

    /// Up to `count` frames into `left`/`right` (scaled by `gain`); returns how many.
    mutating func read(into left: inout [Float], _ right: inout [Float], count: Int, gain: Float) throws -> Int {
        let wanted = min(count, frames - position)
        guard wanted > 0 else { return 0 }
        let bytes = bits / 8, frameBytes = 2 * bytes
        guard let data = try handle.read(upToCount: wanted * frameBytes), data.count >= frameBytes else { return 0 }
        let got = data.count / frameBytes
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for frame in 0..<got {
                for channel in 0..<2 {
                    let o = frame * frameBytes + channel * bytes
                    let value: Float
                    if bytes == 2 { value = Float(Int16(bitPattern: UInt16(p[o]) | UInt16(p[o + 1]) << 8)) / 32_768 }
                    else {
                        var v = Int32(p[o]) | Int32(p[o + 1]) << 8 | Int32(p[o + 2]) << 16
                        if v & 0x800000 != 0 { v -= 0x1000000 }
                        value = Float(v) / 8_388_608
                    }
                    if channel == 0 { left[frame] = value * gain } else { right[frame] = value * gain }
                }
            }
        }
        position += got
        return got
    }
}

// MARK: - Measuring

public enum MasteringMeasure {
    /// The master input's fader: far enough down that no mix clips at the kernel's ±0.98 clamp.
    public static let inputFaderDB = -20.0
    static let chunk = 8192

    /// The song as the master stage hears it: no mastering, no glue, no limiter, the fader at −20 dB. Everything
    /// before the master (tracks, sends, master effects and EQ) stays as it is.
    public static func masterInputProject(_ project: Project) -> Project {
        var tap = project
        tap.mastering = nil
        if var mix = tap.studioMix { mix.glue = false; tap.studioMix = mix }
        if var fx = tap.masterFX { fx.limiter = false; tap.masterFX = fx }
        tap.master = inputFaderDB
        return tap
    }

    /// Renders the two passes (progress 0…1) and measures "Before". Throws `.silent` for a silent song.
    /// 84 · With `range` only those ticks of the song are rendered and measured (`AutoLevels`).
    public static func measure(_ project: Project, range: Range<Int>? = nil, samples: SampleLibrary = SampleLibrary(), takes: any AudioTakeSource = AudioTakeLibrary(),
                               hosted: (any HostedInstrumentRendering)? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> MasteringSource {
        let folder = FileManager.default.temporaryDirectory
        let beforeURL = folder.appendingPathComponent("Mastering-before-\(UUID().uuidString).wav")
        let inputURL = folder.appendingPathComponent("Mastering-input-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: beforeURL) }
        var classic = project
        classic.mastering = nil
        var settings = WAVSettings(sampleRate: 48_000, bitDepth: 24, dither: false)
        if range != nil { settings.tailSeconds = 0 }
        let length = range?.count ?? project.length
        do {
            _ = try await OfflineRenderer.render(classic, to: beforeURL, settings: settings, range: range, samples: samples, takes: takes, hosted: hosted) { value in progress(value * 0.5) }
            _ = try await OfflineRenderer.render(masterInputProject(project), to: inputURL, settings: settings, range: range, samples: samples, takes: takes, hosted: hosted) { value in progress(0.5 + value * 0.45) }
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: inputURL); throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: inputURL); throw MasteringError.renderFailed
        }
        let before = try analyse(beforeURL, gain: 1, bpm: project.bpm, lengthTicks: length)
        progress(1)
        let source = MasteringSource(revision: project.revision, before: before, masterInput: inputURL, faderDB: project.master,
                                     bpm: project.bpm, lengthTicks: length)
        guard !before.isSilent else { source.discard(); throw MasteringError.silent }
        return source
    }

    static func analyse(_ url: URL, gain: Float, bpm: Double, lengthTicks: Int) throws -> LoudnessReport {
        var reader = try WAVChunks(url)
        guard let analysis = LoudnessAnalysis(rate: Double(reader.rate)) else { throw MasteringError.unreadable }
        var left = [Float](repeating: 0, count: chunk), right = left
        while true {
            let got = try reader.read(into: &left, &right, count: chunk, gain: gain)
            if got == 0 { break }
            analysis.push(left: left, right: right, count: got)
        }
        return analysis.report(bpm: bpm, lengthTicks: lengthTicks)
    }

    /// One pass of the stage over the master input with `mastering` (its gain as set), measured.
    static func pass(_ mastering: Mastering, source: MasteringSource, input: URL) throws -> (report: LoudnessReport, squeezeDB: Double) {
        var reader = try WAVChunks(input)
        var settings = mastering.kernelSettings(faderDB: source.faderDB)
        guard let stage = lg_master2_offline_create(Double(reader.rate), &settings), let analysis = LoudnessAnalysis(rate: Double(reader.rate)) else {
            throw MasteringError.unreadable
        }
        defer { lg_master2_offline_destroy(stage) }
        let latency = Int(lg_master2_offline_latency(stage))
        let scale = 1 / Float(pow(10, source.inputFaderDB / 20))
        var left = [Float](repeating: 0, count: chunk), right = left
        var skip = latency, flushed = 0
        while true {
            var got = try reader.read(into: &left, &right, count: chunk, gain: scale)
            if got == 0 {
                // The ceiling's look-ahead: silence after the end pushes its last frames out.
                guard flushed < latency else { break }
                got = min(chunk, latency - flushed); flushed += got
                for index in 0..<got { left[index] = 0; right[index] = 0 }
            }
            left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_master2_offline_process(stage, l.baseAddress, r.baseAddress, Int32(got)) } }
            let drop = min(skip, got)
            skip -= drop
            if got > drop {
                left.withUnsafeBufferPointer { l in right.withUnsafeBufferPointer { r in
                    analysis.push(left: l.baseAddress! + drop, right: r.baseAddress! + drop, count: got - drop)
                } }
            }
        }
        return (analysis.report(bpm: source.bpm, lengthTicks: source.lengthTicks), lg_master2_offline_max_reduction(stage))
    }
}

// MARK: - Proposing

public enum MasteringPlanner {
    /// The gain (A5.3, at most 4 passes) that reaches the target, stopping at 6 dB of squeeze; `adjustDB` is the
    /// musician's "a little quieter or louder" on top. The proposal carries the measurement stamped `revision`.
    public static func propose(_ setting: Mastering, source: MasteringSource, adjustDB: Double = 0, revision: Int? = nil, squeezeLimitDB: Double = Mastering.squeezeLimitDB) throws -> MasteringProposal {
        let target = setting.targetLUFS + adjustDB
        guard !source.before.isSilent else {
            return MasteringProposal(mastering: setting, after: source.before, before: source.before, squeezeDB: 0, wantedGainDB: 0, advice: .silent)
        }
        let run: (Mastering) throws -> (report: LoudnessReport, squeezeDB: Double) = { candidate in
            if let input = source.masterInput { return try MasteringMeasure.pass(candidate, source: source, input: input) }
            return (source.fixture ?? .quiet).model(candidate, before: source.before)
        }
        var candidate = setting
        candidate.gainDB = MasteringGain.first(target: target, before: source.before.integratedLUFS)
        var outcome = try run(candidate)
        for _ in 0..<3 where !MasteringGain.settled(target: target, measured: outcome.report.integratedLUFS) {
            let next = MasteringGain.corrected(candidate.gainDB, target: target, measured: outcome.report.integratedLUFS)
            if abs(next - candidate.gainDB) < 0.01 { break }
            candidate.gainDB = next
            outcome = try run(candidate)
        }
        let wanted = candidate.gainDB
        // More squeezing than sounds good: come down until the ceiling takes at most 6 dB (two passes at most).
        var tooLoud = false
        for _ in 0..<2 where outcome.squeezeDB > squeezeLimitDB + 0.05 {
            tooLoud = true
            candidate.gainDB = MasteringGain.clamp(candidate.gainDB - (outcome.squeezeDB - squeezeLimitDB))
            outcome = try run(candidate)
        }
        candidate.gainDB = (candidate.gainDB * 100).rounded() / 100
        let after = outcome.report
        candidate.measured = MasteringMeasurement(revision: max(0, revision ?? source.revision), integratedLUFS: max(-120, min(10, finite(after.integratedLUFS, -120))),
                                                  truePeakDBTP: min(20, finite(after.truePeakDBTP, -120)), loudnessRange: max(0, min(100, after.loudnessRange)),
                                                  correlation: max(-1, min(1, after.correlation)), loudestTick: max(0, min(songTickLimit - 1, after.loudestTick)),
                                                  matchDB: MasteringAudition.matchDB(after: after.integratedLUFS, before: source.before.integratedLUFS))
        return MasteringProposal(mastering: candidate, after: after, before: source.before, squeezeDB: outcome.squeezeDB, wantedGainDB: wanted,
                                 advice: advice(gain: candidate.gainDB, tooLoud: tooLoud || outcome.squeezeDB > squeezeLimitDB + 0.05, after: after))
    }

    /// Most important first: too loud for the target, parts cancel in mono, a quiet song lifted a lot, then the
    /// direction of the change.
    public static func advice(gain: Double, tooLoud: Bool, after: LoudnessReport) -> MasteringAdvice {
        if after.isSilent { return .silent }
        if tooLoud { return .tooLoud }
        if !after.holdsUpInMono { return .mono }
        if gain >= 9 { return .quiet }
        if abs(gain) < 0.5 { return .ready }
        return gain > 0 ? .louder : .quieter
    }

    static func finite(_ x: Double, _ fallback: Double) -> Double { x.isFinite ? x : fallback }
}

// MARK: - UI fixtures (`--master-fixture=<quiet|loud|wide-phase|silent>`)

/// A song the UI tests measure without rendering: a quiet one (−27 LUFS), a peaky one that the club squeezes past
/// 6 dB, a wide one whose sides cancel in mono until the bass is centred or the width comes down, and silence.
public enum MasteringFixture: String, Sendable, CaseIterable {
    case quiet, loud, widePhase = "wide-phase", silent

    public func source(revision: Int, bpm: Double, lengthTicks: Int, faderDB: Double) -> MasteringSource {
        let before: LoudnessReport
        switch self {
        case .quiet: before = LoudnessReport(integratedLUFS: -27, truePeakDBTP: -12, loudnessRange: 7, correlation: 0.6, samplePeakDBFS: -12.4, loudestTick: 0)
        case .loud: before = LoudnessReport(integratedLUFS: -19, truePeakDBTP: -3, loudnessRange: 12, correlation: 0.5, samplePeakDBFS: -3.4, loudestTick: 0)
        case .widePhase: before = LoudnessReport(integratedLUFS: -15, truePeakDBTP: -2, loudnessRange: 6, correlation: -0.2, samplePeakDBFS: -2.3, loudestTick: 0)
        case .silent: before = LoudnessReport(integratedLUFS: -.infinity, truePeakDBTP: -200, loudnessRange: 0, correlation: 1, samplePeakDBFS: -200, loudestTick: 0)
        }
        return MasteringSource(revision: revision, before: before, masterInput: nil, faderDB: faderDB, bpm: bpm, lengthTicks: lengthTicks, fixture: self)
    }

    /// A simple model of the stage: the gain lifts loudness 1:1 until the ceiling squeezes the peaks (a quarter of the
    /// squeeze is lost loudness); bass in the centre and a narrower width raise the correlation.
    func model(_ setting: Mastering, before: LoudnessReport) -> (report: LoudnessReport, squeezeDB: Double) {
        guard before.integratedLUFS.isFinite else { return (before, 0) }
        let squeeze = max(0, before.truePeakDBTP + setting.gainDB - (setting.ceilingDBTP - 0.4))
        let glue = Double(setting.glue.rawValue) * 0.4
        let lufs = before.integratedLUFS + setting.gainDB - squeeze * 0.25 - glue
        let correlation = max(-1, min(1, before.correlation + (setting.bassMono ? 0.35 : 0) + (1 - setting.width) * 0.6))
        let report = LoudnessReport(integratedLUFS: lufs, truePeakDBTP: min(before.truePeakDBTP + setting.gainDB, setting.ceilingDBTP - 0.4),
                                    loudnessRange: max(0, before.loudnessRange - squeeze * 0.4 - glue), correlation: correlation,
                                    samplePeakDBFS: min(before.samplePeakDBFS + setting.gainDB, setting.ceilingDBTP - 0.5), loudestTick: before.loudestTick)
        return (report, squeeze)
    }
}
