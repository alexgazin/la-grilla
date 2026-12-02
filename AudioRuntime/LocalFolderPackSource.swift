import Foundation
import MusicDomain

/// 59 · Sound packs from a folder laid out like the server (`packs.json`, `<pack>/v<n>/…`): tests,
/// `--pack-source=local:<path>` and the generated fixture (`--pack-source=fixture`, `fixture-pause`).
/// A "download" copies the pack's folder into the download area with scripted progress, pauses and
/// failures, so the whole cycle runs without the network.
final class LocalFolderPackSource: PackSource, @unchecked Sendable {
    struct Script: Sendable {
        /// `fixture-pause` behaves like URLSession (real pause), `fixture` like Apple (cancel only).
        var pausable = true
        var steps = 16
        var stepDelay: Duration = .milliseconds(150)
        /// The first download arrives with one byte changed (`fail-integrity`).
        var failIntegrityOnce = false
        /// The first download stops halfway with a network error (`fail-network`).
        var failNetworkOnce = false
    }

    let root: URL
    let layout: PackLayout
    private let script: Script
    private let lock = NSLock()
    private var packs: [String: SoundPack] = [:]
    /// How far each pack got: a resumed download continues from here.
    private var reached: [String: Double] = [:]
    private var running: [String: Task<Void, Never>] = [:]
    private var pausing: Set<String> = []
    private var integrityFailed = false
    private var networkFailed = false

    init(root: URL, layout: PackLayout, script: Script = Script()) {
        self.root = root; self.layout = layout; self.script = script
    }

    var supportsPause: Bool { script.pausable }
    var controlsCellular: Bool { true }

    func catalog() async throws -> [SoundPack] {
        let data = try Data(contentsOf: root.appendingPathComponent(PackSourceChoice.catalogFile))
        let list = try PackCatalog.decode(data).packs
        lock.withLock { packs = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        return list
    }

    func localVersion(_ id: String) async -> Int? {
        guard let pack = lock.withLock({ packs[id] }), (try? files(id)) != nil else { return nil }
        return pack.version
    }

    func download(_ id: String) -> AsyncThrowingStream<PackTransfer, Error> {
        AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .utility) { [weak self] in
                guard let self else { continuation.finish(); return }
                await self.run(id, continuation)
            }
            lock.withLock {
                running[id]?.cancel()
                running[id] = task
                pausing.remove(id)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ id: String, _ continuation: AsyncThrowingStream<PackTransfer, Error>.Continuation) async {
        guard let pack = lock.withLock({ packs[id] }) else { continuation.finish(throwing: PackSourceError(.unavailable)); return }
        continuation.yield(.began)
        var fraction = lock.withLock { reached[id] ?? 0 }
        continuation.yield(.progress(fraction))
        let step = 1 / Double(max(1, script.steps))
        while fraction < 1 {
            try? await Task.sleep(for: script.stepDelay)
            if Task.isCancelled { continuation.finish(); return }
            if lock.withLock({ pausing.contains(id) }) { continuation.yield(.paused); continuation.finish(); return }
            fraction = min(1, fraction + step)
            lock.withLock { reached[id] = fraction }
            if script.failNetworkOnce, fraction >= 0.5, lock.withLock({ () -> Bool in defer { networkFailed = true }; return !networkFailed }) {
                continuation.finish(throwing: PackSourceError(.network)); return
            }
            if fraction < 1 { continuation.yield(.progress(fraction)) }
        }
        do {
            let files = try copy(pack)
            lock.withLock { reached[id] = nil }
            continuation.yield(.progress(1))
            continuation.yield(.finished(files))
            continuation.finish()
        } catch {
            continuation.finish(throwing: error as? PackSourceError ?? PackSourceError(.storage))
        }
    }

    /// The pack's folder → the download area (the fixture's first copy may get a damaged byte).
    private func copy(_ pack: SoundPack) throws -> PackFiles {
        let source = root.appendingPathComponent(pack.folder, isDirectory: true)
        guard let data = try? Data(contentsOf: source.appendingPathComponent(PackManifest.fileName)),
              let manifest = try? PackManifest.decode(data) else { throw PackSourceError(.unavailable) }
        let destination = layout.downloads(pack.id, pack.version)
        let manager = FileManager.default
        try layout.prepare()
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: source, to: destination)
        if script.failIntegrityOnce, lock.withLock({ () -> Bool in defer { integrityFailed = true }; return !integrityFailed }),
           let first = manifest.files.first {
            let url = destination.appendingPathComponent(first.path)
            var bytes = try Data(contentsOf: url)
            if !bytes.isEmpty { bytes[bytes.count / 2] ^= 0x5A; try bytes.write(to: url) }
        }
        return PackFiles(root: destination, manifest: manifest)
    }

    func pause(_ id: String) async {
        _ = lock.withLock { pausing.insert(id) }
    }

    func cancel(_ id: String) async {
        let task: Task<Void, Never>? = lock.withLock {
            reached[id] = nil
            pausing.remove(id)
            return running.removeValue(forKey: id)
        }
        task?.cancel()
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

    func pending(_ id: String) async -> PackPending {
        (try? files(id)) != nil ? .finished : .none
    }
}
