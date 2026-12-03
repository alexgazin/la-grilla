import Foundation
@testable import MusicDomain

/// 59 · A small catalog shaped like group B's generated table (ids, families, roles, genres, packs
/// and the jRhodes credit as in `scripts/instruments/recipes`), built through the same row mapping
/// the generated file uses. Tests bind it with `InstrumentFixtures.with { … }`; the shipped catalog
/// (only the two 58 entries until B lands) stays untouched.
enum InstrumentFixtures {
    static let cc0 = SourceCredit(collection: "vsco-2-ce", url: "https://github.com/sgossner/VSCO-2-CE", version: "4403009", license: "CC0-1.0")
    static let rhodesSource = SourceCredit(collection: "jrhodes3d", url: "https://github.com/sfzinstruments/jlearman.jRhodes3d", version: "1",
                                           license: "CC-BY-4.0", credit: SourceCredit.jRhodesCredit)

    static func core(_ id: String, layers: Int = 3) -> CoreAsset {
        CoreAsset(folder: "Instruments", file: "core/\(id).m4a", manifest: "core/\(id).json", format: "LGS3",
                  sha256: String(repeating: "a", count: 64), bytes: 1_000_000, ramBytes: 4_000_000, layers: layers, roundRobin: 1, rate: 32_000)
    }

    static func pack(_ code: String, install: Int64 = 400_000_000, zones: Int? = nil, release: Bool = false) -> PackRef {
        PackRef(packID: code, file: "instrument.lgs3", layers: 5, roundRobin: 2, releaseSamples: release, installBytes: install, zoneCount: zones, stereo: false)
    }

    static func row(_ id: String, kind: String = "melodic", family: String, roles: [String], gm: Int?, range: ClosedRange<Int> = 36...96,
                    articulations: [String] = [], bend: String = "full", release: Double = 0.25, chokes: [[Int]]? = nil, fallback: String = "piano",
                    title: String, tags: [String] = [], genres: [String], pads: [Int: String]? = nil, core: Bool = true, full: PackRef?,
                    source: SourceCredit = cc0, tier: String = "standard") -> InstrumentEntry {
        InstrumentEntry.generated(id: id, kind: kind, family: family, tier: tier, roles: roles, gmProgram: gm, range: range, comfortable: nil,
                                  articulations: articulations, bendPolicy: bend, releaseSeconds: release, chokeGroups: chokes, fallback: fallback,
                                  titleKey: "instrument." + id, title: title, tags: tags, genres: genres, claudeVisible: true,
                                  padLabelKeys: pads, core: core ? Self.core(id) : nil, full: full, source: source)
    }

    static let kitPads: [Int: String] = [0: "instrument.kit.pad.0", 1: "instrument.kit.pad.1", 2: "instrument.kit.pad.2", 3: "instrument.kit.pad.3",
                                         5: "instrument.kit.pad.5", 9: "instrument.kit.pad.9", 10: "instrument.kit.pad.10"]

    static let generated: [InstrumentEntry] = [
        // The 58 id as a pack-only full version (B's recipes list it in P02).
        row("piano-v2", family: "keys", roles: ["harmony", "melody"], gm: 0, bend: "none", release: 0.6, title: "Studio piano", genres: [], core: false,
            full: pack("P02", install: 900_000_000, zones: 352, release: true)),
        row("grand-steinway", family: "keys", roles: ["harmony", "melody"], gm: 0, articulations: ["sustain", "release"], bend: "none", release: 0.6,
            title: "Concert grand", tags: ["grand", "рояль", "steinway"], genres: ["pop", "jazz", "rnb", "acoustic"], full: pack("P01", release: true), tier: "hero"),
        row("rhodes", family: "keys", roles: ["harmony", "melody"], gm: 4, bend: "vibratoOnly", release: 0.4, fallback: "electric-piano",
            title: "Rhodes electric piano", tags: ["rhodes", "electric piano", "электропиано"], genres: ["rnb", "lofi", "jazz", "funk", "pop"],
            full: pack("P20"), source: rhodesSource),
        row("strings-ensemble", family: "strings", roles: ["harmony", "melody"], gm: 48, bend: "vibratoOnly", release: 0.4, fallback: "synth-string-pad",
            title: "String ensemble", tags: ["strings", "ensemble", "orchestra", "струнные", "оркестр"], genres: ["pop", "rnb", "world"], full: pack("P07"), tier: "looped"),
        row("violins", family: "strings", roles: ["harmony", "melody"], gm: 40, bend: "vibratoOnly", release: 0.4, fallback: "synth-string-pad",
            title: "Violins", tags: ["violin", "violins", "strings", "струнные"], genres: ["pop", "rnb", "world"], full: pack("P07"), tier: "looped"),
        row("brass-section", family: "brass", roles: ["harmony", "melody"], gm: 61, release: 0.25, fallback: "synth-synth-brass",
            title: "Brass section", tags: ["brass", "horns", "медь", "духовые"], genres: ["pop", "funk", "world", "rnb"], full: pack("P08")),
        row("trumpet", family: "brass", roles: ["melody", "harmony"], gm: 56, release: 0.25, fallback: "synth-synth-brass",
            title: "Trumpet", tags: ["trumpet", "труба"], genres: ["pop", "funk", "world", "rnb"], full: pack("P08")),
        row("sax-tenor", family: "woodwinds", roles: ["melody"], gm: 66, release: 0.2, fallback: "tenor-sax",
            title: "Tenor sax", tags: ["sax", "saxophone", "tenor", "саксофон"], genres: ["pop", "world", "lofi", "jazz"], full: pack("P09")),
        row("concert-flute", family: "woodwinds", roles: ["melody"], gm: 73, release: 0.2, fallback: "flute",
            title: "Flute", tags: ["flute", "флейта"], genres: ["pop", "world", "lofi", "jazz"], full: pack("P09")),
        row("glockenspiel", family: "mallets", roles: ["harmony", "melody"], gm: 9, bend: "none", release: 0.3, fallback: "synth-bell-keys",
            title: "Glockenspiel", tags: ["glockenspiel", "bells", "глокеншпиль"], genres: ["pop", "world", "lofi", "jazz"], full: pack("P10")),
        row("bass-finger", family: "bass", roles: ["bass"], gm: 33, release: 0.12, fallback: "synth-finger-bass",
            title: "Finger bass", tags: ["bass", "finger", "бас", "пальцами"], genres: ["pop", "funk", "rnb", "rock", "jazz"], full: pack("P06")),
        row("upright-pizz", family: "bass", roles: ["bass"], gm: 32, bend: "vibratoOnly", release: 0.15, fallback: "synth-finger-bass",
            title: "Upright bass", tags: ["upright", "double bass", "контрабас"], genres: ["jazz", "acoustic", "lofi", "boomBap"], full: pack("P06")),
        // Only in a pack: plays its fallback until P11 is installed.
        row("didgeridoo", family: "world", roles: ["bass", "melody"], gm: 111, release: 0.3, fallback: "synth-808-sub",
            title: "Didgeridoo", tags: ["didgeridoo", "диджериду"], genres: ["world"], core: false, full: pack("P11", install: 120_000_000)),
        row("tex-wine-glasses", kind: "texture", family: "texture", roles: ["harmony", "melody"], gm: nil, bend: "none", release: 0.8, fallback: "ambientPad",
            title: "Singing glasses", tags: ["glasses"], genres: ["world", "lofi", "pop"], full: pack("P19")),
        row("kit-brushes", kind: "kit", family: "drumKit", roles: ["drums"], gm: nil, range: 0...15, articulations: ["roundRobin"], bend: "none",
            release: 0.2, chokes: [[2, 3]], fallback: "brushes", title: "Jazz brushes", tags: ["drums", "brushes", "jazz", "щётки"],
            genres: ["jazz", "acoustic", "lofi", "rnb"], pads: kitPads, full: pack("P16"), tier: "kit"),
        row("kit-studio", kind: "kit", family: "drumKit", roles: ["drums"], gm: nil, range: 0...15, articulations: ["roundRobin"], bend: "none",
            release: 0.2, chokes: [[2, 3]], fallback: "pocket", title: "Studio acoustic kit", tags: ["drums", "acoustic", "studio"],
            genres: ["pop", "rock", "funk", "rnb", "jazz", "acoustic"], pads: kitPads, full: pack("P15"), tier: "kit"),
        row("kit-rock", kind: "kit", family: "drumKit", roles: ["drums"], gm: nil, range: 0...15, bend: "none", release: 0.2, chokes: [[2, 3]],
            fallback: "rock", title: "Big rock kit", tags: ["drums", "rock"], genres: ["rock", "pop", "funk"], pads: kitPads, full: pack("P17"), tier: "kit"),
        row("kit-lofi", kind: "kit", family: "drumKit", roles: ["drums"], gm: nil, range: 0...15, bend: "none", release: 0.2, chokes: [[2, 3]],
            fallback: "lofi", title: "Lo-fi kit", tags: ["drums", "lofi"], genres: ["lofi", "boomBap", "rnb", "jazz"], pads: kitPads, full: pack("P18"), tier: "kit"),
    ]

    /// The shipped legacy entries plus the rows above, merged exactly as the app merges them.
    static let entries = InstrumentCatalog.merge(legacy: InstrumentCatalog.legacy, generated: generated)
    static let catalog = InstrumentCatalog.Entries(entries)

    /// Runs `body` with the fixture catalog bound for this task.
    static func with<T>(_ body: () throws -> T) rethrows -> T {
        try InstrumentCatalog.$current.withValue(catalog) { try body() }
    }

    static func with<T>(_ body: () async throws -> T) async rethrows -> T {
        try await InstrumentCatalog.$current.withValue(catalog) { try await body() }
    }

    /// A tiny LGS2 bank (integer samples) with zones at `pitches`: a kit when they are pads.
    static func bank(pitches: [Int]) -> StudioSoundPCM {
        StudioSoundPCM(rate: 32_000, zones: pitches.map { pitch in
            StudioSoundPCM.Zone(pitch: pitch, velocityTop: 127, samples: (0..<256).map { Int16(($0 * 37 + pitch * 101) % 2000 - 1000) })
        })
    }

    /// A one-shot pad sample with its library bank.
    static func padSample(_ name: String, seed: Int) throws -> (asset: SampleAsset, bank: PreparedSampleBank) {
        let pcm = SamplePCM(rate: 32_000, zones: [.init(pitch: 60, samples: (0..<400).map { Int16(($0 * (seed + 3)) % 3000 - 1500) })])
        let data = try pcm.encode(kind: .oneShot)
        let asset = try SampleAsset(kind: .oneShot, name: name, bytes: data)
        return (asset, try PreparedSampleBank(asset: asset, data: data))
    }
}
