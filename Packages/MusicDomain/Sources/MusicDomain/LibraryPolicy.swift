import AudioDSP
import Foundation

// MARK: - 59 · The instrument library's rules (group D)
//
// Pure decisions the app's library runtime and browser make, kept here so Linux tests cover them:
// which banks the memory budget drops (architect A3), the badge each instrument shows
// (BUILD59_DESIGN §1.5), ids from a newer La Grilla (§4.5) and the in-place LGS3 bank. The song's
// genre, the version notice and kit routing are group C's (`SongGenre`, `InstrumentResolver.notice`,
// `ExportTier`, `KitRouting`). Nothing here touches the network.

// MARK: Memory budget

/// One bank the instrument cache holds: its decoded size, when it was last used and whether a
/// song, an export or an audition holds it.
public struct BankUsage: Equatable, Sendable {
    public var id: String
    public var bytes: Int64
    public var lastUse: UInt64
    public var pinned: Bool
    public init(id: String, bytes: Int64, lastUse: UInt64, pinned: Bool) {
        self.id = id; self.bytes = bytes; self.lastUse = lastUse; self.pinned = pinned
    }
}

public enum InstrumentEviction {
    /// The banks to drop so `incoming` more bytes fit `budget`: unpinned ones only, least recently
    /// used first, as few as needed. An empty list when it already fits; nil when even dropping every
    /// unpinned bank leaves no room (the caller then builds the lite variant or keeps the fallback).
    public static func plan(_ entries: [BankUsage], incoming: Int64, budget: Int64) -> [String]? {
        var used = entries.reduce(Int64(0)) { $0 + $1.bytes }
        guard used + incoming > budget else { return [] }
        var dropped: [String] = []
        for entry in entries.filter({ !$0.pinned }).sorted(by: { ($0.lastUse, $0.id) < ($1.lastUse, $1.id) }) {
            dropped.append(entry.id)
            used -= entry.bytes
            if used + incoming <= budget { return dropped }
        }
        return nil
    }

    /// The zones a lite variant keeps under memory pressure (architect A3): first only variant 0
    /// (no round robin), then also without the softest velocity layer. Each step roughly halves the
    /// bank. Zones are (pitch, velocityTop, variant); release zones are dropped with the RR.
    public static func liteZones(_ zones: [(pitch: Int, top: Int, variant: Int)], step: Int) -> [Int] {
        let first = zones.indices.filter { zones[$0].variant == 0 }
        guard step >= 2 else { return first }
        let tops = Set(first.map { zones[$0].top }).sorted()
        guard tops.count > 1, let softest = tops.first else { return first }
        return first.filter { zones[$0].top != softest }
    }
}

// MARK: Tier badges

/// What an instrument's badge says (BUILD59_DESIGN §1.5), worked out from the catalog entry, its
/// pack and the tier that actually plays. The app turns it into text, a symbol and a colour.
public enum TierBadgeState: Equatable, Sendable {
    /// Light version built in, no full version exists: «Запись · 3 слоя · 1,4 МБ».
    case recording(layers: Int, bytes: Int64)
    /// Light version plays, a full pack exists and is not on this iPhone.
    case lightFullAvailable(downloadBytes: Int64)
    /// The full version plays.
    case full(layers: Int)
    case downloading(fraction: Double)
    case queued
    case waitingForWiFi
    /// The pack is being checked or installed.
    case gettingReady
    /// Pack only (no light version) and not on this iPhone; the track plays a similar built-in sound.
    case downloadToPlay(bytes: Int64)
    case failed
    case damaged
    case updateAvailable
    /// The 58 badges of sounds rendered on this iPhone.
    case model
    case synth
    /// Just chosen: the bank is being decoded, or it comes in at the next bar.
    case preparing
    case nextBar

    /// The pack is the only way to hear it (no light version).
    public var needsDownload: Bool {
        if case .downloadToPlay = self { return true }
        return false
    }

    /// Coral, with a symbol and text: only a failed download.
    public var isError: Bool { self == .failed }

    /// The badge's symbol; nil for the plain text badges.
    public var symbol: String? {
        switch self {
        case .recording, .model, .synth: nil
        case .lightFullAvailable: "circle.lefthalf.filled"
        case .full: "circle.fill"
        case .downloading, .gettingReady, .preparing: nil
        case .queued, .waitingForWiFi: "clock"
        case .downloadToPlay: "arrow.down.circle"
        case .failed: "exclamationmark.arrow.circlepath"
        case .damaged: "exclamationmark.triangle"
        case .updateAvailable: "arrow.triangle.2.circlepath"
        case .nextBar: "clock.arrow.circlepath"
        }
    }

    /// The badge of a catalog instrument against what this iPhone can play (`InstrumentAvailability`:
    /// the pack states and download sizes the source knows); `tier` is what plays now (nil: ask the
    /// resolver).
    public static func make(_ entry: InstrumentEntry, availability: InstrumentAvailability, tier: InstrumentTier? = nil) -> TierBadgeState {
        let playing = tier ?? InstrumentResolver.resolve(entry.id, availability: availability)?.tier
        let state = entry.full.flatMap { full in availability.state(of: full.packID) }
        let bytes = entry.full.flatMap { full in availability.downloadBytes[full.packID] }
        return make(entry, downloadBytes: bytes, state: state, tier: playing)
    }

    /// The badge of a catalog instrument. `state` is its pack's state (nil: no pack source, or the
    /// entry has no pack); `tier` is what plays now (nil: not resolved, e.g. no song track uses it).
    public static func make(_ entry: InstrumentEntry, downloadBytes: Int64?, state: PackState?, tier: InstrumentTier?) -> TierBadgeState {
        let light: TierBadgeState = entry.core.map { .recording(layers: $0.layers, bytes: $0.bytes) } ?? .downloadToPlay(bytes: 0)
        guard let full = entry.full else { return light }
        let notInstalled: TierBadgeState = entry.core == nil ? .downloadToPlay(bytes: downloadBytes ?? full.installBytes)
            : .lightFullAvailable(downloadBytes: downloadBytes ?? 0)
        guard let state else { return entry.core == nil ? notInstalled : light }
        switch state {
        case .available, .needsStorage, .removing, .paused(byUser: true): return notInstalled
        case .waitingForNetwork(let reason): return reason == .offline ? .queued : .waitingForWiFi
        case .queued, .paused(byUser: false): return .queued
        case .downloading(let fraction): return .downloading(fraction: fraction)
        case .verifying, .installing: return .gettingReady
        case .installed: return tier == .full ? .full(layers: full.layers) : notInstalled
        case .updateAvailable: return tier == .full ? .updateAvailable : notInstalled
        case .damaged: return entry.core == nil ? notInstalled : .damaged
        case .failed: return .failed
        }
    }
}

// MARK: Songs from a newer La Grilla

public enum LibraryIDs {
    /// Studio-sound ids of `project` this build does not know (a song or remix from a newer La
    /// Grilla): those tracks play their fallback and the studio says so (§4.5). Once each, in track order.
    public static func unknown(_ project: Project) -> [String] {
        var seen = Set<String>()
        return project.tracks.compactMap { track in
            guard let id = track.studioSound, StudioSoundID.isValid(id), InstrumentCatalog.entry(id) == nil, seen.insert(id).inserted else { return nil }
            return id
        }
    }
}

// MARK: - LGS3 banks decoded in place (group D's loader on group A's kernel)

public extension PreparedStudioBank {
    /// Builds an LGS3 bank whose PCM is decoded straight into kernel memory (architect A3): the
    /// kernel allocates the bank and its resident Int16 buffer (`lg_sample_alloc_v3`), `fill` writes
    /// every resident frame into that buffer (interleaved with `LG_V3_STEREO`), then `lg_sample_seal`
    /// validates it, and `adopting` takes the reference. One copy of the bank at peak instead of
    /// four. Nil when this kernel cannot make LGS3 banks yet (the step-0 stub): the caller then
    /// decodes the LGS2 way. Throws when the table or the PCM is refused or `fill` throws. Control
    /// thread only.
    static func makeInPlace(id: String, rate: Int, zones: [LGSampleZone3], residentFrames: Int, flags: Int32, layerCount: Int,
                            tier: InstrumentTier = .core, kitPads: Set<Int>? = nil,
                            fill: (UnsafeMutableBufferPointer<Int16>) throws -> Void) throws -> PreparedStudioBank? {
        guard StudioSoundID.isValid(id), residentFrames > 0, !zones.isEmpty else { throw SampleError.invalid }
        var pcm: UnsafeMutablePointer<Int16>?
        let made = zones.withUnsafeBufferPointer { table in
            lg_sample_alloc_v3(Int32(rate), table.baseAddress, Int32(table.count), Int32(residentFrames), flags, &pcm)
        }
        guard let handle = made else { return nil }
        guard let pcm else { lg_sample_release(handle); throw SampleError.invalid }
        let channels = flags & Int32(LG_V3_STEREO) != 0 ? 2 : 1
        do { try fill(UnsafeMutableBufferPointer(start: pcm, count: residentFrames * channels)) } catch { lg_sample_release(handle); throw error }
        guard lg_sample_seal(handle) == 1,
              let bank = adopting(handle, id: id, frameCount: residentFrames, layerCount: layerCount, tier: tier, kitPads: kitPads) else {
            lg_sample_release(handle)
            throw SampleError.invalid
        }
        return bank
    }

    /// PCM and tables the bank keeps in memory, for the instrument memory budget.
    var memoryBytes: Int64 { lg_sample_bytes(pointer) }
}
