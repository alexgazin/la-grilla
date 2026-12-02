import Foundation
import MusicDomain

/// 59 · Sound packs from our own server (the default transport while there is no paid Apple
/// Developer account): `packs.json`, then `<pack>/v<n>/pack.json`, then each file, one at a time,
/// on a background `URLSession`, so a download goes on while the app is closed. The base URL is
/// Info.plist `GrillaPackBaseURL` (`PackSourceChoice`).
///
/// - Pause cancels the current file with resume data, kept next to it; resume continues from
///   there. The server answers `Range` with 206 and sends an `ETag`, which resume data relies on.
///   Files already complete (size matches `pack.json`) are never fetched again.
/// - Cellular and Low Data Mode: each request says whether it may use them
///   (`allowsExpensiveNetworkAccess`), from the musician's choice; without it the transfer waits
///   for Wi-Fi.
/// - Anonymous HTTPS GET only; no credentials anywhere. Every file is verified against
///   `pack.json` by the installer, whatever the transport says.
/// - A relaunch for background events finds the session by its identifier; finished files are
///   moved into place and the next file starts, even before the app is in the foreground.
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

    /// One pack's transfer: its files in order, the bytes so far, the stream that reports. Its
    /// fields change only under the source's lock.
    final class Job: @unchecked Sendable {
        let pack: SoundPack
        var manifest: PackManifest?
        var manifestBytes: Int64 = 0
        var doneBytes: Int64 = 0
        var current: URLSessionDownloadTask?
        var continuation: AsyncThrowingStream<PackTransfer, Error>.Continuation?
        var pausing = false
        var failure: PackFailure?
        var reported = -1.0
        init(pack: SoundPack) { self.pack = pack }
        var totalBytes: Int64 { (manifest?.totalBytes ?? 0) + manifestBytes }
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
            continuation.onTermination = { [weak self] _ in self?.detach(id, continuation: attached.job) }
            continuation.yield(.began)
            if !attached.running { self.advance(id) }
        }
    }

    private func detach(_ id: String, continuation job: Job) {
        lock.withLock { if jobs[id] === job { job.continuation = nil } }
    }

    /// Starts the next file the download area lacks, or finishes the pack.
    private func advance(_ id: String) {
        lock.lock()
        guard let job = jobs[id], !job.pausing, job.current == nil else { lock.unlock(); return }
        let folder = layout.downloads(id, job.pack.version)
        if job.manifest == nil, let data = try? Data(contentsOf: folder.appendingPathComponent(PackManifest.fileName)),
           let manifest = try? PackManifest.decode(data), manifest.id == id, manifest.version == job.pack.version {
            job.manifest = manifest
            job.manifestBytes = Int64(data.count)
        }
        guard let manifest = job.manifest else {
            let task = makeTask(job, path: PackManifest.fileName, bytes: nil, folder: folder)
            lock.unlock(); task.resume(); return
        }
        var done = job.manifestBytes
        var next: PackFileEntry?
        for entry in manifest.files {
            if Self.size(of: folder.appendingPathComponent(entry.path)) == entry.bytes { done += entry.bytes } else if next == nil { next = entry }
        }
        job.doneBytes = done
        guard let next else {
            let continuation = job.continuation
            jobs[id] = nil
            lock.unlock()
            continuation?.yield(.progress(1))
            continuation?.yield(.finished(PackFiles(root: folder, manifest: manifest)))
            continuation?.finish()
            return
        }
        let task = makeTask(job, path: next.path, bytes: next.bytes, folder: folder)
        lock.unlock()
        task.resume()
    }

    /// A download task for one file: from its resume data when a pause left some, else a plain
    /// GET. Call with the lock held.
    private func makeTask(_ job: Job, path: String, bytes: Int64?, folder: URL) -> URLSessionDownloadTask {
        let resume = Self.resumeURL(folder: folder, path: path)
        let task: URLSessionDownloadTask
        if let data = try? Data(contentsOf: resume) {
            task = session.downloadTask(withResumeData: data)
        } else {
            var request = URLRequest(url: base.appendingPathComponent(job.pack.folder + path))
            let cellular = cellularAllowed.contains(job.pack.id)
            request.allowsExpensiveNetworkAccess = cellular
            request.allowsConstrainedNetworkAccess = cellular
            task = session.downloadTask(with: request)
        }
        try? FileManager.default.removeItem(at: resume)
        task.taskDescription = Self.describe(id: job.pack.id, version: job.pack.version, path: path)
        if let bytes { task.countOfBytesClientExpectsToReceive = bytes }
        job.current = task
        return task
    }

    func pause(_ id: String) async {
        let (task, continuation, folder): (URLSessionDownloadTask?, AsyncThrowingStream<PackTransfer, Error>.Continuation?, URL?) = lock.withLock {
            guard let job = jobs[id] else { return (nil, nil, nil) }
            job.pausing = true
            if job.current == nil { let continuation = job.continuation; job.continuation = nil; return (nil, continuation, nil) }
            return (job.current, nil, layout.downloads(id, job.pack.version))
        }
        continuation?.yield(.paused)
        continuation?.finish()
        guard let task, let folder, let path = Self.parse(task.taskDescription)?.path else { return }
        let data = await task.cancelByProducingResumeData()
        if let data { Self.saveResume(data, folder: folder, path: path) }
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

    func files(_ id: String) throws -> PackFiles {
        guard let pack = lock.withLock({ packs[id] }) else { throw PackSourceError(.unavailable) }
        let folder = layout.downloads(pack.id, pack.version)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(PackManifest.fileName)),
              let manifest = try? PackManifest.decode(data) else { throw PackSourceError(.unavailable) }
        let files = PackFiles(root: folder, manifest: manifest)
        guard files.files.values.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { throw PackSourceError(.unavailable) }
        return files
    }

    /// After a relaunch: a running background task, a paused file with resume data, or every
    /// file already here.
    func pending(_ id: String) async -> PackPending {
        guard let pack = lock.withLock({ packs[id] }) else { return .none }
        let tasks = await session.allTasks.compactMap { $0 as? URLSessionDownloadTask }
        if let task = tasks.first(where: { Self.parse($0.taskDescription)?.id == id && $0.state == .running }) {
            let job: Job = lock.withLock {
                let job = jobs[id] ?? Job(pack: pack)
                job.current = task
                jobs[id] = job
                return job
            }
            return .transferring(fraction: estimate(job))
        }
        if (try? files(id)) != nil { return .finished }
        let folder = layout.downloads(id, pack.version)
        let resumes = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(".resume").path)) ?? []
        guard !resumes.isEmpty else { return .none }
        return .paused(fraction: estimate(lock.withLock { jobs[id] ?? Job(pack: pack) }))
    }

    /// The share of the pack's bytes already in the download area.
    private func estimate(_ job: Job) -> Double {
        let folder = layout.downloads(job.pack.id, job.pack.version)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(PackManifest.fileName)),
              let manifest = try? PackManifest.decode(data), manifest.totalBytes > 0 else { return 0 }
        let done = manifest.files.reduce(Int64(0)) { sum, entry in
            sum + (Self.size(of: folder.appendingPathComponent(entry.path)) == entry.bytes ? entry.bytes : 0)
        }
        return min(0.99, Double(done) / Double(manifest.totalBytes))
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
            guard let job = jobs[id], job.current === downloadTask, let continuation = job.continuation, job.totalBytes > 0 else { return nil }
            let fraction = min(0.999, Double(job.doneBytes + totalBytesWritten) / Double(job.totalBytes))
            guard fraction - job.reported >= 0.005 else { return nil }
            job.reported = fraction
            return (continuation, fraction)
        }
        if let report { report.0.yield(.progress(report.1)) }
    }

    /// Moves the finished file into place before returning (the system deletes `location` after).
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let info = Self.parse(downloadTask.taskDescription) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let failure: PackFailure = [403, 404, 410].contains(status) ? .unavailable : .network
            lock.withLock { jobs[info.id]?.failure = failure }
            return
        }
        let destination = layout.downloads(info.id, info.version).appendingPathComponent(info.path)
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
        if let data = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            Self.saveResume(data, folder: folder, path: info.path)
        }
        lock.lock()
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
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost,
             NSURLErrorDNSLookupFailed, NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed, NSURLErrorCancelled: return .network
        default: return .network
        }
    }

    static func describe(id: String, version: Int, path: String) -> String { "\(id)\n\(version)\n\(path)" }

    static func parse(_ description: String?) -> (id: String, version: Int, path: String)? {
        let parts = description?.split(separator: "\n", omittingEmptySubsequences: false) ?? []
        guard parts.count == 3, let version = Int(parts[1]) else { return nil }
        return (String(parts[0]), version, String(parts[2]))
    }

    static func resumeURL(folder: URL, path: String) -> URL {
        folder.appendingPathComponent(".resume", isDirectory: true).appendingPathComponent(path.replacingOccurrences(of: "/", with: "__") + ".resume")
    }

    static func saveResume(_ data: Data, folder: URL, path: String) {
        let url = resumeURL(folder: folder, path: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    static func size(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true,
              let size = values.fileSize else { return nil }
        return Int64(size)
    }
}
