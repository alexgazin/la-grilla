import Foundation

// MARK: - 59 · Which version of an instrument plays (architect A2)
//
// One id resolves full pack → core (in the IPA) → fallback. The project keeps only the id, so a song
// opened on another iPhone plays the light version and says so. Group C owns this file; step 0
// gives the types and the plain rule.

/// The version a track plays; recorded per track in `RenderReceipt.tiers`.
public enum InstrumentTier: String, CaseIterable, Codable, Sendable {
    /// The complete pack, streamed from disk.
    case full
    /// The light bank inside the app.
    case core
    /// Neither: the track's own sample, or the palette sound.
    case fallback
}

public struct InstrumentResolution: Equatable, Sendable {
    public var id: String
    public var tier: InstrumentTier
    /// The pack and its installed version when `tier == .full`.
    public var packID: String?
    public var packVersion: Int?
    public init(id: String, tier: InstrumentTier, packID: String? = nil, packVersion: Int? = nil) {
        self.id = id; self.tier = tier; self.packID = packID; self.packVersion = packVersion
    }
}

/// What this iPhone can play right now: installed, healthy packs and whether the kernel streams.
public struct InstrumentAvailability: Equatable, Sendable {
    /// Pack id → installed version (only packs that passed the launch check).
    public var installedPacks: [String: Int]
    /// The stream engine is configured and started (`lg_stream_start`).
    public var streaming: Bool
    public init(installedPacks: [String: Int] = [:], streaming: Bool = false) {
        self.installedPacks = installedPacks; self.streaming = streaming
    }
    /// No packs: every instrument plays its core version (UI tests, `--pack-source=none`).
    public static let coreOnly = InstrumentAvailability()
}

/// The memory guard for the full tier's resident heads (architect A3: 160 / 256 / 384 MB budgets and
/// 350 MB of headroom after a load).
public struct InstrumentMemory: Equatable, Sendable {
    public var budgetBytes: Int64
    public var usedBytes: Int64
    /// `os_proc_available_memory()` on the device; nil when unknown (tests).
    public var availableBytes: Int64?
    public static let headroomBytes: Int64 = 350_000_000
    public init(budgetBytes: Int64, usedBytes: Int64 = 0, availableBytes: Int64? = nil) {
        self.budgetBytes = budgetBytes; self.usedBytes = usedBytes; self.availableBytes = availableBytes
    }
    public static let unlimited = InstrumentMemory(budgetBytes: .max)

    /// The resident budget by device RAM (`ProcessInfo.physicalMemory`).
    public static func budget(physicalMemory: UInt64) -> Int64 {
        switch physicalMemory {
        case ..<5_000_000_000: 160_000_000
        case ..<7_000_000_000: 256_000_000
        default: 384_000_000
        }
    }

    public func allows(_ bytes: Int64) -> Bool {
        guard bytes <= budgetBytes - usedBytes else { return false }
        guard let availableBytes else { return true }
        return availableBytes - bytes >= Self.headroomBytes
    }
}

public enum InstrumentResolver {
    /// The tier `id` plays at. Nil for nil (the classic sound) or an id this build does not know (the
    /// track plays its fallback, as in 58).
    public static func resolve(_ id: String?, availability: InstrumentAvailability, memory: InstrumentMemory = .unlimited) -> InstrumentResolution? {
        guard let entry = InstrumentCatalog.entry(id) else { return nil }
        if let full = entry.full, availability.streaming, let version = availability.installedPacks[full.packID],
           memory.allows(Self.fullResidentBytes(full)) {
            return InstrumentResolution(id: entry.id, tier: .full, packID: full.packID, packVersion: version)
        }
        return InstrumentResolution(id: entry.id, tier: entry.core == nil ? .fallback : .core)
    }

    /// Step 0's estimate of a streamed instrument's resident memory (heads and short zones):
    /// 4 % of its install size, at least 2 MB. Group C refines it from the pack's zone table.
    public static func fullResidentBytes(_ full: PackRef) -> Int64 {
        max(2_000_000, full.installBytes / 25)
    }

    /// Every track's tier in a song, for the export notice and `RenderReceipt.tiers`.
    public static func tiers(_ project: Project, availability: InstrumentAvailability, memory: InstrumentMemory = .unlimited) -> [UUID: InstrumentTier] {
        var result: [UUID: InstrumentTier] = [:]
        for track in project.tracks {
            if let resolution = resolve(track.studioSound, availability: availability, memory: memory) { result[track.id] = resolution.tier }
        }
        return result
    }
}
