import AudioDSP
import Foundation

// MARK: - 59 · Swift wrappers over the build-59 kernel API (group A)
//
// - LGS3 banks, filled in place (`InstrumentBankBuilder` → `InstrumentBank`): the core loader
//   (group D) decodes AAC straight into `pcm`, then seals. `SampleLibrary` (group C) routes
//   `InstrumentBank.pointer` like a studio bank.
// - Expression and note curves (`InstrumentKernel.trackExpression`, `.noteCurves`): what
//   `applyExpression` (group C) and `applyNoteCurves` (group F) send.
// - Streaming (`InstrumentKernel.startStreaming`): live playback starts the reader thread, every
//   export the synchronous mode, so both hear the same full pack.
// - Pack caches (`PackCache`, `PackCacheWriter`): the installer (group P) decodes FLAC or writes the
//   PCM it decoded from AAC into a `.lgs3`, checks it at launch and opens it as a streamed bank.
//
// Everything here runs on a control or background thread, never the audio thread.

/// LGS3 bank flags (`LG_V3_*`).
public struct InstrumentBankFlags: OptionSet, Hashable, Sendable {
    public let rawValue: Int32
    public init(rawValue: Int32) { self.rawValue = rawValue }
    /// A struck or plucked sound keeps ringing after note-off (no loops then).
    public static let ringsOut = InstrumentBankFlags(rawValue: Int32(LG_V3_RINGS_OUT))
    /// 4-point Hermite interpolation instead of linear.
    public static let hermite = InstrumentBankFlags(rawValue: Int32(LG_V3_HERMITE))
    /// A recorded kit: zone pitch = pad 0…15, a pad never borrows another pad's zones.
    public static let kit = InstrumentBankFlags(rawValue: Int32(LG_V3_KIT))
    /// Zones may be longer than their resident head (needs `InstrumentStreamFile`).
    public static let streamed = InstrumentBankFlags(rawValue: Int32(LG_V3_STREAMED))
    /// Two interleaved channels (played as their mean on the mono track buses).
    public static let stereo = InstrumentBankFlags(rawValue: Int32(LG_V3_STEREO))
}

/// A zone plays as a note, or at note-off as a release sample.
public enum InstrumentZoneKind: Int32, Sendable {
    case note = 0
    case release = 1
}

public extension LGSampleZone3 {
    /// A zone of an LGS3 table. `offset` and `residentFrames` count frames of the resident PCM
    /// (`residentFrames` nil = the whole zone); `fileOffset` is the byte of the zone's frame 0 in its
    /// stream (streamed zones only); `tuneCents` (±2400) is added to its pitch and `gainDB` (±12) to
    /// its level at trigger; `loopEnd` 0 = the zone's end.
    init(pitch: Int, velocityTop: Int, variant: Int = 0, kind: InstrumentZoneKind = .note, offset: Int, frames: Int,
         residentFrames: Int? = nil, loopStart: Int = 0, loopEnd: Int = 0, tuneCents: Double = 0, gainDB: Double = 0, fileOffset: Int64 = 0) {
        self.init(pitch: Int32(clamping: pitch), velocityTop: Int32(clamping: velocityTop), variant: Int32(clamping: variant), kind: kind.rawValue,
                  offset: Int32(clamping: offset), frames: Int32(clamping: frames), residentFrames: Int32(clamping: residentFrames ?? frames),
                  loopStart: Int32(clamping: loopStart), loopEnd: Int32(clamping: loopEnd), tuneCents: Float(tuneCents), gainDB: Float(gainDB),
                  fileOffset: fileOffset)
    }
}

public extension LGTrackExpression {
    /// One track's expression; every value 0 (the default) is the classic sound. Ranges: vibrato
    /// 0…12 Hz, 0…200 cents, delay 0…4 s; tremolo 0…6 dB; legato 0…0.2 s; attack skip 0…0.2 s;
    /// portamento 0…2 s; release samples −60…12 dB; choke fade 0…500 ms.
    init(vibratoRateHz: Double = 0, vibratoCents: Double = 0, vibratoDelaySeconds: Double = 0, tremoloDB: Double = 0,
         legatoSeconds: Double = 0, attackSkipSeconds: Double = 0, portamentoSeconds: Double = 0, releaseGainDB: Double = 0,
         chokeFadeMs: Double = 0, mono: Bool = false) {
        self.init(vibratoRateHz: Float(vibratoRateHz), vibratoCents: Float(vibratoCents), vibratoDelaySeconds: Float(vibratoDelaySeconds),
                  tremoloDB: Float(tremoloDB), legatoSeconds: Float(legatoSeconds), attackSkipSeconds: Float(attackSkipSeconds),
                  portamentoSeconds: Float(portamentoSeconds), releaseGainDB: Float(releaseGainDB), chokeFadeMs: Float(chokeFadeMs), mono: mono ? 1 : 0)
    }
}

/// A sealed LGS3 bank: immutable and shared like `PreparedStudioBank`. Each submitted snapshot (and
/// each streaming voice) holds its own kernel reference, so the Swift owner can go during playback.
public final class InstrumentBank: @unchecked Sendable {
    public let id: String
    /// PCM and tables kept in memory (the resident heads of a streamed bank), for the memory budget.
    public let bytes: Int64
    public let flags: InstrumentBankFlags
    let pointer: OpaquePointer

    init(id: String, flags: InstrumentBankFlags, pointer: OpaquePointer) {
        self.id = id; self.flags = flags; self.pointer = pointer
        bytes = lg_sample_bytes(pointer)
    }

    /// Streamed from a `.lgs3` cache (a full pack) rather than all in memory (a core bank).
    public var isStreamed: Bool { flags.contains(.streamed) }

    deinit { lg_sample_release(pointer) }
}

/// A `.lgs3` cache opened read-only for streaming. A bank that attached it keeps its own reference.
public final class InstrumentStreamFile: @unchecked Sendable {
    let pointer: OpaquePointer
    public init?(url: URL) {
        guard let file = url.withUnsafeFileSystemRepresentation({ path in path.flatMap { lg_stream_open($0) } }) else { return nil }
        pointer = file
    }
    deinit { lg_stream_close(pointer) }
}

/// An LGS3 bank being filled in place. Write the resident PCM into `pcm` (interleaved L R when
/// stereo; zone offsets are frames into it), attach the stream of a streamed bank, then `seal`.
/// A builder that is never sealed frees its bank.
public final class InstrumentBankBuilder {
    public let channels: Int
    public let residentFrames: Int
    public let flags: InstrumentBankFlags
    /// The bank's own memory: decode straight into it (no intermediate copies). Do not write it after
    /// `seal`.
    public let pcm: UnsafeMutableBufferPointer<Int16>
    private var pointer: OpaquePointer?

    /// Nil when the table breaks the LGS3 rules (`GrillaKernel.h`: zones sorted by (pitch,
    /// velocityTop, variant) within each kind, variants 0, 1, 2…, the hardest layer of each kind at 127,
    /// at most 4096 zones, 16 layers and 16 variants, 16 000 000 resident frames, 8–96 kHz).
    public init?(rate: Int, zones: [LGSampleZone3], residentFrames: Int, flags: InstrumentBankFlags = []) {
        guard let rate32 = Int32(exactly: rate), let frames32 = Int32(exactly: residentFrames), let count = Int32(exactly: zones.count) else { return nil }
        var samples: UnsafeMutablePointer<Int16>?
        let made = zones.withUnsafeBufferPointer { lg_sample_alloc_v3(rate32, $0.baseAddress, count, frames32, flags.rawValue, &samples) }
        guard let made, let samples else { return nil }
        self.channels = flags.contains(.stereo) ? 2 : 1
        self.residentFrames = residentFrames
        self.flags = flags
        pointer = made
        pcm = UnsafeMutableBufferPointer(start: samples, count: residentFrames * channels)
    }

    /// Attaches the cache a streamed bank reads its long zones from (before `seal`).
    @discardableResult public func attach(_ file: InstrumentStreamFile) -> Bool {
        guard let pointer else { return false }
        return lg_sample_attach_stream(pointer, file.pointer) != 0
    }

    /// Validates and builds the selection tables. The builder is spent either way: nil means the
    /// bank could not be sealed (a streamed zone without its stream) and is freed.
    public func seal(id: String) -> InstrumentBank? {
        guard let pointer else { return nil }
        self.pointer = nil
        guard lg_sample_seal(pointer) != 0 else { lg_sample_release(pointer); return nil }
        return InstrumentBank(id: id, flags: flags, pointer: pointer)
    }

    deinit { if let pointer { lg_sample_release(pointer) } }
}

public enum InstrumentKernel {
    /// The A4 streaming numbers: 48 slots, 32 768-frame rings, 8 192-frame (16 KB) reads, 200 ms heads.
    public static let streamSlots = 48, ringFrames = 32_768, chunkFrames = 8_192, headMs = 200

    /// Per-track expression in project track order (at most 8). Empty clears it; all-zero values are
    /// bit-identical to never calling it.
    @discardableResult
    public static func trackExpression(_ kernel: OpaquePointer, _ tracks: [LGTrackExpression]) -> Bool {
        tracks.withUnsafeBufferPointer { lg_track_expression(kernel, $0.baseAddress, Int32(clamping: $0.count)) } != 0
    }

    /// 65 · Per-track instrument realism in project track order (at most 8): stereo width, key
    /// spread, ensemble, borrowed round robin, damping. Empty clears it; all-zero values are
    /// bit-identical to never calling it.
    @discardableResult
    public static func trackRealism(_ kernel: OpaquePointer, _ tracks: [LGTrackRealism]) -> Bool {
        tracks.withUnsafeBufferPointer { lg_track_realism(kernel, $0.baseAddress, Int32(clamping: $0.count)) } != 0
    }

    /// Per-note curves for the music snapshot `revision`, sorted by (track, tick, pitch). Empty
    /// clears them (bit-identical).
    @discardableResult
    public static func noteCurves(_ kernel: OpaquePointer, curves: [LGNoteCurve], points: [LGCurvePoint], revision: Int) -> Bool {
        curves.withUnsafeBufferPointer { table in
            points.withUnsafeBufferPointer { values in
                lg_note_curves(kernel, table.baseAddress, Int32(clamping: table.count), values.baseAddress, Int32(clamping: values.count), Int32(clamping: revision))
            }
        } != 0
    }

    /// Configures and starts streaming once per kernel, before rendering: `live` starts the reader
    /// thread (the audio engine); otherwise the export renders read synchronously (never call that
    /// on a live audio thread). Calling it again in the same mode is harmless.
    @discardableResult
    public static func startStreaming(_ kernel: OpaquePointer, live: Bool) -> Bool {
        lg_stream_config(kernel, Int32(streamSlots), Int32(ringFrames), Int32(chunkFrames)) != 0 && lg_stream_start(kernel, live ? 1 : 0) != 0
    }

    /// The stream counters (zeros before `startStreaming`).
    public static func streamStats(_ kernel: OpaquePointer) -> LGStreamStats {
        var stats = LGStreamStats()
        _ = lg_stream_stats(kernel, &stats)
        return stats
    }
}

/// The 64 hex digits the kernel wrote into a 65-byte buffer.
func hexDigest(_ buffer: [CChar]) -> String {
    String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

/// Full-pack caches on disk (`GrillaPack.h`).
public enum PackCache {
    public enum Failure: Error, Equatable, Sendable {
        /// The FLAC, its zone JSON or the output folder could not be used; no cache was left behind.
        case decodeFailed
    }

    /// What the launch check reads from a cache's header.
    public struct Info: Equatable, Sendable {
        public var version: Int, rate: Int, channels: Int, zoneCount: Int, headFrames: Int
        public var flags: InstrumentBankFlags
        public var pcmFrames: Int64, fileBytes: Int64
    }

    /// FLAC + the instrument's zone JSON → `.lgs3` at `output` (written next to it, then renamed).
    /// Returns the SHA-256 of the cache's PCM (lowercase hex); for FLAC it must equal the manifest's
    /// `pcmSha256`.
    public static func decode(flac: URL, zones: URL, to output: URL, headMs: Int = InstrumentKernel.headMs) throws -> String {
        var hex = [CChar](repeating: 0, count: 65)
        let ok = flac.withUnsafeFileSystemRepresentation { flacPath in
            zones.withUnsafeFileSystemRepresentation { zonesPath in
                output.withUnsafeFileSystemRepresentation { outPath in
                    lg_pack_decode(flacPath, zonesPath, outPath, Int32(clamping: headMs), &hex)
                }
            }
        }
        guard ok != 0 else { throw Failure.decodeFailed }
        return hexDigest(hex)
    }

    /// The cheap launch check (header, table, size; no PCM read). Nil for a missing or damaged cache.
    public static func check(_ url: URL) -> Info? {
        var info = LGPackInfo()
        guard url.withUnsafeFileSystemRepresentation({ path in path.map { lg_pack_check($0, &info) } ?? 0 }) != 0 else { return nil }
        return Info(version: Int(info.version), rate: Int(info.rate), channels: Int(info.channels), zoneCount: Int(info.zoneCount),
                    headFrames: Int(info.headFrames), flags: InstrumentBankFlags(rawValue: info.flags), pcmFrames: info.pcmFrames, fileBytes: info.fileBytes)
    }

    /// Opens a cache as a playable (streamed) bank; `flags` may add `.hermite` and `.kit`. Nil when the
    /// file is missing or damaged.
    public static func load(_ url: URL, id: String, flags: InstrumentBankFlags = []) -> InstrumentBank? {
        // The header's flags already say whether any zone streams (and whether it is stereo).
        guard let info = check(url),
              let pointer = url.withUnsafeFileSystemRepresentation({ path in path.flatMap { lg_pack_load($0, flags.rawValue) } }) else { return nil }
        return InstrumentBank(id: id, flags: info.flags.union(flags), pointer: pointer)
    }
}

/// Writes a `.lgs3` from PCM decoded elsewhere (AAC through AudioToolbox on the iPhone, with an
/// Int16 interleaved client format). Zones go in table order; each starts with `begin` and may
/// continue with `append` (chunked decoding). Nothing appears at `output` until `finish` succeeds.
public final class PackCacheWriter {
    public let channels: Int
    private var pointer: OpaquePointer?

    public init?(output: URL, rate: Int, channels: Int, zoneCount: Int, headMs: Int = InstrumentKernel.headMs, flags: InstrumentBankFlags = []) {
        guard let made = output.withUnsafeFileSystemRepresentation({ path in
            path.flatMap { lg_pack_write_begin($0, Int32(clamping: rate), Int32(clamping: channels), Int32(clamping: zoneCount), Int32(clamping: headMs), flags.rawValue) }
        }) else { return nil }
        self.channels = channels
        pointer = made
    }

    /// Starts the next zone (`zone.frames` is its whole length; offsets are filled in by the writer)
    /// with its first frames.
    public func begin(zone: LGSampleZone3, pcm: UnsafeBufferPointer<Int16>) -> Bool {
        guard let pointer, pcm.count % channels == 0 else { return false }
        var table = zone
        return lg_pack_write_zone(pointer, &table, pcm.baseAddress, Int32(clamping: pcm.count / channels), Int32(channels)) != 0
    }

    /// More frames of the current zone.
    public func append(_ pcm: UnsafeBufferPointer<Int16>) -> Bool {
        guard let pointer, pcm.count % channels == 0 else { return false }
        return lg_pack_write_zone(pointer, nil, pcm.baseAddress, Int32(clamping: pcm.count / channels), Int32(channels)) != 0
    }

    /// Checks every zone is complete, writes the table, syncs and renames into place. Returns the
    /// cache's PCM SHA-256, or nil (and no file) when the zones are incomplete or break the rules.
    public func finish() -> String? {
        guard let pointer else { return nil }
        self.pointer = nil
        var hex = [CChar](repeating: 0, count: 65)
        guard lg_pack_write_end(pointer, &hex) != 0 else { return nil }
        return hexDigest(hex)
    }

    /// Deletes the temporary file.
    public func cancel() {
        guard let pointer else { return }
        self.pointer = nil
        lg_pack_write_cancel(pointer)
    }

    deinit { cancel() }
}
