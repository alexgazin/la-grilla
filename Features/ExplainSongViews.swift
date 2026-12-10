import SwiftUI
import MusicDomain

/// 57 · Explain my song: a summary, each part, the moments worth hearing and what to try. The
/// rules on this iPhone explain it at once; Claude adds detail on request. Moments select their
/// part; each suggestion can be heard and applied (one Undo).
struct ExplainSongView: View {
    @Bindable var session: Session
    @State private var level: ExplainLevel = .musician
    @State private var plan: ExplainPlan?
    /// Where the plan came from: the cost line ("On this iPhone · free" or Claude's).
    @State private var cost = ""
    @State private var repairs: [String] = []
    @State private var fromClaude = false
    /// Suggestions already applied (so one can't be applied twice).
    @State private var applied: Set<Int> = []
    @State private var request = AIRequest()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    StudioSegments(title: "Level", selection: $level, options: [(ExplainLevel.simple, "In plain words"), (ExplainLevel.musician, "For musicians")], identifier: "explain.level")
                    if fromClaude {
                        // While Claude works again (or failed), the status card below has the way out.
                        if !request.isWorking && !request.isFailed {
                            AIAgainRow(again: { askClaude() }, offline: { request.reset(); explainHere() })
                        }
                    } else {
                        AIRunControls(request: request, prefix: "explain", claudeTitle: "More detail (Claude)", claudeProfile: ExplainTask.profile, claude: { askClaude() })
                    }
                    WordsStatusCard(request: request, offline: { request.cancel(); explainHere() })
                    if let explanation { content(explanation) }
                }.padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            .navigationTitle("Explain my song").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("explain.done") } }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request, offline: { explainHere() })
        .onAppear { if plan == nil { explainHere() } }
        // The level always applies: Claude's answer was for the other level, so the explanation
        // on this iPhone takes its place (asking Claude again uses the new level).
        .onChange(of: level) { _, _ in request.cancel(); session.endHarmonyPreview(); explainHere() }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    /// The plan checked against the song as it is now (suggestions are rebuilt after every edit).
    private var explanation: SongExplanation? {
        guard let plan else { return nil }
        return (try? SongExplainer.explanation(plan, project: session.project))?.0
    }

    @ViewBuilder private func content(_ explanation: SongExplanation) -> some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(text: "In one line")
            Text(verbatim: explanation.summary).font(.subheadline).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("explain.summary")
        }
        if !explanation.parts.isEmpty {
            SmallHeading(text: "Parts")
            ForEach(explanation.parts) { part in partCard(part) }
        }
        if !explanation.moments.isEmpty {
            SmallHeading(text: "Moments")
            ForEach(Array(explanation.moments.enumerated()), id: \.offset) { index, moment in momentRow(moment, index: index) }
        }
        if !explanation.suggestions.isEmpty {
            SmallHeading(text: "What to try")
            ForEach(explanation.suggestions) { suggestion in suggestionRow(suggestion) }
        }
        WordsRepairs(repairs: repairs)
        WordsCostLine(text: cost)
    }

    private func partCard(_ part: SongExplanation.Part) -> some View {
        Button { if session.project.sections.indices.contains(part.id) { session.select(session.project.sections[part.id]) } } label: {
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                Text(verbatim: part.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                Text(verbatim: part.text).font(.footnote).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
            }
            .padding(StudioMetrics.compact).frame(maxWidth: .infinity, alignment: .leading).modifier(StudioSurface())
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card)).accessibilityIdentifier("explain.part.\(part.id)")
    }

    private func momentRow(_ moment: SongExplanation.Moment, index: Int) -> some View {
        Button { if session.project.sections.indices.contains(moment.part) { session.select(session.project.sections[moment.part]) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: String(format: "%02d", moment.bar)).font(.caption.monospacedDigit().weight(.bold)).foregroundStyle(Color.mint)
                Text(verbatim: moment.text).font(.footnote).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }.frame(minHeight: 44)
        }
        .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("explain.item.\(index)")
    }

    private func suggestionRow(_ suggestion: SongExplanation.Suggestion) -> some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Text(verbatim: suggestion.text).font(.footnote).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: suggestion.row).font(.caption).foregroundStyle(Color.muted)
            HStack(spacing: StudioMetrics.tight) {
                WordsListenButton(session: session, identifier: "explain.listen.\(suggestion.id)") {
                    WordsTools.listen(suggestion.candidate, bar: barOf(suggestion.action), session: session)
                }
                Spacer()
                Button { apply(suggestion) } label: {
                    Label(applied.contains(suggestion.id) ? "Applied" : "Apply", systemImage: "checkmark").font(.footnote.weight(.semibold)).frame(minHeight: StudioMetrics.hitTarget)
                }.disabled(applied.contains(suggestion.id)).accessibilityIdentifier("explain.apply.\(suggestion.id)")
            }
        }
        .padding(StudioMetrics.compact).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StudioSurface()).accessibilityElement(children: .contain).accessibilityIdentifier("explain.try.\(suggestion.id)")
    }

    // MARK: Actions

    private func barOf(_ action: SongAction) -> Int? {
        if action.part > 0, session.project.sections.indices.contains(action.part - 1) { return session.project.sections[action.part - 1].start / barTicks }
        return action.fromBar > 0 ? action.fromBar - 1 : nil
    }

    private func explainHere() {
        plan = SongExplainer.offline(session.project, level: level)
        cost = AIPreviewModel.cost(.offline, usage: nil); repairs = []; fromClaude = false
    }

    private func askClaude() {
        let snapshot = session.project, chosen = level
        let style = StyleMemoryStore.shared.summaryForRequests, language = ClaudeRunner.language
        let ask = request
        ask.variation += fromClaude ? 1 : 0
        request.start {
            let input = ExplainTask.Input(project: snapshot, level: chosen, language: language, style: style, variation: ask.variation)
            let outcome = try await ClaudeRunner.run(ExplainTask.self, input: input, settings: ClaudeSettings.load())
            // Keep the plan; it is checked again against the song as it is when shown.
            plan = ExplainPlan(summary: outcome.result.output.summary,
                               parts: outcome.result.output.parts.map { ExplainPlan.Part(part: $0.id + 1, text: $0.text) },
                               moments: outcome.result.output.moments.map { ExplainPlan.Moment(bar: $0.bar, text: $0.text) },
                               suggestions: outcome.result.output.suggestions.map { ExplainPlan.Suggestion(text: $0.text, action: $0.action) })
            repairs = outcome.result.repairs
            cost = AIPreviewModel.cost(outcome.source, usage: outcome.usage)
            fromClaude = true
            return AIPreviewModel(title: "", explanation: "", costLine: cost, repairs: repairs, variants: [], baseRevision: snapshot.revision)
        }
    }

    private func apply(_ suggestion: SongExplanation.Suggestion) {
        session.endHarmonyPreview()
        let skipped = session.applyActions([suggestion.action], toast: suggestion.row)
        if !skipped.isEmpty { session.message = skipped.joined(separator: "\n") }
        if fromClaude { applied.insert(suggestion.id) } else { explainHere() }
    }

    private func close() { request.cancel(); session.endHarmonyPreview(); session.sheet = nil }
}
