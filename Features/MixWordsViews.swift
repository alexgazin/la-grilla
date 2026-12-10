import SwiftUI
import MusicDomain

/// 57 · Mixing in words: "drums softer, more space", "бас громче". The words this iPhone knows
/// become mix changes at once; anything else goes to Claude. Each change can be switched off;
/// Listen plays the result; Apply is one Undo through the mixer.
struct MixWordsView: View {
    @Bindable var session: Session
    @State private var text = ""
    @State private var actions: [SongAction] = []
    @State private var enabled: Set<Int> = []
    @State private var explanation = ""
    @State private var unknown: [String] = []
    @State private var repairs: [String] = []
    @State private var cost = ""
    @State private var request = AIRequest()
    /// Claude's price for words this iPhone doesn't know (nil when Claude isn't connected).
    @State private var claudeCost: String?
    @FocusState private var focused: Bool

    static let chips = ["drums softer", "bass louder", "chords left", "more space", "drier", "brighter", "warmer", "wider", "limiter on"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    field
                    WordsChipRow(phrases: Self.chips, prefix: "mixwords.chip") { phrase in
                        text = text.trimmingCharacters(in: .whitespaces).isEmpty ? phrase : text + ", " + phrase
                    }
                    AIRunControls(request: request, prefix: "mixwords", makeTitle: "Make", makeSymbol: "slider.horizontal.3", makeCost: makeCost,
                                  disabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, showsPreview: !actions.isEmpty, make: { make() })
                    WordsStatusCard(request: request, offline: { request.cancel(); understandHere(fallback: false) })
                    if !unknown.isEmpty { unknownNote }
                    if !actions.isEmpty { changes }
                    AIUndoNote()
                }.padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            .navigationTitle("Mix in words").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("mixwords.done") } }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request, offline: { _ = understandHere(fallback: false) })
        .onAppear { claudeCost = AICost.estimate(MixWordsTask.profile) }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(text: "What to change")
            TextField("drums softer, more space…", text: $text, axis: .vertical)
                .lineLimit(1...3).focused($focused).submitLabel(.go).onSubmit { make() }
                .padding(StudioMetrics.compact).background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                .onChange(of: text) { _, value in if value.count > 300 { text = String(value.prefix(300)) } }
                .accessibilityIdentifier("mixwords.say")
        }
    }

    /// The words this iPhone knows are free; anything else goes to Claude.
    private var makeCost: String {
        guard let claudeCost else { return AICost.free }
        return AICost.free + "\n" + String(format: NSLocalizedString("Otherwise: %@", comment: "AI cost"), claudeCost)
    }

    private var unknownNote: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.micro) {
            Text("Not understood. Try “drums softer”.").font(.footnote.weight(.semibold))
            ForEach(unknown, id: \.self) { phrase in Text(verbatim: "· " + phrase).font(.caption).foregroundStyle(Color.muted) }
        }.accessibilityIdentifier("mixwords.unknown")
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            if !explanation.isEmpty { Text(verbatim: explanation).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                Toggle(isOn: Binding(get: { enabled.contains(index) }, set: { on in if on { enabled.insert(index) } else { enabled.remove(index) }; session.endHarmonyPreview() })) {
                    Text(verbatim: action.describe(in: session.project)).font(.footnote)
                }
                .tint(.mint).frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("mixwords.change.\(index)")
            }
            WordsRepairs(repairs: repairs)
            WordsCostLine(text: cost)
            HStack(spacing: StudioMetrics.tight) {
                Button { listen() } label: {
                    Label(LocalizedStringKey(session.harmonyPreview ? "Stop" : "Listen"), systemImage: session.harmonyPreview ? "stop.fill" : "play.fill")
                }
                .buttonStyle(StudioActionStyle(prominent: false)).disabled(chosen.isEmpty).accessibilityIdentifier("mixwords.listen")
                Button { apply() } label: { Label("Apply", systemImage: "checkmark") }
                    .buttonStyle(StudioActionStyle()).disabled(chosen.isEmpty).accessibilityIdentifier("mixwords.apply")
            }
            HStack {
                if request.phase == .ready && !request.onDevice {
                    Button { request.retry(newVariation: true) } label: { Label("Try again", systemImage: "arrow.clockwise") }
                        .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.again")
                }
                Spacer(minLength: StudioMetrics.tight)
                Button("Discard") { discard() }.frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.discard")
            }
            .font(StudioTypography.action)
        }
        .padding(StudioMetrics.compact)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StudioSurface())
    }

    private var chosen: [SongAction] { actions.enumerated().filter { enabled.contains($0.offset) }.map(\.element) }
    private var candidate: Project { MixWords.candidate(chosen, project: session.project) }

    // MARK: Actions

    /// The words this iPhone knows first; Claude when none of them is a mix change.
    private func make() {
        focused = false
        session.endHarmonyPreview()
        if !understandHere(fallback: true) { askClaude() }
    }

    /// Returns false when nothing was understood (and `fallback` asks Claude next).
    @discardableResult
    private func understandHere(fallback: Bool) -> Bool {
        let parsed = MixWords.understand(text, project: session.project)
        guard !parsed.actions.isEmpty || !fallback else { return false }
        // The words were understood here: an earlier Claude answer (or its error) no longer applies.
        request.reset()
        show(parsed.actions, explanation: "", repairs: [], cost: AIPreviewModel.cost(.offline, usage: nil))
        unknown = parsed.unknown
        return true
    }

    private func show(_ list: [SongAction], explanation: String, repairs: [String], cost: String) {
        actions = list; enabled = Set(list.indices); self.explanation = explanation; self.repairs = repairs; self.cost = cost; unknown = []
    }

    private func askClaude() {
        let snapshot = session.project, words = text, language = ClaudeRunner.language
        let ask = request
        request.start {
            let input = MixWordsTask.Input(text: words, project: snapshot, language: language, variation: ask.variation)
            let outcome = try await ClaudeRunner.run(MixWordsTask.self, input: input, settings: ClaudeSettings.load())
            let cost = AIPreviewModel.cost(outcome.source, usage: outcome.usage)
            show(outcome.result.output.actions, explanation: outcome.result.explanation, repairs: outcome.result.repairs, cost: cost)
            return AIPreviewModel(title: "", explanation: outcome.result.explanation, costLine: cost, repairs: outcome.result.repairs, variants: [], baseRevision: snapshot.revision)
        }
    }

    private func listen() {
        if session.harmonyPreview { session.endHarmonyPreview() } else { WordsTools.listen(candidate, session: session) }
    }

    private func discard() {
        session.endHarmonyPreview()
        actions = []; enabled = []; unknown = []
        request.reset()
    }

    private func apply() {
        let list = chosen
        guard !list.isEmpty else { return }
        session.endHarmonyPreview()
        let skipped = session.applyActions(list, toast: NSLocalizedString("Mix changed", comment: "Mix words"))
        if !skipped.isEmpty { session.message = skipped.joined(separator: "\n") }
        actions = []; enabled = []; request.reset()
    }

    private func close() { request.cancel(); session.endHarmonyPreview(); session.sheet = nil }
}
