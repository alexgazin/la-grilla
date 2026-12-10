import AudioDSP
import Foundation

// MARK: - 58 · Р8: recorded studio instruments with velocity layers (LGS2)
//
// A studio sound is a CC0 multisample bundled in the app as one AAC (or ALAC) stream per
// instrument plus its zone table in `Resources/FactoryInstruments/manifest.json` ("v2").
// In memory it is an LGS2 bank: int16 PCM at 32 kHz whose zones are sorted by
// (pitch, velocityTop, variant). The kernel picks the first layer whose velocityTop is not
// below the velocity, the nearest pitch in that layer and variant = seed % variants
// (`lg_sample_create_v2`, group A).
//
// A project only stores the id (`Track.studioSound`); the recording is never copied into it.
// `Track.instrumentSample` keeps the v1 recording as the fallback, so projects and archives do
// not grow, older builds still play, and a build that cannot open the recording plays v1.

/// The two build-58 studio sounds. 59: a thin compatibility shim over their catalog entries
/// (`InstrumentCatalog.legacy`); every other recorded instrument is only a catalog id. An unknown id
/// stays valid (`StudioSoundID`): it plays v1.
public enum StudioSound: String, CaseIterable, Codable, Sendable, Identifiable {
    case pianoV2 = "piano-v2"
    case steelGuitar = "steel-guitar"

    public var id: String { rawValue }

    /// The catalog entry (always present: the legacy entries are hand-written).
    public var entry: InstrumentEntry? { InstrumentCatalog.legacy.first { $0.id == rawValue } }

    /// English name; the app localizes it.
    public var title: String {
        if let entry { return entry.title }
        switch self {
        case .pianoV2: return "Studio piano"
        case .steelGuitar: return "Acoustic guitar"
        }
    }

    /// The v1 recording a project keeps in `instrumentSample` (a `FactoryInstrument` id).
    public var fallbackInstrument: String {
        if let entry { return entry.fallback }
        switch self {
        case .pianoV2: return "piano"
        case .steelGuitar: return "nylon-guitar"
        }
    }

    /// The bundled stream next to the manifest.
    public var file: String { entry?.core?.file ?? rawValue + ".m4a" }
}

public extension SoundDefaults {
    /// 58 · The studio sound a new song's chords start with: the steel-string guitar when a part
    /// strums, else the studio piano.
    static func studioSound(for project: Project) -> StudioSound {
        project.sections.contains { $0.backing?.texture == .strum } ? .steelGuitar : .pianoV2
    }

    /// Names that studio sound on a new song's chord tracks that have no sound of their own, once
    /// the kernel plays LGS2 (`apply(to:genre:)` calls it; group C wires it). Their built-in sound
    /// stays the fallback, so the song does not grow. Remixes and older songs never call it.
    func applyStudioSounds(to project: inout Project) {
        guard StudioSoundPCM.kernelSupportsLGS2 else { return }
        let sound = Self.studioSound(for: project)
        // 65: a chords track playing a built-in synth (a synthwave band's pad) keeps it.
        for index in project.tracks.indices where project.tracks[index].role == .harmony
            && project.tracks[index].instrumentSample == nil && project.tracks[index].studioSound == nil && project.tracks[index].synth == nil {
            project.tracks[index].studioSound = sound.rawValue
        }
    }
}

/// One entry of the manifest's "v2" section: provenance, the encoded stream and its zones.
public struct StudioSoundManifest: Codable, Equatable, Sendable {
    public struct Source: Codable, Equatable, Sendable {
        public var collection: String
        public var commit: String
        public var license: String
        public init(collection: String, commit: String, license: String) {
            self.collection = collection; self.commit = commit; self.license = license
        }
    }

    /// A velocity layer: the source dynamic ("Vel01") and the highest velocity it plays.
    public struct Layer: Codable, Equatable, Sendable {
        public var source: String
        public var top: Int
        public init(source: String, top: Int) { self.source = source; self.top = top }
    }

    /// A zone: where its frames start in the decoded stream (after priming) and where it came from.
    public struct Zone: Codable, Equatable, Sendable {
        public var pitch: Int
        public var top: Int
        public var variant: Int
        public var start: Int
        public var frames: Int
        public var loopStart: Int?
        public var file: String?
        public var sha256: String?
        public init(pitch: Int, top: Int, variant: Int = 0, start: Int, frames: Int, loopStart: Int? = nil, file: String? = nil, sha256: String? = nil) {
            self.pitch = pitch; self.top = top; self.variant = variant; self.start = start; self.frames = frames
            self.loopStart = loopStart; self.file = file; self.sha256 = sha256
        }
    }

    public var format: String
    public var file: String
    public var codec: String
    public var encoder: String?
    public var rate: Int
    /// Encoder priming frames at the head of the stream (dropped when the decoder keeps them).
    public var priming: Int
    /// Frames of the stream after priming: the zones index into these.
    public var frames: Int
    /// Size and sha256 of the bundled file.
    public var bytes: Int
    public var sha256: String
    /// The v1 recording that plays when this one cannot (a `FactoryInstrument` id).
    public var fallback: String?
    public var source: Source
    public var layers: [Layer]
    public var zones: [Zone]

    public init(format: String = "LGS2", file: String, codec: String, encoder: String? = nil, rate: Int, priming: Int, frames: Int,
                bytes: Int, sha256: String, fallback: String? = nil, source: Source, layers: [Layer], zones: [Zone]) {
        self.format = format; self.file = file; self.codec = codec; self.encoder = encoder; self.rate = rate
        self.priming = priming; self.frames = frames; self.bytes = bytes; self.sha256 = sha256; self.fallback = fallback
        self.source = source; self.layers = layers; self.zones = zones
    }

    /// The "v2" section of the factory manifest (empty when the file has none).
    public static func catalog(from data: Data) throws -> [String: StudioSoundManifest] {
        struct File: Decodable { let v2: [String: StudioSoundManifest]? }
        return try JSONDecoder().decode(File.self, from: data).v2 ?? [:]
    }

    /// Only CC0 recordings can end up in a user's export.
    public static let license = "CC0-1.0"

    public func validate() throws {
        let hex = sha256.utf8.count == 64 && sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        guard format == "LGS2", source.license == Self.license, hex, bytes > 0, priming >= 0, (1...StudioSoundPCM.maximumFrames).contains(frames),
              !file.isEmpty, !file.contains("/"), !file.hasPrefix(".") else { throw SampleError.invalid }
        let tops = layers.map(\.top)
        guard !tops.isEmpty, zip(tops, tops.dropFirst()).allSatisfy({ $0 < $1 }), tops.last == 127,
              Set(zones.map(\.top)) == Set(tops) else { throw SampleError.invalid }
        try StudioSoundPCM.validate(rate: rate, zones: zones.map { ($0.pitch, $0.top, $0.variant, $0.frames, $0.loopStart ?? 0) })
        // Zones lie inside the stream and never overlap.
        var end = 0
        for zone in zones.sorted(by: { $0.start < $1.start }) {
            guard zone.start >= end, zone.start + zone.frames <= frames else { throw SampleError.invalid }
            end = zone.start + zone.frames
        }
    }

    /// Velocity layers ("3 layers" in the badge).
    public var layerCount: Int { layers.count }
}

/// An LGS2 bank in memory: what the kernel plays. Also a small binary container ("LGS2") used for
/// fixtures and caches: magic, rate, zone count, then per zone pitch, velocityTop, variant,
/// frames and loopStart (u32 little-endian) followed by its int16 frames.
public struct StudioSoundPCM: Sendable {
    public struct Zone: Equatable, Sendable {
        public let pitch: Int
        public let velocityTop: Int
        public let variant: Int
        public let samples: [Int16]
        public let loopStart: Int
        public init(pitch: Int, velocityTop: Int, variant: Int = 0, samples: [Int16], loopStart: Int = 0) {
            self.pitch = pitch; self.velocityTop = velocityTop; self.variant = variant; self.samples = samples; self.loopStart = loopStart
        }
    }

    /// The kernel's limits for one LGS2 bank.
    public static let maximumZones = 384
    public static let maximumFrames = 8_000_000
    public static let maximumLayers = 8

    public let rate: Int
    public let zones: [Zone]

    public init(rate: Int, zones: [Zone]) { self.rate = rate; self.zones = zones }

    /// Cuts a decoded stream (priming already dropped, `manifest.frames` long) into its zones.
    public init(manifest: StudioSoundManifest, stream: [Int16]) throws {
        try manifest.validate()
        guard stream.count == manifest.frames else { throw SampleError.invalid }
        rate = manifest.rate
        zones = manifest.zones.map { zone in
            Zone(pitch: zone.pitch, velocityTop: zone.top, variant: zone.variant,
                 samples: Array(stream[zone.start..<(zone.start + zone.frames)]), loopStart: zone.loopStart ?? 0)
        }
        try validate()
    }

    public var frameCount: Int { zones.reduce(0) { $0 + $1.samples.count } }
    /// The distinct velocityTop values, soft to hard.
    public var layers: [Int] { Array(Set(zones.map(\.velocityTop))).sorted() }

    public func validate() throws {
        try Self.validate(rate: rate, zones: zones.map { ($0.pitch, $0.velocityTop, $0.variant, $0.samples.count, $0.loopStart) })
    }

    /// The rules `lg_sample_create_v2` enforces, checked before a bank is built: zones strictly
    /// rising by (pitch, velocityTop, variant), variants 0, 1, 2… (at most 16) within a pitch and
    /// layer, at most 8 layers with the hardest at 127, at most 384 zones and 8 000 000 frames.
    static func validate(rate: Int, zones: [(pitch: Int, top: Int, variant: Int, frames: Int, loopStart: Int)]) throws {
        guard (8_000...48_000).contains(rate), (1...maximumZones).contains(zones.count),
              zones.reduce(0, { $0 + $1.frames }) <= maximumFrames, zones.map(\.top).max() == 127,
              Set(zones.map(\.top)).count <= maximumLayers else { throw SampleError.invalid }
        var previous: (pitch: Int, top: Int, variant: Int)?
        for zone in zones {
            guard (0...127).contains(zone.pitch), (1...127).contains(zone.top), (0..<16).contains(zone.variant),
                  (32...rate * 8).contains(zone.frames),
                  zone.loopStart == 0 || (zone.loopStart > 0 && zone.loopStart <= zone.frames - 1024) else { throw SampleError.invalid }
            if let last = previous {
                let rising = (zone.pitch, zone.top, zone.variant) > (last.pitch, last.top, last.variant)
                let sameSlot = zone.pitch == last.pitch && zone.top == last.top
                guard rising, sameSlot ? zone.variant == last.variant + 1 : zone.variant == 0 else { throw SampleError.invalid }
            } else {
                guard zone.variant == 0 else { throw SampleError.invalid }
            }
            previous = (zone.pitch, zone.top, zone.variant)
        }
    }

    public func encode() throws -> Data {
        try validate()
        var data = Data("LGS2".utf8)
        data.little(UInt32(rate))
        data.little(UInt32(zones.count))
        for zone in zones {
            for value in [zone.pitch, zone.velocityTop, zone.variant, zone.samples.count, zone.loopStart] { data.little(UInt32(value)) }
            zone.samples.map(\.littleEndian).withUnsafeBytes { data.append(contentsOf: $0) }
        }
        return data
    }

    public static func decode(_ data: Data) throws -> Self {
        guard data.count >= 12, data.prefix(4).elementsEqual("LGS2".utf8) else { throw SampleError.invalid }
        func word(_ at: Int) -> Int {
            Int(UInt32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }))
        }
        let rate = word(4), count = word(8)
        guard (8_000...48_000).contains(rate), (1...maximumZones).contains(count) else { throw SampleError.invalid }
        var index = 12
        var zones: [Zone] = []
        for _ in 0..<count {
            guard index + 20 <= data.count else { throw SampleError.invalid }
            let pitch = word(index), top = word(index + 4), variant = word(index + 8), frames = word(index + 12), loop = word(index + 16)
            index += 20
            guard (32...rate * 8).contains(frames), frames <= (data.count - index) / 2 else { throw SampleError.invalid }
            var samples = [Int16](repeating: 0, count: frames)
            samples.withUnsafeMutableBytes { target in
                data.withUnsafeBytes { source in
                    target.copyBytes(from: UnsafeRawBufferPointer(rebasing: source[index..<(index + frames * 2)]))
                }
            }
            #if _endian(big)
            samples = samples.map(Int16.init(littleEndian:))
            #endif
            index += frames * 2
            zones.append(Zone(pitch: pitch, velocityTop: top, variant: variant, samples: samples, loopStart: loop))
        }
        guard index == data.count else { throw SampleError.invalid }
        let pcm = Self(rate: rate, zones: zones)
        try pcm.validate()
        return pcm
    }

    /// The kernel's zone table and one contiguous run of frames, in zone order.
    public func kernelTable() -> (zones: [LGSampleZone2], pcm: [Int16]) {
        var frames: [Int16] = []
        frames.reserveCapacity(frameCount)
        var table: [LGSampleZone2] = []
        table.reserveCapacity(zones.count)
        for zone in zones {
            table.append(LGSampleZone2(pitch: Int32(zone.pitch), velocityTop: Int32(zone.velocityTop), variant: Int32(zone.variant),
                                       offset: Int32(frames.count), frames: Int32(zone.samples.count), loopStart: Int32(zone.loopStart)))
            frames.append(contentsOf: zone.samples)
        }
        return (table, frames)
    }

    /// True when the kernel builds LGS2 banks (group A's kernel always does; a kernel that refused
    /// would leave every track on its v1 recording).
    public static let kernelSupportsLGS2: Bool = {
        let zone = LGSampleZone2(pitch: 60, velocityTop: 127, variant: 0, offset: 0, frames: 64, loopStart: 0)
        guard let bank = SoundKernel.sampleBankV2(rate: 32_000, zones: [zone], pcm: [Int16](repeating: 0, count: 64), ringsOut: false) else { return false }
        lg_sample_release(bank)
        return true
    }()
}

/// A built LGS2 bank, immutable and shared like `PreparedSampleBank`: each submitted snapshot
/// takes its own kernel reference, so the Swift owner can go during playback.
public final class PreparedStudioBank: @unchecked Sendable {
    public let id: String
    public let frameCount: Int
    public let layerCount: Int
    /// 59: the version this bank is (`RenderReceipt.tiers` records it): `.core` for the light bank
    /// in the IPA and the 58 recordings, `.full` for a pack's streamed bank.
    public let tier: InstrumentTier
    /// 59: for a recorded kit, the pads (0…15) its zones cover; only these route to the kit, the
    /// others keep the drum track's pad samples (`KitRouting`). Nil for a melodic bank.
    public let kitPads: Set<Int>?
    let pointer: OpaquePointer
    /// 59: the group-A LGS3 bank this one routes (`InstrumentBankBuilder.seal`, `PackCache.load`). It
    /// owns the kernel reference, so `pointer` is its `InstrumentBank.pointer` and is never released here.
    private let instrument: InstrumentBank?

    private init(id: String, frameCount: Int, layerCount: Int, tier: InstrumentTier, kitPads: Set<Int>?, pointer: OpaquePointer,
                 instrument: InstrumentBank? = nil) {
        self.id = id; self.frameCount = frameCount; self.layerCount = layerCount; self.tier = tier; self.kitPads = kitPads; self.pointer = pointer
        self.instrument = instrument
    }

    /// Throws when the zones break the LGS2 rules; nil when the kernel cannot build the bank
    /// (before group A's `lg_sample_create_v2`), so the caller keeps the v1 recording.
    /// 59: `kit` marks a recorded kit whose zone pitches are pads.
    public static func make(id: String, pcm: StudioSoundPCM, ringsOut: Bool = false, kit: Bool = false) throws -> PreparedStudioBank? {
        guard StudioSoundID.isValid(id) else { throw SampleError.invalid }
        try pcm.validate()
        // A bank that rings out after note-off never loops (the kernel refuses it).
        guard !ringsOut || pcm.zones.allSatisfy({ $0.loopStart == 0 }) else { throw SampleError.invalid }
        let pads = kit ? Set(pcm.zones.map(\.pitch).filter { (0..<16).contains($0) }) : nil
        guard !kit || !(pads ?? []).isEmpty else { throw SampleError.invalid }
        let table = pcm.kernelTable()
        guard let handle = SoundKernel.sampleBankV2(rate: pcm.rate, zones: table.zones, pcm: table.pcm, ringsOut: ringsOut) else { return nil }
        return PreparedStudioBank(id: id, frameCount: table.pcm.count, layerCount: pcm.layers.count, tier: .core, kitPads: pads, pointer: handle)
    }

    /// 59 · Adopts a bank built elsewhere, such as a sealed LGS3 bank (`lg_sample_alloc_v3` +
    /// `lg_sample_seal`, core or streamed, group A's wrappers). Takes over the caller's reference:
    /// the bank is released when this owner goes (snapshots keep their own references). Nil for an
    /// invalid id or empty kit pads; the caller then releases the bank itself.
    public static func adopting(_ pointer: OpaquePointer, id: String, frameCount: Int, layerCount: Int, tier: InstrumentTier,
                                kitPads: Set<Int>? = nil) -> PreparedStudioBank? {
        guard StudioSoundID.isValid(id), frameCount >= 0, layerCount >= 0, tier != .fallback else { return nil }
        let pads = kitPads.map { $0.filter { (0..<16).contains($0) } }
        guard pads.map({ !$0.isEmpty }) ?? true else { return nil }
        return PreparedStudioBank(id: id, frameCount: frameCount, layerCount: layerCount, tier: tier, kitPads: pads, pointer: pointer)
    }

    /// 59 · A sealed group-A bank (a core bank decoded in place, or a full pack's streamed cache) as a
    /// studio bank: `SampleLibrary.withRoutes` and `routesToken` route its `InstrumentBank.pointer`
    /// (a recorded kit only into the pad routes `kitPads` covers). Keeps `bank` alive; nil for an
    /// invalid id or empty kit pads. `frameCount` defaults to the resident PCM the bank keeps.
    public static func wrapping(_ bank: InstrumentBank, layerCount: Int, tier: InstrumentTier, kitPads: Set<Int>? = nil,
                                frameCount: Int? = nil) -> PreparedStudioBank? {
        guard StudioSoundID.isValid(bank.id), layerCount >= 0, tier != .fallback else { return nil }
        let pads = kitPads.map { $0.filter { (0..<16).contains($0) } }
        guard pads.map({ !$0.isEmpty }) ?? true else { return nil }
        let frames = frameCount ?? Int(bank.bytes / 2)
        return PreparedStudioBank(id: bank.id, frameCount: max(0, frames), layerCount: layerCount, tier: tier, kitPads: pads,
                                  pointer: bank.pointer, instrument: bank)
    }

    deinit { if instrument == nil { lg_sample_release(pointer) } }
}

/// 58 · The studio banks built in this process, by id. The app registers a loader (it decodes the
/// bundled stream with AVFoundation); `ProjectStore.loadSamples` asks for the banks a song's
/// tracks name, and a failed or missing bank leaves the track on its v1 recording. Under memory
/// pressure the app empties it: an open song's `SampleLibrary` still holds its own banks.
public final class StudioSoundCache: @unchecked Sendable {
    public typealias Loader = @Sendable (String) throws -> PreparedStudioBank?
    public static let shared = StudioSoundCache()

    private let lock = NSLock()
    private var banks: [String: PreparedStudioBank] = [:]
    private var loader: Loader?

    public init() {}

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    public func register(loader: Loader?) { locked { self.loader = loader } }

    /// The bank for `id`: built before, else built now by the registered loader (nil when there is
    /// none, the id is unknown or the recording cannot be opened).
    public func bank(_ id: String) -> PreparedStudioBank? {
        let (cached, load) = locked { (banks[id], loader) }
        if let cached { return cached }
        guard let load, let made = try? load(id) else { return nil }
        return locked {
            if let raced = banks[id] { return raced }
            banks[id] = made
            return made
        }
    }

    /// A bank already built, without loading.
    public func cached(_ id: String) -> PreparedStudioBank? { locked { banks[id] } }
    public func insert(_ bank: PreparedStudioBank) { locked { banks[bank.id] = bank } }
    public var ids: Set<String> { locked { Set(banks.keys) } }
    /// Drops every bank except `kept`.
    public func purge(keeping kept: Set<String> = []) { locked { banks = banks.filter { kept.contains($0.key) } } }
}
