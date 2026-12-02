import SwiftUI
import MusicDomain

/// 61 · "Any song" (BUILD61_DESIGN §1.2–§1.5; group T owns this file): import, recent songs, the check before
/// separating and the progress. `Session.Sheet.stems`, `.large`, `luzSheet(.content)`.
struct StemsHomeView: View {
    @Bindable var session: Session
    @State private var separator = StemSeparator.shared
    @State private var model = StemsModelStore.shared
    @State private var importing = false
    @State private var showSong = false
    @State private var showModel = false
    @State private var showStorage = false
    @State private var candidate: StemSeparator.Candidate?
    @State private var reading = false
    @State private var readError: StemSeparationFailure?
    @State private var openIn: URL?
    @State private var removing: StemSetRecord?
    @State private var removingAll: StemSetRecord?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StemsHomeIntro(hasRecent: !separator.records.isEmpty)
                    chooseButton
                    if let readError { StemErrorCard(failure: readError, action: { importing = true }) }
                    if !model.isReady { StemsModelCard(model: model, more: { showModel = true }) }
                    recentSection
                    storageFooter
                }
                .padding(16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(Color.ink)
            .navigationTitle(StemsCopy.text("Any song"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(StemsCopy.text("Done")) { session.sheet = nil }.accessibilityIdentifier("stems.done")
                }
            }
            .navigationDestination(isPresented: $showSong) { songPage }
            .navigationDestination(isPresented: $showModel) { StemsModelDetailView() }
            .navigationDestination(isPresented: $showStorage) { StemStorageView() }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: SongImport.contentTypes) { result in
            if case .success(let url) = result { Task { await choose(url) } }
        }
        .modifier(StemOpenInDialog(file: $openIn, separate: { url in Task { await choose(url) } },
                                   practice: { url in practiseWithoutSeparating(url) }))
        .modifier(StemRemoveDialogs(removing: $removing, removingAll: $removingAll, separator: separator))
        .task { appeared() }
        // Closing "Any song" while a song separates leaves the studio's banner, as "Minimize" does.
        .onDisappear { if separator.job?.isRunning == true { separator.minimized = true } }
    }

    private var chooseButton: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { pick() } label: {
                HStack(spacing: 8) {
                    if reading { ProgressView().tint(Color.ink) }
                    Text(verbatim: StemsCopy.text("Choose a song"))
                }
            }
            .buttonStyle(StudioActionStyle())
            .disabled(reading)
            .accessibilityIdentifier("stems.import")
            Text(verbatim: StemsCopy.text("MP3, M4A, WAV, AIFF, FLAC or a video · up to 10 minutes")).font(.caption).foregroundStyle(Color.muted)
            StemRightsLine()
            if reading { LoadingSkeleton(rows: 2, caption: StemsCopy.key("Reading the song…")) }
        }
    }

    @ViewBuilder private var recentSection: some View {
        if separator.records.isEmpty {
            LuzEmptyState(symbol: "waveform", title: StemsCopy.key("No songs yet"),
                          detail: StemsCopy.key("Choose a file: separating takes a couple of minutes, right on this iPhone."), art: "empty-stems")
                .accessibilityIdentifier("stems.empty")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                SmallHeading(verbatim: StemsCopy.text("Recent"))
                ForEach(Array(separator.records.prefix(10))) { record in
                    StemRecentRow(record: record, job: separator.job?.id == record.id ? separator.job : nil, remaining: separator.remainingSeconds,
                                  action: { act(on: record) }, open: { Task { await separator.openSong(record, session: session) } },
                                  removeStems: { removing = record }, removeAll: { removingAll = record })
                }
            }
        }
    }

    private var storageFooter: some View {
        Button { showStorage = true } label: {
            Text(verbatim: StemsCopy.format("Song stems use %@ · Storage ›", StemsText.bytes(separator.libraryBytes)))
                .font(.caption).foregroundStyle(Color.muted).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(StudioQuietButtonStyle(plate: false))
        .accessibilityIdentifier("stems.storage")
    }

    @ViewBuilder private var songPage: some View {
        if let candidate {
            StemSongPage(session: session, candidate: candidate)
        } else if let job = separator.job {
            StemProgressPage(session: session, title: job.record.title)
        }
    }

    // MARK: Actions

    private func appeared() {
        separator.refresh()
        model.refresh()
        if let file = session.pendingSongFile { openIn = file; session.pendingSongFile = nil; return }
        // Back from the studio banner: straight to the progress.
        if separator.job != nil, separator.minimized { separator.minimized = false; candidate = nil; showSong = true }
    }

    private func pick() {
        readError = nil
        guard separator.usesFixture else { importing = true; return }
        do { candidate = try separator.prepareFixture(); showSong = true } catch { readError = error as? StemSeparationFailure ?? .unreadable }
    }

    private func choose(_ url: URL) async {
        readError = nil
        reading = true
        defer { reading = false }
        do { candidate = try await separator.prepare(url); showSong = true }
        catch { readError = error as? StemSeparationFailure ?? .unreadable }
    }

    private func act(on record: StemSetRecord) {
        switch record.state {
        case .ready: Task { await separator.openSong(record, session: session) }
        case .separating, .waitingForModel: candidate = nil; showSong = true
        case .stopped, .failed: separator.resume(record); candidate = nil; showSong = true
        case .removed, .queued:
            if separator.usesFixture, let fixture = try? separator.prepareFixture() { candidate = fixture; showSong = true; return }
            guard let store = separator.store, let file = store.source(of: record) else { importing = true; return }
            Task { await choose(file) }
        }
    }

    private func practiseWithoutSeparating(_ url: URL) {
        // P's practice screen picks the file up from `pendingSongFile` (plain files keep the I42 player).
        session.pendingSongFile = url
        session.presentEditor(.practicePlayer)
    }
}

/// The hero, title and callout (design §1.2 items 1–2): the picture only until the first import.
private struct StemsHomeIntro: View {
    let hasRecent: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !hasRecent, ArtPlate.exists("stems-hero") { ArtPlate(asset: "stems-hero", height: 120) }
            Text(verbatim: StemsCopy.text("Take any song apart")).font(StudioTypography.title.width(.expanded)).foregroundStyle(Color.studioText)
            Text(verbatim: StemsCopy.text("Vocals, drums, bass and everything else on their own tracks. Mute the vocals for karaoke or your own part for practice, slow down without changing pitch."))
                .font(.callout).foregroundStyle(Color.muted)
        }
    }
}

/// "For personal practice. Share only what you have the rights to." (`stems.rights`, always under the import).
struct StemRightsLine: View {
    var body: some View {
        Label { Text(verbatim: StemsCopy.text("For personal practice. Share only what you have the rights to.")) } icon: { Image(systemName: "c.circle") }
            .font(.caption).foregroundStyle(Color.muted)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("stems.rights")
    }
}

/// The model card while the model is not installed (`stems.model-card`): both sizes, no lime button of its own.
private struct StemsModelCard: View {
    let model: StemsModelStore
    let more: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LuzArtTile(asset: "pack-stems-model", symbol: "cpu", shape: RoundedRectangle(cornerRadius: 10, style: .continuous), side: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: StemsCopy.text("Separation model")).font(.headline).foregroundStyle(Color.studioText)
                Text(verbatim: StemsCopy.format("Download %@ · uses %@", StemsText.bytes(model.downloadBytes), StemsText.bytes(model.installBytes)))
                    .font(.callout.monospacedDigit()).foregroundStyle(Color.studioText)
                Text(verbatim: StemsCopy.text("Downloads once, when you choose a song. Works offline.")).font(.caption).foregroundStyle(Color.muted)
                Button(StemsCopy.text("More ›"), action: more).font(.caption.weight(.semibold)).foregroundStyle(Color.mint)
                    .frame(minHeight: 44).buttonStyle(StudioQuietButtonStyle(plate: false)).accessibilityIdentifier("stems.model-card.more")
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .modifier(StudioSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stems.model-card")
    }
}

/// A recent song (`stems.recent.<id>`, design §1.2.1): cover, title, meta, state and its 44 pt action.
private struct StemRecentRow: View {
    let record: StemSetRecord
    let job: StemSeparator.Job?
    let remaining: Int?
    let action: () -> Void
    let open: () -> Void
    let removeStems: () -> Void
    let removeAll: () -> Void

    var id: String { "stems.recent." + StemsIdentity.short(record) }

    var body: some View {
        HStack(spacing: 12) {
            LuzArtTile(asset: "stem-other", symbol: "waveform", shape: RoundedRectangle(cornerRadius: 10, style: .continuous), side: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: record.title).font(.headline).foregroundStyle(Color.studioText).lineLimit(2)
                Text(verbatim: meta).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                Text(verbatim: stateText).font(.caption).foregroundStyle(Color.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) { actionLabel.frame(width: 44, height: 44) }
                .buttonStyle(StudioQuietButtonStyle())
                .accessibilityLabel(Text(verbatim: stateText))
                .accessibilityIdentifier(id + "." + actionSuffix)
        }
        .frame(minHeight: 68)
        .contentShape(Rectangle())
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private var menu: some View {
        if record.state == .ready { Button(StemsCopy.text("Open"), action: open) }
        Button(StemsCopy.text("Remove stems (keep the original)"), action: removeStems).disabled(record.state == .removed)
        Button(StemsCopy.text("Remove completely"), role: .destructive, action: removeAll)
    }

    private var meta: String {
        var parts = [StemsText.clock(record.range.duration)]
        if let bpm = record.analysis?.steadyBPM { parts.append("\(Int(bpm.rounded())) BPM") }
        if let key = record.analysis?.keys?.first { parts.append(KeyCandidate(root: key.root, scale: key.minor ? "minor" : "major", score: 1).name) }
        return parts.joined(separator: " · ")
    }

    private var stateText: String {
        let size = StemsText.bytes(record.stemBytes)
        switch record.state {
        case .ready: return record.layout == .four ? StemsCopy.format("4 stems · %@", size) : StemsCopy.format("Vocals and backing · %@", size)
        case .queued: return StemsCopy.text("Not separated")
        case .separating(let done, let total):
            let percent = String(StemSeparation.percent(done: done, total: total))
            if let remaining { return StemsCopy.format("Separating · %@%% · ~%@", percent, StemsText.duration(Double(remaining))) }
            return StemsCopy.format("Separating “%@” · %@%%", record.title, percent)
        case .stopped(let at, let total): return StemsCopy.format("Stopped at %@%%", String(StemSeparation.percent(done: at, total: total)))
        case .waitingForModel: return StemsCopy.format("Waiting for the model · %@%%", String(StemsModelStore.shared.downloadPercent))
        case .failed: return StemsCopy.text("Separation didn't finish")
        case .removed: return StemsCopy.text("Stems removed · original kept")
        }
    }

    private var actionSuffix: String {
        switch record.state {
        case .ready: "open"
        case .separating, .waitingForModel: "progress"
        case .stopped, .failed: "resume"
        case .queued, .removed: "separate"
        }
    }

    @ViewBuilder private var actionLabel: some View {
        switch record.state {
        case .ready: Image(systemName: "chevron.right").foregroundStyle(Color.studioText)
        case .separating(let done, let total):
            ProgressView(value: Double(done), total: Double(max(1, total))).progressViewStyle(.circular).tint(Color.mint)
        case .waitingForModel: ProgressView().tint(Color.mint)
        case .stopped, .failed: Image(systemName: "arrow.clockwise").foregroundStyle(Color.mint)
        case .queued, .removed: Image(systemName: "wand.and.rays").foregroundStyle(Color.mint)
        }
    }
}

/// Short, stable identifiers for rows (`stems.recent.<id>`): a set's id holds slashes and a long hash.
enum StemsIdentity {
    static func short(_ record: StemSetRecord) -> String {
        String(((try? AssetIntegrity.sha256(Data(record.id.utf8))) ?? record.sourceSha256).prefix(10))
    }
}

extension StemsModelStore {
    /// The download's whole percent (0 when not downloading).
    var downloadPercent: Int {
        if case .downloading(let fraction) = state { return Int((fraction * 100).rounded()) }
        return 0
    }
}

/// The two removal confirmations with their sizes (design §1.2).
private struct StemRemoveDialogs: ViewModifier {
    @Binding var removing: StemSetRecord?
    @Binding var removingAll: StemSetRecord?
    let separator: StemSeparator

    func body(content: Content) -> some View {
        content
            .confirmationDialog(Text(verbatim: StemsCopy.format("Frees %@. You can separate the song again.", StemsText.bytes(removing?.stemBytes ?? 0))),
                                isPresented: Binding(get: { removing != nil }, set: { shown in if !shown { removing = nil } }), titleVisibility: .visible) {
                Button(StemsCopy.text("Remove stems (keep the original)"), role: .destructive) {
                    if let record = removing { separator.removeStems(record) }
                    removing = nil
                }
                Button(StemsCopy.text("Cancel"), role: .cancel) { removing = nil }
            }
            .confirmationDialog(Text(verbatim: StemsCopy.text("Remove completely")),
                                isPresented: Binding(get: { removingAll != nil }, set: { shown in if !shown { removingAll = nil } }), titleVisibility: .visible) {
                Button(StemsCopy.text("Remove completely"), role: .destructive) {
                    if let record = removingAll { separator.removeCompletely(record) }
                    removingAll = nil
                }
                Button(StemsCopy.text("Cancel"), role: .cancel) { removingAll = nil }
            }
    }
}

// MARK: - The song: check and settings (design §1.3)

/// The check before separating, then the progress on the same page once it starts.
struct StemSongPage: View {
    @Bindable var session: Session
    let candidate: StemSeparator.Candidate
    @State private var separator = StemSeparator.shared
    @State private var model = StemsModelStore.shared
    @State private var layout: StemLayout = .four
    @State private var range: StemRange?
    @State private var detect = StemDetect()
    @State private var started = false
    @State private var choosingRange = false
    @AppStorage("stems.rights-intro.seen") private var rightsSeen = false

    var body: some View {
        Group {
            if started, separator.job != nil { StemProgressPage(session: session, title: candidate.info.title) }
            else { settings }
        }
        .navigationDestination(isPresented: $choosingRange) {
            StemRangePicker(seconds: candidate.info.duration, bpm: candidate.bpm, range: currentRange, apply: { picked in range = picked; choosingRange = false })
        }
    }

    private var currentRange: StemRange { range ?? StemProject.suggestedRange(seconds: candidate.info.duration, bpm: candidate.bpm) }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StemSongHeader(candidate: candidate)
                if candidate.check == .tooShort {
                    StemErrorCard(failure: .short, action: nil)
                } else {
                    modeSection
                    if candidate.needsRange { rangeRow }
                    StemDetectSection(detect: $detect)
                    estimate
                    if !rightsSeen { rightsIntro }
                    StemRightsLine()
                }
            }
            .padding(16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color.ink)
        .navigationTitle(Text(verbatim: candidate.info.title))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) { startBar }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            StudioSegments(title: StemsCopy.key("Result"), selection: $layout,
                           options: [(StemLayout.four, StemsCopy.key("4 stems")), (StemLayout.vocalsAndBacking, StemsCopy.key("Vocals + backing"))],
                           identifier: "stems.mode")
            Text(verbatim: StemsCopy.text(layout == .four ? "Vocals, drums, bass and everything else: four tracks." : "Vocals and everything else, for karaoke. Half the space, same time."))
                .font(.caption).foregroundStyle(Color.muted)
        }
    }

    private var rangeRow: some View {
        let picked = currentRange
        let bars = String(maximumSongBars), bpm = String(Int((candidate.bpm ?? 120).rounded()))
        let caption = candidate.check == .tooLong ? StemsCopy.text("Take a part up to 10 minutes.")
            : StemsCopy.format("The song is longer than a project holds: %@ bars at %@ BPM.", bars, bpm)
        return Button { choosingRange = true } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: StemsCopy.format("Take %@–%@ ›", StemsText.clock(picked.start), StemsText.clock(picked.end))).font(.headline).foregroundStyle(Color.mint)
                Text(verbatim: caption).font(.caption).foregroundStyle(Color.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(StudioQuietButtonStyle(plate: false))
        .accessibilityIdentifier("stems.range")
    }

    @ViewBuilder private var estimate: some View {
        if let failure = separator.spaceFailure(seconds: currentRange.duration, layout: layout) {
            StemErrorCard(failure: failure, detail: spaceDetail, action: nil)
        } else {
            StemEstimateCard(seconds: currentRange.duration, layout: layout, minutes: separator.estimate(seconds: currentRange.duration),
                             free: separator.freeBytes, model: model)
        }
    }

    private var spaceDetail: String {
        let stems = StemSpace.stemsBytes(seconds: currentRange.duration, layout: layout)
        let needed = StemsText.bytes(StemSpace.requiredBytes(seconds: currentRange.duration, layout: layout, modelBytes: separator.missingModelBytes))
        let reserve = StemsText.bytes(StemSpace.reserveBytes), free = StemsText.bytes(separator.freeBytes)
        if let model = separator.missingModelBytes {
            return StemsCopy.format("Needs %@: %@ of stems, the %@ model and %@ to spare. %@ is free.", needed, StemsText.bytes(stems), StemsText.bytes(model), reserve, free)
        }
        return StemsCopy.format("Needs %@: %@ of stems and %@ to spare. %@ is free.", needed, StemsText.bytes(stems), reserve, free)
    }

    private var rightsIntro: some View {
        LuzNotice(kind: .info, symbol: "c.circle", text: StemsCopy.key("Stems are for practice, karaoke and learning. Respect copyright when you publish the result."),
                  actions: [(title: StemsCopy.key("Got it"), run: { rightsSeen = true })])
            .accessibilityIdentifier("stems.rights-intro")
    }

    @ViewBuilder private var startBar: some View {
        if candidate.check != .tooShort {
            VStack(spacing: 6) {
                if !model.isReady {
                    Text(verbatim: StemsCopy.text("Separation starts on its own once the model is downloaded.")).font(.caption).foregroundStyle(Color.muted)
                }
                Button { start() } label: {
                    Text(verbatim: startTitle).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
                }
                .luzFloatingAction(prominent: true)
                .disabled(blocked)
                .accessibilityIdentifier("stems.start")
            }
            .padding(.horizontal, StudioMetrics.standard).padding(.bottom, 6)
        }
    }

    private var startTitle: String {
        model.isReady ? StemsCopy.text("Separate") : StemsCopy.format("Download model and separate · %@", StemsText.bytes(model.downloadBytes))
    }
    private var blocked: Bool {
        separator.job?.isRunning == true || separator.spaceFailure(seconds: currentRange.duration, layout: layout) != nil
    }

    private func start() {
        separator.start(candidate, layout: layout, range: currentRange, detect: detect)
        started = true
    }
}

/// "3:42 · MP3 · 44.1 kHz · 7.8 MB" under the song's name.
private struct StemSongHeader: View {
    let candidate: StemSeparator.Candidate
    var body: some View {
        HStack(spacing: 12) {
            LuzArtTile(asset: "stem-other", symbol: "waveform", shape: RoundedRectangle(cornerRadius: 12, style: .continuous), side: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: candidate.info.title).font(.title3.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(2)
                Text(verbatim: meta).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }
    private var meta: String {
        let rate = (candidate.info.sampleRate / 1_000).formatted(.number.precision(.fractionLength(0...1)))
        return StemsCopy.format("%@ · %@ · %@ kHz · %@", StemsText.clock(candidate.info.duration), candidate.info.format, rate, StemsText.bytes(candidate.info.bytes))
    }
}

/// "Find right away": tempo, key, chords (on by default).
private struct StemDetectSection: View {
    @Binding var detect: StemDetect
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SmallHeading(verbatim: StemsCopy.text("Find right away"))
            Toggle(StemsCopy.text("Tempo and bar grid"), isOn: Binding(get: { detect.tempo }, set: { value in detect.tempo = value }))
                .frame(minHeight: 44).accessibilityIdentifier("stems.detect.tempo")
            Toggle(StemsCopy.text("Key"), isOn: Binding(get: { detect.key }, set: { value in detect.key = value }))
                .frame(minHeight: 44).accessibilityIdentifier("stems.detect.key")
            Toggle(StemsCopy.text("Chords · draft"), isOn: Binding(get: { detect.chords }, set: { value in detect.chords = value }))
                .frame(minHeight: 44).accessibilityIdentifier("stems.detect.chords")
            Text(verbatim: StemsCopy.text("What's found goes into the song as normal, editable data.")).font(.caption).foregroundStyle(Color.muted)
        }
        .tint(.mint)
    }
}

/// The honest numbers before starting (`stems.estimate`): time by class, the stems' size, free space, the model.
private struct StemEstimateCard: View {
    let seconds: Double
    let layout: StemLayout
    let minutes: ClosedRange<Int>
    let free: Int64
    let model: StemsModelStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent { Text(verbatim: timeText) } label: { Text(verbatim: StemsCopy.text("Time on this iPhone")) }
            LabeledContent { Text(verbatim: StemsCopy.format("≈ %@", StemsText.bytes(StemSpace.stemsBytes(seconds: seconds, layout: layout)))) } label: {
                Text(verbatim: StemsCopy.text("Stems will use"))
            }
            LabeledContent { Text(verbatim: StemsText.bytes(free)) } label: { Text(verbatim: StemsCopy.text("Free")) }
            LabeledContent { Text(verbatim: modelText) } label: { Text(verbatim: StemsCopy.text("Model")) }
            if case .downloading(let fraction) = model.state { ProgressView(value: fraction).tint(Color.mint).frame(height: 4) }
            Text(verbatim: StemsCopy.text("The song never leaves this iPhone: everything runs on it.")).font(.caption).foregroundStyle(Color.muted)
        }
        .font(.callout.monospacedDigit())
        .padding(14)
        .modifier(StudioSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stems.estimate")
    }

    private var timeText: String {
        if minutes == 1...2 { return StemsCopy.text("about 1–2 min") }
        if minutes == 2...3 { return StemsCopy.text("about 2–3 min") }
        if minutes == 3...6 { return StemsCopy.text("about 3–6 min") }
        return StemsCopy.format("about %@ min", "\(minutes.lowerBound)–\(minutes.upperBound)")
    }

    private var modelText: String {
        switch model.state {
        case .ready: return StemsCopy.text("downloaded")
        case .downloading(let fraction):
            let done = Int64(Double(model.downloadBytes) * fraction)
            return StemsCopy.format("Downloading · %@%% · %@ of %@", String(Int((fraction * 100).rounded())), StemsText.bytes(done), StemsText.bytes(model.downloadBytes))
        case .missing, .damaged, .failed: return StemsCopy.format("download %@", StemsText.bytes(model.downloadBytes))
        }
    }
}

/// An error in place of the card (`stems.error.<kind>`, design §1.3 and §1.5), coral only here.
struct StemErrorCard: View {
    let failure: StemSeparationFailure
    var detail: String? = nil
    let action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(verbatim: title).font(.headline).foregroundStyle(Color.studioText) } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.record)
            }
            if let text = detail ?? Self.detail(failure) { Text(verbatim: text).font(.callout).foregroundStyle(Color.muted) }
            if let action, let label = actionTitle {
                Button(label, action: action).buttonStyle(StudioActionStyle(prominent: false)).frame(maxWidth: 280)
                    .accessibilityIdentifier(actionIdentifier)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StudioSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(failure.identifier)
    }

    var title: String {
        switch failure {
        case .protected: StemsCopy.text("This song is protected")
        case .unreadable: StemsCopy.text("This file didn't open as audio")
        case .noAudio: AudioExtraction.Failure.noAudio.errorDescription ?? StemsCopy.text("This file didn't open as audio")
        case .short: StemsCopy.text("Too short")
        case .long: StemsCopy.text("Longer than 10 minutes")
        case .space: StemsCopy.text("Not enough space")
        case .memory: StemsCopy.text("Not enough memory. Close other apps and I'll try smaller chunks.")
        case .stopped: StemsCopy.format("Separation stopped at %@%%.", "0")
        case .gone: StemsCopy.text("The song file is gone. Choose it again.")
        case .model: StemsCopy.format("The model files are damaged; I'll download them again (%@).", StemsText.bytes(StemsModelStore.shared.downloadBytes))
        case .engine: StemsCopy.text("Stem separation isn't ready on this iPhone yet. The song waits in Recent.")
        }
    }

    static func detail(_ failure: StemSeparationFailure) -> String? {
        switch failure {
        case .protected: StemsCopy.text("Subscription songs can't be opened. Unprotected MP3, M4A, WAV, AIFF or FLAC files work.")
        case .unreadable: StemsCopy.text("Try MP3, M4A, WAV, AIFF, FLAC or a video with sound.")
        case .short: StemsCopy.text("Stems need at least 10 seconds.")
        case .long: StemsCopy.text("Take a part up to 10 minutes.")
        default: nil
        }
    }

    /// `stems.retry`, `stems.resume`, `packs.repair.stems-model`, else the card's id with `.action`.
    private var actionIdentifier: String {
        switch failure {
        case .memory: "stems.retry"
        case .stopped: "stems.resume"
        case .model: "packs.repair." + StemsModel.packID
        default: failure.identifier + ".action"
        }
    }

    private var actionTitle: String? {
        switch failure {
        case .protected, .unreadable, .noAudio, .short: StemsCopy.text("Choose another")
        case .long: StemsCopy.text("Choose a part")
        case .space: StemsCopy.text("Storage")
        case .memory: StemsCopy.text("Try again")
        case .stopped: StemsCopy.text("Continue")
        case .gone: StemsCopy.text("Choose")
        case .model: StemsCopy.text("Download")
        case .engine: nil
        }
    }
}

// MARK: - Separating: progress and background (design §1.5)

struct StemProgressPage: View {
    @Bindable var session: Session
    let title: String
    @State private var separator = StemSeparator.shared
    @State private var confirmStop = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if ArtPlate.exists("stems-separating") { ArtPlate(asset: "stems-separating", height: 120) }
                Text(verbatim: StemsCopy.format("Separating “%@”", title)).font(.title3.weight(.semibold)).foregroundStyle(Color.studioText)
                if let job = separator.job {
                    StemProgressBar(title: title, percent: job.percent, remaining: separator.remainingSeconds, reduceMotion: reduceMotion)
                    StemSteps(job: job)
                    eta(job)
                    notices(job)
                    outcome(job)
                    if job.isRunning { backgroundNote }
                }
            }
            .padding(16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color.ink)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) { bottomBar }
        .confirmationDialog(Text(verbatim: StemsCopy.text("Stop separating? Finished chunks are kept; you can continue later.")),
                            isPresented: $confirmStop, titleVisibility: .visible) {
            Button(StemsCopy.text("Stop"), role: .destructive) { separator.stop() }.accessibilityIdentifier("stems.cancel.confirm")
            Button(StemsCopy.text("Cancel"), role: .cancel) {}
        }
    }

    @ViewBuilder private func eta(_ job: StemSeparator.Job) -> some View {
        if job.isRunning {
            Group {
                if let seconds = separator.remainingSeconds { Text(verbatim: StemsCopy.format("About %@ left", StemsText.duration(Double(seconds)))) }
                else { Text(verbatim: StemsCopy.text("Working out the time left…")) }
            }
            .font(.callout).foregroundStyle(Color.studioText)
            .accessibilityIdentifier("stems.eta")
        } else if let seconds = job.finishedIn {
            Text(verbatim: StemsCopy.format("Done in %@", StemsText.duration(seconds))).font(.callout).foregroundStyle(Color.studioText)
        }
    }

    @ViewBuilder private func notices(_ job: StemSeparator.Job) -> some View {
        if job.isRunning, let notice = separator.notices.first {
            LuzNotice(kind: .info, symbol: notice == .thermal ? "thermometer.medium" : notice == .battery ? "battery.25" : "info.circle", text: noticeText(notice))
                .accessibilityIdentifier("stems.notice." + notice.rawValue)
        }
        if job.finishedIn != nil, job.record.analysis?.instrumental == true {
            LuzNotice(kind: .info, text: StemsCopy.key("There's hardly any voice; it sounds like an instrumental. The Vocals track is quiet."))
                .accessibilityIdentifier("stems.notice.instrumental")
        }
        if job.finishedIn != nil, job.detect.tempo, job.record.analysis?.steadyBPM == nil {
            LuzNotice(kind: .info, text: StemsCopy.key("No steady tempo found: the grid is off and the stems play as they are."))
                .accessibilityIdentifier("stems.notice.no-tempo")
        }
    }

    private func noticeText(_ notice: StemSeparator.Notice) -> LocalizedStringKey {
        switch notice {
        case .thermal: StemsCopy.key("Your iPhone is warm, so I'm going slower to keep it cool.")
        case .lowPower: StemsCopy.key("Low Power Mode is on, so this takes longer.")
        case .battery: LocalizedStringKey(StemsCopy.format("%@%% battery: plug in for a long song.", String(separator.batteryPercent)))
        case .slowDevice: StemsCopy.key("Separation is slower than usual on this iPhone.")
        }
    }

    @ViewBuilder private func outcome(_ job: StemSeparator.Job) -> some View {
        if let failure = job.failure {
            StemErrorCard(failure: failure, detail: failureDetail(job, failure), action: failureAction(failure))
        } else if case .stopped(let at, let total) = job.record.state {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: StemsCopy.format("Separation stopped at %@%%.", String(StemSeparation.percent(done: at, total: total)))).font(.callout)
                Button(StemsCopy.text("Continue")) { separator.resume(job.record) }
                    .buttonStyle(StudioActionStyle(prominent: false)).frame(maxWidth: 280).accessibilityIdentifier("stems.resume")
            }
        }
    }

    private func failureDetail(_ job: StemSeparator.Job, _ failure: StemSeparationFailure) -> String? {
        if failure == .model, StemsModelStore.shared.state == .failed(.unavailable) { return StemsCopy.text("The separation model can't be downloaded yet. The song waits in Recent.") }
        return StemErrorCard.detail(failure)
    }

    private func failureAction(_ failure: StemSeparationFailure) -> (() -> Void)? {
        let separator = self.separator
        switch failure {
        case .memory, .stopped:
            return { separator.retry() }
        case .model:
            return { StemsModelStore.shared.remove(); StemsModelStore.shared.download() }
        default:
            return nil
        }
    }

    private var backgroundNote: some View {
        Text(verbatim: StemsCopy.text(separator.backgroundAccepted == true ? "You can leave La Grilla: iOS shows the progress and lets it finish."
                                      : "If you leave, iOS may pause the separation. It continues from the same place when you're back."))
            .font(.caption).foregroundStyle(Color.muted)
            .accessibilityIdentifier("stems.background-note")
    }

    @ViewBuilder private var bottomBar: some View {
        if let job = separator.job {
            if job.isRunning { runningBar }
            else if job.finishedIn != nil { doneBar(job.record) }
        }
    }

    private var runningBar: some View {
        HStack(spacing: 10) {
            Button { minimize() } label: { Text(verbatim: StemsCopy.text("Minimize")).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight) }
                .luzFloatingAction().accessibilityIdentifier("stems.minimize")
            Button { confirmStop = true } label: { Text(verbatim: StemsCopy.text("Stop")).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight) }
                .luzFloatingAction().accessibilityIdentifier("stems.cancel")
        }
        .padding(.horizontal, StudioMetrics.standard).padding(.bottom, 6)
    }

    private func doneBar(_ record: StemSetRecord) -> some View {
        VStack(spacing: 4) {
            Button { Task { await separator.openSong(record, session: session) } } label: {
                Text(verbatim: StemsCopy.text("Open the song")).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
            }
            .luzFloatingAction(prominent: true).accessibilityIdentifier("stems.open-song")
            HStack(spacing: 24) {
                Button(StemsCopy.text("Karaoke")) { openThen(record, .karaoke) }.frame(minHeight: 44).accessibilityIdentifier("stems.done.karaoke")
                Button(StemsCopy.text("Practice")) { openThen(record, .practicePlayer) }.frame(minHeight: 44).accessibilityIdentifier("stems.done.practice")
            }
            .font(.callout.weight(.semibold)).foregroundStyle(Color.mint).buttonStyle(StudioQuietButtonStyle(plate: false))
        }
        .padding(.horizontal, StudioMetrics.standard).padding(.bottom, 6)
    }

    private func openThen(_ record: StemSetRecord, _ sheet: Session.Sheet) {
        Task {
            await separator.openSong(record, session: session)
            if StemLibrary.hasStems(session.project) { session.presentEditor(sheet) }
        }
    }

    private func minimize() {
        separator.minimized = true
        separator.askForNotificationsOnce()
        session.sheet = nil
    }
}

/// The 6 pt bar and the big percent (`stems.progress`, value "42 percent, about a minute left").
private struct StemProgressBar: View {
    let title: String
    let percent: Int
    let remaining: Int?
    let reduceMotion: Bool
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(verbatim: StemsCopy.format("%@%%", String(percent))).font(.title2.monospacedDigit().weight(.semibold)).foregroundStyle(Color.studioText)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.raised)
                    Capsule().fill(Color.mint).frame(width: geometry.size.width * CGFloat(percent) / 100)
                }
            }
            .frame(height: 6)
            .animation(reduceMotion ? nil : .linear(duration: 0.2), value: percent)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: StemsCopy.format("Separating “%@”", title)))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityIdentifier("stems.progress")
    }
    private var value: String {
        if let remaining { return StemsCopy.format("%@ percent, about %@ left", String(percent), StemsText.duration(Double(remaining))) }
        return StemsCopy.format("%@ percent", String(percent))
    }
}

/// Reading, separating (chunk N of M), saving, finding tempo/key/chords.
private struct StemSteps: View {
    let job: StemSeparator.Job
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            step(StemsCopy.text("Reading the song"), state: readingState)
            step(StemsCopy.format("Separating · chunk %@ of %@", String(min(job.total, job.done + (job.isRunning ? 1 : 0))), String(job.total)), state: separatingState)
            step(StemsCopy.text("Saving the tracks"), state: savingState)
            if job.detect.any { step(StemsCopy.text("Finding tempo, key and chords"), state: analysingState) }
        }
    }
    enum Mark { case waiting, running, done }
    private var finished: Bool { job.finishedIn != nil }
    private var readingState: Mark {
        if finished || job.progress.phase != .reading { return .done }
        return job.isRunning ? .running : .waiting
    }
    private var separatingState: Mark {
        if finished || job.progress.phase == .saving || job.analysing { return .done }
        return job.progress.phase == .separating ? .running : .waiting
    }
    private var savingState: Mark {
        if finished || job.analysing { return .done }
        return job.progress.phase == .saving ? .running : .waiting
    }
    private var analysingState: Mark {
        if finished { return .done }
        return job.analysing ? .running : .waiting
    }

    private func step(_ text: String, state: Mark) -> some View {
        HStack(spacing: 10) {
            Image(systemName: state == .done ? "checkmark.circle.fill" : state == .running ? "circle.dotted" : "circle")
                .foregroundStyle(state == .waiting ? Color.outline : Color.mint)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            Text(verbatim: text).font(.callout).foregroundStyle(state == .waiting ? Color.muted : Color.studioText)
        }
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The studio banners

/// 61 · The minimized separation's banner in the studio (design §1.5, `studio.stems-progress`): "Separating “Song” ·
/// 42% · ~1 min" [Open], then "Stems for “Song” are ready"; and the first-open banner of a stems song (`stems.welcome`).
struct StemsProgressNotice: View {
    let session: Session
    @State private var separator = StemSeparator.shared

    var body: some View {
        VStack(spacing: 6) {
            if separator.minimized, let job = separator.job, job.isRunning || job.finishedIn != nil { progressBanner(job) }
            if StemsWelcome.pending(session.project.id), StemLibrary.hasStems(session.project) { welcome }
        }
        .padding(.horizontal, 8)
    }

    private func progressBanner(_ job: StemSeparator.Job) -> some View {
        StemBanner(text: bannerText(job), identifier: "studio.stems-progress",
                   actions: [(StemsCopy.text("Open"), "studio.stems-progress.open", { separator.minimized = true; session.presentEditor(.stems) })])
    }

    private func bannerText(_ job: StemSeparator.Job) -> String {
        if job.finishedIn != nil { return StemsCopy.format("Stems for “%@” are ready", job.record.title) }
        let percent = String(job.percent)
        if let seconds = separator.remainingSeconds { return StemsCopy.format("Separating “%@” · %@%% · ~%@", job.record.title, percent, StemsText.duration(Double(seconds))) }
        return StemsCopy.format("Separating “%@” · %@%%", job.record.title, percent)
    }

    private var welcome: some View {
        let id = session.project.id
        return StemBanner(text: StemsCopy.text("These are the song's stems. In Stems you can mute the vocals, slow down or find the chords."), identifier: "stems.welcome",
                          actions: [(StemsCopy.text("Stems"), "stems.welcome.open", { StemsWelcome.dismiss(id); session.presentEditor(.stemMix) }),
                                    (StemsCopy.text("Got it"), "stems.welcome.dismiss", { StemsWelcome.dismiss(id) })])
    }
}

/// A matte banner with its own buttons, each reachable by its identifier (`LuzNotice` combines its children).
struct StemBanner: View {
    let text: String
    let identifier: String
    let actions: [(String, String, () -> Void)]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "waveform").foregroundStyle(Color.mint).accessibilityHidden(true)
            Text(verbatim: text).font(.callout).foregroundStyle(Color.studioText).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button(action.0, action: action.2)
                    .font(StudioTypography.action).foregroundStyle(Color.mint).frame(minHeight: 44)
                    .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier(action.1)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay(alignment: .leading) { Capsule().fill(Color.mint).frame(width: 3).padding(.vertical, 8) }
        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.7), lineWidth: 0.75) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}
