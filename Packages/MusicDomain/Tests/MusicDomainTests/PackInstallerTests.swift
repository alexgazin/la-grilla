import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Pack install in group B's format: hashes, the archive, the fixture pack, verify in B's
/// order, decode into caches (a stand-in writer, and group A's real one), the 1.5× storage check,
/// resume after a kill, damage and repair, updates, and the whole cycle with the machine.
struct PackInstallerTests {
    /// A fresh folder with the fixture "server" in `server/` and the pack root in `SoundPacks/`.
    struct Sandbox {
        let root: URL
        var server: URL { root.appendingPathComponent("server") }
        var layout: PackLayout { PackLayout(root: root.appendingPathComponent("SoundPacks")) }
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("packs-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        func cleanUp() { try? FileManager.default.removeItem(at: root) }

        /// Writes the fixture and returns its pack with the archive as a transport hands it over:
        /// copied into a download folder, not yet unpacked.
        func archive(version: Int = 1) throws -> (SoundPack, PackFiles) {
            let catalog = try PackFixture.write(to: server, options: .init(version: version))
            let pack = catalog.packs[0]
            let folder = root.appendingPathComponent("download/\(pack.folder)")
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let archive = folder.appendingPathComponent(pack.archiveName)
            try FileManager.default.copyItem(at: server.appendingPathComponent(pack.archiveName), to: archive)
            return (pack, PackFiles(root: folder, archive: archive))
        }

        /// The fixture already unpacked (the files `verify` checks one by one).
        func fixture(version: Int = 1) throws -> (SoundPack, PackFiles) {
            let (pack, files) = try archive(version: version)
            _ = try PackArchive.extract(try #require(files.archive), to: files.root)
            try FileManager.default.removeItem(at: try #require(files.archive))
            let manifest = try PackManifest.decode(Data(contentsOf: files.root.appendingPathComponent(PackManifest.fileName)))
            return (pack, PackFiles(root: files.root, manifest: manifest))
        }

        func installer(_ cache: any PackCacheBackend = StandInPackCache(), free: Int64? = nil) -> PackInstaller {
            PackInstaller(layout: layout, cache: cache, freeBytes: { free })
        }
    }

    static func flipByte(in url: URL, at offset: Int = 60) throws {
        var data = try Data(contentsOf: url)
        data[offset] ^= 0x5A
        try data.write(to: url)
    }

    // MARK: SHA-256

    @Test func portableSha256MatchesTheKernel() {
        for count in [0, 1, 3, 55, 56, 63, 64, 65, 119, 120, 128, 1_000, 65_537] {
            let bytes = (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
            var kernel = [CChar](repeating: 0, count: 65)
            _ = lg_sha256(bytes, Int32(count), &kernel)
            var soft = SoftSHA256()
            // Feed in uneven pieces to cover the pending-block path.
            var index = 0, piece = 1
            while index < count {
                let end = min(count, index + piece)
                bytes[index..<end].withUnsafeBytes { soft.update(bufferPointer: $0) }
                index = end; piece = piece * 3 + 1
            }
            #expect(PackSHA256.hex(soft.finalize()) == KernelPackCache.string(kernel), "\(count) bytes")
            #expect(PackSHA256.hex(Data(bytes)) == KernelPackCache.string(kernel), "\(count) bytes")
        }
        #expect(PackSHA256.hex(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(PackSHA256.isHex(String(repeating: "0", count: 64)) && !PackSHA256.isHex("ABC") && !PackSHA256.isHex(String(repeating: "A", count: 64)))
    }

    @Test func fileHashingStreamsAndReportsProgress() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let data = Data((0..<2_621_440).map { UInt8(truncatingIfNeeded: $0 &* 13) })
        let url = sandbox.root.appendingPathComponent("big.bin")
        try data.write(to: url)
        var reads: [Int64] = []
        #expect(try PackSHA256.file(url, progress: { reads.append($0) }) == PackSHA256.hex(data))
        #expect(reads == [1_048_576, 2_097_152, 2_621_440])
        #expect(throws: PackInstallError.cancelled) { try PackSHA256.file(url, cancelled: { true }) }
    }

    // MARK: Formats

    @Test func theFixtureIsAValidPackLikeTheServers() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let catalog = try PackCatalog.decode(Data(contentsOf: sandbox.server.appendingPathComponent("packs.json")))
        #expect(catalog.packs == [pack])
        #expect(pack.id == PackFixture.packID && pack.instruments == PackFixture.instrumentIDs && PackSHA256.isHex(pack.manifestSha256))
        #expect(files.files.keys.sorted() == ["LICENSES/fixture.txt", "fixture-keys.json", "fixture-keys.wav", "fixture-pad.json", "fixture-pad.wav", "pack.json"])
        let archive = try Data(contentsOf: sandbox.server.appendingPathComponent(pack.archiveName))
        #expect(pack.file == "fixture-v1.tar" && pack.downloadBytes == Int64(archive.count), "The catalog's download size is the archive's")
        #expect(pack.archiveSha256 == PackSHA256.hex(archive) && pack.downloadBytes < 200_000 && pack.code == "P00")
        #expect(pack.title(language: "ru") == "Тестовый пак" && pack.title == "Fixture" && pack.licences == ["CC0-1.0"])
        #expect(pack.instrumentDetails.map(\.zones) == [3, 2])
        let entries = try PackArchive.entries(of: sandbox.server.appendingPathComponent(pack.archiveName)).map(\.name)
        #expect(entries == ["pack.json", "fixture-keys.wav", "fixture-keys.json", "fixture-pad.wav", "fixture-pad.json", "LICENSES/fixture.txt"],
                "Group B's order: pack.json first, then audio and table per instrument, then the licences")
        let (table, audio) = PackFixture.content(of: "fixture-pad")
        let flags = Int32(LG_V3_KIT) | Int32(LG_V3_STEREO) | Int32(LG_V3_RINGS_OUT) | Int32(LG_V3_HERMITE)
        #expect(table.channels == 2 && table.headerFlags == flags && audio.count % 2 == 0)
        #expect(table.zones[0].start == 2_048, "2,048 frames of silence before and between zones")
        // Deterministic: a second write is byte-identical.
        let again = try Sandbox(); defer { again.cleanUp() }
        let (repeated, _) = try again.fixture()
        #expect(repeated.manifestSha256 == pack.manifestSha256)
        let extra = try PackFixture.write(to: again.root.appendingPathComponent("extra"), options: .init(declaredDownloadBytes: 700_000_000, extraPacks: 3))
        #expect(extra.packs.map(\.id) == ["fixture", "fixture-1", "fixture-2", "fixture-3"] && extra.packs[0].downloadBytes == 700_000_000)
    }

    @Test func manifestsRejectUnsafePathsAndBadZones() throws {
        for path in ["../x.wav", "/etc/passwd", "a//b.wav", "a/./b.wav", "a b.wav", "", "dir/", "x\\y"] { #expect(!PackManifest.isSafe(path), "\(path)") }
        for path in ["a.wav", "drums/kick.m4a", "piano-v3.json"] { #expect(PackManifest.isSafe(path), "\(path)") }
        let sha = String(repeating: "a", count: 64)
        let good = PackManifest(id: "p", version: 1, instruments: [PackInstrumentEntry(id: "a", file: "a.m4a", zonesFile: "a.json")],
                                files: [PackFileEntry(path: "a.m4a", bytes: 1, sha256: sha), PackFileEntry(path: "a.json", bytes: 1, sha256: sha)],
                                licences: [PackLicence(collection: "vcsl", licence: "CC0-1.0", file: "LICENSES/vcsl.txt", sha256: sha)])
        try good.validate()
        #expect(good.instruments[0].resolvedCodec == .aac && PackCodec(fileName: "x.flac") == .flac && PackCodec(fileName: "x.ogg") == nil)
        var unlisted = good; unlisted.instruments[0].zonesFile = "b.json"
        var traversal = good; traversal.files[0].path = "../a.m4a"; traversal.instruments[0].file = "../a.m4a"
        var duplicate = good; duplicate.files.append(good.files[0])
        var badSha = good; badSha.files[0].sha256 = "nope"
        var empty = good; empty.instruments = []
        var badLicence = good; badLicence.licences[0].file = "../LICENSE"
        var newer = good; newer.formatVersion = 2
        for bad in [unlisted, traversal, duplicate, badSha, empty, badLicence, newer] { #expect(throws: PackInstallError.self) { try bad.validate() } }
        var ogg = good; ogg.files[0].path = "a.ogg"; ogg.instruments[0].file = "a.ogg"
        #expect(throws: PackInstallError.unsupportedCodec("a.ogg")) { try ogg.validate() }
        #expect(throws: PackInstallError.badManifest("pack.json")) { try PackManifest.decode(Data("{}".utf8)) }
        #expect(throws: PackInstallError.badManifest("pack.json")) { try PackManifest.decode(Data(#"{"format":"LGPACKS","id":"p","version":1,"instruments":[],"files":[]}"#.utf8)) }
        // Group B's pack.json reads as is.
        let groupB = #"""
        {"format":"LGPACK","formatVersion":1,"id":"metal-full","code":"P13","version":1,"title":{"en":"Metal","ru":"Металл"},"minAppBuild":59,
         "container":"tar","instruments":[{"id":"tex-gong","file":"tex-gong.m4a","zonesFile":"tex-gong.json","rate":44100,"channels":2,"layers":2,
         "roundRobin":1,"zones":2,"releaseZones":0,"installBytes":7056000,"downloadBytes":1158151}],
         "files":[{"path":"tex-gong.m4a","bytes":1158151,"sha256":"\#(sha)"},{"path":"tex-gong.json","bytes":1445,"sha256":"\#(sha)"}],
         "licences":[{"collection":"vcsl","licence":"CC0-1.0","file":"LICENSES/vcsl.txt","sha256":"\#(sha)"}],
         "credits":["Versilian Community Sample Library, CC0 1.0"],"downloadBytes":4281756,"installBytes":24919612}
        """#
        let manifest = try PackManifest.decode(Data(groupB.utf8))
        #expect(manifest.code == "P13" && manifest.instruments[0].zones == 2 && manifest.licences[0].file == "LICENSES/vcsl.txt" && manifest.headMs == 200)
        #expect(try PackManifest.decode(JSONEncoder().encode(manifest)) == manifest)
        let zone = PackZone(pitch: 60, start: 0, frames: 100, loopStart: 10, loopEnd: 90)
        #expect(zone.isValid)
        for bad in [PackZone(pitch: 128, start: 0, frames: 1), PackZone(pitch: 60, start: -1, frames: 1), PackZone(pitch: 60, start: 0, frames: 0),
                    PackZone(pitch: 60, start: 0, frames: 10, loopStart: 5, loopEnd: 11), PackZone(pitch: 60, velocityTop: 0, start: 0, frames: 1),
                    PackZone(pitch: 60, kind: 2, start: 0, frames: 1)] { #expect(!bad.isValid) }
        #expect(!PackZoneTable(rate: 44_100, channels: 3, zones: [zone]).isValid && !PackZoneTable(rate: 1_000, channels: 1, zones: [zone]).isValid)
        let minimal = try PackZoneTable.decode(Data(#"{"rate":48000,"zones":[{"pitch":60,"start":0,"frames":5}]}"#.utf8), name: "z")
        #expect(minimal.channels == 1 && minimal.zones[0].velocityTop == 127 && minimal.zones[0].kind == 0)
        // Group B's LGS3 table: `offset` after priming, extra keys ignored, the pre-encode PCM hash kept.
        let groupBTable = #"{"format":"LGS3","formatVersion":1,"id":"tex-gong","rate":44100,"channels":2,"priming":1024,"flags":19,"pcmSha256":"ab","zones":[{"pitch":48,"velocityTop":88,"variant":0,"kind":0,"offset":2048,"frames":882000,"loopStart":0,"loopEnd":0,"tuneCents":0.0,"gainDB":0.0,"source":"gong_mf.wav"}]}"#
        let table = try PackZoneTable.decode(Data(groupBTable.utf8), name: "tex-gong")
        #expect(table.zones[0].start == 2_048 && table.flags == 19 && table.channels == 2 && table.pcmSha256 == "ab")
        #expect(table.headerFlags == 19, "B's flags go straight to the writer")
        #expect(throws: PackInstallError.self) { try PackZoneTable.decode(Data(#"{"format":"LGS2","rate":48000,"zones":[]}"#.utf8), name: "z") }
        #expect(try PackZoneTable.decode(JSONEncoder().encode(table), name: "again") == table)
    }

    // MARK: The archive

    @Test func archivesRoundTripAndRefuseDamagedHeaders() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let long = String(repeating: "d", count: 60) + "/" + String(repeating: "f", count: 70) + ".txt"
        let files: [(name: String, data: Data)] = [("pack.json", Data("{}".utf8)), ("empty.bin", Data()), ("LICENSES/a.txt", Data(count: 1_000)),
                                                   (long, Data("long".utf8))]
        let url = sandbox.root.appendingPathComponent("a.tar")
        try PackArchive.write(files, to: url)
        let entries = try PackArchive.entries(of: url)
        #expect(entries.map(\.name) == files.map(\.name) && entries.map(\.size) == [2, 0, 1_000, 4])
        #expect(try Data(contentsOf: url).count % 512 == 0 && entries[0].offset == 512)
        var written: [Int64] = []
        let unpacked = try PackArchive.extract(url, to: sandbox.root.appendingPathComponent("out"), progress: { written.append($0) })
        #expect(try Data(contentsOf: try #require(unpacked["LICENSES/a.txt"])) == Data(count: 1_000) && written.last == 1_006)
        #expect(try Data(contentsOf: try #require(unpacked[long])) == Data("long".utf8))
        // A changed header byte fails its checksum.
        var damaged = try Data(contentsOf: url)
        damaged[10] ^= 1
        try damaged.write(to: url)
        #expect(throws: PackInstallError.integrity("a.tar")) { _ = try PackArchive.entries(of: url) }
        // A name that climbs out of the folder is refused.
        try PackArchive.write([("../evil.txt", Data("x".utf8))], to: url)
        #expect(throws: PackInstallError.integrity("../evil.txt")) { _ = try PackArchive.extract(url, to: sandbox.root.appendingPathComponent("evil")) }
        // A truncated archive is refused.
        try PackArchive.write([("big.bin", Data(count: 5_000))], to: url)
        try Data(try Data(contentsOf: url).prefix(2_048)).write(to: url)
        #expect(throws: PackInstallError.integrity("a.tar")) { _ = try PackArchive.entries(of: url) }
    }

    @Test func wavDecodingReadsSeeksAndStopsAtTheEnd() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let samples: [Int16] = (0..<1_000).map { Int16($0 - 500) }
        let url = sandbox.root.appendingPathComponent("t.wav")
        try WAVPackDecoder.encode(samples, rate: 32_000, channels: 2).write(to: url)
        let reader = try WAVPackDecoder().open(url)
        #expect(reader.rate == 32_000 && reader.channels == 2)
        var buffer = [Int16](repeating: 0, count: 600)
        let first = try buffer.withUnsafeMutableBufferPointer { try reader.read(into: $0.baseAddress!, frames: 300) }
        #expect(first == 300 && Array(buffer.prefix(600)) == Array(samples.prefix(600)))
        try reader.seek(to: 450)
        let rest = try buffer.withUnsafeMutableBufferPointer { try reader.read(into: $0.baseAddress!, frames: 300) }
        #expect(rest == 50 && Array(buffer.prefix(100)) == Array(samples.suffix(100)))
        #expect(try buffer.withUnsafeMutableBufferPointer { try reader.read(into: $0.baseAddress!, frames: 300) } == 0)
        try Data("RIFF....WAVEjunk".utf8).write(to: url)
        #expect(throws: PackInstallError.decode("wav")) { _ = try WAVPackDecoder().open(url) }
    }

    // MARK: Verify

    /// Group B's order: the whole archive against packs.json, unpack, pack.json, every file.
    @Test func verifyChecksTheArchiveThenUnpacksThenEveryFile() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.archive()
        var fractions: [Double] = []
        let manifest = try sandbox.installer().verify(pack, files: files, progress: { fractions.append($0) })
        #expect(manifest.instruments.count == 2 && manifest.licences.count == 1)
        #expect(fractions.first == 0 && fractions.last == 1 && fractions == fractions.sorted())
        #expect(!FileManager.default.fileExists(atPath: try #require(files.archive).path), "The archive goes once unpacked")
        #expect(FileManager.default.fileExists(atPath: files.root.appendingPathComponent("fixture-pad.wav").path))
        // One changed byte anywhere in the archive: the whole-file hash refuses it before unpacking.
        let (_, damaged) = try sandbox.archive()
        let archive = try #require(damaged.archive)
        try Self.flipByte(in: archive, at: 3_000)
        #expect(throws: PackInstallError.integrity("fixture-v1.tar")) { try sandbox.installer().verify(pack, files: damaged) }
        #expect(!FileManager.default.fileExists(atPath: damaged.root.appendingPathComponent("pack.json").path), "Nothing was unpacked")
        // Without the archive's hash in the catalog, the file hashes still catch it.
        let trusting = SoundPack(id: pack.id, version: pack.version, instruments: pack.instruments, downloadBytes: pack.downloadBytes,
                                 installBytes: pack.installBytes, manifestSha256: pack.manifestSha256, minAppBuild: 59, file: pack.file)
        #expect(throws: PackInstallError.self) { try sandbox.installer().verify(trusting, files: damaged) }
    }

    @Test func aDamagedLicenceTextIsRefused() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        try Data("changed".utf8).write(to: try #require(files.files["LICENSES/fixture.txt"]))
        #expect(throws: PackInstallError.integrity("LICENSES/fixture.txt")) { try sandbox.installer().verify(pack, files: files) }
    }

    @Test func verifyChecksEveryFileAndReportsProgress() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        var fractions: [Double] = []
        let manifest = try sandbox.installer().verify(pack, files: files, progress: { fractions.append($0) })
        #expect(manifest.id == pack.id && manifest.instruments.count == 2)
        #expect(fractions.first == 0 && fractions.last == 1 && fractions == fractions.sorted())
    }

    @Test func verifyRefusesDamagedMissingOrForeignFiles() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let installer = sandbox.installer()
        // A flipped byte (same size).
        let wav = try #require(files.files["fixture-keys.wav"])
        try Self.flipByte(in: wav)
        #expect(throws: PackInstallError.integrity("fixture-keys.wav")) { try installer.verify(pack, files: files) }
        try Self.flipByte(in: wav)
        _ = try installer.verify(pack, files: files)
        // A short file.
        let json = try #require(files.files["fixture-pad.json"])
        let original = try Data(contentsOf: json)
        try original.dropLast().write(to: json)
        #expect(throws: PackInstallError.integrity("fixture-pad.json")) { try installer.verify(pack, files: files) }
        try original.write(to: json)
        // A missing file.
        var missing = files; missing.files["fixture-pad.wav"] = nil
        #expect(throws: PackInstallError.integrity("fixture-pad.wav")) { try installer.verify(pack, files: missing) }
        // pack.json that is not the one the catalog names.
        let other = SoundPack(id: pack.id, version: pack.version, instruments: pack.instruments, downloadBytes: pack.downloadBytes,
                              installBytes: pack.installBytes, manifestSha256: String(repeating: "0", count: 64), minAppBuild: 59)
        #expect(throws: PackInstallError.integrity("pack.json")) { try installer.verify(other, files: files) }
        // The catalog says version 2, the files are version 1 (an empty catalog hash trusts the transport).
        let newer = SoundPack(id: pack.id, version: 2, instruments: pack.instruments, downloadBytes: 1, installBytes: 1, manifestSha256: "", minAppBuild: 59)
        #expect(throws: PackInstallError.integrity("pack.json")) { try installer.verify(newer, files: files) }
        #expect(PackInstallError.integrity("x").failure == .integrity && PackInstallError.storage(needed: 1).failure == .storage)
    }

    // MARK: Install

    @Test func installDecodesEveryInstrumentAndMovesThePackIntoPlace() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let installer = sandbox.installer()
        let manifest = try installer.verify(pack, files: files)
        var steps: [[Int]] = []
        let record = try installer.install(pack, manifest: manifest, files: files, progress: { steps.append([$0, $1]) })
        #expect(steps == [[0, 2], [1, 2], [2, 2]])
        #expect(record.version == 1 && record.instruments.map(\.file) == ["fixture-keys.lgs3", "fixture-pad.lgs3"])
        for instrument in record.instruments {
            #expect(instrument.pcmSha256 == PackFixture.pcmSha256(of: instrument.id), "The cache holds exactly the zones, in table order")
            let url = sandbox.layout.cache(pack.id, 1, file: instrument.file)
            #expect(try PackSHA256.file(url) == instrument.fileSha256)
            #expect(installer.cacheURL(pack.id, file: instrument.file) == url)
        }
        let info = try #require(StandInPackCache().check(sandbox.layout.cache(pack.id, 1, file: "fixture-pad.lgs3")))
        #expect(info.channels == 2 && info.zoneCount == 2 && info.rate == PackFixture.rate)
        #expect(installer.installedRecord(pack.id) == record)
        #expect(installer.check(pack.id) == PackHealth(installedVersion: 1, healthy: true))
        #expect(installer.check(pack.id, deep: true).healthy)
        #expect(sandbox.layout.installedIDs() == ["fixture"] && installer.installedBytes() == record.bytes)
        let staging = (try? FileManager.default.contentsOfDirectory(atPath: sandbox.layout.stagingRoot.path)) ?? []
        #expect(staging.isEmpty, "Nothing is left in staging")
        let installedFiles = try FileManager.default.contentsOfDirectory(atPath: sandbox.layout.versionFolder(pack.id, 1).path).sorted()
        #expect(installedFiles == ["fixture-keys.lgs3", "fixture-pad.lgs3"])
        #expect(installer.cacheURL(pack.id, file: "nope.lgs3") == nil && installer.cacheURL("other", file: "fixture-pad.lgs3") == nil)
    }

    @Test func aLosslessSourceMustDecodeToItsPcmHash() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let installer = sandbox.installer()
        var manifest = try installer.verify(pack, files: files)
        manifest.instruments[1].pcmSha256 = String(repeating: "b", count: 64)
        #expect(throws: PackInstallError.integrity("fixture-pad")) { try installer.install(pack, manifest: manifest, files: files) }
        #expect(installer.check(pack.id).installedVersion == nil, "Nothing is installed")
        // AAC hashes are informative only (AudioToolbox and ffmpeg differ).
        manifest.instruments[1].codec = .aac
        var aac = sandbox.installer()
        aac.decoders[.aac] = WAVPackDecoder()
        try aac.install(pack, manifest: manifest, files: files)
        #expect(aac.check(pack.id).healthy)
    }

    @Test func theStorageCheckAsksForOneAndAHalfTimesTheCache() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let manifest = try sandbox.installer().verify(pack, files: files)
        let cache = manifest.instruments.reduce(Int64(0)) { $0 + ($1.installBytes ?? 0) }
        let peak = Int64((Double(cache) * 1.5).rounded(.up))
        #expect(throws: PackInstallError.storage(needed: 1)) {
            try sandbox.installer(free: peak - 1).install(pack, manifest: manifest, files: files)
        }
        try sandbox.installer(free: peak).install(pack, manifest: manifest, files: files)
    }

    /// Fails the n-th instrument, like a process killed mid-install.
    final class FailingCache: PackCacheBackend, @unchecked Sendable {
        let inner = StandInPackCache()
        var begun = 0
        let failAt: Int?
        init(failAt: Int?) { self.failAt = failAt }
        func decodeFLAC(_ flac: URL, zones: URL, to out: URL, headMs: Int) -> String? { nil }
        func beginWrite(_ out: URL, rate: Int, channels: Int, zoneCount: Int, headMs: Int, flags: Int32) -> (any PackCacheSink)? {
            begun += 1
            if begun == failAt { return nil }
            return inner.beginWrite(out, rate: rate, channels: channels, zoneCount: zoneCount, headMs: headMs, flags: flags)
        }
        func check(_ cache: URL) -> PackCacheInfo? { inner.check(cache) }
    }

    @Test func anInterruptedInstallResumesWithTheNextInstrument() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let manifest = try sandbox.installer().verify(pack, files: files)
        let failing = FailingCache(failAt: 2)
        #expect(throws: PackInstallError.cacheUnavailable) { try sandbox.installer(failing).install(pack, manifest: manifest, files: files) }
        #expect(sandbox.installer().check(pack.id).installedVersion == nil)
        let resumed = FailingCache(failAt: nil)
        var steps: [[Int]] = []
        try sandbox.installer(resumed).install(pack, manifest: manifest, files: files, progress: { steps.append([$0, $1]) })
        #expect(resumed.begun == 1, "Only the unfinished instrument is decoded again")
        #expect(steps == [[1, 2], [2, 2]])
        #expect(sandbox.installer().check(pack.id, deep: true).healthy)
        // A cancelled install throws and keeps what it finished.
        let fresh = try Sandbox(); defer { fresh.cleanUp() }
        let (freshPack, freshFiles) = try fresh.fixture()
        #expect(throws: PackInstallError.cancelled) {
            try fresh.installer().install(freshPack, manifest: manifest, files: freshFiles, cancelled: { true })
        }
    }

    @Test func damageIsFoundAndRemoveDeletesEverything() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let installer = sandbox.installer()
        try installer.install(pack, manifest: try installer.verify(pack, files: files), files: files)
        let cache = sandbox.layout.cache(pack.id, 1, file: "fixture-keys.lgs3")
        // Same size, one byte different: only the deep check sees it.
        try Self.flipByte(in: cache, at: 2_000)
        #expect(installer.check(pack.id).healthy && !installer.check(pack.id, deep: true).healthy)
        // Truncated: the cheap launch check sees it.
        let data = try Data(contentsOf: cache)
        try data.prefix(100).write(to: cache)
        #expect(installer.check(pack.id) == PackHealth(installedVersion: 1, healthy: false))
        // Missing.
        try FileManager.default.removeItem(at: cache)
        #expect(!installer.check(pack.id).healthy)
        try installer.remove(pack.id)
        #expect(installer.check(pack.id) == PackHealth(installedVersion: nil, healthy: false))
        #expect(!FileManager.default.fileExists(atPath: sandbox.layout.folder(pack.id).path))
        try installer.remove(pack.id)
    }

    @Test func anUpdateReplacesTheOldVersion() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let installer = sandbox.installer()
        let (v1, files1) = try sandbox.fixture(version: 1)
        try installer.install(v1, manifest: try installer.verify(v1, files: files1), files: files1)
        let (v2, files2) = try sandbox.fixture(version: 2)
        try installer.install(v2, manifest: try installer.verify(v2, files: files2), files: files2)
        #expect(installer.check(v2.id) == PackHealth(installedVersion: 2, healthy: true))
        #expect(!FileManager.default.fileExists(atPath: sandbox.layout.versionFolder(v1.id, 1).path))
        // A repair of the same version replaces it in place.
        try installer.install(v2, manifest: try installer.verify(v2, files: files2), files: files2)
        #expect(installer.check(v2.id, deep: true).healthy)
    }

    @Test func zonesOutOfAudioOrderAreSoughtAndCopiedInTableOrder() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let zonesURL = try #require(files.files["fixture-keys.json"])
        let content = PackFixture.content(of: "fixture-keys")
        var table = content.table
        let audio = content.audio
        table.zones.reverse()
        try JSONEncoder().encode(table).write(to: zonesURL)
        var manifest = try PackManifest.decode(Data(contentsOf: try #require(files.files["pack.json"])))
        manifest.instruments[0].pcmSha256 = nil
        let record = try sandbox.installer().install(pack, manifest: manifest, files: files)
        var hasher = PackSHA256()
        for zone in table.zones { audio[Int(zone.start)..<Int(zone.start) + Int(zone.frames)].withUnsafeBytes { hasher.update($0) } }
        #expect(record.instruments[0].pcmSha256 == hasher.finalize())
        // A zone past the end of the audio fails cleanly.
        table.zones[0].start = 1_000_000
        try JSONEncoder().encode(table).write(to: zonesURL)
        let fresh = try Sandbox(); defer { fresh.cleanUp() }
        #expect(throws: PackInstallError.decode("fixture-keys")) {
            try PackInstaller(layout: fresh.layout, cache: StandInPackCache()).install(pack, manifest: manifest, files: files)
        }
    }

    @Test func codecsTheInstallerCannotDecodeNeedANewerApp() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        var manifest = try sandbox.installer().verify(pack, files: files)
        manifest.instruments[0].codec = .aac
        #expect(throws: PackInstallError.unsupportedCodec("aac")) { try sandbox.installer().install(pack, manifest: manifest, files: files) }
        #expect(PackInstallError.unsupportedCodec("aac").failure == .appUpdateRequired)
    }

    // MARK: The kernel's writer (GrillaPack.h)

    /// Against group A's real writer (`PackCacheWriter`, `PackCache`): the fixture archive is checked,
    /// unpacked and decoded into page-aligned `.lgs3` caches that pass `lg_pack_check`, hash their
    /// PCM exactly like the GrillaPack.h contract, and open as streamed banks.
    @Test func theKernelWriterInstallsTheFixtureArchive() throws {
        #expect(KernelPackCache.isAvailable, "Group A's writer is in")
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, archive) = try sandbox.archive()
        let installer = sandbox.installer(KernelPackCache())
        let manifest = try installer.verify(pack, files: archive)
        let record = try installer.install(pack, manifest: manifest, files: PackFiles(root: archive.root, manifest: manifest))
        for instrument in record.instruments {
            #expect(instrument.pcmSha256 == PackFixture.pcmSha256(of: instrument.id), "\(instrument.id)")
            let url = sandbox.layout.cache(pack.id, 1, file: instrument.file)
            let info = try #require(PackCache.check(url))
            let table = PackFixture.content(of: instrument.id).table
            #expect(info.channels == table.channels && info.zoneCount == table.zones.count && info.rate == table.rate)
            #expect(info.pcmFrames == table.zones.reduce(Int64(0)) { $0 + Int64($1.frames) })
            let long = instrument.id == "fixture-keys"
            #expect(info.flags.contains(.hermite) && info.flags.contains(.streamed) == long, "The writer streams only the zone longer than its head")
            #expect(info.fileBytes == instrument.bytes)
            let bank = try #require(PackCache.load(url, id: instrument.id))
            #expect(bank.isStreamed == long)
        }
        #expect(installer.check(pack.id, deep: true).healthy)
        // A cache with a changed byte in its table fails the kernel's check, so the pack is damaged.
        let keys = sandbox.layout.cache(pack.id, 1, file: "fixture-keys.lgs3")
        try Self.flipByte(in: keys, at: 70)
        #expect(PackCache.check(keys) == nil && !installer.check(pack.id).healthy)
        // FLAC goes through lg_pack_decode; the fixture's WAV is not FLAC, so it is refused cleanly.
        var flac = manifest
        flac.instruments[0].codec = .flac
        let fresh = try Sandbox(); defer { fresh.cleanUp() }
        let (freshPack, freshFiles) = try fresh.fixture()
        #expect(throws: PackInstallError.decode("fixture-keys")) { try fresh.installer(KernelPackCache()).install(freshPack, manifest: flac, files: freshFiles) }
    }

    // MARK: The whole cycle on Linux

    /// The app's effect loop in miniature: the machine decides, this driver does the I/O with the
    /// fixture as the transport. Download → verify → install → remove → damaged → repair.
    @Test func theMachineAndTheInstallerRunTheWholeCycle() throws {
        let sandbox = try Sandbox(); defer { sandbox.cleanUp() }
        let (pack, files) = try sandbox.fixture()
        let installer = sandbox.installer(KernelPackCache())
        let context = PackContext(freeBytes: 10_000_000_000)
        var machine = PackMachine()
        var resolves = 0, ready: [String] = []
        var manifest: PackManifest?

        func run(_ event: PackEvent) throws {
            var queue = machine.send(event, to: pack, context: context)
            while !queue.isEmpty {
                let effect = queue.removeFirst()
                switch effect {
                case .startDownload:
                    for fraction in [0.25, 0.5, 1.0] { queue += machine.send(.transfer(.progress(fraction)), to: pack, context: context) }
                    queue += machine.send(.transfer(.finished(files)), to: pack, context: context)
                case .verify:
                    do {
                        manifest = try installer.verify(pack, files: files)
                        queue += machine.send(.verified(fraction: 1), to: pack, context: context)
                    } catch { queue += machine.send(.verifyFailed, to: pack, context: context) }
                case .install:
                    do {
                        try installer.install(pack, manifest: try #require(manifest), files: files, progress: { done, total in
                            queue += machine.send(.installed(done: done, total: total), to: pack, context: context)
                        })
                    } catch { queue += machine.send(.installFailed((error as? PackInstallError)?.failure ?? .unknown), to: pack, context: context) }
                case .deleteFiles(let id):
                    try installer.remove(id)
                    if machine.state(of: id) == .removing { queue += machine.send(.removed, to: pack, context: context) }
                case .discardDownload(let id): installer.discardStaging(id)
                case .resolveInstruments: resolves += 1
                case .notifyReady(let id): ready.append(id)
                case .pauseDownload, .cancelDownload, .retry, .askCellular: break
                }
            }
        }

        try run(.download)
        #expect(machine.state(of: pack.id) == .installed(version: 1) && ready == ["fixture"] && resolves == 1)
        #expect(machine.availability(streaming: true).installedPacks == ["fixture": 1])
        // A relaunch finds it healthy.
        var relaunched = PackMachine()
        let health = installer.check(pack.id)
        _ = relaunched.send(.reconciled(installedVersion: health.installedVersion, healthy: health.healthy), to: pack, context: context)
        #expect(relaunched.state(of: pack.id) == .installed(version: 1))
        // Remove.
        try run(.remove)
        #expect(machine.state(of: pack.id) == .available && installer.check(pack.id).installedVersion == nil && resolves == 2)
        // Install again, then damage a cache: the launch check marks it damaged and Repair fixes it.
        try run(.download)
        try Data().write(to: sandbox.layout.cache(pack.id, 1, file: "fixture-pad.lgs3"))
        let damaged = installer.check(pack.id)
        try run(.reconciled(installedVersion: damaged.installedVersion, healthy: damaged.healthy))
        #expect(machine.state(of: pack.id) == .damaged && machine.availability(streaming: true).installedPacks.isEmpty)
        try run(.repair)
        #expect(machine.state(of: pack.id) == .installed(version: 1) && installer.check(pack.id, deep: true).healthy)
        #expect(ready == ["fixture", "fixture", "fixture"])
    }
}
