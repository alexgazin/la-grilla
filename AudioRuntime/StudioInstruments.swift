import AVFoundation
import Foundation
import MusicDomain
import UIKit

/// 58 · Р8: the recorded studio instruments bundled in the app (LGS2: the studio piano and the
/// steel-string acoustic guitar). Each is one AAC stream plus its zone table in
/// `FactoryInstruments/manifest.json` ("v2"). Opening one checks the file's sha256, decodes it with
/// AVFoundation on the calling (control) thread, drops the encoder priming the manifest records,
/// checks the frame count and builds the bank in the kernel. A song only stores the id; the bank is
/// built once per process and shared (`StudioSoundCache`).
enum StudioInstruments {
    enum Failure: LocalizedError {
        case unavailable, damaged
        var errorDescription: String? {
            NSLocalizedString("The recording didn't open. The previous sound plays.", comment: "Studio sound")
        }
    }

    static var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("FactoryInstruments", isDirectory: true) }

    /// The bundled manifests by id, read once (empty when the app has none).
    static let catalog: [String: StudioSoundManifest] = {
        guard let url = folder?.appendingPathComponent("manifest.json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? StudioSoundManifest.catalog(from: data)) ?? [:]
    }()

    static func manifest(_ sound: StudioSound) -> StudioSoundManifest? { catalog[sound.rawValue] }

    /// The recording is in the app and this build's kernel plays LGS2 banks. Until both hold the
    /// studio rows stay hidden and tracks play their v1 recordings.
    static func isAvailable(_ sound: StudioSound) -> Bool {
        StudioSoundPCM.kernelSupportsLGS2 && manifest(sound) != nil
    }

    /// Lets `ProjectStore.loadSamples` open the studio sounds a song names, and empties the shared
    /// banks under memory pressure (an open song's library keeps its own). Call once at launch.
    @MainActor static func register() {
        StudioSoundCache.shared.register { id in try load(id) }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            StudioSoundCache.shared.purge()
        }
    }

    /// The bank for `id`, or nil when this build does not know the id or cannot build LGS2 banks.
    /// Throws when the recording is missing or damaged.
    static func load(_ id: String) throws -> PreparedStudioBank? {
        guard let sound = StudioSound(rawValue: id), StudioSoundPCM.kernelSupportsLGS2 else { return nil }
        guard let manifest = manifest(sound), let folder else { throw Failure.unavailable }
        let pcm = try decode(manifest, folder: folder)
        return try PreparedStudioBank.make(id: id, pcm: pcm)
    }

    /// Checks and decodes the bundled stream into the bank's zones.
    static func decode(_ manifest: StudioSoundManifest, folder: URL) throws -> StudioSoundPCM {
        try manifest.validate()
        let url = folder.appendingPathComponent(manifest.file)
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard bytes.count == manifest.bytes, try AssetIntegrity.sha256(bytes) == manifest.sha256 else { throw Failure.damaged }
        let stream = try samples(of: url, manifest: manifest).stream
        return try StudioSoundPCM(manifest: manifest, stream: stream)
    }

    /// AudioRuntimeQA (`--audio-runtime-studio-sounds`): every bundled studio sound decodes on this
    /// device to the frame count its manifest records and cuts into its zones; once the kernel plays
    /// LGS2, its bank builds too.
    static func qaReport() throws -> String {
        guard let folder else { throw Failure.unavailable }
        var sounds: [String: Any] = [:]
        for sound in StudioSound.allCases {
            guard let manifest = manifest(sound) else { throw Failure.unavailable }
            let url = folder.appendingPathComponent(manifest.file)
            let decoded = try samples(of: url, manifest: manifest)
            let pcm = try decode(manifest, folder: folder)
            let bank = StudioSoundPCM.kernelSupportsLGS2 ? try PreparedStudioBank.make(id: sound.rawValue, pcm: pcm) : nil
            sounds[sound.rawValue] = ["manifestFrames": manifest.frames, "fileLength": decoded.length, "primingSkipped": decoded.skipped,
                                      "framesMatch": decoded.stream.count == manifest.frames, "zones": pcm.zones.count,
                                      "layers": pcm.layers.count, "bankBuilt": bank != nil]
        }
        let report: [String: Any] = ["scenario": "studio-sounds", "kernelSupportsLGS2": StudioSoundPCM.kernelSupportsLGS2, "sounds": sounds]
        return String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]), as: UTF8.self)
    }

    /// The stream's frames after the encoder priming, exactly `manifest.frames` long. A decoder
    /// that honours the file's edit list has already dropped the priming (it then reports at most
    /// one codec frame of padding beyond `frames`); otherwise the first `priming` frames go.
    private static func samples(of url: URL, manifest: StudioSoundManifest) throws -> (stream: [Int16], length: Int, skipped: Int) {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: false)
        guard file.fileFormat.channelCount == 1, Int(file.fileFormat.sampleRate.rounded()) == manifest.rate else { throw Failure.damaged }
        let length = Int(file.length)
        let skip = length - manifest.frames >= manifest.priming && manifest.priming > 0 ? manifest.priming : 0
        guard length >= manifest.frames + skip else { throw Failure.damaged }
        file.framePosition = AVAudioFramePosition(skip)
        let chunk: AVAudioFrameCount = 65_536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { throw Failure.damaged }
        var result = [Int16]()
        result.reserveCapacity(manifest.frames)
        while result.count < manifest.frames {
            try Task.checkCancellation()
            let wanted = AVAudioFrameCount(min(Int(chunk), manifest.frames - result.count))
            try file.read(into: buffer, frameCount: wanted)
            guard buffer.frameLength > 0, let channel = buffer.int16ChannelData?[0] else { throw Failure.damaged }
            result.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        guard result.count == manifest.frames else { throw Failure.damaged }
        return (result, length, skip)
    }

    /// "2.6" (or "2,6"): the bundled size of a recording in megabytes, for the badges.
    static func megabytes(_ bytes: Int) -> String {
        (Double(bytes) / 1_000_000).formatted(.number.precision(.fractionLength(1)))
    }
}

extension SoundBankLibrary {
    /// The studio bank for `id`, built once and shared. Throws when it cannot be opened: the track
    /// keeps its v1 recording.
    func prepareStudioSound(_ id: String) throws -> PreparedStudioBank {
        if let bank = StudioSoundCache.shared.cached(id) { return bank }
        guard let bank = try StudioInstruments.load(id) else { throw StudioInstruments.Failure.unavailable }
        StudioSoundCache.shared.insert(bank)
        return bank
    }

    /// A short example of a studio sound: its v1 recording first when `compare` is set (A), then the
    /// studio recording (B). Each is a separate file, played in turn.
    func auditionStudioSound(_ sound: StudioSound, compare: Bool) async throws -> [URL] {
        var files: [URL] = []
        do {
            if compare, let fallback = FactoryInstrument(rawValue: sound.fallbackInstrument) {
                files.append(try await auditionFactoryInstrument(fallback))
            }
            guard let studio = FactoryInstrument(studio: sound) else { throw StudioInstruments.Failure.unavailable }
            files.append(try await auditionFactoryInstrument(studio))
            return files
        } catch {
            for file in files { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }
}
