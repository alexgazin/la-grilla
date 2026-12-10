import AudioDSP
import Foundation

public struct SampleAsset: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable { case instrument, oneShot }

    public let id: UUID
    public let kind: Kind
    public let ringsOut: Bool?
    public let name: String
    public let byteCount: Int
    public let sha256: String
    /// I34: a one-shot holding 2…4 layers of one pad, chosen by velocity or in turn.
    public let layers: PadLayerMode?
    public var relativePath: String { "Samples/" + id.uuidString + ".lgpcm" }

    public init(kind: Kind, name: String, bytes: Data, id: UUID = UUID(), ringsOut: Bool = false, layers: PadLayerMode? = nil) throws {
        self.id = id
        self.kind = kind
        self.layers = layers
        self.ringsOut = ringsOut ? true : nil
        self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        byteCount = bytes.count
        sha256 = try AssetIntegrity.sha256(bytes)
        try validate()
    }

    public func validate() throws {
        guard (ringsOut != true || kind == .instrument), (layers == nil || kind == .oneShot), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 120,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              (20...8_000_000).contains(byteCount), sha256.utf8.count == 64,
              sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw MusicError.invalidProject
        }
    }
}

public extension SampleAsset {
    /// 63 · True when `other` holds this same sound: the same bytes (hash and size) under the same
    /// kind, name and options. Only the id differs, so one staged file serves both.
    func sameSound(as other: SampleAsset) -> Bool {
        sha256 == other.sha256 && byteCount == other.byteCount && kind == other.kind && name == other.name
            && ringsOut == other.ringsOut && layers == other.layers
    }

    /// 63 · The asset of `pool` holding this same sound (the lowest id when several do). Choosing an
    /// instrument again reuses its file instead of staging one more copy toward the sample limit.
    func reusable(in pool: Set<SampleAsset>) -> SampleAsset? {
        pool.filter { candidate in sameSound(as: candidate) }.min { lhs, rhs in lhs.id.uuidString < rhs.id.uuidString }
    }
}

public extension Project {
    var referencedSamples: Set<SampleAsset> {
        // Deleted tracks keep their samples so they can come back (U8).
        let allTracks = tracks + (performanceTake?.source.tracks ?? []) + (recentlyDeleted ?? []).compactMap(\.track)
        var result: Set<SampleAsset> = []
        for track in allTracks {
            if let sample = track.instrumentSample { result.insert(sample) }
            if let pads = track.padSamples { result.formUnion(pads.values) }
            if let edits = track.padEdits { result.formUnion(edits.values.map(\.source)) }
        }
        return result
    }
}

public enum SampleError: Error, LocalizedError, Sendable {
    case invalid, unavailable, limit, libraryLimit, stale

    public var errorDescription: String? {
        let key: String = switch self {
        case .invalid: "This sound sample is unsupported or damaged. Try another file."
        case .unavailable: "A sound sample is missing. Restore it from a portable project."
        case .limit: "This project has reached its sound sample limit. Empty Recently deleted or remove a sound."
        case .libraryLimit: "The pad sample library is full. Remove a sample to make room."
        case .stale: "The project changed while preparing this sound. Try again."
        }
        return NSLocalizedString(key, comment: "Imported sound")
    }
}

/// A versioned little-endian PCM container. Each zone stores an attack and an
/// optional sustain loop. Unlooped sounds continue to decay naturally.
public struct SamplePCM: Sendable {
    public struct Zone: Sendable {
        public let pitch: Int
        public let samples: [Int16]
        public let loopStart: Int

        public init(pitch: Int, samples: [Int16], loopStart: Int = 0) {
            self.pitch = pitch
            self.samples = samples
            self.loopStart = loopStart
        }
    }

    public let rate: Int
    public let zones: [Zone]

    public init(rate: Int, zones: [Zone]) { self.rate = rate; self.zones = zones }

    public func encode(kind: SampleAsset.Kind, layered: Bool = false) throws -> Data {
        try validate(kind: kind, layered: layered)
        var data = Data("LGS1".utf8)
        data.little(UInt32(rate))
        data.little(UInt32(zones.count))
        for zone in zones {
            data.little(UInt32(zone.pitch))
            data.little(UInt32(zone.samples.count))
            data.little(UInt32(zone.loopStart))
            // All supported Swift targets are little-endian. Keep the byte
            // order explicit so files are portable to other tools too.
            zone.samples.map(\.littleEndian).withUnsafeBytes { data.append(contentsOf: $0) }
        }
        guard data.count <= 8_000_000 else { throw SampleError.limit }
        return data
    }

    public static func decode(_ data: Data, asset: SampleAsset) throws -> Self {
        try asset.validate()
        guard data.count == asset.byteCount, data.count >= 24,
              data.prefix(4).elementsEqual("LGS1".utf8), try AssetIntegrity.sha256(data) == asset.sha256 else {
            throw SampleError.invalid
        }
        func word(_ at: Int) -> Int {
            Int(UInt32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }))
        }
        let rate = word(4), count = word(8)
        guard (8_000...48_000).contains(rate), (1...128).contains(count) else { throw SampleError.invalid }
        var index = 12
        var zones: [Zone] = []
        for _ in 0..<count {
            guard index + 12 <= data.count else { throw SampleError.invalid }
            let pitch = word(index), frames = word(index + 4), loop = word(index + 8)
            index += 12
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
            zones.append(Zone(pitch: pitch, samples: samples, loopStart: loop))
        }
        guard index == data.count else { throw SampleError.invalid }
        let pcm = Self(rate: rate, zones: zones)
        try pcm.validate(kind: asset.kind, layered: asset.layers != nil)
        if asset.ringsOut == true && pcm.zones.contains(where: { $0.loopStart != 0 }) { throw SampleError.invalid }
        return pcm
    }

    private func validate(kind: SampleAsset.Kind, layered: Bool = false) throws {
        guard (8_000...48_000).contains(rate), (1...128).contains(zones.count),
              (kind != .oneShot || zones.count == 1 || layered), zones.reduce(0, { $0 + $1.samples.count }) <= 3_999_000 else {
            throw SampleError.invalid
        }
        if layered {
            guard kind == .oneShot, PadLayers.counts.contains(zones.count),
                  zones.enumerated().allSatisfy({ $0.offset == $0.element.pitch && $0.element.loopStart == 0 }) else { throw SampleError.invalid }
        }
        var previous = -1
        for zone in zones {
            guard (0...127).contains(zone.pitch), zone.pitch > previous,
                  (32...rate * 8).contains(zone.samples.count),
                  zone.loopStart == 0 || (kind == .instrument && zone.loopStart > 0 && zone.loopStart <= zone.samples.count - 1024) else {
                throw SampleError.invalid
            }
            previous = zone.pitch
        }
    }
}

/// PCM is immutable after construction. The DSP takes its own reference for
/// each submitted snapshot; Swift owners can be released during playback.
public final class PreparedSampleBank: @unchecked Sendable {
    public let asset: SampleAsset
    let sampleRate: Int
    let pointer: OpaquePointer

    public init(asset: SampleAsset, data: Data) throws {
        let pcm = try SamplePCM.decode(data, asset: asset)
        var frames: [Int16] = []
        frames.reserveCapacity(pcm.zones.reduce(0) { $0 + $1.samples.count })
        var zones: [LGSampleZone] = []
        for zone in pcm.zones {
            zones.append(LGSampleZone(pitch: Int32(zone.pitch), offset: Int32(frames.count),
                                      frames: Int32(zone.samples.count), loopStart: Int32(zone.loopStart)))
            frames.append(contentsOf: zone.samples)
        }
        let handle = zones.withUnsafeBufferPointer { table in
            frames.withUnsafeBufferPointer { samples in
                if let layers = asset.layers {
                    lg_sample_create_layers(Int32(pcm.rate), table.baseAddress, Int32(table.count),
                                            samples.baseAddress, Int32(samples.count), layers == .roundRobin ? 1 : 0)
                } else {
                    lg_sample_create_with_release(Int32(pcm.rate), table.baseAddress, Int32(table.count),
                                                  samples.baseAddress, Int32(samples.count), asset.ringsOut == true ? 1 : 0)
                }
            }
        }
        guard let handle else { throw SampleError.invalid }
        self.asset = asset
        sampleRate = pcm.rate
        pointer = handle
    }

    deinit { lg_sample_release(pointer) }
}

public struct SampleLibrary: Sendable {
    private var banks: [SampleAsset: PreparedSampleBank] = [:]
    /// 58: LGS2 studio banks by `Track.studioSound` id. They live in the app, not in projects.
    private var studio: [String: PreparedStudioBank] = [:]

    public init() {}
    public var assets: Set<SampleAsset> { Set(banks.keys) }
    public mutating func insert(_ bank: PreparedSampleBank) { banks[bank.asset] = bank }
    /// Keeps only these project samples; studio banks are not project samples and stay.
    public mutating func retainOnly(_ assets: Set<SampleAsset>) { banks = banks.filter { assets.contains($0.key) } }

    /// 58: the studio banks this library can play.
    public var studioSounds: Set<String> { Set(studio.keys) }
    public mutating func insertStudio(_ bank: PreparedStudioBank) { studio[bank.id] = bank }
    public mutating func retainStudio(_ ids: Set<String>) { studio = studio.filter { ids.contains($0.key) } }
    /// Adds the studio banks the song's tracks name, built or taken from `cache`. A bank that
    /// cannot be opened is skipped: that track plays its v1 recording.
    public mutating func insertStudioSounds(for project: Project, from cache: StudioSoundCache = .shared) {
        for id in Set(project.tracks.compactMap(\.studioSound)) where studio[id] == nil {
            if let bank = cache.bank(id) { studio[id] = bank }
        }
    }
    /// True when `track` plays a studio bank of this library rather than its `instrumentSample`.
    public func playsStudioSound(_ track: Track) -> Bool { track.studioSound.map { studio[$0] != nil } ?? false }

    /// 59 · A token of the 24 banks `withRoutes` would route for `project` (8 tracks, 16 pads): it
    /// changes when a studio bank finishes loading, is replaced or dropped, or a sample changes. Live
    /// playback compares it in its early return, so a bank that arrives after the notes still reaches
    /// the kernel at the next submit. A route that cannot be resolved counts as empty.
    public func routesToken(for project: Project) -> UInt64 {
        let table = routes(for: project) { asset in asset.flatMap { banks[$0]?.pointer } }
        var value: UInt64 = 14_695_981_039_346_656_037
        for route in table.tracks + table.pads {
            let bits = UInt64(UInt(bitPattern: route.map { Int(bitPattern: UnsafeRawPointer($0)) } ?? 0))
            value = (value ^ bits) &* 1_099_511_628_211
        }
        return value
    }

    /// 59 · The loaded studio bank a track plays as a melodic instrument: not a recorded kit (a kit
    /// plays through the drum track's pads, never as a track voice).
    func melodicBank(_ track: Track) -> PreparedStudioBank? {
        guard let id = track.studioSound, let bank = studio[id], !KitRouting.isKit(bank) else { return nil }
        return bank
    }

    /// 59 · The loaded recorded kit of a drum track and the pads it covers.
    func kitBank(_ track: Track?) -> (bank: PreparedStudioBank, pads: Set<Int>)? {
        guard let track, track.role == .drums, let id = track.studioSound, let bank = studio[id], KitRouting.isKit(bank) else { return nil }
        return (bank, KitRouting.kitPads(track: track, bank: bank))
    }

    /// The 8 track routes and 16 pad routes, with `lookup` for project samples (it throws in
    /// `withRoutes` and answers nil in `routesToken`).
    func routes(for project: Project, lookup: (SampleAsset?) throws -> OpaquePointer?) rethrows -> (tracks: [OpaquePointer?], pads: [OpaquePointer?]) {
        // 58: a track with a loaded studio bank plays it; otherwise (no id, an unknown id or a
        // bank that is not loaded) it plays its instrument sample, the v1 recording.
        let tracks = try (0..<8).map { index -> OpaquePointer? in
            guard project.tracks.indices.contains(index) else { return nil }
            let track = project.tracks[index]
            if let bank = melodicBank(track) { return bank.pointer }
            return try lookup(track.instrumentSample)
        }
        // 59: a recorded kit plays the pads it has, except the musician's own pads
        // (`studioKitOwnPads`); every other pad keeps its pad sample (or the built-in kit).
        let drum = project.tracks.first(where: { $0.role == .drums })
        let kit = kitBank(drum)
        let pads = try (0..<16).map { pad -> OpaquePointer? in
            if let kit, let drum, KitRouting.source(pad: pad, track: drum, kitPads: kit.pads) == .kit { return kit.bank.pointer }
            return try lookup(drum?.padSamples?[pad])
        }
        return (tracks, pads)
    }

    public func withRoutes<T>(for project: Project, _ body: (UnsafePointer<OpaquePointer?>?, UnsafePointer<OpaquePointer?>?) throws -> T) throws -> T {
        func lookup(_ asset: SampleAsset?) throws -> OpaquePointer? {
            guard let asset else { return nil }
            guard let bank = banks[asset] else { throw SampleError.unavailable }
            return bank.pointer
        }
        let table = try routes(for: project, lookup: lookup)
        return try withExtendedLifetime(self) {
            try table.tracks.withUnsafeBufferPointer { t in
                try table.pads.withUnsafeBufferPointer { p in try body(t.baseAddress, p.baseAddress) }
            }
        }
    }

    /// 59 · The version every catalog track plays with this library, for `RenderReceipt.tiers`: the
    /// loaded bank's tier, else `.fallback` (its bank failed to open or is not loaded yet, so the
    /// receipt never hides a stand-in). Classic tracks and unknown ids are absent.
    public func tiers(for project: Project) -> [UUID: InstrumentTier] {
        var result: [UUID: InstrumentTier] = [:]
        for track in project.tracks {
            guard let entry = InstrumentCatalog.entry(track.studioSound), entry.fits(track.role) else { continue }
            let bank = entry.isKit ? kitBank(track)?.bank : melodicBank(track)
            result[track.id] = bank?.tier ?? .fallback
        }
        return result
    }
}

// MARK: - 59 · Recorded kits on the drum track (architect A5)

/// A recorded kit is one bank whose zones are pads 0…15. It plays the pads it has; a pad the
/// musician replaced with their own sample (`Track.studioKitOwnPads`) keeps that sample, and a pad
/// the kit lacks keeps the track's pad sample or the built-in kit. Choke groups come from the
/// catalog (`ExpressionDefaults.chokeGroups`), described as data and written into the track's
/// dynamics when the kit is chosen (`Project.setKit`).
public enum KitRouting {
    /// What one pad plays.
    public enum Source: Equatable, Sendable {
        /// The recorded kit.
        case kit
        /// The track's own pad sample.
        case sample(SampleAsset)
        /// Nothing routed: the kernel's built-in kit voice.
        case builtIn
    }

    /// True for a bank that is a recorded kit (its pads, or a kit id in the catalog).
    public static func isKit(_ bank: PreparedStudioBank) -> Bool {
        bank.kitPads != nil || InstrumentCatalog.entry(bank.id)?.isKit == true
    }

    /// The pads a drum track's kit covers: the bank's zones, else the catalog's labelled pads,
    /// else all 16.
    public static func kitPads(track: Track, bank: PreparedStudioBank?) -> Set<Int> {
        bank?.kitPads ?? InstrumentCatalog.entry(track.studioSound)?.kitPads ?? Set(0..<16)
    }

    /// What `pad` plays on `track` when a kit covering `kitPads` is loaded (nil: no kit).
    public static func source(pad: Int, track: Track, kitPads: Set<Int>?) -> Source {
        let own = track.padSamples?[pad]
        if let kitPads, kitPads.contains(pad), !(track.studioKitOwnPads?.contains(pad) == true && own != nil) { return .kit }
        return own.map(Source.sample) ?? .builtIn
    }

    /// All 16 pads.
    public static func sources(track: Track, kitPads: Set<Int>?) -> [Source] {
        (0..<16).map { source(pad: $0, track: track, kitPads: kitPads) }
    }

    /// The pads to keep over a kit that is being chosen: the ones already kept, else the pads whose
    /// sample is the musician's own (not a factory kit sound) or edited. Nil when there are none.
    public static func ownPads(for track: Track) -> [Int]? {
        if let kept = track.studioKitOwnPads { return kept.isEmpty ? nil : kept.sorted() }
        let edited = Set((track.padEdits ?? [:]).keys)
        let own = (track.padSamples ?? [:]).filter { pad, asset in edited.contains(pad) || !PaletteEngine.isFactoryKitSound(asset.name) }.keys
        let pads = Set(own).filter { (0..<16).contains($0) }.sorted()
        return pads.isEmpty ? nil : pads
    }

    /// The choke groups the drum track plays with: its own, else the kit's from the catalog.
    public static func chokeGroups(for track: Track) -> [[Int]] {
        if let own = track.dynamics?.chokeGroups, !own.isEmpty { return own }
        guard let entry = InstrumentCatalog.entry(track.studioSound), entry.isKit else { return [] }
        return entry.expression.chokeGroups ?? []
    }
}

public extension Project {
    /// 59 · Puts a catalog instrument on a melodic track (chords, bass or a melody): its recorded
    /// bank plays instead of the synth voice, and its built-in sample stays the fallback. Nil gives
    /// the track its built-in sound back. Throws for a locked or drum track, or a kit.
    /// 63 · `chosen`: the musician picked it for this track in the Sound sheet. A lock keeps a part
    /// from generators, palettes and phrase edits (I39), not from its musician, so a locked part
    /// takes the instrument chosen for it, as it takes a palette from the same sheet.
    mutating func setInstrument(_ id: String?, track index: Int, chosen: Bool = false) throws {
        guard tracks.indices.contains(index), tracks[index].role != .drums, chosen || tracks[index].locked != true else { throw MusicError.invalidProject }
        guard let id else { tracks[index].studioSound = nil; return }
        guard let entry = InstrumentCatalog.entry(id), entry.fits(tracks[index].role) else { throw MusicError.invalidProject }
        tracks[index].studioSound = entry.id
        tracks[index].synth = nil
        // 65: an instrument the musician picks from now on plays with realism (off under UI tests);
        // the generators' picks play with it through `levelMatched`, and songs saved before keep
        // their sound.
        if chosen, Build59Launch.current.genreInstruments { tracks[index].instrumentRealism = true }
    }

    /// 59 · Puts a recorded kit on the drum track. Pads with the musician's own samples stay theirs
    /// (`studioKitOwnPads`); the kit's choke groups go into the track's dynamics when it has none
    /// (an open hat closes like a pedal). Nil gives the pads back to their samples and the built-in
    /// kit. Throws for a locked drum track or an id that is not a kit.
    /// 63 · `chosen`: as for `setInstrument`, the musician's own choice reaches a locked drum track.
    mutating func setKit(_ id: String?, chosen: Bool = false) throws {
        guard let index = tracks.firstIndex(where: { $0.role == .drums }), chosen || tracks[index].locked != true else { throw MusicError.invalidProject }
        guard let id else { tracks[index].studioSound = nil; tracks[index].studioKitOwnPads = nil; return }
        guard let entry = InstrumentCatalog.entry(id), entry.isKit else { throw MusicError.invalidProject }
        tracks[index].studioKitOwnPads = KitRouting.ownPads(for: tracks[index])
        tracks[index].studioSound = entry.id
        if let groups = entry.expression.chokeGroups, !groups.isEmpty, (tracks[index].dynamics?.chokeGroups ?? []).isEmpty {
            var dynamics = tracks[index].dynamics ?? TrackDynamics()
            dynamics.chokeGroups = groups
            if (try? dynamics.validate()) != nil { tracks[index].dynamics = dynamics }
        }
    }
}
