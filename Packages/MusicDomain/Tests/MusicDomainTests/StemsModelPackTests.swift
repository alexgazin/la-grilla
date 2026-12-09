import Testing
import Foundation
@testable import MusicDomain

/// 61 · Group T (architect B3 `ModelPackTests`, with the integrator's catalog decision): the stems model is a
/// `kind: "model"` entry in the existing `packs.json`, kept out of the sound library and never offered to build 60;
/// a tiny `.lgdm` installs through `ModelPacks` (verify, move into `stems-model/v1/`), a bad hash is refused and
/// deleted; the 59 instrument packs decode as before.
struct StemsModelPackTests {
    static func layout() -> PackLayout {
        PackLayout(root: FileManager.default.temporaryDirectory.appendingPathComponent("lg-stems-model-\(UUID().uuidString)", isDirectory: true))
    }
    static func pack(for payload: Data, minAppBuild: Int = 61, version: Int = 1) -> SoundPack {
        let model = ModelInfo(engine: "StemsDSP", engineVersion: "1", file: StemsModel.file, sha256: PackSHA256.hex(payload), bytes: Int64(payload.count),
                              languages: [], parameters: 1, quantization: "f16", licence: "MIT", memoryBytes: 1)
        return SoundPack(id: StemsModel.packID, version: version, instruments: [], downloadBytes: model.bytes, installBytes: model.bytes, manifestSha256: "",
                         minAppBuild: minAppBuild, file: "stems-model-v\(version).lgdm", archiveSha256: model.sha256, titles: ["en": "Stem separation"],
                         credits: [StemsModel.credit], licences: ["MIT"], kind: ModelPacks.kind, model: model)
    }
    /// A tiny `.lgdm`-shaped file (the real container is group S's; the pack system never decodes it).
    static let payload = Data(Array("LGDM".utf8) + [1, 0, 0, 0] + (0..<4_088).map { UInt8($0 % 251) })

    @Test func theModelIsOneEntryOfPacksJSON() throws {
        let instruments = SoundPack(id: "pianos", version: 1, instruments: ["piano"], downloadBytes: 10, installBytes: 20, manifestSha256: "", minAppBuild: 59)
        let catalog = PackCatalog(packs: [instruments, StemsModel.defaultPack, SpeechModel.fast.defaultPack])
        let decoded = try JSONDecoder().decode(PackCatalog.self, from: JSONEncoder().encode(catalog))
        #expect(decoded.packs.count == 3)
        // The sound library never lists a model; build 60 never sees the stems model.
        #expect(decoded.packs.filter { !ModelPacks.isModel($0) }.map(\.id) == ["pianos"])
        #expect(!decoded.packs.filter { $0.minAppBuild <= 60 }.map(\.id).contains(StemsModel.packID))
        // The 59 entry writes no new key.
        let json = String(decoding: try JSONEncoder().encode(instruments), as: UTF8.self)
        #expect(!json.contains("\"kind\"") && !json.contains("\"model\""))
        // The honest card: the licence and the undisclosed training data.
        let pack = StemsModel.defaultPack
        #expect(pack.licences == ["MIT"] && pack.credits.first?.contains("did not disclose") == true && pack.model?.engine == "StemsDSP")
        // Group S's export is the built-in entry now (84,046,464 bytes), so the card can download it.
        #expect(!StemsModel.isPlaceholder(pack) && pack.model?.bytes == StemsModel.modelBytes && pack.archiveSha256 == StemsModel.modelSha256)
    }

    @Test func theServersEntryAnswersFirstWhenThisBuildMayInstallIt() {
        let server = Self.pack(for: Self.payload)
        #expect(StemsModel.pack(in: [server], appBuild: 61) == server && !StemsModel.isPlaceholder(server))
        #expect(StemsModel.pack(in: [Self.pack(for: Self.payload, minAppBuild: 62)], appBuild: 61) == StemsModel.defaultPack)
        #expect(StemsModel.pack(in: [], appBuild: 61) == StemsModel.defaultPack)
    }

    @Test func aTinyModelInstallsAndABadOneIsRefused() throws {
        let layout = Self.layout()
        defer { try? FileManager.default.removeItem(at: layout.root) }
        try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true)
        let pack = Self.pack(for: Self.payload)
        let download = layout.root.appendingPathComponent("download.lgdm")
        try Self.payload.write(to: download)
        let installed = try ModelPacks.install(downloaded: download, pack: pack, layout: layout)
        #expect(installed.path.hasSuffix("stems-model/v1/htdemucs-4s.lgdm") && ModelPacks.installed(pack, layout: layout) == installed)
        #expect(ModelPacks.verify(pack, layout: layout))
        // A damaged download (same size, wrong bytes) is refused and deleted, so the next try downloads again.
        var damaged = Self.payload; damaged[10] ^= 0xFF
        try damaged.write(to: download)
        #expect(throws: PackInstallError.self) { try ModelPacks.install(downloaded: download, pack: Self.pack(for: Self.payload, version: 2), layout: layout) }
        #expect(!FileManager.default.fileExists(atPath: download.path))
        #expect(ModelPacks.installed(pack, layout: layout) == installed, "the installed version stays")
        ModelPacks.remove(StemsModel.packID, layout: layout)
        #expect(ModelPacks.installed(pack, layout: layout) == nil)
    }
}
