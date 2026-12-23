import AVFoundation
import Foundation

// MARK: - 60 · Takes written straight to disk (architect A1.2, A1.7; group A)
//
// A build-60 take is CAF LPCM, Int24 packed little-endian, 1 or 2 channels interleaved, at 44.1 or
// 48 kHz, up to 600.25 s. It is written chunk by chunk on the microphone's drain worker (never the
// input callback) and never held in memory: ten minutes of stereo is about 173 MB on disk and a
// 64 KB buffer here. `VoicePCMSink` stays for voice → MIDI (mono Float32).
//
// While the take records, the data chunk's size reads −1 ("to the end of the file", valid CAF), so a
// take cut short by a crash still opens; `finish` writes the real size and renames the file into
// place. The SHA-256 is read back from disk afterwards (`TakeStore.sha256`), off the main actor.

enum TakeSinkError: Error, LocalizedError {
    case format, write, empty
    var errorDescription: String? {
        let key = switch self {
        case .format: "This microphone format is unavailable. Try another input."
        case .write: "Recording stopped because the input could not be saved fast enough. Your previous draft is preserved."
        case .empty: "The microphone returned invalid audio. Check the input and retry."
        }
        return NSLocalizedString(key, comment: "")
    }
}

/// What a finished take file holds (before its SHA-256 is read back).
struct TakeFileInfo: Equatable, Sendable {
    let url: URL
    let rate: Int
    let channels: Int
    let frames: Int64
    let byteCount: Int
    var duration: Double { Double(frames) / Double(max(1, rate)) }
}

/// CAF LPCM Int24 writer. Not thread-safe: one worker owns it.
final class CAFInt24Writer {
    /// "caff" header (8) + "desc" chunk (12 + 32) + "data" header (12) + edit count (4).
    static let headerBytes = 68
    static let bytesPerSample = 3
    let url: URL
    let partial: URL
    let rate: Int
    let channels: Int
    let maximumFrames: Int64
    private(set) var frames: Int64 = 0
    /// 84: the frames that have reached the file; the last ones wait in `buffer`.
    private var stored: Int64 = 0
    private var handle: FileHandle?
    private var buffer: [UInt8]
    private var used = 0

    init(url: URL, rate: Int, channels: Int, maximumFrames: Int64) throws {
        guard (1...2).contains(channels), (8_000...192_000).contains(rate), maximumFrames > 0 else { throw TakeSinkError.format }
        self.url = url; self.rate = rate; self.channels = channels; self.maximumFrames = maximumFrames
        partial = url.appendingPathExtension("partial")
        buffer = [UInt8](repeating: 0, count: 1 << 16)
        try? FileManager.default.removeItem(at: partial)
        guard FileManager.default.createFile(atPath: partial.path, contents: Self.header(rate: rate, channels: channels, frames: nil)) else { throw TakeSinkError.write }
        let file = try FileHandle(forWritingTo: partial)
        _ = try file.seekToEnd()
        handle = file
    }

    /// The 68-byte header: `frames` nil writes the "until the end of the file" size (−1).
    static func header(rate: Int, channels: Int, frames: Int64?) -> Data {
        var bytes = [UInt8]()
        bytes.reserveCapacity(headerBytes)
        func put(_ value: UInt64, _ count: Int) { for index in (0..<count).reversed() { bytes.append(UInt8((value >> (8 * UInt64(index))) & 0xFF)) } }
        bytes += Array("caff".utf8); put(1, 2); put(0, 2)
        bytes += Array("desc".utf8); put(32, 8)
        put(Double(rate).bitPattern, 8)
        bytes += Array("lpcm".utf8)
        put(2, 4)                                              // flags: little-endian integer
        put(UInt64(bytesPerSample * channels), 4)              // bytes per packet
        put(1, 4)                                              // frames per packet
        put(UInt64(channels), 4)
        put(24, 4)                                             // bits per channel
        bytes += Array("data".utf8)
        put(frames.map { UInt64(4 + $0 * Int64(channels * bytesPerSample)) } ?? UInt64.max, 8)
        put(0, 4)                                              // edit count
        return Data(bytes)
    }

    /// One sample as packed Int24, clamped and rounded.
    @inline(__always) static func int24(_ sample: Float) -> Int32 {
        guard sample.isFinite else { return 0 }
        let scaled = (Double(max(-1, min(1, sample))) * 8_388_607).rounded()
        return Int32(max(-8_388_608, min(8_388_607, scaled)))
    }

    /// Appends `count` frames from one pointer per channel (planar). Frames past the limit are
    /// dropped (the caller stops at the limit anyway).
    func append(planar: [UnsafePointer<Float>], count: Int) throws {
        guard handle != nil, planar.count >= channels, count >= 0 else { throw TakeSinkError.write }
        let allowed = Int(min(Int64(count), maximumFrames - frames))
        guard allowed > 0 else { return }
        let frameBytes = channels * Self.bytesPerSample
        for frame in 0..<allowed {
            if used + frameBytes > buffer.count { try flush() }
            for channel in 0..<channels {
                let value = UInt32(bitPattern: Self.int24(planar[channel][frame]))
                buffer[used] = UInt8(value & 0xFF); buffer[used + 1] = UInt8((value >> 8) & 0xFF); buffer[used + 2] = UInt8((value >> 16) & 0xFF)
                used += 3
            }
        }
        frames += Int64(allowed)
    }

    /// Appends `count` frames of silence by extending the file (zeros), without writing them one by one.
    func appendSilence(frames count: Int64) throws {
        let allowed = min(count, maximumFrames - frames)
        guard allowed > 0 else { return }
        guard let handle else { throw TakeSinkError.write }
        try flush()
        do {
            let end = try handle.seekToEnd()
            try handle.truncate(atOffset: end + UInt64(allowed) * UInt64(channels * Self.bytesPerSample))
            _ = try handle.seekToEnd()
        } catch { throw TakeSinkError.write }
        frames += allowed; stored += allowed
    }

    private func flush() throws {
        guard used > 0 else { return }
        guard let handle else { throw TakeSinkError.write }
        do { try handle.write(contentsOf: buffer[0..<used]) } catch { throw TakeSinkError.write }
        stored += Int64(used / (channels * Self.bytesPerSample)); used = 0
    }

    /// Writes the real data size, closes the file and renames it into place.
    func finish() throws -> TakeFileInfo {
        guard let handle else { throw TakeSinkError.write }
        defer { self.handle = nil }
        do {
            do { try flush() } catch {
                // 84: the disk is full. The take ends with what has reached it.
                guard stored > 0 else { throw error }
                try handle.truncate(atOffset: UInt64(Self.headerBytes) + UInt64(stored) * UInt64(channels * Self.bytesPerSample))
                frames = stored; used = 0
            }
            guard frames > 0 else { throw TakeSinkError.empty }
            try handle.seek(toOffset: 56)
            var size = [UInt8](repeating: 0, count: 8)
            let value = UInt64(4 + frames * Int64(channels * Self.bytesPerSample))
            for index in 0..<8 { size[index] = UInt8((value >> (8 * UInt64(7 - index))) & 0xFF) }
            try handle.write(contentsOf: size)
            try handle.synchronize()
            try handle.close()
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: partial, to: url)
        } catch {
            try? handle.close(); try? FileManager.default.removeItem(at: partial)
            throw error is TakeSinkError ? error : TakeSinkError.write
        }
        let bytes = Self.headerBytes + Int(frames) * channels * Self.bytesPerSample
        return TakeFileInfo(url: url, rate: rate, channels: channels, frames: frames, byteCount: bytes)
    }

    func cancel() {
        try? handle?.close(); handle = nil
        try? FileManager.default.removeItem(at: partial)
    }
}

/// The microphone's drain worker hands each buffer here (`LiveInputReceiver`): mono or stereo
/// Float32, at the route's rate. 44.1 and 48 kHz are written as they are; other rates (a Bluetooth
/// headset) are converted to 48 kHz first, as `VoicePCMSink` does.
final class TakeSink: @unchecked Sendable {
    private let writer: CAFInt24Writer
    private let converter: AVAudioConverter?
    private let output: AVAudioFormat
    private let lock = NSLock()
    private var finished: TakeFileInfo?
    private var failed = false

    init(url: URL, input: AVAudioFormat, maximumSeconds: Double) throws {
        let channels = Int(input.channelCount)
        guard (1...2).contains(channels), input.commonFormat == .pcmFormatFloat32 else { throw TakeSinkError.format }
        let rate: Double = [44_100, 48_000].contains(input.sampleRate) ? input.sampleRate : 48_000
        guard let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: AVAudioChannelCount(channels), interleaved: false) else { throw TakeSinkError.format }
        self.output = output
        if rate == input.sampleRate { converter = nil }
        else {
            guard let value = AVAudioConverter(from: input, to: output) else { throw TakeSinkError.format }
            value.primeMethod = .none; converter = value
        }
        writer = try CAFInt24Writer(url: url, rate: Int(rate), channels: channels, maximumFrames: Int64((maximumSeconds * rate).rounded(.up)))
    }

    /// The receiver for `LiveMicrophone` (or the fixture microphone) and the sink that knows the file.
    nonisolated static func receiver(url: URL, input: AVAudioFormat, maximumSeconds: Double) throws -> (LiveInputReceiver, TakeSink) {
        let sink = try TakeSink(url: url, input: input, maximumSeconds: maximumSeconds)
        return (LiveInputReceiver(receive: { @Sendable [sink] buffer in try sink.append(buffer) }, finish: { @Sendable [sink] in try sink.finish() }, keepsCut: true), sink)
    }

    /// The finished file, once the microphone has stopped (nil before or after a failure).
    var file: TakeFileInfo? { lock.lock(); defer { lock.unlock() }; return finished }

    private func append(_ buffer: AVAudioPCMBuffer) throws {
        guard let converter else { try write(buffer); return }
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate) + 64)
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { throw TakeSinkError.format }
        let input = TakeConversionInput(buffer)
        var failure: NSError?
        let status = converter.convert(to: converted, error: &failure) { @Sendable [input] _, state in input.next(state) }
        if status == .error { throw failure ?? TakeSinkError.format as NSError }
        if converted.frameLength > 0 { try write(converted) }
    }

    private func write(_ buffer: AVAudioPCMBuffer) throws {
        guard let data = buffer.floatChannelData, Int(buffer.format.channelCount) == writer.channels else { throw TakeSinkError.format }
        let planar = (0..<writer.channels).map { UnsafePointer(data[$0]) }
        do { try writer.append(planar: planar, count: Int(buffer.frameLength)) }
        catch { lock.lock(); failed = true; lock.unlock(); throw error }
    }

    private func finish() throws {
        if let converter {
            for _ in 0..<8 {
                guard let tail = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 4_096) else { break }
                var failure: NSError?
                let status = converter.convert(to: tail, error: &failure) { _, state in state.pointee = .endOfStream; return nil }
                if status == .error { break }
                if tail.frameLength > 0 { do { try write(tail) } catch { break } } // 84: a full disk; the writer closes the file over what it has
                if status == .endOfStream || tail.frameLength == 0 { break }
            }
        }
        let info = try writer.finish()
        lock.lock(); finished = info; lock.unlock()
    }

    /// Removes the partial file when a take is cancelled before it finished.
    func cancel() { writer.cancel() }
}

/// Hands one buffer to the converter's input block (the pattern of `VoicePCMSink`).
private final class TakeConversionInput: @unchecked Sendable {
    private let buffer: AVAudioPCMBuffer
    private var supplied = false
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func next(_ state: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        if supplied { state.pointee = .noDataNow; return nil }
        supplied = true; state.pointee = .haveData; return buffer
    }
}
