import SwiftUI
import MusicDomain

/// 57 · The arrangement doctor's findings: an energy curve, findings with fixes to tick, Listen
/// per fix, "Apply selected" as one Undo, and Claude's second opinion. Used by ArrangementDoctorView.
struct DoctorPanel: View {
    @Bindable var session: Session
    @State private var energy: [Int] = []
    @State private var findings: [FormAnalysis.Finding] = []
    @State private var verdict = ""
    @State private var selected: Set<String> = []
    @State private var fromClaude = false
    @State private var cost = ""
    @State private var repairs: [String] = []
    @State private var revision = -1
    @State private var request = AIRequest()

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.compact) {
            source
            if !energy.isEmpty { DoctorEnergyCurve(levels: energy, names: session.project.sections.map(\.name)) }
            if !verdict.isEmpty { Text(verbatim: verdict).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("doctor.verdict") }
            if findings.isEmpty {
                Label("Nothing stands out. Nice.", systemImage: "checkmark.seal").font(.callout).foregroundStyle(Color.mint).padding(.vertical, StudioMetrics.compact)
                    .accessibilityIdentifier("doctor.clean")
            }
            ForEach(Array(findings.enumerated()), id: \.element.id) { index, finding in
                DoctorFindingRow(session: session, finding: finding, index: index, checked: binding(finding.id), go: { go(to: finding.bar) })
            }
            if !selectedActions.isEmpty {
                Button { applySelected() } label: {
                    Label(String(format: NSLocalizedString("Apply %d selected", comment: "Song check"), selected.count), systemImage: "checkmark")
                }.buttonStyle(StudioActionStyle()).accessibilityIdentifier("doctor.apply")
            }
            if !fromClaude { WordsCostLine(text: AICost.free) }
        }
        .aiConsent(request, offline: { refresh(force: true) })
        .onAppear { refresh(force: false) }
        .onChange(of: session.project.revision) { _, _ in if !fromClaude { refresh(force: false) } else { selected = [] } }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    /// Who checked the song and at what cost: the rules on this iPhone (with Claude's second
    /// opinion a tap away), or Claude (with another answer, or back to the rules).
    @ViewBuilder private var source: some View {
        if fromClaude {
            // While Claude works again (or failed), the status card below has the way out.
            if !request.isWorking && !request.isFailed {
                VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                    AIAgainRow(again: { request.retry(newVariation: true) }, offline: { request.reset(); refresh(force: true) })
                    WordsRepairs(repairs: repairs)
                    WordsCostLine(text: cost)
                }
            }
        } else {
            AIRunControls(request: request, prefix: "doctor", claudeTitle: "Second opinion (Claude)", claudeProfile: DoctorTask.profile, claude: { askClaude() })
        }
        WordsStatusCard(request: request, offline: { request.cancel(); refresh(force: true) })
    }

    private var selectedActions: [SongAction] {
        findings.filter { selected.contains($0.id) }.flatMap(\.actions)
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { on in if on { selected.insert(id) } else { selected.remove(id) } })
    }

    private func refresh(force: Bool) {
        guard force || revision != session.project.revision || fromClaude else { return }
        let report = FormAnalysis.analyze(session.project)
        energy = report.energy; findings = report.findings; verdict = ""
        selected = selected.intersection(report.findings.map(\.id))
        revision = session.project.revision; fromClaude = false; repairs = []
    }

    private func askClaude() {
        if fromClaude { refresh(force: true); return }
        let snapshot = session.project
        let style = StyleMemoryStore.shared.summaryForRequests, language = ClaudeRunner.language
        let ask = request
        request.start {
            let input = DoctorTask.Input(project: snapshot, language: language, style: style, variation: ask.variation)
            let outcome = try await ClaudeRunner.run(DoctorTask.self, input: input, settings: ClaudeSettings.load())
            energy = outcome.result.output.energy; findings = outcome.result.output.findings; verdict = outcome.result.output.verdict
            repairs = outcome.result.repairs; cost = AIPreviewModel.cost(outcome.source, usage: outcome.usage)
            selected = []; fromClaude = true
            return AIPreviewModel(title: "", explanation: verdict, costLine: cost, repairs: repairs, variants: [], baseRevision: snapshot.revision)
        }
    }

    private func applySelected() {
        let actions = selectedActions
        guard !actions.isEmpty else { return }
        session.endHarmonyPreview()
        let skipped = session.applyActions(actions, toast: String(format: NSLocalizedString("%d fixes applied", comment: "Song check"), selected.count))
        if !skipped.isEmpty { session.message = skipped.joined(separator: "\n") }
        selected = []
        if fromClaude { refresh(force: true) }
    }

    private func go(to bar: Int) {
        let tick = (bar - 1) * barTicks
        if let section = session.project.sections.first(where: { $0.start <= tick && tick < $0.start + $0.length }) { session.select(section) }
        session.sheet = nil; session.tab = 0
    }
}

/// Energy per part as small bars (1–5), with the part names.
struct DoctorEnergyCurve: View {
    let levels: [Int]
    let names: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmallHeading(text: "Energy")
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.mint.opacity(0.35 + 0.13 * Double(level))).frame(height: CGFloat(8 + level * 9))
                        Text(verbatim: index < names.count ? names[index] : "").font(.caption2).foregroundStyle(Color.muted)
                            .lineLimit(2).multilineTextAlignment(.center)
                            .frame(minHeight: 28, alignment: .top)
                    }.frame(maxWidth: .infinity)
                }
            }.frame(minHeight: 72, alignment: .bottom)
        }
        .padding(12).modifier(StudioSurface())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Energy"))
        .accessibilityValue(Text(verbatim: zip(names, levels).map { "\($0.0) \($0.1)/5" }.joined(separator: ", ")))
        .accessibilityIdentifier("doctor.energy")
    }
}

/// One finding: severity, text (tap to go there), its fixes, a box to tick and Listen.
struct DoctorFindingRow: View {
    @Bindable var session: Session
    let finding: FormAnalysis.Finding
    let index: Int
    @Binding var checked: Bool
    let go: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                if !finding.actions.isEmpty {
                    Button { checked.toggle() } label: {
                        Image(systemName: checked ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(checked ? Color.mint : Color.muted).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain).accessibilityLabel(Text("Use this fix")).accessibilityAddTraits(checked ? .isSelected : []).accessibilityIdentifier("doctor.check.\(index)")
                } else {
                    Image(systemName: symbol).foregroundStyle(Color.drums).frame(width: 44, height: 44).accessibilityHidden(true)
                }
                Button(action: go) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(LocalizedStringKey(finding.severity.title)).font(.caption2.weight(.bold)).foregroundStyle(finding.severity == .important ? Color.drums : Color.muted)
                        Text(verbatim: finding.text).font(.callout).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("doctor.finding.\(index)")
            }
            ForEach(Array(finding.actions.enumerated()), id: \.offset) { number, action in
                Text(verbatim: String(format: NSLocalizedString("Fix: %@", comment: "Song check"), action.describe(in: session.project)))
                    .font(.caption).foregroundStyle(Color.muted).padding(.leading, 54).accessibilityIdentifier("doctor.fix.\(index).\(number)")
            }
            if !finding.actions.isEmpty {
                HStack {
                    Spacer()
                    WordsListenButton(session: session, identifier: "doctor.listen.\(index)") { listen() }
                }
            }
        }
        .padding(12).background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private var symbol: String {
        switch finding.kind {
        case "clash": "waveform.path.ecg"
        case "range": "arrow.up.and.down"
        case "silent": "speaker.slash"
        case "busy": "square.stack.3d.up.fill"
        default: "lightbulb"
        }
    }

    private func listen() {
        let candidate = MixWords.candidate(finding.actions, project: session.project)
        WordsTools.listen(candidate, bar: max(0, finding.bar - 1), session: session)
    }
}
