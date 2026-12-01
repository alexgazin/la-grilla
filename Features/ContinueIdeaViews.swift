import SwiftUI
import MusicDomain

/// 57 · F7 Continue the idea: new parts after the end of the song (one part, a verse and a
/// chorus, or the rest of the song), with chords, backing, transitions and a melody that grows
/// from the musician's first bars. The song itself never changes; Apply is one Undo.
struct ContinueIdeaView: View {
    @Bindable var session: Session
    @State private var request = AIRequest()
    @State private var length: ContinueLength = .verseChorus
    @State private var keepMotifs = true
    /// The last result, to play and select the new parts.
    @State private var lastResult: IdeaContinuation.Result?
    @State private var detent: PresentationDetent = .medium

    private var project: Project { session.project }
    private var songBars: Int { project.length / barTicks }
    private var full: Bool { songBars >= 64 || project.sections.count >= maximumSections }
    private var hasMelody: Bool {
        IdeaContinuation.melodyTrack(project, preferred: session.noteTrackID).map { IdeaContinuation.firstMotifBars(project, track: $0) != nil } ?? false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: String(format: NSLocalizedString("New parts go after bar %d. Your song stays as it is.", comment: "Continue"), songBars))
                        .font(.subheadline).accessibilityIdentifier("continue.scope")
                    if full {
                        Text("The song already has 64 bars.").font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("continue.full")
                    }
                    StudioSegments(title: "How long", selection: $length, options: [(.onePart, "+1 part"), (.verseChorus, "Verse and chorus"), (.fullSong, "Full song")],
                                   identifier: "continue.length")
                    motifToggle
                    GeneratorRunButtons(makeTitle: "Continue", prefix: "continue", disabled: full, working: request.isWorking,
                                        offline: { run(claude: false) }, claude: { run(claude: true) })
                    AIResultPanel(session: session, request: request, offline: { run(claude: false) }, apply: apply)
                    if request.phase == .ready, lastResult != nil { listenNew }
                    Text("Nothing changes until you apply. One Undo brings it back.").font(.caption).foregroundStyle(Color.muted)
                }
                .padding(16)
            }
            .background(Color.ink)
            .navigationTitle("Continue the idea").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("continue.done") }
            }
        }
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request)
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear { if !full { run(claude: false) } }
        .onChange(of: length) { _, _ in if !full { run(claude: false) } }
        .onChange(of: keepMotifs) { _, _ in if !full { run(claude: false) } }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    private var motifToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Grow the melody from my first bars", isOn: $keepMotifs).tint(.mint).frame(minHeight: 44)
                .disabled(!hasMelody).accessibilityIdentifier("continue.motifs")
            if !hasMelody {
                Text("There is no melody yet: the new parts get chords and a backing.").font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    private var listenNew: some View {
        Button { listenToNewParts() } label: {
            Label(session.harmonyPreview ? "Stop" : "Play the new parts", systemImage: session.harmonyPreview ? "stop.fill" : "play.circle")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityIdentifier("continue.listen")
    }

    // MARK: Actions

    private func run(claude: Bool) {
        session.endHarmonyPreview()
        lastResult = nil
        let request = request
        let input = ContinueTask.Input(project: session.project, length: length, keepMotifs: keepMotifs && hasMelody, melodyTrackID: session.noteTrackID,
                                       language: ClaudeRunner.language, variation: 0, styleMemory: StyleMemoryStore.shared.summaryForRequests)
        let title = NSLocalizedString("Continue the idea", comment: "Continue")
        request.start {
            var current = input
            current.variation = request.variation
            let outcome = try await Self.outcome(current, claude: claude)
            let result = outcome.result
            lastResult = result.output
            let variant = AIVariant(label: "A", candidate: result.output.project, rows: result.output.rows)
            return GeneratorPreview.model(title: title, explanation: result.explanation, source: outcome.source, usage: outcome.usage,
                                          repairs: result.repairs, variants: [variant], base: result.baseRevision)
        }
    }

    private static func outcome(_ input: ContinueTask.Input, claude: Bool) async throws -> ClaudeOutcome<IdeaContinuation.Result> {
        if claude { return try await ClaudeRunner.run(ContinueTask.self, input: input, settings: ClaudeSettings.load()) }
        guard let outcome = try ClaudeRunner.offline(ContinueTask.self, input: input) else { throw GeneratorError.songFull }
        return outcome
    }

    private func listenToNewParts() {
        guard let result = lastResult else { return }
        let last = result.project.length / barTicks - 1
        guard last >= result.firstBar else { return }
        GeneratorPreview.play(result.project, bars: result.firstBar...last, session: session)
    }

    private func apply(_ variant: AIVariant) -> Bool {
        guard let candidate = variant.candidate, let base = request.preview?.baseRevision else { return false }
        let first = lastResult?.newSections.first
        guard session.applyAI(candidate, base: base, toast: NSLocalizedString("New parts added · Undo brings the song back", comment: "Continue")) else { return false }
        if let first, let part = session.project.sections.first(where: { $0.id == first }) { session.select(part) }
        session.sheet = nil
        return true
    }

    private func close() {
        request.cancel()
        session.endHarmonyPreview()
        session.sheet = nil
    }
}
