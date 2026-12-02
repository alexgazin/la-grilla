import Foundation

// MARK: - 60 · Model packs (group G, architect A11.5, BUILD60 §3)
//
// The speech model is a pack on our server like the 59 sound packs, with `kind: "model"`: one file, checked by
// its sha256 and moved to `Application Support/Models/<id>/v<version>/` (out of iCloud backup), never decoded.
// The IPA never bundles a model (`audit_release.py` refuses `ggml-*.bin`). The same path serves 61's stems model.

/// What a model pack holds (`SoundPack.model`).
public struct ModelInfo: Codable, Equatable, Sendable {
    /// "whisper.cpp".
    public var engine: String
    /// The engine release the file was made for ("1.9.4").
    public var engineVersion: String
    /// The file's name inside the pack folder ("ggml-base-q8_0.bin").
    public var file: String
    /// SHA-256 of the file (lowercase hex).
    public var sha256: String
    public var bytes: Int64
    /// "ru", "en".
    public var languages: [String]
    /// Parameters of the network (74 M for base, 244 M for small).
    public var parameters: Int64
    /// "q8_0", "q5_1".
    public var quantization: String
    /// "MIT" (OpenAI Whisper weights).
    public var licence: String
    /// RAM while loaded, measured by the speech gate (bytes), for the memory guard.
    public var memoryBytes: Int64
    public init(engine: String = "whisper.cpp", engineVersion: String, file: String, sha256: String, bytes: Int64, languages: [String] = ["ru", "en"],
                parameters: Int64, quantization: String, licence: String = "MIT", memoryBytes: Int64) {
        self.engine = engine; self.engineVersion = engineVersion; self.file = file; self.sha256 = sha256; self.bytes = bytes
        self.languages = languages; self.parameters = parameters; self.quantization = quantization; self.licence = licence; self.memoryBytes = memoryBytes
    }
}

/// The speech models (BUILD60 §3): base q8_0 by default ("Fast"), small q5_1 "Accurate" for long requests and noisy
/// rooms, and (60-G2) large-v3-turbo q5_0 "Maximum" for Russian dictation on iPhones with 6 GB of memory or more. All
/// download on first use; none is in the IPA.
public enum SpeechModel: String, CaseIterable, Codable, Sendable {
    case fast = "voice-base"
    case accurate = "voice-small"
    /// 60-G2 speech gate: the only candidate at the Russian dictation target (WER ≤ 22 %: 19.5–23 % on the synthetic
    /// voices, 6.5 % on real ones); about 0.75 GB in memory and several seconds per phrase on the CPU, so it is offered
    /// for Russian dictation on 6 GB iPhones only.
    case maximum = "voice-max"

    /// The pack id on our server.
    public var packID: String { rawValue }
    /// `Voice.strings` keys of the segment titles (design §21.6).
    public var titleKey: String {
        switch self { case .fast: "Fast"; case .accurate: "Accurate"; case .maximum: "Maximum" }
    }
    public var subtitleKey: String {
        switch self {
        case .fast: "Commands and short phrases"
        case .accurate: "Long requests and noisy rooms"
        case .maximum: "Best Russian dictation · slower · iPhones with 6 GB"
        }
    }
    /// Index of the segment (`speech.settings.model.0…2`).
    public var segment: Int {
        switch self { case .fast: 0; case .accurate: 1; case .maximum: 2 }
    }

    /// The least physical memory an iPhone needs for the model: "6 GB" iPhones report a little less than the label
    /// (about 5.6–5.9 GB), 4 GB ones about 3.7 GB.
    public var minimumDeviceMemory: UInt64 { self == .maximum ? 5_000_000_000 : 0 }
    public func available(deviceMemory: UInt64) -> Bool { deviceMemory >= minimumDeviceMemory }
    /// The models this iPhone is offered, in segment order.
    public static func offered(deviceMemory: UInt64) -> [SpeechModel] { allCases.filter { model in model.available(deviceMemory: deviceMemory) } }
    /// Whether partial text is decoded while the phrase goes on: Maximum takes seconds per pass, so it decodes once.
    public var decodesPartials: Bool { self != .maximum }

    /// The pack entries we publish (`packs.json`), with the files the speech gate measured. The server's copy
    /// answers first; these keep the offer card honest before the catalog has loaded.
    public var defaultPack: SoundPack {
        switch self {
        case .fast:
            return ModelPacks.pack(id: packID, version: 1, titles: ["en": "Speech model · Fast", "ru": "Модель речи · Быстрая"],
                                   model: ModelInfo(engineVersion: "1.9.4", file: "ggml-base-q8_0.bin",
                                                    sha256: "c577b9a86e7e048a0b7eada054f4dd79a56bbfa911fbdacf900ac5b567cbb7d9",
                                                    bytes: 81_768_585, parameters: 74_000_000, quantization: "q8_0", memoryBytes: 190_000_000))
        case .accurate:
            return ModelPacks.pack(id: packID, version: 1, titles: ["en": "Speech model · Accurate", "ru": "Модель речи · Точная"],
                                   model: ModelInfo(engineVersion: "1.9.4", file: "ggml-small-q5_1.bin",
                                                    sha256: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb",
                                                    bytes: 190_085_487, parameters: 244_000_000, quantization: "q5_1", memoryBytes: 400_000_000))
        case .maximum:
            return ModelPacks.pack(id: packID, version: 1, titles: ["en": "Speech model · Maximum", "ru": "Модель речи · Максимальная"],
                                   model: ModelInfo(engineVersion: "1.9.4", file: "ggml-large-v3-turbo-q5_0.bin",
                                                    sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2",
                                                    bytes: 574_041_195, parameters: 809_000_000, quantization: "q5_0", memoryBytes: 760_000_000))
        }
    }
}

public enum ModelPacks {
    public static let kind = "model"
    /// `Application Support/Models`.
    public static let folder = "Models"

    static func pack(id: String, version: Int, titles: [String: String], model: ModelInfo) -> SoundPack {
        SoundPack(id: id, version: version, instruments: [], downloadBytes: model.bytes, installBytes: model.bytes, manifestSha256: "",
                  minAppBuild: 60, file: "\(id)-v\(version).bin", archiveSha256: model.sha256, titles: titles,
                  credits: ["OpenAI Whisper (MIT weights), converted for whisper.cpp \(model.engineVersion) (MIT), \(model.quantization)"],
                  licences: [model.licence], kind: kind, model: model)
    }

    /// True for a pack that holds a model rather than instruments.
    public static func isModel(_ pack: SoundPack) -> Bool { pack.kind == kind && pack.model != nil }

    /// Where an installed model lives: `Models/<id>/v<version>/<file>`.
    public static func installedFile(_ pack: SoundPack, layout: PackLayout) -> URL? {
        guard let model = pack.model else { return nil }
        return layout.cache(pack.id, pack.version, file: model.file)
    }

    /// The installed record of a model pack (its file and hash), as the 59 packs keep theirs.
    public static func record(_ pack: SoundPack) -> InstalledPackRecord? {
        guard let model = pack.model else { return nil }
        return InstalledPackRecord(id: pack.id, version: pack.version,
                                   instruments: [.init(id: pack.id, file: model.file, bytes: model.bytes, pcmSha256: "", fileSha256: model.sha256)])
    }

    /// Installs a downloaded model file: checks its size and sha256, moves it into place (the old version is
    /// removed only after the new one is in place) and writes `installed.json`. Throws `.integrity` on a
    /// wrong file, which is then deleted so the next try downloads again.
    @discardableResult
    public static func install(downloaded: URL, pack: SoundPack, layout: PackLayout, cancelled: () -> Bool = { false }) throws -> URL {
        guard isModel(pack), let model = pack.model, let target = installedFile(pack, layout: layout), let record = record(pack) else {
            throw PackInstallError.badManifest("not a model pack")
        }
        let manager = FileManager.default
        let size = (try? manager.attributesOfItem(atPath: downloaded.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == model.bytes else { try? manager.removeItem(at: downloaded); throw PackInstallError.integrity(model.file) }
        let hash = try PackSHA256.file(downloaded, cancelled: cancelled)
        guard hash == model.sha256.lowercased() else { try? manager.removeItem(at: downloaded); throw PackInstallError.integrity(model.file) }
        try layout.prepare()
        let folder = layout.versionFolder(pack.id, pack.version)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if manager.fileExists(atPath: target.path) { try manager.removeItem(at: target) }
        try manager.moveItem(at: downloaded, to: target)
        PackLayout.excludeFromBackup(folder)
        let data = try JSONEncoder().encode(record)
        try data.write(to: layout.record(pack.id), options: .atomic)
        // Older versions go once the new one is in place.
        let versions = (try? manager.contentsOfDirectory(atPath: layout.folder(pack.id).path)) ?? []
        for name in versions where name.hasPrefix("v") && name != "v\(pack.version)" {
            try? manager.removeItem(at: layout.folder(pack.id).appendingPathComponent(name))
        }
        return target
    }

    /// The installed model file when its record matches the pack and the file has the recorded size; nil
    /// otherwise (the caller offers "Download again" for a damaged one).
    public static func installed(_ pack: SoundPack, layout: PackLayout) -> URL? {
        guard let target = installedFile(pack, layout: layout), let model = pack.model,
              let data = try? Data(contentsOf: layout.record(pack.id)),
              let record = try? JSONDecoder().decode(InstalledPackRecord.self, from: data),
              record.version == pack.version, record.instruments.first?.fileSha256 == model.sha256 else { return nil }
        let size = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value
        return size == model.bytes ? target : nil
    }

    /// A deep check (sha256 of the whole file), for "repair".
    public static func verify(_ pack: SoundPack, layout: PackLayout) -> Bool {
        guard let target = installed(pack, layout: layout), let model = pack.model else { return false }
        return (try? PackSHA256.file(target)) == model.sha256
    }

    /// Removes the model and its record ("Remove the model").
    public static func remove(_ id: String, layout: PackLayout) {
        try? FileManager.default.removeItem(at: layout.folder(id))
    }
}

/// Which model a phrase decodes with, and which one the download card recommends (BUILD60 §3, speech gate). Round 1
/// missed Russian dictation (WER 47.6 % on "Fast", 28.9 % on "Accurate", target ≤ 22 %); 60-G2 measured "Maximum"
/// (large-v3-turbo q5_0) at 19.5–23 % on the synthetic voices (6.5 % on real LibriVox voices, where "Fast" makes 36.3 %),
/// so Russian dictation recommends "Maximum" on iPhones that can hold it and "Accurate" on the others, commands keep
/// "Fast" whenever it is installed, and a Russian phrase decoded without "Maximum" lands as an editable draft with a
/// one-line note.
public enum SpeechModelChoice {
    /// Russian dictation: the recognition language is Russian, or Auto while the app runs in Russian.
    public static func russian(language: VoiceLanguage, appLanguage: String) -> Bool {
        language == .ru || (language == .auto && appLanguage.lowercased().hasPrefix("ru"))
    }

    /// The model the download card lists first and selects. `deviceMemory`: the iPhone's physical memory (0 = unknown,
    /// "Maximum" not offered).
    public static func recommended(for entry: VoiceEntry?, russian: Bool, deviceMemory: UInt64 = 0) -> SpeechModel {
        guard (entry?.isDictation ?? false) && russian else { return .fast }
        return SpeechModel.maximum.available(deviceMemory: deviceMemory) ? .maximum : .accurate
    }

    /// The models the download card shows, the recommended one first: Russian dictation also shows "Maximum" where the
    /// iPhone can hold it; everything else shows "Fast" and "Accurate".
    public static func offer(for entry: VoiceEntry?, russian: Bool, deviceMemory: UInt64 = 0) -> [SpeechModel] {
        switch recommended(for: entry, russian: russian, deviceMemory: deviceMemory) {
        case .maximum: [.maximum, .accurate, .fast]
        case .accurate: [.accurate, .fast]
        case .fast: [.fast, .accurate]
        }
    }

    /// The installed model a phrase uses: Russian dictation takes "Maximum", then "Accurate", when they are there;
    /// commands take "Fast" when it is there (never "Maximum" while another is installed: hands-free needs a quick
    /// answer); otherwise the chosen model, otherwise whichever is installed. Models this iPhone cannot hold are
    /// skipped. Nil when none is usable.
    public static func model(for entry: VoiceEntry, russian: Bool, chosen: SpeechModel, installed: Set<SpeechModel>,
                             deviceMemory: UInt64 = .max) -> SpeechModel? {
        let usable = installed.filter { model in model.available(deviceMemory: deviceMemory) }
        if entry.isDictation, russian, usable.contains(.maximum) { return .maximum }
        if entry.isDictation, russian, usable.contains(.accurate) { return .accurate }
        if !entry.isDictation, usable.contains(.fast) { return .fast }
        if !entry.isDictation, chosen == .maximum, let quicker = [SpeechModel.accurate].first(where: { usable.contains($0) }) { return quicker }
        if usable.contains(chosen) { return chosen }
        return SpeechModel.allCases.first { usable.contains($0) }
    }

    /// "Check the words: Russian dictation is still learning" under a dictated phrase that is mostly Cyrillic, unless
    /// "Maximum" decoded it (the model that reaches the Russian target).
    public static func needsCheckNote(_ entry: VoiceEntry, text: String, model: SpeechModel? = nil) -> Bool {
        guard entry.isDictation, model != .maximum else { return false }
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }
        let cyrillic = letters.filter { (0x0400...0x04FF).contains($0.value) }
        return cyrillic.count * 2 >= letters.count
    }
}

/// When the loaded model is let go (architect A11.4): 2 minutes after its last use, on a memory warning, and
/// before hands-free when the free memory is short on a 3 GB iPhone.
public enum SpeechModelPolicy {
    public static let unloadAfterSeconds = 120.0
    /// The instrument headroom guard of 59 (A3): hands-free needs this much free memory with the model loaded.
    public static let handsFreeHeadroomBytes: Int64 = 350_000_000
    /// Threads: 2 while audio runs, 4 when the app is idle (device targets of A11.2).
    public static func threads(audioRunning: Bool) -> Int32 { audioRunning ? 2 : 4 }

    public static func shouldUnload(secondsSinceLastUse: Double, memoryWarning: Bool) -> Bool {
        memoryWarning || secondsSinceLastUse >= unloadAfterSeconds
    }

    /// Whether hands-free may keep the model loaded with this much memory available.
    public static func handsFreeFits(availableBytes: Int64, model: SpeechModel) -> Bool {
        let need = (model.defaultPack.model?.memoryBytes ?? 0) + handsFreeHeadroomBytes
        return availableBytes >= need
    }
}

/// What the talk button shows about the model (design §21.1.4).
public enum SpeechPackState: Equatable, Sendable {
    case missing
    case downloading(Double)
    case ready
    case damaged
    case failed(PackFailure)

    /// The state `--speech-pack=<none|fast|accurate|downloading|damaged>` fakes in UI tests.
    public static func fixture(_ value: String?) -> SpeechPackState? {
        switch value {
        case "none": .missing
        case "fast", "accurate": .ready
        case "downloading": .downloading(0.42)
        case "damaged": .damaged
        default: nil
        }
    }
}
