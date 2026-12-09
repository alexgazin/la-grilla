import AudioDSP
import Foundation

// MARK: - 60 · Rendering pitch edits and harmonies from the singer's voice (architect A2.3, A2.5, A3; group H)
//
// The pitch graph's curve and each harmony line become a render job for group T's offline engine
// (`GrillaTune.h`: own TD-PSOLA by default, WORLD for big shifts and formant edits when it passed its
// gate). The result is a Float32 CAF in `Library/Caches/TuneRenders/<key>.caf`, where the key hashes
// the dry take's sha, the resolved curve, the engine and its version: the same edits always give the
// same file, and live playback and every export play that file (`TunedTakeSource`). A missing cache
// is rendered again; a failed render plays the voice as sung (harmonies: the notes on an "oo" choir).

/// Reads a take file (CAF LPCM: Int16/Int24/Float32, mono or stereo, either byte order) through the
/// kernel's header check. Worker threads only.
public enum TakeFileReader {
    public struct Audio: Equatable, Sendable {
        /// Interleaved samples.
        public var samples: [Float]
        public var channels: Int
        public var rate: Double
        public init(samples: [Float], channels: Int, rate: Double) { self.samples = samples; self.channels = channels; self.rate = rate }
        public var frames: Int { channels > 0 ? samples.count / channels : 0 }
        /// The channels averaged (the analyser and the renderer's f0 read one voice).
        public var mono: [Float] {
            guard channels == 2 else { return samples }
            var mono = [Float](repeating: 0, count: frames)
            for index in 0..<frames {
                let left = samples[2 * index], right = samples[2 * index + 1]
                mono[index] = 0.5 * (left + right)
            }
            return mono
        }
    }

    public static func read(_ url: URL) throws -> Audio {
        var info = LGTakeInfo()
        guard lg_take_check(url.path, &info) == 1 else { throw ExportError.invalidArchive }
        let channels = Int(info.channels), bytesPerSample = Int(info.bits) / 8
        let byteCount = Int(info.frames) * channels * bytesPerSample
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(info.dataOffset))
        guard let data = try handle.read(upToCount: byteCount), data.count == byteCount else { throw ExportError.invalidArchive }
        let bytes = [UInt8](data)
        let big = info.bigEndian == 1
        var samples = [Float](repeating: 0, count: Int(info.frames) * channels)
        for index in samples.indices {
            let p = index * bytesPerSample
            var word: UInt32 = 0
            for b in 0..<bytesPerSample { word |= UInt32(bytes[p + (big ? b : bytesPerSample - 1 - b)]) << UInt32(8 * (bytesPerSample - 1 - b)) }
            let value: Float
            if info.isFloat == 1 { value = Float(bitPattern: word) }
            else {
                let shift = UInt32(32 - 8 * bytesPerSample)
                value = Float(Int32(bitPattern: word << shift) >> Int32(shift)) / Float(1 << (8 * bytesPerSample - 1))
            }
            samples[index] = value.isFinite ? max(-1, min(1, value)) : 0
        }
        return Audio(samples: samples, channels: channels, rate: Double(info.rate))
    }

    /// Writes a Float32 CAF render through the kernel's writer (temp file, then renamed); returns its
    /// SHA-256, or nil when it could not be written.
    @discardableResult
    public static func write(_ samples: [Float], channels: Int, rate: Double, to url: URL) -> String? {
        guard channels >= 1, channels <= 2, !samples.isEmpty, samples.count % channels == 0,
              let writer = lg_take_write_begin(url.path, Int32(rate.rounded()), Int32(channels)) else { return nil }
        let ok = samples.withUnsafeBufferPointer { lg_take_write(writer, $0.baseAddress, Int32($0.count / channels)) == 1 }
        guard ok else { lg_take_write_cancel(writer); return nil }
        var hex = [CChar](repeating: 0, count: 65)
        guard lg_take_write_end(writer, &hex) == 1 else { return nil }
        return String(decoding: hex.prefix(64).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

public enum TuneEngine: Int, Codable, Sendable {
    case psola = 0, world = 1
    public var isAvailable: Bool { lg_tune_available(Int32(rawValue)) == 1 }
    /// Bumped by group T when the same job renders differently; part of every cache key.
    public var version: String { self == .psola ? "psola-1" : "world-1" }
    /// PSOLA for moves within ±5 semitones; WORLD ("studio quality") for larger ones and formant edits
    /// when it is built in and passed its gate; otherwise PSOLA does everything.
    public static func choose(largestShift: Double, formant: Bool) -> TuneEngine {
        (largestShift > 5 || formant) && TuneEngine.world.isAvailable ? .world : .psola
    }
}

/// One offline render: the source's f0 and the target at 100 fps, an optional formant curve and a
/// time map. `key` names the cached result.
public struct TuneRenderJob: Equatable, Sendable {
    public var rate: Double
    public var channels: Int
    public var engine: TuneEngine
    public var sourceHz: [Float]
    public var voiced: [Float]
    public var targetHz: [Float]
    public var formant: [Float]?
    public var timeMap: [PitchCurve.TimePoint]
    public var key: String
    /// The take id the render plays under in the kernel (stable for a key).
    public var renderID: UUID { StableID.uuid("tune-render|" + key) }
}

/// The offline engine. The app and the exports use `KernelTuneRenderer`; tests can pass another.
public protocol TuneRendering: Sendable {
    /// The rendered samples (interleaved, `job.channels`), or nil when the engine refused or failed.
    func render(_ job: TuneRenderJob, source: [Float]) -> [Float]?
}

/// Group T's renderer through `GrillaTune.h`. Until it lands (`lg_tune_available` = 0) every render
/// fails, and the voice plays as sung.
public struct KernelTuneRenderer: TuneRendering {
    public init() {}
    public func render(_ job: TuneRenderJob, source: [Float]) -> [Float]? {
        let frames = source.count / max(1, job.channels)
        let seconds = Double(frames) / job.rate
        let stretched = (job.timeMap.last?.target ?? seconds) - (job.timeMap.last?.source ?? seconds)
        let maxSeconds = Int32(min(Double(LG_VOICE_MAX_SECONDS) + 2, ceil(seconds + max(0, stretched) + 1)))
        guard job.engine.isAvailable, frames > 0, job.sourceHz.count == job.targetHz.count, job.voiced.count == job.sourceHz.count,
              let renderer = lg_tune_create(job.rate, Int32(job.channels), Int32(job.engine.rawValue), maxSeconds) else { return nil }
        defer { lg_tune_destroy(renderer) }
        let points = job.timeMap.map { LGTimePoint(sourceSeconds: Float($0.source), targetSeconds: Float($0.target)) }
        let capacity = Int(Double(maxSeconds) * job.rate)
        var out = [Float](repeating: 0, count: capacity * job.channels)
        let written: Int32 = source.withUnsafeBufferPointer { src in
            job.sourceHz.withUnsafeBufferPointer { hz in
                job.voiced.withUnsafeBufferPointer { voiced in
                    job.targetHz.withUnsafeBufferPointer { target in
                        points.withUnsafeBufferPointer { map in
                            out.withUnsafeMutableBufferPointer { output in
                                if let formant = job.formant {
                                    return formant.withUnsafeBufferPointer { shift in
                                        lg_tune_render(renderer, src.baseAddress, Int32(frames), hz.baseAddress, voiced.baseAddress, Int32(hz.count), target.baseAddress,
                                                       shift.baseAddress, map.baseAddress, Int32(map.count), output.baseAddress, Int32(capacity))
                                    }
                                }
                                return lg_tune_render(renderer, src.baseAddress, Int32(frames), hz.baseAddress, voiced.baseAddress, Int32(hz.count), target.baseAddress,
                                                      nil, map.baseAddress, Int32(map.count), output.baseAddress, Int32(capacity))
                            }
                        }
                    }
                }
            }
        }
        guard written > 0 else { return nil }
        return Array(out.prefix(Int(written) * job.channels))
    }
}

/// Cache keys: SHA-256 over the dry take, the resolved curve, the engine and its version.
public enum TuneRenderKey {
    public static func key(dry: [String], curve: PitchCurve.Curve, engine: TuneEngine, extra: String = "") -> String {
        var data = Data(("lg-tune-render|1|" + dry.joined(separator: ",") + "|" + engine.version + "|" + extra + "|").utf8)
        func floats(_ values: [Float]) { for value in values { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } } }
        floats(curve.targetHz)
        data.append(curve.formant == nil ? 0 : 1)
        floats(curve.formant ?? [])
        floats(curve.timeMap.flatMap { [Float($0.source), Float($0.target)] })
        return sha256(data)
    }
    public static func sha256(_ data: Data) -> String {
        var hex = [CChar](repeating: 0, count: 65)
        _ = data.withUnsafeBytes { lg_sha256($0.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(data.count), &hex) }
        return String(decoding: hex.prefix(64).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// Plans the render of a take's pitch edits.
public enum TuneRenderPlan {
    /// The job for `take`, or nil when it plays as sung (nothing to render).
    public static func job(for take: VoiceTakeData, record: AudioAssetRecord, frames: VoiceTakeFrames, project: Project, track: AudioTrack?) -> TuneRenderJob? {
        let curve = PitchCurve.curve(take: take, frames: frames, snap: PitchCurve.snap(for: take, project: project, track: track))
        guard !curve.isIdentity else { return nil }
        let engine = TuneEngine.choose(largestShift: curve.largestShift, formant: curve.formant != nil)
        return TuneRenderJob(rate: record.sampleRate, channels: record.channels ?? 1, engine: engine, sourceHz: frames.f0, voiced: frames.voiced,
                             targetHz: curve.targetHz, formant: curve.formant, timeMap: curve.timeMap,
                             key: TuneRenderKey.key(dry: [record.sha256], curve: curve, engine: engine))
    }
}

/// A rendered take in memory: mono samples at their rate.
public struct TunedTake: Equatable, Sendable {
    public let samples: [Float]
    public let rate: Double
    public init(samples: [Float], rate: Double) { self.samples = samples; self.rate = rate }
}

/// Plays rendered takes in place of the dry ones (pitch edits, keyed by the dry take's id) and adds
/// harmony renders under their own ids. Live playback and exports wrap their take source in it, so
/// both hear the same render files.
public struct TunedTakeSource: AudioTakeSource {
    public let base: any AudioTakeSource
    /// Dry take id → its rendered samples.
    public let renders: [UUID: TunedTake]
    /// Takes that exist only as renders (harmony lines).
    public let extra: [UUID: TunedTake]
    /// Where each rendered harmony line plays (line id → its take in `extra` and start), so the export
    /// adds the same harmony clips live playback plays (`VocalExtras.clips`).
    public let harmonyPlacements: [UUID: VocalExtras.HarmonyRender]
    public init(base: any AudioTakeSource, renders: [UUID: TunedTake] = [:], extra: [UUID: TunedTake] = [:],
                harmonies: [UUID: VocalExtras.HarmonyRender] = [:]) {
        self.base = base; self.renders = renders; self.extra = extra; self.harmonyPlacements = harmonies
    }
    public func withKernelTakes<T>(_ ids: Set<UUID>, _ body: ([UUID: AudioKernelTake]) throws -> T) rethrows -> T {
        var buffers: [UUID: OpaquePointer] = [:]
        defer { for buffer in buffers.values { lg_audio_release(buffer) } }
        for id in ids {
            guard let take = renders[id] ?? extra[id], take.samples.count >= 2,
                  let buffer = take.samples.withUnsafeBufferPointer({ lg_audio_create($0.baseAddress, Int32(clamping: $0.count), Int32(take.rate.rounded())) }) else { continue }
            buffers[id] = buffer
        }
        let own = buffers.mapValues { AudioKernelTake.buffer($0) }
        return try base.withKernelTakes(ids.subtracting(own.keys)) { available in
            try body(available.merging(own) { _, render in render })
        }
    }
}

/// The "oo" choir that sings harmony notes when the voice render is not possible (design §3.5): a
/// few harmonics through /u/ formants with a gentle vibrato. Deterministic.
public enum OoChoir {
    public struct Note: Equatable, Sendable {
        public var start: Double, end: Double, pitch: Double
        public init(start: Double, end: Double, pitch: Double) { self.start = start; self.end = end; self.pitch = pitch }
    }
    public static func render(_ notes: [Note], seconds: Double, rate: Double, level: Double = 0.2) -> [Float] {
        let count = max(0, Int(seconds * rate))
        var out = [Float](repeating: 0, count: count)
        let formants: [(hz: Double, width: Double, gain: Double)] = [(320, 90, 1), (800, 120, 0.35), (2400, 200, 0.06)]
        for note in notes {
            let from = max(0, Int(note.start * rate)), to = min(count, Int((note.end + 0.12) * rate))
            guard to > from else { continue }
            let f0 = 440 * pow(2, (note.pitch - 69) / 12)
            let partials = (1...12).compactMap { h -> (Double, Double)? in
                let hz = f0 * Double(h)
                guard hz < rate * 0.45 else { return nil }
                let gain = formants.reduce(0.0) { sum, f in sum + f.gain / (1 + pow((hz - f.hz) / f.width, 2)) }
                return (Double(h), gain / Double(h).squareRoot())
            }
            let norm = max(1e-6, partials.reduce(0) { $0 + $1.1 })
            var phase = 0.0
            let length = note.end - note.start
            for index in from..<to {
                let t = Double(index) / rate - note.start
                let attack = min(1, t / 0.06), release = t > length ? max(0, 1 - (t - length) / 0.12) : 1
                let vibrato = t > 0.25 ? 0.15 * sin(2 * Double.pi * 5.5 * t) : 0
                phase += 2 * Double.pi * f0 * pow(2, vibrato / 12) / rate
                var value = 0.0
                for partial in partials { value += partial.1 * sin(phase * partial.0) }
                out[index] += Float(level * attack * release * value / norm)
            }
        }
        return out
    }
}
