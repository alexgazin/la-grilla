import AVFoundation
import Foundation
import MusicDomain
import UniformTypeIdentifiers

/// 61 · What "Any song" can open (BUILD61_ARCHITECT §A1.1; group T owns this file): the file types, a probe for the
/// check page (title, length, format, protection) and the source the separation reads: AVFoundation decodes any
/// segment of the song to 44.1 kHz stereo float on demand, so the song is never held whole and a resumed job reads
/// exactly the frames it needs.
enum SongImport {
    /// An audio or video file (Info.plist declares `public.audio` and `public.movie` as Alternate, so La Grilla appears
    /// in Share and "Open in…"). A La Grilla project (`.grillapack`) is not a song file, and a Standard MIDI File stays
    /// the 54 import (it conforms to `public.audio` but holds notes, not sound).
    static func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, !url.pathExtension.isEmpty, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        if type.conforms(to: .midi) || ["mid", "midi", "smf"].contains(url.pathExtension.lowercased()) { return false }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
    }

    /// The file importer's types (design §1.2): MP3, M4A, WAV, AIFF, FLAC and videos.
    static var contentTypes: [UTType] {
        [.audio, .mp3, .wav, .aiff, .mpeg4Audio, .movie] + [UTType("org.xiph.flac")].compactMap { $0 }
    }
}

/// What the check page shows about a song (design §1.3 header: "3:42 · MP3 · 44.1 kHz · 7.8 MB").
struct SongInfo: Equatable, Sendable {
    var title: String
    var duration: Double
    var format: String
    var sampleRate: Double
    var bytes: Int64
}

enum SongProbe {
    /// Reads the song's length, format and title; throws `StemSeparationFailure` (protected, no audio, unreadable).
    static func probe(_ url: URL) async throws -> SongInfo {
        let asset = AVURLAsset(url: url)
        let loaded: (CMTime, Bool)
        do { loaded = try await asset.load(.duration, .hasProtectedContent) } catch { throw StemSeparationFailure.unreadable }
        let duration = loaded.0
        if loaded.1 { throw StemSeparationFailure.protected }
        let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        guard let track = tracks.first else {
            let video = (try? await asset.loadTracks(withMediaType: .video)) ?? []
            throw video.isEmpty ? StemSeparationFailure.unreadable : StemSeparationFailure.noAudio
        }
        let formats = (try? await track.load(.formatDescriptions)) ?? []
        let rate = formats.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate } ?? 44_100
        var title = url.deletingPathExtension().lastPathComponent
        if let metadata = try? await asset.load(.commonMetadata),
           let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierTitle).first,
           let value = try? await item.load(.stringValue), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            title = value
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0 else { throw StemSeparationFailure.unreadable }
        return SongInfo(title: String(title.prefix(120)), duration: seconds, format: url.pathExtension.uppercased(), sampleRate: rate, bytes: bytes)
    }
}

/// The song as the engine reads it: `range` of the file, decoded by AVFoundation to 44.1 kHz stereo float, one
/// segment at a time (worker thread). Positions come from the decoded buffers' timestamps, so a short pre-roll before
/// each segment absorbs the decoder's priming.
final class AVStemSource: StemSourceReading, @unchecked Sendable {
    let url: URL
    let range: StemRange
    let frames: Int64
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private static let rate = Double(StemSeparation.modelRate)

    private init(url: URL, asset: AVURLAsset, track: AVAssetTrack, range: StemRange) {
        self.url = url; self.asset = asset; self.track = track; self.range = range
        frames = StemSeparation.frames44k(seconds: range.duration)
    }

    static func open(_ url: URL, range: StemRange) async throws -> AVStemSource {
        let asset = AVURLAsset(url: url)
        guard let track = (try? await asset.loadTracks(withMediaType: .audio))?.first else { throw StemSeparationFailure.noAudio }
        return AVStemSource(url: url, asset: asset, track: track, range: range)
    }

    func read(from start: Int64, count: Int, into buffer: UnsafeMutablePointer<Float>) throws -> Int {
        buffer.update(repeating: 0, count: count * 2)
        guard count > 0, start >= 0, start < frames else { return 0 }
        guard FileManager.default.fileExists(atPath: url.path) else { throw StemSeparationFailure.gone }
        let wanted = Int(min(Int64(count), frames - start))
        let begin = range.start + Double(start) / Self.rate
        let preroll = min(begin, 0.05)
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw StemSeparationFailure.unreadable }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: begin - preroll, preferredTimescale: 44_100),
                                       duration: CMTime(seconds: Double(wanted) / Self.rate + preroll + 0.05, preferredTimescale: 44_100))
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
                                       AVLinearPCMIsNonInterleaved: false]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw StemSeparationFailure.unreadable }
        defer { reader.cancelReading() }
        let first = Int64((begin * Self.rate).rounded())
        var chunk: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let at = Int64((CMSampleBufferGetPresentationTimeStamp(sample).seconds * Self.rate).rounded())
            let length = CMBlockBufferGetDataLength(block)
            let values = length / MemoryLayout<Float>.size
            if chunk.count < values { chunk = [Float](repeating: 0, count: values) }
            let copied = chunk.withUnsafeMutableBytes { raw in CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!) }
            guard copied == kCMBlockBufferNoErr else { continue }
            let sampleFrames = values / 2
            for index in 0..<sampleFrames {
                let target = Int(at - first) + index
                guard target >= 0 else { continue }
                guard target < wanted else { break }
                buffer[target * 2] = chunk[index * 2]
                buffer[target * 2 + 1] = chunk[index * 2 + 1]
            }
            if Int(at - first) + sampleFrames >= wanted { break }
        }
        if reader.status == .failed { throw StemSeparationFailure.unreadable }
        return wanted
    }
}
