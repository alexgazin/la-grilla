import SwiftUI
import MusicDomain

/// 57 · Change selected bars in words: "darker", "sparser drums", "fill at the end". The parser on
/// this iPhone goes first (with the mood words); Claude only when it can't do the request. The
/// preview lists every change; Apply is one Undo.
struct BarEditView: View {
    @Bindable var session: Session
    /// Song bars from 0, inclusive (the Grid's bar selection).
    let bars: ClosedRange<Int>
    @State private var text = ""
    @State private var request = AIRequest()
    @State private var choices: SongEditPlan?
    @State private var note: String?
    /// Claude's price for words this iPhone doesn't know (nil when Claude isn't connected).
    @State private var claudeCost: String?
    @FocusState private var focused: Bool

    static let hints = ["darker", "brighter", "more tension", "sparser drums", "busier hats", "fill at the end", "jazzier chords"]

    private var title: String {
        bars.count == 1 ? String(format: NSLocalizedString("Change bar %d", comment: "Bar edit"), bars.lowerBound + 1)
            : String(format: NSLocalizedString("Change bars %d–%d", comment: "Bar edit"), bars.lowerBound + 1, bars.upperBound + 1)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    scopeLine
                    field
                    WordsChipRow(phrases: Self.hints, prefix: "edit.hint") { phrase in text = phrase; note = nil; choices = nil }
                    if let choices { choiceList(choices) }
                    if let note { Text(verbatim: note).font(.footnote).foregroundStyle(Color.muted).accessibilityIdentifier("edit.note") }
                    AIRunControls(request: request, prefix: "edit", makeTitle: "Make", makeSymbol: "wand.and.stars", makeCost: makeCost,
                                  disabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, make: { make() })
                    AIResultPanel(session: session, request: request, offline: { runOffline() }, apply: { variant in apply(variant) }, listen: listen)
                    AIUndoNote()
                }.padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            .navigationTitle(Text(verbatim: title)).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("edit.done") } }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request, offline: { runOffline() })
        .onAppear { selectPart(); claudeCost = AICost.estimate(BarEditTask.profile) }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    private var scopeLine: some View {
        let parts = session.project.sections.filter { section in
            let first = section.start / barTicks, last = (section.start + section.length) / barTicks - 1
            return first <= bars.upperBound && last >= bars.lowerBound
        }
        return AIScopeLine(text: ([MelodyWriting.title(bars)] + parts.map(\.name)).joined(separator: " · "))
            .accessibilityIdentifier("edit.scope")
    }

    /// The words this iPhone knows are free; anything else goes to Claude.
    private var makeCost: String {
        guard let claudeCost else { return AICost.free }
        return AICost.free + "\n" + String(format: NSLocalizedString("Otherwise: %@", comment: "AI cost"), claudeCost)
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(text: "What to change")
            TextField("darker, sparser drums, fill at the end…", text: $text, axis: .vertical)
                .lineLimit(1...3).focused($focused).submitLabel(.go).onSubmit { make() }
                .padding(StudioMetrics.compact).background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                .onChange(of: text) { _, value in
                    if value.count > 300 { text = String(value.prefix(300)) }
                    // New words: the preview (and "Try again") belong to the old ones.
                    if request.phase != .idle || request.preview != nil {
                        if session.harmonyPreview { session.endHarmonyPreview() }
                        request.reset()
                    }
                    choices = nil; note = nil
                }
                .accessibilityIdentifier("edit.field")
        }
    }

    private func choiceList(_ plan: SongEditPlan) -> some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Text("Not sure what to change. Pick one:").font(.subheadline.weight(.semibold))
            ForEach(Array(plan.choices.enumerated()), id: \.offset) { index, choice in
                Button { choose(index, in: plan) } label: {
                    Text(verbatim: choice.label).font(.footnote).multilineTextAlignment(.leading)
                        .padding(.horizontal, StudioMetrics.compact).padding(.vertical, StudioMetrics.tight)
                        .frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget, alignment: .leading)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                }.buttonStyle(.plain).accessibilityIdentifier("edit.choice.\(index)")
            }
        }
    }

    /// Listen loops the selected bars.
    private func listen(_ variant: AIVariant) {
        guard let candidate = variant.candidate else { return }
        GeneratorPreview.play(candidate, bars: bars, session: session)
    }

    // MARK: Actions

    private func selectPart() {
        let part = WordsTools.part(at: bars.lowerBound, in: session)
        if part.id != session.section.id { session.select(part) }
    }

    /// On this iPhone first; "Try again" (a new variation) and requests the parser can't do go to Claude.
    private func make() {
        focused = false
        let snapshot = session.project, words = text, scope = bars
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        choices = nil; note = nil
        request.variation = 0
        let local = BarEditPlanner.local(words, project: snapshot, bars: scope)
        if case .choose(let plan) = local { choices = plan; return }
        let style = StyleMemoryStore.shared.summaryForRequests, language = ClaudeRunner.language
        let ask = request
        request.start {
            if ask.variation == 0, case .ready(let candidate, let rows, let explanation, let repairs) = local {
                return Self.model(candidate: candidate, rows: rows, explanation: explanation, cost: AIPreviewModel.cost(.offline, usage: nil), repairs: repairs, base: snapshot.revision)
            }
            let input = BarEditTask.Input(project: snapshot, bars: scope, text: words, language: language, style: style, variation: ask.variation)
            let outcome = try await ClaudeRunner.run(BarEditTask.self, input: input, settings: ClaudeSettings.load())
            return Self.model(candidate: outcome.result.output.project, rows: outcome.result.output.rows, explanation: outcome.result.explanation,
                              cost: AIPreviewModel.cost(outcome.source, usage: outcome.usage), repairs: outcome.result.repairs, base: snapshot.revision)
        }
    }

    private func choose(_ index: Int, in plan: SongEditPlan) {
        choices = nil
        switch BarEditPlanner.finish(plan.choosing(index), project: session.project) {
        case .ready(let candidate, let rows, let explanation, let repairs):
            request.show(Self.model(candidate: candidate, rows: rows, explanation: explanation, cost: AIPreviewModel.cost(.offline, usage: nil), repairs: repairs, base: plan.baseRevision))
        default:
            note = NSLocalizedString("Needs Claude, or pick a hint.", comment: "Bar edit")
        }
    }

    /// The words this iPhone maps to song actions (no Claude). 65: the planner first (note edits,
    /// instruments, a key, drums left out), then the offline plan's words; when neither works the
    /// card stays (Retry asks Claude again) and the note says why.
    private func runOffline() {
        let snapshot = session.project
        switch BarEditPlanner.local(text, project: snapshot, bars: bars) {
        case .ready(let candidate, let rows, let explanation, let repairs):
            request.show(Self.model(candidate: candidate, rows: rows, explanation: explanation, cost: AIPreviewModel.cost(.offline, usage: nil), repairs: repairs, base: snapshot.revision))
            return
        case .choose(let plan):
            choices = plan
            return
        case .needsClaude(let reasons) where reasons.contains(BarEditPlanner.nothingChanges):
            note = NSLocalizedString("Nothing would change in these bars. Reword the request or ask Claude.", comment: "Bar edit")
            return
        case .needsClaude:
            break
        }
        let input = BarEditTask.Input(project: snapshot, bars: bars, text: text, language: ClaudeRunner.language)
        do {
            guard let outcome = try ClaudeRunner.offline(BarEditTask.self, input: input) else {
                note = NSLocalizedString("Needs Claude, or pick a hint.", comment: "Bar edit"); return
            }
            request.show(Self.model(candidate: outcome.result.output.project, rows: outcome.result.output.rows, explanation: outcome.result.explanation,
                                    cost: AIPreviewModel.cost(.offline, usage: nil), repairs: outcome.result.repairs, base: snapshot.revision))
        } catch {
            note = error.localizedDescription
        }
    }

    private static func model(candidate: Project, rows: [String], explanation: String, cost: String, repairs: [String], base: Int) -> AIPreviewModel {
        AIPreviewModel(title: NSLocalizedString("Change bars", comment: "Bar edit"), explanation: explanation, costLine: cost, repairs: repairs,
                       variants: [AIVariant(label: "A", candidate: candidate, rows: rows)], baseRevision: base)
    }

    private func apply(_ variant: AIVariant) -> Bool {
        guard let candidate = variant.candidate, let base = request.preview?.baseRevision else { return false }
        guard session.applyAI(candidate, base: base, toast: NSLocalizedString("Bars changed", comment: "Bar edit")) else { return false }
        session.sheet = nil
        return true
    }

    private func close() { request.cancel(); session.endHarmonyPreview(); session.sheet = nil }
}
