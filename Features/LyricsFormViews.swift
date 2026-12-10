import SwiftUI
import MusicDomain

/// 57 · Lyrics → song form: stanzas become parts (a repeated stanza is the chorus), bars come
/// from the syllables. On this iPhone first; Claude can suggest chords and the form. The words
/// are never rewritten. Apply is one Undo.
struct LyricsFormView: View {
    @Bindable var session: Session
    /// Lyrics to start with (from the Lyrics sheet); otherwise the song's own words.
    var initialText: String? = nil
    /// Closes when shown from another sheet; nil closes the studio sheet.
    var close: (() -> Void)? = nil
    @State private var text = ""
    @State private var mode: LyricsForm.Mode = .attach
    @State private var request = AIRequest()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    Text("Paste the lyrics, with an empty line between verses.").font(.caption).foregroundStyle(Color.muted)
                    TextEditor(text: $text).font(.body).frame(minHeight: request.phase == .ready ? 96 : 160).scrollContentBackground(.hidden)
                        .padding(StudioMetrics.tight).background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                        .onChange(of: text) { _, value in if value.count > 8000 { text = String(value.prefix(8000)) }; discard() }
                        .accessibilityIdentifier("lyricsform.text")
                    StudioSegments(title: "Parts", selection: $mode, options: [(LyricsForm.Mode.attach, "Attach to my parts"), (LyricsForm.Mode.replace, "Replace form")], identifier: "lyricsform.mode")
                        .onChange(of: mode) { _, _ in discard() }
                    Text(LocalizedStringKey(mode == .attach ? "Your parts and music stay; each part gets its words, and parts without chords get suggested ones." : "The parts are rebuilt from the lyrics: chords and the beat are rewritten. One Undo brings everything back."))
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    AIRunControls(request: request, prefix: "lyricsform", makeTitle: "Make the song form", makeSymbol: "rectangle.split.3x1",
                                  claudeTitle: "Form and chords with Claude", claudeProfile: LyricsFormTask.profile,
                                  claudeNote: "Claude reads the lyrics only after you allow it.", disabled: !hasLyrics, hidesMakeWithPreview: true,
                                  make: { makeOffline() }, claude: { askClaude() })
                    AIResultPanel(session: session, request: request, offline: { makeOffline() }, apply: { variant in apply(variant) },
                                  listen: { variant in listen(variant) })
                    AIUndoNote()
                }.padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            .navigationTitle("Song form from lyrics").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("lyricsform.done") } }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request, offline: { makeOffline() })
        .onAppear { load() }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    private var hasLyrics: Bool { !LyricsForm.lines(text).isEmpty }

    /// The words or the mode changed: the preview, and its audition, belong to the old ones.
    private func discard() {
        if request.preview != nil, session.harmonyPreview { session.endHarmonyPreview() }
        request.reset()
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let initialText, !initialText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = initialText }
        else { text = session.project.sections.compactMap { $0.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n") }
        let hasMusic = session.project.patterns.contains { !$0.chords.isEmpty || !$0.drums.isEmpty || !($0.notes ?? []).isEmpty }
        mode = hasMusic ? .attach : .replace
    }

    private func makeOffline() {
        let input = LyricsFormTask.Input(text: text, project: session.project, mode: mode, language: ClaudeRunner.language)
        request.start(onDevice: true) {
            guard let outcome = try ClaudeRunner.offline(LyricsFormTask.self, input: input) else {
                throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no lyrics", comment: "AI composer"))
            }
            return Self.model(outcome.result, cost: AIPreviewModel.cost(outcome.source, usage: outcome.usage), base: input.project.revision)
        }
    }

    private func askClaude() {
        let snapshot = session.project, words = text, form = mode
        let style = StyleMemoryStore.shared.summaryForRequests, language = ClaudeRunner.language
        let ask = request
        ask.variation = 0
        request.start {
            let input = LyricsFormTask.Input(text: words, project: snapshot, mode: form, language: language, style: style, variation: ask.variation)
            let outcome = try await ClaudeRunner.run(LyricsFormTask.self, input: input, settings: ClaudeSettings.load())
            return Self.model(outcome.result, cost: AIPreviewModel.cost(outcome.source, usage: outcome.usage), base: snapshot.revision)
        }
    }

    private static func model(_ result: ClaudeTaskResult<LyricsForm.Result>, cost: String, base: Int) -> AIPreviewModel {
        let rows = result.output.parts.map { part -> String in
            let first = part.firstLine.isEmpty ? NSLocalizedString("instrumental", comment: "Lyrics form") : "“" + String(part.firstLine.prefix(32)) + (part.firstLine.count > 32 ? "…”" : "”")
            var row = String(format: NSLocalizedString("%@ · %d bars · %@", comment: "Lyrics form"), part.name, part.bars, first)
            if !part.chords.isEmpty { row += " · " + part.chords }
            if part.repeats { row += " · ↻" }
            return row
        }
        return AIPreviewModel(title: NSLocalizedString("Song form from lyrics", comment: "Lyrics form"), explanation: result.explanation, costLine: cost, repairs: result.repairs,
                              variants: [AIVariant(label: "A", candidate: result.output.project, rows: rows)], baseRevision: base)
    }

    /// The form (words, and chords where parts had none) covers every part, so Listen plays the whole
    /// song Apply writes, not one part of it.
    private func listen(_ variant: AIVariant) {
        guard let candidate = variant.candidate, let first = candidate.sections.first else { return }
        session.previewAssistant(candidate, wholeSong: true, sectionID: first.id)
    }

    private func apply(_ variant: AIVariant) -> Bool {
        guard let candidate = variant.candidate, let base = request.preview?.baseRevision else { return false }
        guard session.applyAI(candidate, base: base, toast: NSLocalizedString("Song form from the lyrics", comment: "Lyrics form")) else { return false }
        if let first = session.project.sections.first { session.select(first) }
        // The form changed: close this sheet and the Lyrics sheet under it.
        request.cancel()
        close?()
        session.sheet = nil
        return true
    }

    private func dismiss() {
        request.cancel(); session.endHarmonyPreview()
        if let close { close() } else { session.sheet = nil }
    }
}
