import SwiftUI
import MusicDomain

/// 61 · Importing a song for stems (BUILD61_DESIGN §1.1, §1.3, §1.12; group T owns this file).
extension Session {
    /// An audio or video file from Files, "Open in…" or the Share sheet (`LaGrillaApp.onOpenURL`): it waits in
    /// `pendingSongFile` and "Any song" opens on the "What should La Grilla do with “song.mp3”?" dialog. The open song
    /// is never touched (a separated song always becomes a new song).
    func openSongFile(_ url: URL) async {
        pendingSongFile = url
        presentEditor(.stems)
    }
}

/// "What should La Grilla do with “song.mp3”?" (design §1.3, from Share and "Open in…"): separate, practise without
/// separating, or cancel.
struct StemOpenInDialog: ViewModifier {
    @Binding var file: URL?
    let separate: (URL) -> Void
    let practice: (URL) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(Text(verbatim: StemsCopy.format("What should La Grilla do with “%@”?", file?.lastPathComponent ?? "")),
                                   isPresented: Binding(get: { file != nil }, set: { shown in if !shown { file = nil } }), titleVisibility: .visible) {
            Button(StemsCopy.text("Separate into stems")) { if let url = file { separate(url) }; file = nil }
                .accessibilityIdentifier("stems.open-in.separate")
            Button(StemsCopy.text("Practice without separating")) { if let url = file { practice(url) }; file = nil }
                .accessibilityIdentifier("stems.open-in.practice")
            Button(StemsCopy.text("Cancel"), role: .cancel) { file = nil }
        }
    }
}

/// "Take 0:00–4:16 ›" (design §1.3 item 3): a part as long as the project holds, moved along the song by its start.
/// The bar is functional drawing (where the part sits in the song); the start is a slider with the time in words.
struct StemRangePicker: View {
    let seconds: Double
    let bpm: Double?
    let apply: (StemRange) -> Void
    @State private var start: Double

    init(seconds: Double, bpm: Double?, range: StemRange, apply: @escaping (StemRange) -> Void) {
        self.seconds = seconds; self.bpm = bpm; self.apply = apply
        _start = State(initialValue: range.start)
    }

    private var range: StemRange { StemProject.range(startingAt: start, seconds: seconds, bpm: bpm) }
    private var latestStart: Double { max(0, seconds - StemProject.longestRange(bpm: bpm)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(verbatim: StemsText.clock(range.start) + "–" + StemsText.clock(range.end))
                .font(.title3.monospacedDigit().weight(.semibold)).foregroundStyle(Color.studioText)
            overview
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: StemsCopy.text("Start of the part")).font(.caption).foregroundStyle(Color.muted)
                Slider(value: Binding(get: { start }, set: { value in start = value.rounded() }), in: 0...max(1, latestStart), step: 1)
                    .disabled(latestStart <= 0)
                    .accessibilityValue(Text(verbatim: StemsText.clock(range.start)))
                    .accessibilityIdentifier("stems.range.start")
            }
            .tint(.mint)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.ink)
        .navigationTitle(StemsCopy.text("Choose a part"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            Button { apply(range) } label: {
                Text(verbatim: StemsCopy.text("Take this part")).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
            }
            .luzFloatingAction(prominent: true)
            .accessibilityIdentifier("stems.range.apply")
            .padding(.horizontal, StudioMetrics.standard).padding(.bottom, 6)
        }
    }

    /// The whole song with the part lit (functional drawing, not decoration).
    private var overview: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, total = max(1, seconds)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.raised)
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.mint.opacity(0.16))
                    .frame(width: width * CGFloat(range.duration / total))
                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.mint, lineWidth: 2) }
                    .offset(x: width * CGFloat(range.start / total))
            }
        }
        .frame(height: 72)
        .accessibilityHidden(true)
    }
}

/// Settings › Storage › "Song stems" (design §1.12, `settings.storage.stems`): each set with its size and age, swipe
/// to remove its stems (the original stays).
struct StemStorageView: View {
    @State private var separator = StemSeparator.shared

    var body: some View {
        List {
            SwiftUI.Section {
                ForEach(separator.records.filter { $0.state != .removed }) { record in
                    LabeledContent { Text(verbatim: StemsText.bytes(record.stemBytes)).monospacedDigit() } label: {
                        Text(verbatim: StemsCopy.format("%@ · %@ · %@", record.title, StemsText.bytes(record.stemBytes),
                                                        record.createdAt.formatted(.relative(presentation: .named))))
                    }
                    .frame(minHeight: 44)
                    .swipeActions {
                        Button(StemsCopy.text("Remove stems"), role: .destructive) { separator.removeStems(record) }
                    }
                }
            } footer: {
                Text(verbatim: StemsCopy.text("The original stays, so you can separate again. The project and your edits don't change."))
            }
        }
        .luzForm()
        .navigationTitle(StemsCopy.text("Song stems"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.storage.stems")
        .task { separator.refresh() }
    }
}

// MARK: - Export: rights and "Include stems" (design §1.11, manager decision D3)

/// Whether a portable copy carries the song's stems: off by default, switched in Export with a rights reminder.
enum StemExportChoice {
    static let key = "export.include-stems"
    static var includeStems: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// In Export: "This song contains audio from an imported recording…" (`export.rights-notice`) for audio and project
/// exports of a song with stems, and for a project copy the "Include stems" switch with its rights line.
struct StemExportSection: View {
    let session: Session
    let project: Bool
    let audio: Bool
    @AppStorage(StemExportChoice.key) private var includeStems = false

    private var hasStems: Bool { (session.project.audioAssets ?? []).contains { $0.origin == .stem } }

    var body: some View {
        if hasStems && (audio || project) {
            VStack(alignment: .leading, spacing: 10) {
                LuzNotice(kind: .info, symbol: "c.circle", text: StemsCopy.key("This song contains audio from an imported recording. Publish only if you have the rights."))
                    .accessibilityIdentifier("export.rights-notice")
                if project {
                    Toggle(StemsCopy.text("Include stems"), isOn: $includeStems).tint(.mint).frame(minHeight: 44)
                        .disabled(session.exportInProgress)
                        .accessibilityIdentifier("export.include-stems")
                    Text(verbatim: StemsCopy.text("Stems from your import go into the file. Share it only if you have the rights to the song."))
                        .font(.caption).foregroundStyle(Color.muted)
                }
            }
        }
    }
}

// MARK: - Settings › Storage (design §1.12, §7)

/// "Separation model" › the model's detail, "Song stems" › the list, and "Tell me when stems are ready".
struct StemStorageRows: View {
    @State private var separator = StemSeparator.shared
    @State private var model = StemsModelStore.shared
    @AppStorage(StemsNotify.key) private var notify = true

    var body: some View {
        NavigationLink { StemsModelDetailView() } label: {
            LabeledContent { Text(verbatim: StemsText.bytes(model.installedBytes)).monospacedDigit() } label: { Text(verbatim: StemsCopy.text("Separation model")) }
        }
        .accessibilityIdentifier("settings.storage.stems-model")
        NavigationLink { StemStorageView() } label: {
            LabeledContent { Text(verbatim: StemsText.bytes(separator.libraryBytes)).monospacedDigit() } label: { Text(verbatim: StemsCopy.text("Song stems")) }
        }
        .accessibilityIdentifier("settings.storage.stems")
        Toggle(StemsCopy.text("Tell me when stems are ready"), isOn: $notify)
            .tint(.mint)
            .accessibilityIdentifier("settings.notify.stems")
    }
}

/// Whether a finished separation posts "Stems for “Song” are ready" while La Grilla is in the background.
enum StemsNotify {
    static let key = "stems.notify"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}
