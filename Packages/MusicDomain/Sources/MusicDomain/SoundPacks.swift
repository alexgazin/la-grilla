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
// Group P owns this file; step 0 gives the types and the machine's signature.

/// A pack this build knows (from `packs.json` or the catalog).
public struct SoundPack: Codable, Equatable, Sendable, Identifiable {
    /// "keys-full", "drums-full", …: also the folder under `packs/` on every transport.
    public let id: String
    public let version: Int
    /// `Localizable.strings` key of the pack's name (`pack.<id>`).
    public let titleKey: String
    /// Catalog ids inside.
    public let instruments: [String]
    /// Compressed download and decoded size on the iPhone (shown together, both honest).
    public let downloadBytes: Int64
    public let installBytes: Int64
    /// SHA-256 of `pack.json` for the versions this build knows.
    public let manifestSha256: String
    public let minAppBuild: Int

    public init(id: String, version: Int, titleKey: String? = nil, instruments: [String], downloadBytes: Int64, installBytes: Int64,
                manifestSha256: String, minAppBuild: Int) {
        self.id = id; self.version = version; self.titleKey = titleKey ?? "pack." + id; self.instruments = instruments
        self.downloadBytes = downloadBytes; self.installBytes = installBytes; self.manifestSha256 = manifestSha256; self.minAppBuild = minAppBuild
    }

    /// Free space a download needs: the download, the install and 500 MB to spare.
    public var requiredFreeBytes: Int64 { downloadBytes + installBytes + 500_000_000 }
}

/// Why a queued download waits for the network.
public enum NetworkWait: String, Codable, CaseIterable, Sendable {
    case offline, cellular, constrained
}

/// Why a download or install failed. The designer's copy names each one.
public enum PackFailure: String, Codable, CaseIterable, Sendable {
    case network, timeout, integrity, storage, unavailable, appUpdateRequired, unknown
}

/// Cellular downloads (Settings › Sound packs): ask for packs over 200 MB (default), Wi-Fi only,
/// or allow.
public enum CellularPolicy: String, Codable, CaseIterable, Sendable {
    case askForLarge, wifiOnly, allow
    public static let largePackBytes: Int64 = 200_000_000
    public static let key = "packs.cellular-policy"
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
}

/// A pack as the transport lists it.
public struct RemotePack: Codable, Equatable, Sendable {
    public var id: String
    public var version: Int
    public var downloadBytes: Int64
    public init(id: String, version: Int, downloadBytes: Int64) { self.id = id; self.version = version; self.downloadBytes = downloadBytes }
}

/// A downloaded pack's files by their path inside the pack ("pack.json", "<id>.m4a", "<id>.json").
public struct PackFiles: Equatable, Sendable {
    public var root: URL
    public var files: [String: URL]
    public init(root: URL, files: [String: URL]) { self.root = root; self.files = files }
}

/// Progress of one transfer.
public enum PackTransfer: Equatable, Sendable {
    case began
    case progress(Double)
    case paused
    case finished(PackFiles)
}

/// A transport: our server (URLSession), Apple-hosted Background Assets, or a local folder.
public protocol PackSource: Sendable {
    /// URLSession: yes (resume data). Apple: no (cancel and restart).
    var supportsPause: Bool { get }
    /// URLSession: the app decides (`allowsExpensiveNetworkAccess`). Apple: the system does.
    var controlsCellular: Bool { get }
    func remotePacks() async throws -> [RemotePack]
    func localVersion(_ id: String) async -> Int?
    func download(_ id: String) -> AsyncThrowingStream<PackTransfer, Error>
    func pause(_ id: String) async
    func cancel(_ id: String) async
    func remove(_ id: String) async throws
    func files(_ id: String) throws -> PackFiles
}

/// What happens to a pack: the musician's actions, the transport's reports, the installer's results
/// and the launch check.
public enum PackEvent: Equatable, Sendable {
    case download, pause, resume, cancel, remove, repair, useCellular
    case transfer(PackTransfer)
    case transferFailed(PackFailure)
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
}

/// What the app must do after an event (the machine itself does no I/O).
public enum PackEffect: Equatable, Sendable {
    case startDownload(String)
    case pauseDownload(String)
    case cancelDownload(String)
    case verify(String)
    case install(String)
    case deleteFiles(String)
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

/// The pure state machine: (state, event, context) → (state, effects). Tested on Linux (group P).
public struct PackMachine: Equatable, Sendable {
    public private(set) var states: [String: PackState]
    public init(states: [String: PackState] = [:]) { self.states = states }

    public func state(of pack: String) -> PackState { states[pack] ?? .available }

    /// Step 0 stub: no transition yet, no effects. Group P implements the A8 table.
    public mutating func send(_ event: PackEvent, to pack: SoundPack, context: PackContext) -> [PackEffect] {
        _ = (event, pack, context)
        return []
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
