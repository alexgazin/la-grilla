import AudioDSP
import AVFoundation
import Foundation
import MusicDomain
import UIKit

/// 58 · Р8: the recorded studio instruments bundled in the app (LGS2: the studio piano and the
/// steel-string acoustic guitar). Each is one AAC stream plus its zone table in
/// `FactoryInstruments/manifest.json` ("v2"). Opening one checks the file's sha256, decodes it with
/// AVFoundation on the calling (control) thread, drops the encoder priming the manifest records,
/// checks the frame count and builds the bank in the kernel. A song only stores the id.
///
/// 59 · Every catalog instrument (`InstrumentCatalog`) opens here, at the tier the resolver picks:
/// - **full**: an installed pack's Int16 cache, opened and streamed by the kernel (`PackCache.load`
///   on the cache the pack manager locates);
/// - **core** LGS3 (`Resources/Instruments/core/<id>.m4a` + `<id>.json`, read by `CoreBankTable`): the AAC
///   is decoded straight into kernel memory (`PreparedStudioBank.makeInPlace` on group A's
///   `InstrumentBankBuilder`, one copy at peak);
/// - **core** LGS2 (the 58 ids): exactly as in 58, so those songs sound bit-identical.
/// Banks live in `InstrumentBankCache` (budget, LRU, lite variants under memory pressure).
enum StudioInstruments {
    enum Failure: LocalizedError {
        case unavailable, damaged, memory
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

    /// 59 · A catalog instrument can play on this iPhone: its light bank is in the app (or its pack is
    /// installed) and the kernel builds banks. The browser lists the others too, honestly badged.
    static func isPlayable(_ entry: InstrumentEntry) -> Bool {
        StudioSoundPCM.kernelSupportsLGS2 && bundled.contains(entry.id)
    }

    /// The catalog ids whose light bank is in this app, looked up once (the bundle never changes).
    private static let bundled: Set<String> = Set(InstrumentCatalog.all.filter { entry in
        guard let core = entry.core else { return false }
        if core.format == "LGS2", let sound = StudioSound(rawValue: entry.id) { return manifest(sound) != nil }
        return resource(core) != nil
    }.map(\.id))

    /// Lets `ProjectStore.loadSamples` open the studio sounds a song names (from the cache, or queued
    /// in the background while a song opens), and empties unused banks under memory pressure and in
    /// the background. Call once at launch.
    @MainActor static func register() {
        StudioSoundCache.shared.register { id in
            if let bank = InstrumentBankCache.shared.bank(id) { return bank }
            // A song opening: it plays its fallback now; `Session.prepareInstruments` decodes the bank.
            if InstrumentLoading.deferred { return nil }
            return try build(id, availability: InstrumentBankCache.shared.availability).bank
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            InstrumentBankCache.shared.purgeUnpinned()
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            InstrumentBankCache.shared.purgeUnpinned()
        }
    }

    /// The bank for `id`, or nil when this build does not know the id or cannot build LGS2 banks.
    /// Throws when the recording is missing or damaged.
    static func load(_ id: String) throws -> PreparedStudioBank? {
        guard InstrumentCatalog.entry(id) != nil, StudioSoundPCM.kernelSupportsLGS2 else { return nil }
        return try build(id, availability: InstrumentBankCache.shared.availability).bank
    }

    // MARK: 59 · Building a catalog instrument

    /// Builds (or takes from the cache) the bank of catalog instrument `id` at the best tier this
    /// iPhone can play, inside the memory budget, and caches it. Throws when nothing can be built:
    /// the track keeps its fallback (pack-only and not installed, damaged, or no memory).
    static func build(_ id: String, availability: InstrumentAvailability) throws -> LoadedInstrument {
        let cache = InstrumentBankCache.shared
        if let bank = cache.bank(id) { return LoadedInstrument(bank: bank, lite: false) }
        guard let entry = InstrumentCatalog.entry(id) else { throw Failure.unavailable }
        if let resolution = InstrumentResolver.resolve(id, availability: availability, memory: cache.memory),
           resolution.tier == .full, let bank = fullBank(entry) {
            cache.insert(bank)
            return LoadedInstrument(bank: bank, lite: false)
        }
        guard let core = entry.core, StudioSoundPCM.kernelSupportsLGS2 else { throw Failure.unavailable }
        guard let step = cache.liteStep(for: core.ramBytes) else { throw Failure.memory }
        let bank: PreparedStudioBank
        if core.format == "LGS2" {
            bank = try legacyBank(id, lite: step)
        } else {
            bank = try coreBank(entry, core: core, lite: step)
        }
        cache.insert(bank)
        return LoadedInstrument(bank: bank, lite: step > 0)
    }

    /// The 58 path, unchanged for a whole bank (flags 0): manifest "v2", AVFoundation, LGS2.
    private static func legacyBank(_ id: String, lite step: Int) throws -> PreparedStudioBank {
        guard let sound = StudioSound(rawValue: id), let manifest = manifest(sound), let folder else { throw Failure.unavailable }
        var pcm = try decode(manifest, folder: folder)
        if step > 0 {
            let kept = InstrumentEviction.liteZones(pcm.zones.map { ($0.pitch, $0.velocityTop, $0.variant) }, step: step)
            pcm = StudioSoundPCM(rate: pcm.rate, zones: kept.map { pcm.zones[$0] })
        }
        guard let bank = try PreparedStudioBank.make(id: id, pcm: pcm) else { throw Failure.unavailable }
        return bank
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

    // MARK: Core LGS3 (59 library)

    /// The bundled folder of a core asset ("Instruments" or "FactoryInstruments").
    static func resource(_ core: CoreAsset) -> URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(core.folder, isDirectory: true).appendingPathComponent(core.manifest),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    /// A bundled recording's table (`CoreBankTable`, read and tested in the domain) and its checked stream.
    private static func coreTable(_ core: CoreAsset) throws -> (table: CoreBankTable, stream: URL) {
        guard let manifestURL = resource(core) else { throw Failure.unavailable }
        let table = try CoreBankTable.read(Data(contentsOf: manifestURL), core: core)
        let url = manifestURL.deletingLastPathComponent().appendingPathComponent(table.file)
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard bytes.count == table.bytes, try AssetIntegrity.sha256(bytes) == table.sha256 else { throw Failure.damaged }
        return (table, url)
    }

    /// The bank of a bundled recording: the whole one, or for a lite step without round robin, then without the softest
    /// layer (`CoreBankTable.layout`). The stream is decoded straight into the kernel's memory.
    private static func coreBank(_ entry: InstrumentEntry, core: CoreAsset, lite step: Int) throws -> PreparedStudioBank {
        let (table, url) = try coreTable(core)
        let layout = table.layout(lite: step)
        // A kit routes only the pads its zones cover (group C's KitRouting).
        let pads = entry.isKit ? Set(layout.zones.map { zone in Int(zone.pitch) }.filter { pad in (0..<16).contains(pad) }) : nil
        guard let bank = try PreparedStudioBank.makeInPlace(id: entry.id, rate: table.rate, zones: layout.zones, residentFrames: layout.residentFrames,
                                                            flags: table.kernelFlags(isKit: entry.isKit), layerCount: core.layers, tier: .core,
                                                            kitPads: pads, fill: { pcm in
            try decodeAAC(url, rate: table.rate, channels: table.channels, priming: table.priming, frames: table.frames, into: pcm, ranges: layout.copies)
        }) else { throw Failure.damaged }
        return bank
    }

    /// Decodes an AAC stream with ExtAudioFile (Int16 client format) straight into `buffer`: the
    /// whole stream after priming, or only `ranges` (source frames → buffer frames) for a lite bank.
    /// A decoder that honours the file's edit list has already dropped the priming (as in 58).
    static func decodeAAC(_ url: URL, rate: Int, channels: Int, priming: Int, frames: Int,
                          into buffer: UnsafeMutableBufferPointer<Int16>, ranges: [(start: Int, frames: Int, offset: Int)]?) throws {
        var reference: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &reference) == noErr, let file = reference else { throw Failure.damaged }
        defer { ExtAudioFileDispose(file) }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &format) == noErr,
              Int(format.mSampleRate.rounded()) == rate, Int(format.mChannelsPerFrame) == channels else { throw Failure.damaged }
        let frameBytes = UInt32(2 * channels)
        var client = AudioStreamBasicDescription(mSampleRate: format.mSampleRate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: frameBytes, mFramesPerPacket: 1, mBytesPerFrame: frameBytes,
                                                 mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 16, mReserved: 0)
        guard ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, size, &client) == noErr else { throw Failure.damaged }
        var length: Int64 = 0
        size = UInt32(MemoryLayout<Int64>.size)
        guard ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &length) == noErr else { throw Failure.damaged }
        let skip = Int(length) - frames >= priming && priming > 0 ? priming : 0
        guard Int(length) >= frames + skip, let base = buffer.baseAddress else { throw Failure.damaged }
        for range in ranges ?? [(0, frames, 0)] {
            guard (range.offset + range.frames) * channels <= buffer.count else { throw Failure.damaged }
            guard ExtAudioFileSeek(file, Int64(skip + range.start)) == noErr else { throw Failure.damaged }
            var written = 0
            while written < range.frames {
                try Task.checkCancellation()
                let wanted = min(65_536, range.frames - written)
                let target = UnsafeMutableRawPointer(base + (range.offset + written) * channels)
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels),
                                                                                   mDataByteSize: UInt32(wanted) * frameBytes, mData: target))
                var count = UInt32(wanted)
                guard ExtAudioFileRead(file, &count, &list) == noErr, count > 0 else { throw Failure.damaged }
                written += Int(count)
            }
        }
    }

    // MARK: Full packs

    /// An installed pack's instrument, opened by the kernel (resident heads, the rest streamed):
    /// group A's `PackCache.load` on the cache group P's manager locates
    /// (`PackManager.cacheURL(packID:file:)`, through `InstrumentBankCache.cacheLocator`, which
    /// follows the launch's layout, UI tests included). Nil when the pack has no such cache (it is
    /// going away) or the cache does not open: the core version plays, and for a cache that does not
    /// open the manager checks the pack again (it turns "damaged", with Repair).
    private static func fullBank(_ entry: InstrumentEntry) -> PreparedStudioBank? {
        guard let full = entry.full, let url = InstrumentBankCache.shared.cacheURL(packID: full.packID, file: full.file) else { return nil }
        guard let bank = PackCache.load(url, id: entry.id, flags: entry.isKit ? .kit : []) else {
            InstrumentLibrary.reportUnreadable(packID: full.packID)
            return nil
        }
        let pads = entry.isKit ? (entry.kitPads ?? Set(0..<16)) : nil
        return PreparedStudioBank.wrapping(bank, layerCount: full.layers, tier: .full, kitPads: pads)
    }

    // MARK: Preview clips

    /// The bundled 4 s example of an instrument (`Resources/Instruments/previews/<id>.m4a`, rendered
    /// through our kernel by the pipeline); nil when the app has none for it (then the browser renders
    /// one on the device).
    static func preview(_ id: String) -> URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Instruments/previews", isDirectory: true)
            .appendingPathComponent(id).appendingPathExtension("m4a"), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    // MARK: QA

    /// AudioRuntimeQA (`--audio-runtime-studio-sounds`): every bundled studio sound decodes on this
    /// device to the frame count its manifest records and cuts into its zones; once the kernel plays
    /// LGS2, its bank builds too. 59: every core instrument of the catalog builds within the budget.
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
        // 84: also whether every note starts where its table says after this device's decoder, and how many there have to be
        // (`testStudioRecordingsDecodeToTheirManifestFrames` asks for all of them without an error).
        var library: [String: Any] = [:], expected = 0
        for entry in InstrumentCatalog.all where entry.core?.format == "LGS3" {
            expected += 1
            let started = Date()
            do {
                let loaded = try build(entry.id, availability: .coreOnly)
                let seconds = Date().timeIntervalSince(started)
                library[entry.id] = ["bytes": loaded.bank.memoryBytes, "lite": loaded.lite, "seconds": seconds, "onsets": try onsetsInPlace(entry)]
            } catch { library[entry.id] = ["error": String(describing: error)] }
        }
        let report: [String: Any] = ["scenario": "studio-sounds", "kernelSupportsLGS2": StudioSoundPCM.kernelSupportsLGS2, "sounds": sounds,
                                     "library": library, "libraryExpected": expected, "budgetBytes": InstrumentBankCache.shared.budgetBytes,
                                     "usedBytes": InstrumentBankCache.shared.usedBytes]
        return String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted]), as: UTF8.self)
    }

    /// The share of a bundled recording's notes that start in place when this device decodes its stream.
    private static func onsetsInPlace(_ entry: InstrumentEntry) throws -> Double {
        guard let core = entry.core else { throw Failure.unavailable }
        let (table, url) = try coreTable(core)
        var stream = [Int16](repeating: 0, count: table.frames * table.channels)
        try stream.withUnsafeMutableBufferPointer { buffer in
            try decodeAAC(url, rate: table.rate, channels: table.channels, priming: table.priming, frames: table.frames, into: buffer, ranges: nil)
        }
        return stream.withUnsafeBufferPointer { table.onsetsInPlace($0) }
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
    /// The studio bank for `id`, from the instrument cache or built now. Throws when it cannot be
    /// opened: the track keeps its v1 recording.
    func prepareStudioSound(_ id: String) throws -> PreparedStudioBank {
        if let bank = InstrumentBankCache.shared.bank(id) { return bank }
        return try StudioInstruments.build(id, availability: InstrumentBankCache.shared.availability).bank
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
