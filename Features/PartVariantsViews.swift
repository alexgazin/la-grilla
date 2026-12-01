import SwiftUI
import MusicDomain

/// 57 · F5 Regenerate only this part: three new versions of one lane (chords, backing or
/// melody) of the selected part. Nothing outside the part, and no other lane inside it,
/// changes (checked for every variant). Keep applies one variant; "Keep all as clip variants"
/// keeps them all on the part's clip to switch later. One Undo either way.
struct PartVariantsView: View {
    @Bindable var session: Session
    /// The part to vary; nil = the selected part.
    var partID: UUID? = nil
    @State private var request = AIRequest()
    @State private var role: PartRole = .chords
    /// The last result and the song it was made from, for "Keep all as clip variants".
    @State private var lastResult: PartRegeneration.Result?
    @State private var lastBase: Project?
    @State private var detent: PresentationDetent = .medium

    private var project: Project { session.project }
    private var partIndex: Int {
        let id = partID ?? session.section.id
        return project.sections.firstIndex { $0.id == id } ?? 0
    }
    private var part: MusicDomain.Section { project.sections[min(partIndex, project.sections.count - 1)] }

    /// True when the part has no chords, no beat and no melody yet.
    private var partIsEmpty: Bool {
        let section = part
        return project.tracks.indices.allSatisfy { index in
            let content = Arrangement.materialize(project, track: project.tracks[index], section: section)
            return content.chords.isEmpty && content.drums.isEmpty && (content.notes ?? []).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: String(format: NSLocalizedString("New variants · %@", comment: "Part variants"), part.name))
                        .font(.subheadline.weight(.semibold)).accessibilityIdentifier("variants.part")
                    roleRow
                    if partIsEmpty && role != .melody {
                        Text("This part is empty. Add chords or a beat first.").font(.caption).foregroundStyle(Color.muted)
                    }
                    GeneratorRunButtons(makeTitle: "Make 3 variants", prefix: "variants", disabled: false, working: request.isWorking,
                                        offline: { run(claude: false) }, claude: { run(claude: true) })
                    AIResultPanel(session: session, request: request, offline: { run(claude: false) }, apply: apply, applyTitle: "Keep")
                    if request.phase == .ready, let result = lastResult, PartRegeneration.canKeepAll(result) { keepAllButton }
                    Text("Only this part's lane changes. One Undo brings it back.").font(.caption).foregroundStyle(Color.muted)
                }
                .padding(16)
            }
            .background(Color.ink)
            .navigationTitle("New variants").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("variants.done") }
            }
        }
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request)
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear {
            if let id = partID, let target = project.sections.first(where: { $0.id == id }), target.id != session.section.id { session.select(target) }
            run(claude: false)
        }
        .onChange(of: role) { _, _ in run(claude: false) }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    private var roleRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmallHeading(text: "Lane to change")
            HStack(spacing: 6) {
                ForEach(Array(PartRole.allCases.enumerated()), id: \.element) { index, value in
                    GeneratorChip(title: LocalizedStringKey(value.title), selected: role == value, identifier: "variants.role.\(index)") {
                        Luz.Haptics.selection()
                        role = value
                    }
                }
            }
        }
    }

    private var keepAllButton: some View {
        Button { keepAll() } label: {
            Label("Keep all as clip variants", systemImage: "square.stack.3d.up").frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityIdentifier("variants.keep-all")
    }

    // MARK: Actions

    private func run(claude: Bool) {
        session.endHarmonyPreview()
        lastResult = nil
        let request = request
        let base = session.project
        let input = PartVariantsTask.Input(project: base, partIndex: partIndex, role: role, melodyTrackID: session.noteTrackID, language: ClaudeRunner.language,
                                           variation: 0, styleMemory: StyleMemoryStore.shared.summaryForRequests)
        let title = String(format: NSLocalizedString("New variants · %@", comment: "Part variants"), part.name)
        lastBase = base
        request.start {
            var current = input
            current.variation = request.variation
            let outcome = try await Self.outcome(current, claude: claude)
            let result = outcome.result
            lastResult = result.output
            var variants = result.output.variants.map { AIVariant(label: $0.label, candidate: $0.project, rows: $0.rows) }
            // "As is" plays the part as it is now, to compare; keeping it changes nothing.
            variants.append(AIVariant(label: NSLocalizedString("As is", comment: "AI variant"), candidate: base, rows: [NSLocalizedString("The part as it is now", comment: "Part variants")]))
            return GeneratorPreview.model(title: title, explanation: result.explanation, source: outcome.source, usage: outcome.usage,
                                          repairs: result.repairs, variants: variants, base: result.baseRevision)
        }
    }

    /// The melody lane sends notes (its own consent); chords and backing send music only.
    private static func outcome(_ input: PartVariantsTask.Input, claude: Bool) async throws -> ClaudeOutcome<PartRegeneration.Result> {
        if input.role == .melody {
            if claude { return try await ClaudeRunner.run(PartMelodyVariantsTask.self, input: input, settings: ClaudeSettings.load()) }
            guard let outcome = try ClaudeRunner.offline(PartMelodyVariantsTask.self, input: input) else { throw GeneratorError.emptyAnswer }
            return outcome
        }
        if claude { return try await ClaudeRunner.run(PartVariantsTask.self, input: input, settings: ClaudeSettings.load()) }
        guard let outcome = try ClaudeRunner.offline(PartVariantsTask.self, input: input) else { throw GeneratorError.emptyAnswer }
        return outcome
    }

    private func apply(_ variant: AIVariant) -> Bool {
        guard let candidate = variant.candidate, let base = request.preview?.baseRevision else { return false }
        // "As is" (the song as it was when the variants were made) keeps everything.
        if let original = lastBase, candidate == original { session.sheet = nil; return true }
        let toast = String(format: NSLocalizedString("Variant %@ kept · Undo brings the part back", comment: "Part variants"), variant.label)
        guard session.applyAI(candidate, base: base, toast: toast) else { return false }
        session.sheet = nil
        return true
    }

    private func keepAll() {
        guard var result = lastResult, let base = lastBase else { return }
        session.endHarmonyPreview()
        // The variant on screen plays; the part as it was and the others become clip variants.
        if result.variants.indices.contains(request.selected), request.selected > 0 {
            let chosen = result.variants.remove(at: request.selected)
            result.variants.insert(chosen, at: 0)
        }
        do {
            let candidate = try PartRegeneration.keepAll(result, base: base)
            guard session.applyAI(candidate, base: base.revision, toast: NSLocalizedString("All variants kept on the clip · switch them on the Grid", comment: "Part variants")) else { return }
            request.reset()
            session.sheet = nil
        } catch {
            session.message = error.localizedDescription
        }
    }

    private func close() {
        request.cancel()
        session.endHarmonyPreview()
        session.sheet = nil
    }
}
