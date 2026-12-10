import SwiftUI
import MusicDomain

/// 57 · The harmony teacher as its own sheet (the same panel is also inside the course).
struct TeacherView: View {
    @Bindable var session: Session

    var body: some View {
        NavigationStack {
            TeacherPanel(session: session)
                .navigationTitle("Harmony teacher").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { session.endHarmonyPreview(); session.sheet = nil }.accessibilityIdentifier("teacher.done")
                    }
                }
        }
        .modifier(SheetMessageAlert(session: session))
    }
}

/// 57 · Pick a level and a lesson (or the song's assignment), check the song: the rules are
/// checked on this iPhone and decide the verdict; Claude (or the rules, offline) adds praise,
/// notes per bar and up to three changes to hear and apply.
struct TeacherPanel: View {
    @Bindable var session: Session
    @AppStorage("teacher.level") private var level = 1
    @State private var lessonID: String?
    @State private var useAssignment = false
    @State private var request = AIRequest()
    @State private var report: TeacherReport?
    @State private var listening: Int?
    @State private var settings = ClaudeSettings.load()
    /// Claude's price for the notes when it is connected; the rules alone are free.
    @State private var checkCost: String?

    private var teacherLevel: TeacherLevel { TeacherLevel.level(level) }
    private var lesson: Lesson? {
        teacherLevel.lessons.first { $0.id == lessonID } ?? teacherLevel.lesson(for: session.project)
    }
    private var assignment: HarmonyAssignment? { useAssignment ? session.project.harmonyAssignment : nil }
    private var rules: [ExerciseRule] { assignment?.rules ?? lesson?.rules ?? [] }
    private var canUseClaude: Bool { ClaudeRunner.fixture || ClaudeTransport.isConfigured(settings) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                if session.project.harmonyAssignment != nil {
                    Toggle("Check the assignment in this song", isOn: $useAssignment).tint(.mint).frame(minHeight: StudioMetrics.hitTarget)
                        .accessibilityIdentifier("teacher.assignment")
                }
                if !useAssignment { levelPicker; lessonPicker }
                rulesList
                AIRunControls(request: request, prefix: "teacher", makeIdentifier: "teacher.check", makeTitle: "Check my song", makeSymbol: "graduationcap",
                              makeCost: checkCost, makeNote: canUseClaude ? "The rules are checked on this iPhone; Claude writes the notes." : nil,
                              disabled: rules.isEmpty, make: { check() })
                if request.phase == .working || request.isFailed {
                    AIResultPanel(session: session, request: request, offline: { runOffline() }, apply: { _ in false })
                }
                if request.phase == .ready, let report { TeacherReportCard(session: session, request: request, report: report, listening: $listening) }
            }
            .padding(StudioMetrics.standard)
        }
        .background(Color.ink)
        .aiConsent(request, offline: { runOffline() })
        .onAppear { checkCost = canUseClaude ? AICost.estimate(TeacherTask.profile) : nil }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
        .onChange(of: level) { _, _ in session.endHarmonyPreview(); listening = nil; lessonID = nil; request.reset(); report = nil }
        // The report was for the other exercise.
        .onChange(of: useAssignment) { _, _ in session.endHarmonyPreview(); listening = nil; request.reset(); report = nil }
    }

    private var levelPicker: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(text: "LEVEL")
            HStack(spacing: StudioMetrics.tight) {
                ForEach(TeacherLevel.all) { item in levelButton(item.number) }
            }
            Text(LocalizedStringKey(teacherLevel.title)).font(.subheadline.weight(.semibold))
        }
    }

    private func levelButton(_ number: Int) -> some View {
        let on = number == level
        return Button { level = number; Luz.Haptics.selection() } label: {
            Text(verbatim: "\(number)").font(.system(.headline, design: .rounded)).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? Color.ink : Color.studioText)
                .background(on ? Color.mint : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Level %d", comment: "Teacher"), number)))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("teacher.level.\(number - 1)")
    }

    private var lessonPicker: some View {
        HStack(spacing: 8) {
            ForEach(teacherLevel.lessons) { item in
                let on = item.id == lesson?.id
                Button { session.endHarmonyPreview(); listening = nil; lessonID = item.id; request.reset(); report = nil } label: {
                    Text(LocalizedStringKey(item.title)).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? Color.ink : Color.studioText)
                        .background(on ? Color.mint : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("teacher.lesson.\(item.id)")
            }
        }
    }

    private var rulesList: some View {
        let checks = TeacherCheck.evaluate(session.project, rules: rules).outcomes
        return VStack(alignment: .leading, spacing: 6) {
            SmallHeading(text: "EXERCISE")
            ForEach(Array(checks.enumerated()), id: \.offset) { index, check in
                Label(check.rule.title, systemImage: check.met ? "checkmark.circle.fill" : "circle")
                    .font(.callout).foregroundStyle(check.met ? Color.mint : Color.studioText)
                    .accessibilityValue(Text(LocalizedStringKey(check.met ? "Done" : "Not yet")))
                    .accessibilityIdentifier("teacher.rule.\(index)")
            }
            if let hint = assignment?.hint ?? lesson?.hint { Text(LocalizedStringKey(hint)).font(.caption).foregroundStyle(Color.muted) }
        }
    }

    private func input() -> TeacherTask.Input? {
        let memory = StyleMemoryStore.shared.summaryForRequests
        if let assignment { return TeacherTask.Input(project: session.project, assignment: assignment, language: ClaudeRunner.language, styleMemory: memory, variation: request.variation) }
        guard let lesson else { return nil }
        return TeacherTask.Input(project: session.project, lesson: lesson, level: teacherLevel, language: ClaudeRunner.language, styleMemory: memory, variation: request.variation)
    }

    private func check() {
        session.endHarmonyPreview(); listening = nil
        guard canUseClaude else { runOffline(); return }
        let settings = settings
        request.start { @MainActor in
            guard let input = input() else { throw ClaudeComposerError.noAnswer }
            let outcome = try await ClaudeRunner.run(TeacherTask.self, input: input, settings: settings)
            return show(outcome)
        }
    }

    private func runOffline() {
        session.endHarmonyPreview(); listening = nil
        do {
            guard let input = input(), let outcome = try ClaudeRunner.offline(TeacherTask.self, input: input) else { return }
            request.show(show(outcome))
        } catch { session.message = error.localizedDescription }
    }

    private func show(_ outcome: ClaudeOutcome<TeacherReport>) -> AIPreviewModel {
        report = outcome.result.output
        return AIPreviewModel(title: NSLocalizedString("Harmony teacher", comment: "Teacher"), explanation: outcome.result.explanation,
                              costLine: AIPreviewModel.cost(outcome.source, usage: outcome.usage), repairs: outcome.result.repairs,
                              variants: [], baseRevision: outcome.result.baseRevision)
    }
}

/// The teacher's answer: verdict, praise, notes by bar (tap to go to that part), the next step
/// and suggestions to hear and apply (one Undo each).
private struct TeacherReportCard: View {
    @Bindable var session: Session
    @Bindable var request: AIRequest
    let report: TeacherReport
    @Binding var listening: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            verdict
            Text(verbatim: report.praise).font(.subheadline).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("teacher.praise")
            if !report.feedback.isEmpty { notes }
            if !report.nextStep.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    SmallHeading(text: "NEXT STEP")
                    Text(verbatim: report.nextStep).font(.callout).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine).accessibilityIdentifier("teacher.next")
            }
            if !report.hints.isEmpty { hints }
            footer
        }
        .padding(14)
        .modifier(StudioSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("teacher.report")
    }

    private var verdict: some View {
        let color: Color = report.verdict == .passed ? .mint : report.verdict == .almost ? .harmony : .muted
        let symbol = report.verdict == .passed ? "checkmark.seal.fill" : report.verdict == .almost ? "circle.lefthalf.filled" : "circle.dashed"
        return Label(LocalizedStringKey(report.verdict.title), systemImage: symbol)
            .font(.headline).foregroundStyle(color)
            // One element read as the verdict (not the symbol's own name).
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(LocalizedStringKey(report.verdict.title)))
            .accessibilityIdentifier("teacher.verdict")
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmallHeading(text: "BAR BY BAR")
            ForEach(Array(report.feedback.enumerated()), id: \.offset) { index, note in
                Button { go(to: note) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: String(format: NSLocalizedString("Bar %d", comment: "Teacher"), note.bar))
                            .font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Color.mint).frame(minWidth: 52, alignment: .leading)
                        Text(verbatim: note.text).font(.footnote).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Selects this part"))
                .accessibilityIdentifier("teacher.note.\(index)")
            }
        }
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmallHeading(text: "TRY")
            ForEach(Array(report.hints.enumerated()), id: \.offset) { index, hint in
                TeacherHintRow(index: index, title: hint.title, playing: listening == index && session.harmonyPreview,
                               listen: { listen(index) }, apply: { apply(index) })
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            if let preview = request.preview {
                WordsRepairs(repairs: preview.repairs)
                WordsCostLine(text: preview.costLine)
            }
            HStack {
                Button { session.endHarmonyPreview(); request.retry(newVariation: true) } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.again")
                Spacer(minLength: StudioMetrics.tight)
                Button("Close") { session.endHarmonyPreview(); request.reset() }.frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.discard")
            }.font(StudioTypography.action)
        }
    }

    private func go(to note: TeacherReport.Note) {
        guard session.project.sections.indices.contains(note.part) else { return }
        session.select(session.project.sections[note.part])
        Luz.Haptics.selection()
    }

    private func listen(_ index: Int) {
        if listening == index && session.harmonyPreview { session.endHarmonyPreview(); listening = nil; return }
        let hint = report.hints[index]
        let part = hint.action.part - 1
        guard hint.candidate.sections.indices.contains(part) else { return }
        session.previewAssistant(hint.candidate, wholeSong: false, sectionID: hint.candidate.sections[part].id)
        listening = session.harmonyPreview ? index : nil
    }

    private func apply(_ index: Int) {
        let hint = report.hints[index]
        listening = nil
        if session.applyAI(hint.candidate, base: request.preview?.baseRevision ?? hint.candidate.revision, toast: hint.title) {
            request.reset()
        }
    }
}

private struct TeacherHintRow: View {
    let index: Int
    let title: String
    let playing: Bool
    let listen: () -> Void
    let apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Text(verbatim: title).font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            // Several suggestions sit side by side, so none of them shouts: both buttons are secondary.
            HStack(spacing: StudioMetrics.tight) {
                Button(action: listen) {
                    Label(LocalizedStringKey(playing ? "Stop" : "Listen"), systemImage: playing ? "stop.fill" : "play.fill")
                        .frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget)
                }.buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("teacher.hint.\(index).listen")
                Button(action: apply) {
                    Label("Apply", systemImage: "checkmark")
                }.buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("teacher.hint.\(index).apply")
            }
            .font(StudioTypography.action)
        }
        .padding(StudioMetrics.compact)
        .background(Color.ink, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }
}
