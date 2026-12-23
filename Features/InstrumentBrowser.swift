import AVFoundation
import MusicDomain
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 59 · Instrument browser (BUILD59_DESIGN §1–2, group D)
//
// Grows out of the 58 sound bank: the whole library by family, for one track (`.assign`), the drum
// track's kits (`.kits`), the voice's "Hear as…" (`.pick`) or the packs (`.browse`). Pushed inside
// the navigation that opens it (the track's Sound sheet), never a sheet on a sheet. Rows are matte;
// only the bottom bar floats on glass, with the screen's one lime action.

/// What the browser is for.
enum InstrumentBrowserMode: Hashable {
    /// "Apply" puts the instrument on this track.
    case assign(UUID)
    /// Drum kits and percussion only, for the drum track.
    case kits(UUID)
    /// "Hear it this way" hands the catalog id back (Voice → Hear as… → More…).
    case pick
    /// From the packs: listen only, no bottom bar.
    case browse

    var trackID: UUID? {
        switch self {
        case .assign(let id), .kits(let id): id
        case .pick, .browse: nil
        }
    }

    var isKits: Bool {
        if case .kits = self { return true }
        return false
    }
}

/// Pushes inside the browser.
enum BrowserRoute: Hashable {
    case family(InstrumentFamily)
    case packs
    case sampler
    /// 61 · U: the installed AUv3 instruments (PluginScreen.swift).
    case plugins
}

/// The sort menu (§1.9).
enum BrowserSort: String, CaseIterable {
    case family, alphabetical, genre
}

// MARK: Items

/// One row of the browser: a catalog instrument, a sound rendered on this iPhone (58), a built-in
/// kit or a program of an imported SoundFont.
enum BrowserItem: Hashable, Identifiable {
    case catalog(String)
    case factory(FactoryInstrument)
    case builtInKit(FactoryDrumKit)
    case program(SoundBankProgram)

    var id: String {
        switch self {
        case .catalog(let id): id
        case .factory(let instrument): instrument.rawValue
        case .builtInKit(let kit): kit.rawValue
        case .program(let program): "program.\(program.bank).\(program.program)"
        }
    }

    var entry: InstrumentEntry? {
        if case .catalog(let id) = self { return InstrumentCatalog.entry(id) }
        return nil
    }

    var family: InstrumentFamily? {
        switch self {
        case .catalog: entry?.family
        case .factory(let instrument): instrument.libraryFamily
        case .builtInKit: .drumKit
        case .program: nil
        }
    }

    var name: String {
        switch self {
        case .catalog(let id): InstrumentNames.title(id) ?? id
        case .factory(let instrument): instrument.displayName
        case .builtInKit(let kit): kit.title
        case .program(let program): program.name
        }
    }

    var roles: Set<TrackRole> {
        switch self {
        case .catalog: entry?.roles ?? []
        case .factory(let instrument): instrument.libraryRoles
        case .builtInKit: [.drums]
        case .program: [.harmony, .melody]
        }
    }

    var isHero: Bool { entry?.tier == .hero }
    var genres: [BeatPreset.Genre] { entry?.genres ?? [] }

    /// The row's UI-test identifier (A10; imported programs keep theirs from 55).
    var rowIdentifier: String {
        if case .program(let program) = self { return "sound-bank.program.\(program.bank).\(program.program)" }
        return "sound-bank.row.\(id)"
    }

    /// The cover: the instrument's own art, else its family's (the view falls back to a flat tile).
    var artwork: String {
        switch self {
        case .catalog(let id):
            let own = "instrument-" + id
            if UIImage(named: own) != nil { return own }
            if let legacy = FactoryInstrument(rawValue: id) { return legacy.artwork }
            if let cover = InstrumentCover.asset(for: id) { return cover }
            return entry?.family.artwork ?? "family-own-sound"
        case .factory(let instrument):
            // A synth with its own cover (the choir pad) shows it; the others show their family's.
            if let synth = instrument.synth, let own = InstrumentCover.asset(for: synth.rawValue) { return own }
            return instrument.synth.map { synth in InstrumentArtwork.asset(synth.family) } ?? instrument.artwork
        case .builtInKit: return InstrumentFamily.drumKit.artwork
        case .program: return "family-own-sound"
        }
    }

    var symbol: String {
        switch family {
        case .drumKit?, .percussion?: "square.grid.2x2.fill"
        case .guitar?, .plucked?: "guitars.fill"
        case .voices?: "music.mic"
        case .synth?: "waveform"
        default: "pianokeys"
        }
    }

    /// Search score (SoundIndex rules, as group C's catalog search): a catalog instrument by both
    /// names over its RU/EN search tags (family, genres, articulations), a built-in sound by its tags.
    func score(_ query: String) -> Int {
        if let entry {
            return [entry.title, name].map { candidate in SoundIndex.score(name: candidate, tags: entry.searchTags, query: query) }.max() ?? 0
        }
        var tags = SoundIndex.tags(for: id)
        if let family { tags.append(NSLocalizedString(family.titleKey, comment: "Instrument family")) }
        return SoundIndex.score(name: name, tags: tags, query: query)
    }

    /// The 58 badge text of a sound that is not in the catalog.
    var plainBadge: String? {
        switch self {
        case .catalog: nil
        case .factory(let instrument): instrument.badge
        case .builtInKit: NSLocalizedString("Synth · 0 MB", comment: "Sound badge")
        case .program: NSLocalizedString("SoundFont", comment: "Instrument browser")
        }
    }
}

/// 59 · The OpenArt instrument covers (BUILD59_DESIGN §10, П3) for catalog ids that have no
/// `instrument-<id>` art of their own: a solo violin, a viola section or pizzicato violins all show
/// `instrument-violin`. Nil leaves the family's cover (and a missing asset falls back the same way).
enum InstrumentCover {
    private static let covers: [String: String] = {
        let groups: [(String, [String])] = [
            ("instrument-piano", ["grand-kawai", "grand-steinway", "upright-piano", "upright-yamaha", "honky-tonk"]),
            ("instrument-electric-piano", ["rhodes", "fm-piano-tx81z"]),
            ("instrument-organ", ["organ-church", "organ-drawbar", "organ-renaissance"]),
            ("instrument-nylon-guitar", ["nylon-guitar-v2"]),
            ("instrument-electric-guitar", ["electric-clean", "electric-di", "electric-muted", "electric-overdrive", "archtop-guitar", "hollowbody-guitar",
                                          "electric-power-open", "electric-power-palm", "electric-crunch-open", "electric-crunch-palm"]),
            ("instrument-electric-bass", ["bass-finger", "bass-flatwound", "bass-vintage"]),
            ("instrument-upright-bass", ["upright-pizz", "upright-arco", "contrabass"]),
            ("instrument-violin", ["violin-solo", "violin-solo-pizz", "violins", "violas"]),
            ("instrument-cello", ["cello-solo", "cellos"]),
            ("instrument-string-section", ["strings-ensemble", "strings-pizz", "strings-spiccato", "strings-tremolo"]),
            ("instrument-harp", ["concert-harp", "folk-harp"]),
            ("instrument-trumpet", ["trumpet-muted", "trumpet-staccato"]),
            ("instrument-flute", ["concert-flute", "piccolo"]),
            ("instrument-sax", ["sax-alto", "sax-tenor", "sax-baritone", "saxello"]),
            ("instrument-marimba", ["concert-marimba"]),
            ("instrument-vibraphone", ["vibes"]),
            ("instrument-handpan", ["hang"]),
            ("instrument-gong", ["tex-gong"]),
            ("instrument-acoustic-kit", ["kit-studio", "kit-rock", "kit-lofi"]),
            ("instrument-brush-kit", ["kit-brushes"]),
            ("instrument-cajon", ["kit-cajon"]),
        ]
        var covers: [String: String] = [:]
        for (asset, ids) in groups { for id in ids { covers[id] = asset } }
        return covers
    }()

    /// The instrument's own art, else the cover of its kind; nil when neither is in the catalog.
    static func asset(for id: String) -> String? {
        let own = "instrument-" + id
        if UIImage(named: own) != nil { return own }
        guard let cover = covers[id], UIImage(named: cover) != nil else { return nil }
        return cover
    }
}

enum BrowserLibrary {
    /// Every item the browser lists in `mode`. A catalog instrument shows when it can play here (its
    /// light bank is in the app) or a pack can bring it ("Download to play").
    static func items(for mode: InstrumentBrowserMode) -> [BrowserItem] {
        let listed = InstrumentCatalog.all.filter { entry in
            entry.isKit == mode.isKits && (entry.core == nil ? entry.full != nil : StudioInstruments.isPlayable(entry))
        }
        let catalog = listed.map { BrowserItem.catalog($0.id) }
        switch mode {
        case .kits: return catalog + FactoryDrumKit.allCases.map { kit in BrowserItem.builtInKit(kit) }
        case .assign: return catalog + FactoryInstrument.allCases.filter(\.isBrowsable).map { instrument in BrowserItem.factory(instrument) }
        case .pick, .browse: return catalog
        }
    }

    /// Families in the order the track's role reaches for first (§1.2).
    static func families(for mode: InstrumentBrowserMode, role: TrackRole?) -> [InstrumentFamily] {
        if mode.isKits { return [.drumKit, .percussion] }
        let first: [InstrumentFamily]
        switch role {
        case .harmony?: first = [.keys, .guitar, .strings, .plucked, .mallets]
        case .bass?: first = [.bass, .synth]
        case .melody?: first = [.woodwinds, .brass, .strings, .voices]
        default: first = []
        }
        return (first + InstrumentFamily.allCases.filter { family in !first.contains(family) }).filter { family in !family.isKit }
    }

    /// The default order: the track's roles first, the main instruments first, then A–Z. For genre:
    /// the catalog's genre order (group C's `sorted(for:)`: the genre's instruments first, hero
    /// first), then the built-in sounds A–Z. A–Z: names only.
    static func sorted(_ items: [BrowserItem], by sort: BrowserSort, role: TrackRole?, genre: BeatPreset.Genre?) -> [BrowserItem] {
        if sort == .genre, let genre {
            let catalog = InstrumentCatalog.current.sorted(for: genre, items.compactMap(\.entry)).map { entry in BrowserItem.catalog(entry.id) }
            return catalog + sorted(items.filter { item in item.entry == nil }, by: .alphabetical, role: role, genre: nil)
        }
        func rank(_ item: BrowserItem) -> Int {
            var value = 0
            if let role, item.roles.contains(role) { value -= 2 }
            if item.isHero { value -= 1 }
            return value
        }
        return items.sorted { lhs, rhs in
            if sort != .alphabetical {
                let left = rank(lhs), right = rank(rhs)
                if left != right { return left < right }
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Search over names and tags in Russian and English (SoundIndex rules), best match first; equal
    /// scores keep the list's order (the catalog's hero-first order, then the built-in sounds).
    static func search(_ items: [BrowserItem], query: String) -> [BrowserItem] {
        let scored = items.enumerated().map { pair in (pair.element, pair.element.score(query), pair.offset) }.filter { triple in triple.1 > 0 }
        return scored.sorted { lhs, rhs in lhs.1 != rhs.1 ? lhs.1 > rhs.1 : lhs.2 < rhs.2 }.map { triple in triple.0 }
    }

    /// "E2–C6 · legato · vibrato" for a catalog instrument (kits: none).
    static func meta(_ entry: InstrumentEntry) -> String {
        guard !entry.isKit else { return "" }
        var parts = [String(format: NSLocalizedString("%@–%@", comment: "Instrument range"), SongDigest.pitchName(entry.range.lowerBound),
                            SongDigest.pitchName(entry.range.upperBound))]
        if entry.articulations.contains(.legato) { parts.append(NSLocalizedString("legato", comment: "Instrument meta")) }
        if entry.articulations.contains(.vibratoBaked) || entry.bendPolicy == .full { parts.append(NSLocalizedString("vibrato", comment: "Instrument meta")) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Browser state

/// The browser's selection, audition and apply, shared by its home and family pages.
@MainActor @Observable final class BrowserState {
    var selection: BrowserItem?
    /// The item whose example plays (button or hold) and whether audio has started.
    private(set) var auditioning: BrowserItem?
    private(set) var auditionPlaying = false
    /// "In my song": the live audition with the chosen instrument, and while it gets ready.
    private(set) var inSong = false
    private(set) var inSongPreparing = false
    private(set) var applying = false
    var error: String?
    var sort: BrowserSort = .family
    /// The song's genre (inferred) or the one chosen in the menu, for this visit only.
    var genre: BeatPreset.Genre?
    var genreChosen = false
    var replaceOwn = false
    var showImporter = false
    var importing = false
    var banks: [ImportedSoundBank] = []
    var bankID: UUID?
    var favorites = Favorites(UserDefaults.standard.string(forKey: "sounds.favorites") ?? "")
    var recent = RecentItems(UserDefaults.standard.string(forKey: "sounds.recent") ?? "")
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var temporary: URL?

    var bank: ImportedSoundBank? { banks.first { $0.id == bankID } }

    func toggleFavorite(_ id: String) {
        favorites.toggle(id)
        UserDefaults.standard.set(favorites.stored, forKey: "sounds.favorites")
        Luz.Haptics.selection()
    }

    func used(_ id: String) {
        recent.use(id)
        UserDefaults.standard.set(recent.stored, forKey: "sounds.recent")
    }

    // MARK: Audition

    /// Plays the item's example: the bundled 4 s clip when the app has one (instant, offline), else
    /// a short example rendered on this iPhone with the real bank. One at a time.
    func audition(_ item: BrowserItem, session: Session) -> Bool {
        stopAudition()
        stopInSong(session)
        error = nil
        auditioning = item
        let bank = self.bank
        task = Task { @MainActor in
            do {
                let source = try await Self.example(of: item, bank: bank)
                guard !Task.isCancelled else { if case .file(let url, true) = source { try? FileManager.default.removeItem(at: url) }; return }
                guard session.ensureAudio() else { throw SoundBankError.cannotRender }
                let next: AVAudioPlayer
                switch source {
                case .file(let url, let isTemporary):
                    if isTemporary { temporary = url }
                    next = try AVAudioPlayer(contentsOf: url)
                case .data(let data): next = try AVAudioPlayer(data: data)
                }
                next.volume = 0.65
                guard next.play() else { throw SoundBankError.cannotRender }
                player = next; auditionPlaying = true
                try await Task.sleep(for: .seconds(next.duration))
                stopAudition()
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                self.error = error.localizedDescription
                stopAudition()
            }
        }
        return true
    }

    func stopAudition() {
        task?.cancel(); task = nil
        player?.stop(); player = nil
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
        temporary = nil
        auditioning = nil; auditionPlaying = false
    }

    private enum Example: Sendable { case file(URL, Bool), data(Data) }

    private static func example(of item: BrowserItem, bank: ImportedSoundBank?) async throws -> Example {
        if let clip = StudioInstruments.preview(item.id) { return .file(clip, false) }
        switch item {
        case .catalog(let id):
            guard let entry = InstrumentCatalog.entry(id) else { throw StudioInstruments.Failure.unavailable }
            if entry.isKit {
                let kit = FactoryDrumKit(rawValue: entry.fallback) ?? .pocket
                return .data(try await DrumSamplePreparation.shared.previewBeat(for: kit))
            }
            if entry.core == nil, let fallback = FactoryInstrument(rawValue: entry.fallback) ?? FactoryInstrument(rawValue: "synth-" + entry.fallback) {
                return .file(try await SoundBankLibrary.shared.auditionFactoryInstrument(fallback), true)
            }
            return .file(try await SoundBankLibrary.shared.auditionCatalogInstrument(entry), true)
        case .factory(let instrument):
            return .file(try await SoundBankLibrary.shared.auditionFactoryInstrument(instrument), true)
        case .builtInKit(let kit):
            return .data(try await DrumSamplePreparation.shared.previewBeat(for: kit))
        case .program(let program):
            guard let bank else { throw SoundBankError.invalid }
            return .file(try await SoundBankLibrary.shared.audition(program, in: bank), true)
        }
    }

    // MARK: In my song

    /// The same part of the song with the chosen instrument on the track, live (nothing changes in
    /// the song; any edit or Stop ends it).
    func toggleInSong(_ item: BrowserItem, session: Session, trackID: UUID) {
        if inSong { stopInSong(session); return }
        stopAudition()
        error = nil
        inSongPreparing = true
        let bank = self.bank
        Task { @MainActor in
            defer { inSongPreparing = false }
            do {
                let (candidate, samples) = try await Self.candidate(item, trackID: trackID, session: session, bank: bank)
                let section = session.section
                session.previewPalette(candidate, range: section.start..<min(candidate.length, section.start + section.length), samples: samples)
                inSong = session.harmonyPreview
            } catch { self.error = error.localizedDescription }
        }
    }

    func stopInSong(_ session: Session) {
        guard inSong else { return }
        inSong = false
        InstrumentBankCache.shared.unpin(.audition)
        session.endHarmonyPreview()
    }

    private static func candidate(_ item: BrowserItem, trackID: UUID, session: Session, bank: ImportedSoundBank?) async throws -> (Project, SampleLibrary) {
        var project = session.project
        var samples = session.audio.samples
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { throw SampleError.stale }
        let sound: PreparedSound?
        switch item {
        case .catalog(let id):
            guard let entry = InstrumentCatalog.entry(id) else { throw StudioInstruments.Failure.unavailable }
            InstrumentBankCache.shared.pin([id], as: .audition)
            if let loaded = try? await InstrumentLoader.shared.load(id, availability: InstrumentLibrary.shared.availability) { samples.insertStudio(loaded.bank) }
            if entry.isKit {
                let kit = FactoryDrumKit(rawValue: entry.fallback) ?? .pocket
                return try kitCandidate(project, samples: samples, index: index, kit: kit, studio: id)
            }
            sound = try await SoundBankLibrary.shared.prepareCatalogInstrument(entry)
        case .factory(let instrument):
            let prepared = try await SoundBankLibrary.shared.prepareFactoryInstrument(instrument)
            if let id = prepared.studioSound { samples.insertStudio(try await SoundBankLibrary.shared.prepareStudioSound(id)) }
            sound = prepared
        case .builtInKit(let kit):
            return try kitCandidate(project, samples: samples, index: index, kit: kit, studio: nil)
        case .program(let program):
            guard let bank else { throw SoundBankError.invalid }
            sound = try await SoundBankLibrary.shared.prepareInstrument(program, in: bank)
        }
        guard let sound else { throw SoundBankError.invalid }
        samples.insert(try PreparedSampleBank(asset: sound.asset, data: sound.data))
        project.tracks[index].instrumentSample = sound.asset
        project.tracks[index].studioSound = sound.studioSound
        return (project, samples)
    }

    private static func kitCandidate(_ base: Project, samples: SampleLibrary, index: Int, kit: FactoryDrumKit, studio: String?) throws -> (Project, SampleLibrary) {
        var project = base
        let pads = try PaletteEngine.kit(kit)
        for pad in pads { try project.tracks[index].setPadSample(pad.asset, pad: pad.pad) }
        project.tracks[index].studioSound = studio
        return (project, try PaletteAudition.library(samples, kit: pads))
    }

    // MARK: Apply

    /// 63 · An apply that did not land: which item, and why. The Sound sheet names it too, so a
    /// failure is never left on a browser page nobody looks at.
    struct ApplyFailure: Equatable {
        let item: BrowserItem
        let message: String
    }
    private(set) var failure: ApplyFailure?
    /// 63 · False once the screen that owns this state has gone (the Sound sheet closed some other
    /// way while an apply was on its way): a failure is then said in an alert, never dropped.
    var watched = true

    /// "Apply": puts the selection on the track (one Undo) and calls `finish` with it; in `.pick`
    /// hands the id to `pick`. A pack-only instrument starts its pack's download and plays a similar
    /// sound. 63: the work runs in its own task, so it finishes even if the page that started it
    /// goes; a song edit that lands meanwhile makes it try once more on the new revision.
    func apply(mode: InstrumentBrowserMode, session: Session, pick: ((String) -> Void)?, finish: @escaping (BrowserItem) -> Void) {
        guard let item = selection, !applying else { return }
        stopAudition()
        stopInSong(session)
        if case .pick = mode, case .catalog(let id) = item {
            pick?(id); finish(item); return
        }
        guard let trackID = mode.trackID else { return }
        error = nil
        failure = nil
        applying = true
        let projectID = session.project.id
        let replaceOwn = self.replaceOwn, bank = self.bank
        Task { @MainActor in
            defer { applying = false }
            var attempt = 0
            while true {
                attempt += 1
                do {
                    try await Self.assign(item, trackID: trackID, kits: mode.isKits, replaceOwn: replaceOwn, bank: bank,
                                          session: session, projectID: projectID, revision: session.project.revision)
                    used(item.id)
                    finish(item)
                    return
                } catch is CancellationError {
                    return
                } catch SampleError.stale where attempt == 1 {
                    // A song edit landed while the sound was prepared: once more on the new revision,
                    // when it is the same song and the track is still there.
                    let sameTrack = session.project.id == projectID && session.project.tracks.contains { track in track.id == trackID }
                    if sameTrack { continue }
                    failed(item, message: SampleError.stale.localizedDescription, session: session)
                    return
                } catch {
                    failed(item, message: error.localizedDescription, session: session)
                    return
                }
            }
        }
    }

    private func failed(_ item: BrowserItem, message: String, session: Session) {
        failure = ApplyFailure(item: item, message: message)
        if watched {
            self.error = message
        } else {
            session.message = PluginCopy.format("Couldn't apply “%@”. %@", item.name, message)
        }
    }

    private static func assign(_ item: BrowserItem, trackID: UUID, kits: Bool, replaceOwn: Bool, bank: ImportedSoundBank?, session: Session,
                               projectID: UUID, revision: Int) async throws {
        switch item {
        case .catalog(let id):
            guard let entry = InstrumentCatalog.entry(id) else { throw StudioInstruments.Failure.unavailable }
            if entry.core == nil, let full = entry.full { InstrumentLibrary.shared.download([full.packID]) }
            if kits {
                try await session.assignKit(recorded: entry, builtIn: nil, replaceOwn: replaceOwn, trackID: trackID, projectID: projectID, revision: revision)
            } else {
                try await session.assignCatalogInstrument(entry, trackID: trackID, projectID: projectID, revision: revision)
            }
        case .factory(let instrument):
            try await session.assignFactoryInstrument(instrument, trackID: trackID, projectID: projectID, revision: revision)
        case .builtInKit(let kit):
            try await session.assignKit(recorded: nil, builtIn: kit, replaceOwn: replaceOwn, trackID: trackID, projectID: projectID, revision: revision)
        case .program(let program):
            guard let bank else { throw SoundBankError.invalid }
            let sound = try await SoundBankLibrary.shared.prepareInstrument(program, in: bank)
            try Task.checkCancellation()
            try await session.assignSounds([(nil, sound)], trackID: trackID, projectID: projectID, revision: revision)
        }
    }

    // MARK: Imported SoundFonts (58, now under "Your own sound")

    func refreshBanks() async {
        do {
            banks = try await SoundBankLibrary.shared.list()
            if bankID == nil { bankID = banks.first?.id }
        } catch { self.error = error.localizedDescription }
    }

    func importBank(_ url: URL) {
        error = nil
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do {
                let imported = try await SoundBankLibrary.shared.importBank(from: url)
                banks.append(imported)
                banks.sort { lhs, rhs in lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
                bankID = imported.id
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - The browser

struct InstrumentBrowser: View {
    @Bindable var session: Session
    let mode: InstrumentBrowserMode
    /// `.pick`: receives the chosen catalog id.
    var onPick: ((String) -> Void)? = nil
    /// After "Apply": the caller pops back to where the browser was opened.
    var onFinish: () -> Void = {}
    /// 63 · The caller's state (the Sound sheet's), so an apply outlives this page and the sheet
    /// knows what was chosen here. Nil: the browser keeps its own.
    var shared: BrowserState? = nil
    /// 63 · After an apply that landed, instead of `onFinish`: the Sound sheet closes and says so.
    var onApplied: ((BrowserItem) -> Void)? = nil
    @State private var own = BrowserState()
    @State private var search = ""
    @Environment(\.scenePhase) private var scenePhase

    private var state: BrowserState { shared ?? own }
    private var track: Track? { mode.trackID.flatMap { id in session.project.tracks.first { candidate in candidate.id == id } } }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var items: [BrowserItem] { BrowserLibrary.items(for: mode) }

    var body: some View {
        content
            .background(Color.ink)
            .navigationTitle(LocalizedStringKey(mode.isKits ? "Drum kit" : "Instruments"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search: violin, brushes, 808, скрипка…"))
            .searchSuggestions { suggestions }
            .toolbar { ToolbarItem(placement: .primaryAction) { BrowserSortMenu(state: state) } }
            .safeAreaBar(edge: .bottom) { BrowserBottomBar(state: state, session: session, mode: mode, apply: apply) }
            .navigationDestination(for: BrowserRoute.self) { route in destination(route) }
            .fileImporter(isPresented: Bindable(state).showImporter, allowedContentTypes: [UTType(filenameExtension: "sf2") ?? .data]) { result in
                state.stopAudition()
                switch result {
                case .success(let url): state.importBank(url)
                case .failure(let failure): state.error = failure.localizedDescription
                }
            }
            .task {
                if !state.genreChosen { state.genre = SongGenre.infer(session.project) }
                if case .assign = mode { await state.refreshBanks() }
            }
            .onChange(of: scenePhase) { _, phase in if phase == .background { state.stopAudition(); state.stopInSong(session) } }  // 84: not for Control Center
            .onDisappear { state.stopAudition(); state.stopInSong(session) }
            // 63: while Apply puts the instrument on the track the browser stays, so its result (or error) is seen.
            .navigationBarBackButtonHidden(state.applying)
            .interactiveDismissDisabled(state.applying)
            .tint(.mint)
    }

    @ViewBuilder private var content: some View {
        if query.isEmpty {
            ScrollView { home.padding(.horizontal, 16).padding(.vertical, 12) }
        } else {
            BrowserResults(state: state, session: session, mode: mode, track: track, items: results, query: query) { search = "" }
        }
    }

    private var results: [BrowserItem] {
        var pool = items
        // The programs of the chosen SoundFont are found with the instruments (drum banks cannot play a track).
        if case .assign = mode {
            pool += (state.bank?.programs ?? []).filter { program in program.bank != 128 }.map { program in BrowserItem.program(program) }
        }
        let found = BrowserLibrary.search(pool, query: query)
        return state.sort == .family ? found : BrowserLibrary.sorted(found, by: state.sort, role: track?.role, genre: state.genre)
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let track, !mode.isKits || track.role == .drums { BrowserContextCard(session: session, track: track) }
            BrowserBanners(state: state)
            BrowserGenreShelf(state: state, session: session, items: items, role: track?.role)
            starredSection
            recentSection
            BrowserFamilyGrid(state: state, items: items, families: BrowserLibrary.families(for: mode, role: track?.role))
            // 61 · U: "AUv3 plugins" before "Own sound" (drum machines only on the drum track's kits).
            if mode.trackID != nil, PluginUI.visible { PluginFamilyTile(drums: track?.role == .drums) }
            if case .assign = mode { OwnSoundSection(state: state) }
            if mode != .browse { packsFooter }
        }
    }

    @ViewBuilder private var starredSection: some View {
        let starred = items.filter { item in state.favorites.contains(item.id) }
        if !starred.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SmallHeading(text: "Favorites")
                ForEach(starred) { item in
                    InstrumentRow(state: state, session: session, item: item, mode: mode, track: track, identifier: "sound-bank.favorite.\(item.id)")
                }
            }
        }
    }

    @ViewBuilder private var recentSection: some View {
        let byID = Dictionary(items.map { item in (item.id, item) }, uniquingKeysWith: { first, _ in first })
        let used = Array(state.recent.ids.compactMap { id in byID[id] }.prefix(5))
        if !used.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SmallHeading(text: "Recently used")
                ForEach(used) { item in
                    InstrumentRow(state: state, session: session, item: item, mode: mode, track: track, identifier: "sound-bank.recent.\(item.id)")
                }
            }
        }
    }

    private var packsFooter: some View {
        let bytes = InstrumentLibrary.shared.downloadedBytes
        let title = bytes > 0 ? String(format: NSLocalizedString("Sound packs · %@ downloaded ›", comment: "Instrument browser"), InstrumentNames.bytes(bytes))
            : NSLocalizedString("Sound packs", comment: "Instrument browser") + " ›"
        return NavigationLink(value: BrowserRoute.packs) {
            Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.mint)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sound-bank.packs")
    }

    @ViewBuilder private var suggestions: some View {
        let terms: [(LocalizedStringKey, String)] = [("family.strings", "strings"), ("Brushes", "brushes"), ("With vibrato", "vibrato"), ("For lo-fi", "lofi")]
        // 82: the system lays the suggestions over the whole page while the field is focused, so with a
        // query typed they hid the instruments it found. They are for the empty field only.
        if query.isEmpty {
            ForEach(Array(terms.enumerated()), id: \.offset) { index, term in
                Text(term.0).searchCompletion(term.1).accessibilityIdentifier("sound-bank.suggest.\(index)")
            }
        }
    }

    @ViewBuilder private func destination(_ route: BrowserRoute) -> some View {
        switch route {
        case .family(let family):
            InstrumentFamilyPage(state: state, session: session, mode: mode, family: family, items: items, apply: apply)
        case .packs:
            SoundPacksView(session: session)
        case .sampler:
            if let trackID = mode.trackID {
                MelodicSamplerView(session: session, trackID: trackID, projectID: session.project.id, revision: session.project.revision) { onFinish() }
            }
        case .plugins:
            if let trackID = mode.trackID { PluginFamilyPage(session: session, trackID: trackID, onFinish: { onFinish() }) }
        }
    }

    private func apply() {
        let applied = onApplied, finish = onFinish
        state.apply(mode: mode, session: session, pick: onPick) { item in
            if let applied { applied(item) } else { finish() }
        }
    }
}

// MARK: Home pieces

/// "For “Melody”": the track and what it plays now (§1.2 point 1).
private struct BrowserContextCard: View {
    let session: Session
    let track: Track

    var body: some View {
        let entry = InstrumentCatalog.entry(track.studioSound)
        HStack(spacing: 12) {
            InstrumentThumbnail(asset: entry.map { BrowserItem.catalog($0.id).artwork } ?? InstrumentFamily.keys.artwork,
                                symbol: track.role == .drums ? "square.grid.2x2.fill" : "pianokeys")
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: String(format: NSLocalizedString("For “%@”", comment: "Instrument browser"), track.displayName))
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                Text(verbatim: TrackSoundNames.current(track)).font(.headline).foregroundStyle(Color.studioText).lineLimit(2)
                TrackTierBadge(session: session, track: track)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 72)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sound-bank.context")
    }
}

/// Offline and the first meeting with light and full versions (§1.12). Only with a pack source.
private struct BrowserBanners: View {
    let state: BrowserState
    @AppStorage("library.tiers-intro") private var introSeen = false

    var body: some View {
        let library = InstrumentLibrary.shared
        if library.hasPackSource {
            if !library.online {
                LuzNotice(kind: .info, symbol: "wifi.slash", text: "Offline. Built-in versions still work; downloads resume on their own.")
                    .accessibilityIdentifier("sound-bank.offline")
            } else if !introSeen {
                VStack(alignment: .leading, spacing: 4) {
                    LuzNotice(kind: .info, symbol: "circle.lefthalf.filled",
                              text: "Built-in light versions play right away, offline. Full packs add every note, every velocity layer and the room.")
                    HStack(spacing: 8) {
                        NavigationLink(value: BrowserRoute.packs) { Text("Learn more").frame(minHeight: 44) }
                            .buttonStyle(StudioActionStyle(prominent: false))
                            .simultaneousGesture(TapGesture().onEnded { introSeen = true })
                            .accessibilityIdentifier("sound-bank.tiers-intro.more")
                        Button("Got it") { introSeen = true }
                            .buttonStyle(StudioActionStyle(prominent: false))
                            .accessibilityIdentifier("sound-bank.tiers-intro.dismiss")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("sound-bank.tiers-intro")
            }
        }
    }
}

/// "For this song · Lo-fi ▾" or "Good for “Bass”": six cards that scroll sideways (§1.2 point 3).
private struct BrowserGenreShelf: View {
    @Bindable var state: BrowserState
    let session: Session
    let items: [BrowserItem]
    let role: TrackRole?

    /// Group C's suggestions for the song's genre (or the track's role), only those listed here.
    private var picks: [BrowserItem] {
        let listed = Set(items.map(\.id))
        let suggested = InstrumentCatalog.suggestions(for: state.genre, role: role, limit: 12).filter { entry in listed.contains(entry.id) }
        return Array(suggested.prefix(6)).map { entry in BrowserItem.catalog(entry.id) }
    }

    var body: some View {
        let shown = picks
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                title
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(shown) { item in BrowserShelfCard(state: state, session: session, item: item) }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sound-bank.genre-shelf")
        }
    }

    @ViewBuilder private var title: some View {
        if let genre = state.genre {
            Menu {
                ForEach(BeatPreset.Genre.allCases) { option in
                    Button(LocalizedStringKey(option.title)) { state.genre = option; state.genreChosen = true }
                }
            } label: {
                HStack(spacing: 4) {
                    SmallHeading(verbatim: String(format: NSLocalizedString("For this song · %@", comment: "Instrument browser"),
                                                  NSLocalizedString(genre.title, comment: "Genre")))
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Color.muted)
                }
                .frame(minHeight: 44)
            }
        } else if let role {
            SmallHeading(verbatim: String(format: NSLocalizedString("Good for “%@”", comment: "Instrument browser"),
                                          NSLocalizedString(role.rawValue.capitalized, comment: "Track role")))
        }
    }
}

private struct BrowserShelfCard: View {
    @Bindable var state: BrowserState
    let session: Session
    let item: BrowserItem
    @State private var held = false

    var body: some View {
        let selected = state.selection == item
        Button {
            if held { held = false; return }
            withAnimation(Luz.Motion.snap) { state.selection = item }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ArtCover(asset: item.artwork, symbol: item.symbol, width: 124, height: 78, corner: 14)
                    .overlay { if selected { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.mint, lineWidth: 2) } }
                Text(verbatim: item.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(2)
                    .multilineTextAlignment(.leading)
                ItemBadge(session: session, item: item)
            }
            .frame(width: 124, alignment: .topLeading)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("sound-bank.genre.\(item.id)")
        .holdToPreview(suppressTap: $held, start: { state.audition(item, session: session) }, stop: { state.stopAudition() })
    }
}

/// The families as a two-column grid of covers with counts (§1.2 point 6); one column at the
/// accessibility sizes.
private struct BrowserFamilyGrid: View {
    let state: BrowserState
    let items: [BrowserItem]
    let families: [InstrumentFamily]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let counts = Dictionary(grouping: items) { item in item.family }
        let shown = families.filter { family in !(counts[family] ?? []).isEmpty }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SmallHeading(text: "Families")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
                    ForEach(shown) { family in tile(family, members: counts[family] ?? []) }
                }
            }
        }
    }

    private func tile(_ family: InstrumentFamily, members: [BrowserItem]) -> some View {
        let full = members.filter { item in item.entry?.full != nil }.count
        let name = NSLocalizedString(family.titleKey, comment: "Instrument family")
        return NavigationLink(value: BrowserRoute.family(family)) {
            VStack(alignment: .leading, spacing: 6) {
                ArtCover(asset: family.artwork, symbol: "square.grid.2x2", width: nil, height: 100, corner: 10)
                Text(verbatim: name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(2)
                Text(verbatim: String(format: NSLocalizedString("%lld · %lld full", comment: "Family count"), Int64(members.count), Int64(full)))
                    .font(.caption).foregroundStyle(Color.muted)
            }
            .padding(8)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.outline, lineWidth: 0.75) }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String.localizedStringWithFormat(NSLocalizedString("%@, %lld instruments, %lld full", comment: "Family tile"),
                                                                            name, Int64(members.count), Int64(full))))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("sound-bank.family.\(family.rawValue)")
    }
}

/// The sort menu in the toolbar (§1.9).
private struct BrowserSortMenu: View {
    @Bindable var state: BrowserState

    var body: some View {
        Menu {
            Button { state.sort = .family } label: { Label("By family", systemImage: state.sort == .family ? "checkmark" : "square.grid.2x2") }
                .accessibilityIdentifier("sound-bank.sort.family")
            Button { state.sort = .alphabetical } label: { Label("A–Z", systemImage: state.sort == .alphabetical ? "checkmark" : "textformat") }
                .accessibilityIdentifier("sound-bank.sort.az")
            if let genre = state.genre {
                Button { state.sort = .genre } label: {
                    Label(String(format: NSLocalizedString("For genre: %@", comment: "Instrument browser"), NSLocalizedString(genre.title, comment: "Genre")),
                          systemImage: state.sort == .genre ? "checkmark" : genre.symbol)
                }
                .accessibilityIdentifier("sound-bank.sort.genre")
            } else {
                Menu("Choose a genre…") {
                    ForEach(BeatPreset.Genre.allCases) { option in
                        Button(LocalizedStringKey(option.title)) { state.genre = option; state.genreChosen = true; state.sort = .genre }
                    }
                }
                .accessibilityIdentifier("sound-bank.sort.genre")
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
        }
        .accessibilityLabel(Text("Sort"))
        .accessibilityIdentifier("sound-bank.sort")
    }
}

/// Search results: one flat list, the family in each row's meta (§1.7).
private struct BrowserResults: View {
    let state: BrowserState
    let session: Session
    let mode: InstrumentBrowserMode
    let track: Track?
    let items: [BrowserItem]
    let query: String
    let clear: () -> Void

    private var emptyDetail: String {
        String(format: NSLocalizedString("No instruments match “%@”. Try another word or open a family.", comment: "Instrument browser"), query)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if items.isEmpty {
                    LuzEmptyState(symbol: "magnifyingglass", title: "Nothing found", detail: LocalizedStringKey(emptyDetail), action: ("All families", clear))
                        .accessibilityIdentifier("sound-bank.empty")
                }
                // 84: an instrument the library lacks shows the nearest sound and says so ("No oud in the library — the nylon guitar plays").
                if !items.isEmpty, let note = InstrumentCatalog.searchNote(query) {
                    Text(verbatim: note).font(.caption).foregroundStyle(Color.muted)
                        .accessibilityIdentifier("sound-bank.note")
                }
                ForEach(items) { item in
                    InstrumentRow(state: state, session: session, item: item, mode: mode, track: track, identifier: item.rowIdentifier, showFamily: true)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
    }
}

// MARK: Family page

struct InstrumentFamilyPage: View {
    @Bindable var state: BrowserState
    let session: Session
    let mode: InstrumentBrowserMode
    let family: InstrumentFamily
    let items: [BrowserItem]
    let apply: () -> Void

    private var track: Track? { mode.trackID.flatMap { id in session.project.tracks.first { candidate in candidate.id == id } } }
    private var members: [BrowserItem] {
        BrowserLibrary.sorted(items.filter { item in item.family == family }, by: state.sort, role: track?.role, genre: state.genre)
    }

    var body: some View {
        let shown = members
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                header(shown)
                if family == .drumKit {
                    kitGroup("Recorded", shown.filter { item in item.entry != nil })
                    kitGroup("Synth", shown.filter { item in item.entry == nil })
                } else {
                    ForEach(shown) { item in row(item) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color.ink)
        .navigationTitle(Text(verbatim: NSLocalizedString(family.titleKey, comment: "Instrument family")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { BrowserSortMenu(state: state) } }
        .safeAreaBar(edge: .bottom) { BrowserBottomBar(state: state, session: session, mode: mode, apply: apply) }
        // 63: as on the browser's home, the page stays while Apply puts the instrument on the track.
        .navigationBarBackButtonHidden(state.applying)
    }

    @ViewBuilder private func kitGroup(_ title: LocalizedStringKey, _ group: [BrowserItem]) -> some View {
        if !group.isEmpty {
            SmallHeading(text: title).padding(.top, 8)
            ForEach(group) { item in row(item) }
        }
    }

    private func row(_ item: BrowserItem) -> some View {
        InstrumentRow(state: state, session: session, item: item, mode: mode, track: track, identifier: item.rowIdentifier)
    }

    @ViewBuilder private func header(_ shown: [BrowserItem]) -> some View {
        if ArtPlate.exists(family.artwork) { ArtPlate(asset: family.artwork, height: 120) }
        let full = shown.compactMap { item in item.entry?.full }
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: headline(count: shown.count, full: full)).font(.caption).foregroundStyle(Color.muted)
            Spacer(minLength: 8)
            if !full.isEmpty, mode != .browse {
                NavigationLink(value: BrowserRoute.packs) { Text("Pack ›").font(.caption.weight(.semibold)).frame(minHeight: 44) }
                    .accessibilityIdentifier("sound-bank.family.\(family.rawValue).pack")
            }
        }
    }

    private func headline(count: Int, full: [PackRef]) -> String {
        guard let pack = full.first?.packID, InstrumentLibrary.shared.hasPackSource else {
            return String(format: NSLocalizedString("%lld · %lld full", comment: "Family count"), Int64(count), Int64(full.count))
        }
        return String.localizedStringWithFormat(NSLocalizedString("%lld instruments · %lld full in the %@ pack", comment: "Family page"),
                                                Int64(count), Int64(full.count), InstrumentNames.pack(pack))
    }
}

// MARK: Rows

/// One instrument (§1.4): cover, name, meta and tier badge, the 44 pt preview and the star; a held
/// row plays its example. The selected row opens its detail below.
struct InstrumentRow: View {
    @Bindable var state: BrowserState
    let session: Session
    let item: BrowserItem
    let mode: InstrumentBrowserMode
    let track: Track?
    let identifier: String
    var showFamily = false
    @State private var held = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let selected = state.selection == item
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                mainButton(selected: selected)
                previewButton
                if case .program = item {} else { starButton }
            }
            if selected, let entry = item.entry {
                InstrumentDetail(session: session, entry: entry, trackID: mode.trackID).transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .background(selected ? Color.mint.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topLeading) {
            // A button merges its label: UI tests read the tier badge from this probe (VoiceOver hears it in the row).
            if let entry = item.entry { TestProbe(identifier: "sound-bank.tier.\(entry.id)", text: TierBadge.text(InstrumentLibrary.shared.badge(entry))) }
        }
        .animation(reduceMotion ? nil : Luz.Motion.morph, value: selected)
    }

    private func mainButton(selected: Bool) -> some View {
        Button {
            if held { held = false; return }
            state.selection = item
            state.error = nil
        } label: {
            HStack(spacing: 12) {
                cover(selected: selected)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.name).font(.headline).foregroundStyle(Color.studioText).lineLimit(2).multilineTextAlignment(.leading)
                    if let meta = metaLine, !meta.isEmpty { Text(verbatim: meta).font(.caption).foregroundStyle(Color.muted).lineLimit(2) }
                    ItemBadge(session: session, item: item)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 68).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state.applying)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(Text("Hold to listen"))
        .accessibilityIdentifier(identifier)
        .holdToPreview(suppressTap: $held, start: { state.audition(item, session: session) }, stop: { state.stopAudition() })
    }

    private func cover(selected: Bool) -> some View {
        InstrumentThumbnail(asset: item.artwork, symbol: item.symbol)
            .overlay { if selected { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.mint, lineWidth: 2) } }
            .overlay(alignment: .bottomTrailing) {
                if selected { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Color.mint, Color.ink).offset(x: 4, y: 4) }
            }
    }

    private var metaLine: String? {
        var parts: [String] = []
        if let entry = item.entry { parts.append(BrowserLibrary.meta(entry)) }
        if case .program = item { parts.append(NSLocalizedString("SoundFont", comment: "Instrument browser")) }
        if showFamily, let family = item.family { parts.append(NSLocalizedString(family.titleKey, comment: "Instrument family")) }
        if state.sort == .genre, let genre = state.genre, item.genres.contains(genre) {
            parts.append(String(format: NSLocalizedString("for %@", comment: "Instrument meta"), NSLocalizedString(genre.title, comment: "Genre").lowercased()))
        }
        return parts.filter { part in !part.isEmpty }.joined(separator: " · ")
    }

    private var previewButton: some View {
        let active = state.auditioning == item
        return Button {
            if active { state.stopAudition(); return }
            // 63: the instrument heard with the button is the one chosen (Apply names it, and the
            // Sound sheet offers it on the way back); a hold on the row stays a quick listen.
            if mode != .browse { state.selection = item }
            _ = state.audition(item, session: session)
        } label: {
            Group {
                if active && !state.auditionPlaying { ProgressView() }
                else { Image(systemName: active ? "stop.fill" : "speaker.wave.2").foregroundStyle(Color.mint).contentTransition(.symbolEffect(.replace)) }
            }
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state.applying)
        .accessibilityLabel(Text(LocalizedStringKey(active ? "Stop preview" : "Hear sound")))
        .accessibilityValue(Text(LocalizedStringKey(active && state.auditionPlaying ? "playing" : "not playing")))
        .accessibilityIdentifier("sound-bank.preview.\(item.id)")
    }

    private var starButton: some View {
        let starred = state.favorites.contains(item.id)
        return Button { state.toggleFavorite(item.id) } label: {
            Image(systemName: starred ? "star.fill" : "star").foregroundStyle(starred ? Color.harmony : Color.muted)
                .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(LocalizedStringKey(starred ? "Remove from favorites" : "Add to favorites")))
        .accessibilityValue(Text(verbatim: item.name))
        .accessibilityIdentifier(identifier + ".star")
    }
}

/// The selected instrument's detail (§1.6): range, articulations, genres, both versions and the
/// source.
private struct InstrumentDetail: View {
    let session: Session
    let entry: InstrumentEntry
    /// 60: the track the browser was opened from; loops with this instrument land on it.
    var trackID: UUID? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !entry.isKit { Text(verbatim: range).font(.caption).foregroundStyle(Color.studioText) }
            if !chips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(chips, id: \.self) { chip in CapsuleLabel(text: chip) } }
                }
            }
            if !entry.genres.isEmpty {
                Text(verbatim: String(format: NSLocalizedString("Good in: %@", comment: "Instrument detail"),
                                      ListFormatter.localizedString(byJoining: entry.genres.map { genre in NSLocalizedString(genre.title, comment: "Genre").lowercased() })))
                    .font(.caption).foregroundStyle(Color.muted)
            }
            versions
            InstrumentLoopsLink(session: session, instrument: entry.id, trackID: trackID)
            Text(verbatim: String(format: NSLocalizedString("Recording: %@", comment: "Instrument detail"), entry.source.collection + " · " + license))
                .font(.caption).foregroundStyle(Color.muted)
                .accessibilityIdentifier("sound-bank.detail.\(entry.id).credit")
        }
        .padding(.leading, 64).padding(.bottom, 12).padding(.trailing, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sound-bank.detail.\(entry.id)")
    }

    private var license: String { entry.source.license == "CC0-1.0" ? "CC0" : entry.source.license }

    private var range: String {
        let full = String(format: NSLocalizedString("%@–%@", comment: "Instrument range"), SongDigest.pitchName(entry.range.lowerBound), SongDigest.pitchName(entry.range.upperBound))
        guard let comfortable = entry.comfortable else { return String(format: NSLocalizedString("Range: %@", comment: "Instrument detail"), full) }
        let easy = String(format: NSLocalizedString("%@–%@", comment: "Instrument range"), SongDigest.pitchName(comfortable.lowerBound), SongDigest.pitchName(comfortable.upperBound))
        return String(format: NSLocalizedString("Range: %@ · comfortable %@", comment: "Instrument detail"), full, easy)
    }

    private var chips: [String] {
        let order: [Articulation] = [.release, .legato, .vibratoBaked, .pedal, .roundRobin]
        return order.filter { articulation in entry.articulations.contains(articulation) }
            .map { articulation in
                let key = "articulation." + articulation.rawValue
                return NSLocalizedString(key, comment: "Articulation")
            }
    }

    @ViewBuilder private var versions: some View {
        if let core = entry.core {
            Text(verbatim: String.localizedStringWithFormat(NSLocalizedString("Light: built in · %@ · %lld velocity layers", comment: "Instrument detail"),
                                                            InstrumentNames.bytes(core.bytes), Int64(core.layers)))
                .font(.caption).foregroundStyle(Color.studioText)
        }
        if let full = entry.full, let bytes = InstrumentLibrary.shared.downloadBytes(full.packID) {
            Text(verbatim: fullLine(full, bytes: bytes)).font(.caption).foregroundStyle(Color.studioText)
            if entry.core == nil { Text("The example plays the full version.").font(.caption).foregroundStyle(Color.muted) }
            DetailDownload(entry: entry, full: full)
        }
    }

    private func fullLine(_ full: PackRef, bytes: Int64) -> String {
        var what = [NSLocalizedString("every note", comment: "Instrument detail"),
                    String.localizedStringWithFormat(NSLocalizedString("%lld layers", comment: "Instrument detail"), Int64(full.layers))]
        if full.releaseSamples { what.append(NSLocalizedString("release", comment: "Instrument detail")) }
        what.append(NSLocalizedString("room", comment: "Instrument detail"))
        return String(format: NSLocalizedString("Full: %@ pack · %@ · %@", comment: "Instrument detail"), InstrumentNames.pack(full.packID),
                      InstrumentNames.bytes(bytes), what.joined(separator: ", "))
    }
}

/// "Download full" in the detail, or the pack's state while it is on its way.
private struct DetailDownload: View {
    let entry: InstrumentEntry
    let full: PackRef

    var body: some View {
        let library = InstrumentLibrary.shared
        let state = library.state(full.packID) ?? .available
        switch state {
        case .available, .failed, .damaged, .updateAvailable:
            Button { library.download([full.packID]) } label: { Label("Download full", systemImage: "arrow.down.circle").frame(minHeight: 44) }
                .buttonStyle(StudioActionStyle(prominent: false))
                .accessibilityIdentifier("sound-bank.detail.\(entry.id).download")
        default:
            TierBadge(state: library.badge(entry))
        }
    }
}

// MARK: Bottom bar

/// After a choice: glass "In my song" and the lime "Apply" (§1.11); nothing in `.browse`.
private struct BrowserBottomBar: View {
    @Bindable var state: BrowserState
    let session: Session
    let mode: InstrumentBrowserMode
    let apply: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let item = state.selection, mode != .browse {
            VStack(alignment: .leading, spacing: 8) {
                notes(item)
                if typeSize.isAccessibilitySize { VStack(spacing: 8) { buttons(item) } } else { HStack(spacing: 10) { buttons(item) } }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder private func notes(_ item: BrowserItem) -> some View {
        if let error = state.error {
            // 63: an Apply that did not land is said in full, above the button, not as a footnote.
            Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.circle") }
                .font(state.failure == nil ? .caption : .subheadline.weight(.semibold)).foregroundStyle(Color.record)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sound-bank.error")
        } else if let entry = item.entry, entry.core == nil {
            Text("Until the pack is downloaded, the track plays a similar built-in sound.").font(.caption).foregroundStyle(Color.muted)
        }
        if InstrumentLibrary.shared.lite.contains(item.id) {
            Text("Low memory: some layers are off while this song is open.").font(.caption).foregroundStyle(Color.muted)
                .accessibilityIdentifier("sound-bank.memory")
        }
        if mode.isKits, let track = mode.trackID.flatMap({ id in session.project.tracks.first { candidate in candidate.id == id } }),
           let own = track.studioKitOwnPads, !own.isEmpty, item.id != track.studioSound {
            HStack(spacing: 8) {
                Text(verbatim: String.localizedStringWithFormat(NSLocalizedString("%lld pads keep your own samples.", comment: "Kit change"), Int64(own.count)))
                    .font(.caption).foregroundStyle(Color.muted)
                Spacer(minLength: 4)
                Toggle(isOn: $state.replaceOwn) { Text("Replace them too").font(.caption.weight(.semibold)) }
                    .toggleStyle(.button).frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private func buttons(_ item: BrowserItem) -> some View {
        if let trackID = mode.trackID {
            Button { state.toggleInSong(item, session: session, trackID: trackID) } label: {
                Group {
                    if state.inSongPreparing { ProgressView() }
                    else { Label("In my song", systemImage: state.inSong ? "stop.fill" : "speaker.wave.2") }
                }
                .glassActionLabel(prominent: false)
            }
            .luzFloatingAction(prominent: false)
            .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 150)
            .disabled(state.applying || state.inSongPreparing || session.recording || session.armed)
            .accessibilityIdentifier("sound-bank.in-song")
        }
        Button(action: apply) {
            Group {
                if state.applying {
                    HStack(spacing: 8) { ProgressView().tint(Color.ink); Text("Getting the instrument ready…").lineLimit(1) }
                } else {
                    Text(verbatim: useTitle(item)).lineLimit(1)
                }
            }
            .glassActionLabel(prominent: true)
        }
        .luzFloatingAction(prominent: true)
        .disabled(state.applying || state.importing)
        .accessibilityIdentifier("sound-bank.apply")
    }

    /// 63: one verb across the Sound sheet, «Применить» / "Apply" (it used to be «Взять» / "Use" here).
    private func useTitle(_ item: BrowserItem) -> String {
        if mode == .pick { return NSLocalizedString("Hear it this way", comment: "Instrument browser") }
        return item.applyTitle
    }
}

extension BrowserItem {
    /// 63 · "Apply “Marimba”", or "Apply · download 240 MB" for an instrument only in a pack: the
    /// browser's button and the Sound sheet's (an instrument chosen there and not applied yet).
    @MainActor var applyTitle: String {
        if let entry, entry.core == nil, let full = entry.full, InstrumentLibrary.shared.state(full.packID)?.isPlayable != true {
            let bytes = InstrumentLibrary.shared.downloadBytes(full.packID) ?? full.installBytes
            return PluginCopy.format("Apply · download %@", InstrumentNames.bytes(bytes))
        }
        return PluginCopy.format("Apply “%@”", name)
    }

    /// 63 · True when `track` already plays this item, so applying it again would change nothing.
    func plays(on track: Track) -> Bool {
        switch self {
        case .catalog(let id): track.studioSound == id
        case .factory(let instrument): instrument.plays(on: track)
        case .builtInKit, .program: false
        }
    }
}

// MARK: Badges

/// The badge of any browser item: a catalog tier badge, or the 58 plain badge.
struct ItemBadge: View {
    let session: Session
    let item: BrowserItem

    var body: some View {
        if let entry = item.entry {
            TierBadge(state: InstrumentLibrary.shared.badge(entry))
        } else if let text = item.plainBadge {
            TierBadge(text: text)
        }
    }
}

/// A track's badge: what it plays now, including "Getting ready…" and "From the next bar".
struct TrackTierBadge: View {
    let session: Session
    let track: Track

    var body: some View {
        if let state = Self.state(track, session: session) {
            TierBadge(state: state)
        } else if let instrument = FactoryInstrument.current(on: track) {
            TierBadge(text: instrument.badge)
        }
    }

    static func state(_ track: Track, session: Session) -> TierBadgeState? {
        guard let entry = InstrumentCatalog.entry(track.studioSound) else { return nil }
        let library = InstrumentLibrary.shared
        if library.songLoading.contains(entry.id) { return session.audio.playing ? .nextBar : .preparing }
        let loaded = session.audio.samples.studioSounds.contains(entry.id)
        return library.badge(entry, playing: loaded ? (InstrumentBankCache.shared.tier(of: entry.id) ?? .core) : .fallback)
    }
}

/// 59 · A neutral capsule with a symbol (BUILD59_DESIGN §1.5): coral only for a failed download.
struct TierBadge: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let state: TierBadgeState?
    let text: String

    init(state: TierBadgeState) { self.state = state; text = Self.text(state) }
    init(text: String) { state = nil; self.text = text }

    var body: some View {
        let color = state?.isError == true ? Color.record : Color.muted
        HStack(spacing: 4) {
            glyph
            Text(verbatim: text).lineLimit(2).multilineTextAlignment(.leading)
        }
        .font(StudioTypography.detail)
        .foregroundStyle(color)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(color.opacity(contrast == .increased ? 0.15 : 0.08), in: Capsule())
        .overlay { Capsule().strokeBorder(color.opacity(contrast == .increased ? 0.75 : 0.22), lineWidth: 0.75).allowsHitTesting(false) }
        .contentTransition(.interpolate)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }

    @ViewBuilder private var glyph: some View {
        switch state {
        case .downloading(let fraction)?: ProgressRing(fraction: fraction)
        case .gettingReady?, .preparing?: ProgressView().controlSize(.mini)
        default: if let symbol = state?.symbol { Image(systemName: symbol) }
        }
    }

    static func text(_ state: TierBadgeState) -> String {
        switch state {
        case .recording(let layers, let bytes):
            String.localizedStringWithFormat(NSLocalizedString("Recording · %lld layers · %@", comment: "Tier badge"), Int64(layers), InstrumentNames.bytes(bytes))
        case .lightFullAvailable: NSLocalizedString("Light · full available", comment: "Tier badge")
        case .full(let layers): String.localizedStringWithFormat(NSLocalizedString("Full · %lld layers", comment: "Tier badge"), Int64(layers))
        case .downloading(let fraction): String(format: NSLocalizedString("Full · %lld%%", comment: "Tier badge"), Int64((fraction * 100).rounded()))
        case .queued: NSLocalizedString("Full · queued", comment: "Tier badge")
        case .waitingForWiFi: NSLocalizedString("Waiting for Wi-Fi", comment: "Tier badge")
        case .gettingReady: NSLocalizedString("Full · getting ready", comment: "Tier badge")
        case .downloadToPlay(let bytes): String(format: NSLocalizedString("Download to play · %@", comment: "Tier badge"), InstrumentNames.bytes(bytes))
        case .failed: NSLocalizedString("Download failed", comment: "Tier badge")
        case .damaged: NSLocalizedString("Light · pack damaged", comment: "Tier badge")
        case .updateAvailable: NSLocalizedString("Full · update available", comment: "Tier badge")
        case .model: NSLocalizedString("Model · 0 MB", comment: "Sound badge")
        case .synth: NSLocalizedString("Synth · 0 MB", comment: "Sound badge")
        case .preparing: NSLocalizedString("Getting ready…", comment: "Tier badge")
        case .nextBar: NSLocalizedString("From the next bar", comment: "Tier badge")
        }
    }
}

/// Under UI tests only: a value VoiceOver already hears inside a button's label (buttons merge
/// their children), readable by its own identifier. Invisible and never hit.
struct TestProbe: View {
    let identifier: String
    let text: String

    var body: some View {
        if Luz.uiTesting {
            Text(verbatim: text).font(.caption2).foregroundStyle(Color.clear).frame(width: 2, height: 2).clipped()
                .allowsHitTesting(false).accessibilityIdentifier(identifier)
        }
    }
}

/// Download progress in a badge: functional drawing (a ring), like meters.
private struct ProgressRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.muted.opacity(0.3), lineWidth: 2)
            Circle().trim(from: 0, to: max(0.02, min(1, fraction))).stroke(Color.mint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 11, height: 11)
        .animation(.linear(duration: 0.2), value: fraction)
        .accessibilityHidden(true)
    }
}

// MARK: Covers

/// Row covers come from 160² thumbnails of the OpenArt art (decoded once, off the main thread), so
/// a hundred rows scroll smoothly on an SE; without the art, a flat tile with the symbol.
@MainActor final class InstrumentThumbnails {
    static let shared = InstrumentThumbnails()
    private let cache = NSCache<NSString, UIImage>()

    func cached(_ asset: String) -> UIImage? { cache.object(forKey: asset as NSString) }

    func thumbnail(_ asset: String) async -> UIImage? {
        if let hit = cached(asset) { return hit }
        guard let image = UIImage(named: asset) else { return nil }
        let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 160, height: 160)) ?? image
        cache.setObject(small, forKey: asset as NSString)
        return small
    }
}

struct InstrumentThumbnail: View {
    let asset: String
    let symbol: String
    var side: CGFloat = 52
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Color.raised.overlay { Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Color.muted) } }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
        .task(id: asset) {
            if let hit = InstrumentThumbnails.shared.cached(asset) { image = hit; return }
            image = await InstrumentThumbnails.shared.thumbnail(asset)
        }
    }
}

/// A 16:10 cover for tiles and shelf cards (the 640² art), else a flat tile.
struct ArtCover: View {
    let asset: String
    let symbol: String
    let width: CGFloat?
    let height: CGFloat
    let corner: CGFloat

    var body: some View {
        // 84 · The plate takes the touches and the picture none: its unseen edge reached over the caption of the tile above,
        // and a tap there opened the family below.
        Color.raised
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .overlay {
                if UIImage(named: asset) != nil { Image(asset).resizable().scaledToFill().allowsHitTesting(false) }
                else { Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Color.muted) }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Version notices in the song

/// A matte notice with its own identified buttons (UI tests tap them by id).
struct LibraryNoticeCard: View {
    let kind: LuzNotice.Kind
    let symbol: String
    let text: String
    let identifier: String
    var actions: [(title: String, identifier: String, run: () -> Void)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LuzNotice(kind: kind, symbol: symbol, text: LocalizedStringKey(text))
            if !actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                        Button(action: action.run) { Text(verbatim: action.title).frame(minHeight: 44) }
                            .buttonStyle(StudioActionStyle(prominent: false))
                            .accessibilityIdentifier(action.identifier)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

/// 59 · The studio's library banners (BUILD59_DESIGN §4.1, §4.3, §4.5): "Getting instruments ready
/// · 2 of 4" while a song's banks decode, light versions after the first stop (never while playing,
/// recording or counting in), instruments not installed here, and ids from a newer La Grilla. "Not
/// now" hides a banner for this song for 7 days or until the installed packs change. Without a pack
/// source only the capsule and the newer-version banner can appear.
struct LibraryNotices: View {
    @Bindable var session: Session
    @State private var showCapsule = false
    @State private var hiddenRevision = 0

    var body: some View {
        let library = InstrumentLibrary.shared
        let notice = library.notice(session.project)
        let unknown = LibraryIDs.unknown(session.project)
        let busy = session.audio.playing || session.recording || session.armed
        VStack(spacing: 6) {
            if showCapsule, let progress = library.songProgress { capsule(progress) }
            if !unknown.isEmpty, !hidden("newer") { newer }
            if !notice.standInInstruments.isEmpty, !busy, !hidden("missing") { missing(notice) }
            if !notice.lightInstruments.isEmpty, library.stoppedOnce, !busy, !hidden("light") { light(notice) }
        }
        .padding(.horizontal, 8).padding(.top, !notice.isNeeded && unknown.isEmpty && !showCapsule ? 0 : 6)
        .task(id: library.songLoadingSince) {
            showCapsule = false
            guard library.songLoadingSince != nil else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { showCapsule = library.songProgress != nil }
        }
        .onChange(of: session.audio.playing) { was, now in if was && !now { library.stoppedOnce = true } }
    }

    private func capsule(_ progress: (done: Int, total: Int)) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(verbatim: String(format: NSLocalizedString("Getting instruments ready · %lld of %lld", comment: "Studio"), Int64(progress.done), Int64(progress.total)))
                .font(.caption.weight(.semibold)).foregroundStyle(Color.studioText)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color.panel, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.outline.opacity(0.7), lineWidth: 0.75) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("studio.preparing-instruments")
    }

    private var newer: some View {
        LibraryNoticeCard(kind: .caution, symbol: "arrow.up.forward.app",
                          text: NSLocalizedString("This song uses an instrument from a newer La Grilla. Update the app; a similar sound plays for now.", comment: "Studio"),
                          identifier: "studio.newer-notice",
                          actions: [(NSLocalizedString("Got it", comment: "Studio"), "studio.newer-notice.dismiss", { hide("newer") })])
    }

    private func missing(_ notice: TierNotice) -> some View {
        let missing = notice.standInInstruments
        let text: String
        if missing.count == 1, let entry = InstrumentCatalog.entry(missing[0]) {
            text = String(format: NSLocalizedString("Not installed: %@. A similar sound, %@, plays for now.", comment: "Studio"),
                          InstrumentNames.title(entry), InstrumentNames.fallback(entry))
        } else {
            text = String.localizedStringWithFormat(NSLocalizedString("%lld instruments aren't installed; similar built-in sounds play for now.", comment: "Studio"),
                                                    Int64(missing.count))
        }
        let download = String(format: NSLocalizedString("Download · %@", comment: "Studio"), InstrumentNames.bytes(notice.downloadBytes))
        let second = missing.count == 1 ? (NSLocalizedString("Not now", comment: "Studio"), "studio.missing-notice.later", { hide("missing") })
            : (NSLocalizedString("Which?", comment: "Studio"), "studio.missing-notice.which", { openPacks(notice) })
        return LibraryNoticeCard(kind: .caution, symbol: "arrow.down.circle", text: text, identifier: "studio.missing-notice",
                                 actions: [(download, "studio.missing-notice.download", { openPacks(notice) }), second])
    }

    private func light(_ notice: TierNotice) -> some View {
        let names = notice.lightInstruments.compactMap { id in InstrumentNames.title(id) }
        let packs = (notice.packsToDownload + notice.packsInProgress).map { id in InstrumentNames.pack(id) }
        let text = String.localizedStringWithFormat(NSLocalizedString("%lld instruments play their light versions. Full: %@.", comment: "Studio"),
                                                    Int64(names.count), ListFormatter.localizedString(byJoining: packs))
        return LibraryNoticeCard(kind: .info, symbol: "circle.lefthalf.filled", text: text, identifier: "studio.tier-notice",
                                 actions: [(NSLocalizedString("Download", comment: "Studio"), "studio.tier-notice.download", { openPacks(notice) }),
                                           (NSLocalizedString("Not now", comment: "Studio"), "studio.tier-notice.later", { hide("light") })])
    }

    /// The packs sheet, with the song's packs first ("For this song").
    private func openPacks(_ notice: TierNotice) {
        session.packsFocus = notice.packsToDownload + notice.packsInProgress
        session.sheet = .soundPacks
    }

    /// The installed packs: "Not now" holds until this set changes.
    private var signature: String {
        _ = hiddenRevision
        return InstrumentLibrary.shared.availability.installedPacks.keys.sorted().joined(separator: ",")
    }

    private func key(_ kind: String) -> String { "library.notice.\(kind).\(session.project.id.uuidString)" }

    private func hidden(_ kind: String) -> Bool {
        _ = hiddenRevision
        guard let stored = UserDefaults.standard.string(forKey: key(kind)) else { return false }
        let parts = stored.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, let time = Double(parts[0]) else { return false }
        if kind == "newer" { return true }
        return Date().timeIntervalSince1970 - time < 7 * 24 * 3600 && parts[1] == signature
    }

    private func hide(_ kind: String) {
        UserDefaults.standard.set("\(Date().timeIntervalSince1970)|\(signature)", forKey: key(kind))
        hiddenRevision += 1
    }
}

// MARK: - Settings › Storage

/// 59 · Settings › Storage (BUILD59_DESIGN §7): "Sound packs" opens group P's screen, the built-in
/// sounds' size, and the instrument cache in memory with Clear while it holds anything.
struct LibraryStorageRows: View {
    let session: Session
    @State private var cacheBytes = InstrumentBankCache.shared.usedBytes

    /// The light versions inside the app.
    static let builtInBytes: Int64 = InstrumentCatalog.all.reduce(Int64(0)) { total, entry in total + (entry.core?.bytes ?? 0) }

    var body: some View {
        NavigationLink { SoundPacksView(session: session) } label: {
            LabeledContent("Sound packs", value: InstrumentNames.bytes(InstrumentLibrary.shared.downloadedBytes))
        }
        .accessibilityIdentifier("settings.storage.packs")
        LabeledContent("Built-in sounds", value: String(format: NSLocalizedString("%@ · part of the app", comment: "Storage"), InstrumentNames.bytes(Self.builtInBytes)))
            .accessibilityIdentifier("settings.storage.builtin")
        if cacheBytes > 0 {
            LabeledContent("Instrument cache") {
                Button("Clear") { InstrumentBankCache.shared.purgeUnpinned(); cacheBytes = InstrumentBankCache.shared.usedBytes }
                    .accessibilityValue(Text(verbatim: InstrumentNames.bytes(cacheBytes)))
            }
            .accessibilityIdentifier("settings.storage.instrument-cache")
        }
    }
}

// MARK: - Settings › About

/// 59 · The credit lines recordings ask for (group C's `InstrumentCatalog.acknowledgements`: the
/// jRhodes3d line), under About La Grilla, then Basic Pitch's attribution (the voice chords engine)
/// and its full notice. 60: WORLD's and Signalsmith Stretch's attributions (the vocal studio's
/// renderers) follow Basic Pitch's; their notices open on the same page.
struct LibraryCreditRows: View {
    var body: some View {
        ForEach(InstrumentCatalog.acknowledgements, id: \.self) { line in
            Text(verbatim: line).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("settings.credits")
        }
        Text(verbatim: ThirdPartyNotice.basicPitchCredit).font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("settings.credits.basic-pitch")
        Text(verbatim: ThirdPartyNotice.worldCredit).font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("settings.credits.world")
        Text(verbatim: ThirdPartyNotice.signalsmithCredit).font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("settings.credits.signalsmith")
        NavigationLink { ThirdPartyNoticeView() } label: { Text("Open-source notices") }
            .accessibilityIdentifier("settings.notices")
        // 65: who recorded the instruments (every CC BY author, then the CC0 collections), RU and EN.
        NavigationLink { SoundSourcesView() } label: { Text("Sound sources", tableName: "Instruments") }
            .accessibilityIdentifier("settings.sound-sources")
    }
}

/// 65 · Settings › About › Sound sources (`SoundSources`): each CC BY collection with its title, author,
/// licence and link, and the line its licence asks for; then the CC0 and public-domain collections, thanked
/// by name. Titles, names and links are proper nouns (verbatim); the screen's words are in Instruments.strings.
struct SoundSourcesView: View {
    var body: some View {
        Form {
            Section {
                ForEach(SoundSources.attributions) { credit in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: credit.title).font(.headline)
                        Text(verbatim: credit.author).font(.subheadline)
                        if let deed = URL(string: credit.licenseURL) {
                            Link(destination: deed) { Text(verbatim: credit.license) }.font(.subheadline)
                        }
                        if let site = URL(string: credit.link) {
                            Link(destination: site) { Text(verbatim: credit.link) }.font(.caption)
                        }
                        Text(verbatim: credit.line).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("settings.sound-sources.\(credit.collection)")
                }
            } header: {
                Text("Credits", tableName: "Instruments")
            } footer: {
                Text("These recordings are shared under Creative Commons Attribution licences, which ask the app to credit their authors.",
                     tableName: "Instruments")
            }
            Section {
                Text(String(format: NSLocalizedString("Sounds: %@ — CC0 / public domain.", tableName: "Instruments", comment: "Sound sources thanks"),
                            SoundSources.thanksNames))
                    .font(.subheadline)
                    .accessibilityIdentifier("settings.sound-sources.thanks")
            } header: {
                Text("Thanks", tableName: "Instruments")
            }
        }
        .navigationTitle(Text("Sound sources", tableName: "Instruments"))
    }
}
