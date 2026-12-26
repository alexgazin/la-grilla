import BackgroundTasks
import Foundation
import MusicDomain
import os
import UIKit
import UserNotifications

/// 61 · The separations of "Any song" (BUILD61_ARCHITECT §A1.4, design §1.2–§1.6; group T owns this file).
///
/// One job at a time on its own thread (`StemRunner`): honest time and space before it starts, the model downloaded
/// first when it is missing, heat and Low Power Mode slowing it down, a `BGContinuedProcessingTask` (iOS 26) so the
/// system shows its progress and lets it finish when La Grilla is left, and a checkpoint after every segment so a
/// stopped, expired or killed job continues from the last finished segment. When the system refuses the background
/// task the progress screen says so and the job continues when the app comes back.
///
/// UI tests (`--stems-fixture`, `--stems-model`) replace the separation with the fixture engine and a synthetic song:
/// nothing here is presented as a real recording.
@MainActor @Observable
final class StemSeparator {
    static let shared = StemSeparator()

    /// The check page's song: copied into the library, probed, its quick tempo.
    struct Candidate: Equatable, Identifiable {
        var sha256: String
        var file: URL?
        var info: SongInfo
        var bpm: Double?
        var fixture: StemFixture?
        var id: String { sha256 }
        var check: StemSeparation.SourceCheck { StemSeparation.check(seconds: info.duration) }
        var needsRange: Bool { StemProject.needsRange(seconds: info.duration, bpm: bpm) }
    }

    /// The running (or last) job.
    struct Job: Equatable {
        var record: StemSetRecord
        var detect: StemDetect
        var progress: StemRunProgress
        var started: Date
        var finishedIn: Double?
        var failure: StemSeparationFailure?
        var analysing = false
        var smallChunks = false
        var id: String { record.id }
        var done: Int { progress.done }
        var total: Int { progress.total }
        var percent: Int { StemSeparation.percent(done: progress.done, total: progress.total) }
        var isRunning: Bool { finishedIn == nil && failure == nil && (record.state.isActive || analysing) }
    }

    /// Banners while separating (design §1.5).
    enum Notice: String, CaseIterable { case thermal, lowPower = "low-power", battery, slowDevice = "slow-device" }

    private(set) var records: [StemSetRecord] = []
    private(set) var job: Job?
    private(set) var notices: [Notice] = []
    /// The progress screen was minimized: the studio shows `studio.stems-progress`.
    var minimized = false
    /// The system took the job as a continued-processing task (nil until a job asked).
    private(set) var backgroundAccepted: Bool?
    /// Bytes the library takes.
    private(set) var libraryBytes: Int64 = 0

    let launch = Build61Launch.current
    let store: StemStore?
    let deviceClass: StemDeviceClass
    let physicalMemory = ProcessInfo.processInfo.physicalMemory
    var model: StemsModelStore { StemsModelStore.shared }
    /// UI tests ask for the fixture engine with `--stems-fixture` or `--stems-model`.
    var usesFixture: Bool { launch.uiTesting && (launch.stemsFixture != nil || launch.stemsModel != nil) }
    var fixture: StemFixture { StemFixture.named(launch.stemsFixture) }

    @ObservationIgnored private var stopFlag: StemStopFlag?
    @ObservationIgnored private var backgroundTask: BGContinuedProcessingTask?
    @ObservationIgnored private var registered: Set<String> = []
    @ObservationIgnored private var runNumber = 0
    @ObservationIgnored private var oomFixtureFailed = false

    init() {
        let folder = Luz.uiTesting ? "Stems-UITests" : StemLibrary.folder
        let store = try? StemStore.applicationSupport(folder: folder)
        if Luz.uiTesting, let store { try? FileManager.default.removeItem(at: store.root) }
        try? store?.prepare()
        self.store = store
        StemLibrary.location = store
        deviceClass = StemDeviceClass.from(identifier: Self.machine, physicalMemory: ProcessInfo.processInfo.physicalMemory)
        model.onReady = { [weak self] in self?.modelArrived() }
        refresh()
    }

    static var machine: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }

    // MARK: The library

    func refresh() {
        guard let store else { records = []; return }
        var found = store.records()
        // A job that was running when the app went away is stopped at its last checkpoint.
        for index in found.indices where found[index].state.isActive && found[index].id != job?.id {
            if case .separating(let done, let total) = found[index].state { found[index].state = .stopped(at: done, total: total) }
            else { found[index].state = .stopped(at: 0, total: max(1, StemSeparation.segments(seconds: found[index].range.duration))) }
            try? store.save(found[index])
        }
        records = found
        libraryBytes = store.usedBytes()
    }

    /// The record a song's lane plays, when it is in the library.
    func record(_ id: String) -> StemSetRecord? { records.first { $0.id == id } }

    // MARK: Choosing a song

    /// A file from the importer, Files, "Open in…" or Share: copied into the library (by content), then probed.
    func prepare(_ url: URL) async throws -> Candidate {
        guard let store else { throw StemSeparationFailure.space }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try await SongProbe.probe(url)
        let imported = try await Task.detached(priority: .userInitiated) { () throws -> (sha256: String, file: URL, bytes: Int64) in
            do { return try store.importSource(url) } catch { throw StemSeparationFailure.unreadable }
        }.value
        var candidate = Candidate(sha256: imported.sha256, file: imported.file, info: info, bpm: nil)
        if StemSeparation.check(seconds: info.duration) != .tooShort {
            let range = StemRange(start: 0, end: min(info.duration, StemNotes.windowSeconds))
            candidate.bpm = await Task.detached(priority: .userInitiated) { () -> Double? in
                guard let source = try? await AVStemSource.open(imported.file, range: range) else { return nil }
                return try? StemAnalyzer.quickTempo(source)
            }.value
        }
        return candidate
    }

    /// The UI fixture's song (no file: a synthetic pad and click, never presented as a recording).
    func prepareFixture() throws -> Candidate {
        let fixture = self.fixture
        if let failure = fixture.checkFailure, failure != .space { throw failure }
        let info = SongInfo(title: fixture.title, duration: fixture.seconds, format: "WAV", sampleRate: 44_100, bytes: Int64(fixture.seconds * 176_400))
        return Candidate(sha256: fixture.sha256, file: nil, info: info, bpm: fixture.bpm, fixture: fixture)
    }

    /// Free space where the stems go.
    var freeBytes: Int64 {
        if usesFixture, fixture.checkFailure == .space { return 300_000_000 }
        return store.map { TakeSpace.freeBytes(at: $0.root) } ?? 0
    }
    /// The model's download when it is not installed yet (nil when it is).
    var missingModelBytes: Int64? { model.isReady ? nil : model.downloadBytes }

    /// The check before starting (space; the memory check is the job's own).
    func spaceFailure(seconds: Double, layout: StemLayout) -> StemSeparationFailure? {
        StemSpace.fits(seconds: seconds, layout: layout, modelBytes: missingModelBytes, freeBytes: freeBytes) ? nil : .space
    }

    // MARK: Running

    /// Starts separating `candidate` (`range` of it, in `layout`), downloading the model first when it is missing.
    func start(_ candidate: Candidate, layout: StemLayout, range: StemRange, detect: StemDetect) {
        guard let store, job?.isRunning != true else { return }
        var record = StemSetRecord(sourceSha256: candidate.sha256, title: candidate.info.title, sourceExtension: candidate.file?.pathExtension ?? "wav",
                                   sourceBytes: candidate.info.bytes, sourceDuration: candidate.info.duration, range: range, layout: layout)
        if let failure = spaceFailure(seconds: range.duration, layout: layout) {
            job = Job(record: record, detect: detect, progress: StemRunProgress(phase: .reading, done: 0, total: 0, segmentSeconds: []), started: Date(), failure: failure)
            return
        }
        let total = max(1, StemSeparation.segments(seconds: range.duration))
        var machine = StemJobMachine()
        machine.send(.start(modelReady: model.isReady, total: total))
        record.state = machine.state
        try? store.save(record)
        job = Job(record: record, detect: detect, progress: StemRunProgress(phase: .reading, done: 0, total: total, segmentSeconds: []), started: Date())
        refresh()
        if model.isReady { run() } else { model.download() }
    }

    /// "Continue" on a stopped song (design §1.2 `stems.recent.<id>.resume`, §1.5 `stems.resume`); `smallChunks` after
    /// "Not enough memory".
    func resume(_ record: StemSetRecord, smallChunks: Bool = false) {
        guard let store, job?.isRunning != true else { return }
        var machine = StemJobMachine(state: record.state)
        let done: Int
        if case .stopped(let at, _) = record.state { done = at } else { done = 0 }
        if case .failed = record.state { machine = StemJobMachine(state: .stopped(at: done, total: max(1, StemSeparation.segments(seconds: record.range.duration)))) }
        guard machine.send(.resume(done: done, modelReady: model.isReady)) || machine.send(.start(modelReady: model.isReady, total: max(1, StemSeparation.segments(seconds: record.range.duration)))) else { return }
        var resumed = record
        resumed.state = machine.state
        try? store.save(resumed)
        job = Job(record: resumed, detect: job?.id == record.id ? job!.detect : StemDetect(),
                  progress: StemRunProgress(phase: .separating, done: done, total: machine.total, segmentSeconds: []), started: Date(),
                  smallChunks: smallChunks)
        refresh()
        if model.isReady { run() } else { model.download() }
    }

    /// "Try again" after "Not enough memory": smaller attention chunks (slower, smaller).
    func retry() {
        guard let current = job, let failure = current.failure, failure != .space, failure != .model else { return }
        var record = current.record
        if case .failed = record.state {} else { record.state = .failed(reason: failure.rawValue) }
        resume(record, smallChunks: failure == .memory || current.smallChunks)
    }

    /// "Stop" (and the system's cancel): finished segments are kept.
    func stop() { stopFlag?.stop() }

    private func modelArrived() {
        guard var current = job, current.record.state == .waitingForModel else { return }
        current.record.state = .separating(done: current.done, total: max(1, current.total))
        job = current
        try? store?.save(current.record)
        run()
    }

    private func run() {
        guard let store, var current = job else { return }
        let folder = store.setFolder(current.record)
        let record = current.record
        let detect = current.detect
        let flag = StemStopFlag()
        stopFlag = flag
        current.failure = nil
        current.started = Date()
        job = current
        updateNotices()
        let factory: StemEngineFactory
        let source: @Sendable () async throws -> StemSourceReading
        let quality: StemResampler.Quality
        if usesFixture {
            let fixture = self.fixture
            let fails = fixture.failsAtSegment != nil && !oomFixtureFailed
            if fails { oomFixtureFailed = true }
            factory = FixtureStemEngineFactory(weights: fixture.weights, secondsPerSegment: fixture.secondsPerSegment,
                                               failAt: fails ? fixture.failsAtSegment : nil, failure: .memory)
            source = { ProceduralStemSource(seconds: record.range.duration, bpm: fixture.bpm ?? 120) }
            quality = .draft
        } else {
            guard let modelURL = model.modelURL() else { fail(.model); return }
            let thermal = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            let threads = deviceClass.threads(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, thermalSerious: thermal)
            let rows = current.smallChunks ? StemBudget.smallAttentionRows : StemBudget.attentionRows
            let available = Int64(os_proc_available_memory())
            if available > 0, !StemBudget.memoryFits(availableBytes: available, deviceClass: deviceClass, smallChunks: current.smallChunks) { fail(.memory); return }
            factory = LGStemEngineFactory(modelURL: modelURL, threads: threads, attentionRows: rows)
            guard let file = store.source(of: record) else { fail(.gone); return }
            source = { try await AVStemSource.open(file, range: record.range) }
            quality = .studio
        }
        submitBackgroundTask(for: record)
        let analysis = usesFixture ? fixture.analysis : nil
        let modelPack = model.pack
        let modelLayout = model.modelLayout
        // The separator is a singleton: the worker reaches it through `shared` on the main actor (no captured self).
        Task.detached(priority: .userInitiated) {
            let reading: StemSourceReading
            do { reading = try await source() } catch {
                let failure = (error as? StemSeparationFailure) ?? .unreadable
                await MainActor.run { StemSeparator.shared.fail(failure) }
                return
            }
            let runner = StemRunner(record: record, folder: folder, source: reading, factory: factory, quality: quality)
            let thread = Thread {
                let outcome: Result<StemRunOutcome, Error> = Result {
                    try runner.run(progress: { update in Task { @MainActor in StemSeparator.shared.progressed(update) } },
                                   shouldStop: { flag.isStopped }, pause: { StemSeparator.pause() })
                }
                var found: StemAnalysis?
                if case .success(.finished(let files)) = outcome {
                    var finished = record; finished.stems = files; finished.state = .ready
                    Task { @MainActor in StemSeparator.shared.job?.analysing = true }
                    if let fixtureAnalysis = analysis { found = StemSeparator.measured(fixtureAnalysis, files: files, detect: detect) }
                    else { found = try? StemAnalyzer.analyze(finished, folder: folder, detect: detect) }
                }
                var engineRefused = false
                if case .failure(let error) = outcome, (error as? StemSeparationFailure) == .engine, let modelLayout {
                    engineRefused = StemsModelStore.verifyModel(modelPack, layout: modelLayout)
                }
                let result = outcome
                let analysisResult = found
                Task { @MainActor in StemSeparator.shared.ended(result, analysis: analysisResult, engineRefusedHealthyModel: engineRefused) }
            }
            thread.qualityOfService = .userInitiated
            thread.stackSize = 1 << 22
            thread.start()
        }
    }

    /// The fixture's analysis, as far as "Find right away" asked, with the instrumental check of the stems written.
    nonisolated static func measured(_ analysis: StemAnalysis, files: [StemFile], detect: StemDetect) -> StemAnalysis {
        var result = analysis
        if !detect.tempo { result.bpm = nil; result.firstBeat = nil; result.beats = nil }
        if !detect.key { result.keys = nil }
        if !detect.chords { result.chords = nil }
        let loudest = files.map(\.rmsDB).max() ?? -120
        if let vocals = files.first(where: { $0.kind == .vocals }), vocals.rmsDB < loudest - StemAnalyzer.instrumentalGapDB { result.instrumental = true }
        return result
    }

    /// Seconds to wait before the next segment: 2 s when the iPhone is hot, longer while critical.
    nonisolated static func pause() -> Double {
        switch ProcessInfo.processInfo.thermalState {
        case .critical: 10
        case .serious: 2
        default: 0
        }
    }

    private func progressed(_ update: StemRunProgress) {
        guard var current = job else { return }
        current.progress = update
        if update.phase == .separating, update.total > 0, current.record.state != .separating(done: update.done, total: update.total) {
            current.record.state = .separating(done: update.done, total: update.total)
            try? store?.save(current.record)
        }
        job = current
        updateNotices()
        updateBackgroundTask()
    }

    private func fail(_ failure: StemSeparationFailure) {
        guard var current = job else { return }
        current.failure = failure
        current.analysing = false
        let done = current.done
        if failure == .stopped {
            current.record.state = .stopped(at: done, total: max(1, current.total))
        } else {
            current.record.state = .failed(reason: failure.rawValue)
        }
        try? store?.save(current.record)
        job = current
        if failure == .model { model.markDamaged() }
        finishBackgroundTask(success: false)
        refresh()
    }

    private func ended(_ outcome: Result<StemRunOutcome, Error>, analysis: StemAnalysis?, engineRefusedHealthyModel: Bool) {
        stopFlag = nil
        switch outcome {
        case .success(.stopped(let done, let total)):
            guard var current = job else { return }
            current.record.state = .stopped(at: done, total: max(1, total == 0 ? current.total : total))
            current.progress.done = done
            try? store?.save(current.record)
            job = current
            finishBackgroundTask(success: false)
            refresh()
        case .success(.finished(let files)):
            guard var current = job else { return }
            current.record.stems = files
            current.record.analysis = analysis
            current.record.state = .ready
            current.analysing = false
            current.finishedIn = Date().timeIntervalSince(current.started)
            current.progress.done = current.progress.total
            try? store?.save(current.record)
            job = current
            Luz.Haptics.success()
            finishBackgroundTask(success: true)
            notifyReady(current.record.title)
            refresh()
        case .failure(let error):
            let failure = (error as? StemSeparationFailure) ?? .unreadable
            fail(failure == .engine && !engineRefusedHealthyModel && !usesFixture ? .model : failure)
        }
    }

    private func updateNotices() {
        var found: [Notice] = []
        let info = ProcessInfo.processInfo
        if info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { found.append(.thermal) }
        if info.isLowPowerModeEnabled { found.append(.lowPower) }
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        if device.batteryState == .unplugged, device.batteryLevel >= 0, device.batteryLevel < 0.2 { found.append(.battery) }
        if StemBudget.slowNotice(deviceClass, physicalMemory: physicalMemory) { found.append(.slowDevice) }
        if usesFixture { found = [] }
        notices = Array(found.prefix(1))
    }
    /// Battery percent for the battery banner.
    var batteryPercent: Int { Int((max(0, UIDevice.current.batteryLevel) * 100).rounded()) }

    // MARK: Time

    /// Seconds left once measured (rounded as the design asks), nil while the class estimate stands.
    var remainingSeconds: Int? {
        guard let current = job, current.isRunning else { return nil }
        let left = StemETA.remainingSeconds(done: current.done, total: current.total, segmentSeconds: current.progress.segmentSeconds)
        return left.map { seconds in StemETA.rounded(seconds) }
    }
    /// The class estimate before starting ("about 2–3 min").
    func estimate(seconds: Double) -> ClosedRange<Int> { deviceClass.estimateMinutes(seconds: seconds) }

    // MARK: Results

    /// "Open the song": a new song from the set (the open song is saved first, as when switching songs).
    func openSong(_ record: StemSetRecord, session: Session) async {
        var song: Project
        do { song = try StemProject.make(record: record, layout: record.layout, analysis: record.analysis) }
        catch StemProjectError.tooLong {
            var flat = record.analysis ?? StemAnalysis(); flat.bpm = nil
            guard let made = try? StemProject.make(record: record, layout: record.layout, analysis: flat) else { return }
            song = made
        } catch { session.message = error.localizedDescription; return }
        song.name = String(record.title.prefix(120))
        // UI tests (`vocals-lyrics`): the song comes with its words, so karaoke has lines to fit to the vocals.
        if usesFixture, let words = fixture.lyrics, !song.sections.isEmpty { song.sections[0].lyrics = words }
        if await session.saveNewProject(song) {
            minimized = false
            StemsWelcome.offer(song.id)
            session.sheet = nil
        }
    }

    /// "Remove stems (keep the original)".
    func removeStems(_ record: StemSetRecord) {
        guard job?.id != record.id || job?.isRunning != true else { return }
        _ = try? store?.removeStems(record)
        if job?.id == record.id { job = nil }
        refresh()
    }
    /// "Remove completely": the original and every set made from it.
    func removeCompletely(_ record: StemSetRecord) {
        guard job?.isRunning != true || job?.record.sourceSha256 != record.sourceSha256 else { return }
        try? store?.removeCompletely(source: record.sourceSha256)
        if job?.record.sourceSha256 == record.sourceSha256 { job = nil }
        refresh()
    }
    func dismissJob() { if job?.isRunning != true { job = nil; minimized = false } }

    /// Plays a song's silent stem lanes again from the library (one edit).
    func relink(_ session: Session) -> Int {
        refresh()
        var count = 0
        let records = self.records
        let store = self.store
        session.edit { project in count = StemLibrary.relink(&project, records: records, exists: { ref in store?.exists(ref) ?? false }) }
        return count
    }

    // MARK: The system's progress and the "ready" notice

    private func submitBackgroundTask(for record: StemSetRecord) {
        runNumber += 1
        let identifier = "com.alexgazin.LaGrilla.stems.\(record.sourceSha256.prefix(12))-\(runNumber)"
        if !registered.contains(identifier) {
            registered.insert(identifier)
            _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { @Sendable task in
                let box = StemTaskBox(task: task)
                Task { @MainActor in StemSeparator.shared.adopt(box.task) }
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: systemTitle(record.title), subtitle: systemSubtitle())
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request); backgroundAccepted = true } catch { backgroundAccepted = false }
    }

    private func adopt(_ task: BGTask) {
        guard let task = task as? BGContinuedProcessingTask, job?.isRunning == true else { task.setTaskCompleted(success: false); return }
        backgroundTask = task
        task.expirationHandler = { @Sendable in Task { @MainActor in StemSeparator.shared.stop() } }
        task.progress.totalUnitCount = Int64(max(1, job?.total ?? 1))
        updateBackgroundTask()
    }

    private func updateBackgroundTask() {
        guard let task = backgroundTask, let current = job else { return }
        task.progress.totalUnitCount = Int64(max(1, current.total))
        task.progress.completedUnitCount = Int64(current.done)
        task.updateTitle(systemTitle(current.record.title), subtitle: systemSubtitle())
    }

    private func finishBackgroundTask(success: Bool) {
        backgroundTask?.setTaskCompleted(success: success)
        backgroundTask = nil
    }

    func systemTitle(_ title: String) -> String { StemsText.format("La Grilla: stems for “%@”", title) }
    func systemSubtitle() -> String {
        let percent = String(job?.percent ?? 0)
        guard let seconds = remainingSeconds else { return StemsText.format("%@%%", percent) }
        return StemsText.format("%@%% · about %@", percent, StemsText.duration(Double(seconds)))
    }

    /// The first "Minimize" asks for notifications (only here, only once).
    func askForNotificationsOnce() {
        let key = "stems.notify.asked"
        guard !Luz.uiTesting, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyReady(_ title: String) {
        guard !Luz.uiTesting, StemsNotify.enabled, UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = StemsText.format("Stems for “%@” are ready", title)
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "stems.ready.\(UUID().uuidString)", content: content, trigger: nil))
    }
}

extension StemsModelStore {
    /// The deep check (sha256 of the whole file) that tells a damaged model from an engine that refuses a healthy one.
    nonisolated static func verifyModel(_ pack: SoundPack, layout: PackLayout) -> Bool { ModelPacks.verify(pack, layout: layout) }
}

/// The stop request a running job reads between segments.
final class StemStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func stop() { lock.lock(); stopped = true; lock.unlock() }
}

/// BackgroundTasks hands over a non-Sendable task; it is only touched on the main actor.
private struct StemTaskBox: @unchecked Sendable { let task: BGTask }

/// The `Stems` table outside views (domain-free formatting for the runtime and its views).
enum StemsText {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Stems", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    /// "1 min 40 s", "45 s", "2 min" in the app's language.
    static func duration(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds.rounded())).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
    }
    /// "170 MB", "1.2 GB".
    static func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file) }
    /// "3:42".
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// "These are the song's stems" (`stems.welcome`): offered once for a song made from stems.
/// 84: the answer is kept in the defaults, which a view does not watch, and the song is on the screen before the offer is
/// written: the banner came only with the next change of the song, and "Got it" did not take it away. The counter tells
/// the views.
@MainActor @Observable final class StemsWelcome {
    private static let shared = StemsWelcome()
    private var changes = 0

    static func key(_ id: UUID) -> String { "stems.welcome." + id.uuidString }
    static func offer(_ id: UUID) { UserDefaults.standard.set(true, forKey: key(id)); shared.changes += 1 }
    static func pending(_ id: UUID) -> Bool {
        _ = shared.changes
        return UserDefaults.standard.bool(forKey: key(id))
    }
    static func dismiss(_ id: UUID) { UserDefaults.standard.removeObject(forKey: key(id)); shared.changes += 1 }
}

/// 61 · The UI fixtures of `--stems-fixture` (design §12): a synthetic song of known length and tempo, the fixture
/// engine's speed, and the failure each one shows.
struct StemFixture: Equatable {
    var name: String
    var seconds: Double
    var bpm: Double?
    var secondsPerSegment: Double
    var weights: [Float] = FixtureStemEngine.standardWeights
    var checkFailure: StemSeparationFailure?
    var failsAtSegment: Int?
    /// Words of the song's one part (`vocals-lyrics`).
    var lyrics: String?
    var title: String { "Fixture song" }
    /// A stable fake source hash per fixture (never a real file).
    var sha256: String {
        let seed = (try? AssetIntegrity.sha256(Data(("stems-fixture:" + name).utf8))) ?? String(repeating: "f", count: 64)
        return seed
    }
    var analysis: StemAnalysis {
        guard let bpm else { return StemAnalysis() }
        return StemAnalysis(bpm: bpm, firstBeat: 0, keys: [StemKeyCandidate(root: 9, minor: true, confidence: 0.8)],
                            chords: [StemChord(onset: 0, duration: 240 / bpm * 2, chord: Chord(root: 9, quality: .minor), confidence: 0.8),
                                     StemChord(onset: 240 / bpm * 2, duration: 240 / bpm * 2, chord: Chord(root: 5), confidence: 0.45)])
    }

    static func named(_ value: String?) -> StemFixture {
        let name = value ?? "ready"
        if name.hasPrefix("long-"), name.hasSuffix("-bars"), let bars = Int(name.dropFirst("long-".count).dropLast("-bars".count)) {
            return StemFixture(name: name, seconds: Double(bars), bpm: 240, secondsPerSegment: 0.02)   // a bar is 1 s at 240 BPM
        }
        switch name {
        // Eight chunks of five seconds: time to look at the progress, press Stop and answer the question while it runs.
        case "slow": return StemFixture(name: name, seconds: 45, bpm: 120, secondsPerSegment: 5)
        case "protected": return StemFixture(name: name, seconds: 12, bpm: 120, secondsPerSegment: 0.05, checkFailure: .protected)
        case "too-short": return StemFixture(name: name, seconds: 6, bpm: 120, secondsPerSegment: 0.05)
        case "no-space": return StemFixture(name: name, seconds: 12, bpm: 120, secondsPerSegment: 0.05, checkFailure: .space)
        case "oom": return StemFixture(name: name, seconds: 12, bpm: 120, secondsPerSegment: 0.05, failsAtSegment: 1)
        case "instrumental": return StemFixture(name: name, seconds: 12, bpm: 120, secondsPerSegment: 0.05, weights: FixtureStemEngine.instrumentalWeights)
        case "no-tempo": return StemFixture(name: name, seconds: 12, bpm: nil, secondsPerSegment: 0.05)
        case "vocals-lyrics":
            return StemFixture(name: name, seconds: 12, bpm: 120, secondsPerSegment: 0.05,
                               lyrics: "Morning light is on the water\nHold the note and let it go\nAll the rooms are full of singing\nTake it home and take it slow")
        default: return StemFixture(name: name, seconds: 12, bpm: 120, secondsPerSegment: 0.05)
        }
    }
}
