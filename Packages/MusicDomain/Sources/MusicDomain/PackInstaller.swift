import Foundation
import AudioDSP
#if canImport(CryptoKit)
import CryptoKit
#endif

// MARK: - 59 · Installing a downloaded sound pack (architect A8, A4)
//
// verify: the archive against `packs.json`, unpack it, `pack.json` against the catalog, then every
// file against `pack.json` (group B's order).
// install: each instrument's audio (AAC through AudioToolbox in the app, WAV here, FLAC
// through the kernel's `lg_pack_decode`) is decoded once into an Int16 `.lgs3` cache with the
// kernel's `lg_pack_write_*` (GrillaPack.h), resumable per instrument, into a staging folder; then
// one rename moves it to `Application Support/SoundPacks/<pack>/v<version>/` (excluded from
// iCloud backup) and `installed.json` records each cache's size and checksums. A lossless source
// (FLAC, WAV) must decode to the manifest's `pcmSha256` exactly; for AAC (decoders differ between
// AudioToolbox and ffmpeg) the cache's own PCM hash is kept for later checks. The launch check is
// cheap (sizes, headers); the deep check hashes each cache file again.
//
// Group P owns this file. Everything here runs off the main thread and off the audio thread.

// MARK: Formats

/// `pack.json`, the first file of a pack's archive (group B's `LGPACK` format): every file with its
/// size and sha256, every instrument with its audio and zone table, the licence texts.
public struct PackManifest: Codable, Equatable, Sendable {
    public static let fileName = "pack.json"
    public static let formatName = "LGPACK"
    public var formatVersion: Int
    public var id: String
    public var code: String?
    public var version: Int
    public var titles: [String: String]
    public var minAppBuild: Int?
    /// Resident head per streamed zone, in milliseconds (200; not in group B's file).
    public var headMs: Int
    public var instruments: [PackInstrumentEntry]
    public var files: [PackFileEntry]
    public var licences: [PackLicence]
    public var credits: [String]
    public var downloadBytes: Int64?
    public var installBytes: Int64?

    public init(formatVersion: Int = 1, id: String, code: String? = nil, version: Int, titles: [String: String] = [:], minAppBuild: Int? = 59,
                headMs: Int = 200, instruments: [PackInstrumentEntry], files: [PackFileEntry], licences: [PackLicence] = [], credits: [String] = [],
                downloadBytes: Int64? = nil, installBytes: Int64? = nil) {
        self.formatVersion = formatVersion; self.id = id; self.code = code; self.version = version; self.titles = titles
        self.minAppBuild = minAppBuild; self.headMs = headMs; self.instruments = instruments; self.files = files; self.licences = licences
        self.credits = credits; self.downloadBytes = downloadBytes; self.installBytes = installBytes
    }

    private enum CodingKeys: String, CodingKey {
        case format, formatVersion, id, code, version, title, minAppBuild, container, headMs, instruments, files, licences, credits, downloadBytes, installBytes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard (try c.decodeIfPresent(String.self, forKey: .format)) ?? Self.formatName == Self.formatName else { throw PackInstallError.badManifest(Self.fileName) }
        self.init(formatVersion: try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1, id: try c.decode(String.self, forKey: .id),
                  code: try c.decodeIfPresent(String.self, forKey: .code), version: try c.decode(Int.self, forKey: .version),
                  titles: (try? c.decodeIfPresent([String: String].self, forKey: .title)) ?? [:], minAppBuild: try c.decodeIfPresent(Int.self, forKey: .minAppBuild),
                  headMs: try c.decodeIfPresent(Int.self, forKey: .headMs) ?? 200, instruments: try c.decode([PackInstrumentEntry].self, forKey: .instruments),
                  files: try c.decode([PackFileEntry].self, forKey: .files), licences: try c.decodeIfPresent([PackLicence].self, forKey: .licences) ?? [],
                  credits: try c.decodeIfPresent([String].self, forKey: .credits) ?? [], downloadBytes: try c.decodeIfPresent(Int64.self, forKey: .downloadBytes),
                  installBytes: try c.decodeIfPresent(Int64.self, forKey: .installBytes))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.formatName, forKey: .format)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(code, forKey: .code)
        try c.encode(version, forKey: .version)
        try c.encode(titles, forKey: .title)
        try c.encodeIfPresent(minAppBuild, forKey: .minAppBuild)
        try c.encode("tar", forKey: .container)
        if headMs != 200 { try c.encode(headMs, forKey: .headMs) }
        try c.encode(instruments, forKey: .instruments)
        try c.encode(files, forKey: .files)
        try c.encode(licences, forKey: .licences)
        try c.encode(credits, forKey: .credits)
        try c.encodeIfPresent(downloadBytes, forKey: .downloadBytes)
        try c.encodeIfPresent(installBytes, forKey: .installBytes)
    }

    public static func decode(_ data: Data) throws -> PackManifest {
        guard let manifest = try? JSONDecoder().decode(PackManifest.self, from: data) else { throw PackInstallError.badManifest(fileName) }
        try manifest.validate()
        return manifest
    }

    /// Safe relative paths, each listed once, every instrument's audio and table listed, a codec
    /// this build decodes, one cache name each, licence texts with their hashes.
    public func validate() throws {
        guard formatVersion == 1, StudioSoundID.isValid(id), version >= 1, (50...2_000).contains(headMs), !instruments.isEmpty else {
            throw PackInstallError.badManifest(Self.fileName)
        }
        let paths = files.map(\.path)
        guard Set(paths).count == paths.count, !paths.contains(Self.fileName) else { throw PackInstallError.badManifest(Self.fileName) }
        for entry in files where !Self.isSafe(entry.path) || entry.bytes < 0 || !PackSHA256.isHex(entry.sha256) {
            throw PackInstallError.badManifest(entry.path)
        }
        for licence in licences where !Self.isSafe(licence.file) || !PackSHA256.isHex(licence.sha256) || paths.contains(licence.file) {
            throw PackInstallError.badManifest(licence.file)
        }
        let listed = Set(paths)
        guard Set(instruments.map(\.id)).count == instruments.count else { throw PackInstallError.badManifest(Self.fileName) }
        for instrument in instruments {
            guard StudioSoundID.isValid(instrument.id), listed.contains(instrument.file), listed.contains(instrument.zonesFile),
                  instrument.pcmSha256.map(PackSHA256.isHex) ?? true else { throw PackInstallError.badManifest(instrument.id) }
            guard instrument.resolvedCodec != nil else { throw PackInstallError.unsupportedCodec(instrument.file) }
        }
    }

    /// Letters, digits, `.`, `_`, `-` and `/`, relative, without `..` or empty parts.
    public static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, path.count <= 200, !path.hasPrefix("/"), !path.hasSuffix("/") else { return false }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-/")
        guard path.allSatisfy(allowed.contains) else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { $0 != "" && $0 != "." && $0 != ".." }
    }

    /// Bytes of every listed file (`pack.json` and the licences aside).
    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
}

public struct PackFileEntry: Codable, Equatable, Sendable {
    public var path: String
    public var bytes: Int64
    public var sha256: String
    public init(path: String, bytes: Int64, sha256: String) { self.path = path; self.bytes = bytes; self.sha256 = sha256 }
}

/// A licence text in the archive (`LICENSES/<collection>.txt`) and its hash.
public struct PackLicence: Codable, Equatable, Sendable {
    public var collection: String
    public var licence: String
    public var file: String
    public var sha256: String
    public init(collection: String, licence: String, file: String, sha256: String) {
        self.collection = collection; self.licence = licence; self.file = file; self.sha256 = sha256
    }
}

/// How an instrument's audio is compressed, from its file's extension.
public enum PackCodec: String, Codable, CaseIterable, Sendable {
    /// AAC in `.m4a` (group B's packs): decoded by AudioToolbox in the app.
    case aac
    /// FLAC: decoded by the kernel (`lg_pack_decode`, dr_flac); lossless, exact `pcmSha256`.
    case flac
    /// 16-bit PCM WAV: fixtures and tests (`WAVPackDecoder`); lossless.
    case wav

    public var isLossless: Bool { self != .aac }

    public init?(fileName: String) {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "m4a", "mp4", "aac": self = .aac
        case "flac": self = .flac
        case "wav": self = .wav
        default: return nil
        }
    }
}

/// One instrument of `pack.json`.
public struct PackInstrumentEntry: Codable, Equatable, Sendable {
    /// Catalog id; the cache is `<id>.lgs3` (`PackRef.file`).
    public var id: String
    /// The audio (zones back to back) and its `LGS3` zone table, by path inside the pack.
    public var file: String
    public var zonesFile: String
    public var rate: Int?
    public var channels: Int?
    public var layers: Int?
    public var roundRobin: Int?
    public var zones: Int?
    public var releaseZones: Int?
    /// Decoded size on the iPhone, and the audio's download size.
    public var installBytes: Int64?
    public var downloadBytes: Int64?
    /// SHA-256 of the decoded PCM (zones in table order, LE Int16, interleaved): must match for a
    /// lossless codec; for AAC the zone table's own value is informative only.
    public var pcmSha256: String?
    /// Overrides the codec the file's extension names (tests).
    public var codec: PackCodec?

    public init(id: String, file: String, zonesFile: String, rate: Int? = nil, channels: Int? = nil, layers: Int? = nil, roundRobin: Int? = nil,
                zones: Int? = nil, releaseZones: Int? = nil, installBytes: Int64? = nil, downloadBytes: Int64? = nil, pcmSha256: String? = nil,
                codec: PackCodec? = nil) {
        self.id = id; self.file = file; self.zonesFile = zonesFile; self.rate = rate; self.channels = channels; self.layers = layers
        self.roundRobin = roundRobin; self.zones = zones; self.releaseZones = releaseZones; self.installBytes = installBytes
        self.downloadBytes = downloadBytes; self.pcmSha256 = pcmSha256; self.codec = codec
    }

    public var resolvedCodec: PackCodec? { codec ?? PackCodec(fileName: file) }
    public var cacheFile: String { id + ".lgs3" }
}

/// `<instrument>.json`, an `LGS3` zone table (group B): the zones of one instrument in table
/// order (kind, then pitch, velocityTop, variant), each at `offset` frames into the decoded audio,
/// counted after the encoder priming (ffmpeg and AudioToolbox both honour the m4a edit list).
/// Group B leaves 2,048 frames of silence between zones; gaps are skipped.
public struct PackZoneTable: Codable, Equatable, Sendable {
    public static let formatName = "LGS3"
    public var rate: Int
    /// 1 or 2 (interleaved L R).
    public var channels: Int
    /// `LG_V3_*` flags of the bank (rings out, Hermite, kit, stereo), passed straight to the
    /// kernel's writer, which sets LG_V3_STREAMED itself when a zone is longer than its head.
    public var flags: Int
    public var zones: [PackZone]
    /// The decoded PCM's hash as group B's ffmpeg decoded it (informative for AAC).
    public var pcmSha256: String?

    public init(rate: Int, channels: Int, flags: Int = 0, zones: [PackZone], pcmSha256: String? = nil) {
        self.rate = rate; self.channels = channels; self.flags = flags; self.zones = zones; self.pcmSha256 = pcmSha256
    }

    private enum CodingKeys: String, CodingKey { case format, formatVersion, rate, channels, flags, zones, pcmSha256 }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard (try? c.decodeIfPresent(String.self, forKey: .format)) ?? Self.formatName == Self.formatName,
              (try c.decodeIfPresent(Int.self, forKey: .formatVersion)) ?? 1 == 1 else { throw PackInstallError.badManifest("zones") }
        self.init(rate: try c.decode(Int.self, forKey: .rate), channels: try c.decodeIfPresent(Int.self, forKey: .channels) ?? 1,
                  flags: try c.decodeIfPresent(Int.self, forKey: .flags) ?? 0, zones: try c.decode([PackZone].self, forKey: .zones),
                  pcmSha256: try c.decodeIfPresent(String.self, forKey: .pcmSha256))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.formatName, forKey: .format)
        try c.encode(1, forKey: .formatVersion)
        try c.encode(rate, forKey: .rate)
        try c.encode(channels, forKey: .channels)
        try c.encode(flags, forKey: .flags)
        try c.encode(zones, forKey: .zones)
        try c.encodeIfPresent(pcmSha256, forKey: .pcmSha256)
    }

    public static func decode(_ data: Data, name: String) throws -> PackZoneTable {
        guard let table = try? JSONDecoder().decode(PackZoneTable.self, from: data), table.isValid else { throw PackInstallError.badManifest(name) }
        return table
    }

    public var isValid: Bool {
        guard (8_000...192_000).contains(rate), channels == 1 || channels == 2, !zones.isEmpty, zones.count <= 8_192 else { return false }
        return zones.allSatisfy(\.isValid)
    }

    /// Flags for the cache writer: the table's own, plus LG_V3_STEREO for two channels (the writer
    /// decides LG_V3_STREAMED from the zone lengths).
    public var headerFlags: Int32 { Int32(flags) | (channels == 2 ? Int32(LG_V3_STEREO) : 0) }

    public var pcmBytes: Int64 { zones.reduce(0) { $0 + Int64($1.frames) } * Int64(channels) * 2 }
}

public struct PackZone: Codable, Equatable, Sendable {
    public var pitch: Int32
    public var velocityTop: Int32
    public var variant: Int32
    /// 0 note, 1 release sample.
    public var kind: Int32
    /// First frame of the zone in the decoded audio (group B's `offset`).
    public var start: Int64
    public var frames: Int32
    public var loopStart: Int32
    public var loopEnd: Int32
    public var tuneCents: Float
    public var gainDB: Float

    public init(pitch: Int32, velocityTop: Int32 = 127, variant: Int32 = 0, kind: Int32 = 0, start: Int64, frames: Int32,
                loopStart: Int32 = 0, loopEnd: Int32 = 0, tuneCents: Float = 0, gainDB: Float = 0) {
        self.pitch = pitch; self.velocityTop = velocityTop; self.variant = variant; self.kind = kind; self.start = start; self.frames = frames
        self.loopStart = loopStart; self.loopEnd = loopEnd; self.tuneCents = tuneCents; self.gainDB = gainDB
    }

    private enum CodingKeys: String, CodingKey { case pitch, velocityTop, variant, kind, offset, start, frames, loopStart, loopEnd, tuneCents, gainDB }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let start = try c.decodeIfPresent(Int64.self, forKey: .offset) ?? c.decode(Int64.self, forKey: .start)
        self.init(pitch: try c.decode(Int32.self, forKey: .pitch), velocityTop: try c.decodeIfPresent(Int32.self, forKey: .velocityTop) ?? 127,
                  variant: try c.decodeIfPresent(Int32.self, forKey: .variant) ?? 0, kind: try c.decodeIfPresent(Int32.self, forKey: .kind) ?? 0,
                  start: start, frames: try c.decode(Int32.self, forKey: .frames),
                  loopStart: try c.decodeIfPresent(Int32.self, forKey: .loopStart) ?? 0, loopEnd: try c.decodeIfPresent(Int32.self, forKey: .loopEnd) ?? 0,
                  tuneCents: try c.decodeIfPresent(Float.self, forKey: .tuneCents) ?? 0, gainDB: try c.decodeIfPresent(Float.self, forKey: .gainDB) ?? 0)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pitch, forKey: .pitch)
        try c.encode(velocityTop, forKey: .velocityTop)
        try c.encode(variant, forKey: .variant)
        try c.encode(kind, forKey: .kind)
        try c.encode(start, forKey: .offset)
        try c.encode(frames, forKey: .frames)
        try c.encode(loopStart, forKey: .loopStart)
        try c.encode(loopEnd, forKey: .loopEnd)
        try c.encode(tuneCents, forKey: .tuneCents)
        try c.encode(gainDB, forKey: .gainDB)
    }

    public var isValid: Bool {
        (0...127).contains(pitch) && (1...127).contains(velocityTop) && (0...63).contains(variant) && (0...1).contains(kind)
            && start >= 0 && frames > 0 && loopStart >= 0 && loopEnd >= 0 && loopEnd <= frames && (loopEnd == 0 || loopStart < loopEnd)
            && tuneCents.isFinite && gainDB.isFinite
    }

    /// The kernel's zone (offset, resident frames and file offset are the writer's).
    public var kernelZone: LGSampleZone3 {
        LGSampleZone3(pitch: pitch, velocityTop: velocityTop, variant: variant, kind: kind, offset: 0, frames: frames, residentFrames: 0,
                      loopStart: loopStart, loopEnd: loopEnd, tuneCents: tuneCents, gainDB: gainDB, fileOffset: 0)
    }
}

// MARK: The archive

/// A pack's uncompressed POSIX ustar archive (group B: flat names, `LICENSES/` the only folder,
/// mtime 0, uid and gid 0, so a rebuild has the same sha256). 512-byte headers: the name in bytes
/// 0…99 (plus the prefix in 345…499), the size in octal in 124…135, the type in 156 (`0` a file),
/// the checksum in 148…155; data padded to 512.
public enum PackArchive {
    public struct Entry: Equatable, Sendable {
        public var name: String
        /// Where the file's data starts in the archive, and its size.
        public var offset: UInt64
        public var size: Int64
    }

    /// The regular files of the archive, in order. Throws `.integrity` on a damaged header.
    public static func entries(of url: URL) throws -> [Entry] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        var position: UInt64 = 0, result: [Entry] = []
        while position + 512 <= length {
            try handle.seek(toOffset: position)
            guard let header = try handle.read(upToCount: 512), header.count == 512 else { throw PackInstallError.integrity(url.lastPathComponent) }
            if header.allSatisfy({ $0 == 0 }) { break }
            let bytes = [UInt8](header)
            guard checksumMatches(bytes), let size = octal(bytes[124..<136]) else { throw PackInstallError.integrity(url.lastPathComponent) }
            let data = position + 512
            guard data + UInt64(size) <= length else { throw PackInstallError.integrity(url.lastPathComponent) }
            let type = bytes[156]
            if type == UInt8(ascii: "0") || type == 0 {
                let name = text(bytes[0..<100]), prefix = text(bytes[345..<500])
                result.append(Entry(name: prefix.isEmpty ? name : prefix + "/" + name, offset: data, size: size))
            }
            position = data + (UInt64(size) + 511) / 512 * 512
        }
        return result
    }

    /// Unpacks every regular file into `folder` (names must be safe relative paths) and returns
    /// them by name. `progress` gets the bytes written so far.
    public static func extract(_ url: URL, to folder: URL, progress: (Int64) -> Void = { _ in }, cancelled: () -> Bool = { false }) throws -> [String: URL] {
        let entries = try entries(of: url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var files: [String: URL] = [:], written: Int64 = 0
        for entry in entries {
            guard PackManifest.isSafe(entry.name), files[entry.name] == nil else { throw PackInstallError.integrity(entry.name) }
            let destination = folder.appendingPathComponent(entry.name)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw PackInstallError.storage(needed: entry.size) }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            try handle.seek(toOffset: entry.offset)
            var remaining = entry.size
            while remaining > 0 {
                if cancelled() { throw PackInstallError.cancelled }
                guard let chunk = try handle.read(upToCount: Int(min(remaining, 1 << 20))), !chunk.isEmpty else { throw PackInstallError.integrity(entry.name) }
                try output.write(contentsOf: chunk)
                remaining -= Int64(chunk.count); written += Int64(chunk.count)
                progress(written)
            }
            files[entry.name] = destination
        }
        return files
    }

    /// Writes an archive of `files` in order, like group B's (fixtures and tests).
    public static func write(_ files: [(name: String, data: Data)], to url: URL) throws {
        var archive = Data()
        for file in files {
            var header = [UInt8](repeating: 0, count: 512)
            func put(_ value: String, at offset: Int, width: Int) {
                for (index, byte) in value.utf8.prefix(width).enumerated() { header[offset + index] = byte }
            }
            let parts = file.name.split(separator: "/").map(String.init)
            let name = file.name.utf8.count <= 100 ? file.name : parts.last ?? file.name
            put(name, at: 0, width: 100)
            if name != file.name { put(parts.dropLast().joined(separator: "/"), at: 345, width: 155) }
            put("0000644", at: 100, width: 8); put("0000000", at: 108, width: 8); put("0000000", at: 116, width: 8)
            put(padded(octal: file.data.count, width: 11), at: 124, width: 12)
            put("00000000000", at: 136, width: 12)
            header[156] = UInt8(ascii: "0")
            put("ustar", at: 257, width: 6); put("00", at: 263, width: 2)
            for index in 148..<156 { header[index] = 0x20 }
            let sum = header.reduce(0) { $0 + Int($1) }
            put(padded(octal: sum, width: 6), at: 148, width: 6)
            header[154] = 0; header[155] = 0x20
            archive.append(contentsOf: header)
            archive.append(file.data)
            archive.append(Data(count: (512 - file.data.count % 512) % 512))
        }
        archive.append(Data(count: 1_024))
        try archive.write(to: url)
    }

    private static func padded(octal value: Int, width: Int) -> String {
        let digits = String(value, radix: 8)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }

    private static func checksumMatches(_ header: [UInt8]) -> Bool {
        guard let stored = octal(header[148..<156]) else { return false }
        var sum = 0
        for (index, byte) in header.enumerated() { sum += (148..<156).contains(index) ? 0x20 : Int(byte) }
        return Int64(sum) == stored
    }

    private static func octal(_ field: ArraySlice<UInt8>) -> Int64? {
        let digits = field.drop { $0 == 0x20 }.prefix { $0 != 0 && $0 != 0x20 }
        guard !digits.isEmpty else { return nil }
        var value: Int64 = 0
        for byte in digits {
            guard (48...55).contains(byte) else { return nil }
            value = value * 8 + Int64(byte - 48)
        }
        return value
    }

    private static func text(_ field: ArraySlice<UInt8>) -> String {
        String(decoding: field.prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// `SoundPacks/<pack>/installed.json`: the version on the iPhone and each cache's checksums.
public struct InstalledPackRecord: Codable, Equatable, Sendable {
    public struct Instrument: Codable, Equatable, Sendable {
        public var id: String
        public var file: String
        public var bytes: Int64
        /// The kernel writer's hash of the decoded PCM.
        public var pcmSha256: String
        /// Hash of the whole cache file, for the deep check.
        public var fileSha256: String
        public init(id: String, file: String, bytes: Int64, pcmSha256: String, fileSha256: String) {
            self.id = id; self.file = file; self.bytes = bytes; self.pcmSha256 = pcmSha256; self.fileSha256 = fileSha256
        }
    }
    public static let fileName = "installed.json"
    public var format: Int
    public var id: String
    public var version: Int
    public var instruments: [Instrument]
    public init(format: Int = 1, id: String, version: Int, instruments: [Instrument]) {
        self.format = format; self.id = id; self.version = version; self.instruments = instruments
    }
    public var bytes: Int64 { instruments.reduce(0) { $0 + $1.bytes } }
}

/// The result of the launch check (`PackEvent.reconciled`).
public struct PackHealth: Equatable, Sendable {
    public var installedVersion: Int?
    public var healthy: Bool
    public init(installedVersion: Int?, healthy: Bool) { self.installedVersion = installedVersion; self.healthy = healthy }
}

// MARK: Where things live

/// `Application Support/SoundPacks`: installed caches, the install staging and downloads, all
/// excluded from iCloud backup (they can be downloaded again).
public struct PackLayout: Equatable, Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    /// The app's real location (`folder` "SoundPacks"; UI tests use their own folder).
    public static func applicationSupport(folder: String = "SoundPacks") throws -> PackLayout {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return PackLayout(root: support.appendingPathComponent(folder, isDirectory: true))
    }

    public func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    public func versionFolder(_ id: String, _ version: Int) -> URL { folder(id).appendingPathComponent("v\(version)", isDirectory: true) }
    public func record(_ id: String) -> URL { folder(id).appendingPathComponent(InstalledPackRecord.fileName) }
    public func cache(_ id: String, _ version: Int, file: String) -> URL { versionFolder(id, version).appendingPathComponent(file) }
    public var stagingRoot: URL { root.appendingPathComponent(".staging", isDirectory: true) }
    public func staging(_ id: String, _ version: Int) -> URL { stagingRoot.appendingPathComponent("\(id)-v\(version)", isDirectory: true) }
    /// Where a transport keeps a pack's files until it is installed.
    public var downloadsRoot: URL { root.appendingPathComponent(".downloads", isDirectory: true) }
    public func downloads(_ id: String, _ version: Int) -> URL { downloadsRoot.appendingPathComponent(id, isDirectory: true).appendingPathComponent("v\(version)", isDirectory: true) }
    public func downloads(_ id: String) -> URL { downloadsRoot.appendingPathComponent(id, isDirectory: true) }
    /// The last `packs.json`, so installed packs show offline.
    public var catalogCache: URL { root.appendingPathComponent("catalog.json") }

    /// Creates the root and keeps it (and everything below) out of iCloud backup.
    public func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        Self.excludeFromBackup(root)
    }

    public static func excludeFromBackup(_ url: URL) {
        #if canImport(Darwin)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(values)
        #endif
    }

    /// Ids of packs with an `installed.json`.
    public func installedIDs() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { !$0.hasPrefix(".") && FileManager.default.fileExists(atPath: record($0).path) }.sorted()
    }
}

// MARK: SHA-256

/// Streaming SHA-256 (CryptoKit on Apple platforms, a portable implementation elsewhere).
public struct PackSHA256 {
    #if canImport(CryptoKit)
    private var hasher = CryptoKit.SHA256()
    #else
    private var hasher = SoftSHA256()
    #endif

    public init() {}

    public mutating func update(_ bytes: UnsafeRawBufferPointer) { hasher.update(bufferPointer: bytes) }
    public mutating func update(_ data: Data) { data.withUnsafeBytes { update($0) } }

    public mutating func finalize() -> String {
        #if canImport(CryptoKit)
        return PackSHA256.hex(Array(hasher.finalize()))
        #else
        return PackSHA256.hex(hasher.finalize())
        #endif
    }

    public static func hex(_ data: Data) -> String {
        var hasher = PackSHA256(); hasher.update(data); return hasher.finalize()
    }

    /// The file's hash, read 1 MB at a time; `progress` gets the bytes read so far.
    public static func file(_ url: URL, progress: (Int64) -> Void = { _ in }, cancelled: () -> Bool = { false }) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = PackSHA256(), read: Int64 = 0
        while true {
            if cancelled() { throw PackInstallError.cancelled }
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
            hasher.update(chunk)
            read += Int64(chunk.count)
            progress(read)
        }
        return hasher.finalize()
    }

    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8](); out.reserveCapacity(bytes.count * 2)
        for byte in bytes { out.append(digits[Int(byte >> 4)]); out.append(digits[Int(byte & 15)]) }
        return String(decoding: out, as: UTF8.self)
    }

    /// 64 lowercase hex digits.
    public static func isHex(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// FIPS 180-4 SHA-256, for platforms without CryptoKit (Linux tests). Checked against the
/// kernel's `lg_sha256` in the tests.
struct SoftSHA256 {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
        0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
        0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
        0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]
    private var state: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    private var pending: [UInt8] = []
    private var length: UInt64 = 0
    private var schedule = [UInt32](repeating: 0, count: 64)

    mutating func update(bufferPointer bytes: UnsafeRawBufferPointer) {
        guard let base = bytes.baseAddress, bytes.count > 0 else { return }
        length &+= UInt64(bytes.count)
        var index = 0
        if !pending.isEmpty {
            let take = min(64 - pending.count, bytes.count)
            pending.append(contentsOf: UnsafeRawBufferPointer(start: base, count: take))
            index = take
            if pending.count == 64 { let block = pending; pending.removeAll(keepingCapacity: true); block.withUnsafeBytes { compress($0.baseAddress!) } }
        }
        while index + 64 <= bytes.count { compress(base + index); index += 64 }
        if index < bytes.count { pending.append(contentsOf: UnsafeRawBufferPointer(start: base + index, count: bytes.count - index)) }
    }

    mutating func finalize() -> [UInt8] {
        let bits = length &* 8
        var tail: [UInt8] = [0x80]
        while (pending.count + tail.count) % 64 != 56 { tail.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) { tail.append(UInt8(truncatingIfNeeded: bits >> UInt64(shift))) }
        let total = length
        tail.withUnsafeBytes { update(bufferPointer: $0) }
        length = total
        var out: [UInt8] = []
        for word in state { for shift in stride(from: 24, through: 0, by: -8) { out.append(UInt8(truncatingIfNeeded: word >> UInt32(shift))) } }
        return out
    }

    private mutating func compress(_ block: UnsafeRawPointer) {
        for i in 0..<16 {
            let b = block + i * 4
            schedule[i] = UInt32(b.load(fromByteOffset: 0, as: UInt8.self)) << 24 | UInt32(b.load(fromByteOffset: 1, as: UInt8.self)) << 16
                | UInt32(b.load(fromByteOffset: 2, as: UInt8.self)) << 8 | UInt32(b.load(fromByteOffset: 3, as: UInt8.self))
        }
        for i in 16..<64 {
            let x = schedule[i - 15], y = schedule[i - 2]
            let s0 = x.rotatedRight(7) ^ x.rotatedRight(18) ^ (x >> 3)
            let s1 = y.rotatedRight(17) ^ y.rotatedRight(19) ^ (y >> 10)
            schedule[i] = schedule[i - 16] &+ s0 &+ schedule[i - 7] &+ s1
        }
        var a = state[0], b = state[1], c = state[2], d = state[3], e = state[4], f = state[5], g = state[6], h = state[7]
        for i in 0..<64 {
            let t1 = h &+ (e.rotatedRight(6) ^ e.rotatedRight(11) ^ e.rotatedRight(25)) &+ ((e & f) ^ (~e & g)) &+ Self.k[i] &+ schedule[i]
            let t2 = (a.rotatedRight(2) ^ a.rotatedRight(13) ^ a.rotatedRight(22)) &+ ((a & b) ^ (a & c) ^ (b & c))
            h = g; g = f; f = e; e = d &+ t1; d = c; c = b; b = a; a = t1 &+ t2
        }
        state[0] &+= a; state[1] &+= b; state[2] &+= c; state[3] &+= d; state[4] &+= e; state[5] &+= f; state[6] &+= g; state[7] &+= h
    }
}

private extension UInt32 {
    func rotatedRight(_ n: UInt32) -> UInt32 { (self >> n) | (self << (32 - n)) }
}

// MARK: Decoding

/// Opens an instrument's audio for decoding (AudioToolbox for AAC in the app, WAV here).
public protocol PackAudioDecoding: Sendable {
    func open(_ url: URL) throws -> any PackAudioReader
}

/// Sequential reader of decoded, interleaved Int16 frames.
public protocol PackAudioReader: AnyObject {
    var rate: Int { get }
    var channels: Int { get }
    func seek(to frame: Int64) throws
    /// Up to `frames` frames into `buffer` (`frames × channels` samples); 0 at the end.
    func read(into buffer: UnsafeMutablePointer<Int16>, frames: Int) throws -> Int
}

/// 16-bit PCM RIFF/WAVE (mono or stereo): the fixture packs and tests.
public struct WAVPackDecoder: PackAudioDecoding {
    public init() {}
    public func open(_ url: URL) throws -> any PackAudioReader { try WAVPackReader(url: url) }

    /// A 16-bit PCM WAV file of interleaved samples.
    public static func encode(_ samples: [Int16], rate: Int, channels: Int) -> Data {
        var data = Data()
        func put32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func put16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put32(36 + bytes); data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); put32(16); put16(1); put16(UInt16(channels)); put32(UInt32(rate))
        put32(UInt32(rate * channels * 2)); put16(UInt16(channels * 2)); put16(16)
        data.append(contentsOf: Array("data".utf8)); put32(bytes)
        for sample in samples { put16(UInt16(bitPattern: sample)) }
        return data
    }
}

final class WAVPackReader: PackAudioReader {
    let rate: Int
    let channels: Int
    private let handle: FileHandle
    private let dataOffset: UInt64
    private let frameCount: Int64
    private var position: Int64 = 0

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        let header = try handle.read(upToCount: 1 << 16) ?? Data()
        func u32(_ at: Int) -> UInt32 { header.subdata(in: at..<at + 4).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) } }
        func u16(_ at: Int) -> UInt16 { header.subdata(in: at..<at + 2).withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self)) } }
        guard header.count >= 44, header.prefix(4) == Data("RIFF".utf8), header.subdata(in: 8..<12) == Data("WAVE".utf8) else {
            try? handle.close(); throw PackInstallError.decode("wav")
        }
        var cursor = 12, format: (channels: Int, rate: Int, bits: Int)?, data: (offset: Int, bytes: Int)?
        while cursor + 8 <= header.count, data == nil {
            let tag = header.subdata(in: cursor..<cursor + 4), size = Int(u32(cursor + 4))
            if tag == Data("fmt ".utf8), cursor + 24 <= header.count {
                let kind = u16(cursor + 8)
                guard kind == 1 || kind == 0xFFFE else { break }
                format = (Int(u16(cursor + 10)), Int(u32(cursor + 12)), Int(u16(cursor + 22)))
            } else if tag == Data("data".utf8) {
                data = (cursor + 8, size)
            }
            cursor += 8 + size + (size & 1)
        }
        guard let format, let data, format.bits == 16, format.channels == 1 || format.channels == 2, format.rate > 0 else {
            try? handle.close(); throw PackInstallError.decode("wav")
        }
        channels = format.channels; rate = format.rate; dataOffset = UInt64(data.offset)
        frameCount = Int64(data.bytes / (2 * format.channels))
        try handle.seek(toOffset: dataOffset)
    }

    deinit { try? handle.close() }

    func seek(to frame: Int64) throws {
        position = min(max(0, frame), frameCount)
        try handle.seek(toOffset: dataOffset + UInt64(position) * UInt64(channels * 2))
    }

    func read(into buffer: UnsafeMutablePointer<Int16>, frames: Int) throws -> Int {
        let wanted = Int(min(Int64(frames), frameCount - position))
        guard wanted > 0, let chunk = try handle.read(upToCount: wanted * channels * 2) else { return 0 }
        let got = chunk.count / (channels * 2)
        chunk.withUnsafeBytes { raw in
            for i in 0..<(got * channels) { buffer[i] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)) }
        }
        position += Int64(got)
        return got
    }
}

// MARK: The cache writer

/// Header facts of a cache (`lg_pack_check`).
public struct PackCacheInfo: Equatable, Sendable {
    public var version, rate, channels, zoneCount, headFrames, flags: Int
    public var pcmFrames, fileBytes: Int64
    public init(version: Int, rate: Int, channels: Int, zoneCount: Int, headFrames: Int, flags: Int, pcmFrames: Int64, fileBytes: Int64) {
        self.version = version; self.rate = rate; self.channels = channels; self.zoneCount = zoneCount; self.headFrames = headFrames
        self.flags = flags; self.pcmFrames = pcmFrames; self.fileBytes = fileBytes
    }
}

/// Writes and checks `.lgs3` caches: the kernel (`KernelPackCache`, what the app uses), or the
/// stand-in the domain tests use.
public protocol PackCacheBackend: Sendable {
    /// FLAC plus its zone JSON → cache; the decoded PCM's sha256, or nil on failure (no file left).
    func decodeFLAC(_ flac: URL, zones: URL, to out: URL, headMs: Int) -> String?
    func beginWrite(_ out: URL, rate: Int, channels: Int, zoneCount: Int, headMs: Int, flags: Int32) -> (any PackCacheSink)?
    /// Header and bounds check without reading the PCM; nil when missing or damaged.
    func check(_ cache: URL) -> PackCacheInfo?
}

public protocol PackCacheSink: AnyObject {
    /// `zone` non-nil starts the next zone (table order); nil appends to the current one.
    func append(zone: PackZone?, pcm: UnsafePointer<Int16>, frames: Int, channels: Int) -> Bool
    /// Completes the cache (fsync, rename into place) and returns the PCM sha256.
    func finish() -> String?
    func cancel()
}

/// The kernel's writer and checker, through group A's wrappers (`PackCacheWriter`, `PackCache`,
/// InstrumentKernel.swift; GrillaPack.h): page-aligned `.lgs3` with a checksummed table.
public struct KernelPackCache: PackCacheBackend {
    public init() {}

    /// The kernel can write caches (always since group A's writer merged; a probe for tests).
    public static let isAvailable: Bool = {
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent("lgs3-probe-\(UUID().uuidString).lgs3")
        guard let writer = PackCacheWriter(output: probe, rate: 44_100, channels: 1, zoneCount: 1) else { return false }
        writer.cancel()
        try? FileManager.default.removeItem(at: probe)
        return true
    }()

    public func decodeFLAC(_ flac: URL, zones: URL, to out: URL, headMs: Int) -> String? {
        (try? PackCache.decode(flac: flac, zones: zones, to: out, headMs: headMs)).flatMap { PackSHA256.isHex($0) ? $0 : nil }
    }

    /// Group B's table flags go straight through (A ignores the zones' offsets and fills them in).
    public func beginWrite(_ out: URL, rate: Int, channels: Int, zoneCount: Int, headMs: Int, flags: Int32) -> (any PackCacheSink)? {
        guard let writer = PackCacheWriter(output: out, rate: rate, channels: channels, zoneCount: zoneCount, headMs: headMs,
                                           flags: InstrumentBankFlags(rawValue: flags)) else { return nil }
        return KernelPackWriter(writer)
    }

    public func check(_ cache: URL) -> PackCacheInfo? {
        guard let info = PackCache.check(cache) else { return nil }
        return PackCacheInfo(version: info.version, rate: info.rate, channels: info.channels, zoneCount: info.zoneCount, headFrames: info.headFrames,
                             flags: Int(info.flags.rawValue), pcmFrames: info.pcmFrames, fileBytes: info.fileBytes)
    }

    static func string(_ hex: [CChar]) -> String? {
        let value = String(decoding: hex.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return PackSHA256.isHex(value) ? value : nil
    }
}

final class KernelPackWriter: PackCacheSink {
    private let writer: PackCacheWriter
    init(_ writer: PackCacheWriter) { self.writer = writer }

    func append(zone: PackZone?, pcm: UnsafePointer<Int16>, frames: Int, channels: Int) -> Bool {
        guard channels == writer.channels else { return false }
        let buffer = UnsafeBufferPointer(start: pcm, count: frames * channels)
        if let zone { return writer.begin(zone: zone.kernelZone, pcm: buffer) }
        return writer.append(buffer)
    }

    func finish() -> String? { writer.finish().flatMap { PackSHA256.isHex($0) ? $0 : nil } }

    func cancel() { writer.cancel() }
}

/// A stand-in cache for the domain tests (the app always uses the kernel's): magic "LGSX",
/// a JSON header, then the PCM. Same PCM hash rule as the kernel; `lg_pack_load` never opens it,
/// so a song falls back to core. FLAC is not supported.
public struct StandInPackCache: PackCacheBackend {
    struct Header: Codable { var rate, channels, headMs: Int; var flags: Int32; var zones: [PackZone] }
    public init() {}

    public func decodeFLAC(_ flac: URL, zones: URL, to out: URL, headMs: Int) -> String? { nil }

    public func beginWrite(_ out: URL, rate: Int, channels: Int, zoneCount: Int, headMs: Int, flags: Int32) -> (any PackCacheSink)? {
        StandInPackWriter(out: out, header: Header(rate: rate, channels: channels, headMs: headMs, flags: flags, zones: []), zoneCount: zoneCount)
    }

    public func check(_ cache: URL) -> PackCacheInfo? {
        guard let handle = try? FileHandle(forReadingFrom: cache) else { return nil }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 8), start.count == 8, start.prefix(4) == Data("LGSX".utf8) else { return nil }
        let length = Int(start.subdata(in: 4..<8).withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) })
        guard let json = try? handle.read(upToCount: length), let header = try? JSONDecoder().decode(Header.self, from: json),
              let end = try? handle.seekToEnd() else { return nil }
        let frames = header.zones.reduce(Int64(0)) { $0 + Int64($1.frames) }
        guard Int64(end) == 8 + Int64(length) + frames * Int64(header.channels) * 2 else { return nil }
        return PackCacheInfo(version: 0, rate: header.rate, channels: header.channels, zoneCount: header.zones.count,
                             headFrames: header.rate * header.headMs / 1_000, flags: Int(header.flags), pcmFrames: frames, fileBytes: Int64(end))
    }
}

final class StandInPackWriter: PackCacheSink {
    private let out: URL
    private let body: URL
    private var header: StandInPackCache.Header
    private let zoneCount: Int
    private var handle: FileHandle?
    private var hasher = PackSHA256()
    private var written: Int64 = 0

    init?(out: URL, header: StandInPackCache.Header, zoneCount: Int) {
        self.out = out; self.header = header; self.zoneCount = zoneCount
        body = out.deletingLastPathComponent().appendingPathComponent(out.lastPathComponent + ".pcm-tmp")
        guard FileManager.default.createFile(atPath: body.path, contents: nil), let handle = try? FileHandle(forWritingTo: body) else { return nil }
        self.handle = handle
    }

    deinit { cancel() }

    func append(zone: PackZone?, pcm: UnsafePointer<Int16>, frames: Int, channels: Int) -> Bool {
        guard let handle, channels == header.channels, frames >= 0 else { return false }
        if let zone {
            guard header.zones.count < zoneCount, header.zones.last.map({ written == Int64($0.frames) }) ?? true else { return false }
            header.zones.append(zone); written = 0
        }
        guard let current = header.zones.last, written + Int64(frames) <= Int64(current.frames) else { return false }
        let bytes = UnsafeRawBufferPointer(start: pcm, count: frames * channels * 2)
        hasher.update(bytes)
        do { try handle.write(contentsOf: Data(bytes: UnsafeRawPointer(pcm), count: bytes.count)) } catch { return false }
        written += Int64(frames)
        return true
    }

    func finish() -> String? {
        guard let handle else { return nil }
        defer { cancel() }
        guard header.zones.count == zoneCount, header.zones.last.map({ written == Int64($0.frames) }) ?? false,
              let json = try? JSONEncoder().encode(header) else { return nil }
        try? handle.close(); self.handle = nil
        var file = Data("LGSX".utf8)
        withUnsafeBytes(of: UInt32(json.count).littleEndian) { file.append(contentsOf: $0) }
        file.append(json)
        guard let pcm = try? Data(contentsOf: body) else { return nil }
        file.append(pcm)
        let temporary = out.deletingLastPathComponent().appendingPathComponent(out.lastPathComponent + ".tmp")
        do {
            try file.write(to: temporary)
            if FileManager.default.fileExists(atPath: out.path) { try FileManager.default.removeItem(at: out) }
            try FileManager.default.moveItem(at: temporary, to: out)
        } catch { return nil }
        return hasher.finalize()
    }

    func cancel() {
        try? handle?.close(); handle = nil
        try? FileManager.default.removeItem(at: body)
    }
}

// MARK: The installer

public enum PackInstallError: Error, Equatable, Sendable {
    /// A file or the decoded PCM does not match its sha256 or size.
    case integrity(String)
    case badManifest(String)
    case storage(needed: Int64)
    case unsupportedCodec(String)
    case decode(String)
    /// The cache writer could not start (the kernel refused the header or the folder).
    case cacheUnavailable
    case cancelled

    public var failure: PackFailure {
        switch self {
        case .integrity, .badManifest: .integrity
        case .storage: .storage
        case .unsupportedCodec: .appUpdateRequired
        case .decode, .cacheUnavailable, .cancelled: .unknown
        }
    }
}

public struct PackInstaller: Sendable {
    public var layout: PackLayout
    public var cache: any PackCacheBackend
    public var decoders: [PackCodec: any PackAudioDecoding]
    /// Free space for important usage; nil skips the check (tests).
    public var freeBytes: @Sendable () -> Int64?
    /// The install may need 1.5× the cache it still has to write: the temporary file before its
    /// rename, plus the file system's own margin.
    public static let peakFactor = 1.5
    public static let chunkFrames = 16_384

    public init(layout: PackLayout, cache: any PackCacheBackend = KernelPackCache(), decoders: [PackCodec: any PackAudioDecoding] = [.wav: WAVPackDecoder()],
                freeBytes: @escaping @Sendable () -> Int64? = { nil }) {
        self.layout = layout; self.cache = cache; self.decoders = decoders; self.freeBytes = freeBytes
    }

    /// Group B's order of checks: the whole archive against `packs.json`, then unpack it (next to
    /// itself, deleting it after), then `pack.json` against the catalog, then every file's size and
    /// sha256 (and each licence text's sha256) against `pack.json`. Already unpacked files skip the
    /// first two steps. `progress` goes from 0 to 1.
    public func verify(_ pack: SoundPack, files: PackFiles, progress: (Double) -> Void = { _ in }, cancelled: () -> Bool = { false }) throws -> PackManifest {
        var files = files, base = 0.0, span = 1.0
        progress(0)
        if let archive = files.archive {
            let size = Double(max(1, Self.size(of: archive) ?? 1))
            if let expected = pack.archiveSha256 {
                let hash = try PackSHA256.file(archive, progress: { read in progress(0.4 * Double(read) / size) }, cancelled: cancelled)
                guard hash == expected.lowercased() else { throw PackInstallError.integrity(pack.archiveName) }
            }
            let unpacked = try PackArchive.extract(archive, to: files.root, progress: { written in progress(0.4 + 0.2 * Double(written) / size) },
                                                   cancelled: cancelled)
            try? FileManager.default.removeItem(at: archive)
            files = PackFiles(root: files.root, files: unpacked)
            base = 0.6; span = 0.4
        }
        guard let manifestURL = files.files[PackManifest.fileName], let data = try? Data(contentsOf: manifestURL) else {
            throw PackInstallError.integrity(PackManifest.fileName)
        }
        if !pack.manifestSha256.isEmpty, PackSHA256.hex(data) != pack.manifestSha256.lowercased() { throw PackInstallError.integrity(PackManifest.fileName) }
        let manifest = try PackManifest.decode(data)
        guard manifest.id == pack.id, manifest.version == pack.version else { throw PackInstallError.integrity(PackManifest.fileName) }
        let total = Double(max(1, manifest.totalBytes))
        var done: Int64 = 0
        for entry in manifest.files {
            guard let url = files.files[entry.path], Self.size(of: url) == entry.bytes else { throw PackInstallError.integrity(entry.path) }
            let before = done
            let hash = try PackSHA256.file(url, progress: { read in progress(base + span * Double(before + read) / total) }, cancelled: cancelled)
            guard hash == entry.sha256.lowercased() else { throw PackInstallError.integrity(entry.path) }
            done += entry.bytes
        }
        for licence in manifest.licences {
            guard let url = files.files[licence.file], try PackSHA256.file(url, cancelled: cancelled) == licence.sha256.lowercased() else {
                throw PackInstallError.integrity(licence.file)
            }
        }
        progress(1)
        return manifest
    }

    /// Decodes every instrument into the staging folder (skipping those a previous run finished),
    /// then moves the pack into place in one rename and records it. `progress(done, total)`
    /// counts instruments.
    @discardableResult
    public func install(_ pack: SoundPack, manifest: PackManifest, files: PackFiles, progress: (Int, Int) -> Void = { _, _ in },
                        cancelled: () -> Bool = { false }) throws -> InstalledPackRecord {
        try layout.prepare()
        let staging = layout.staging(pack.id, pack.version)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let total = manifest.instruments.count
        var finished = manifest.instruments.compactMap { finishedInstrument($0, in: staging) }
        try checkStorage(pack, manifest: manifest, skipping: Set(finished.map(\.id)))
        progress(finished.count, total)
        for entry in manifest.instruments where !finished.contains(where: { $0.id == entry.id }) {
            if cancelled() { throw PackInstallError.cancelled }
            let record = try installInstrument(entry, manifest: manifest, files: files, staging: staging)
            finished.append(record)
            progress(finished.count, total)
        }
        let ordered = manifest.instruments.compactMap { entry in finished.first { $0.id == entry.id } }
        let record = InstalledPackRecord(id: pack.id, version: pack.version, instruments: ordered)
        try commit(record, staging: staging)
        return record
    }

    /// The launch check: `installed.json`, each cache's size and header; `deep` also hashes the files.
    public func check(_ id: String, deep: Bool = false) -> PackHealth {
        guard let record = installedRecord(id) else { return PackHealth(installedVersion: nil, healthy: false) }
        let healthy = record.instruments.allSatisfy { instrument in
            let url = layout.cache(id, record.version, file: instrument.file)
            guard Self.size(of: url) == instrument.bytes, cache.check(url) != nil else { return false }
            return !deep || (try? PackSHA256.file(url)) == instrument.fileSha256
        }
        return PackHealth(installedVersion: record.version, healthy: healthy && !record.instruments.isEmpty)
    }

    public func installedRecord(_ id: String) -> InstalledPackRecord? {
        guard let data = try? Data(contentsOf: layout.record(id)), let record = try? JSONDecoder().decode(InstalledPackRecord.self, from: data),
              record.id == id else { return nil }
        return record
    }

    /// The installed cache of `file`, nil when the pack (or the file) is not installed.
    public func cacheURL(_ id: String, file: String) -> URL? {
        guard let record = installedRecord(id), record.instruments.contains(where: { $0.file == file }) else { return nil }
        return layout.cache(id, record.version, file: file)
    }

    /// Deletes the installed caches (every version) and the staging. A cache a playing bank still
    /// has open stays readable until it is closed (POSIX unlink).
    public func remove(_ id: String) throws {
        discardStaging(id)
        if FileManager.default.fileExists(atPath: layout.folder(id).path) { try FileManager.default.removeItem(at: layout.folder(id)) }
    }

    public func discardStaging(_ id: String) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: layout.stagingRoot.path)) ?? []
        for name in names where name.hasPrefix(id + "-v") {
            try? FileManager.default.removeItem(at: layout.stagingRoot.appendingPathComponent(name))
        }
    }

    /// Bytes the installed packs use on the iPhone.
    public func installedBytes() -> Int64 {
        layout.installedIDs().reduce(0) { $0 + (installedRecord($1)?.bytes ?? 0) }
    }

    // MARK: Steps

    private func checkStorage(_ pack: SoundPack, manifest: PackManifest, skipping done: Set<String>) throws {
        guard let free = freeBytes() else { return }
        let fallback = pack.installBytes / Int64(max(1, manifest.instruments.count))
        let remaining = manifest.instruments.filter { !done.contains($0.id) }.reduce(Int64(0)) { $0 + ($1.installBytes ?? fallback) }
        let needed = Int64((Double(remaining) * Self.peakFactor).rounded(.up))
        if free < needed { throw PackInstallError.storage(needed: needed - free) }
    }

    /// A previous run's result for this instrument, when its cache is complete.
    private func finishedInstrument(_ entry: PackInstrumentEntry, in staging: URL) -> InstalledPackRecord.Instrument? {
        let marker = staging.appendingPathComponent(entry.id + ".done")
        guard let data = try? Data(contentsOf: marker), let record = try? JSONDecoder().decode(InstalledPackRecord.Instrument.self, from: data),
              Self.size(of: staging.appendingPathComponent(record.file)) == record.bytes else { return nil }
        return record
    }

    private func installInstrument(_ entry: PackInstrumentEntry, manifest: PackManifest, files: PackFiles, staging: URL) throws -> InstalledPackRecord.Instrument {
        guard let audio = files.files[entry.file], let zones = files.files[entry.zonesFile] else { throw PackInstallError.integrity(entry.file) }
        let out = staging.appendingPathComponent(entry.cacheFile)
        let pcmSha = try decode(entry, audio: audio, zones: zones, to: out, headMs: manifest.headMs)
        if entry.resolvedCodec?.isLossless == true, let expected = entry.pcmSha256, expected.lowercased() != pcmSha {
            try? FileManager.default.removeItem(at: out)
            throw PackInstallError.integrity(entry.id)
        }
        guard cache.check(out) != nil, let bytes = Self.size(of: out) else {
            try? FileManager.default.removeItem(at: out)
            throw PackInstallError.decode(entry.id)
        }
        let record = InstalledPackRecord.Instrument(id: entry.id, file: entry.cacheFile, bytes: bytes, pcmSha256: pcmSha, fileSha256: try PackSHA256.file(out))
        try JSONEncoder().encode(record).write(to: staging.appendingPathComponent(entry.id + ".done"), options: .atomic)
        return record
    }

    private func decode(_ entry: PackInstrumentEntry, audio: URL, zones: URL, to out: URL, headMs: Int) throws -> String {
        guard let codec = entry.resolvedCodec else { throw PackInstallError.unsupportedCodec(entry.file) }
        if codec == .flac {
            guard let sha = cache.decodeFLAC(audio, zones: zones, to: out, headMs: headMs) else {
                throw KernelPackCache.isAvailable || !(cache is KernelPackCache) ? PackInstallError.decode(entry.id) : PackInstallError.cacheUnavailable
            }
            return sha
        }
        guard let decoder = decoders[codec] else { throw PackInstallError.unsupportedCodec(codec.rawValue) }
        let table = try PackZoneTable.decode(try Data(contentsOf: zones), name: entry.zonesFile)
        let reader = try decoder.open(audio)
        guard reader.channels == table.channels, reader.rate == table.rate else { throw PackInstallError.decode(entry.id) }
        guard let writer = cache.beginWrite(out, rate: table.rate, channels: table.channels, zoneCount: table.zones.count, headMs: headMs,
                                            flags: table.headerFlags) else { throw PackInstallError.cacheUnavailable }
        do {
            try copyZones(table, from: reader, to: writer, name: entry.id)
        } catch {
            writer.cancel(); throw error
        }
        guard let sha = writer.finish() else { throw PackInstallError.decode(entry.id) }
        return sha
    }

    /// Each zone's frames, in table order, in chunks; seeks over gaps (and back, if a table is
    /// out of order).
    private func copyZones(_ table: PackZoneTable, from reader: any PackAudioReader, to writer: any PackCacheSink, name: String) throws {
        let chunk = Self.chunkFrames, channels = table.channels
        var buffer = [Int16](repeating: 0, count: chunk * channels)
        var position: Int64 = 0
        for zone in table.zones {
            if zone.start != position { try reader.seek(to: zone.start); position = zone.start }
            var remaining = Int(zone.frames), first = true
            while remaining > 0 {
                let wanted = min(chunk, remaining)
                let got = try buffer.withUnsafeMutableBufferPointer { try reader.read(into: $0.baseAddress!, frames: wanted) }
                guard got > 0 else { throw PackInstallError.decode(name) }
                let ok = buffer.withUnsafeBufferPointer { writer.append(zone: first ? zone : nil, pcm: $0.baseAddress!, frames: got, channels: channels) }
                guard ok else { throw PackInstallError.decode(name) }
                first = false; remaining -= got; position += Int64(got)
            }
        }
    }

    /// Staging → `<pack>/v<version>/` in one rename, then `installed.json`, then older versions go.
    private func commit(_ record: InstalledPackRecord, staging: URL) throws {
        let manager = FileManager.default
        for instrument in record.instruments { try? manager.removeItem(at: staging.appendingPathComponent(instrument.id + ".done")) }
        let final = layout.versionFolder(record.id, record.version)
        try manager.createDirectory(at: layout.folder(record.id), withIntermediateDirectories: true)
        if manager.fileExists(atPath: final.path) { try manager.removeItem(at: final) }
        try manager.moveItem(at: staging, to: final)
        PackLayout.excludeFromBackup(final)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(record).write(to: layout.record(record.id), options: .atomic)
        let names = (try? manager.contentsOfDirectory(atPath: layout.folder(record.id).path)) ?? []
        for name in names where name.hasPrefix("v") && name != final.lastPathComponent {
            try? manager.removeItem(at: layout.folder(record.id).appendingPathComponent(name))
        }
    }

    static func size(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true,
              let size = values.fileSize else { return nil }
        return Int64(size)
    }
}

// MARK: - The fixture pack (tests, `--pack-source=fixture`)

/// A small generated pack in group B's exact format: `packs.json` and one ustar archive
/// (`fixture-v<n>.tar`: `pack.json`, two instruments as WAV, one mono keys and one stereo kit,
/// with their `LGS3` zone tables, then `LICENSES/fixture.txt`). About 120 KB.
public enum PackFixture {
    public static let packID = "fixture"
    public static let instrumentIDs = ["fixture-keys", "fixture-pad"]
    public static let rate = 22_050

    public struct Options: Sendable {
        public var version: Int
        /// The download size `packs.json` declares (the cellular prompt needs a large pack).
        public var declaredDownloadBytes: Int64?
        /// Extra catalog-only packs ("fixture-1"…), for the all-states screen.
        public var extraPacks: Int
        public init(version: Int = 1, declaredDownloadBytes: Int64? = nil, extraPacks: Int = 0) {
            self.version = version; self.declaredDownloadBytes = declaredDownloadBytes; self.extraPacks = extraPacks
        }
    }

    /// The archive's name for a version.
    public static func archiveName(version: Int = 1) -> String { "\(packID)-v\(version).tar" }

    /// Writes `packs.json` and the archive under `root` and returns the catalog.
    @discardableResult
    public static func write(to root: URL, options: Options = Options()) throws -> PackCatalog {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var members: [(name: String, data: Data)] = [], files: [PackFileEntry] = []
        var instruments: [PackInstrumentEntry] = [], details: [PackInstrumentInfo] = [], installBytes: Int64 = 0
        for id in instrumentIDs {
            let (table, audio) = content(of: id)
            let wav = WAVPackDecoder.encode(audio, rate: table.rate, channels: table.channels)
            let zones = try encoder.encode(table)
            members += [(id + ".wav", wav), (id + ".json", zones)]
            files += [PackFileEntry(path: id + ".wav", bytes: Int64(wav.count), sha256: PackSHA256.hex(wav)),
                      PackFileEntry(path: id + ".json", bytes: Int64(zones.count), sha256: PackSHA256.hex(zones))]
            let bytes = table.pcmBytes + 4_096 * Int64(table.zones.count + 1)
            installBytes += bytes
            instruments.append(PackInstrumentEntry(id: id, file: id + ".wav", zonesFile: id + ".json", rate: table.rate, channels: table.channels,
                                                   layers: 1, roundRobin: 1, zones: table.zones.count, releaseZones: 0, installBytes: bytes,
                                                   downloadBytes: Int64(wav.count), pcmSha256: pcmSha256(of: id)))
            details.append(PackInstrumentInfo(id: id, layers: 1, roundRobin: 1, zones: table.zones.count, releaseZones: 0, channels: table.channels,
                                              rate: table.rate, installBytes: bytes))
        }
        let licenceText = Data("La Grilla test tones. CC0 1.0 Universal: no rights reserved.\n".utf8)
        let licence = PackLicence(collection: "fixture", licence: "CC0-1.0", file: "LICENSES/fixture.txt", sha256: PackSHA256.hex(licenceText))
        let titles = ["en": "Fixture", "ru": "Тестовый пак"]
        let manifest = PackManifest(id: packID, code: "P00", version: options.version, titles: titles, instruments: instruments, files: files,
                                    licences: [licence], credits: ["La Grilla test tones, CC0 1.0"], downloadBytes: files.reduce(0) { $0 + $1.bytes },
                                    installBytes: installBytes)
        let manifestData = try encoder.encode(manifest)
        let archiveURL = root.appendingPathComponent(archiveName(version: options.version))
        try PackArchive.write([(PackManifest.fileName, manifestData)] + members + [(licence.file, licenceText)], to: archiveURL)
        let archive = try Data(contentsOf: archiveURL)
        var packs = [SoundPack(id: packID, version: options.version, instruments: instrumentIDs, downloadBytes: options.declaredDownloadBytes ?? Int64(archive.count),
                               installBytes: installBytes, manifestSha256: PackSHA256.hex(manifestData), minAppBuild: 59, family: InstrumentFamily.keys.rawValue,
                               code: "P00", file: archiveURL.lastPathComponent, archiveSha256: PackSHA256.hex(archive), titles: titles,
                               credits: manifest.credits, licences: ["CC0-1.0"], instrumentDetails: details)]
        let families = InstrumentFamily.allCases
        for index in 0..<options.extraPacks {
            packs.append(SoundPack(id: "\(packID)-\(index + 1)", version: 1, instruments: [], downloadBytes: Int64(index + 1) * 12_000_000,
                                   installBytes: Int64(index + 1) * 70_000_000, manifestSha256: "", minAppBuild: 59,
                                   family: families[index % families.count].rawValue, file: "\(packID)-\(index + 1)-v1.tar",
                                   titles: ["en": "Fixture \(index + 1)", "ru": "Тестовый пак \(index + 1)"], credits: ["La Grilla test tones, CC0 1.0"],
                                   licences: ["CC0-1.0"]))
        }
        let catalog = PackCatalog(packs: packs)
        try catalog.data().write(to: root.appendingPathComponent(PackSourceChoice.catalogFile))
        return catalog
    }

    /// The zone table and the decoded audio of a fixture instrument: zones back to back with
    /// 2,048 frames of silence between them, as group B lays them out.
    public static func content(of instrument: String) -> (table: PackZoneTable, audio: [Int16]) {
        let stereo = instrument == "fixture-pad"
        let channels = stereo ? 2 : 1, gap = 2_048
        let pitches: [Int32] = stereo ? [0, 1] : [48, 60, 72]
        // The first keys zone is 1.2 s and not looped, so the kernel streams it past its head
        // (zones up to 1 s, and looped ones, stay resident).
        let lengths: [Int] = stereo ? [rate / 8, rate / 10] : [rate * 6 / 5, rate / 5, rate / 6]
        var zones: [PackZone] = [], audio: [Int16] = [], cursor: Int64 = Int64(gap)
        audio += [Int16](repeating: 0, count: gap * channels)
        for (index, (pitch, frames)) in zip(pitches, lengths).enumerated() {
            if index > 0 { audio += [Int16](repeating: 0, count: gap * channels); cursor += Int64(gap) }
            let looped = !stereo && index > 0
            zones.append(PackZone(pitch: pitch, start: cursor, frames: Int32(frames), loopStart: looped ? Int32(frames / 2) : 0,
                                  loopEnd: looped ? Int32(frames) : 0))
            audio += tone(pitch: Int(pitch), frames: frames, channels: channels, seed: UInt32(index + 1))
            cursor += Int64(frames)
        }
        let flags = Int(LG_V3_HERMITE) | (stereo ? Int(LG_V3_KIT) | Int(LG_V3_RINGS_OUT) | Int(LG_V3_STEREO) : 0)
        return (PackZoneTable(rate: rate, channels: channels, flags: flags, zones: zones), audio)
    }

    /// The PCM hash a correct install of `instrument` produces (zones in table order, no gaps).
    public static func pcmSha256(of instrument: String) -> String {
        let (table, audio) = content(of: instrument)
        var hasher = PackSHA256()
        for zone in table.zones {
            let from = Int(zone.start) * table.channels, count = Int(zone.frames) * table.channels
            audio[from..<from + count].withUnsafeBytes { hasher.update($0) }
        }
        return hasher.finalize()
    }

    /// A decaying sine (keys) or a seeded noise burst (pads), deterministic everywhere.
    private static func tone(pitch: Int, frames: Int, channels: Int, seed: UInt32) -> [Int16] {
        var out = [Int16](), state = seed &* 2_654_435_761
        out.reserveCapacity(frames * channels)
        let hz = 440 * pow(2, Double(pitch - 69) / 12)
        for frame in 0..<frames {
            let decay = exp(-3 * Double(frame) / Double(frames))
            if channels == 1 {
                out.append(Int16(sin(2 * .pi * hz * Double(frame) / Double(rate)) * 12_000 * decay))
            } else {
                for _ in 0..<2 {
                    state = state &* 1_664_525 &+ 1_013_904_223
                    out.append(Int16(truncatingIfNeeded: Int32(Double(Int16(truncatingIfNeeded: state >> 16)) * 0.4 * decay)))
                }
            }
        }
        return out
    }
}
