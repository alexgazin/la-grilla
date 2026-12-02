#if GRILLA_ASSET_PACKS
import BackgroundAssets
import Foundation
import MusicDomain
import System

/// 59 · Apple-hosted Managed Background Assets (iOS 26) as a pack transport. Compiled only when the
/// project is generated with `GRILLA_ASSET_PACKS=YES` (the build adds the compilation condition,
/// the App Group, the `SoundPackDownloader` extension and the three BA Info.plist keys). Off in
/// every CI and IPA build until the owner has a paid developer account (BUILD59_ARCHITECT §A8,
/// docs/ops/PACK_SERVER.md); the URL source is the default meanwhile.
///
/// The system does the transfer through the downloader extension; every pack is `onDemand`. Apple
/// has no pause (`supportsPause` false: the UI shows Stop) and manages cellular itself. The pack
/// metadata (instruments, sizes, `pack.json` sha256) still comes from our `packs.json`, which the
/// catalog closure fetches; each asset pack holds `<pack>/v<n>/…` exactly like the server, so the
/// installer verifies and decodes it the same way. After the install the transport copy is removed
/// (`remove(assetPackWithID:)`); our `.lgs3` cache stays.
///
/// First build with the flag on: check these BackgroundAssets signatures against the iOS 26 SDK
/// (`allAssetPacks`, `assetPack(withID:)`, `ensureLocalAvailability(of:)`,
/// `statusUpdates(forAssetPackWithID:)`, `remove(assetPackWithID:)`, `url(for:)`).
final class AppleAssetPackSource: PackSource, @unchecked Sendable {
    private let catalogProvider: @Sendable () async throws -> [SoundPack]
    private let lock = NSLock()
    private var packs: [String: SoundPack] = [:]
    private var running: [String: Task<Void, Never>] = [:]

    init(catalog: @escaping @Sendable () async throws -> [SoundPack]) { catalogProvider = catalog }

    var supportsPause: Bool { false }
    var controlsCellular: Bool { false }

    func catalog() async throws -> [SoundPack] {
        let offered = Set(try await AssetPackManager.shared.allAssetPacks.map(\.id))
        let list = try await catalogProvider().filter { offered.contains($0.id) }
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
                await self.transfer(id, continuation)
            }
            lock.withLock { running[id]?.cancel(); running[id] = task }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func transfer(_ id: String, _ continuation: AsyncThrowingStream<PackTransfer, Error>.Continuation) async {
        let manager = AssetPackManager.shared
        do {
            let assetPack = try await manager.assetPack(withID: id)
            let updates = Task {
                for await update in manager.statusUpdates(forAssetPackWithID: id) {
                    switch update {
                    case .began: continuation.yield(.began)
                    case .paused: continuation.yield(.paused)
                    case .downloading(_, let progress): continuation.yield(.progress(progress.fractionCompleted))
                    default: break
                    }
                }
            }
            defer { updates.cancel() }
            try await manager.ensureLocalAvailability(of: assetPack)
            continuation.yield(.progress(1))
            continuation.yield(.finished(try files(id)))
            continuation.finish()
        } catch is CancellationError {
            continuation.finish()
        } catch {
            continuation.finish(throwing: error as? PackSourceError ?? PackSourceError(.network))
        }
        _ = lock.withLock { running.removeValue(forKey: id) }
    }

    func pause(_ id: String) async { await cancel(id) }

    /// Cancels the system transfer. On iOS 26.0–26.3 a cancel sometimes does not land; `pending`
    /// then still reports the transfer and the manager offers Stop again.
    func cancel(_ id: String) async {
        let task: Task<Void, Never>? = lock.withLock { running[id] }
        task?.cancel()
    }

    func remove(_ id: String) async throws {
        try await AssetPackManager.shared.remove(assetPackWithID: id)
    }

    func files(_ id: String) throws -> PackFiles {
        guard let pack = lock.withLock({ packs[id] }) else { throw PackSourceError(.unavailable) }
        let manifestURL = try AssetPackManager.shared.url(for: FilePath(pack.folder + PackManifest.fileName))
        let manifest = try PackManifest.decode(Data(contentsOf: manifestURL))
        var files = [PackManifest.fileName: manifestURL]
        for entry in manifest.files { files[entry.path] = try AssetPackManager.shared.url(for: FilePath(pack.folder + entry.path)) }
        return PackFiles(root: manifestURL.deletingLastPathComponent(), files: files)
    }

    func pending(_ id: String) async -> PackPending {
        if lock.withLock({ running[id] }) != nil { return .transferring(fraction: 0) }
        return (try? files(id)) != nil ? .finished : .none
    }
}
#endif
