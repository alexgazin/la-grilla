import Foundation

// MARK: - 59 · The instrument catalog (architect A1)
//
// One id per instrument, frozen forever: `Track.studioSound` stores it (a drum track's names a
// recorded kit). `nil` is the classic sound. The id resolves full pack → core (in the IPA) →
// fallback at load time (`InstrumentResolver`); the project never copies a recording.
//
// This file holds the types, the two build-58 entries (frozen: their cores stay the 58 LGS2 files),
// RU/EN search, the genre table for new songs, the repairs Claude's and typed ids go through, the
// credits (jRhodes3d) and the song's genre (`SongGenre`). Group C owns it; group B's pipeline writes
// `InstrumentCatalog+Generated.swift` (`generated`, rows mapped with `InstrumentEntry.generated`).
// Lookups go through `InstrumentCatalog.current`, which tests bind to a fixture catalog.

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
    /// 59 · Zones in the pack's table and whether they are stereo (nil = unknown): the resident
    /// heads the stream engine keeps in memory follow from them (`InstrumentResolver`).
    public var zoneCount: Int?
    public var stereo: Bool?

    public init(packID: String, file: String, layers: Int, roundRobin: Int, releaseSamples: Bool, installBytes: Int64,
                zoneCount: Int? = nil, stereo: Bool? = nil) {
        self.packID = packID; self.file = file; self.layers = layers; self.roundRobin = roundRobin
        self.releaseSamples = releaseSamples; self.installBytes = installBytes; self.zoneCount = zoneCount; self.stereo = stereo
    }
}

/// Provenance of a recording. CC0-1.0, public domain (the Unlicense counts as CC0) or, 65, CC BY
/// (jRhodes3d, Accurate-Salamander), whose `credit` line the app shows in Acknowledgements and in
/// Settings › Sound sources (`SoundSources`).
///
/// `license` is the licence of the samples themselves, as the app distributes them. It says nothing
/// about the music people make: that is their own, and the app gives it no licence. (65 removed
/// `musicLicense`, which claimed every recording's music was CC0.)
public struct SourceCredit: Codable, Equatable, Sendable {
    public var collection: String
    public var url: String
    public var version: String
    public var license: String
    public var credit: String?

    public init(collection: String, url: String, version: String, license: String, credit: String? = nil) {
        self.collection = collection; self.url = url; self.version = version; self.license = license; self.credit = credit
    }

    /// CC0 1.0: the samples need no credit.
    public static let publicDomain = "CC0-1.0"
    /// CC BY 4.0 (jRhodes3d's samples when an app distributes them): the app shows the author's credit line.
    public static let attribution = "CC-BY-4.0"

    /// 65 · Licences that ask for no credit: CC0, the Unlicense (jSteelDrum) and an explicit public-domain
    /// dedication (the owner counts both as CC0).
    public static let noCreditLicenses: Set<String> = [publicDomain, "Unlicense", "public-domain"]

    /// The app must show `credit` (Acknowledgements): only for a recording that is not CC0 or public domain.
    public var requiresCredit: Bool { !Self.noCreditLicenses.contains(license) }

    /// The credit line the app shows; a recording that needs one and has none in the table gets
    /// a line naming its collection and source.
    public var creditLine: String? {
        guard requiresCredit else { return nil }
        if let credit, !credit.isEmpty { return credit }
        if let known = SoundSources.attribution(for: collection) { return known.line }   // 80: one text, on the credits screen and here
        return collection + ", " + url + " (" + license + ")"
    }

    /// The line jRhodes3d asks for (its LICENSE: "samples are from jRhodes3d - <url>").
    public static let jRhodesCredit = "Rhodes samples from jRhodes3d by Jeff Learman, https://github.com/sfzinstruments/jlearman.jRhodes3d (CC BY 4.0)"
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

    /// The pack that holds the full version, if any.
    public var packID: String? { full?.packID }

    /// Only in a pack: until the pack is installed the track plays `fallback` ("Download to play").
    public var isPackOnly: Bool { core == nil && full != nil }

    /// Whether a track of this role may play it: kits only on the drum track, every other
    /// instrument on a melodic track (chords, bass or a melody), whatever its "good for" roles.
    public func fits(_ role: TrackRole) -> Bool { isKit ? role == .drums : role != .drums }

    /// The name in the app's language (`Instruments.strings`), else the English title.
    public var localizedTitle: String {
        NSLocalizedString(titleKey, tableName: "Instruments", bundle: .main, value: title, comment: "Instrument name")
    }

    /// The pads a kit plays (its labelled pads); nil for a melodic instrument or a kit whose table
    /// has no labels (the bank then decides, `PreparedStudioBank.kitPads`).
    public var kitPads: Set<Int>? {
        guard isKit, let labels = padLabels, !labels.isEmpty else { return nil }
        return Set(labels.keys.filter { (0..<16).contains($0) })
    }

    /// Words the browser search and the typed edits match besides the name and tags: the id, the
    /// family, the genres and the articulations, in English and Russian.
    public var searchTags: [String] {
        var words = tags + [id.replacingOccurrences(of: "-", with: " "), family.rawValue] + InstrumentCatalog.familyWords[family, default: []] + InstrumentCatalog.searchWords[id, default: []]
        // 84: "handpan" found every guitar and accordion good for "Acoustic & handpan": the genre's raw value says "acoustic" already.
        for genre in genres { words += (genre == .acoustic ? [] : [genre.title]) + [genre.rawValue] + InstrumentCatalog.genreWords[genre, default: []] }
        words += MissingSounds.marks(for: id)
        if articulations.contains(.vibratoBaked) || bendPolicy == .vibratoOnly || expression.vibratoCents > 0 { words += ["vibrato", "вибрато"] }
        if articulations.contains(.legato) || expression.legatoSeconds > 0 { words += ["legato", "легато"] }
        if articulations.contains(.release) { words += ["release", "отпускание"] }
        return words
    }

    /// The same entry with this full version (the 58 entries take theirs from the generated table).
    func withFull(_ pack: PackRef?) -> InstrumentEntry {
        InstrumentEntry(id: id, family: family, roles: roles, gmProgram: gmProgram, range: range, comfortable: comfortable,
                        articulations: articulations, bendPolicy: bendPolicy, expression: expression, core: core, full: pack,
                        fallback: fallback, source: source, titleKey: titleKey, title: title, tags: tags, genres: genres,
                        padLabels: padLabels, claudeVisible: claudeVisible, tier: tier, supersedes: supersedes)
    }

    /// One row of the pipeline's generated table (group B writes plain strings so its file compiles
    /// on its own) as an entry. Unknown raw values never fail: a family the app has no tile for
    /// ("texture") joins Mallets & bells, an unknown role, articulation or genre is left out, an
    /// unknown budget tier is `.standard` and an unknown bend policy `.full`.
    public static func generated(id: String, kind: String, family: String, tier: String, roles: [String], gmProgram: Int?,
                                 range: ClosedRange<Int>, comfortable: ClosedRange<Int>?, articulations: [String], bendPolicy: String,
                                 releaseSeconds: Double, chokeGroups: [[Int]]?, fallback: String, titleKey: String, title: String,
                                 tags: [String], genres: [String], claudeVisible: Bool, padLabelKeys: [Int: String]?,
                                 core: CoreAsset?, full: PackRef?, source: SourceCredit) -> InstrumentEntry {
        let resolvedFamily = InstrumentFamily(rawValue: family) ?? (kind == "kit" ? .drumKit : .mallets)
        let isKit = resolvedFamily.isKit
        let expression = ExpressionDefaults(releaseSeconds: releaseSeconds, chokeGroups: chokeGroups,
                                            chokeFadeMs: isKit && chokeGroups != nil ? InstrumentKernelDefaults.chokeFadeMs : nil)
        var allTags = tags
        if kind == "texture" { allTags += ["texture", "текстура"] }
        return InstrumentEntry(id: id, family: resolvedFamily, roles: Set(roles.compactMap(TrackRole.init(rawValue:))), gmProgram: gmProgram,
                               range: range, comfortable: comfortable, articulations: Set(articulations.compactMap(Articulation.init(rawValue:))),
                               bendPolicy: BendPolicy(rawValue: bendPolicy) ?? .full, expression: expression, core: core, full: full,
                               fallback: fallback, source: source, titleKey: titleKey, title: title, tags: allTags,
                               genres: genres.compactMap(BeatPreset.Genre.init(rawValue:)), padLabels: padLabelKeys,
                               claudeVisible: claudeVisible, tier: BudgetTier(rawValue: tier) ?? (isKit ? .kit : .standard))
    }
}

/// The few kernel numbers the catalog fills in when a table row leaves them out. Claude and the UI
/// never set them (they pick ids); the kernel's ranges are in `GrillaKernel.h`.
public enum InstrumentKernelDefaults {
    /// A recorded open hat closes like a real pedal over this time instead of the 3 ms cut (A5).
    public static let chokeFadeMs = 25.0
}

/// One instrument a request named but the catalog does not have, and what it became.
public struct InstrumentRepair: Equatable, Sendable {
    public var entry: InstrumentEntry
    /// The words as asked ("celesta", "strings-section").
    public var asked: String
    /// False when the request named the id exactly (or only its case or spacing differed).
    public var repaired: Bool
    public init(entry: InstrumentEntry, asked: String, repaired: Bool) { self.entry = entry; self.asked = asked; self.repaired = repaired }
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

    /// Every instrument this build ships: the legacy entries (with the full pack the generated table
    /// lists for their id: the 58 cores stay bit-identical, a full pack is a tier above them), then
    /// the generated table. An id appears once.
    public static let all: [InstrumentEntry] = merge(legacy: legacy, generated: generated)

    static func merge(legacy: [InstrumentEntry], generated: [InstrumentEntry]) -> [InstrumentEntry] {
        let rows = Dictionary(generated.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = legacy.map { entry in entry.full == nil ? entry.withFull(rows[entry.id]?.full) : entry }
        let legacyIDs = Set(legacy.map(\.id))
        var seen = legacyIDs
        let added = generated.filter { row in seen.insert(row.id).inserted }
        return kept + added
    }

    /// A set of entries looked up by id: the shipped catalog, or a test fixture
    /// (`InstrumentCatalog.$current.withValue(Entries(fixtures)) { … }`).
    public struct Entries: Sendable {
        public let all: [InstrumentEntry]
        /// 84: tells one set of entries from another (`WordsStore`).
        let stamp = UUID()
        private let byID: [String: InstrumentEntry]
        private let order: [String: Int]
        /// 84: the first entry with each title, English or local, normalized: a request's every word is looked up here many times.
        private let titles: [String: (entry: InstrumentEntry, place: Int)]

        public init(_ entries: [InstrumentEntry]) {
            all = entries
            var titles: [String: (entry: InstrumentEntry, place: Int)] = [:]
            for (place, entry) in entries.enumerated() {
                for title in [entry.title, entry.localizedTitle].map(InstrumentCatalog.normalize) where titles[title] == nil { titles[title] = (entry, place) }
            }
            self.titles = titles
            byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            order = Dictionary(entries.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        }

        /// 84: the entry with this title (`InstrumentCatalog.normalize`) and its place in the list.
        func titled(_ title: String) -> (entry: InstrumentEntry, place: Int)? { titles[title] }

        public func entry(_ id: String?) -> InstrumentEntry? { id.flatMap { byID[$0] } }
        public func family(_ family: InstrumentFamily) -> [InstrumentEntry] { all.filter { $0.family == family } }

        /// Hero instruments first, then catalog order: the order every list and shelf uses.
        func ranked(_ entries: [InstrumentEntry]) -> [InstrumentEntry] {
            entries.sorted { left, right in
                let a = InstrumentCatalog.rank(left.tier), b = InstrumentCatalog.rank(right.tier)
                return a != b ? a < b : order[left.id, default: .max] < order[right.id, default: .max]
            }
        }

        /// RU/EN search over names, tags, families, genres and articulations (`SoundIndex`): every
        /// word must match; name matches first.
        public func search(_ query: String) -> [InstrumentEntry] {
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            let scored = all.compactMap { entry -> (InstrumentEntry, Int)? in
                let names = [entry.title, entry.localizedTitle]
                let best = names.map { SoundIndex.score(name: $0, tags: entry.searchTags, query: query) }.max() ?? 0
                return best > 0 ? (entry, best) : nil
            }
            let byScore = Dictionary(grouping: scored, by: \.1)
            return byScore.keys.sorted(by: >).flatMap { score in ranked(byScore[score, default: []].map(\.0)) }
        }

        /// A genre's instruments for new songs, from `InstrumentCatalog.genreTable`: an id this
        /// catalog does not have (or that does not fit its role) is nil, which keeps today's sound.
        public func defaults(for genre: BeatPreset.Genre) -> GenreInstruments {
            let wanted = InstrumentCatalog.genreTable[genre] ?? GenreInstruments()
            func keep(_ id: String?, _ role: TrackRole) -> String? { entry(id).flatMap { $0.fits(role) ? $0.id : nil } }
            return GenreInstruments(chords: keep(wanted.chords, .harmony), bass: keep(wanted.bass, .bass),
                                    lead: keep(wanted.lead, .melody), kit: keep(wanted.kit, .drums))
        }

        /// "For this song · <genre>": instruments good for the genre that the track can play, hero
        /// first; with no genre, "Good for “<track>”" by the instruments' roles.
        public func suggestions(for genre: BeatPreset.Genre?, role: TrackRole?, limit: Int = 6) -> [InstrumentEntry] {
            let fitting = all.filter { entry in role.map(entry.fits) ?? true }
            let good = genre.map { wanted in fitting.filter { $0.genres.contains(wanted) } }
                ?? role.map { wanted in fitting.filter { $0.roles.contains(wanted) } } ?? []
            let roleFirst = good.filter { entry in role.map { entry.roles.contains($0) } ?? true } + good.filter { entry in role.map { !entry.roles.contains($0) } ?? false }
            return Array(ranked(roleFirst.isEmpty ? good : roleFirst).prefix(max(0, limit)))
        }

        /// The browser's "For genre" sort: the genre's instruments first (hero first), then the rest.
        public func sorted(for genre: BeatPreset.Genre, _ entries: [InstrumentEntry]) -> [InstrumentEntry] {
            ranked(entries.filter { $0.genres.contains(genre) }) + ranked(entries.filter { !$0.genres.contains(genre) })
        }

        /// What an instrument Claude (or a typed edit) named becomes: the id itself, a known synonym,
        /// else the instrument whose name, tags and family match most of its words. `role` limits it
        /// to what that track can play (a kit only on drums). Nil when nothing matches.
        public func repair(_ asked: String, role: TrackRole? = nil) -> InstrumentRepair? {
            let trimmed = asked.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 64 else { return nil }
            let normalized = InstrumentCatalog.normalize(trimmed)
            func fits(_ entry: InstrumentEntry) -> Bool { role.map(entry.fits) ?? true }
            if let exact = entry(normalized), fits(exact) { return InstrumentRepair(entry: exact, asked: trimmed, repaired: false) }
            if let synonym = InstrumentCatalog.synonyms[normalized].flatMap({ entry($0) }), fits(synonym) {
                return InstrumentRepair(entry: synonym, asked: trimmed, repaired: true)
            }
            // 84: "kanun", "lap steel", "tombak": the nearest recording of `MissingSounds`, not the first one that shares a word.
            if let missing = MissingSounds.named(trimmed).flatMap({ entry($0.standIn) }), fits(missing) { return InstrumentRepair(entry: missing, asked: trimmed, repaired: true) }
            let words = normalized.split(separator: "-").map(String.init).filter { $0.count >= 3 && !InstrumentCatalog.fillerWords.contains($0) }
            guard !words.isEmpty else { return nil }
            let scored = all.filter(fits).compactMap { entry -> (InstrumentEntry, Int)? in
                let tags = entry.searchTags, hits = words.filter { SoundIndex.matches(name: entry.title, tags: tags, words: [SoundIndex.fold($0)]) }.count
                return hits > 0 ? (entry, hits) : nil
            }
            guard let top = scored.map(\.1).max() else { return nil }
            guard let best = ranked(scored.filter { $0.1 == top }.map(\.0)).first else { return nil }
            return InstrumentRepair(entry: best, asked: trimmed, repaired: true)
        }

        /// 67 · The recorded instrument that plays for a pack-only one until its pack is downloaded:
        /// the same family and a shared role, closest by genres and tags, heroes first. Nil when the
        /// app ships no such recording (the entry's own synth fallback stays).
        /// `prefer`: tags the song asks for ("distortion" in a metal song) weigh most.
        public func standIn(for entry: InstrumentEntry, prefer: Set<String> = []) -> InstrumentEntry? {
            let genres = Set(entry.genres), tags = Set(entry.tags)
            let pool = all.filter { $0.id != entry.id && $0.core != nil && !$0.isKit && $0.family == entry.family && !$0.roles.isDisjoint(with: entry.roles) }
            let scored = pool.map { ($0, Set($0.tags).intersection(prefer).count * 10 + Set($0.genres).intersection(genres).count * 2 + Set($0.tags).intersection(tags).count) }
            guard let top = scored.map(\.1).max() else { return nil }
            return ranked(scored.filter { $0.1 == top }.map(\.0)).first
        }

        /// The primer line for Claude: `id (English name, family)` for every instrument Claude may pick.
        public var claudeLine: String {
            all.filter(\.claudeVisible).map { "\($0.id) (\($0.title), \($0.family.rawValue))" }.joined(separator: "; ")
        }

        /// The credit lines the app shows in Acknowledgements (jRhodes3d), once each, in catalog order.
        public var acknowledgements: [String] {
            var seen: Set<String> = []
            return all.compactMap(\.source.creditLine).filter { seen.insert($0).inserted }
        }

        /// The instrument a General MIDI program maps to on import (melodic only), hero first.
        public func instrument(gmProgram program: Int) -> InstrumentEntry? {
            ranked(all.filter { !$0.isKit && $0.gmProgram == program }).first
        }
    }

    /// The shipped catalog.
    public static let shipped = Entries(all)

    /// The catalog lookups use: the shipped one, or a fixture a test binds for its task.
    @TaskLocal public static var current: Entries = shipped

    /// The entry for a `Track.studioSound` id; nil for nil or an id this build does not know (that
    /// track plays its fallback, as in 58).
    public static func entry(_ id: String?) -> InstrumentEntry? { current.entry(id) }

    public static func family(_ family: InstrumentFamily) -> [InstrumentEntry] { current.family(family) }

    /// RU/EN search over names, tags, families, genres and articulations (`SoundIndex`).
    public static func search(_ query: String) -> [InstrumentEntry] { current.search(query) }

    /// 84: the sentence over the results of a search for an instrument the library lacks ("No kanun in the library — the psaltery plays"),
    /// in the app's language; nil when the search names none.
    public static func searchNote(_ query: String) -> String? {
        MissingSounds.named(query).flatMap { entry($0.standIn) == nil ? nil : WholeSongStrings.t($0.note) }
    }

    /// 84: words people search for that the recordings' own tags lack.
    static let searchWords: [String: [String]] = [
        "contrabass": ["bass", "double bass", "бас"], "upright-arco": ["double bass", "бас"], "hang": ["handpan", "хэндпан", "хендпан", "hand pan", "хэнд пан"],
        "kit-frame-drums": ["bendir", "бендир", "tambourine", "тамбурин", "бубен"], "kit-cajon": ["tambourine", "тамбурин"], "kit-hand-percussion": ["tambourine", "тамбурин"],
        "kit-guitar-body": ["body hits", "body percussion", "удары по корпусу", "корпус гитары"],
        "electric-overdrive": ["high gain", "хай-гейн"], "electric-power-open": ["high gain", "хай-гейн"], "electric-power-palm": ["high gain", "хай-гейн"],
    ]

    /// A genre's instruments for new songs (chords, bass, lead, kit); nil keeps today's sound
    /// (`FactorySynth` / `FactoryDrumKit` / the 58 studio piano).
    public static func defaults(for genre: BeatPreset.Genre) -> GenreInstruments { current.defaults(for: genre) }

    /// "For this song · <genre>" (or "Good for “<track>”" without a genre).
    public static func suggestions(for genre: BeatPreset.Genre?, role: TrackRole?, limit: Int = 6) -> [InstrumentEntry] {
        current.suggestions(for: genre, role: role, limit: limit)
    }

    /// What a named instrument becomes (exact id, synonym, best match), or nil.
    public static func repair(_ asked: String, role: TrackRole? = nil) -> InstrumentRepair? { current.repair(asked, role: role) }

    /// Credit lines for Acknowledgements (jRhodes3d).
    public static var acknowledgements: [String] { current.acknowledgements }

    // MARK: Tables

    static func rank(_ tier: BudgetTier) -> Int {
        switch tier {
        case .hero: 0
        case .standard: 1
        case .kit: 2
        case .looped: 3
        case .percussion: 4
        }
    }

    /// "Strings Section" → "strings-section".
    static func normalize(_ text: String) -> String {
        let folded = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let parts = folded.split { character in !(character.isLetter || character.isNumber || character == ".") }
        return parts.joined(separator: "-")
    }

    static let fillerWords: Set<String> = ["the", "and", "with", "for", "sound", "instrument", "звук", "инструмент"]

    /// Names Claude or a musician may use for an instrument the catalog has under another id (or a
    /// close stand-in for one it lacks: a celesta becomes the glockenspiel). Only ids the catalog
    /// has are used.
    static let synonyms: [String: String] = [
        "piano": "piano-v2", "studio-piano": "piano-v2", "acoustic-piano": "piano-v2", "grand-piano": "grand-steinway", "grand": "grand-steinway",
        "concert-grand": "grand-steinway", "steinway": "grand-steinway", "upright": "upright-piano",
        "electric-piano": "rhodes", "e-piano": "rhodes", "epiano": "rhodes", "wurlitzer": "rhodes", "rhodes-piano": "rhodes",
        "celesta": "glockenspiel", "celeste": "glockenspiel", "music-box": "glockenspiel", "bells": "tubular-bells",
        "organ": "organ-drawbar", "hammond": "organ-drawbar", "pipe-organ": "organ-church",
        "acoustic-guitar": "steel-guitar", "guitar": "steel-guitar", "classical-guitar": "nylon-guitar-v2", "nylon-guitar": "nylon-guitar-v2",
        "electric-guitar": "electric-clean", "jazz-guitar": "archtop-guitar", "distorted-guitar": "electric-overdrive",
        "bass": "bass-finger", "electric-bass": "bass-finger", "bass-guitar": "bass-finger", "double-bass": "upright-pizz",
        "upright-bass": "upright-pizz", "acoustic-bass": "upright-pizz", "contrabass-pizz": "upright-pizz",
        "strings": "strings-ensemble", "string-section": "strings-ensemble", "strings-section": "strings-ensemble", "string-ensemble": "strings-ensemble",
        "orchestra": "strings-ensemble", "violin": "violin-solo", "fiddle": "violin-solo", "viola": "violas", "cello": "cello-solo",
        "pizzicato": "strings-pizz", "tremolo-strings": "strings-tremolo",
        "brass": "brass-section", "horns": "brass-section", "horn-section": "brass-section", "horn": "french-horn",
        "sax": "sax-alto", "saxophone": "sax-alto", "alto-sax": "sax-alto", "tenor-sax": "sax-tenor", "baritone-sax": "sax-baritone",
        "flute": "concert-flute", "harp": "concert-harp", "marimba": "concert-marimba", "vibraphone": "vibes",
        "steelpan": "steel-pan", "steel-drum": "steel-pan", "стил-пэн": "steel-pan", "handpan": "hang",
        "флейта": "concert-flute", "bansuri": "concert-flute", "бансури": "concert-flute", "bamboo-flute": "concert-flute",
        "бамбуковая-флейта": "concert-flute", "bansuri-flute": "concert-flute", "флейта-бансури": "concert-flute",
        "блокфлейта": "recorder", "хэндпан": "hang", "хендпан": "hang", "ханг": "hang", "hang-drum": "hang", "handpan-drum": "hang",
        "drums": "kit-studio", "drum-kit": "kit-studio", "acoustic-kit": "kit-studio", "acoustic-drums": "kit-studio", "studio-kit": "kit-studio",
        "brushes": "kit-brushes", "brush-kit": "kit-brushes", "jazz-kit": "kit-brushes", "rock-kit": "kit-rock", "rock-drums": "kit-rock",
        "lofi-kit": "kit-lofi", "lo-fi-kit": "kit-lofi", "cajon": "kit-cajon", "percussion": "kit-hand-percussion",
        "hand-percussion": "kit-hand-percussion", "congas": "kit-hand-percussion", "african-drums": "kit-african", "djembe": "kit-african",
        // 79 · Frame and goblet drums play the Middle Eastern percussion kit; the fretless bass uses the nearest recorded sound (84: the bodhran, a frame drum, that kit).
        "tabla": "kit-tabla", "indian-percussion": "kit-tabla", "guitar-body": "kit-guitar-body", "percussive-guitar": "kit-guitar-body", "sitar": "strumstick",
        "tombak": "kit-frame-drums", "zarb": "kit-frame-drums", "darbuka": "kit-frame-drums", "doumbek": "kit-frame-drums",
        "daf": "kit-frame-drums", "bendir": "kit-frame-drums", "riq": "kit-frame-drums", "frame-drum": "kit-frame-drums",
        "bodhran": "kit-frame-drums", "fretless": "bass-flatwound", "fretless-bass": "bass-flatwound",
    ]

    /// The designer's genre table for new songs (offline rules): recorded instruments where the
    /// genre is played by a band, nil where it keeps today's sound (electronic styles keep their
    /// synthesized machines and basses; chords keep the 58 studio piano or steel guitar). 64: its
    /// kits are every generator's (`RecordedKits.kit(for:)`): synthwave plays the big rock kit, and
    /// afro and reggaeton hand percussion, whose shakers, claps and woodblock are the pads their
    /// beats write.
    static let genreTable: [BeatPreset.Genre: GenreInstruments] = [
        .boomBap: GenreInstruments(chords: "rhodes", bass: "upright-pizz", kit: "kit-lofi"),
        .westCoast: GenreInstruments(chords: "rhodes", bass: "bass-finger"),
        .lofi: GenreInstruments(chords: "rhodes", bass: "upright-pizz", kit: "kit-lofi"),
        .rnb: GenreInstruments(chords: "rhodes", bass: "bass-flatwound", kit: "kit-studio"),
        .pop: GenreInstruments(bass: "bass-finger", kit: "kit-studio"),
        .funk: GenreInstruments(chords: "electric-muted", bass: "bass-vintage", lead: "brass-section", kit: "kit-studio"),
        .rock: GenreInstruments(chords: "electric-overdrive", bass: "bass-vintage", kit: "kit-rock"),
        .jazz: GenreInstruments(bass: "upright-pizz", lead: "sax-tenor", kit: "kit-brushes"),
        .world: GenreInstruments(lead: "concert-flute", kit: "kit-hand-percussion"),
        .acoustic: GenreInstruments(bass: "upright-pizz", kit: "kit-cajon"),
        .afro: GenreInstruments(lead: "kalimba", kit: "kit-hand-percussion"),
        .reggaeton: GenreInstruments(kit: "kit-hand-percussion"),
        .synthwave: GenreInstruments(kit: "kit-rock"),
    ]

    /// Family words in English and Russian for search and typed edits.
    static let familyWords: [InstrumentFamily: [String]] = [
        .keys: ["keys", "клавишные", "клавиши"], .guitar: ["guitars", "guitar", "гитары", "гитара"], .bass: ["basses", "bass", "басы"],
        .strings: ["strings", "струнные"], .brass: ["brass", "медные", "медь", "духовые"], .woodwinds: ["woodwinds", "winds", "деревянные", "духовые"],
        .mallets: ["mallets", "bells", "маримбы", "колокола"], .plucked: ["plucked", "щипковые"], .world: ["world", "этника"],
        .voices: ["choir", "voices", "хор", "голоса"], .synth: ["synths", "synth", "синтезаторы"],
        .drumKit: ["drums", "drum kit", "kit", "установка", "барабаны", "ударные"], .percussion: ["percussion", "перкуссия"],
    ]

    /// Russian genre words (the English titles are in `BeatPreset.Genre.title`).
    static let genreWords: [BeatPreset.Genre: [String]] = [
        .trap: ["трэп"], .drill: ["дрилл"], .boomBap: ["бум-бэп", "хип-хоп"], .westCoast: ["вест-кост"], .lofi: ["лоу-фай", "лофи"],
        .phonk: ["фонк"], .rnb: ["соул", "ритм-н-блюз"], .pop: ["поп"], .house: ["хаус"], .techno: ["техно"], .garage: ["гараж"],
        .dnb: ["драм-н-бейс"], .bass: ["басс"], .reggaeton: ["реггетон"], .afro: ["афро"], .jersey: ["джерси"], .funk: ["фанк", "диско"],
        .rock: ["рок"], .synthwave: ["синтвейв"], .electro: ["электро"], .chiptune: ["чиптюн"], .jazz: ["джаз", "босса"],
        .world: ["этника"], .acoustic: ["акустика"],
    ]
}

// MARK: - 59 · The song's genre ("For this song · <genre>", offline defaults)

/// A song stores no genre. This reads it from the music, most specific first:
/// 1. the ready beats on the drum track (`Pattern.template`), weighted by clip length;
/// 2. the beats the parts last placed (`SectionBacking.rhythm`), weighted by part length;
/// 3. the recorded kit on the drum track (its first "good for" genre);
/// 4. the factory kit the pad samples came from (the first ready beat that uses it);
/// 5. the backing style: the texture and bass pair only one genre uses (`RulesBackingComposer.defaults`),
///    or a handpan tuning (acoustic);
/// 6. genre words in the song's name (`RulesBackingComposer.genre(for:)`).
/// Nil when nothing points to one: the browser then offers "Choose a genre…".
public enum SongGenre {
    public static func infer(_ project: Project) -> BeatPreset.Genre? {
        templateGenre(project) ?? partGenre(project) ?? kitGenre(project) ?? padGenre(project) ?? styleGenre(project)
            ?? RulesBackingComposer.genre(for: project.name)
    }

    /// The heaviest genre of weighted votes; a tie goes to the one voted first.
    static func heaviest(_ votes: [(BeatPreset.Genre, Int)]) -> BeatPreset.Genre? {
        var weights: [BeatPreset.Genre: Int] = [:], first: [BeatPreset.Genre: Int] = [:]
        for (index, vote) in votes.enumerated() where vote.1 > 0 {
            weights[vote.0, default: 0] += vote.1
            if first[vote.0] == nil { first[vote.0] = index }
        }
        return weights.keys.max { left, right in
            weights[left, default: 0] != weights[right, default: 0] ? weights[left, default: 0] < weights[right, default: 0]
                : first[left, default: 0] > first[right, default: 0]
        }
    }

    static func templateGenre(_ project: Project) -> BeatPreset.Genre? {
        guard let drums = project.tracks.first(where: { $0.role == .drums }) else { return nil }
        let patterns = Dictionary(project.patterns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let votes = drums.clips.sorted { $0.start < $1.start }.compactMap { clip -> (BeatPreset.Genre, Int)? in
            guard clip.muted != true, let template = patterns[clip.patternID]?.template, let preset = BeatPreset.preset(template) else { return nil }
            return (preset.genre, clip.length)
        }
        return heaviest(votes)
    }

    static func partGenre(_ project: Project) -> BeatPreset.Genre? {
        heaviest(project.sections.compactMap { section in
            section.backing?.rhythm.flatMap(BeatPreset.preset).map { ($0.genre, section.length) }
        })
    }

    static func kitGenre(_ project: Project) -> BeatPreset.Genre? {
        let drums = project.tracks.first { $0.role == .drums }
        return InstrumentCatalog.entry(drums?.studioSound).flatMap { $0.isKit ? $0.genres.first : nil }
    }

    static func padGenre(_ project: Project) -> BeatPreset.Genre? {
        guard let pads = project.tracks.first(where: { $0.role == .drums })?.padSamples, !pads.isEmpty else { return nil }
        let votes = pads.keys.sorted().compactMap { pad -> (BeatPreset.Genre, Int)? in
            guard let name = pads[pad]?.name,
                  let kit = FactoryDrumKit.allCases.first(where: { kit in kit != .pocket && name.hasPrefix(kit.samplePrefix) }),
                  let preset = BeatPreset.library.first(where: { $0.kit == kit }) else { return nil }
            return (preset.genre, 1)
        }
        return heaviest(votes)
    }

    static func styleGenre(_ project: Project) -> BeatPreset.Genre? {
        if project.scale?.layout != nil { return .acoustic }
        let pairs = project.sections.compactMap { section -> (ChordTexture, BassStyle)? in
            guard let backing = section.backing, let bass = backing.bass else { return nil }
            return (backing.resolvedTexture, bass)
        }
        let votes = pairs.compactMap { pair -> (BeatPreset.Genre, Int)? in
            let matches = BeatPreset.Genre.allCases.filter { genre in
                let usual = RulesBackingComposer.defaults(for: genre)
                return usual.texture == pair.0 && usual.bass == pair.1
            }
            return matches.count == 1 ? (matches[0], 1) : nil
        }
        return heaviest(votes)
    }
}
