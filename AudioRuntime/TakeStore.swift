import AudioDSP
import Foundation
import MusicDomain

// MARK: - 60 · Build-60 takes on disk (architect A1.2, A1.7; group A)
//
// Build-60 takes live in the project package's `Assets/` folder by id, as the 54 takes do, but they
// are never read whole: a header check (`lg_take_check`) and the file size stand in for the 54 full
// read and SHA check, the SHA-256 streams in 1 MB chunks, and the kernel plays them from disk through
// `LGTakeFile` handles (group K's take stream slots). Build 54/59 takes keep their in-memory path.

enum TakeStore {
    /// Kept free beside a recording (architect A1.2: planned bytes + 500 MB).
    static let reserveBytes: Int64 = 500_000_000

    /// The project package (the layout of `ProjectStore.package`).
    static func package(root: URL, projectID: UUID) -> URL {
        root.appendingPathComponent(projectID.uuidString).appendingPathExtension("grilla")
    }

    static func assetURL(_ record: AudioAssetRecord, root: URL, projectID: UUID) -> URL {
        // 61 · T: a stem plays from the stem library (or the package, when a portable copy brought it in).
        StemLibrary.resolve(record, packaged: package(root: root, projectID: projectID).appendingPathComponent(record.relativePath))
    }

    /// Moves a finished take from its staging folder into the package (a rename on the same
    /// volume, never a copy into memory). A cancelled edit removes it with `removeStaged`.
    static func stage(_ file: TakeFileInfo, as record: AudioAssetRecord, root: URL, projectID: UUID) throws -> URL {
        let target = assetURL(record, root: root, projectID: projectID)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !FileManager.default.fileExists(atPath: target.path) else { throw ExportError.invalidArchive }
        try FileManager.default.moveItem(at: file.url, to: target)
        guard check(target, record: record) else { try? FileManager.default.removeItem(at: target); throw ExportError.invalidArchive }
        return target
    }

    static func removeStaged(_ record: AudioAssetRecord, root: URL, projectID: UUID) {
        guard record.origin != .stem else { return }   // 61: never a stem's library file
        try? FileManager.default.removeItem(at: assetURL(record, root: root, projectID: projectID))
    }

    /// Header-only: the size the record names, a playable CAF of its rate, channels and length.
    static func check(_ url: URL, record: AudioAssetRecord) -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), size.isRegularFile == true,
              size.fileSize == record.byteCount, let info = info(url) else { return false }
        return abs(Double(info.rate) - record.sampleRate) < 0.5 && Int(info.channels) == (record.channels ?? 1)
            && abs(Double(info.frames) / Double(info.rate) - record.duration) < 0.1
    }

    static func info(_ url: URL) -> LGTakeInfo? {
        var info = LGTakeInfo()
        let ok = url.withUnsafeFileSystemRepresentation { path in path.map { pointer in lg_take_check(pointer, &info) } ?? 0 }
        return ok == 1 ? info : nil
    }

    /// The file's SHA-256, read in 1 MB chunks (worker threads only).
    nonisolated static func sha256(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let state = lg_sha256_begin() else { throw ExportError.invalidArchive }
        var ok = true
        while ok, let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
            ok = chunk.withUnsafeBytes { bytes in lg_sha256_update(state, bytes.bindMemory(to: UInt8.self).baseAddress, Int32(bytes.count)) == 1 }
        }
        var hex = [CChar](repeating: 0, count: 65)
        guard lg_sha256_end(state, &hex) == 1, ok else { throw ExportError.invalidArchive }
        return String(decoding: hex.prefix(64).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// The record of a finished take: Int24, its channels, a microphone origin.
    nonisolated static func record(_ file: TakeFileInfo, id: UUID = UUID(), origin: AudioAssetRecord.Origin, latency: Double, bpm: Double) throws -> AudioAssetRecord {
        var record = AudioAssetRecord(id: id, sha256: try sha256(file.url), byteCount: file.byteCount, sampleRate: Double(file.rate), duration: file.duration,
                                      origin: origin, recordedAt: Date(), inputLatencySeconds: min(2, max(0, latency)), tempoBPM: (40...240).contains(bpm) ? bpm : nil)
        record.channels = file.channels
        record.encoding = .pcm24
        try record.validate()
        return record
    }

    // MARK: Free space

    /// Bytes free for important use where takes are written (`--audio-fixture=low-storage`: 560 MB).
    static func freeBytes() -> Int64? {
        if Build60Launch.current.uiTesting, Build60Launch.current.audioFixture == "low-storage" { return 560_000_000 }
        let values = try? URL(fileURLWithPath: NSTemporaryDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    static func bytesPerSecond(rate: Double = 48_000, channels: Int) -> Double { rate * Double(max(1, channels) * CAFInt24Writer.bytesPerSample) }

    /// Seconds of recording the free space allows after the reserve (nil when unknown).
    static func roomSeconds(channels: Int, rate: Double = 48_000) -> Double? {
        guard let free = freeBytes() else { return nil }
        return max(0, Double(free - reserveBytes)) / bytesPerSecond(rate: rate, channels: channels)
    }
    /// 84: what to free so that a minute can be recorded (0 when it can, or when the free space is unknown).
    static func missingBytes(channels: Int) -> Int64 {
        guard let free = freeBytes() else { return 0 }
        return max(0, Int64(reserveBytes) + Int64(60 * bytesPerSecond(channels: channels)) - Int64(free))
    }

    // MARK: Levels for "Suggest the steadiest phrases"

    /// RMS of each 50 ms block of `seconds` in a take file (mixed to mono), for the steadiness rule.
    nonisolated static func levels(_ url: URL, seconds: Range<Double>, hop: Double = 0.05) -> [Float] {
        guard let info = info(url), info.rate > 0, let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        let rate = Double(info.rate), bytes = Int(info.bits / 8), channels = Int(info.channels)
        let first = max(0, Int64((seconds.lowerBound * rate).rounded())), last = min(info.frames, Int64((seconds.upperBound * rate).rounded()))
        guard last > first, bytes > 0 else { return [] }
        let block = max(1, Int(hop * rate)), frameBytes = bytes * channels
        var result: [Float] = []
        var position = first
        while position < last {
            let count = Int(min(Int64(block), last - position))
            guard (try? file.seek(toOffset: UInt64(info.dataOffset + position * Int64(frameBytes)))) != nil,
                  let data = try? file.read(upToCount: count * frameBytes), data.count == count * frameBytes else { break }
            var sum = 0.0
            data.withUnsafeBytes { raw in
                for index in 0..<count * channels { let value = sample(raw, index, bits: Int(info.bits), float: info.isFloat != 0, big: info.bigEndian != 0); sum += value * value }
            }
            result.append(Float((sum / Double(count * channels)).squareRoot()))
            position += Int64(count)
        }
        return result
    }

    @inline(__always) private static func sample(_ raw: UnsafeRawBufferPointer, _ index: Int, bits: Int, float: Bool, big: Bool) -> Double {
        let width = bits / 8, base = index * width
        var word: UInt32 = 0
        for byte in 0..<width { word |= UInt32(raw[base + (big ? width - 1 - byte : byte)]) << (8 * UInt32(byte)) }
        if float { return Double(Float(bitPattern: word)) }
        let shift = UInt32(32 - bits)
        return Double(Int32(bitPattern: word << shift) >> Int32(shift)) / Double(1 << (bits - 1))
    }
}

/// 60 · The takes an export plays: build 54/59 takes decoded in memory, build-60 takes from their files
/// (a handle opened for the call; the kernel keeps its own reference to what it streams).
struct ProjectTakes: AudioTakeSource {
    var memory: AudioTakeLibrary
    var files: [UUID: URL]

    func withKernelTakes<T>(_ ids: Set<UUID>, _ body: ([UUID: AudioKernelTake]) throws -> T) rethrows -> T {
        var handles: [UUID: OpaquePointer] = [:]
        defer { for handle in handles.values { lg_take_close(handle) } }
        for id in ids where !memory.contains(id) {
            guard let url = files[id], let handle = TakeFileHandles.open(url) else { continue }
            handles[id] = handle
        }
        return try memory.withKernelTakes(ids.subtracting(handles.keys)) { buffers in
            var all = buffers
            for (id, handle) in handles { all[id] = .file(handle) }
            return try body(all)
        }
    }
}

/// 60 · Open `LGTakeFile` handles of the live engine, one per build-60 take the song uses.
@MainActor final class TakeFileHandles {
    private(set) var handles: [UUID: OpaquePointer] = [:]
    private(set) var urls: [UUID: URL] = [:]

    nonisolated static func open(_ url: URL) -> OpaquePointer? {
        url.withUnsafeFileSystemRepresentation { path in path.flatMap { pointer in lg_take_open(pointer, nil) } }
    }

    func contains(_ id: UUID) -> Bool { handles[id] != nil }

    /// Opens `url` for `id` (a header check; nothing is read into memory). False when it is not a take.
    @discardableResult func insert(_ id: UUID, url: URL) -> Bool {
        if handles[id] != nil { return true }
        guard let handle = Self.open(url) else { return false }
        handles[id] = handle; urls[id] = url
        return true
    }

    func retainOnly(_ ids: Set<UUID>) {
        for (id, handle) in handles where !ids.contains(id) { lg_take_close(handle); handles[id] = nil; urls[id] = nil }
    }
    // No deinit: the one instance lives as long as `AudioController` (the app).
}
