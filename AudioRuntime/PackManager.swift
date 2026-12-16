import BackgroundTasks
import Foundation
import MusicDomain
import Network
import UIKit
import UserNotifications

/// 59 · Sound packs in the app (BUILD59_ARCHITECT §A8). `PackMachine` decides; this class does the
/// I/O its effects ask for: the transport (`URLSessionPackSource` by default, `LocalFolderPackSource`
/// for tests and fixtures, `AppleAssetPackSource` behind `GRILLA_ASSET_PACKS`), verify and install
/// (`PackInstaller`, off the main thread), retries with backoff, the network (NWPathMonitor:
/// online, `isExpensive`, `isConstrained`), free space, a background task to finish an install
/// (`com.alexgazin.LaGrilla.pack-install`), and the "ready" notice.
///
/// The resolver (group C, `InstrumentAvailabilitySource`) and the instrument library (group D,
/// `InstrumentPackActions`: `online`, `download`, `onChange`) read it; `InstrumentLibrary.makePacks`
/// is registered by `registerBackgroundTasks()`. Changes also bump `availabilityRevision` and post
/// `.packAvailabilityChanged`. `AudioController` sets `streaming` once the kernel streams; D's
/// library sets `beforeRemoving` (the open song moves to core banks before a pack's files go) and
/// opens full instruments through `cacheLocator`.
@MainActor @Observable
final class PackManager: PackAvailabilityProviding, InstrumentPackActions {
    static let installTaskID = "com.alexgazin.LaGrilla.pack-install"
    /// 65 · `PackMachine.declinedUpdates` across launches: a cancelled update stays the musician's to start.
    static let declinedUpdatesKey = "packs.declined-updates"
    static let shared = PackManager(launch: .current)
    /// This build for `SoundPack.minAppBuild`; at least 59, the build this code ships in.
    static let appBuild = max(59, Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0)
    /// The instruments inside the app (core library and the 58 recordings), for Settings › Storage.
    static let builtInBytes: Int64 = {
        guard let resources = Bundle.main.resourceURL else { return 0 }
        return ["Instruments", "FactoryInstruments"].reduce(Int64(0)) { $0 + StorageUsage.bytes(of: resources.appendingPathComponent($1)) }
    }()

    enum CatalogStatus: Equatable { case idle, loading, loaded, failed }
    struct CellularPrompt: Identifiable, Equatable {
        let packID: String
        let bytes: Int64
        let lowData: Bool
        var id: String { packID }
    }
    enum Notice: Equatable { case ready(String), cancelFailed }

    let choice: PackSourceChoice
    let fixture: PackFixtureScript?
    let layout: PackLayout?
    private let source: (any PackSource)?
    nonisolated private let installer: PackInstaller?

    private(set) var catalog: [SoundPack] = []
    /// 60: the server's speech-model packs (`kind: model`), read by `SpeechModelStore`.
    private(set) var modelCatalog: [SoundPack] = []
    private(set) var machine = PackMachine()
    private(set) var catalogStatus: CatalogStatus = .idle
    private(set) var online = true
    private(set) var expensive = false
    private(set) var constrained = false
    private(set) var freeBytes: Int64?
    /// What the installed packs take on this iPhone, in all and per pack.
    private(set) var installedBytes: Int64 = 0
    private(set) var installedSizes: [String: Int64] = [:]
    private(set) var availabilityRevision = 0
    private(set) var cellularPolicy: CellularPolicy
    /// The kernel streams from disk (`lg_stream_start` succeeded); without it full packs never play.
    private(set) var streaming = false
    var cellularPrompt: CellularPrompt?
    /// A pack the musician asked for that does not fit (the "Not enough space" dialog).
    var storagePrompt: String?
    var notice: Notice?
    /// Before a pack's files are deleted: resubmit the open song on core banks and wait until no
    /// snapshot uses the pack (group D). Without it the files go at once; POSIX keeps an open,
    /// unlinked cache readable, so a playing note never breaks.
    @ObservationIgnored var beforeRemoving: (@MainActor (String) async -> Void)?
    /// Group D's library: called after any change of a pack's state, the installed set or the network.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    @ObservationIgnored private var transfers: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var work: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var retries: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var chains: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var manifests: [String: PackManifest] = [:]
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var observing = false
    @ObservationIgnored private var backgroundTime: UIBackgroundTaskIdentifier = .invalid

    init(launch: Build59Launch) {
        choice = launch.packSource
        fixture = launch.packFixture
        cellularPolicy = CellularPolicy.load(from: .standard)
        let layout = try? PackLayout.applicationSupport(folder: launch.uiTesting ? "SoundPacks-uitest" : "SoundPacks")
        // UI tests start from nothing installed (the update and damaged fixtures install first).
        if launch.uiTesting, let layout { try? FileManager.default.removeItem(at: layout.root) }
        self.layout = layout
        var fixtureRoot: URL?
        if case .fixture = launch.packSource { fixtureRoot = Self.writeFixture(launch.packFixture) }
        let transport = Self.transport(launch.packSource, fixture: launch.packFixture, layout: layout, fixtureRoot: fixtureRoot)
        source = transport.source
        installer = transport.installer
        if !launch.uiTesting, let declined = UserDefaults.standard.dictionary(forKey: Self.declinedUpdatesKey) as? [String: Int] {
            machine.remember(declined: declined)
        }
    }

    /// Call once from `LaGrillaApp.init()` (before launch ends, as BackgroundTasks requires):
    /// registers the install task (`com.alexgazin.LaGrilla.pack-install`), registers this manager as
    /// the launch's pack source for group D (`InstrumentLibrary.makePacks`, which
    /// `attachLaunchPacks()` calls after bootstrap), reconnects the background session and runs the
    /// launch check. Under `--pack-source=none` it registers no source.
    static func registerBackgroundTasks() {
        // `@Sendable` on the main queue: the launch handler is not main-actor code, so Swift 6 never
        // checks its isolation at run time, whatever queue BackgroundTasks calls it on.
        _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: installTaskID, using: .main) { @Sendable task in
            let box = BackgroundTaskBox(task: task)
            Task { @MainActor in await PackManager.shared.runBackgroundInstall(box.task) }
        }
        InstrumentLibrary.makePacks = { _ in
            let manager = PackManager.shared
            guard manager.hasSource else { return nil }
            return manager
        }
        let manager = shared
        guard manager.source != nil else { return }
        Task { await manager.start() }
    }

    /// For `LaGrillaApp`'s scene: `.backgroundTask(.urlSession(URLSessionPackSource.sessionIdentifier))
    /// { await PackManager.handleBackgroundURLSession() }`. The session woke the app; return once it
    /// delivered its events.
    static func handleBackgroundURLSession() async {
        await (shared.source as? URLSessionPackSource)?.waitForBackgroundEvents()
    }

    /// Network monitor, free space, the catalog and the launch check. Safe to call again.
    func start() async {
        guard !started, source != nil else { return }
        started = true
        observeLifecycle()
        startNetworkMonitor()
        refreshStorage()
        if fixture == .update || fixture == .damaged { await installFixtureBeforeLaunch() }
        await loadCatalog()
    }

    /// `packs.json` (or the last copy offline), installed packs the server no longer lists, then
    /// the launch check and transfers that survived a relaunch.
    func loadCatalog() async {
        guard let source else { return }
        catalogStatus = .loading
        let offered: [SoundPack]
        do {
            offered = try await source.catalog()
            catalogStatus = .loaded
        } catch {
            offered = []
            catalogStatus = .failed
        }
        // 60 · Voice 2.0 (group G): speech-model packs (`kind: model`) are not instruments; they go to the speech
        // model store and never show in the sound library.
        modelCatalog = offered.filter(ModelPacks.isModel)
        let instruments = offered.filter { !ModelPacks.isModel($0) }
        catalog = instruments + installedOnly(excluding: Set(instruments.map(\.id)))
        await reconcile()
    }

    // MARK: InstrumentAvailabilitySource (group C) and PackAvailabilityProviding

    var packStates: [String: PackState] { Dictionary(catalog.map { ($0.id, machine.state(of: $0.id)) }, uniquingKeysWith: { first, _ in first }) }
    var packDownloadBytes: [String: Int64] { Dictionary(catalog.map { ($0.id, $0.downloadBytes) }, uniquingKeysWith: { first, _ in first }) }
    var streamsFromDisk: Bool { streaming }
    /// 73 · The packs on this iPhone, whether or not the audio engine has started streaming yet. A song written
    /// before the first playback must still pick the pack's own instrument (the handpan, the overdriven guitar);
    /// `playingPacks` is empty until the engine runs, and every pack-only instrument then got a recorded stand-in
    /// (a piano for the handpan) that only an upgrade after playback could put right.
    var installedPackIDs: Set<String> { Set(instrumentAvailability.installedPacks.keys) }
    var instrumentAvailability: InstrumentAvailability { machine.instrumentAvailability(for: catalog, streaming: streaming) }
    func packState(_ id: String) -> PackState { machine.state(of: id) }
    func packFraction(_ id: String) -> Double { machine.fraction(of: id) }
    func pack(_ id: String) -> SoundPack? { catalog.first { $0.id == id } }

    func cacheURL(packID: String, file: String) -> URL? {
        guard instrumentAvailability.installedPacks[packID] != nil else { return nil }
        return installer?.cacheURL(packID, file: file)
    }

    /// `cacheURL` for group D's loader on its control threads: the installer's record of the pack,
    /// without the main actor (the resolver has already decided the pack plays).
    nonisolated var cacheLocator: @Sendable (String, String) -> URL? {
        let installer = installer
        return { packID, file in installer?.cacheURL(packID, file: file) }
    }

    func download(packID: String) { userDownload(packID) }

    /// Group D's "Download full" for one or more packs (the machine decides about cellular and space).
    func download(_ packIDs: [String]) {
        for id in packIDs { userDownload(id) }
    }

    func reportUnreadable(packID: String) {
        guard let installer else { return }
        Task { @MainActor in
            let health = await Task.detached(priority: .utility) { installer.check(packID, deep: true) }.value
            send(.reconciled(installedVersion: health.installedVersion, healthy: health.healthy), packID)
        }
    }

    // MARK: The musician's actions

    var supportsPause: Bool { source?.supportsPause ?? true }
    var hasSource: Bool { source != nil }

    func userDownload(_ id: String) {
        refreshStorage()
        send(.download, id)
        if case .needsStorage = machine.state(of: id) { storagePrompt = id }
    }

    func pause(_ id: String) { send(.pause, id) }

    func resume(_ id: String) {
        refreshStorage()
        send(.resume, id)
    }

    func cancel(_ id: String) {
        let transferring = machine.state(of: id).holdsDownloadSlot
        send(.cancel, id)
        if transferring, !supportsPause { checkCancelLanded(id) }
    }

    func remove(_ id: String) { send(.remove, id) }

    func repair(_ id: String) {
        refreshStorage()
        send(.repair, id)
        if case .needsStorage = machine.state(of: id) { storagePrompt = id }
    }

    /// The row's "Waiting for Wi-Fi" button opens the cellular dialog again.
    func askCellular(_ id: String) {
        guard let pack = pack(id) else { return }
        cellularPrompt = CellularPrompt(packID: id, bytes: pack.downloadBytes, lowData: !expensive && constrained)
    }

    func useCellular(_ id: String) {
        cellularPrompt = nil
        send(.useCellular, id)
    }

    func waitForWiFi() { cellularPrompt = nil }

    func setCellularPolicy(_ policy: CellularPolicy) {
        guard policy != cellularPolicy else { return }
        cellularPolicy = policy
        policy.save(to: .standard)
        for pack in catalog { send(.networkChanged, pack.id) }
    }

    func setStreaming(_ on: Bool) {
        guard on != streaming else { return }
        streaming = on
        availabilityChanged()
    }

    func downloadAll() {
        for pack in catalog {
            switch machine.state(of: pack.id) {
            case .available, .updateAvailable, .failed: userDownload(pack.id)
            default: break
            }
        }
    }

    func removeAll() {
        for pack in catalog where machine.state(of: pack.id).isPlayable || machine.state(of: pack.id) == .damaged { send(.remove, pack.id) }
    }

    /// Seconds until the next automatic retry of a failed pack.
    func retryDelay(_ id: String) -> Double? { machine.retryDelay(of: id) }

    /// The pack's name in the app's language (`packs.json` `title {en, ru}`), else
    /// `Instruments.strings` `pack.<id>`, else the id.
    func title(of pack: SoundPack) -> String {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        if let title = pack.title(language: language) { return title }
        let localized = NSLocalizedString(pack.titleKey, tableName: "Instruments", comment: "")
        return localized != pack.titleKey ? localized : pack.id
    }

    /// What the pack takes on this iPhone: the installed caches when it is installed, else the
    /// catalog's estimate.
    func installedSize(of pack: SoundPack) -> Int64 {
        installedSizes[pack.id] ?? pack.installBytes
    }

    /// Download size of the packs a song needs that are not installed.
    func missingPacks(for project: Project) -> [SoundPack] {
        SoundPackNeeds.packIDs(for: project).compactMap { self.pack($0) }.filter { !machine.state(of: $0.id).isPlayable }
    }

    // MARK: Events and effects

    func send(_ event: PackEvent, _ id: String) {
        guard let pack = pack(id) else { return }
        let before = machine
        for effect in machine.send(event, to: pack, context: context()) { perform(effect) }
        if machine.declinedUpdates != before.declinedUpdates { UserDefaults.standard.set(machine.declinedUpdates, forKey: Self.declinedUpdatesKey) }
        if machine != before { onChange?() }
    }

    private func context() -> PackContext {
        PackContext(freeBytes: freeBytes ?? Int64.max / 4, online: online, expensive: expensive, constrained: constrained,
                    cellular: cellularPolicy, sourceSupportsPause: supportsPause, appBuild: Self.appBuild)
    }

    private func perform(_ effect: PackEffect) {
        switch effect {
        case .startDownload(let id): chain(id) { $0.startTransfer(id) }
        case .pauseDownload(let id):
            let source = source
            Task { await source?.pause(id) }
        case .cancelDownload(let id):
            stopRunning(id)
            let source = source
            chain(id) { _ in await source?.cancel(id) }
        case .verify(let id): chain(id) { await $0.verify(id) }
        case .install(let id): chain(id) { await $0.install(id) }
        case .deleteFiles(let id):
            stopRunning(id)
            chain(id) { await $0.deleteFiles(id) }
        case .discardDownload(let id):
            stopRunning(id)
            chain(id) { await $0.discardDownload(id) }
        case .retry(let id, let seconds): scheduleRetry(id, after: seconds)
        case .resolveInstruments: availabilityChanged()
        case .askCellular(let id, let bytes): cellularPrompt = CellularPrompt(packID: id, bytes: bytes, lowData: !expensive && constrained)
        case .notifyReady(let id): ready(id)
        }
    }

    /// One pack's file work runs in order (a repair deletes before it downloads again).
    private func chain(_ id: String, _ step: @escaping @MainActor (PackManager) async -> Void) {
        let previous = chains[id]
        chains[id] = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            await step(self)
        }
    }

    /// Stops a running transfer stream and any verify or install of the pack.
    private func stopRunning(_ id: String) {
        transfers.removeValue(forKey: id)?.cancel()
        work[id]?.cancel()
        retries.removeValue(forKey: id)?.cancel()
    }

    private func startTransfer(_ id: String) {
        guard let source, let pack = pack(id), machine.state(of: id).holdsDownloadSlot else { return }
        let small = pack.downloadBytes <= CellularPolicy.largePackBytes
        let cellular = cellularPolicy == .allow || machine.cellularApproved.contains(id) || (cellularPolicy == .askForLarge && small)
        source.setCellularAllowed(cellular, for: id)
        transfers[id]?.cancel()
        let stream = source.download(id)
        transfers[id] = Task { @MainActor [weak self] in
            do {
                for try await transfer in stream {
                    guard !Task.isCancelled else { return }
                    self?.send(.transfer(transfer), id)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.send(.transferFailed((error as? PackSourceError)?.failure ?? .network), id)
            }
        }
    }

    /// Apple only: a cancel that did not land (iOS 26.0–26.3) shows "Couldn't stop it".
    private func checkCancelLanded(_ id: String) {
        let source = source
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let source, case .transferring = await source.pending(id), let self else { return }
            self.send(.cancelFailed, id)
            guard case .downloading = self.machine.state(of: id) else { return }
            self.notice = .cancelFailed
            self.startTransfer(id)
        }
    }

    private func verify(_ id: String) async {
        guard let source, let installer, let pack = pack(id) else { return }
        let task = Task.detached(priority: .utility) { [weak self] in
            let outcome: PackEvent
            do {
                let files = try source.files(id)
                var reported = -1.0
                let manifest = try installer.verify(pack, files: files, progress: { fraction in
                    guard fraction - reported >= 0.02, fraction < 1 else { return }
                    reported = fraction
                    self?.post(.verified(fraction: fraction), id)
                }, cancelled: { Task.isCancelled })
                await self?.remember(manifest, for: id)
                outcome = .verified(fraction: 1)
            } catch {
                outcome = .verifyFailed
            }
            guard !Task.isCancelled else { return }
            await self?.send(outcome, id)
        }
        work[id] = task
        await task.value
        if work[id] == task { work[id] = nil }
    }

    private func remember(_ manifest: PackManifest, for id: String) { manifests[id] = manifest }

    private func install(_ id: String) async {
        guard let source, let installer, let pack = pack(id) else { return }
        let known = manifests[id]
        beginBackgroundTime()
        let task = Task.detached(priority: .utility) { [weak self] in
            var outcome: PackEvent?
            do {
                let files = try source.files(id)
                let manifest = try known ?? installer.verify(pack, files: files)
                let count = manifest.instruments.count
                try installer.install(pack, manifest: manifest, files: files, progress: { done, total in
                    if done < total { self?.post(.installed(done: done, total: total), id) }
                }, cancelled: { Task.isCancelled })
                outcome = .installed(done: count, total: count)
            } catch let error as PackInstallError {
                outcome = error == .cancelled ? nil : .installFailed(error.failure)
            } catch {
                outcome = .installFailed((error as? PackSourceError)?.failure ?? .unknown)
            }
            guard let outcome, !Task.isCancelled else { return }
            await self?.send(outcome, id)
        }
        work[id] = task
        await task.value
        if work[id] == task { work[id] = nil }
        endBackgroundTime()
    }

    private func deleteFiles(_ id: String) async {
        if machine.state(of: id) == .removing, let beforeRemoving { await beforeRemoving(id) }
        if let installer { _ = await Task.detached(priority: .utility) { try? installer.remove(id) }.value }
        manifests[id] = nil
        if machine.state(of: id) == .removing { send(.removed, id) }
        refreshStorage()
        await refreshInstalledBytes()
    }

    private func discardDownload(_ id: String) async {
        manifests[id] = nil
        try? await source?.remove(id)
        if let installer { await Task.detached(priority: .utility) { installer.discardStaging(id) }.value }
        refreshStorage()
    }

    nonisolated private func post(_ event: PackEvent, _ id: String) {
        Task { @MainActor [weak self] in self?.send(event, id) }
    }

    private func scheduleRetry(_ id: String, after seconds: Double) {
        retries[id]?.cancel()
        retries[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.retries[id] = nil
            self.refreshStorage()
            self.send(.autoRetry, id)
        }
    }

    private func availabilityChanged() {
        availabilityRevision += 1
        onChange?()
        NotificationCenter.default.post(name: .packAvailabilityChanged, object: self)
        Task { await refreshInstalledBytes() }
    }

    private func refreshInstalledBytes() async {
        guard let installer, let layout else { return }
        let sizes = await Task.detached(priority: .utility) { () -> [String: Int64] in
            var sizes: [String: Int64] = [:]
            for id in layout.installedIDs() { sizes[id] = installer.installedRecord(id)?.bytes ?? 0 }
            return sizes
        }.value
        installedSizes = sizes
        installedBytes = sizes.values.reduce(0, +)
    }

    private func ready(_ id: String) {
        notice = .ready(id)
        Luz.Haptics.success()
        guard UIApplication.shared.applicationState != .active, let pack = pack(id) else { return }
        let name = title(of: pack)
        Task { await Self.notifyInBackground(name) }
    }

    /// "Grand piano is ready" only when the musician already allows notifications; never asks.
    private static func notifyInBackground(_ title: String) async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.body = String(format: NSLocalizedString("%@ is ready to play", comment: "Sound pack notification"), title)
        try? await center.add(UNNotificationRequest(identifier: "pack-ready-\(title)", content: content, trigger: nil))
    }

    // MARK: Launch check

    private func reconcile() async {
        guard let source, let installer else { return }
        let packs = catalog
        let health = await Task.detached(priority: .utility) { packs.map { installer.check($0.id) } }.value
        for (pack, result) in zip(packs, health) {
            send(.reconciled(installedVersion: result.installedVersion, healthy: result.healthy), pack.id)
        }
        for pack in packs {
            switch await source.pending(pack.id) {
            case .transferring: send(.download, pack.id)
            case .paused(let fraction): send(.resumable(fraction: fraction), pack.id)
            case .finished: send(.foundDownload, pack.id)
            case .none: break
            }
        }
        if fixture == .allStates { seedAllStates() }
        // 65: an update that fixes how an instrument plays starts on its own (Wi-Fi, room for it).
        for pack in packs { send(.autoUpdate, pack.id) }
        await refreshInstalledBytes()
    }

    /// Installed packs the catalog does not list (removed from the server, or offline with no
    /// cached list), so they still show and can be removed.
    private func installedOnly(excluding listed: Set<String>) -> [SoundPack] {
        guard let layout, let installer else { return [] }
        return layout.installedIDs().filter { !listed.contains($0) }.compactMap { id in
            guard let record = installer.installedRecord(id) else { return nil }
            return SoundPack(id: id, version: record.version, instruments: record.instruments.map(\.id), downloadBytes: 0,
                             installBytes: record.bytes, manifestSha256: "", minAppBuild: 59)
        }
    }

    // MARK: Network, storage, background

    func refreshStorage() {
        freeBytes = fixture == .lowStorage ? 50_000_000 : Self.volumeFreeBytes()
    }

    nonisolated static func volumeFreeBytes() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    private func startNetworkMonitor() {
        switch fixture {
        case .offline?: online = false; return
        case .cellular?: expensive = true; return
        default: break
        }
        guard choice.usesNetwork, monitor == nil else { return }
        let monitor = NWPathMonitor()
        // Called on the monitor's queue: `@Sendable`, so it carries no main-actor isolation check.
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let online = path.status == .satisfied, expensive = path.isExpensive, constrained = path.isConstrained
            Task { @MainActor in self?.networkChanged(online: online, expensive: expensive, constrained: constrained) }
        }
        monitor.start(queue: DispatchQueue(label: "com.alexgazin.LaGrilla.packs.network"))
        self.monitor = monitor
    }

    private func networkChanged(online: Bool, expensive: Bool, constrained: Bool) {
        guard online != self.online || expensive != self.expensive || constrained != self.constrained else { return }
        self.online = online; self.expensive = expensive; self.constrained = constrained
        for pack in catalog { send(.networkChanged, pack.id) }
        onChange?()
    }

    private func observeLifecycle() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didEnterBackground() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willEnterForeground() }
        }
    }

    private var installPending: Bool {
        catalog.contains { pack in
            switch machine.state(of: pack.id) {
            case .verifying, .installing: true
            default: false
            }
        }
    }

    /// An install still running when the app leaves: ask for a processing task to finish it.
    private func didEnterBackground() {
        guard installPending else { return }
        let request = BGProcessingTaskRequest(identifier: Self.installTaskID)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(request)
    }

    private func willEnterForeground() {
        refreshStorage()
        for pack in catalog {
            if case .needsStorage = machine.state(of: pack.id) { send(.storageChanged, pack.id) }
            send(.autoUpdate, pack.id)
        }
        resumeStalledWork()
    }

    /// A verify or install the system stopped (background expiry) starts again; installs resume
    /// with the next unfinished instrument.
    private func resumeStalledWork() {
        for pack in catalog where work[pack.id] == nil {
            switch machine.state(of: pack.id) {
            case .verifying: perform(.verify(pack.id))
            case .installing: perform(.install(pack.id))
            default: break
            }
        }
    }

    private func runBackgroundInstall(_ task: BGTask) async {
        await start()
        // BackgroundTasks calls this on its own queue: `@Sendable`, never main-actor code.
        task.expirationHandler = { @Sendable [weak self] in
            Task { @MainActor in self?.work.values.forEach { $0.cancel() } }
        }
        resumeStalledWork()
        for _ in 0..<1_800 where installPending {
            try? await Task.sleep(for: .seconds(1))
        }
        task.setTaskCompleted(success: !installPending)
    }

    private func beginBackgroundTime() {
        guard backgroundTime == .invalid else { return }
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Sound pack install") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTime != .invalid, !installPending else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    // MARK: Transports and fixtures

    private static func transport(_ choice: PackSourceChoice, fixture: PackFixtureScript?, layout: PackLayout?,
                                  fixtureRoot: URL?) -> (source: (any PackSource)?, installer: PackInstaller?) {
        guard let layout else { return (nil, nil) }
        let decoders: [PackCodec: any PackAudioDecoding] = [.aac: AudioToolboxPackDecoder(), .wav: WAVPackDecoder()]
        let lowStorage = fixture == .lowStorage
        let free: @Sendable () -> Int64? = { lowStorage ? 50_000_000 : PackManager.volumeFreeBytes() }
        // Tests and fixtures use the kernel's writer (group A), as the real transports do.
        let testCache: any PackCacheBackend = KernelPackCache()
        switch choice {
        case .none:
            return (nil, nil)
        case .url(let base):
            guard let url = URL(string: base) else { return (nil, nil) }
            return (URLSessionPackSource(base: url, layout: layout), PackInstaller(layout: layout, decoders: decoders, freeBytes: free))
        case .local(let path):
            return (LocalFolderPackSource(root: URL(fileURLWithPath: path), layout: layout),
                    PackInstaller(layout: layout, cache: testCache, decoders: decoders, freeBytes: free))
        case .fixture(let pausable):
            guard let fixtureRoot else { return (nil, nil) }
            var script = LocalFolderPackSource.Script(pausable: pausable)
            if fixture == .slow { script.steps = 40; script.stepDelay = .milliseconds(250) }
            script.failIntegrityOnce = fixture == .failIntegrity
            script.failNetworkOnce = fixture == .failNetwork
            return (LocalFolderPackSource(root: fixtureRoot, layout: layout, script: script),
                    PackInstaller(layout: layout, cache: testCache, decoders: decoders, freeBytes: free))
        case .apple:
            #if GRILLA_ASSET_PACKS
            let base = Bundle.main.infoDictionary?[PackSourceChoice.infoKey] as? String
            guard case .url(let catalogBase) = PackSourceChoice.parse(arguments: [], baseURL: base), let url = URL(string: catalogBase) else { return (nil, nil) }
            let catalog: @Sendable () async throws -> [SoundPack] = {
                let (data, _) = try await URLSession.shared.data(from: url.appendingPathComponent(PackSourceChoice.catalogFile))
                return try PackCatalog.decode(data).packs
            }
            return (AppleAssetPackSource(catalog: catalog), PackInstaller(layout: layout, decoders: decoders, freeBytes: free))
            #else
            return transport(.url(PackSourceChoice.defaultBaseURL), fixture: fixture, layout: layout, fixtureRoot: fixtureRoot)
            #endif
        }
    }

    /// The fixture "server" in a temporary folder: v2 for `update`, a 700 MB declared download for
    /// `cellular` (so the dialog asks), 17 catalog-only packs for `all-states`.
    private static func writeFixture(_ script: PackFixtureScript?) -> URL? {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pack-fixture", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        let options = PackFixture.Options(version: script == .update ? 2 : 1, declaredDownloadBytes: script == .cellular ? 700_000_000 : nil,
                                          extraPacks: script == .allStates ? 17 : 0)
        return (try? PackFixture.write(to: root, options: options)) != nil ? root : nil
    }

    /// `update` and `damaged`: version 1 is already installed at launch (`damaged` with one cache
    /// emptied, which the launch check finds).
    private func installFixtureBeforeLaunch() async {
        guard let installer else { return }
        let damaged = fixture == .damaged
        await Task.detached(priority: .userInitiated) {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("pack-fixture-installed", isDirectory: true)
            try? FileManager.default.removeItem(at: root)
            guard let pack = (try? PackFixture.write(to: root))?.packs.first else { return }
            let folder = root.appendingPathComponent("unpacked", isDirectory: true)
            let archive = PackFiles(root: folder, archive: root.appendingPathComponent(pack.archiveName))
            guard let manifest = try? installer.verify(pack, files: archive) else { return }
            guard (try? installer.install(pack, manifest: manifest, files: PackFiles(root: folder, manifest: manifest))) != nil else { return }
            if damaged, let file = manifest.instruments.first?.cacheFile, let url = installer.cacheURL(pack.id, file: file) {
                try? Data().write(to: url)
            }
        }.value
    }

    /// `all-states`: one catalog-only pack in each designed state, for the review screenshots.
    private func seedAllStates() {
        let extras = catalog.map(\.id).filter { $0.hasPrefix(PackFixture.packID + "-") }
        let states: [PackState] = [.waitingForNetwork(reason: .offline), .waitingForNetwork(reason: .cellular), .needsStorage(bytes: 1_100_000_000),
                                   .queued, .downloading(fraction: 0.42), .paused(byUser: true), .paused(byUser: false), .verifying(fraction: 0.6),
                                   .installing(done: 5, total: 12), .installed(version: 1), .updateAvailable(installed: 1, latest: 2), .damaged,
                                   .failed(.network, retryable: true), .failed(.integrity, retryable: true), .failed(.unavailable, retryable: true),
                                   .failed(.appUpdateRequired, retryable: false), .removing]
        var seeded = machine.states
        for (id, state) in zip(extras, states) { seeded[id] = state }
        machine = PackMachine(states: seeded)
    }
}

/// BackgroundTasks hands over a non-Sendable task; it is only touched on the main actor.
private struct BackgroundTaskBox: @unchecked Sendable {
    let task: BGTask
}

// MARK: - 60 · Speech model packs (group G, architect A11.5, design §21.1.5)

/// The speech model: a `kind: model` pack from our server, downloaded on first use and installed to
/// `Application Support/Models/<id>/v<version>/` (out of backup) after its sha256 is checked. Never in the IPA.
/// The server's `packs.json` entry answers first; `SpeechModel.defaultPack` (the same sha-locked file) before the
/// catalog loads. UI tests fake the states with `--speech-pack=<none|fast|accurate|downloading|damaged>`.
@MainActor @Observable
final class SpeechModelStore: NSObject, URLSessionDownloadDelegate {
    static let modelKey = "speech.model"
    private(set) var state: SpeechPackState = .missing
    var model: SpeechModel {
        didSet { UserDefaults.standard.set(model.rawValue, forKey: Self.modelKey); refresh() }
    }
    @ObservationIgnored private let layout: PackLayout?
    @ObservationIgnored private var task: URLSessionDownloadTask?
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private let fixture = Build60Launch.current.speechPack

    override init() {
        model = SpeechModel(rawValue: UserDefaults.standard.string(forKey: Self.modelKey) ?? "") ?? .fast
        layout = try? PackLayout.applicationSupport(folder: Luz.uiTesting ? "Models-UITests" : ModelPacks.folder)
        super.init()
        refresh()
    }

    /// The pack for the chosen model: the server's entry when it lists one, else ours.
    var pack: SoundPack { pack(for: model) }
    func pack(for choice: SpeechModel) -> SoundPack {
        PackManager.shared.modelCatalog.first { $0.id == choice.packID && $0.minAppBuild <= PackManager.appBuild } ?? choice.defaultPack
    }

    /// 60 integration (the speech gate decision): both models can be installed; a phrase picks one
    /// (`SpeechModelChoice`), so commands stay on "Fast" while Russian dictation uses "Accurate".
    var installedModels: Set<SpeechModel> {
        guard fixture == nil, let layout else { return [] }
        return Set(SpeechModel.allCases.filter { choice in ModelPacks.installed(pack(for: choice), layout: layout) != nil })
    }

    /// The installed file of one model, or nil.
    func modelURL(_ choice: SpeechModel) -> URL? {
        guard fixture == nil, let layout else { return nil }
        return ModelPacks.installed(pack(for: choice), layout: layout)
    }
    var downloadBytes: Int64 { pack.downloadBytes }
    var installBytes: Int64 { pack.installBytes }
    func bytes(_ choice: SpeechModel) -> (download: Int64, install: Int64) {
        let entry = PackManager.shared.modelCatalog.first { $0.id == choice.packID } ?? choice.defaultPack
        return (entry.downloadBytes, entry.installBytes)
    }

    var modelPresent: Bool { layout.flatMap { ModelPacks.installed(pack, layout: $0) } != nil }

    /// The installed model file, or nil.
    func modelURL() -> URL? {
        guard fixture == nil, let layout else { return nil }
        return ModelPacks.installed(pack, layout: layout)
    }

    func refresh() {
        if let fixed = SpeechPackState.fixture(fixture) { if case .downloading = state {} else { state = fixed }; return }
        guard task == nil else { return }
        state = modelPresent ? .ready : .missing
    }

    func markDamaged() { state = .damaged }

    /// Downloads the model (the cellular rule of 59 is the caller's: `PackManager.cellularPolicy`).
    func download() {
        if fixture != nil {
            // UI tests: a short fake download that ends ready.
            state = .downloading(0)
            Task { @MainActor in
                for step in 1...5 { try? await Task.sleep(for: .milliseconds(250)); state = .downloading(Double(step) / 5) }
                state = .ready
            }
            return
        }
        guard task == nil, let url = packURL() else { return }
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        self.session = session
        let task = session.downloadTask(with: url)
        self.task = task
        state = .downloading(0)
        task.resume()
    }

    func cancel() { task?.cancel(); task = nil; session?.invalidateAndCancel(); session = nil; refresh() }

    /// "Remove the model" (Settings › Voice).
    func remove() {
        cancel()
        guard let layout else { return }
        for choice in SpeechModel.allCases { ModelPacks.remove(choice.packID, layout: layout) }
        state = fixture == nil ? .missing : .missing
    }

    private func packURL() -> URL? {
        let entry = pack
        if let url = entry.url.flatMap(URL.init(string:)) { return url }
        let base = Bundle.main.infoDictionary?[PackSourceChoice.infoKey] as? String
        guard case .url(let root) = PackSourceChoice.parse(arguments: [], baseURL: base), let file = entry.file else { return nil }
        return URL(string: root)?.appendingPathComponent(file)
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let fraction = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        Task { @MainActor in self.state = .downloading(min(0.99, fraction)) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temporary file vanishes when this returns: move it next to the models first.
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("speech-model-\(UUID().uuidString).bin")
        let moved = (try? FileManager.default.moveItem(at: location, to: staging)) != nil
        Task { @MainActor in self.install(moved ? staging : nil) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil else { return }
        Task { @MainActor in self.task = nil; self.state = .failed(.network) }
    }

    private func install(_ file: URL?) {
        task = nil
        guard let file, let layout else { state = .failed(.network); return }
        let pack = self.pack
        Task.detached {
            let result = Result { try ModelPacks.install(downloaded: file, pack: pack, layout: layout) }
            await MainActor.run {
                switch result {
                case .success: self.state = .ready
                case .failure(let error): self.state = .failed((error as? PackInstallError)?.failure ?? .unknown)
                }
            }
        }
    }
}

// MARK: - 61 · The stems model pack (group T, architect A1.5, design §1.4)

/// The separation model: the `stems-model` entry (`kind: "model"`) of the existing `packs.json`, downloaded once when
/// a song is chosen and installed to `Application Support/Models/stems-model/v1/` (out of backup) after its sha256 is
/// checked; never in the IPA, never in the sound library list. The server's entry answers first; `StemsModel.defaultPack`
/// (placeholder sha until the weights are exported) before the catalog loads. UI tests fake the states with
/// `--stems-model=<none|installed|downloading>`.
@MainActor @Observable
final class StemsModelStore: NSObject, URLSessionDownloadDelegate {
    static let shared = StemsModelStore()
    private(set) var state: SpeechPackState = .missing
    @ObservationIgnored private let layout: PackLayout?
    @ObservationIgnored private var task: URLSessionDownloadTask?
    @ObservationIgnored private var session: URLSession?
    @ObservationIgnored private let fixture: String? = StemsModelStore.fixtureState(Build61Launch.current)
    /// Called once the model is installed (a song waiting for it starts on its own).
    @ObservationIgnored var onReady: (@MainActor () -> Void)?

    /// The faked state under UI tests: `--stems-model`, or "installed" when only a stems fixture is asked for.
    nonisolated static func fixtureState(_ launch: Build61Launch) -> String? {
        guard launch.uiTesting else { return nil }
        return launch.stemsModel ?? (launch.stemsFixture != nil ? "installed" : nil)
    }

    override init() {
        layout = try? PackLayout.applicationSupport(folder: Luz.uiTesting ? "Models-UITests" : ModelPacks.folder)
        super.init()
        refresh()
    }

    /// The entry this build may install (the server's, else ours).
    var pack: SoundPack { StemsModel.pack(in: PackManager.shared.modelCatalog, appBuild: PackManager.appBuild) }
    var downloadBytes: Int64 { pack.downloadBytes }
    var installBytes: Int64 { pack.installBytes }
    /// True under a UI fixture (separation then uses the fixture engine).
    var isFixture: Bool { fixture != nil }
    var isReady: Bool { state == .ready }
    var modelLayout: PackLayout? { layout }
    /// The installed `.lgdm`, or nil.
    func modelURL() -> URL? {
        guard fixture == nil, let layout else { return nil }
        return ModelPacks.installed(pack, layout: layout)
    }

    func refresh() {
        if let fixture {
            if case .downloading = state { return }
            state = fixture == "none" ? .missing : fixture == "downloading" ? .downloading(0.42) : .ready
            return
        }
        guard task == nil else { return }
        state = modelURL() != nil ? .ready : .missing
    }
    func markDamaged() { state = .damaged }

    /// Downloads the model (the cellular rule of 59 applies). A placeholder entry cannot be downloaded yet.
    func download() {
        if fixture != nil {
            state = .downloading(0)
            Task { @MainActor in
                for step in 1...5 { try? await Task.sleep(for: .milliseconds(250)); state = .downloading(Double(step) / 5) }
                state = .ready
                onReady?()
            }
            return
        }
        guard task == nil else { return }
        guard !StemsModel.isPlaceholder(pack), let url = packURL() else { state = .failed(.unavailable); return }
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.allowsExpensiveNetworkAccess = PackManager.shared.cellularPolicy != .wifiOnly
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        self.session = session
        let task = session.downloadTask(with: url)
        self.task = task
        state = .downloading(0)
        task.resume()
    }

    func cancel() { task?.cancel(); task = nil; session?.invalidateAndCancel(); session = nil; refresh() }

    /// "Remove" in the model's detail and Settings › Storage.
    func remove() {
        cancel()
        if let layout { ModelPacks.remove(StemsModel.packID, layout: layout) }
        state = .missing
    }

    /// Bytes the installed model takes (0 when missing).
    var installedBytes: Int64 {
        guard let url = modelURL() else { return fixture == "installed" ? installBytes : 0 }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func packURL() -> URL? {
        let entry = pack
        if let url = entry.url.flatMap(URL.init(string:)) { return url }
        let base = Bundle.main.infoDictionary?[PackSourceChoice.infoKey] as? String
        guard case .url(let root) = PackSourceChoice.parse(arguments: [], baseURL: base), let file = entry.file else { return nil }
        return URL(string: root)?.appendingPathComponent(file)
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let fraction = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        Task { @MainActor in self.state = .downloading(min(0.99, fraction)) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("stems-model-\(UUID().uuidString).lgdm")
        let moved = (try? FileManager.default.moveItem(at: location, to: staging)) != nil
        Task { @MainActor in self.install(moved ? staging : nil) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil else { return }
        Task { @MainActor in self.task = nil; self.state = .failed(.network) }
    }

    private func install(_ file: URL?) {
        task = nil
        guard let file, let layout else { state = .failed(.network); return }
        let pack = self.pack
        Task.detached {
            let result = Result { try ModelPacks.install(downloaded: file, pack: pack, layout: layout) }
            await MainActor.run {
                switch result {
                case .success: self.state = .ready; self.onReady?()
                case .failure(let error): self.state = .failed((error as? PackInstallError)?.failure ?? .unknown)
                }
            }
        }
    }
}
