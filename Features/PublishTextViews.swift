import SwiftUI
import UIKit
import MusicDomain

/// 57 · Words for sharing: title ideas, a description and hashtags, from the song's style, key
/// and mood on this iPhone, or from Claude (lyrics only when ticked). Copy any part; Save keeps
/// them with the song (and can rename it) as one Undo.
struct PublishTextView: View {
    @Bindable var session: Session
    /// Hands the finished text to the share sheet (set by the caller), when given.
    var share: ((String) -> Void)? = nil
    @State private var titles: [String] = []
    @State private var title = 0
    @State private var description = ""
    @State private var hashtags: [String] = []
    @State private var tagsOn: Set<String> = []
    @State private var rename = false
    @State private var useLyrics = false
    @State private var cost = ""
    @State private var repairs: [String] = []
    @State private var language = ClaudeRunner.language
    @State private var request = AIRequest()
    /// Shown under the copy buttons for a moment (the studio's toast sits behind this sheet).
    @State private var copied = false

    private var hasLyrics: Bool { session.project.sections.contains { !($0.lyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private var chosenTitle: String? { titles.indices.contains(title) ? titles[title] : nil }
    private var chosenTags: [String] { hashtags.filter { tagsOn.contains($0) } }
    private var shareText: String { PublishWords.shareText(title: chosenTitle, description: description, hashtags: chosenTags) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    claudeSection
                    WordsStatusCard(request: request, offline: { request.cancel(); writeHere() })
                    titleSection
                    descriptionSection
                    tagSection
                    WordsRepairs(repairs: repairs)
                    WordsCostLine(text: cost)
                    shareRow
                    saveSection
                }.padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            .overlay(alignment: .top) { if copied { copiedBadge } }
            .navigationTitle("Words for sharing").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("publish.done") } }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request, offline: { writeHere() })
        .onAppear { if titles.isEmpty { load() } }
        .onDisappear { request.cancel() }
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            sectionHeading("Title", copy: "Copy title", id: "publish.copy.title") { chosenTitle ?? "" }
            ChipFlow {
                ForEach(Array(titles.enumerated()), id: \.offset) { index, item in
                    WordsChip(verbatim: item, selected: index == title, identifier: "publish.title.\(index)") { title = index }
                }
            }
        }
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            sectionHeading("Description", copy: "Copy description", id: "publish.copy.description") { description }
            TextEditor(text: $description).font(.callout).frame(minHeight: 96).scrollContentBackground(.hidden)
                .padding(StudioMetrics.tight).background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                .onChange(of: description) { _, value in if value.count > 500 { description = String(value.prefix(500)) } }
                .accessibilityIdentifier("publish.description")
        }
    }

    private var tagSection: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            sectionHeading("Hashtags", copy: "Copy hashtags", id: "publish.copy.tags") { chosenTags.joined(separator: " ") }
            ChipFlow {
                ForEach(Array(hashtags.enumerated()), id: \.offset) { index, tag in
                    WordsChip(verbatim: tag, selected: tagsOn.contains(tag), identifier: "publish.tag.\(index)") {
                        if tagsOn.contains(tag) { tagsOn.remove(tag) } else { tagsOn.insert(tag) }
                    }
                }
            }
        }
    }

    /// A section heading with its own Copy button, so each part is copied where it is.
    private func sectionHeading(_ heading: LocalizedStringKey, copy label: LocalizedStringKey, id: String, text: @escaping () -> String) -> some View {
        HStack {
            SmallHeading(text: heading)
            Spacer(minLength: StudioMetrics.tight)
            IconButton(symbol: "doc.on.doc", label: label, color: .mint) { copy(text()) }
                .accessibilityIdentifier(id)
        }
    }

    private var shareRow: some View {
        HStack(spacing: StudioMetrics.tight) {
            Button { copy(shareText) } label: { Label("Copy all", systemImage: "doc.on.doc") }
                .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("publish.copy")
            if let share {
                Button { share(shareText) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                    .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("publish.send")
            } else {
                ShareLink(item: shareText) { Label("Share…", systemImage: "square.and.arrow.up") }
                    .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("publish.send")
            }
        }
    }

    /// Shown on top of the sheet for two seconds, wherever the Copy button was.
    private var copiedBadge: some View {
        Label("Copied", systemImage: "checkmark.circle").font(.caption.weight(.semibold)).foregroundStyle(Color.mint)
            .padding(.horizontal, StudioMetrics.standard).frame(minHeight: StudioMetrics.hitTarget)
            .background(Color.raised, in: Capsule())
            .padding(.top, StudioMetrics.tight)
            .transition(.opacity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("publish.copied")
    }

    private var saveSection: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Toggle("Use as song title", isOn: $rename).tint(.mint).frame(minHeight: StudioMetrics.hitTarget)
                .disabled(chosenTitle == nil).accessibilityIdentifier("publish.rename")
            Button { save() } label: { Label("Save with the song", systemImage: "checkmark") }
                .buttonStyle(StudioActionStyle()).accessibilityIdentifier("publish.save")
        }
    }

    /// The request on top: Claude's ideas (with or without the lyrics) over the words made here.
    private var claudeSection: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            if hasLyrics {
                Toggle("Use the lyrics", isOn: $useLyrics).tint(.mint).frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("publish.lyrics")
            }
            AIRunControls(request: request, prefix: "publish", claudeTitle: "Ideas from Claude", claudeProfile: PublishTask.profile,
                          claudeNote: LocalizedStringKey(useLyrics && hasLyrics ? "Claude gets the song's style and its lyrics." : "Claude gets the song's style, never its lyrics."),
                          claude: { askClaude() })
        }
    }

    // MARK: Actions

    private func load() {
        if let saved = session.project.publishing {
            language = saved.language
            description = saved.description; hashtags = saved.hashtags; tagsOn = Set(saved.hashtags)
            titles = [session.project.name] + PublishWords.offline(session.project, language: language).titles
            title = 0; cost = ""; repairs = []
        } else { writeHere() }
    }

    private func writeHere() {
        let (result, fixes) = PublishWords.result(PublishWords.offline(session.project, language: language), project: session.project, language: language)
        show(result, repairs: fixes, cost: AIPreviewModel.cost(.offline, usage: nil))
    }

    private func show(_ result: PublishWords.Result, repairs: [String], cost: String) {
        titles = result.titles; title = 0; description = result.description; hashtags = result.hashtags; tagsOn = Set(result.hashtags)
        language = result.language; self.repairs = repairs; self.cost = cost
    }

    private func askClaude() {
        let input = PublishTask.Input(project: session.project, language: ClaudeRunner.language, style: StyleMemoryStore.shared.summaryForRequests, variation: request.variation)
        let lyrics = useLyrics && hasLyrics
        let ask = request
        request.start {
            var asked = input
            asked.variation = ask.variation
            let outcome: ClaudeOutcome<PublishWords.Result>
            if lyrics { outcome = try await ClaudeRunner.run(PublishLyricsTask.self, input: asked, settings: ClaudeSettings.load()) }
            else { outcome = try await ClaudeRunner.run(PublishTask.self, input: asked, settings: ClaudeSettings.load()) }
            let cost = AIPreviewModel.cost(outcome.source, usage: outcome.usage)
            show(outcome.result.output, repairs: outcome.result.repairs, cost: cost)
            ask.variation += 1
            return AIPreviewModel(title: "", explanation: "", costLine: cost, repairs: outcome.result.repairs, variants: [], baseRevision: asked.project.revision)
        }
    }

    private func copy(_ text: String) {
        guard !text.isEmpty else { return }
        // The confirmation first: writing to the pasteboard can stall for a moment.
        copied = true
        Luz.Haptics.success()
        Task { @MainActor in
            await Task.yield()
            UIPasteboard.general.string = text
            try? await Task.sleep(for: .seconds(2.5))
            copied = false
        }
    }

    private func save() {
        do {
            let candidate = try PublishWords.apply(description: description, hashtags: chosenTags, language: language, title: rename ? chosenTitle : nil, to: session.project)
            if session.applyAI(candidate, base: session.project.revision, toast: NSLocalizedString("Words saved with the song", comment: "Share words")) { session.sheet = nil }
        } catch { session.message = error.localizedDescription }
    }

    private func close() { request.cancel(); session.sheet = nil }
}
