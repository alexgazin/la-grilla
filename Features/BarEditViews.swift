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
    @FocusState private var focused: Bool

    static let hints = ["darker", "brighter", "more tension", "sparser drums", "busier hats", "fill at the end", "jazzier chords"]

    private var title: String {
        bars.count == 1 ? String(format: NSLocalizedString("Change bar %d", comment: "Bar edit"), bars.lowerBound + 1)
            : String(format: NSLocalizedString("Change bars %d–%d", comment: "Bar edit"), bars.lowerBound + 1, bars.upperBound + 1)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    scopeLine
                    field
                    WordsChipRow(phrases: Self.hints, prefix: "edit.hint") { phrase in text = phrase; note = nil; choices = nil }
                    if let choices { choiceList(choices) }
                    if let note { Text(verbatim: note).font(.footnote).foregroundStyle(Color.muted).accessibilityIdentifier("edit.note") }
                    if request.phase == .idle { makeButton }
                    AIResultPanel(session: session, request: request, offline: { runOffline() }, apply: { apply($0) })
                    Text("Nothing changes until you apply. One Undo brings it back.").font(.caption).foregroundStyle(Color.muted)
                }.padding(18)
            }
            .background(Color.ink)
            .navigationTitle(Text(verbatim: title)).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("edit.done") } }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request)
        .onAppear { selectPart() }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    private var scopeLine: some View {
        let parts = session.project.sections.filter { section in
            let first = section.start / barTicks, last = (section.start + section.length) / barTicks - 1
            return first <= bars.upperBound && last >= bars.lowerBound
        }
        let range = bars.count == 1 ? String(format: NSLocalizedString("Bar %d", comment: "Bar selection"), bars.lowerBound + 1)
            : String(format: NSLocalizedString("Bars %d–%d", comment: "Bar selection"), bars.lowerBound + 1, bars.upperBound + 1)
        return HStack(spacing: 8) {
            Image(systemName: "rectangle.dashed").foregroundStyle(Color.mint).accessibilityHidden(true)
            Text(verbatim: ([range] + parts.map(\.name)).joined(separator: " · ")).font(.system(.footnote, design: .monospaced, weight: .semibold))
                .foregroundStyle(Color.mint)
        }.accessibilityElement(children: .combine).accessibilityIdentifier("edit.scope")
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmallHeading(text: "What should change in these bars?")
            TextField("darker, sparser drums, fill at the end…", text: $text, axis: .vertical)
                .lineLimit(1...3).focused($focused).submitLabel(.go).onSubmit { make() }
                .padding(12).background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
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

    private var makeButton: some View {
        Button { make() } label: { Label("Make", systemImage: "wand.and.stars").frame(maxWidth: .infinity, minHeight: 44) }
            .buttonStyle(StudioActionStyle()).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("edit.make")
    }

    private func choiceList(_ plan: SongEditPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Not sure what to change. Pick one:").font(.footnote.weight(.semibold))
            ForEach(Array(plan.choices.enumerated()), id: \.offset) { index, choice in
                Button { choose(index, in: plan) } label: {
                    Text(verbatim: choice.label).font(.footnote).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal, 12)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                }.buttonStyle(.plain).accessibilityIdentifier("edit.choice.\(index)")
            }
        }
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
            if ask.variation == 0, case .ready(let candidate, let rows, let explanation) = local {
                return Self.model(candidate: candidate, rows: rows, explanation: explanation, cost: AIPreviewModel.cost(.offline, usage: nil), repairs: [], base: snapshot.revision)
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
        case .ready(let candidate, let rows, let explanation):
            request.show(Self.model(candidate: candidate, rows: rows, explanation: explanation, cost: AIPreviewModel.cost(.offline, usage: nil), repairs: [], base: plan.baseRevision))
        default:
            note = NSLocalizedString("Needs Claude, or pick a hint.", comment: "Bar edit")
        }
    }

    /// The words this iPhone maps to song actions (no Claude).
    private func runOffline() {
        let snapshot = session.project
        let input = BarEditTask.Input(project: snapshot, bars: bars, text: text, language: ClaudeRunner.language)
        do {
            guard let outcome = try ClaudeRunner.offline(BarEditTask.self, input: input) else {
                request.reset(); note = NSLocalizedString("Needs Claude, or pick a hint.", comment: "Bar edit"); return
            }
            request.show(Self.model(candidate: outcome.result.output.project, rows: outcome.result.output.rows, explanation: outcome.result.explanation,
                                    cost: AIPreviewModel.cost(.offline, usage: nil), repairs: outcome.result.repairs, base: snapshot.revision))
        } catch {
            request.reset(); note = error.localizedDescription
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
