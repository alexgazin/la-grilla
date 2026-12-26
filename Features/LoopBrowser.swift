import SwiftUI
import MusicDomain

// MARK: - 60 · Loops: the browser (design §8; group R)
//
// About 2,000 CC0 note loops (`Resources/Loops/loops.json`, `LoopForge`) that move to the song's key
// and tempo on their own. Filters by role, genre and original tempo, search, hold a row to hear it in
// the song's key and tempo, "Drop at bar N" (hold for more places), "With the song" plays it over the
// song from that bar. Chord loops write chords only into empty bars; a clash offers "Fit to your
// chords". Every drop is one Undo and the sheet stays open. Opened from Grid's tools (`.loops`), the
// empty song, and an instrument's detail in the browser (only that instrument, onto its track).

/// The `Loops` table (RU/EN); `Localizable.strings` is frozen in 60.
enum LoopsText {
    static func string(_ key: String) -> String { NSLocalizedString(key, tableName: "Loops", comment: "Loops") }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(string(key)) }
    static func format(_ key: String, _ values: String...) -> String { String(format: string(key), arguments: values) }
}

/// The loop library, read once (the 12-loop fixture under `--loops-fixture=small`).
@MainActor enum LoopCatalog {
    private static var cached: LoopLibrary?
    private(set) static var failed = false

    static var library: LoopLibrary? { cached }

    /// Reads the shipped file off the main thread the first time.
    static func load() async -> LoopLibrary? {
        if let cached { return cached }
        if Build60Launch.current.loopsFixture == "small" { cached = .fixture; return cached }
        let loaded = await Task.detached(priority: .userInitiated) { try? LoopLibrary.load(from: .main) }.value
        cached = loaded
        failed = loaded == nil
        return loaded
    }

    /// The library now, reading it on this thread if needed (the instrument detail's count).
    static func loadNow() -> LoopLibrary {
        if let cached { return cached }
        let loaded = Build60Launch.current.loopsFixture == "small" ? LoopLibrary.fixture : ((try? LoopLibrary.load(from: .main)) ?? .empty)
        cached = loaded
        return loaded
    }

    /// Loops played on a catalog instrument.
    static func count(instrument id: String) -> Int { loadNow().loops.filter { $0.instrument == id }.count }
}

/// Words a loop row shows and search matches, localized.
enum LoopNames {
    static func instrument(_ id: String?) -> String? {
        guard let id, let entry = InstrumentCatalog.entry(id) else { return nil }
        return NSLocalizedString(entry.titleKey, tableName: "Instruments", value: entry.title, comment: "Instrument name")
    }
    static func genre(_ genre: BeatPreset.Genre?) -> String? { genre.map { NSLocalizedString($0.title, comment: "Genre") } }
    static func role(_ family: LoopFamily) -> String { LoopsText.string(family.titleKey) }

    /// "Lo-fi · Chords · Electric piano".
    static func title(_ entry: LoopEntry) -> String {
        [genre(entry.genre), role(entry.family), instrument(entry.instrument)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "4 bars" / «4 такта» (`Loops.stringsdict`).
    static func bars(_ count: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString("%lld bars", tableName: "Loops", comment: "Loops"), Int64(count))
    }

    /// "4 bars · i–VI–III–VII · 85 → 92 BPM".
    static func meta(_ entry: LoopEntry, bpm: Double) -> String {
        LoopsText.format("%@ · %@ · %@ → %@ BPM", bars(entry.bars), entry.progression ?? role(entry.family), "\(entry.middleBPM)", "\(Int(bpm.rounded()))")
    }

    static func searchable(_ entry: LoopEntry) -> String { [title(entry), entry.tags.joined(separator: " ")].joined(separator: " ") }

    static func artwork(_ entry: LoopEntry) -> String {
        if let id = entry.instrument {
            if let cover = InstrumentCover.asset(for: id) { return cover }
            if let family = InstrumentCatalog.entry(id)?.family { return family.artwork }
        }
        return entry.family.artwork
    }
}

extension Session {
    /// 60 · The bar a loop drops at: the playhead's bar inside the selected part, else the part's first bar.
    var loopDropBar: Int {
        let tick = Int(audio.tick)
        if tick > section.start, tick < section.start + section.length { return tick / barTicks }
        return section.start / barTicks
    }
}

/// The sheet: Grid's tools › Loops… and the empty song.
struct LoopsSheet: View {
    @Bindable var session: Session
    var body: some View {
        NavigationStack {
            LoopsView(session: session)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetCloseButton(id: "loops.close") { session.endHarmonyPreview(); session.sheet = nil }
                    }
                }
        }
    }
}

/// The browser, in the sheet or pushed from an instrument's detail (`instrument`, onto `trackID`).
struct LoopsView: View {
    @Bindable var session: Session
    var instrument: String? = nil
    var trackID: UUID? = nil

    @State private var library: LoopLibrary? = nil
    @State private var loading = true
    @State private var text = ""
    @State private var role = 0
    @State private var genre: BeatPreset.Genre? = nil
    @State private var tempo: LoopTempo = .close
    @State private var fits = true
    @State private var selected: String? = nil
    @State private var previewing: String? = nil
    @State private var withSong = false
    @State private var takeChords = true
    @State private var toast: String? = nil
    @State private var failed: String? = nil
    @AppStorage("loops.heroSeen") private var heroSeen = false
    @State private var showHero = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// From an instrument's detail every tempo shows: the musician came for the instrument.
    private var query: LoopQuery {
        LoopQuery(text: text, family: role == 0 ? nil : LoopFamily.allCases[role - 1], genre: genre, tempo: instrument != nil && tempo == .close ? .any : tempo,
                  fitsSong: fits, instrument: instrument)
    }
    private var results: [LoopEntry] {
        guard let library else { return [] }
        return Array(library.search(query, project: session.project, names: LoopNames.searchable).prefix(300))
    }
    private var selectedLoop: LoopEntry? { selected.flatMap { id in library?.loop(id) } }
    /// The bar a loop drops at (`Session.loopDropBar`). 84: kept, and set when the bar changes: the search, the list and its menus are not
    /// drawn anew with every read of the engine.
    @State private var dropBar = 0
    private var locked: Bool { session.recording || session.armed }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if showHero { ArtPlate(asset: "loops-hero", height: 120) }
                fitRow
                roleRow
                genreShelf
                tempoRow
                content
            }
            .padding(16)
        }
        .background(Color.ink)
        .navigationTitle(LoopsText.key("Loops"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(LoopsText.key("Search: lo-fi piano, 808, funk bass…")))
        .safeAreaBar(edge: .bottom) { bottomBar }
        .overlay(alignment: .top) { toastView }
        .task {
            showHero = !heroSeen
            heroSeen = true
            let loaded = await LoopCatalog.load()
            library = loaded
            loading = false
        }
        .onDisappear { stopPreview() }
        .onEngineChange(of: { session.loopDropBar }, initial: true) { _, bar in dropBar = bar }
        .tint(.mint)
    }

    // MARK: Filters

    private var fitRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: $fits) {
                Text(verbatim: LoopsText.format("Fit the song: %@ · %@ BPM", session.project.scaleName, "\(Int(session.project.bpm.rounded()))"))
                    .font(.subheadline.weight(.semibold))
            }
            .tint(.mint).frame(minHeight: 44)
            .accessibilityIdentifier("loops.fit")
            Text(LoopsText.key("Loops move to the key and tempo on their own.")).font(.caption).foregroundStyle(Color.muted)
        }
        .frame(minHeight: 52)
    }

    @ViewBuilder private var roleRow: some View {
        let options: [(Int, LocalizedStringKey)] = [(0, LoopsText.key("All"))] + LoopFamily.allCases.enumerated().map { ($0.offset + 1, LoopsText.key($0.element.titleKey)) }
        if typeSize.isAccessibilitySize {
            Picker(LoopsText.string("Loops"), selection: $role) {
                ForEach(options, id: \.0) { option in Text(option.1).tag(option.0) }
            }
            .pickerStyle(.menu).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).accessibilityIdentifier("loops.role")
        } else {
            StudioSegments(title: LoopsText.key("Loops"), selection: $role, options: options, identifier: "loops.role")
        }
    }

    private var genreShelf: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let genre {
                Button { self.genre = nil } label: {
                    Label { Text(verbatim: (LoopNames.genre(genre) ?? "") + " ×") } icon: { Image(systemName: "line.3.horizontal.decrease") }
                        .font(.system(.caption, weight: .semibold)).padding(.horizontal, 12).frame(minHeight: 44)
                        .foregroundStyle(Color.ink).background(Color.mint, in: Capsule())
                }
                .buttonStyle(.plain).accessibilityIdentifier("loops.genre.clear")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(genres) { item in genreCard(item) } }
            }
        }
    }

    private var genres: [BeatPreset.Genre] {
        let present = Set((library?.loops ?? []).compactMap(\.genre))
        return BeatPreset.Genre.allCases.filter(present.contains)
    }

    private func genreCard(_ item: BeatPreset.Genre) -> some View {
        let on = genre == item
        return Button { genre = on ? nil : item } label: {
            ZStack(alignment: .bottomLeading) {
                LuzArtTile(asset: "genre-" + item.rawValue, symbol: item.symbol, shape: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous), side: 78)
                    .frame(width: 124, height: 78).clipped()
                Text(verbatim: LoopNames.genre(item) ?? "").font(.system(.caption, weight: .semibold)).foregroundStyle(Color.studioText)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(Color.ink.opacity(0.72), in: Capsule()).padding(6)
            }
            .frame(width: 124, height: 78)
            .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous).strokeBorder(on ? Color.mint : Color.outline.opacity(0.5), lineWidth: on ? 2 : 0.75) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: LoopNames.genre(item) ?? ""))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("loops.genre.\(item.rawValue)")
    }

    private var tempoRow: some View {
        Menu {
            ForEach(LoopTempo.allCases) { option in
                Button { tempo = option } label: {
                    if option == tempo { Label(tempoTitle(option), systemImage: "checkmark") } else { Text(verbatim: tempoTitle(option)) }
                }
            }
        } label: {
            Label { Text(verbatim: tempoTitle(tempo)) } icon: { Image(systemName: "metronome") }
                .font(.system(.caption, weight: .semibold)).padding(.horizontal, 12).frame(minHeight: 44)
                .foregroundStyle(Color.studioText).background(Color.raised, in: Capsule())
        }
        .accessibilityIdentifier("loops.tempo")
    }

    private func tempoTitle(_ option: LoopTempo) -> String {
        switch option {
        case .close: LoopsText.format("Close to the song (%@)", percent(0.15, sign: "±"))
        case .any: LoopsText.string("Any")
        case .slow: LoopsText.format("Slow — under %@", "90")
        case .mid: LoopsText.format("Mid — %@–%@", "90", "120")
        case .fast: LoopsText.format("Fast — %@ and up", "120")
        }
    }

    private func percent(_ value: Double, sign: String) -> String {
        let formatter = NumberFormatter(); formatter.numberStyle = .percent
        return sign + (formatter.string(from: NSNumber(value: value)) ?? "15%")
    }

    // MARK: Rows

    @ViewBuilder private var content: some View {
        if loading && library == nil {
            LoadingSkeleton(rows: 4, caption: LoopsText.key("Gathering loops…")).accessibilityIdentifier("loops.loading")
        } else if results.isEmpty {
            VStack(spacing: 8) {
                LuzEmptyState(symbol: "magnifyingglass", title: LoopsText.key("Nothing found"), detail: LoopsText.key("Try another word or turn off Fit the song."))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("loops.empty")
                Button(LoopsText.string("Clear filters")) { resetFilters() }
                    .buttonStyle(StudioActionStyle(prominent: false)).frame(maxWidth: 280)
                    .accessibilityIdentifier("loops.reset")
            }
            .frame(maxWidth: .infinity)
        } else {
            ForEach(results) { entry in
                LoopRow(entry: entry, bpm: session.project.bpm, selected: selected == entry.id, previewing: previewing == entry.id, locked: locked,
                        select: { select(entry) }, preview: { togglePreview(entry) }, hold: { startPreview(entry) }, release: { stopPreview() },
                        add: { selected = entry.id; drop(entry, LoopInsertion(bar: dropBar)) })
                if selected == entry.id { detail(entry) }
            }
        }
    }

    private func resetFilters() {
        text = ""; role = 0; genre = nil; tempo = .close
        if instrument == nil { fits = true }
    }

    private func select(_ entry: LoopEntry) {
        withAnimation(reduceMotion ? nil : Luz.Motion.morph) { selected = selected == entry.id ? nil : entry.id }
    }

    // MARK: Detail

    private func detail(_ entry: LoopEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(LoopsText.key("Notes stay editable")) } icon: { Image(systemName: "pianokeys") }.font(.caption).foregroundStyle(Color.muted)
            if let name = LoopNames.instrument(entry.instrument), let id = entry.instrument {
                NavigationLink { InstrumentBrowser(session: session, mode: .browse) } label: {
                    Text(verbatim: LoopsText.format("Instrument: %@ ›", name)).font(.caption.weight(.semibold)).foregroundStyle(Color.mint).frame(minHeight: 44)
                }
                .accessibilityIdentifier("loops.instrument.\(id)")
            }
            if !(entry.chords ?? []).isEmpty {
                Text(verbatim: LoopLibrary.chords(entry, project: session.project).map(\.chord.symbol).joined(separator: " · ")).font(.caption).foregroundStyle(Color.studioText)
            }
            chordNotices(entry)
        }
        .padding(.leading, 64).padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("loops.detail.\(entry.id)")
    }

    @ViewBuilder private func chordNotices(_ entry: LoopEntry) -> some View {
        if entry.family == .chords || entry.family == .bass {
            let count = LoopLibrary.barsAvailable(entry, at: dropBar, project: session.project)
            let empty = LoopLibrary.emptyChordBars(dropBar..<(dropBar + max(1, count)), project: session.project)
            if let clash = LoopLibrary.chordClash(entry, at: dropBar, project: session.project) {
                LuzNotice(kind: .caution, text: LocalizedStringKey(clashText(clash)),
                          actions: [(LoopsText.key("Fit to your chords"), { drop(entry, LoopInsertion(bar: dropBar, fitChords: true)) })])
                    .accessibilityIdentifier("loops.chords-clash")
                Button(LoopsText.string("Fit to your chords")) { drop(entry, LoopInsertion(bar: dropBar, fitChords: true)) }
                    .font(StudioTypography.action).foregroundStyle(Color.mint).frame(minHeight: 44).buttonStyle(StudioQuietButtonStyle())
                    .accessibilityIdentifier("loops.fit-chords")
            }
            if entry.family == .chords, !empty.isEmpty {
                Toggle(isOn: $takeChords) {
                    Text(verbatim: LoopsText.format("Take the loop's chords too: %@", LoopLibrary.chords(entry, project: session.project).map(\.chord.symbol).joined(separator: " · ")))
                        .font(.caption)
                }
                .tint(.mint).frame(minHeight: 44)
            }
            if count < entry.bars, count > 0 {
                Text(verbatim: LoopsText.format("The loop is %@ and %@ are left in the part, so %@ land.", LoopNames.bars(entry.bars), LoopNames.bars(count), LoopNames.bars(count)))
                    .font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    private func clashText(_ bars: ClosedRange<Int>) -> String {
        LoopsText.format("The loop's chords differ from yours in bars %@–%@.", "\(bars.lowerBound)", "\(bars.upperBound)")
    }

    // MARK: Bottom bar

    @ViewBuilder private var bottomBar: some View {
        if let entry = selectedLoop {
            HStack(spacing: 10) {
                Button { toggleWithSong(entry) } label: {
                    Label { Text(LoopsText.key("With the song")) } icon: { Image(systemName: withSong ? "stop.fill" : "play.fill") }.glassActionLabel(prominent: false)
                }
                .luzFloatingAction()
                .accessibilityValue(Text(verbatim: withSong ? "playing" : "stopped"))
                .accessibilityIdentifier("loops.with-song")
                // 84: iOS 26 does not run a menu's primary action on a tap (see `TransportLoopButton`).
                Button { drop(entry, LoopInsertion(bar: dropBar)) } label: {
                    Text(verbatim: LoopsText.format("Drop at bar %@", "\(dropBar + 1)")).glassActionLabel(prominent: true)
                }
                .luzFloatingAction(prominent: true)
                .contextMenu {
                    Button(LoopsText.format("At bar %@", "\(dropBar + 1)")) { drop(entry, LoopInsertion(bar: dropBar)) }
                        .accessibilityIdentifier("loops.add.menu.bar")
                    Button(LoopsText.format("At the start of %@", session.section.name)) { drop(entry, LoopInsertion(bar: session.section.start / barTicks)) }
                        .accessibilityIdentifier("loops.add.menu.part")
                    if entry.family != .drums {
                        Button(LoopsText.string("On a new track")) { drop(entry, LoopInsertion(bar: dropBar, target: .newTrack)) }
                            .accessibilityIdentifier("loops.add.menu.new")
                    }
                }
                .accessibilityIdentifier("loops.add")
                .accessibilityHint(Text(verbatim: LoopsText.format("At bar %@", "\(dropBar + 1)")))
            }
            .disabled(locked)
            .padding(.horizontal, 16)
            .transition(.opacity)
        }
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            Text(verbatim: toast).font(.callout).foregroundStyle(Color.studioText).padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                .padding(.horizontal, 16).padding(.top, 8)
                .accessibilityIdentifier("loops.toast")
        }
        if let failed {
            Label { Text(verbatim: failed) } icon: { Image(systemName: "exclamationmark.triangle") }
                .font(.callout).foregroundStyle(Color.record).padding(10)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                .padding(.top, toast == nil ? 8 : 64)
                .accessibilityIdentifier("loops.error")
        }
    }

    // MARK: Actions

    private func target(_ insertion: LoopInsertion) -> LoopInsertion {
        var value = insertion
        if let trackID, value.target == .automatic { value.target = .track(trackID) }
        if let entry = selectedLoop, entry.family == .chords { value.takeChords = takeChords }
        return value
    }

    private func drop(_ entry: LoopEntry, _ insertion: LoopInsertion) {
        stopPreview()
        var request = target(insertion)
        request.trackName = LoopNames.instrument(entry.instrument) ?? LoopNames.role(entry.family)
        let before = session.project.revision
        var result: LoopInsertResult?
        failed = nil
        session.edit { song in result = try LoopLibrary.insert(entry, request, in: &song) }
        guard session.project.revision != before, let result else {
            failed = session.message ?? LoopsText.string("This loop didn't open")
            session.message = nil
            return
        }
        let name = session.project.tracks.first { $0.id == result.trackID }?.displayName ?? ""
        show(LoopsText.format("The loop landed in bars %@–%@ on the %@ track. One Undo removes it.", "\(result.bars.lowerBound + 1)", "\(result.bars.upperBound)", name))
        Luz.Haptics.selection()
    }

    private func show(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Luz.stay(3)))
            if toast == text { toast = nil }
        }
    }

    private func startPreview(_ entry: LoopEntry) -> Bool {
        guard !locked, let project = LoopLibrary.audition(entry, project: session.project, fit: fits) else { return false }
        guard session.holdPreview(project, range: 0..<project.length) else { return false }
        previewing = entry.id; withSong = false
        return true
    }

    private func togglePreview(_ entry: LoopEntry) {
        if previewing == entry.id { stopPreview() } else { _ = startPreview(entry) }
    }

    private func stopPreview() {
        guard previewing != nil || withSong else { return }
        previewing = nil; withSong = false
        session.endHarmonyPreview()
    }

    /// The loop over the song from the drop bar, looping its bars (nothing is saved).
    private func toggleWithSong(_ entry: LoopEntry) {
        if withSong { stopPreview(); return }
        var candidate = session.project
        guard let result = try? LoopLibrary.insert(entry, target(LoopInsertion(bar: dropBar)), in: &candidate) else { return }
        let range = (result.bars.lowerBound * barTicks)..<(result.bars.upperBound * barTicks)
        guard session.holdPreview(candidate, range: range) else { return }
        previewing = nil; withSong = true
    }
}

/// "Loops with this instrument · 24 ›" in an instrument's detail (the browser's Sound navigation).
struct InstrumentLoopsLink: View {
    let session: Session
    let instrument: String
    var trackID: UUID? = nil

    var body: some View {
        let count = LoopCatalog.count(instrument: instrument)
        if count > 0 {
            NavigationLink { LoopsView(session: session, instrument: instrument, trackID: trackID) } label: {
                Text(verbatim: LoopsText.format("Loops with this instrument · %@ ›", "\(count)"))
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.mint).frame(minHeight: 44)
            }
            .accessibilityIdentifier("sound-bank.detail.\(instrument).loops")
        }
    }
}

/// One loop: cover, name and meta, preview and add. Holding the row plays it (the release stops;
/// the tap after a hold does not select).
struct LoopRow: View {
    let entry: LoopEntry
    let bpm: Double
    let selected: Bool
    let previewing: Bool
    let locked: Bool
    let select: () -> Void
    let preview: () -> Void
    let hold: () -> Bool
    let release: () -> Void
    let add: () -> Void
    @State private var suppress = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            mainButton
            previewButton
            addButton
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 68)
        .background(selected ? Color.mint.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var mainButton: some View {
        Button { if !suppress { select() } } label: {
            HStack(spacing: 10) {
                LuzArtTile(asset: LoopNames.artwork(entry), symbol: entry.family.symbol, shape: RoundedRectangle(cornerRadius: 10, style: .continuous), side: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: LoopNames.title(entry)).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText).lineLimit(2)
                    HStack(spacing: 4) {
                        Image(systemName: entry.family.symbol).foregroundStyle(Color.mint).accessibilityHidden(true)
                        Text(verbatim: LoopNames.meta(entry, bpm: bpm)).lineLimit(2)
                    }
                    .font(.caption).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .holdToPreview(suppressTap: $suppress, start: { hold() }, stop: { release() })
        .accessibilityLabel(Text(verbatim: LoopNames.title(entry) + ", " + LoopNames.meta(entry, bpm: bpm)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text(LoopsText.key("Listen"))) { preview() }
        .accessibilityAction(named: Text(LoopsText.key("Drop the loop"))) { add() }
        .accessibilityIdentifier("loops.row.\(entry.id)")
    }

    private var previewButton: some View {
        Button(action: preview) {
            Image(systemName: previewing ? "stop.fill" : "play.fill")
                .foregroundStyle(Color.mint)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.variableColor, isActive: previewing && !reduceMotion)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .accessibilityLabel(Text(LoopsText.key("Listen")))
        .accessibilityValue(Text(verbatim: previewing ? "playing" : "stopped"))
        .accessibilityIdentifier("loops.preview.\(entry.id)")
    }

    private var addButton: some View {
        Button(action: add) {
            Image(systemName: "plus.circle").font(.title3).foregroundStyle(Color.studioText).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .accessibilityLabel(Text(LoopsText.key("Drop the loop")))
        .accessibilityIdentifier("loops.add.\(entry.id)")
    }
}
