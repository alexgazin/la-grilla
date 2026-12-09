import Testing
import Foundation
@testable import MusicDomain

/// 61 · Group T fixtures: a finished set (fake files) and its song.
enum StemFixtures {
    static let source = String(repeating: "ab", count: 32)

    static func record(layout: StemLayout = .four, seconds: Double = 180, analysis: StemAnalysis? = nil, range: StemRange? = nil,
                       createdAt: Date = Date(timeIntervalSinceReferenceDate: 800_000_000)) -> StemSetRecord {
        let frames = StemSeparation.outputFrames(frames44k: StemSeparation.frames44k(seconds: seconds))
        let stems = layout.kinds.enumerated().map { index, kind in
            StemFile(kind: kind, file: kind.rawValue + ".caf", frames: frames, sha256: String(repeating: String(index + 1), count: 64),
                     peakDB: -1, rmsDB: -14, bytes: Int64(StemCAFWriter.headerBytes) + frames * 4)
        }
        return StemSetRecord(sourceSha256: source, title: "Song title", sourceExtension: "mp3", sourceBytes: 7_800_000, sourceDuration: seconds,
                             range: range ?? StemRange(start: 0, end: seconds), layout: layout, stems: stems, analysis: analysis, state: .ready,
                             createdAt: createdAt)
    }

    static let analysis = StemAnalysis(bpm: 92, firstBeat: 0.3, beats: nil, keys: [StemKeyCandidate(root: 2, minor: true, confidence: 0.8)],
                                       chords: [StemChord(onset: 0.3, duration: 2.6, chord: Chord(root: 2, quality: .minor), confidence: 0.9),
                                                StemChord(onset: 2.9, duration: 2.6, chord: Chord(root: 10), confidence: 0.4)])

    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lg-stemlib-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// 61 · Group T (architect B3 `StemLibraryTests`): the record codec, layout paths, the store (import, records, remove
/// stems vs remove all, space), `.stem` asset resolution, portable copies without stems, re-linking by (source, model, kind).
@Suite(.serialized) struct StemLibraryTests {
    @Test func theRecordCodecKeepsOldAndNewFields() throws {
        let record = StemFixtures.record(analysis: StemFixtures.analysis)
        #expect(try JSONDecoder().decode(StemSetRecord.self, from: JSONEncoder().encode(record)) == record)
        // A step-0 record (no bytes, no chords) still opens.
        var old = StemFixtures.record()
        old.stems = old.stems.map { stem in var copy = stem; copy.bytes = nil; return copy }
        let json = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        #expect(!json.contains("\"bytes\"") && !json.contains("\"chords\"") && !json.contains("\"instrumental\""))
        #expect(try JSONDecoder().decode(StemSetRecord.self, from: Data(json.utf8)) == old)
        #expect(old.stemBytes == 4 * StemSeparation.stemBytes(seconds: old.stems[0].seconds), "the formula when sizes are unknown")
        #expect(record.isComplete && old.isComplete && record.stem(.backing) == nil)
        var removed = record; removed.state = .removed; removed.stems = []
        #expect(!removed.isComplete)
    }

    @Test func layoutPathsAndReferences() {
        let record = StemFixtures.record()
        let ref = StemRef(set: record.id, kind: .bass)
        #expect(StemLibrary.setFolder(record) == record.id + "/" && StemLibrary.stemPath(record, kind: .bass) == record.id + "/bass.caf")
        #expect(StemLibrary.path(of: ref) == record.id + "/bass.caf" && StemLibrary.sourcePath(StemFixtures.source, extension: "MP3") == StemFixtures.source + "/source.mp3")
        #expect(ref.source == StemFixtures.source && ref.model == "htdemucs-4s")
        let ids = StemKind.allCases.map { StemLibrary.assetID(for: StemRef(set: record.id, kind: $0)) }
        #expect(Set(ids).count == ids.count && ids[0] == StemLibrary.assetID(for: StemRef(set: record.id, kind: .vocals)), "stable and distinct")
        #expect(ids[0].uuidString.dropFirst(14).first == "5")
    }

    @Test func aStemRecordIsAValidStemRecording() throws {
        let record = StemFixtures.record()
        let asset = try #require(StemLibrary.assetRecord(for: record, kind: .drums))
        try asset.validate()
        #expect(asset.origin == .stem && asset.channels == 2 && asset.encoding == .pcm16 && asset.sampleRate == 48_000 && asset.isAudio2)
        #expect(asset.stem == StemRef(set: record.id, kind: .drums) && abs(asset.duration - 180) < 0.001)
        #expect(Int64(asset.byteCount) == record.stem(.drums)?.bytes && asset.byteCount < AudioAssetRecord.stemMaximumBytes)
        #expect(StemLibrary.assetRecord(for: record, kind: .backing) == nil)
    }

    @Test func theStoreImportsListsAndRemoves() throws {
        let root = try StemFixtures.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StemStore(root: root)
        try store.prepare()
        let song = root.appendingPathComponent("song.MP3")
        try Data((0..<10_000).map { UInt8($0 % 256) }).write(to: song)
        let imported = try store.importSource(song)
        #expect(imported.file.path.hasSuffix(imported.sha256 + "/source.mp3") && imported.bytes == 10_000)
        #expect(try store.importSource(song).file == imported.file, "the same content is kept once")
        var record = StemSetRecord(sourceSha256: imported.sha256, title: "Song", sourceExtension: "mp3", sourceBytes: imported.bytes, sourceDuration: 30,
                                   range: StemRange(start: 0, end: 30), layout: .four, state: .ready, createdAt: Date(timeIntervalSinceReferenceDate: 1))
        try store.save(record)
        for kind in record.layout.kinds { try Data(repeating: 1, count: 1_000).write(to: store.setFolder(record).appendingPathComponent(kind.rawValue + ".caf")) }
        let later = StemSetRecord(sourceSha256: imported.sha256, title: "Song", sourceExtension: "mp3", sourceBytes: imported.bytes, sourceDuration: 30,
                                  range: StemRange(start: 5, end: 25), layout: .vocalsAndBacking, state: .ready, createdAt: Date(timeIntervalSinceReferenceDate: 2))
        try store.save(later)
        #expect(store.records().map(\.id) == [later.id, record.id], "newest first")
        #expect(store.record(id: record.id) == record && store.source(of: record) == imported.file)
        #expect(store.exists(StemRef(set: record.id, kind: .vocals)) && !store.exists(StemRef(set: later.id, kind: .vocals)))
        #expect(store.bytes(of: record) >= 4_000 && store.usedBytes() >= 14_000)
        // Remove stems keeps the original and the record.
        record = try store.removeStems(record)
        #expect(record.state == .removed && record.stems.isEmpty && store.record(id: record.id)?.state == .removed)
        #expect(!store.exists(StemRef(set: record.id, kind: .vocals)) && store.source(of: record) != nil)
        // Remove completely takes the source and every set made from it.
        try store.removeCompletely(source: imported.sha256)
        #expect(store.records().isEmpty && store.source(of: later) == nil)
    }

    @Test func stemRecordingsResolveInTheLibrary() throws {
        let root = try StemFixtures.folder()
        defer { try? FileManager.default.removeItem(at: root); StemLibrary.location = nil }
        let store = StemStore(root: root)
        let record = StemFixtures.record()
        let asset = try #require(StemLibrary.assetRecord(for: record, kind: .vocals))
        let packaged = root.appendingPathComponent("package/Assets/\(asset.id.uuidString).caf")
        StemLibrary.location = store
        #expect(StemLibrary.resolve(asset, packaged: packaged) == packaged && !StemLibrary.isInLibrary(asset), "not separated here: the package copy")
        try FileManager.default.createDirectory(at: store.setFolder(record), withIntermediateDirectories: true)
        try Data([1]).write(to: store.url(of: StemRef(set: record.id, kind: .vocals)))
        #expect(StemLibrary.resolve(asset, packaged: packaged) == store.url(of: StemRef(set: record.id, kind: .vocals)) && StemLibrary.isInLibrary(asset))
        var take = asset; take.origin = .microphone; take.stem = nil
        #expect(StemLibrary.resolve(take, packaged: packaged) == packaged, "a recorded take never goes to the library")
    }

    @Test func portableCopiesLeaveStemsOutUnlessIncluded() throws {
        let song = try StemProject.make(record: StemFixtures.record(analysis: StemFixtures.analysis), layout: .four, analysis: nil)
        #expect(StemLibrary.hasStems(song) && StemLibrary.stemLanes(song) == [0, 1, 2, 3] && StemLibrary.silentStemLanes(song).isEmpty)
        let shared = StemLibrary.portable(song, includeStems: false)
        try shared.validate()
        #expect(shared.audioAssets == nil && shared.audioTracks?.count == 4 && shared.audioTracks?.allSatisfy { $0.clips.isEmpty && $0.stem != nil } == true)
        #expect(shared.schemaVersion == 18 && StemLibrary.silentStemLanes(shared) == [0, 1, 2, 3])
        #expect(StemLibrary.portable(song, includeStems: true) == song)
        let plain = Project.demo()
        #expect(StemLibrary.portable(plain, includeStems: false) == plain && !StemLibrary.hasStems(plain))
    }

    @Test func silentLanesRelinkBySourceModelAndKind() throws {
        let record = StemFixtures.record(analysis: StemFixtures.analysis)
        let song = try StemProject.make(record: record, layout: .four, analysis: nil)
        var shared = StemLibrary.portable(song, includeStems: false)
        #expect(StemLibrary.relink(&shared, records: [], exists: { _ in true }) == 0)
        #expect(StemLibrary.relink(&shared, records: [record], exists: { _ in false }) == 0, "files must be on disk")
        var exact = shared
        #expect(StemLibrary.relink(&exact, records: [record]) == 4)
        try exact.validate()
        func shape(_ project: Project) -> [String] {
            (project.audioTracks ?? []).map { track in "\(track.name)|\(track.stem?.set ?? "")|" + track.clips.map { "\($0.assetID)@\($0.start)+\($0.offset)/\($0.duration)" }.joined() }
        }
        #expect(shape(exact) == shape(song), "the same lanes, recordings and clip places")
        #expect(exact.audioAssets?.sorted { $0.id.uuidString < $1.id.uuidString } == song.audioAssets?.sorted { $0.id.uuidString < $1.id.uuidString })
        // Separated again on another device: the same source and model, another range.
        let again = StemFixtures.record(analysis: StemFixtures.analysis, range: StemRange(start: 0, end: 179.5), createdAt: Date())
        var other = shared
        #expect(StemLibrary.relink(&other, records: [again]) == 4)
        try other.validate()
        #expect(other.audioTracks?.allSatisfy { $0.stem?.set == again.id } == true)
        // A set of another song never links.
        var stranger = StemFixtures.record(analysis: StemFixtures.analysis)
        stranger.sourceSha256 = String(repeating: "ef", count: 32)
        stranger.id = StemSetRecord.makeID(source: stranger.sourceSha256, model: stranger.model, range: stranger.range)
        var untouched = shared
        #expect(StemLibrary.relink(&untouched, records: [stranger]) == 0 && untouched == shared)
    }
}
