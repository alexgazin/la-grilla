import Foundation

// MARK: - 59 · The instrument catalog (architect A1)
//
// One id per instrument, frozen forever: `Track.studioSound` stores it (a drum track's names a
// recorded kit). `nil` is the classic sound. The id resolves full pack → core (in the IPA) →
// fallback at load time (`InstrumentResolver`); the project never copies a recording.
//
// Step 0 holds the types, the two build-58 entries and an empty generated table. Group C owns this
// file (search, genre tables, Claude); group B's pipeline writes `InstrumentCatalog+Generated.swift`.

/// The browser's families. Titles are `Localizable.strings` keys (`family.<raw>`), artwork names
/// are in the asset catalog (`family-<name>`); without the art the UI shows a flat tile.
public enum InstrumentFamily: String, CaseIterable, Codable, Sendable, Identifiable {
    case keys, guitar, bass, strings, brass, woodwinds, mallets, plucked, world, voices, synth, drumKit, percussion

    public var id: String { rawValue }

    /// The `Localizable.strings` key of the family's name.
    public var titleKey: String { "family." + rawValue }

    /// The asset catalog name of the family's cover.
    public var artwork: String {
        switch self {
        case .drumKit: "family-drum-kit"
        default: "family-" + rawValue
        }
    }

    /// Kits and percussion are played by the drum track; every other family by melodic tracks.
    public var isKit: Bool { self == .drumKit || self == .percussion }
}

/// What a recording offers (badges, detail chips, kernel features).
public enum Articulation: String, CaseIterable, Codable, Sendable {
    case sustain, loop, release, legato, vibratoBaked, roundRobin, pedal
}

/// How an instrument follows bends and vibrato from the voice or the piano roll. Piano, mallets and
/// kits do not bend: the notes keep their expression, it just does not sound.
public enum BendPolicy: String, CaseIterable, Codable, Sendable {
    case full, vibratoOnly, none
}

/// Per-instrument memory and disk caps of the core tier (architect A3).
public enum BudgetTier: String, CaseIterable, Codable, Sendable {
    case hero, standard, looped, kit, percussion

    /// Largest core bank in RAM (Int16), bytes.
    public var ramCap: Int64 {
        switch self {
        case .hero: 16_000_000
        case .standard: 8_000_000
        case .looped: 4_000_000
        case .kit: 12_000_000
        case .percussion: 6_000_000
        }
    }

    /// Largest core file on disk (AAC), bytes.
    public var diskCap: Int64 {
        switch self {
        case .hero: 3_000_000
        case .standard: 1_500_000
        case .looped: 750_000
        case .kit: 2_300_000
        case .percussion: 1_100_000
        }
    }
}

/// The kernel expression an instrument plays with by default (`lg_track_expression`). All zero is
/// the classic behaviour. The release is the 58 feel release (`TrackFeel`): piano 0.6 s, guitars
/// 0.25 s.
public struct ExpressionDefaults: Codable, Equatable, Sendable {
    public var releaseSeconds: Double
    public var vibratoRateHz: Double
    public var vibratoCents: Double
    public var vibratoDelaySeconds: Double
    public var legatoSeconds: Double
    public var mono: Bool
    /// Kits: groups of pads that silence each other, e.g. [[2, 3]] closed / open hat.
    public var chokeGroups: [[Int]]?
    /// Kits: a choked pad fades over this time instead of the 3 ms cut.
    public var chokeFadeMs: Double?

    public init(releaseSeconds: Double = 0, vibratoRateHz: Double = 0, vibratoCents: Double = 0, vibratoDelaySeconds: Double = 0,
                legatoSeconds: Double = 0, mono: Bool = false, chokeGroups: [[Int]]? = nil, chokeFadeMs: Double? = nil) {
        self.releaseSeconds = releaseSeconds; self.vibratoRateHz = vibratoRateHz; self.vibratoCents = vibratoCents
        self.vibratoDelaySeconds = vibratoDelaySeconds; self.legatoSeconds = legatoSeconds; self.mono = mono
        self.chokeGroups = chokeGroups; self.chokeFadeMs = chokeFadeMs
    }

    /// Every field off: the classic sound.
    public static let none = ExpressionDefaults()
}

/// The light bank inside the IPA.
public struct CoreAsset: Codable, Equatable, Sendable {
    /// Bundle folder: "Instruments" (59 library) or "FactoryInstruments" (the build-58 recordings).
    public var folder: String
    /// The encoded stream (AAC `.m4a`) and its zone table (`<id>.json`; the 58 entries use
    /// `manifest.json` "v2").
    public var file: String
    public var manifest: String
    /// "LGS2" (58, loaded with flags 0, bit-identical to 58) or "LGS3".
    public var format: String
    public var sha256: String
    /// File size on disk and decoded Int16 size in RAM.
    public var bytes: Int64
    public var ramBytes: Int64
    public var layers: Int
    public var roundRobin: Int
    public var rate: Int

    public init(folder: String, file: String, manifest: String, format: String, sha256: String, bytes: Int64, ramBytes: Int64,
                layers: Int, roundRobin: Int, rate: Int) {
        self.folder = folder; self.file = file; self.manifest = manifest; self.format = format; self.sha256 = sha256
        self.bytes = bytes; self.ramBytes = ramBytes; self.layers = layers; self.roundRobin = roundRobin; self.rate = rate
    }
}

/// Where the full version lives: a sound pack (`SoundPacks.swift`).
public struct PackRef: Codable, Equatable, Sendable {
    public var packID: String
    /// The instrument's cache inside the installed pack (`<id>.lgs3`).
    public var file: String
    public var layers: Int
    public var roundRobin: Int
    public var releaseSamples: Bool
    /// Decoded size on the iPhone (the download size is the pack's).
    public var installBytes: Int64

    public init(packID: String, file: String, layers: Int, roundRobin: Int, releaseSamples: Bool, installBytes: Int64) {
        self.packID = packID; self.file = file; self.layers = layers; self.roundRobin = roundRobin
        self.releaseSamples = releaseSamples; self.installBytes = installBytes
    }
}

/// Provenance of a recording. Only CC0-1.0 or public domain; the one exception is jRhodes3d,
/// whose `credit` line the app shows in Acknowledgements.
public struct SourceCredit: Codable, Equatable, Sendable {
    public var collection: String
    public var url: String
    public var version: String
    public var license: String
    public var credit: String?

    public init(collection: String, url: String, version: String, license: String, credit: String? = nil) {
        self.collection = collection; self.url = url; self.version = version; self.license = license; self.credit = credit
    }
}

/// A genre's default instruments for new songs (catalog ids; nil keeps today's sound).
public struct GenreInstruments: Equatable, Sendable {
    public var chords: String?
    public var bass: String?
    public var lead: String?
    public var kit: String?
    public init(chords: String? = nil, bass: String? = nil, lead: String? = nil, kit: String? = nil) {
        self.chords = chords; self.bass = bass; self.lead = lead; self.kit = kit
    }
}

public struct InstrumentEntry: Equatable, Sendable, Identifiable {
    /// `StudioSoundID`-valid and frozen forever ("sound freeze": a rebuild that moves any zone by
    /// more than ±0.5 dB or ±3 cents takes a new id and names the old one in `supersedes`).
    public let id: String
    public let family: InstrumentFamily
    public let roles: Set<TrackRole>
    /// General MIDI program 0…127 for MIDI export; kits use GM bank 128 + program.
    public let gmProgram: Int?
    /// Playable MIDI range (kits: pads 0…15).
    public let range: ClosedRange<Int>
    public let comfortable: ClosedRange<Int>?
    public let articulations: Set<Articulation>
    public let bendPolicy: BendPolicy
    public let expression: ExpressionDefaults
    /// The light bank in the IPA; nil = pack only ("Download to play").
    public let core: CoreAsset?
    /// The full version in a pack; nil = no pack.
    public let full: PackRef?
    /// What plays when neither tier can: a FactoryInstrument / FactorySynth / FactoryDrumKit id.
    public let fallback: String
    public let source: SourceCredit
    /// `Instruments.strings` key of the name (`instrument.<id>`), and the English name.
    public let titleKey: String
    public let title: String
    /// RU and EN search tags (SoundIndex).
    public let tags: [String]
    /// "Good for" genres.
    public let genres: [BeatPreset.Genre]
    /// Kits: `Instruments.strings` keys of the pad names (`pad.<id>.<pad>`).
    public let padLabels: [Int: String]?
    public let claudeVisible: Bool
    public let tier: BudgetTier
    public let supersedes: String?

    public init(id: String, family: InstrumentFamily, roles: Set<TrackRole>, gmProgram: Int?, range: ClosedRange<Int>,
                comfortable: ClosedRange<Int>? = nil, articulations: Set<Articulation>, bendPolicy: BendPolicy,
                expression: ExpressionDefaults, core: CoreAsset?, full: PackRef?, fallback: String, source: SourceCredit,
                titleKey: String? = nil, title: String, tags: [String] = [], genres: [BeatPreset.Genre] = [],
                padLabels: [Int: String]? = nil, claudeVisible: Bool = true, tier: BudgetTier, supersedes: String? = nil) {
        self.id = id; self.family = family; self.roles = roles; self.gmProgram = gmProgram; self.range = range
        self.comfortable = comfortable; self.articulations = articulations; self.bendPolicy = bendPolicy
        self.expression = expression; self.core = core; self.full = full; self.fallback = fallback; self.source = source
        self.titleKey = titleKey ?? "instrument." + id; self.title = title; self.tags = tags; self.genres = genres
        self.padLabels = padLabels; self.claudeVisible = claudeVisible; self.tier = tier; self.supersedes = supersedes
    }

    /// A recorded kit or percussion set (one LGS3 bank, pitch = pad 0…15).
    public var isKit: Bool { family.isKit }
}

public enum InstrumentCatalog {
    /// The build-58 recordings, unchanged: their files stay in `Resources/FactoryInstruments/` and
    /// load as LGS2 with flags 0, so they sound bit-identical to 58. The release values must stay
    /// `TrackFeel.pianoRelease` / `guitarRelease`.
    public static let legacy: [InstrumentEntry] = [
        InstrumentEntry(id: "piano-v2", family: .keys, roles: [.harmony, .melody], gmProgram: 0, range: 21...108, comfortable: 36...96,
                        articulations: [.sustain], bendPolicy: .none, expression: ExpressionDefaults(releaseSeconds: 0.6),
                        core: CoreAsset(folder: "FactoryInstruments", file: "piano-v2.m4a", manifest: "manifest.json", format: "LGS2",
                                        sha256: "081964972bb82056a02d2c670a8c1a2db83285ab75d8a767729dd7f926f810d8",
                                        bytes: 2_553_179, ramBytes: 13_868_032, layers: 3, roundRobin: 1, rate: 32_000),
                        full: nil, fallback: "piano",
                        source: SourceCredit(collection: "meta-piano", url: "https://github.com/facebookincubator/Meta-open-sound",
                                             version: "514c926efecdb3c7812bf00eedf8e5c8d61dd681", license: "CC0-1.0"),
                        title: "Studio piano", tags: ["piano", "grand", "keys", "рояль", "пианино", "фортепиано", "клавиши"],
                        genres: [.pop, .jazz, .lofi, .rnb], tier: .hero),
        InstrumentEntry(id: "steel-guitar", family: .guitar, roles: [.harmony, .melody], gmProgram: 25, range: 40...84, comfortable: 40...79,
                        articulations: [.sustain], bendPolicy: .none, expression: ExpressionDefaults(releaseSeconds: 0.25),
                        core: CoreAsset(folder: "FactoryInstruments", file: "steel-guitar.m4a", manifest: "manifest.json", format: "LGS2",
                                        sha256: "ee8838af1c067b4b5bc7cca31dfae6cf21b111bf29dd567455c72151304dc506",
                                        bytes: 1_214_896, ramBytes: 6_308_416, layers: 3, roundRobin: 1, rate: 32_000),
                        full: nil, fallback: "nylon-guitar",
                        source: SourceCredit(collection: "meta-steel-guitar", url: "https://github.com/facebookincubator/Meta-open-sound",
                                             version: "514c926efecdb3c7812bf00eedf8e5c8d61dd681", license: "CC0-1.0"),
                        title: "Acoustic guitar", tags: ["guitar", "acoustic", "steel", "гитара", "акустическая", "стальные струны"],
                        genres: [.pop, .rock, .acoustic, .world], tier: .standard),
    ]

    /// Every instrument: the legacy entries, then the generated table (an id appears once).
    public static let all: [InstrumentEntry] = {
        let legacyIDs = Set(legacy.map(\.id))
        return legacy + generated.filter { !legacyIDs.contains($0.id) }
    }()

    private static let byID: [String: InstrumentEntry] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// The entry for a `Track.studioSound` id; nil for nil or an id this build does not know (that
    /// track plays its fallback, as in 58).
    public static func entry(_ id: String?) -> InstrumentEntry? { id.flatMap { byID[$0] } }

    public static func family(_ family: InstrumentFamily) -> [InstrumentEntry] { all.filter { $0.family == family } }

    /// Step 0: a plain case-insensitive match on id, English name and tags. Group C replaces it
    /// with `SoundIndex` over the generated RU/EN tags.
    public static func search(_ query: String) -> [InstrumentEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        return all.filter { entry in
            entry.id.contains(needle) || entry.title.lowercased().contains(needle) || entry.tags.contains { $0.lowercased().contains(needle) }
        }
    }

    /// A genre's instruments for new songs. Step 0: none (new songs keep today's sound); group C
    /// fills the table, with fallbacks to `FactorySynth` / `FactoryDrumKit`.
    public static func defaults(for genre: BeatPreset.Genre) -> GenreInstruments {
        _ = genre
        return GenreInstruments()
    }
}
