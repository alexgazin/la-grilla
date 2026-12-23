import Foundation
import MusicDomain
import Observation
import os
import UIKit

// MARK: - 59 · The instrument library in memory (architect A3, group D)
//
// Core banks are decoded on demand straight into kernel memory and kept in one LRU cache whose
// budget follows the device (160 / 256 / 384 MB, `InstrumentMemory.budget`), with 350 MB of headroom
// left to the system (`os_proc_available_memory`). The open song, an export and an audition pin
// the banks they use; everything else is dropped least recently used first, on a memory warning
// and when the app goes to the background. A song opens at once on its fallback sounds and every
// bank swaps in when it is ready: the next submit routes it (the routes token lets it through) and
// the kernel adopts it at the next bar. Packs (group P) only change which tier a bank is built from.

// MARK: Packs as the library sees them

/// What the library needs from the sound packs beyond group C's `InstrumentAvailabilitySource`
/// (pack states, download sizes, streaming), which group P's `PackManager` conforms to: the network
/// and a way to ask for downloads. Optional: a source without it still drives every badge, chip and
/// banner (an @Observable source refreshes them by itself), only "Download" has nothing to call.
/// Nothing here downloads. Without a source (`--pack-source=none`, the default under UI tests) every
/// instrument plays its core version and no tier hint appears.
@MainActor protocol InstrumentPackActions: AnyObject {
    var online: Bool { get }
    /// Asks the pack machine to download (it decides about cellular data and storage).
    func download(_ packIDs: [String])
    /// Set by the library; called after any change of a pack's state, the installed set or the network.
    var onChange: (@MainActor () -> Void)? { get set }
    /// Set by the library: before a pack's files are deleted, the open song moves to core banks.
    var beforeRemoving: (@MainActor (String) async -> Void)? { get set }
    /// The installed cache of a full instrument (pack id, `PackRef.file`), callable from the
    /// loader's control threads; nil when the pack has no such cache.
    var cacheLocator: @Sendable (String, String) -> URL? { get }
    /// A cache that did not open: the pack is checked again (and marked damaged, so songs play core).
    func reportUnreadable(packID: String)
}

/// 64 · Whether a background warm-up (`Session.warmInstruments`) has tried every bank it asked for.
@MainActor final class InstrumentWarmUp {
    var done = false
}

// MARK: The bank cache

/// The decoded instrument banks of this process, by catalog id: an LRU within the device budget.
/// Thread-safe (control threads and the main actor); never touched by the audio thread. A bank the
/// kernel still plays stays alive through its snapshot's reference even after it leaves the cache.
final class InstrumentBankCache: @unchecked Sendable {
    static let shared = InstrumentBankCache()

    /// Who holds a bank: the open song, an export in progress or a browser audition.
    enum Pin: Hashable, Sendable { case song, export, audition }

    private struct Entry {
        let bank: PreparedStudioBank
        let bytes: Int64
        var lastUse: UInt64
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var pins: [Pin: Set<String>] = [:]
    private var clock: UInt64 = 0
    private var installed = InstrumentAvailability.coreOnly
    private var locator: (@Sendable (String, String) -> URL?)?

    /// The resident budget for this device.
    let budgetBytes = InstrumentMemory.budget(physicalMemory: ProcessInfo.processInfo.physicalMemory)

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }
        return try body()
    }

    /// The bank for `id` if it is decoded, marking it used.
    func bank(_ id: String) -> PreparedStudioBank? {
        locked {
            guard var entry = entries[id] else { return nil }
            clock += 1; entry.lastUse = clock; entries[id] = entry
            return entry.bank
        }
    }

    /// The tier the cached bank was built from.
    func tier(of id: String) -> InstrumentTier? { locked { entries[id]?.bank.tier } }
    var ids: Set<String> { locked { Set(entries.keys) } }
    var usedBytes: Int64 { locked { entries.values.reduce(0) { $0 + $1.bytes } } }

    /// What the resolver may spend on a full pack's resident heads right now.
    var memory: InstrumentMemory { InstrumentMemory(budgetBytes: budgetBytes, usedBytes: usedBytes, availableBytes: Self.availableBytes) }

    /// `os_proc_available_memory()`; nil where the system reports no limit (0: simulator, Mac).
    static var availableBytes: Int64? {
        let value = os_proc_available_memory()
        return value > 0 ? Int64(value) : nil
    }

    /// The packs that play now, for the synchronous loader (`ProjectStore.loadSamples`, exports).
    var availability: InstrumentAvailability {
        get { locked { installed } }
        set { locked { installed = newValue } }
    }

    /// Where the pack source keeps installed caches (group P's `PackManager.cacheLocator`); nil
    /// without a source, and then no full instrument opens.
    var cacheLocator: (@Sendable (String, String) -> URL?)? {
        get { locked { locator } }
        set { locked { locator = newValue } }
    }

    /// The installed cache of a full instrument: `PackRef.file` inside its installed pack.
    func cacheURL(packID: String, file: String) -> URL? { cacheLocator?(packID, file) }

    /// Drops every bank built from `packID`'s caches (its files are about to go).
    func removeFull(packID: String) {
        let ids = locked { entries.filter { $0.value.bank.tier == .full && InstrumentCatalog.entry($0.key)?.full?.packID == packID }.map(\.key) }
        for id in ids { remove(id) }
    }

    /// How much of a bank of `bytes` fits after dropping unpinned banks: 0 the whole bank, 1 without
    /// round robin, 2 also without the softest layer (each about half), nil not even that (the track
    /// keeps its fallback). Also keeps the system's headroom.
    func liteStep(for bytes: Int64) -> Int? {
        let usage = locked { snapshot() }
        let available = Self.availableBytes
        for step in 0...2 {
            let wanted = bytes >> Int64(step)
            guard InstrumentEviction.plan(usage, incoming: wanted, budget: budgetBytes) != nil else { continue }
            if let available, available - wanted < InstrumentMemory.headroomBytes { continue }
            return step
        }
        return nil
    }

    /// Adds a bank, first dropping the least recently used unpinned banks it needs room for.
    func insert(_ bank: PreparedStudioBank) {
        let bytes = max(bank.memoryBytes, Int64(bank.frameCount) * 2)
        locked {
            let drop = InstrumentEviction.plan(snapshot().filter { $0.id != bank.id }, incoming: bytes, budget: budgetBytes) ?? []
            for id in drop { entries[id] = nil }
            clock += 1
            entries[bank.id] = Entry(bank: bank, bytes: bytes, lastUse: clock)
        }
        mirror()
    }

    /// Replaces the banks `pin` holds (the open song's ids, an export's, the auditioned one).
    func pin(_ ids: Set<String>, as pin: Pin) { locked { pins[pin] = ids } }
    func unpin(_ pin: Pin) { locked { pins[pin] = nil } }

    /// Memory warning or background: drops every bank nobody holds.
    func purgeUnpinned() {
        locked {
            let held = pins.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            entries = entries.filter { held.contains($0.key) }
        }
        mirror()
    }

    /// Drops one bank (its pack was removed or replaced): the next load builds it again.
    func remove(_ id: String) {
        _ = locked { entries.removeValue(forKey: id) }
        mirror()
    }

    private func snapshot() -> [BankUsage] {
        let held = pins.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        return entries.map { BankUsage(id: $0.key, bytes: $0.value.bytes, lastUse: $0.value.lastUse, pinned: held.contains($0.key)) }
    }

    /// The domain's 58 cache keeps its own references: it must not keep a bank this cache let go.
    private func mirror() { StudioSoundCache.shared.purge(keeping: ids) }
}

// MARK: Loading

/// 59 · Song opens load their banks in the background: inside `deferred`, the domain's studio-sound
/// loader (`StudioSoundCache`, asked by `ProjectStore.loadSamples`) answers only from the cache and
/// queues the rest, so the song opens at once on its fallback sounds. Everything else (exports,
/// QA, previews) loads synchronously as in 58.
enum InstrumentLoading {
    @TaskLocal static var deferred = false
}

/// A decoded bank (its tier is `bank.tier`) and whether memory forced a lite variant.
struct LoadedInstrument: @unchecked Sendable {
    let bank: PreparedStudioBank
    let lite: Bool
}

/// Decodes banks off the main actor, at most two at a time, one decode per id however many ask.
actor InstrumentLoader {
    static let shared = InstrumentLoader()
    private var inFlight: [String: Task<LoadedInstrument, Error>] = [:]
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func load(_ id: String, availability: InstrumentAvailability) async throws -> LoadedInstrument {
        if let bank = InstrumentBankCache.shared.bank(id) {
            return LoadedInstrument(bank: bank, lite: false)
        }
        if let task = inFlight[id] { return try await task.value }
        let task = Task.detached(priority: .userInitiated) { [self] () throws -> LoadedInstrument in
            await acquire()
            do {
                let loaded = try StudioInstruments.build(id, availability: availability)
                await release()
                return loaded
            } catch {
                await release()
                throw error
            }
        }
        inFlight[id] = task
        defer { inFlight[id] = nil }
        return try await task.value
    }

    private func acquire() async {
        if running < 2 { running += 1; return }
        await withCheckedContinuation { continuation in waiting.append(continuation) }
    }

    private func release() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
    }
}

// MARK: The library's state

/// The library state the app shows: packs, what the open song is waiting for, failures and lite
/// banks. One per process; the session drives it.
@MainActor @Observable final class InstrumentLibrary {
    static let shared = InstrumentLibrary()

    /// The pack source (group C's protocol, group P's manager); nil: no packs.
    private(set) var source: (any InstrumentAvailabilitySource)?
    @ObservationIgnored private var actions: (any InstrumentPackActions)?
    /// Bumps on any pack change the library hears of, so badges and banners refresh.
    private(set) var revision = 0
    /// The open song's banks still decoding, of `songTotal` that were missing when it opened.
    private(set) var songLoading: Set<String> = []
    private(set) var songTotal = 0
    /// When the current wave of song loads started (the capsule waits 400 ms).
    private(set) var songLoadingSince: Date?
    /// Banks that could not be opened this session: their tracks keep the fallback.
    private(set) var failed: Set<String> = []
    /// Banks memory forced into their lite variant while this song is open.
    private(set) var lite: Set<String> = []
    /// The first stop of playback in this session: the light-version banner waits for it.
    var stoppedOnce = false

    /// Makes the pack source for this launch (group P registers its `PackManager`; nil: no packs).
    /// Under `--pack-source=none` nothing is made, so UI tests see no pack and no tier hint.
    static var makePacks: (@MainActor (Build59Launch) -> (any InstrumentAvailabilitySource)?)?

    /// Called once after launch (`LaGrillaApp`): attaches the registered pack source.
    func attachLaunchPacks() {
        let launch = Build59Launch.current
        guard source == nil, launch.packSource != .none, let make = Self.makePacks else { return }
        attach(make(launch))
    }

    /// Attaches a pack source; nil keeps every instrument on core. A source that also answers
    /// `InstrumentPackActions` gets downloads and change calls; an @Observable one is watched.
    func attach(_ newSource: (any InstrumentAvailabilitySource)?) {
        source = newSource
        actions = newSource as? any InstrumentPackActions
        actions?.onChange = { [weak self] in self?.packsChanged() }
        actions?.beforeRemoving = { [weak self] packID in await self?.beforeRemovingPack?(packID) }
        InstrumentBankCache.shared.cacheLocator = actions?.cacheLocator
        watch()
        packsChanged()
    }

    /// The session moves the open song off a pack before its files go (`Session.movePackToCore`).
    @ObservationIgnored var beforeRemovingPack: (@MainActor (String) async -> Void)?

    /// A full pack's cache did not open on a control thread: the pack manager checks it again.
    nonisolated static func reportUnreadable(packID: String) {
        Task { @MainActor in shared.actions?.reportUnreadable(packID: packID) }
    }

    /// Follows an @Observable source's availability (no-op for a source that is not observable).
    private func watch() {
        guard let source else { return }
        _ = withObservationTracking { source.instrumentAvailability } onChange: { [weak self] in
            Task { @MainActor in
                self?.packsChanged()
                self?.watch()
            }
        }
    }

    private func packsChanged() {
        revision &+= 1
        let availability = self.availability
        // 84 · A pack arrived or went, or the engine that streams the packs started (it could not at launch, during a call): what could
        // not open before gets another try (`Session.refreshInstrumentTiers`).
        if !availability.opensPacks(like: InstrumentBankCache.shared.availability) { failed = [] }
        InstrumentBankCache.shared.availability = availability
        onPacksChanged?(availability)
    }

    /// The session resubmits the open song when what is installed changes (`PackEffect.resolveInstruments`).
    @ObservationIgnored var onPacksChanged: (@MainActor (InstrumentAvailability) -> Void)?

    /// A pack source is attached (the browser's banners, the mixer chip and the offers need one).
    var hasPackSource: Bool { source != nil }
    var availability: InstrumentAvailability { source?.instrumentAvailability ?? .coreOnly }
    var online: Bool { actions?.online ?? true }

    /// The pack's state, nil when no source knows it.
    func state(_ packID: String?) -> PackState? { packID.flatMap { id in availability.state(of: id) } }
    /// "Download · 240 MB": the source's download size of a pack.
    func downloadBytes(_ packID: String?) -> Int64? { packID.flatMap { id in availability.downloadBytes[id] } }

    /// Installed packs' size on the iPhone, for "Sound packs · 1.9 GB downloaded ›": the install
    /// size of every catalog instrument whose pack plays.
    var downloadedBytes: Int64 {
        let installed = availability.installedPacks
        guard !installed.isEmpty else { return 0 }
        return InstrumentCatalog.all.compactMap(\.full).filter { full in installed[full.packID] != nil }.reduce(0) { total, full in total + full.installBytes }
    }

    /// The badge of a catalog instrument: `playing` is the tier its track plays (nil in the browser,
    /// where the resolver answers).
    func badge(_ entry: InstrumentEntry, playing: InstrumentTier? = nil) -> TierBadgeState {
        _ = revision
        return TierBadgeState.make(entry, availability: availability, tier: playing)
    }

    /// What the song says about versions (group C): light tracks, stand-ins, packs to download or
    /// under way. Nothing without a pack source.
    func notice(_ project: Project) -> TierNotice {
        _ = revision
        return InstrumentResolver.notice(project, availability: availability, memory: InstrumentBankCache.shared.memory)
    }

    func download(_ packIDs: [String]) {
        guard !packIDs.isEmpty else { return }
        actions?.download(packIDs)
    }

    // MARK: The open song's loads

    func beganLoading(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        if songLoading.isEmpty { songTotal = 0; songLoadingSince = Date() }
        let added = ids.subtracting(songLoading)
        songLoading.formUnion(added)
        songTotal += added.count
    }

    func finishedLoading(_ id: String, failed didFail: Bool, lite isLite: Bool) {
        songLoading.remove(id)
        if songLoading.isEmpty { songTotal = 0; songLoadingSince = nil }
        if didFail { failed.insert(id) } else { failed.remove(id) }
        if isLite { lite.insert(id) } else { lite.remove(id) }
    }

    /// 63 · The musician chose this instrument again: a bank that failed earlier gets another try
    /// (the next `prepareInstruments` queues it).
    func retryLoading(_ id: String) { failed.remove(id) }

    /// A new song: the lite marks and the per-song waits start over (failures stay for the session).
    func songChanged() {
        lite = []
        songLoading = []; songTotal = 0; songLoadingSince = nil
    }

    /// "Getting instruments ready · 2 of 4" for the studio capsule, or nil.
    var songProgress: (done: Int, total: Int)? {
        guard !songLoading.isEmpty, songTotal > 0 else { return nil }
        return (songTotal - songLoading.count, songTotal)
    }
}

// MARK: Names

/// Localized names of catalog instruments, kit pads and packs: the generated `Instruments.strings`
/// table first, then the main table (the 58 names), then the English name from the catalog.
enum InstrumentNames {
    private static let missing = "\u{1}"

    static func title(_ entry: InstrumentEntry) -> String {
        // Group C's name from the generated table; the 58 entries keep their main-table names.
        let localized = entry.localizedTitle
        if localized != entry.title { return localized }
        return Bundle.main.localizedString(forKey: entry.title, value: entry.title, table: nil)
    }

    /// The name a track's sound shows for a catalog id, or nil for nil / an id this build does not know.
    static func title(_ id: String?) -> String? { InstrumentCatalog.entry(id).map(title) }

    /// A recorded kit's name for `pad` ("Cajón · bass"), or nil to keep the classic pad name.
    static func pad(_ pad: Int, of entry: InstrumentEntry?) -> String? {
        guard let key = entry?.padLabels?[pad] else { return nil }
        let generated = Bundle.main.localizedString(forKey: key, value: missing, table: "Instruments")
        return generated == missing ? nil : generated
    }

    /// A pack's name (`pack.<id>` in the generated table, else the main table, else the id).
    static func pack(_ id: String) -> String {
        let key = "pack." + id
        let generated = Bundle.main.localizedString(forKey: key, value: missing, table: "Instruments")
        if generated != missing { return generated }
        return Bundle.main.localizedString(forKey: key, value: id, table: nil)
    }

    /// "1.4 MB" / «1,4 МБ», decimal like the App Store.
    static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }

    /// What plays instead of a catalog instrument that cannot (its fallback's name).
    static func fallback(_ entry: InstrumentEntry) -> String {
        if let instrument = FactoryInstrument(rawValue: entry.fallback) ?? FactoryInstrument(rawValue: "synth-" + entry.fallback) {
            return instrument.displayName
        }
        if let kit = FactoryDrumKit(rawValue: entry.fallback) { return kit.title }
        return NSLocalizedString("Built-in sound", comment: "Instrument browser")
    }
}

// MARK: The session's side

private extension InstrumentAvailability {
    /// 84 · The same packs are installed in both, and the engine streams them in both or in neither.
    func opensPacks(like other: InstrumentAvailability) -> Bool { installedPacks == other.installedPacks && streaming == other.streaming }
}

@MainActor extension Session {
    /// 59 · Called from `sync()` before every submit: the open song's catalog banks join the live
    /// library from the cache at once, the missing ones decode in the background and swap in at the
    /// next bar, banks the song no longer names leave (the cache keeps them while there is room).
    func prepareInstruments(for project: Project) {
        let library = InstrumentLibrary.shared
        let wanted = Set(project.tracks.compactMap(\.studioSound)).filter { InstrumentCatalog.entry($0) != nil }
        InstrumentBankCache.shared.pin(wanted, as: .song)
        if !audio.samples.studioSounds.subtracting(wanted).isEmpty { audio.samples.retainStudio(wanted) }
        var queued: Set<String> = []
        for id in wanted.subtracting(audio.samples.studioSounds) {
            if let bank = InstrumentBankCache.shared.bank(id) { audio.samples.insertStudio(bank); continue }
            guard !library.failed.contains(id), !library.songLoading.contains(id) else { continue }
            queued.insert(id)
        }
        guard !queued.isEmpty else { return }
        library.beganLoading(queued)
        let availability = library.availability
        for id in queued {
            Task { @MainActor [weak self] in
                do {
                    let loaded = try await InstrumentLoader.shared.load(id, availability: availability)
                    library.finishedLoading(id, failed: false, lite: loaded.lite)
                    self?.instrumentReady(id, bank: loaded.bank)
                    // 84 · Its pack was installed (or removed) while it was decoding: at launch the song opens before the packs
                    // are known. The same below for one that did not open.
                    if !library.availability.opensPacks(like: availability) { self?.refreshInstrumentTiers() }
                } catch {
                    let outdated = !library.availability.opensPacks(like: availability)
                    library.finishedLoading(id, failed: !outdated, lite: false)
                    if outdated { self?.refreshInstrumentTiers() }
                }
            }
        }
    }

    /// A bank finished decoding: if the open song still names it, it joins the live library and the
    /// song is submitted again (the routes token changed); while playing the kernel switches at the
    /// next bar.
    private func instrumentReady(_ id: String, bank: PreparedStudioBank) {
        guard project.tracks.contains(where: { $0.studioSound == id }), !audio.samples.studioSounds.contains(id) else { return }
        audio.samples.insertStudio(bank)
        soundsChanged()
    }

    /// Exports wait for every bank they need (never a silent downgrade): the snapshot's catalog banks
    /// are loaded into `samples`, pinned until `finishExportInstruments()`.
    func exportInstruments(for snapshot: Project, samples base: SampleLibrary) async -> SampleLibrary {
        var samples = base
        let ids = Set(snapshot.tracks.compactMap(\.studioSound)).filter { InstrumentCatalog.entry($0) != nil }
        InstrumentBankCache.shared.pin(ids, as: .export)
        let availability = InstrumentLibrary.shared.availability
        for id in ids.sorted() where !samples.studioSounds.contains(id) {
            if let loaded = try? await InstrumentLoader.shared.load(id, availability: availability) { samples.insertStudio(loaded.bank) }
        }
        return samples
    }

    func finishExportInstruments() { InstrumentBankCache.shared.unpin(.export) }

    /// 63 · What a preview plays with: `base` plus every catalog bank the candidate's tracks name that
    /// the cache already holds; `missing` decode in `loadPreviewInstruments`. Before 63 a preview used
    /// the open song's banks only, so a suggested hang or flute played the built-in synth.
    func auditionLibrary(for candidate: Project, base: SampleLibrary) -> (samples: SampleLibrary, missing: Set<String>) {
        var samples = base
        let wanted = Set(candidate.tracks.compactMap(\.studioSound)).filter { InstrumentCatalog.entry($0) != nil }
        InstrumentBankCache.shared.pin(wanted, as: .audition)
        var missing: Set<String> = []
        for id in wanted.subtracting(samples.studioSounds) {
            if let bank = InstrumentBankCache.shared.bank(id) { samples.insertStudio(bank) } else { missing.insert(id) }
        }
        return (samples, missing)
    }

    /// 63 · Decodes the preview's missing banks, then submits the same preview again (it keeps
    /// playing; the kernel swaps the sound in at the next bar). A newer preview or its end cancels this.
    func loadPreviewInstruments(_ ids: Set<String>, candidate: Project, base: SampleLibrary, range: Range<Int>, loop: Bool) {
        previewInstrumentToken &+= 1
        guard !ids.isEmpty else { return }
        let token = previewInstrumentToken, availability = InstrumentLibrary.shared.availability
        Task { @MainActor [weak self] in
            var loaded: [PreparedStudioBank] = []
            for id in ids.sorted() {
                if let instrument = try? await InstrumentLoader.shared.load(id, availability: availability) { loaded.append(instrument.bank) }
            }
            guard let self, !loaded.isEmpty, self.harmonyPreview, self.previewInstrumentToken == token else { return }
            var samples = self.auditionLibrary(for: candidate, base: base).samples
            for bank in loaded where !samples.studioSounds.contains(bank.id) { samples.insertStudio(bank) }
            self.audio.audition(candidate, range: range, loop: loop, samples: samples)
            self.syncMIDI()
        }
    }

    /// 64 · Decodes the catalog banks a generated draft names (its recorded kit first) before its
    /// preview starts, so the first bar already plays them, not the built-in kit and synth. Waits at
    /// most `seconds`; what is not ready by then swaps in at the next bar (`loadPreviewInstruments`).
    func warmPreviewInstruments(for candidate: Project, seconds: Double = 2.5) async {
        let drums = candidate.tracks.filter { track in track.role == .drums }.compactMap(\.studioSound)
        let ids = drums + candidate.tracks.filter { track in track.role != .drums }.compactMap(\.studioSound)
        await warmInstruments(ids, seconds: seconds)
    }

    /// 64 · Decodes these catalog banks in the background (the recorded kits the new-project cards
    /// play), so a held card starts on them; returns once every one was tried (a bank that cannot
    /// open does not hold the preview up) or after `seconds`.
    func warmInstruments(_ ids: [String], seconds: Double) async {
        var wanted: [String] = []
        for id in ids where InstrumentCatalog.entry(id) != nil && !wanted.contains(id) && InstrumentBankCache.shared.bank(id) == nil { wanted.append(id) }
        guard !wanted.isEmpty else { return }
        let pending = wanted, availability = InstrumentLibrary.shared.availability
        let warm = InstrumentWarmUp()
        // The decode goes on when this returns or is cancelled: the bank then waits in the cache.
        Task { @MainActor in
            for id in pending { _ = try? await InstrumentLoader.shared.load(id, availability: availability) }
            warm.done = true
        }
        let deadline = Date().addingTimeInterval(seconds)
        while !Task.isCancelled, !warm.done, Date() < deadline {
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
    }

    /// 59 UI-test fixture (`--library-own-pads`): the drum track plays the first recorded kit of the
    /// catalog and pad 0 keeps its own sample. Nothing happens while the catalog has no kit.
    func applyLibraryOwnPadsFixture() {
        guard let kit = InstrumentCatalog.all.first(where: { entry in entry.isKit && entry.core != nil }) else { return }
        edit { project in
            guard let index = project.tracks.firstIndex(where: { track in track.role == .drums }) else { return }
            project.tracks[index].studioSound = kit.id
            project.tracks[index].studioKitOwnPads = [0]
        }
    }

    /// 59 · A song's samples for opening it: the project's own samples now, catalog banks from the
    /// cache; the rest decode in the background (`prepareInstruments`) while the fallbacks play.
    func loadSongSamples(_ project: Project) async throws -> SampleLibrary {
        try await InstrumentLoading.$deferred.withValue(true) { try await store.loadSamples(for: project) }
    }

    /// 59 · Before a pack's files go (group P's `PackManager.beforeRemoving`): the open song's
    /// instruments from that pack are rebuilt from their core banks and submitted (a pack-only one
    /// falls back to its stand-in), then this waits, at most 5 s (about a bar), until the kernel
    /// adopted them. Banks built from the pack leave the cache. A note still sounding keeps its
    /// cache open, and POSIX keeps an unlinked file readable, so nothing breaks either way.
    func movePackToCore(_ packID: String) async {
        let cache = InstrumentBankCache.shared
        cache.removeFull(packID: packID)
        var availability = InstrumentLibrary.shared.availability
        availability.installedPacks[packID] = nil
        let ids = Set(project.tracks.compactMap(\.studioSound)).filter { id in InstrumentCatalog.entry(id)?.full?.packID == packID }
        guard !ids.isEmpty else { return }
        var dropped: Set<String> = []
        for id in ids.sorted() {
            if let loaded = try? await InstrumentLoader.shared.load(id, availability: availability), loaded.bank.tier != .full {
                audio.samples.insertStudio(loaded.bank)
            } else {
                dropped.insert(id)
            }
        }
        if !dropped.isEmpty { audio.samples.retainStudio(audio.samples.studioSounds.subtracting(dropped)) }
        sync()
        var waited = 0
        while audio.pendingSnapshot, waited < 50 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
    }

    /// 59 · Packs changed (installed, removed, damaged): every bank of the open song whose tier
    /// changes is rebuilt in the background while the old one keeps playing, then swapped in at the
    /// next bar. A removed pack's streamed bank stays readable until no snapshot holds it.
    func refreshInstrumentTiers() {
        let library = InstrumentLibrary.shared
        let availability = library.availability
        let cache = InstrumentBankCache.shared
        for id in Set(project.tracks.compactMap(\.studioSound)) {
            guard let cached = cache.tier(of: id),
                  let wanted = InstrumentResolver.resolve(id, availability: availability, memory: cache.memory)?.tier,
                  wanted != cached else { continue }
            cache.remove(id)
            Task { @MainActor [weak self] in
                guard let loaded = try? await InstrumentLoader.shared.load(id, availability: availability), let self,
                      self.project.tracks.contains(where: { $0.studioSound == id }) else { return }
                self.audio.samples.insertStudio(loaded.bank)
                self.soundsChanged()
            }
        }
        // 84 · An instrument of the open song that had no bank at all (a pack-only one, or one that did not open) plays its
        // stand-in: now that its pack is here it is decoded too, not only at the song's next edit.
        prepareInstruments(for: project)
        // A waiting export starts once every pack it waits for plays, and stops waiting when one stops.
        guard !waitingForPacks.isEmpty else { return }
        switch ExportTier.wait(for: waitingForPacks, availability: availability) {
        case .waiting: break
        case .ready:
            waitingForPacks = []
            let start = pendingTierExport
            pendingTierExport = nil
            start?()
        case .stopped:
            waitingForPacks = []
            pendingTierExport = nil
        }
    }
}

/// 59 · A drum track's kit, set in the same edit as its pads (one Undo) through group C's
/// `Project.setKit` (choke groups included).
struct KitAssignment: Sendable {
    /// The recorded kit's catalog id; nil for a built-in kit.
    var id: String?
    /// Pads that keep the musician's own samples over the recorded kit.
    var ownPads: [Int]?

    /// The musician replaced `pads` on a drum track that plays a recorded kit: those pads keep their
    /// own sample over the kit. Loading a whole built-in kit (all 16 pads) leaves the recorded kit.
    static func markOwnPads(_ pads: [Int], on track: inout Track) {
        guard track.role == .drums, let kit = InstrumentCatalog.entry(track.studioSound), kit.isKit, !pads.isEmpty else { return }
        if Set(pads).count >= 16 {
            track.studioSound = nil
            track.studioKitOwnPads = nil
            return
        }
        track.studioKitOwnPads = Set(track.studioKitOwnPads ?? []).union(pads).sorted()
    }
}
