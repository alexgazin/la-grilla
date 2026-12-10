import Foundation

// MARK: - 59 · Sound packs: catalog, states, sources (architect A8)
//
// A pack is a complete library (every note, layer, round robin and release) downloaded on demand,
// checked file by file with SHA-256 and decoded once into an Int16 cache the kernel streams.
//
// Transport (owner's decision, 2 December 2026): there is no paid Apple Developer account yet, so
// builds download from our own server with `URLSessionPackSource`: a background URLSession at
// `PackSourceChoice.defaultBaseURL` (the Info.plist key `GrillaPackBaseURL`), `packs.json` first,
// then each pack file. The server (Railway) answers `Range` (206, so background downloads resume),
// sends an `ETag`, and `<file>?hash` returns the file's sha256 as plain hex; the app still verifies
// every file against `packs.json` itself. Anonymous HTTPS, no ATS exception. Apple-hosted
// Background Assets come later behind `GRILLA_ASSET_PACKS`; `LocalFolderPackSource` serves tests.
// UI tests never touch the network (`--pack-source=none` by default).
//
// What the server holds (group B, docs/SOUND_LIBRARY.md):
//
//     packs.json             PackCatalog (`LGPACKS`): every pack with its archive's size and sha256,
//                            the sha256 of its pack.json, sizes, instruments, licences and credits
//     <id>-v<version>.tar    one uncompressed ustar archive per pack: pack.json first (PackManifest,
//                            `LGPACK`: every file with its size and sha256), then per instrument
//                            <instrument>.m4a (AAC) and <instrument>.json (an `LGS3` zone table,
//                            PackZoneTable), then LICENSES/
//
// The installer checks the whole archive first, then unpacks it, then pack.json against the
// catalog, then every file against pack.json, and only then decodes (PackInstaller.swift).
//
// Group P owns this file.

/// One instrument of a pack as `packs.json` lists it (sizes and layout for the detail screen).
public struct PackInstrumentInfo: Codable, Equatable, Sendable {
    public var id: String
    public var layers: Int?
    public var roundRobin: Int?
    public var zones: Int?
    public var releaseZones: Int?
    public var channels: Int?
    public var rate: Int?
    public var installBytes: Int64?
    public init(id: String, layers: Int? = nil, roundRobin: Int? = nil, zones: Int? = nil, releaseZones: Int? = nil, channels: Int? = nil,
                rate: Int? = nil, installBytes: Int64? = nil) {
        self.id = id; self.layers = layers; self.roundRobin = roundRobin; self.zones = zones; self.releaseZones = releaseZones
        self.channels = channels; self.rate = rate; self.installBytes = installBytes
    }
}

/// A pack this build knows: an entry of `packs.json` (group B's `LGPACKS` catalog, the same file on
/// the server and in `Resources/Instruments/packs.json`).
public struct SoundPack: Codable, Equatable, Sendable, Identifiable {
    /// "pianos-full", "kit-studio-full", …
    public let id: String
    public let version: Int
    /// `Instruments.strings` key of the pack's name (`pack.<id>`); `titles` usually answers first.
    public let titleKey: String
    /// Catalog ids inside.
    public let instruments: [String]
    /// The archive's size (the download) and the decoded size on the iPhone, shown together.
    public let downloadBytes: Int64
    public let installBytes: Int64
    /// SHA-256 of the pack's `pack.json` (lowercase hex); empty trusts the archive's hash.
    public let manifestSha256: String
    public let minAppBuild: Int
    /// The pack's name by language ("en", "ru").
    public let titles: [String: String]
    /// `InstrumentFamily` raw value of the cover art; nil takes the first instrument's family.
    public let family: String?
    /// Group B's code, P01…P20.
    public let code: String?
    /// The archive: its file name next to `packs.json`, the full URL, and the sha256 of the whole
    /// file, checked first (BUILD59 docs/SOUND_LIBRARY.md: archive, then `pack.json`, then files).
    public let file: String?
    public let url: String?
    public let archiveSha256: String?
    /// "Versilian Community Sample Library, CC0 1.0" and the licence ids ("CC0-1.0").
    public let credits: [String]
    public let licences: [String]
    public let instrumentDetails: [PackInstrumentInfo]
    /// 60 · Voice 2.0 (group G): nil = instruments (as in 59); "model" = one model file (`ModelPacks`).
    public let kind: String?
    /// 60: what a model pack holds (engine, file, sha256, languages, licence); nil for instrument packs.
    public let model: ModelInfo?

    public init(id: String, version: Int, titleKey: String? = nil, instruments: [String], downloadBytes: Int64, installBytes: Int64,
                manifestSha256: String, minAppBuild: Int, title: String? = nil, family: String? = nil, source: String? = nil,
                license: String? = nil, code: String? = nil, file: String? = nil, url: String? = nil, archiveSha256: String? = nil,
                titles: [String: String] = [:], credits: [String]? = nil, licences: [String]? = nil, instrumentDetails: [PackInstrumentInfo] = [],
                kind: String? = nil, model: ModelInfo? = nil) {
        self.id = id; self.version = version; self.titleKey = titleKey ?? "pack." + id; self.instruments = instruments
        self.downloadBytes = downloadBytes; self.installBytes = installBytes; self.manifestSha256 = manifestSha256; self.minAppBuild = minAppBuild
        var names = titles
        if names["en"] == nil, let title { names["en"] = title }
        self.titles = names
        self.family = family; self.code = code; self.file = file; self.url = url; self.archiveSha256 = archiveSha256
        self.credits = credits ?? source.map { [$0] } ?? []
        self.licences = licences ?? license.map { [$0] } ?? []
        self.instrumentDetails = instrumentDetails
        self.kind = kind; self.model = model
    }

    private enum CodingKeys: String, CodingKey {
        case id, version, titleKey, instruments, downloadBytes, bytes, installBytes, manifestSha256, minAppBuild, title, family, code, file, url
        case sha256, credits, licences, kind, model
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var titles: [String: String] = [:]
        if let names = try? c.decodeIfPresent([String: String].self, forKey: .title) { titles = names }
        else if let name = try? c.decodeIfPresent(String.self, forKey: .title) { titles = ["en": name] }
        let details = try? c.decodeIfPresent([PackInstrumentInfo].self, forKey: .instruments)
        let ids = try details?.map(\.id) ?? c.decodeIfPresent([String].self, forKey: .instruments) ?? []
        let download = try c.decodeIfPresent(Int64.self, forKey: .downloadBytes) ?? c.decode(Int64.self, forKey: .bytes)
        self.init(id: try c.decode(String.self, forKey: .id), version: try c.decode(Int.self, forKey: .version),
                  titleKey: try c.decodeIfPresent(String.self, forKey: .titleKey), instruments: ids, downloadBytes: download,
                  installBytes: try c.decode(Int64.self, forKey: .installBytes),
                  manifestSha256: try c.decodeIfPresent(String.self, forKey: .manifestSha256) ?? "",
                  minAppBuild: try c.decodeIfPresent(Int.self, forKey: .minAppBuild) ?? 59, family: try c.decodeIfPresent(String.self, forKey: .family),
                  code: try c.decodeIfPresent(String.self, forKey: .code), file: try c.decodeIfPresent(String.self, forKey: .file),
                  url: try c.decodeIfPresent(String.self, forKey: .url), archiveSha256: try c.decodeIfPresent(String.self, forKey: .sha256),
                  titles: titles, credits: try c.decodeIfPresent([String].self, forKey: .credits),
                  licences: try c.decodeIfPresent([String].self, forKey: .licences), instrumentDetails: details ?? [],
                  kind: try c.decodeIfPresent(String.self, forKey: .kind), model: try c.decodeIfPresent(ModelInfo.self, forKey: .model))
    }

    /// Group B's keys (`bytes`, `sha256`, `title {en, ru}`, instrument objects).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(code, forKey: .code)
        try c.encode(version, forKey: .version)
        try c.encode(titles, forKey: .title)
        try c.encodeIfPresent(file, forKey: .file)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encode(downloadBytes, forKey: .bytes)
        try c.encodeIfPresent(archiveSha256, forKey: .sha256)
        try c.encode(manifestSha256, forKey: .manifestSha256)
        try c.encode(installBytes, forKey: .installBytes)
        try c.encode(minAppBuild, forKey: .minAppBuild)
        if instrumentDetails.isEmpty { try c.encode(instruments, forKey: .instruments) } else { try c.encode(instrumentDetails, forKey: .instruments) }
        try c.encode(licences, forKey: .licences)
        try c.encode(credits, forKey: .credits)
        try c.encodeIfPresent(kind, forKey: .kind)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(family, forKey: .family)
        if titleKey != "pack." + id { try c.encode(titleKey, forKey: .titleKey) }
    }

    /// The English name (`titles["en"]`).
    public var title: String? { titles["en"] }
    /// The name in `language` ("ru", "en"), else English.
    public func title(language: String) -> String? { titles[language] ?? titles["en"] }
    /// The first credit line ("Versilian Community Sample Library, CC0 1.0").
    public var source: String? { credits.first }
    public var license: String? { licences.first }

    /// Free space a download needs: the download, the install and 500 MB to spare.
    public var requiredFreeBytes: Int64 { downloadBytes + installBytes + Self.spareBytes }
    /// Free space an install needs once the download is already on the iPhone.
    public var requiredInstallBytes: Int64 { installBytes + Self.spareBytes }
    public static let spareBytes: Int64 = 500_000_000

    /// The pack's folder in the download area: "<id>/v<version>/".
    public var folder: String { "\(id)/v\(version)/" }

    /// The archive's file name ("pianos-full-v1.tar").
    public var archiveName: String { file ?? "\(id)-v\(version).tar" }

    /// The cover's family: `family`, else the first known instrument's.
    public var coverFamily: InstrumentFamily? {
        if let family, let value = InstrumentFamily(rawValue: family) { return value }
        return instruments.lazy.compactMap { InstrumentCatalog.entry($0)?.family }.first
    }
}

/// `packs.json` (group B's `LGPACKS` format): the packs the server offers, newest version of each.
public struct PackCatalog: Codable, Equatable, Sendable {
    public static let formatName = "LGPACKS"
    public var formatVersion: Int
    public var baseURL: String?
    public var minAppBuild: Int?
    public var packs: [SoundPack]

    public init(formatVersion: Int = 1, baseURL: String? = nil, minAppBuild: Int? = 59, packs: [SoundPack]) {
        self.formatVersion = formatVersion; self.baseURL = baseURL; self.minAppBuild = minAppBuild; self.packs = packs
    }

    private enum CodingKeys: String, CodingKey { case format, formatVersion, baseURL, container, minAppBuild, packs, totals }
    private struct Totals: Codable { var packs: Int; var bytes: Int64; var installBytes: Int64 }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let name = try? c.decodeIfPresent(String.self, forKey: .format), name != Self.formatName { throw PackInstallError.badManifest("packs.json") }
        if let container = try c.decodeIfPresent(String.self, forKey: .container), container != "tar" { throw PackInstallError.badManifest("packs.json") }
        self.init(formatVersion: try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1, baseURL: try c.decodeIfPresent(String.self, forKey: .baseURL),
                  minAppBuild: try c.decodeIfPresent(Int.self, forKey: .minAppBuild), packs: try c.decode([SoundPack].self, forKey: .packs))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.formatName, forKey: .format)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encodeIfPresent(baseURL, forKey: .baseURL)
        try c.encode("tar", forKey: .container)
        try c.encodeIfPresent(minAppBuild, forKey: .minAppBuild)
        try c.encode(packs, forKey: .packs)
        try c.encode(Totals(packs: packs.count, bytes: packs.reduce(0) { $0 + $1.downloadBytes }, installBytes: packs.reduce(0) { $0 + $1.installBytes }),
                     forKey: .totals)
    }

    /// Decodes and checks `packs.json`. Packs with a bad id, numbers or hashes are dropped (a newer
    /// server never breaks an older app); a malformed file throws.
    public static func decode(_ data: Data) throws -> PackCatalog {
        var catalog = try JSONDecoder().decode(PackCatalog.self, from: data)
        var seen = Set<String>()
        catalog.packs = catalog.packs.filter { pack in
            guard PackCatalog.isValid(pack), !seen.contains(pack.id) else { return false }
            seen.insert(pack.id); return true
        }
        return catalog
    }

    public static func isValid(_ pack: SoundPack) -> Bool {
        StudioSoundID.isValid(pack.id) && !pack.id.hasPrefix(".") && pack.version >= 1 && pack.downloadBytes >= 0 && pack.installBytes >= 0
            && (pack.manifestSha256.isEmpty || PackSHA256.isHex(pack.manifestSha256))
            && (pack.archiveSha256.map(PackSHA256.isHex) ?? true) && (pack.file.map(PackManifest.isSafe) ?? true)
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

/// Why a queued download waits for the network.
public enum NetworkWait: String, Codable, CaseIterable, Sendable {
    case offline, cellular, constrained
}

/// Why a download or install failed. The designer's copy names each one.
public enum PackFailure: String, Codable, CaseIterable, Sendable {
    case network, timeout, integrity, storage, unavailable, appUpdateRequired, unknown

    /// The musician can try again (everything but "needs a newer La Grilla").
    public var retryable: Bool { self != .appUpdateRequired }

    /// The app tries again on its own, with backoff, while it is open.
    public var retriesAutomatically: Bool {
        switch self {
        case .network, .timeout, .integrity, .unavailable, .unknown: true
        case .storage, .appUpdateRequired: false
        }
    }

    /// Automatic attempts before only the Retry button is left: a damaged file on the server would
    /// otherwise download forever.
    public var automaticAttempts: Int { self == .integrity ? 2 : 8 }
}

/// Cellular downloads (Settings › Sound packs): ask for packs over 200 MB (default), Wi-Fi only,
/// or allow.
public enum CellularPolicy: String, Codable, CaseIterable, Sendable {
    case askForLarge, wifiOnly, allow
    public static let largePackBytes: Int64 = 200_000_000
    public static let key = "packs.cellular-policy"

    /// `Localizable.strings` key of the option.
    public var titleKey: String {
        switch self {
        case .askForLarge: "Ask for large packs"
        case .wifiOnly: "Wi-Fi only"
        case .allow: "Allow"
        }
    }

    public static func load(from defaults: UserDefaults) -> CellularPolicy {
        defaults.string(forKey: key).flatMap(CellularPolicy.init(rawValue:)) ?? .askForLarge
    }

    public func save(to defaults: UserDefaults) { defaults.set(rawValue, forKey: Self.key) }
}

/// One pack's state. `PackMachine` is its only owner.
public enum PackState: Equatable, Sendable {
    case available
    case waitingForNetwork(reason: NetworkWait)
    case needsStorage(bytes: Int64)
    case queued
    case downloading(fraction: Double)
    /// `byUser` false: the system paused it (it resumes on its own).
    case paused(byUser: Bool)
    case verifying(fraction: Double)
    /// `done` of `total` instruments decoded.
    case installing(done: Int, total: Int)
    case installed(version: Int)
    case updateAvailable(installed: Int, latest: Int)
    case damaged
    case failed(PackFailure, retryable: Bool)
    case removing

    /// A transfer, check or install is under way (one pack at a time downloads).
    public var isActive: Bool {
        switch self {
        case .queued, .downloading, .verifying, .installing, .removing: true
        default: false
        }
    }

    /// The instruments of the pack play their full version.
    public var isPlayable: Bool {
        switch self {
        case .installed, .updateAvailable: true
        default: false
        }
    }

    /// The pack holds the one download slot: transferring, or paused by the system (it resumes
    /// on its own). A pack the musician paused gives the slot to the next one in the queue.
    public var holdsDownloadSlot: Bool {
        switch self {
        case .downloading, .paused(byUser: false): true
        default: false
        }
    }

    /// In the "Downloading" section: waiting, queued, transferring, checking or installing.
    public var isInProgress: Bool {
        switch self {
        case .waitingForNetwork, .needsStorage, .queued, .downloading, .paused, .verifying, .installing: true
        default: false
        }
    }

    /// A Cancel is meaningful: something was started and can be stopped.
    public var isCancellable: Bool {
        switch self {
        case .waitingForNetwork, .needsStorage, .queued, .downloading, .paused, .verifying, .installing: true
        case .failed: true
        default: false
        }
    }
}

/// A pack as the transport lists it.
public struct RemotePack: Codable, Equatable, Sendable {
    public var id: String
    public var version: Int
    public var downloadBytes: Int64
    public init(id: String, version: Int, downloadBytes: Int64) { self.id = id; self.version = version; self.downloadBytes = downloadBytes }
}

/// A downloaded pack: its archive not yet unpacked (`archive`), or its files by their path inside
/// the pack ("pack.json", "<id>.m4a", "<id>.json", "LICENSES/<collection>.txt").
public struct PackFiles: Equatable, Sendable {
    /// The key of the downloaded archive in `files` until the installer unpacks it.
    public static let archiveKey = "<archive>"
    public var root: URL
    public var files: [String: URL]
    public init(root: URL, files: [String: URL]) { self.root = root; self.files = files }

    /// A downloaded archive in `root` (the folder it is unpacked into).
    public init(root: URL, archive: URL) { self.init(root: root, files: [Self.archiveKey: archive]) }

    /// Every file of `manifest` (plus `pack.json` and the licence texts) under `root`.
    public init(root: URL, manifest: PackManifest) {
        var files = [PackManifest.fileName: root.appendingPathComponent(PackManifest.fileName)]
        for entry in manifest.files { files[entry.path] = root.appendingPathComponent(entry.path) }
        for licence in manifest.licences { files[licence.file] = root.appendingPathComponent(licence.file) }
        self.init(root: root, files: files)
    }

    public var archive: URL? { files[Self.archiveKey] }

    /// What a pack's download folder holds: its unpacked files (every file `pack.json` lists is
    /// there), else its archive (a transport moves it there only once complete; the installer
    /// checks its sha256 first); `.unavailable` otherwise.
    public static func downloaded(_ pack: SoundPack, in folder: URL) throws -> PackFiles {
        if let data = try? Data(contentsOf: folder.appendingPathComponent(PackManifest.fileName)), let manifest = try? PackManifest.decode(data) {
            let files = PackFiles(root: folder, manifest: manifest)
            if files.files.values.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) { return files }
        }
        let archive = folder.appendingPathComponent(pack.archiveName)
        guard (try? archive.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { throw PackSourceError(.unavailable) }
        return PackFiles(root: folder, archive: archive)
    }
}

/// Progress of one transfer.
public enum PackTransfer: Equatable, Sendable {
    case began
    case progress(Double)
    case paused
    case finished(PackFiles)
}

/// A transfer the transport still knows after a relaunch.
public enum PackPending: Equatable, Sendable {
    case none
    /// A background transfer is still running (URLSession keeps it across launches).
    case transferring(fraction: Double)
    /// Paused with resume data on disk.
    case paused(fraction: Double)
    /// Every file is on the iPhone; it needs checking and installing.
    case finished
}

/// A transport failure with the reason the designer's copy names.
public struct PackSourceError: Error, Equatable, Sendable {
    public var failure: PackFailure
    public init(_ failure: PackFailure) { self.failure = failure }
}

/// A transport: our server (URLSession), Apple-hosted Background Assets, or a local folder.
public protocol PackSource: Sendable {
    /// URLSession: yes (resume data). Apple: no (cancel and restart).
    var supportsPause: Bool { get }
    /// URLSession: the app decides (`allowsExpensiveNetworkAccess`). Apple: the system does.
    var controlsCellular: Bool { get }
    /// The packs on offer (`packs.json`, or Apple's list with our metadata).
    func catalog() async throws -> [SoundPack]
    func remotePacks() async throws -> [RemotePack]
    func localVersion(_ id: String) async -> Int?
    func download(_ id: String) -> AsyncThrowingStream<PackTransfer, Error>
    func pause(_ id: String) async
    func cancel(_ id: String) async
    /// Deletes the transport's copy (download folder, resume data, Apple's asset pack). The
    /// installed cache is the installer's.
    func remove(_ id: String) async throws
    func files(_ id: String) throws -> PackFiles
    /// What survived a relaunch.
    func pending(_ id: String) async -> PackPending
    /// The musician allowed (or not) this download over cellular or in Low Data Mode.
    func setCellularAllowed(_ allowed: Bool, for id: String)
}

public extension PackSource {
    func remotePacks() async throws -> [RemotePack] {
        try await catalog().map { RemotePack(id: $0.id, version: $0.version, downloadBytes: $0.downloadBytes) }
    }
    func pending(_ id: String) async -> PackPending { .none }
    func setCellularAllowed(_ allowed: Bool, for id: String) {}
}

/// What happens to a pack: the musician's actions, the transport's reports, the installer's results
/// and the launch check.
public enum PackEvent: Equatable, Sendable {
    case download, pause, resume, cancel, remove, repair, useCellular
    case transfer(PackTransfer)
    case transferFailed(PackFailure)
    /// A cancel that did not land (Apple, iOS 26.0–26.3): the transfer goes on.
    case cancelFailed
    case verified(fraction: Double)
    case verifyFailed
    case installed(done: Int, total: Int)
    case installFailed(PackFailure)
    case removed
    case networkChanged
    case storageChanged
    case reconciled(installedVersion: Int?, healthy: Bool)
    case latestVersion(Int)
    /// The backoff after a failure ran out (the app is open): try again.
    case autoRetry
    /// Launch: every file of a download is on the iPhone but it was never installed.
    case foundDownload
    /// Launch: a download paused with resume data.
    case resumable(fraction: Double)
    /// 65 · Launch, back in the app: an update that fixes how an instrument plays
    /// (`InstrumentResolver.fixes`) starts on its own when nothing stands in the way.
    case autoUpdate
}

/// What the app must do after an event (the machine itself does no I/O).
public enum PackEffect: Equatable, Sendable {
    case startDownload(String)
    case pauseDownload(String)
    /// Stops the transfer and drops its partial data.
    case cancelDownload(String)
    case verify(String)
    case install(String)
    /// Deletes the installed cache (every version) and the install staging; the transport copy
    /// is `discardDownload`'s.
    case deleteFiles(String)
    /// Deletes the transport's copy and the install staging; an installed cache stays.
    case discardDownload(String)
    case retry(String, afterSeconds: Double)
    /// Resubmit the open song so the resolver picks the new tier at the next bar.
    case resolveInstruments
    case askCellular(String, bytes: Int64)
    case notifyReady(String)
}

/// The facts a transition reads.
public struct PackContext: Equatable, Sendable {
    public var freeBytes: Int64
    public var online: Bool
    public var expensive: Bool
    public var constrained: Bool
    public var cellular: CellularPolicy
    public var sourceSupportsPause: Bool
    public var appBuild: Int
    public init(freeBytes: Int64, online: Bool = true, expensive: Bool = false, constrained: Bool = false,
                cellular: CellularPolicy = .askForLarge, sourceSupportsPause: Bool = true, appBuild: Int = 59) {
        self.freeBytes = freeBytes; self.online = online; self.expensive = expensive; self.constrained = constrained
        self.cellular = cellular; self.sourceSupportsPause = sourceSupportsPause; self.appBuild = appBuild
    }
}

/// The pure state machine: (state, event, context) → (state, effects). Tested on Linux.
///
/// One pack downloads at a time (`holdsDownloadSlot`); the rest wait in `queue`, first in first
/// out. An update downloads beside the installed version, which keeps playing until the new one
/// is installed; a cancel or failure goes back to "update available". Failures retry on their own
/// with exponential backoff (30 s, doubling, at most 10 min), a limited number of times.
public struct PackMachine: Equatable, Sendable {
    public private(set) var states: [String: PackState]
    /// Queued packs, next first.
    public private(set) var queue: [String] = []
    /// The last download fraction of each pack (kept while paused, for "Paused · 42%").
    public private(set) var fractions: [String: Double] = [:]
    /// Healthy installed versions: what plays, also while an update downloads.
    public private(set) var installedVersions: [String: Int] = [:]
    /// Failed attempts since the last success, for the backoff.
    public private(set) var attempts: [String: Int] = [:]
    /// Downloads that passed the check: a failed or interrupted install resumes without
    /// downloading again.
    public private(set) var verifiedDownloads: Set<String> = []
    /// Packs the musician allowed over cellular or in Low Data Mode (until they finish).
    public private(set) var cellularApproved: Set<String> = []
    /// The newest version the server lists, when it is newer than the pack passed in.
    public private(set) var latest: [String: Int] = [:]
    /// Packs whose transfer was just cancelled: only they can report a cancel that did not land.
    public private(set) var cancelling: Set<String> = []
    /// 65 · Updates the musician cancelled, by pack: the version they turned down. `autoUpdate`
    /// leaves that version alone (the Update button still downloads it); the app keeps the list.
    public private(set) var declinedUpdates: [String: Int] = [:]

    public init(states: [String: PackState] = [:]) {
        self.states = states
        for (id, state) in states {
            switch state {
            case .installed(let version), .updateAvailable(installed: let version, latest: _): installedVersions[id] = version
            default: break
            }
            if state == .queued { queue.append(id) }
        }
        queue.sort()
    }

    public func state(of pack: String) -> PackState { states[pack] ?? .available }

    /// 65 · The updates turned down before this launch (`declinedUpdates`, as the app saved it).
    public mutating func remember(declined: [String: Int]) {
        declinedUpdates.merge(declined) { max($0, $1) }
    }

    /// The fraction downloaded so far (the last progress, kept while paused).
    public func fraction(of pack: String) -> Double { fractions[pack] ?? 0 }

    /// Seconds until the next automatic retry of a failed pack; nil when only the Retry button is left.
    public func retryDelay(of pack: String) -> Double? {
        guard case .failed(let failure, retryable: true) = state(of: pack), failure.retriesAutomatically else { return nil }
        let attempt = attempts[pack] ?? 1
        return attempt <= failure.automaticAttempts ? Self.backoff(attempt: attempt) : nil
    }

    /// 30 s, 60 s, 120 s … at most 10 minutes.
    public static func backoff(attempt: Int) -> Double {
        let exponent = Double(max(0, min(attempt - 1, 10)))
        return min(600, 30 * pow(2, exponent))
    }

    /// The position in the download queue (0 = next), nil when not queued.
    public func queuePosition(of pack: String) -> Int? { queue.firstIndex(of: pack) }

    /// What the resolver may play, for group C's `InstrumentAvailabilitySource`: every catalog
    /// pack's state and download size through `InstrumentAvailability(states:downloadBytes:streaming:)`,
    /// plus the installed version of a pack whose update is downloading, installing or failed: it
    /// keeps playing until the new version is installed (A8).
    public func instrumentAvailability(for packs: [SoundPack], streaming: Bool) -> InstrumentAvailability {
        var states: [String: PackState] = [:], bytes: [String: Int64] = [:]
        for pack in packs {
            states[pack.id] = state(of: pack.id)
            bytes[pack.id] = pack.downloadBytes
        }
        var result = InstrumentAvailability(states: states, downloadBytes: bytes, streaming: streaming)
        for (id, version) in availability(streaming: streaming).installedPacks where result.installedPacks[id] == nil {
            result.installedPacks[id] = version
        }
        return result
    }

    /// Healthy installed packs only (an update in progress keeps the old version; a damaged or
    /// removing pack plays core).
    public func availability(streaming: Bool) -> InstrumentAvailability {
        var packs: [String: Int] = [:]
        for (id, version) in installedVersions {
            switch state(of: id) {
            case .damaged, .removing: continue
            default: packs[id] = version
            }
        }
        return InstrumentAvailability(installedPacks: packs, streaming: streaming)
    }

    /// One transition. Effects for other packs (the next queued download) can follow.
    public mutating func send(_ event: PackEvent, to pack: SoundPack, context: PackContext) -> [PackEffect] {
        let before = availability(streaming: true)
        var effects = transition(event, pack: pack, context: context)
        effects += promote()
        if availability(streaming: true) != before, !effects.contains(.resolveInstruments) { effects.append(.resolveInstruments) }
        return effects
    }

    // MARK: Transitions

    private mutating func transition(_ event: PackEvent, pack: SoundPack, context: PackContext) -> [PackEffect] {
        switch event {
        case .download: return userDownload(pack, context: context)
        case .autoRetry:
            guard case .failed = state(of: pack.id) else { return [] }
            return request(pack, context: context)
        case .repair: return repair(pack, context: context)
        case .useCellular: return useCellular(pack, context: context)
        case .pause: return pause(pack, context: context)
        case .resume: return resume(pack)
        case .cancel: return cancel(pack)
        case .remove: return remove(pack)
        case .removed: return removed(pack)
        case .transfer(let transfer): return self.transfer(transfer, pack: pack)
        case .transferFailed(let failure):
            // A failure after the musician paused is the pause itself (Apple cancels).
            guard state(of: pack.id).isTransferring, state(of: pack.id) != .paused(byUser: true) else { return [] }
            return fail(failure, pack: pack, context: context)
        case .cancelFailed: return cancelFailed(pack, context: context)
        case .verified(let fraction): return verified(fraction, pack: pack)
        case .verifyFailed:
            guard case .verifying = state(of: pack.id) else { return [] }
            return fail(.integrity, pack: pack, context: context)
        case .installed(let done, let total): return installed(done: done, total: total, pack: pack)
        case .installFailed(let failure):
            guard case .installing = state(of: pack.id) else { return [] }
            return fail(failure, pack: pack, context: context)
        case .networkChanged: return networkChanged(pack, context: context)
        case .storageChanged:
            guard case .needsStorage = state(of: pack.id) else { return [] }
            return request(pack, context: context)
        case .reconciled(let version, let healthy): return reconciled(version, healthy: healthy, pack: pack)
        case .latestVersion(let version): return latestVersion(version, pack: pack)
        case .foundDownload: return foundDownload(pack)
        case .resumable(let fraction): return resumable(fraction, pack: pack)
        case .autoUpdate: return autoUpdate(pack, context: context)
        }
    }

    /// 65 · A fixed pack reaches the musician without a button, within the same limits as their own
    /// downloads but never asking: only an update that fixes an instrument they have
    /// (`InstrumentResolver.fixes`), not one they cancelled, never over cellular unless they allow
    /// cellular downloads, never in Low Data Mode, and only with room for it. Otherwise the pack stays
    /// "Update", its old version keeps playing what it plays right and the fixed instruments play
    /// their core.
    private mutating func autoUpdate(_ pack: SoundPack, context: PackContext) -> [PackEffect] {
        guard case .updateAvailable(let installed, let latest) = state(of: pack.id), InstrumentResolver.fixes(pack, installed: installed, latest: latest),
              (declinedUpdates[pack.id] ?? 0) < latest, pack.minAppBuild <= context.appBuild,
              context.freeBytes >= (verifiedDownloads.contains(pack.id) ? pack.requiredInstallBytes : pack.requiredFreeBytes),
              context.online, !context.constrained, !context.expensive || context.cellular == .allow else { return [] }
        return request(pack, context: context)
    }

    /// Download, Update, Retry and "Check again": only from a resting state.
    private mutating func userDownload(_ pack: SoundPack, context: PackContext) -> [PackEffect] {
        switch state(of: pack.id) {
        case .available, .failed, .damaged, .updateAvailable, .needsStorage, .waitingForNetwork:
            if case .failed = state(of: pack.id) { attempts[pack.id] = 0 }
            return request(pack, context: context)
        case .installed(let version) where pack.version > version: return request(pack, context: context)
        default: return []
        }
    }

    /// The A8 checks in order: app build, free space, network; then the queue.
    private mutating func request(_ pack: SoundPack, context: PackContext) -> [PackEffect] {
        let id = pack.id
        guard pack.minAppBuild <= context.appBuild else {
            states[id] = .failed(.appUpdateRequired, retryable: false); return []
        }
        if verifiedDownloads.contains(id) {
            guard context.freeBytes >= pack.requiredInstallBytes else {
                states[id] = .needsStorage(bytes: pack.requiredInstallBytes - context.freeBytes); return []
            }
            states[id] = .installing(done: 0, total: max(1, pack.instruments.count))
            return [.install(id)]
        }
        guard context.freeBytes >= pack.requiredFreeBytes else {
            states[id] = .needsStorage(bytes: pack.requiredFreeBytes - context.freeBytes); return []
        }
        if let wait = networkWait(pack, context: context) {
            states[id] = .waitingForNetwork(reason: wait)
            if wait != .offline, context.cellular == .askForLarge { return [.askCellular(id, bytes: pack.downloadBytes)] }
            return []
        }
        enqueue(id)
        return []
    }

    /// Why the pack must wait for the network now, or nil to go ahead.
    private func networkWait(_ pack: SoundPack, context: PackContext) -> NetworkWait? {
        guard context.online else { return .offline }
        guard context.expensive || context.constrained, !cellularApproved.contains(pack.id) else { return nil }
        let reason: NetworkWait = context.expensive ? .cellular : .constrained
        switch context.cellular {
        case .allow: return nil
        case .wifiOnly: return reason
        case .askForLarge: return pack.downloadBytes > CellularPolicy.largePackBytes ? reason : nil
        }
    }

    private mutating func enqueue(_ id: String) {
        cancelling.remove(id)
        states[id] = .queued
        if !queue.contains(id) { queue.append(id) }
    }

    /// Starts the next queued pack when the download slot is free.
    private mutating func promote() -> [PackEffect] {
        queue.removeAll { states[$0] != .queued }
        guard !states.values.contains(where: \.holdsDownloadSlot), let next = queue.first else { return [] }
        queue.removeFirst()
        states[next] = .downloading(fraction: fractions[next] ?? 0)
        return [.startDownload(next)]
    }

    private mutating func repair(_ pack: SoundPack, context: PackContext) -> [PackEffect] {
        switch state(of: pack.id) {
        case .damaged, .failed: break
        default: return []
        }
        installedVersions[pack.id] = nil
        verifiedDownloads.remove(pack.id)
        attempts[pack.id] = 0
        states[pack.id] = .available
        return [.deleteFiles(pack.id)] + request(pack, context: context)
    }

    private mutating func useCellular(_ pack: SoundPack, context: PackContext) -> [PackEffect] {
        guard case .waitingForNetwork(let reason) = state(of: pack.id), reason != .offline else { return [] }
        cellularApproved.insert(pack.id)
        return request(pack, context: context)
    }

    private mutating func pause(_ pack: SoundPack, context: PackContext) -> [PackEffect] {
        let id = pack.id
        switch state(of: id) {
        case .downloading(let fraction):
            states[id] = .paused(byUser: true)
            fractions[id] = fraction
            guard context.sourceSupportsPause else {
                // Apple has no pause: cancel now, start over on Resume.
                fractions[id] = 0
                return [.cancelDownload(id)]
            }
            return [.pauseDownload(id)]
        case .paused(byUser: false):
            states[id] = .paused(byUser: true)
            return context.sourceSupportsPause ? [.pauseDownload(id)] : [.cancelDownload(id)]
        case .queued:
            states[id] = .paused(byUser: true)
            return []
        default: return []
        }
    }

    private mutating func resume(_ pack: SoundPack) -> [PackEffect] {
        guard case .paused = state(of: pack.id) else { return [] }
        enqueue(pack.id)
        return []
    }

    /// The installed version, if any, as a resting state for this catalog version.
    private func restingState(_ pack: SoundPack) -> PackState {
        guard let version = installedVersions[pack.id] else { return .available }
        let newest = max(pack.version, latest[pack.id] ?? 0)
        return newest > version ? .updateAvailable(installed: version, latest: newest) : .installed(version: version)
    }

    private mutating func cancel(_ pack: SoundPack) -> [PackEffect] {
        let id = pack.id, state = state(of: id)
        guard state.isCancellable else { return [] }
        var effects: [PackEffect] = []
        switch state {
        case .queued, .downloading, .paused, .waitingForNetwork: effects.append(.cancelDownload(id))
        default: break
        }
        effects.append(.discardDownload(id))
        clearTransfer(id)
        if state.holdsDownloadSlot { cancelling.insert(id) }
        states[id] = restingState(pack)
        // 65: a cancelled update is not started again on its own.
        if case .updateAvailable(_, let latest) = states[id] { declinedUpdates[id] = latest }
        return effects
    }

    private mutating func clearTransfer(_ id: String) {
        queue.removeAll { $0 == id }
        fractions[id] = nil
        attempts[id] = nil
        verifiedDownloads.remove(id)
        cellularApproved.remove(id)
    }

    private mutating func remove(_ pack: SoundPack) -> [PackEffect] {
        switch state(of: pack.id) {
        case .installed, .updateAvailable, .damaged: break
        case .failed where installedVersions[pack.id] != nil: break
        default: return []
        }
        states[pack.id] = .removing
        return [.resolveInstruments, .deleteFiles(pack.id)]
    }

    private mutating func removed(_ pack: SoundPack) -> [PackEffect] {
        guard state(of: pack.id) == .removing else { return [] }
        installedVersions[pack.id] = nil
        clearTransfer(pack.id)
        states[pack.id] = .available
        return []
    }

    private mutating func transfer(_ transfer: PackTransfer, pack: SoundPack) -> [PackEffect] {
        let id = pack.id, state = state(of: id)
        // A queued pack's transport may report early (after a relaunch); it only counts when the
        // slot is free, so there is never more than one download.
        let reporting = state.isTransferring && state != .paused(byUser: true)
            && (state != .queued || !states.values.contains(where: \.holdsDownloadSlot))
        switch transfer {
        case .began:
            guard reporting else { return [] }
            queue.removeAll { $0 == id }
            states[id] = .downloading(fraction: fractions[id] ?? 0)
        case .progress(let value):
            guard reporting else { return [] }
            queue.removeAll { $0 == id }
            let fraction = min(1, max(0, value))
            fractions[id] = fraction
            states[id] = .downloading(fraction: fraction)
        case .paused:
            guard case .downloading = state else { return [] }
            states[id] = .paused(byUser: false)
        case .finished:
            guard state.isTransferring else { return [] }
            queue.removeAll { $0 == id }
            fractions[id] = 1
            states[id] = .verifying(fraction: 0)
            return [.verify(id)]
        }
        return []
    }

    /// A failure: storage waits for space, the rest fail (and retry on their own while they may).
    private mutating func fail(_ failure: PackFailure, pack: SoundPack, context: PackContext) -> [PackEffect] {
        let id = pack.id
        queue.removeAll { $0 == id }
        if failure == .storage {
            let need = verifiedDownloads.contains(id) ? pack.requiredInstallBytes : pack.requiredFreeBytes
            states[id] = .needsStorage(bytes: max(1, need - context.freeBytes))
            return []
        }
        let attempt = (attempts[id] ?? 0) + 1
        attempts[id] = attempt
        var effects: [PackEffect] = []
        if failure == .integrity {
            verifiedDownloads.remove(id)
            fractions[id] = nil
            effects.append(.discardDownload(id))
        }
        states[id] = .failed(failure, retryable: failure.retryable)
        if failure.retriesAutomatically, attempt <= failure.automaticAttempts {
            effects.append(.retry(id, afterSeconds: Self.backoff(attempt: attempt)))
        }
        return effects
    }

    /// The cancelled transfer goes on. If the next pack already took the slot, it steps back to
    /// the front of the queue so there is still one download at a time.
    private mutating func cancelFailed(_ pack: SoundPack, context: PackContext) -> [PackEffect] {
        guard cancelling.remove(pack.id) != nil else { return [] }
        switch state(of: pack.id) {
        case .available, .updateAvailable: break
        default: return []
        }
        var effects: [PackEffect] = []
        for other in states.keys.sorted() where other != pack.id && state(of: other).holdsDownloadSlot {
            states[other] = .queued
            queue.removeAll { $0 == other }
            queue.insert(other, at: 0)
            if context.sourceSupportsPause { effects.append(.pauseDownload(other)) } else { fractions[other] = 0; effects.append(.cancelDownload(other)) }
        }
        states[pack.id] = .downloading(fraction: fractions[pack.id] ?? 0)
        return effects
    }

    private mutating func verified(_ fraction: Double, pack: SoundPack) -> [PackEffect] {
        guard case .verifying = state(of: pack.id) else { return [] }
        guard fraction >= 1 else {
            states[pack.id] = .verifying(fraction: max(0, fraction)); return []
        }
        verifiedDownloads.insert(pack.id)
        states[pack.id] = .installing(done: 0, total: max(1, pack.instruments.count))
        return [.install(pack.id)]
    }

    private mutating func installed(done: Int, total: Int, pack: SoundPack) -> [PackEffect] {
        guard case .installing = state(of: pack.id) else { return [] }
        guard done >= total else {
            states[pack.id] = .installing(done: max(0, done), total: max(1, total)); return []
        }
        installedVersions[pack.id] = pack.version
        clearTransfer(pack.id)
        states[pack.id] = restingState(pack)
        return [.discardDownload(pack.id), .resolveInstruments, .notifyReady(pack.id)]
    }

    private mutating func networkChanged(_ pack: SoundPack, context: PackContext) -> [PackEffect] {
        switch state(of: pack.id) {
        case .waitingForNetwork(let reason):
            guard let wait = networkWait(pack, context: context) else { return request(pack, context: context) }
            if wait != reason { states[pack.id] = .waitingForNetwork(reason: wait) }
            return []
        case .failed(let failure, retryable: true) where context.online && (failure == .network || failure == .timeout):
            return request(pack, context: context)
        // 65: on Wi-Fi again, a fixing update starts.
        case .updateAvailable: return autoUpdate(pack, context: context)
        default: return []
        }
    }

    private mutating func reconciled(_ version: Int?, healthy: Bool, pack: SoundPack) -> [PackEffect] {
        let id = pack.id, state = state(of: id)
        installedVersions[id] = healthy ? version : nil
        if state.isInProgress || state == .removing { return [] }
        if version != nil, !healthy {
            states[id] = .damaged
            return []
        }
        switch state {
        case .installed, .updateAvailable, .damaged, .available: states[id] = restingState(pack)
        case .failed where version != nil: states[id] = restingState(pack)
        default: break
        }
        return []
    }

    private mutating func latestVersion(_ version: Int, pack: SoundPack) -> [PackEffect] {
        latest[pack.id] = version
        switch state(of: pack.id) {
        case .installed, .updateAvailable: states[pack.id] = restingState(pack)
        default: break
        }
        return []
    }

    private mutating func foundDownload(_ pack: SoundPack) -> [PackEffect] {
        switch state(of: pack.id) {
        case .available, .updateAvailable, .failed, .needsStorage, .queued:
            queue.removeAll { $0 == pack.id }
            states[pack.id] = .verifying(fraction: 0)
            return [.verify(pack.id)]
        default: return []
        }
    }

    private mutating func resumable(_ fraction: Double, pack: SoundPack) -> [PackEffect] {
        switch state(of: pack.id) {
        case .available, .updateAvailable:
            fractions[pack.id] = min(1, max(0, fraction))
            states[pack.id] = .paused(byUser: true)
        default: break
        }
        return []
    }
}

private extension PackState {
    /// A transfer the transport may still report on.
    var isTransferring: Bool {
        switch self {
        case .queued, .downloading, .paused: true
        default: false
        }
    }
}

// MARK: - What the resolver and the browser read

/// The app's pack manager as the resolver (group C's `InstrumentAvailabilitySource`), the
/// instrument loader and the browser (group D) see it. `PackManager` (AudioRuntime) implements it;
/// changes post `Notification.Name.packAvailabilityChanged` and bump `availabilityRevision`.
@MainActor public protocol PackAvailabilityProviding: AnyObject, InstrumentAvailabilitySource {
    /// What plays now: `PackMachine.instrumentAvailability(for:streaming:)`. A requirement here so
    /// the old version of a pack being updated keeps playing through this protocol too.
    var instrumentAvailability: InstrumentAvailability { get }
    /// Bumps whenever `instrumentAvailability` changes (installed, removed, found damaged).
    var availabilityRevision: Int { get }
    /// The pack's state for badges ("Full · 42%", "Waiting for Wi-Fi", "Light · pack damaged").
    func packState(_ id: String) -> PackState
    /// The download fraction so far (also while paused).
    func packFraction(_ id: String) -> Double
    func pack(_ id: String) -> SoundPack?
    /// The installed cache of a full instrument (`PackRef.file` inside the installed pack); nil
    /// when the pack is not installed and healthy.
    func cacheURL(packID: String, file: String) -> URL?
    /// "Download full" from the browser, the song notice or Export.
    func download(packID: String)
    /// A cache from this pack did not open (`lg_pack_load` returned NULL): run the launch check
    /// again, which marks the pack damaged so songs fall back to core and the musician can repair.
    func reportUnreadable(packID: String)
}

public extension Notification.Name {
    /// Posted on the main actor when the installed packs change; resolve the open song again.
    static let packAvailabilityChanged = Notification.Name("grilla.packs.availability-changed")
}

/// Which packs a song needs for its full versions.
public enum SoundPackNeeds {
    /// Pack ids of the song's instruments that have a full version, in track order, once each.
    public static func packIDs(for project: Project) -> [String] {
        var ids: [String] = []
        for track in project.tracks {
            guard let pack = InstrumentCatalog.entry(track.studioSound)?.full?.packID, !ids.contains(pack) else { continue }
            ids.append(pack)
        }
        return ids
    }
}

// MARK: - Which transport this launch uses

/// The pack transport, from the launch arguments and the build. UI tests never reach the network.
public enum PackSourceChoice: Equatable, Sendable {
    /// No packs at all (UI tests by default): no tier notices, every instrument plays core.
    case none
    /// `URLSessionPackSource` at a base URL ending in "/": `packs.json` first, then the pack files.
    case url(String)
    /// `LocalFolderPackSource` over a folder laid out like the server (tests, `--pack-source=local:<path>`).
    case local(String)
    /// The generated fixture pack with scripted progress (designer: `fixture`, `fixture-pause`).
    case fixture(pausable: Bool)
    /// Apple-hosted Background Assets; only in builds with `GRILLA_ASSET_PACKS`.
    case apple

    /// Our pack server (Railway): `packs.json` and the pack files under this path.
    public static let defaultBaseURL = "https://packs-production-6306167c.up.railway.app/v1/"
    /// The pack list at the base URL.
    public static let catalogFile = "packs.json"
    /// Info.plist key the build setting `GRILLA_PACK_BASE_URL` fills.
    public static let infoKey = "GrillaPackBaseURL"

    /// `--pack-source=none|local:<path>|fixture|fixture-pause|url:<base>|apple`. Without it: `none`
    /// under `--uitesting`, else Apple with asset packs, else the URL source at `baseURL` (the
    /// Info.plist value) or the default. Under `--uitesting` a network source becomes `none`.
    public static func parse(arguments: [String], assetPacks: Bool = false, baseURL: String? = nil) -> PackSourceChoice {
        let testing = arguments.contains("--uitesting")
        let base = normalized(baseURL) ?? defaultBaseURL
        let network: PackSourceChoice = assetPacks ? .apple : .url(base)
        guard let value = Self.value(of: "--pack-source", in: arguments) else { return testing ? .none : network }
        let choice: PackSourceChoice
        switch value {
        case "none": choice = .none
        case "fixture": choice = .fixture(pausable: false)
        case "fixture-pause": choice = .fixture(pausable: true)
        case "apple": choice = assetPacks ? .apple : .url(base)
        case let path where path.hasPrefix("local:") && path.count > 6: choice = .local(String(path.dropFirst(6)))
        case let url where url.hasPrefix("url:"): choice = .url(normalized(String(url.dropFirst(4))) ?? base)
        default: choice = testing ? .none : network
        }
        if testing, choice.usesNetwork { return .none }
        return choice
    }

    public var usesNetwork: Bool {
        switch self {
        case .url, .apple: true
        case .none, .local, .fixture: false
        }
    }

    /// The value of `--name=value` or `--name value`.
    static func value(of name: String, in arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument.hasPrefix(name + "=") { return String(argument.dropFirst(name.count + 1)) }
            if argument == name, arguments.indices.contains(index + 1) { return arguments[index + 1] }
        }
        return nil
    }

    /// An https URL ending in "/", or nil (empty or unexpanded build settings fall back).
    static func normalized(_ url: String?) -> String? {
        guard let url = url?.trimmingCharacters(in: .whitespaces), url.hasPrefix("https://"), !url.contains("$(") else { return nil }
        return url.hasSuffix("/") ? url : url + "/"
    }
}

/// Scripted fixture behaviour for UI tests (`--pack-fixture=<name>`).
public enum PackFixtureScript: String, CaseIterable, Sendable {
    case failIntegrity = "fail-integrity", failNetwork = "fail-network", lowStorage = "low-storage", cellular, offline, update, damaged
    case allStates = "all-states", slow

    public static func parse(arguments: [String]) -> PackFixtureScript? {
        PackSourceChoice.value(of: "--pack-fixture", in: arguments).flatMap(Self.init(rawValue:))
    }
}
