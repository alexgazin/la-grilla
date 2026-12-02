import Foundation
import MusicDomain

/// 59 · Sound packs from our own server (the default transport while there is no paid Apple
/// Developer account): `packs.json`, then each pack's one archive (`<id>-v<n>.tar`, group B) on a
/// background `URLSession`, so a download goes on while the app is closed. The base URL is
/// Info.plist `GrillaPackBaseURL` (`PackSourceChoice`).
///
/// - Pause cancels the transfer with resume data, kept next to the download; resume continues from
///   there. The server answers `Range` with 206 and sends an `ETag`, which resume data relies on.
/// - Cellular and Low Data Mode: each request says whether it may use them
///   (`allowsExpensiveNetworkAccess`), from the musician's choice; without it the transfer waits
///   for Wi-Fi.
/// - Anonymous HTTPS GET only; no credentials anywhere. The installer checks the archive's sha256
///   against `packs.json`, then every file inside against `pack.json`, whatever the transport says.
/// - A relaunch for background events finds the session by its identifier; a finished archive is
///   moved into place even before the app is in the foreground.
final class URLSessionPackSource: NSObject, PackSource, URLSessionDownloadDelegate, @unchecked Sendable {
    static let sessionIdentifier = "com.alexgazin.LaGrilla.packs"

    let base: URL
    let layout: PackLayout
    private let lock = NSLock()
    private var session: URLSession!
    private let catalogSession: URLSession
    private var packs: [String: SoundPack] = [:]
    private var jobs: [String: Job] = [:]
    private var cellularAllowed: Set<String> = []
    /// Tasks this side cancelled; their late callbacks are ignored.
    private var ignoredTasks: Set<Int> = []
    private var eventsFinished = false

    /// One pack's transfer and the stream that reports it. Its fields change only under the lock.
    final class Job: @unchecked Sendable {
        let pack: SoundPack
        var current: URLSessionDownloadTask?
        var continuation: AsyncThrowingStream<PackTransfer, Error>.Continuation?
        var pausing = false
        var failure: PackFailure?
        var reported = -1.0
        init(pack: SoundPack) { self.pack = pack }
    }

    init(base: URL, layout: PackLayout) {
        self.base = base
        self.layout = layout
        let foreground = URLSessionConfiguration.ephemeral
        foreground.timeoutIntervalForRequest = 20
        foreground.requestCachePolicy = .reloadIgnoringLocalCacheData
        catalogSession = URLSession(configuration: foreground)
        super.init()
        let background = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        background.isDiscretionary = false
        background.sessionSendsLaunchEvents = true
        background.httpMaximumConnectionsPerHost = 1
        // Each request narrows these (`allowsExpensiveNetworkAccess` from the musician's choice).
        background.allowsExpensiveNetworkAccess = true
        background.allowsConstrainedNetworkAccess = true
        session = URLSession(configuration: background, delegate: self, delegateQueue: nil)
        // A relaunch for background events can come before `catalog()`: know the packs already.
        if let data = try? Data(contentsOf: layout.catalogCache), let cached = try? PackCatalog.decode(data) {
            packs = Dictionary(cached.packs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    var supportsPause: Bool { true }
    var controlsCellular: Bool { true }

    // MARK: Catalog

    /// `packs.json`; offline it falls back to the last copy, so installed packs still show.
    func catalog() async throws -> [SoundPack] {
        let url = base.appendingPathComponent(PackSourceChoice.catalogFile)
        let list: [SoundPack]
        do {
            let (data, response) = try await catalogSession.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PackSourceError(.unavailable) }
            list = try PackCatalog.decode(data).packs
            try? layout.prepare()
            try? data.write(to: layout.catalogCache, options: .atomic)
        } catch {
            guard let data = try? Data(contentsOf: layout.catalogCache), let cached = try? PackCatalog.decode(data) else { throw error }
            list = cached.packs
        }
        lock.withLock { packs = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        return list
    }

    func localVersion(_ id: String) async -> Int? {
        guard let pack = lock.withLock({ packs[id] }), (try? files(id)) != nil else { return nil }
        return pack.version
    }

    func setCellularAllowed(_ allowed: Bool, for id: String) {
        lock.withLock { if allowed { cellularAllowed.insert(id) } else { cellularAllowed.remove(id) } }
    }

    // MARK: Transfers

    func download(_ id: String) -> AsyncThrowingStream<PackTransfer, Error> {
        AsyncThrowingStream { continuation in
            let attached: (job: Job, running: Bool)? = lock.withLock {
                guard let pack = packs[id] else { return nil }
                let job = jobs[id].flatMap { $0.pack.version == pack.version ? $0 : nil } ?? Job(pack: pack)
                job.continuation = continuation
                job.pausing = false
                job.failure = nil
                job.reported = -1
                jobs[id] = job
                return (job, job.current != nil)
            }
            guard let attached else { continuation.finish(throwing: PackSourceError(.unavailable)); return }
            continuation.onTermination = { [weak self] _ in self?.detach(id, job: attached.job) }
            continuation.yield(.began)
            if !attached.running { self.advance(id) }
        }
    }

    private func detach(_ id: String, job: Job) {
        lock.withLock { if jobs[id] === job { job.continuation = nil } }
    }

    /// Finishes when the archive (or its unpacked files) is already here, else downloads it.
    private func advance(_ id: String) {
        if let files = try? files(id) {
            let continuation: AsyncThrowingStream<PackTransfer, Error>.Continuation? = lock.withLock {
                defer { jobs[id] = nil }
                return jobs[id]?.continuation
            }
            continuation?.yield(.progress(1))
            continuation?.yield(.finished(files))
            continuation?.finish()
            return
        }
        let task: URLSessionDownloadTask? = lock.withLock {
            guard let job = jobs[id], !job.pausing, job.current == nil else { return nil }
            return makeTask(job)
        }
        task?.resume()
    }

    /// The archive's download task: from its resume data when a pause left some, else a plain
    /// GET of `<base>/<id>-v<n>.tar`. Call with the lock held.
    private func makeTask(_ job: Job) -> URLSessionDownloadTask {
        let folder = layout.downloads(job.pack.id, job.pack.version)
        let resume = Self.resumeURL(folder: folder)
        let task: URLSessionDownloadTask
        if let data = try? Data(contentsOf: resume) {
            task = session.downloadTask(withResumeData: data)
        } else {
            var request = URLRequest(url: base.appendingPathComponent(job.pack.archiveName))
            let cellular = cellularAllowed.contains(job.pack.id)
            request.allowsExpensiveNetworkAccess = cellular
            request.allowsConstrainedNetworkAccess = cellular
            task = session.downloadTask(with: request)
        }
        try? FileManager.default.removeItem(at: resume)
        task.taskDescription = Self.describe(id: job.pack.id, version: job.pack.version)
        if job.pack.downloadBytes > 0 { task.countOfBytesClientExpectsToReceive = job.pack.downloadBytes }
        job.current = task
        return task
    }

    func pause(_ id: String) async {
        let (task, continuation, folder, fraction): (URLSessionDownloadTask?, AsyncThrowingStream<PackTransfer, Error>.Continuation?, URL?, Double) = lock.withLock {
            guard let job = jobs[id] else { return (nil, nil, nil, 0) }
            job.pausing = true
            if job.current == nil { let continuation = job.continuation; job.continuation = nil; return (nil, continuation, nil, 0) }
            return (job.current, nil, layout.downloads(id, job.pack.version), max(0, job.reported))
        }
        continuation?.yield(.paused)
        continuation?.finish()
        guard let task, let folder else { return }
        let data = await task.cancelByProducingResumeData()
        if let data { Self.saveResume(data, folder: folder, fraction: fraction) }
    }

    func cancel(_ id: String) async {
        let (task, continuation): (URLSessionDownloadTask?, AsyncThrowingStream<PackTransfer, Error>.Continuation?) = lock.withLock {
            let job = jobs.removeValue(forKey: id)
            if let task = job?.current { ignoredTasks.insert(task.taskIdentifier) }
            return (job?.current, job?.continuation)
        }
        task?.cancel()
        continuation?.finish()
        for other in await session.allTasks where Self.parse(other.taskDescription)?.id == id {
            lock.withLock { _ = ignoredTasks.insert(other.taskIdentifier) }
            other.cancel()
        }
        try? FileManager.default.removeItem(at: layout.downloads(id))
    }

    func remove(_ id: String) async throws {
        let folder = layout.downloads(id)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// The unpacked files once the installer has checked the archive, else the whole archive.
    func files(_ id: String) throws -> PackFiles {
        guard let pack = lock.withLock({ packs[id] }) else { throw PackSourceError(.unavailable) }
        return try PackFiles.downloaded(pack, in: layout.downloads(pack.id, pack.version))
    }

    /// After a relaunch: a running background task, a paused transfer with resume data, or the
    /// archive already here.
    func pending(_ id: String) async -> PackPending {
        guard let pack = lock.withLock({ packs[id] }) else { return .none }
        let tasks = await session.allTasks.compactMap { $0 as? URLSessionDownloadTask }
        if let task = tasks.first(where: { Self.parse($0.taskDescription)?.id == id && $0.state == .running }) {
            lock.withLock {
                let job = jobs[id] ?? Job(pack: pack)
                job.current = task
                jobs[id] = job
            }
            let expected = max(task.countOfBytesExpectedToReceive, pack.downloadBytes)
            return .transferring(fraction: expected > 0 ? min(0.99, Double(task.countOfBytesReceived) / Double(expected)) : 0)
        }
        if (try? files(id)) != nil { return .finished }
        let folder = layout.downloads(id, pack.version)
        guard FileManager.default.fileExists(atPath: Self.resumeURL(folder: folder).path) else { return .none }
        let fraction = (try? String(contentsOf: Self.fractionURL(folder: folder), encoding: .utf8)).flatMap(Double.init) ?? 0
        return .paused(fraction: fraction)
    }

    // MARK: Background events

    /// Waits until the session has delivered the events it woke the app for (SwiftUI
    /// `.backgroundTask(.urlSession(_:))`), at most 25 s.
    func waitForBackgroundEvents() async {
        for _ in 0..<250 {
            let finished = lock.withLock { () -> Bool in defer { eventsFinished = false }; return eventsFinished }
            if finished { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.withLock { eventsFinished = true }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = Self.parse(downloadTask.taskDescription)?.id else { return }
        let report: (AsyncThrowingStream<PackTransfer, Error>.Continuation, Double)? = lock.withLock {
            guard let job = jobs[id], job.current === downloadTask, let continuation = job.continuation else { return nil }
            let expected = max(totalBytesExpectedToWrite, job.pack.downloadBytes)
            guard expected > 0 else { return nil }
            let fraction = min(0.999, Double(totalBytesWritten) / Double(expected))
            guard fraction - job.reported >= 0.005 else { return nil }
            job.reported = fraction
            return (continuation, fraction)
        }
        if let report { report.0.yield(.progress(report.1)) }
    }

    /// Moves the finished archive into place before returning (the system deletes `location` after).
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let info = Self.parse(downloadTask.taskDescription) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let failure: PackFailure = [403, 404, 410].contains(status) ? .unavailable : .network
            lock.withLock { jobs[info.id]?.failure = failure }
            return
        }
        let pack = lock.withLock { packs[info.id] }
        let name = pack.map(\.archiveName) ?? "\(info.id)-v\(info.version).tar"
        let destination = layout.downloads(info.id, info.version).appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            lock.withLock { jobs[info.id]?.failure = .storage }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let info = Self.parse(task.taskDescription) else { return }
        let folder = layout.downloads(info.id, info.version)
        lock.lock()
        let reported = max(0, jobs[info.id]?.reported ?? 0)
        if let data = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            Self.saveResume(data, folder: folder, fraction: reported)
        }
        if ignoredTasks.remove(task.taskIdentifier) != nil { lock.unlock(); return }
        // A relaunch for background events: rebuild the job from the task.
        if jobs[info.id] == nil, error == nil, let pack = packs[info.id], pack.version == info.version { jobs[info.id] = Job(pack: pack) }
        guard let job = jobs[info.id] else { lock.unlock(); return }
        if job.current === task || job.current == nil { job.current = nil }
        if job.pausing {
            let continuation = job.continuation
            job.continuation = nil
            lock.unlock()
            continuation?.yield(.paused)
            continuation?.finish()
            return
        }
        if let failure = error.map(Self.failure(for:)) ?? job.failure {
            let continuation = job.continuation
            job.continuation = nil
            job.failure = nil
            lock.unlock()
            continuation?.finish(throwing: PackSourceError(failure))
            return
        }
        lock.unlock()
        advance(info.id)
    }

    func urlSession(_ session: URLSession, taskIsWaitingForConnectivity task: URLSessionTask) {
        guard let id = Self.parse(task.taskDescription)?.id else { return }
        let continuation = lock.withLock { jobs[id]?.continuation }
        continuation?.yield(.paused)
    }

    // MARK: Helpers

    static func failure(for error: Error) -> PackFailure {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return .storage }
        guard error.domain == NSURLErrorDomain else { return .unknown }
        switch error.code {
        case NSURLErrorTimedOut: return .timeout
        case NSURLErrorCannotWriteToFile, NSURLErrorCannotCreateFile: return .storage
        case NSURLErrorFileDoesNotExist, NSURLErrorResourceUnavailable: return .unavailable
        default: return .network
        }
    }

    static func describe(id: String, version: Int) -> String { "\(id)\n\(version)" }

    static func parse(_ description: String?) -> (id: String, version: Int)? {
        let parts = description?.split(separator: "\n", omittingEmptySubsequences: false) ?? []
        guard parts.count == 2, let version = Int(parts[1]) else { return nil }
        return (String(parts[0]), version)
    }

    static func resumeURL(folder: URL) -> URL { folder.appendingPathComponent(".resume") }
    static func fractionURL(folder: URL) -> URL { folder.appendingPathComponent(".resume-fraction") }

    static func saveResume(_ data: Data, folder: URL, fraction: Double) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: resumeURL(folder: folder), options: .atomic)
        try? String(fraction).write(to: fractionURL(folder: folder), atomically: true, encoding: .utf8)
    }

    static func size(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true,
              let size = values.fileSize else { return nil }
        return Int64(size)
    }
}
