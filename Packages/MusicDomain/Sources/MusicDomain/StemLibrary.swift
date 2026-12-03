import Foundation

// MARK: - 61 · The stem library (BUILD61_ARCHITECT §A1.2; group T owns this file)
//
// Stems live outside projects, in `Application Support/Stems/<source sha256>/`:
// - `source.<ext>`: the import, kept so the song can be separated again;
// - `<model>/<rangeStart>-<rangeEnd>/{vocals,drums,bass,other|backing}.caf` and `stemset.json`;
// - `job.checkpoint` (and the engine's `job-N.engine`) in the set's folder while a separation runs.
// Everything is excluded from backup. A `.stem` audio record is resolved here, not in the project folder, so
// `ProjectStore` never copies it; portable files leave stems out unless the musician includes them.
public enum StemLibrary {
    /// `Application Support/Stems`.
    public static let folder = "Stems"
    public static let recordFile = "stemset.json"
    public static let checkpointFile = "job.checkpoint"

    /// `<source sha256>/`, relative to the library.
    public static func sourceFolder(_ sourceSha256: String) -> String { sourceSha256 + "/" }
    /// `<source sha256>/source.<ext>`.
    public static func sourcePath(_ sourceSha256: String, extension ext: String) -> String { sourceFolder(sourceSha256) + "source." + ext.lowercased() }
    /// `<source sha256>/<model>/<range>/`: the set's folder (its id with a trailing slash).
    public static func setFolder(_ record: StemSetRecord) -> String { record.id + "/" }
    /// `<set folder>/vocals.caf`.
    public static func stemPath(_ record: StemSetRecord, kind: StemKind) -> String { setFolder(record) + kind.rawValue + ".caf" }
    /// The file a stem reference names, relative to the library (`<set>/<kind>.caf`).
    public static func path(of ref: StemRef) -> String { ref.set + "/" + ref.kind.rawValue + ".caf" }

    // MARK: Where `.stem` recordings are

    /// The library the app's stores resolve `.stem` recordings in; the app sets it once at launch (nil in tests that do
    /// not need it: a stem then resolves to the song's package, where a portable copy with stems puts it).
    public static var location: StemStore? {
        get { locationBox.value ?? defaultLocation }
        set { locationBox.value = newValue }
    }
    private static let locationBox = StemLockedValue<StemStore?>(nil)
    /// Before the app sets it: `Application Support/Stems` (`Stems-UITests` under UI tests), so a song that opens
    /// before "Any song" was ever shown still finds its stems.
    private static let defaultLocation: StemStore? = try? StemStore.applicationSupport(folder: Build61Launch.current.uiTesting ? "Stems-UITests" : folder)

    /// The file of `record`: for a `.stem` recording its stem in the library when it is there, else `packaged` (the
    /// song's own `Assets/<id>.caf`, used by stems a portable copy carried in).
    public static func resolve(_ record: AudioAssetRecord, packaged: URL) -> URL {
        guard record.origin == .stem, let ref = record.stem, let store = location else { return packaged }
        let url = store.url(of: ref)
        return FileManager.default.fileExists(atPath: url.path) ? url : packaged
    }
    /// True when `record` is a stem whose file is in the library (so a copy of the song needs no file of its own).
    public static func isInLibrary(_ record: AudioAssetRecord) -> Bool {
        guard record.origin == .stem, let ref = record.stem, let store = location else { return false }
        return store.exists(ref)
    }

    // MARK: Stems in songs

    /// The id of a stem's recording in every song that plays it: a name-based UUID of the reference, so the same stem
    /// is one recording wherever it is linked and re-linking never duplicates it.
    public static func assetID(for ref: StemRef) -> UUID {
        let digest = (try? AssetIntegrity.sha256(Data(("la-grilla.stem:" + ref.set + "/" + ref.kind.rawValue).utf8))) ?? String(repeating: "0", count: 64)
        var hex = Array(digest.prefix(32))
        hex[12] = "5"                                                       // version 5 (name-based)
        let variant = Int(String(hex[16]), radix: 16) ?? 0
        hex[16] = Character(String((variant & 0x3) | 0x8, radix: 16))      // RFC 4122 variant
        let text = String(hex)
        let formatted = [text.prefix(8), text.dropFirst(8).prefix(4), text.dropFirst(12).prefix(4), text.dropFirst(16).prefix(4), text.dropFirst(20)].joined(separator: "-")
        return UUID(uuidString: formatted) ?? UUID()
    }

    /// The `.stem` recording of `kind` in `record` (Int16 stereo 48 kHz), or nil when the set does not hold it.
    public static func assetRecord(for record: StemSetRecord, kind: StemKind) -> AudioAssetRecord? {
        guard let stem = record.stem(kind), let bytes = stem.bytes, stem.frames > 0 else { return nil }
        let ref = StemRef(set: record.id, kind: kind)
        var asset = AudioAssetRecord(id: assetID(for: ref), sha256: stem.sha256, byteCount: Int(bytes), sampleRate: Double(record.rate),
                                     duration: stem.seconds, origin: .stem)
        asset.channels = 2
        asset.encoding = .pcm16
        asset.stem = ref
        return asset
    }

    /// True when the song plays (or once played) stems.
    public static func hasStems(_ project: Project) -> Bool {
        (project.audioTracks ?? []).contains { $0.stem != nil } || (project.audioAssets ?? []).contains { $0.origin == .stem }
    }
    /// The lanes (indices) that are stems.
    public static func stemLanes(_ project: Project) -> [Int] {
        (project.audioTracks ?? []).indices.filter { project.audioTracks![$0].stem != nil }
    }
    /// Stem lanes without a playing clip ("audio on the original device" or "audio removed").
    public static func silentStemLanes(_ project: Project) -> [Int] {
        stemLanes(project).filter { project.audioTracks![$0].clips.isEmpty }
    }

    /// A portable copy of the song (manager decision D3): stems stay out unless `includeStems`. Their clips and
    /// recordings are left out; the lanes keep their `stem`, so the receiver sees silent stem tracks, and importing the
    /// same song file there re-links them by (source, model, kind).
    public static func portable(_ project: Project, includeStems: Bool) -> Project {
        guard !includeStems else { return project }
        let stems = Set((project.audioAssets ?? []).filter { $0.origin == .stem }.map(\.id))
        guard !stems.isEmpty else { return project }
        var copy = project
        if var tracks = copy.audioTracks {
            for index in tracks.indices {
                tracks[index].clips.removeAll { stems.contains($0.assetID) }
                // Stems are never comped; a group that names one goes with it (its comp would point at nothing).
                if let groups = tracks[index].takeGroups?.filter({ group in !group.takes.contains { stems.contains($0.assetID) } }) {
                    tracks[index].takeGroups = groups.isEmpty ? nil : groups
                }
            }
            copy.audioTracks = tracks
        }
        for track in copy.tracks.indices {
            for clip in copy.tracks[track].clips.indices where copy.tracks[track].clips[clip].sourceAssetID.map(stems.contains) == true {
                copy.tracks[track].clips[clip].sourceAssetID = nil
            }
        }
        copy.audioAssets = copy.audioAssets?.filter { !stems.contains($0.id) }
        if copy.audioAssets?.isEmpty == true { copy.audioAssets = nil }
        copy.voiceTakes = copy.voiceTakes?.filter { !stems.contains($0.assetID) }
        if copy.voiceTakes?.isEmpty == true { copy.voiceTakes = nil }
        AudioTrackEditing.normalize(&copy)
        return copy
    }

    /// Plays the silent stem lanes again from sets in the library: the exact set when it is there, else the newest
    /// complete set of the same source and model that holds the kind (the stems' own sha256 is never compared).
    /// `exists` says whether a stem's file is on disk. Returns how many lanes were linked.
    @discardableResult
    public static func relink(_ project: inout Project, records: [StemSetRecord], exists: (StemRef) -> Bool = { _ in true }) -> Int {
        guard let tracks = project.audioTracks else { return 0 }
        var linked = 0
        for lane in tracks.indices {
            guard let ref = tracks[lane].stem, tracks[lane].clips.isEmpty else { continue }
            let candidates = records.filter { $0.isComplete && $0.stem(ref.kind) != nil }
            let match = candidates.first { $0.id == ref.set }
                ?? candidates.filter { $0.sourceSha256 == ref.source && $0.model == ref.model }.max { $0.createdAt < $1.createdAt }
            guard let record = match, let asset = assetRecord(for: record, kind: ref.kind), exists(StemRef(set: record.id, kind: ref.kind)) else { continue }
            var assets = project.audioAssets ?? []
            if !assets.contains(where: { $0.id == asset.id }) {
                guard assets.count < AudioTrackEditing.maximumTakes else { continue }
                assets.append(asset)
            }
            let place = StemProject.placement(firstBeat: record.analysis?.steadyBPM == nil ? nil : record.analysis?.firstBeat, bpm: project.bpm)
            guard place.start < project.length else { continue }
            project.audioAssets = assets
            project.audioTracks![lane].stem = StemRef(set: record.id, kind: ref.kind)
            project.audioTracks![lane].clips = [AudioClip(assetID: asset.id, start: place.start, offset: 0, duration: asset.duration)]
            linked += 1
        }
        if linked > 0 { AudioTrackEditing.normalize(&project) }
        return linked
    }
}

/// The stem library on disk (`Application Support/Stems`, or a test folder): records, sources, removal, space.
public struct StemStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    /// `Application Support/Stems` (UI tests use their own folder, emptied at launch by the app).
    public static func applicationSupport(folder: String = StemLibrary.folder) throws -> StemStore {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return StemStore(root: support.appendingPathComponent(folder, isDirectory: true))
    }

    public func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        PackLayout.excludeFromBackup(root)
    }
    public func setFolder(_ record: StemSetRecord) -> URL { root.appendingPathComponent(record.id, isDirectory: true) }
    public func sourceFolder(_ sha: String) -> URL { root.appendingPathComponent(sha, isDirectory: true) }
    public func sourceURL(_ sha: String, extension ext: String) -> URL { root.appendingPathComponent(StemLibrary.sourcePath(sha, extension: ext)) }
    public func url(of ref: StemRef) -> URL { root.appendingPathComponent(StemLibrary.path(of: ref)) }
    public func recordURL(_ record: StemSetRecord) -> URL { setFolder(record).appendingPathComponent(StemLibrary.recordFile) }

    /// The source file of a record, when it is still in the library.
    public func source(of record: StemSetRecord) -> URL? {
        let url = sourceURL(record.sourceSha256, extension: record.sourceExtension)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    /// True when the stem's file is on disk.
    public func exists(_ ref: StemRef) -> Bool { FileManager.default.fileExists(atPath: url(of: ref).path) }

    /// Every set in the library, newest first.
    public func records() -> [StemSetRecord] {
        let manager = FileManager.default
        var found: [StemSetRecord] = []
        for source in (try? manager.contentsOfDirectory(atPath: root.path)) ?? [] where source.utf8.count == 64 {
            let sourceURL = root.appendingPathComponent(source, isDirectory: true)
            for model in (try? manager.contentsOfDirectory(atPath: sourceURL.path)) ?? [] where !model.hasPrefix(".") && !model.hasPrefix("source.") {
                let modelURL = sourceURL.appendingPathComponent(model, isDirectory: true)
                for range in (try? manager.contentsOfDirectory(atPath: modelURL.path)) ?? [] {
                    let file = modelURL.appendingPathComponent(range, isDirectory: true).appendingPathComponent(StemLibrary.recordFile)
                    guard let data = try? Data(contentsOf: file), data.count <= 2_000_000,
                          let record = try? JSONDecoder().decode(StemSetRecord.self, from: data), record.id == "\(source)/\(model)/\(range)" else { continue }
                    found.append(record)
                }
            }
        }
        return found.sorted { $0.createdAt > $1.createdAt }
    }
    public func record(id: String) -> StemSetRecord? { records().first { $0.id == id } }

    /// Writes `stemset.json` (atomic).
    public func save(_ record: StemSetRecord) throws {
        let folder = setFolder(record)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        PackLayout.excludeFromBackup(sourceFolder(record.sourceSha256))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(record).write(to: recordURL(record), options: .atomic)
    }

    /// Copies an imported song into the library (once per content): its sha256 (streamed), where it now lives and its size.
    public func importSource(_ url: URL) throws -> (sha256: String, file: URL, bytes: Int64) {
        let sha = try AssetIntegrity.sha256(fileAt: url)
        let ext = url.pathExtension.isEmpty ? "audio" : url.pathExtension.lowercased()
        let target = sourceURL(sha, extension: ext)
        let manager = FileManager.default
        try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        PackLayout.excludeFromBackup(target.deletingLastPathComponent())
        if !manager.fileExists(atPath: target.path) {
            let staging = target.deletingLastPathComponent().appendingPathComponent(".import-" + UUID().uuidString)
            try manager.copyItem(at: url, to: staging)
            try manager.moveItem(at: staging, to: target)
        }
        let bytes = (try? manager.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0
        return (sha, target, bytes)
    }

    /// "Remove stems (keep the original)": the stem files and the job's files go; the record stays as `.removed`.
    @discardableResult
    public func removeStems(_ record: StemSetRecord) throws -> StemSetRecord {
        let manager = FileManager.default
        let folder = setFolder(record)
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where name != StemLibrary.recordFile {
            try? manager.removeItem(at: folder.appendingPathComponent(name))
        }
        var removed = record
        removed.stems = []
        removed.state = .removed
        try save(removed)
        return removed
    }

    /// "Remove completely": the source and every set made from it.
    public func removeCompletely(source sha: String) throws {
        guard sha.utf8.count == 64 else { return }
        let folder = sourceFolder(sha)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// Bytes a set's files take on disk.
    public func bytes(of record: StemSetRecord) -> Int64 { StorageUsage.bytes(of: setFolder(record)) }
    /// Bytes of the whole library (sources included).
    public func usedBytes() -> Int64 { StorageUsage.bytes(of: root) }
}

/// A value shared between threads behind a lock (the library's location, set once at launch).
final class StemLockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
