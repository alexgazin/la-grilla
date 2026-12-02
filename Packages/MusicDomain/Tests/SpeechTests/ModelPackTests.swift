import Testing
import Foundation
@testable import MusicDomain

/// 60 · Voice 2.0 (group G, architect B2 `ModelPackTests`): `kind: model` packs, the sha check, the install path,
/// purge and re-download, the unload policy, and that no model ships in the app.
struct ModelPackTests {
    func layout() throws -> PackLayout {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lg-models-\(UUID().uuidString)", isDirectory: true)
        return PackLayout(root: root)
    }

    func fakePack(_ data: Data, version: Int = 1) -> SoundPack {
        let model = ModelInfo(engineVersion: "1.9.4", file: "ggml-test.bin", sha256: PackSHA256.hex(data), bytes: Int64(data.count),
                              parameters: 1, quantization: "q8_0", memoryBytes: 1)
        return ModelPacks.pack(id: "voice-test", version: version, titles: ["en": "Test"], model: model)
    }

    @Test func modelPacksDecodeAndInstrumentPacksStayAsIn59() throws {
        let pack = SpeechModel.fast.defaultPack
        let data = try JSONEncoder().encode(pack)
        let decoded = try JSONDecoder().decode(SoundPack.self, from: data)
        #expect(decoded == pack && ModelPacks.isModel(decoded) && decoded.kind == "model")
        #expect(decoded.model?.file == "ggml-base-q8_0.bin" && decoded.model?.licence == "MIT" && decoded.minAppBuild == 60)
        // A 59 instrument pack has no new keys.
        let instruments = SoundPack(id: "pianos", version: 1, instruments: ["piano"], downloadBytes: 10, installBytes: 20, manifestSha256: "", minAppBuild: 59)
        let json = String(decoding: try JSONEncoder().encode(instruments), as: UTF8.self)
        #expect(!json.contains("\"kind\"") && !json.contains("\"model\""))
        #expect(!ModelPacks.isModel(instruments))
        // A server entry with kind and model decodes.
        let server = #"{"id":"voice-small","version":1,"kind":"model","title":{"en":"Speech model · Accurate"},"bytes":190085487,"installBytes":190085487,"sha256":"ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb","file":"voice-small-v1.bin","instruments":[],"licences":["MIT"],"credits":["OpenAI Whisper"],"minAppBuild":60,"model":{"engine":"whisper.cpp","engineVersion":"1.9.4","file":"ggml-small-q5_1.bin","sha256":"ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb","bytes":190085487,"languages":["ru","en"],"parameters":244000000,"quantization":"q5_1","licence":"MIT","memoryBytes":400000000}}"#
        let small = try JSONDecoder().decode(SoundPack.self, from: Data(server.utf8))
        #expect(ModelPacks.isModel(small) && small.model?.quantization == "q5_1")
    }

    @Test func installChecksTheShaAndMovesTheFileIntoPlace() throws {
        let layout = try layout()
        defer { try? FileManager.default.removeItem(at: layout.root) }
        let payload = Data((0..<4096).map { UInt8($0 % 251) })
        let pack = fakePack(payload)
        let download = layout.root.appendingPathComponent("download.bin")
        try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true)
        try payload.write(to: download)
        let installed = try ModelPacks.install(downloaded: download, pack: pack, layout: layout)
        #expect(installed.path.hasSuffix("voice-test/v1/ggml-test.bin"))
        #expect(ModelPacks.installed(pack, layout: layout) == installed)
        #expect(ModelPacks.verify(pack, layout: layout))
        #expect(!FileManager.default.fileExists(atPath: download.path), "Moved, not copied")
        // A newer version replaces the old folder.
        let next = fakePack(payload, version: 2)
        try payload.write(to: download)
        try ModelPacks.install(downloaded: download, pack: next, layout: layout)
        #expect(ModelPacks.installed(next, layout: layout) != nil)
        #expect(!FileManager.default.fileExists(atPath: layout.versionFolder("voice-test", 1).path))
        // Purge, then the pack is missing (the app downloads again).
        ModelPacks.remove("voice-test", layout: layout)
        #expect(ModelPacks.installed(next, layout: layout) == nil)
    }

    @Test func aDamagedDownloadIsRefusedAndDeleted() throws {
        let layout = try layout()
        defer { try? FileManager.default.removeItem(at: layout.root) }
        let payload = Data(repeating: 7, count: 2048)
        let pack = fakePack(payload)
        try FileManager.default.createDirectory(at: layout.root, withIntermediateDirectories: true)
        let download = layout.root.appendingPathComponent("download.bin")
        var damaged = payload; damaged[100] = 8
        try damaged.write(to: download)
        #expect(throws: PackInstallError.integrity("ggml-test.bin")) { try ModelPacks.install(downloaded: download, pack: pack, layout: layout) }
        #expect(!FileManager.default.fileExists(atPath: download.path))
        try Data(repeating: 7, count: 100).write(to: download)
        #expect(throws: PackInstallError.integrity("ggml-test.bin")) { try ModelPacks.install(downloaded: download, pack: pack, layout: layout) }
        // An installed file that lost bytes reads as damaged.
        try payload.write(to: download)
        let installed = try ModelPacks.install(downloaded: download, pack: pack, layout: layout)
        try Data(repeating: 7, count: 10).write(to: installed)
        #expect(ModelPacks.installed(pack, layout: layout) == nil)
    }

    @Test func unloadPolicyAndThreads() {
        #expect(!SpeechModelPolicy.shouldUnload(secondsSinceLastUse: 60, memoryWarning: false))
        #expect(SpeechModelPolicy.shouldUnload(secondsSinceLastUse: 121, memoryWarning: false))
        #expect(SpeechModelPolicy.shouldUnload(secondsSinceLastUse: 1, memoryWarning: true))
        #expect(SpeechModelPolicy.threads(audioRunning: true) == 2 && SpeechModelPolicy.threads(audioRunning: false) == 4)
        #expect(SpeechModelPolicy.handsFreeFits(availableBytes: 600_000_000, model: .fast))
        #expect(!SpeechModelPolicy.handsFreeFits(availableBytes: 300_000_000, model: .fast))
    }

    @Test func theDefaultsAreTheManagersModels() {
        #expect(SpeechModel.fast.defaultPack.model?.quantization == "q8_0" && SpeechModel.fast.packID == "voice-base")
        #expect(SpeechModel.accurate.defaultPack.model?.quantization == "q5_1" && SpeechModel.accurate.packID == "voice-small")
        #expect(SpeechModel.allCases.allSatisfy { $0.defaultPack.downloadBytes > 50_000_000 && PackSHA256.isHex($0.defaultPack.model?.sha256 ?? "") })
    }

    /// 60 integration (the speech gate decision, BUILD60 §3): Russian dictation recommends "Accurate"; commands keep
    /// "Fast" whenever it is installed; a Russian dictated phrase gets the "check the words" note.
    @Test func russianDictationTakesTheAccurateModelAndCommandsStayFast() {
        #expect(SpeechModelChoice.russian(language: .ru, appLanguage: "en"))
        #expect(SpeechModelChoice.russian(language: .auto, appLanguage: "ru-RU"))
        #expect(!SpeechModelChoice.russian(language: .en, appLanguage: "ru"), "English dictation chosen on purpose")
        #expect(!SpeechModelChoice.russian(language: .auto, appLanguage: "en"))
        // The download card.
        #expect(SpeechModelChoice.recommended(for: .assistant, russian: true) == .accurate)
        #expect(SpeechModelChoice.recommended(for: .wholeSong, russian: true) == .accurate)
        #expect(SpeechModelChoice.recommended(for: .commands, russian: true) == .fast)
        #expect(SpeechModelChoice.recommended(for: .assistant, russian: false) == .fast)
        #expect(SpeechModelChoice.recommended(for: nil, russian: true) == .fast)
        // Which installed model a phrase uses.
        let both: Set<SpeechModel> = [.fast, .accurate]
        #expect(SpeechModelChoice.model(for: .assistant, russian: true, chosen: .fast, installed: both) == .accurate)
        #expect(SpeechModelChoice.model(for: .commands, russian: true, chosen: .accurate, installed: both) == .fast)
        #expect(SpeechModelChoice.model(for: .handsFree, russian: true, chosen: .accurate, installed: both) == .fast)
        #expect(SpeechModelChoice.model(for: .chord, russian: false, chosen: .accurate, installed: both) == .fast)
        #expect(SpeechModelChoice.model(for: .assistant, russian: false, chosen: .accurate, installed: both) == .accurate)
        #expect(SpeechModelChoice.model(for: .commands, russian: true, chosen: .accurate, installed: [.accurate]) == .accurate)
        #expect(SpeechModelChoice.model(for: .assistant, russian: true, chosen: .fast, installed: [.fast]) == .fast)
        #expect(SpeechModelChoice.model(for: .assistant, russian: true, chosen: .fast, installed: []) == nil)
        // The note under a dictated Russian phrase (an editable draft), never under commands or English.
        #expect(SpeechModelChoice.needsCheckNote(.assistant, text: "сделай припев плотнее и добавь струнные"))
        #expect(SpeechModelChoice.needsCheckNote(.wholeSong, text: "тёплый инди-поп про лето, chorus погромче"))
        #expect(!SpeechModelChoice.needsCheckNote(.assistant, text: "make the chorus fuller"))
        #expect(!SpeechModelChoice.needsCheckNote(.commands, text: "темп девяносто"))
        #expect(!SpeechModelChoice.needsCheckNote(.wholeSong, text: "90"))
        #expect(VoiceEntry.allCases.filter(\.isDictation) == [.assistant, .wholeSong])
    }

    @Test func theAppBundlesNoModel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardized
        for folder in ["Resources", "App", "Features", "AudioRuntime", "Packages/MusicDomain/Sources"] {
            let enumerator = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                let name = url.lastPathComponent
                #expect(!(name.hasPrefix("ggml-") && name.hasSuffix(".bin")) && !name.hasSuffix(".mlmodelc") && !name.hasSuffix(".gguf"), "\(url.path)")
            }
        }
    }
}
