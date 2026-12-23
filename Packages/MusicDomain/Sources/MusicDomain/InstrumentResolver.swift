import Foundation

// MARK: - 59 · Which version of an instrument plays (architect A2)
//
// One id resolves full pack → core (in the IPA) → fallback. The project keeps only the id, so a song
// opened on another iPhone plays the light version and says so. Export never waits silently and
// never downgrades silently: `ExportTier` says which tracks would sound light and offers
// "Download full / Wait / Export now"; `RenderReceipt.tiers` records what each track played.
// Group C owns this file.

/// The version a track plays; recorded per track in `RenderReceipt.tiers`.
public enum InstrumentTier: String, CaseIterable, Codable, Sendable {
    /// The complete pack, streamed from disk.
    case full
    /// The light bank inside the app.
    case core
    /// Neither: the track's own sample, or the palette sound.
    case fallback

    /// `Localizable.strings` key of the short name ("Full", "Light", "Stand-in").
    public var titleKey: String { "tier." + rawValue }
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
    /// Every pack the source knows, by id, with its state (empty: no source, as under UI tests).
    public var packStates: [String: PackState]
    /// Download sizes by pack id (`SoundPack.downloadBytes`) for "Download full · 1.2 GB".
    public var downloadBytes: [String: Int64]

    public init(installedPacks: [String: Int] = [:], streaming: Bool = false, packStates: [String: PackState] = [:], downloadBytes: [String: Int64] = [:]) {
        self.installedPacks = installedPacks; self.streaming = streaming; self.packStates = packStates; self.downloadBytes = downloadBytes
    }

    /// From the pack machine's states: a pack is installed while it is playable (installed, or
    /// installed with an update waiting); damaged, removing or failed packs play their core.
    public init(states: [String: PackState], downloadBytes: [String: Int64] = [:], streaming: Bool) {
        var installed: [String: Int] = [:]
        for (id, state) in states {
            switch state {
            case .installed(let version): installed[id] = version
            case .updateAvailable(let version, _): installed[id] = version
            default: break
            }
        }
        self.init(installedPacks: installed, streaming: streaming, packStates: states, downloadBytes: downloadBytes)
    }

    /// 67 · The packs whose instruments play now (installed, and the stream engine running).
    public var playingPacks: Set<String> { streaming ? Set(installedPacks.keys) : [] }

    /// No packs: every instrument plays its core version (UI tests, `--pack-source=none`).
    public static let coreOnly = InstrumentAvailability()

    /// The pack's state, nil when no source knows it.
    public func state(of packID: String) -> PackState? { packStates[packID] }
}

/// Where the resolver learns what the packs can play. Group P's `PackManager` (and D's loader for
/// `streaming`) implement it; everything else takes the `InstrumentAvailability` value it makes, so
/// the domain stays testable on Linux.
@MainActor
public protocol InstrumentAvailabilitySource {
    /// Every pack the source knows, by id (`PackMachine.state(of:)`).
    var packStates: [String: PackState] { get }
    /// `SoundPack.downloadBytes` by pack id.
    var packDownloadBytes: [String: Int64] { get }
    /// True once the stream engine is configured and started.
    var streamsFromDisk: Bool { get }
    /// What this iPhone can play right now. A requirement (not only an extension method), so a
    /// source's own answer wins through `any InstrumentAvailabilitySource` too: `PackManager` keeps
    /// the installed version of a pack playing while its update downloads.
    var instrumentAvailability: InstrumentAvailability { get }
}

public extension InstrumentAvailabilitySource {
    /// The default: the pack states as they are (an updating pack plays its core meanwhile).
    var instrumentAvailability: InstrumentAvailability {
        InstrumentAvailability(states: packStates, downloadBytes: packDownloadBytes, streaming: streamsFromDisk)
    }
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
           !needsNewerTables(entry.id, installed: version), memory.allows(Self.fullResidentBytes(full)) {
            return InstrumentResolution(id: entry.id, tier: .full, packID: full.packID, packVersion: version)
        }
        return InstrumentResolution(id: entry.id, tier: entry.core == nil ? .fallback : .core)
    }

    /// 65 · The first pack version whose tables play an instrument right, where an older version
    /// plays it wrong: the archtop in `electric-guitars-full` v1 (its C4 takes sounded a semitone
    /// sharp; v2, build 64) and the hang in `world-full` v1 (bad takes, up to 33 cents out; v2, build
    /// 63). 84: every take was measured, and the packs that played wrong octaves and semitones, silent
    /// notes, two fifths of an instrument 10 cents out or some notes 20 to 70 are here with the version
    /// that ends it (docs/plan/BUILD73_FEEDBACK.md). The audio is the same and the tables are baked into
    /// the installed caches, so an older install plays the core (rebuilt with the fixed tables) until its
    /// update installs, and that update starts on its own (`PackEvent.autoUpdate`). Hand-kept: a new pack
    /// version (`build.py retune --packs` or `retable-packs`) that fixes how an instrument plays adds its id
    /// and the version it wrote. An instrument without a core stays out: its stand-in is another instrument.
    /// So does one that would lose more than it gains while the core stands in: the brush kit's core plays
    /// most drums 8 to 14 dB louder than the pack, and the pack's fault is a second, quieter bass drum in a
    /// third of the strokes; the plucked solo violin's core plays 16 dB louder up to medium strength, and no
    /// take of its pack is more than 21 cents out. The kit's update waits for the button; the violin's comes
    /// with the solo cello's, in the same pack.
    public static let tablesSince: [String: Int] = [
        "electric-clean": 6, "electric-muted": 6, "archtop-guitar": 2, "nylon-guitar-v2": 3,
        "bass-finger": 7, "bass-flatwound": 7, "bass-vintage": 7, "upright-pizz": 7, "upright-arco": 7,
        "cello-solo": 4, "clarinet": 4,
        "accordion": 4, "balafon": 3, "concert-marimba": 3, "glockenspiel": 3, "xylophone": 3,
        "timpani": 2, "kit-tabla": 2,
        "banjo": 5, "concert-harp": 5, "dan-tranh": 5, "didgeridoo": 5, "hang": 2, "kalimba": 5, "mbira": 5,
        "tex-wine-glasses": 2,
    ]

    /// 65 · The installed `version` of the instrument's pack is too old to play it right.
    public static func needsNewerTables(_ id: String, installed version: Int) -> Bool {
        version < tablesSince[id, default: 1]
    }

    /// 65 · Updating the pack from `installed` to `latest` fixes how one of its instruments plays.
    public static func fixes(_ pack: SoundPack, installed: Int, latest: Int) -> Bool {
        pack.instruments.contains { needsNewerTables($0, installed: installed) && !needsNewerTables($0, installed: latest) }
    }

    /// Head length the stream engine keeps in memory per zone (A4: 200 ms).
    public static let residentHeadSeconds = 0.2
    /// The full tier's rate (44.1/48 kHz); the estimate takes the higher.
    static let fullRate = 48_000.0

    /// A streamed instrument's resident memory: 200 ms of Int16 per zone (twice for stereo) plus an
    /// eighth for tables and short zones kept whole; without a zone count, 4 % of its install size.
    /// At least 2 MB.
    public static func fullResidentBytes(_ full: PackRef) -> Int64 {
        guard let zones = full.zoneCount, zones > 0 else { return max(2_000_000, full.installBytes / 25) }
        let channels: Double = full.stereo == true ? 2 : 1
        let heads = Double(zones) * residentHeadSeconds * fullRate * 2 * channels
        return max(2_000_000, Int64((heads * 1.125).rounded()))
    }

    /// Every catalog track's resolution in a song, by track id (classic tracks are absent).
    public static func resolutions(_ project: Project, availability: InstrumentAvailability, memory: InstrumentMemory = .unlimited) -> [UUID: InstrumentResolution] {
        var result: [UUID: InstrumentResolution] = [:]
        for track in project.tracks {
            if let resolution = resolve(track.studioSound, availability: availability, memory: memory) { result[track.id] = resolution }
        }
        return result
    }

    /// Every track's tier in a song, for the export notice and `RenderReceipt.tiers`.
    public static func tiers(_ project: Project, availability: InstrumentAvailability, memory: InstrumentMemory = .unlimited) -> [UUID: InstrumentTier] {
        resolutions(project, availability: availability, memory: memory).mapValues(\.tier)
    }

    /// What the song tells the musician about versions (the studio banner, the export notice).
    public static func notice(_ project: Project, availability: InstrumentAvailability, memory: InstrumentMemory = .unlimited) -> TierNotice {
        var notice = TierNotice()
        for track in project.tracks {
            guard let entry = InstrumentCatalog.entry(track.studioSound), entry.fits(track.role),
                  let resolution = resolve(entry.id, availability: availability, memory: memory) else { continue }
            notice.tiers[track.id] = resolution.tier
            // Only a pack the source knows and that is not playable yet is worth a word: a pack that
            // is installed but held back by memory or streaming cannot be helped by downloading.
            // 65: an installed version too old for the instrument is: its update brings the full version.
            guard resolution.tier != .full, let pack = entry.full, let state = availability.state(of: pack.packID) else { continue }
            let outdated = availability.installedPacks[pack.packID].map { needsNewerTables(entry.id, installed: $0) } ?? false
            guard !state.isPlayable || outdated else { continue }
            if resolution.tier == .core {
                notice.lightTracks.append(track.id)
                if !notice.lightInstruments.contains(entry.id) { notice.lightInstruments.append(entry.id) }
            } else {
                notice.standInTracks.append(track.id)
                if !notice.standInInstruments.contains(entry.id) { notice.standInInstruments.append(entry.id) }
            }
            if ExportTier.isUnderWay(state) {
                if !notice.packsInProgress.contains(pack.packID) { notice.packsInProgress.append(pack.packID) }
            } else if case .installed = state {
                // Installed and no newer version known (offline): nothing to download yet.
            } else if !notice.packsToDownload.contains(pack.packID) {
                notice.packsToDownload.append(pack.packID)
                notice.downloadBytes += availability.downloadBytes[pack.packID] ?? 0
            }
        }
        if !notice.packsInProgress.isEmpty { notice.progress = ExportTier.progress(notice.packsInProgress, availability: availability) }
        return notice
    }
}

/// The versions a song plays and what the musician can do about the light ones. Built by
/// `InstrumentResolver.notice` (studio banner 4.1) and `ExportTier.plan` (export 4.4).
public struct TierNotice: Equatable, Sendable {
    /// The tier of every track with a catalog instrument (what `RenderReceipt.tiers` records).
    public var tiers: [UUID: InstrumentTier] = [:]
    /// Tracks playing their light version while a full pack exists and is not installed.
    public var lightTracks: [UUID] = []
    /// Their instruments (catalog ids, in track order, once each): "Piano, Strings".
    public var lightInstruments: [String] = []
    /// Tracks whose instrument is only in a pack that is not installed: a similar built-in sound plays.
    public var standInTracks: [UUID] = []
    public var standInInstruments: [String] = []
    /// Packs to download (not installed, not under way), in track order.
    public var packsToDownload: [String] = []
    /// Their download size together.
    public var downloadBytes: Int64 = 0
    /// Packs queued, downloading, being checked or installed.
    public var packsInProgress: [String] = []
    /// 0…1 over `packsInProgress`; nil when none is under way.
    public var progress: Double?

    public init() {}

    /// Something to say: a track sounds light or plays a stand-in.
    public var isNeeded: Bool { !lightTracks.isEmpty || !standInTracks.isEmpty }
    /// "Download full · 1.2 GB".
    public var canDownload: Bool { !packsToDownload.isEmpty }
    /// "Export after download": only while a pack is downloading or installing (A2).
    public var canWait: Bool { !packsInProgress.isEmpty }
    /// Every instrument the notice names (light first, then stand-ins).
    public var instruments: [String] { lightInstruments + standInInstruments.filter { !lightInstruments.contains($0) } }
}

// MARK: - 59 · Export and the light versions (design 4.4)

public enum ExportTier {
    /// The three answers of the export notice.
    public enum Choice: String, CaseIterable, Sendable {
        case downloadFull, wait, exportNow
    }

    /// The export notice for a format: only audio formats (WAV, AAC, stems, video, DAW, ringtone)
    /// carry sound; MIDI, MusicXML and the project get no notice (`audio: false`). The tiers are
    /// filled either way for the receipt.
    public static func plan(_ project: Project, availability: InstrumentAvailability, memory: InstrumentMemory = .unlimited, audio: Bool = true) -> TierNotice {
        let notice = InstrumentResolver.notice(project, availability: availability, memory: memory)
        guard audio else {
            var quiet = TierNotice()
            quiet.tiers = notice.tiers
            return quiet
        }
        return notice
    }

    /// The buttons the notice offers, the default (`exportNow`, A2) last; only `exportNow` when
    /// nothing needs saying.
    public static func choices(_ notice: TierNotice) -> [Choice] {
        guard notice.isNeeded else { return [.exportNow] }
        return (notice.canDownload ? [Choice.downloadFull] : []) + (notice.canWait ? [Choice.wait] : []) + [.exportNow]
    }

    /// Export never waits silently: the default is "Export now".
    public static let defaultChoice = Choice.exportNow

    /// A transfer, check or install is under way: "Wait" makes sense.
    public static func isUnderWay(_ state: PackState) -> Bool {
        switch state {
        case .queued, .downloading, .verifying, .installing: true
        default: false
        }
    }

    /// One pack's way to playable, 0…1: download 80 %, check 10 %, install 10 %.
    public static func fraction(_ state: PackState?) -> Double {
        switch state {
        case .downloading(let value)?: 0.8 * clamp(value)
        case .verifying(let value)?: 0.8 + 0.1 * clamp(value)
        case .installing(let done, let total)?: 0.9 + 0.1 * (total > 0 ? clamp(Double(done) / Double(total)) : 0)
        case .installed?, .updateAvailable?: 1
        default: 0
        }
    }

    static func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }

    /// The packs' way together.
    public static func progress(_ packs: [String], availability: InstrumentAvailability) -> Double {
        guard !packs.isEmpty else { return 1 }
        return packs.map { fraction(availability.state(of: $0)) }.reduce(0, +) / Double(packs.count)
    }

    /// Where "Export after download" stands.
    public enum Wait: Equatable, Sendable {
        /// Keep waiting (the packs' way together, 0…1).
        case waiting(progress: Double)
        /// Every awaited pack plays: export now, at the best tier.
        case ready
        /// A pack stopped (failed, damaged, cancelled, out of space or paused by the musician): stop
        /// waiting and offer "Export now" again.
        case stopped(packs: [String])
    }

    /// The state of the wait for `packs` (the notice's `packsInProgress`, plus any download it started).
    public static func wait(for packs: [String], availability: InstrumentAvailability) -> Wait {
        let stopped = packs.filter { pack in
            switch availability.state(of: pack) {
            case .failed?, .damaged?, .available?, .needsStorage?, .removing?, nil: true
            case .paused(let byUser)?: byUser
            default: false
            }
        }
        if !stopped.isEmpty { return .stopped(packs: stopped) }
        if packs.allSatisfy({ availability.state(of: $0)?.isPlayable == true }) { return .ready }
        return .waiting(progress: progress(packs, availability: availability))
    }
}

public extension RenderReceipt {
    /// The receipt with the tiers the tracks played (track id → tier).
    func with(tiers: [UUID: InstrumentTier]) -> RenderReceipt {
        var copy = self
        copy.tiers = tiers
        return copy
    }
}
