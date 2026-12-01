import SwiftUI
import MusicDomain

/// 57 · F3 Backing under a played or hummed phrase: the melody's notes (never audio) give the
/// key and the chords, fitted to its strong beats on this iPhone; Claude can suggest more. The
/// preview shows the chords and how much of the phrase they hold; Keep is one Undo.
struct PhraseBackingView: View {
    @Bindable var session: Session
    /// The melody track the phrase is on; nil = the track open in the notes editor, else the
    /// first melody track that plays in the part.
    var trackID: UUID? = nil
    /// Song bars of the phrase (0-based, inclusive); nil = the selected part.
    var selectedBars: ClosedRange<Int>? = nil
    @State private var request = AIRequest()
    @State private var track: UUID?
    @State private var scope: Scope = .part
    @State private var halfBars = false
    @State private var detent: PresentationDetent = .medium

    enum Scope: Hashable { case part, bars, song }

    private var project: Project { session.project }
    private var songBars: Int { project.length / barTicks }
    private var melodyTracks: [Track] { project.tracks.filter { $0.role == .melody } }
    private var trackIndex: Int? { project.tracks.firstIndex { $0.id == track && $0.role == .melody } }

    private var bars: ClosedRange<Int> {
        switch scope {
        case .part: return GeneratorPreview.bars(of: session.section)
        case .bars:
            if let selectedBars, selectedBars.lowerBound >= 0, selectedBars.upperBound < songBars { return selectedBars }
            return GeneratorPreview.bars(of: session.section)
        case .song: return 0...max(0, songBars - 1)
        }
    }
    private var phrase: [NoteEvent] { trackIndex.map { PhraseHarmonizer.phrase(project, track: $0, bars: bars) } ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Chords and a backing under the melody you played or hummed. Only its notes are used; audio stays on this iPhone.")
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    sourceRow
                    StudioSegments(title: "Bars", selection: $scope, options: scopeOptions, identifier: "phrase.scope")
                    heardCard
                    Toggle("A chord every half bar", isOn: $halfBars).tint(.mint).frame(minHeight: 44).accessibilityIdentifier("phrase.half")
                    GeneratorRunButtons(makeTitle: "Make backing", prefix: "phrase", disabled: phrase.isEmpty, working: request.isWorking,
                                        offline: { run(claude: false) }, claude: { run(claude: true) })
                    AIResultPanel(session: session, request: request, offline: { run(claude: false) }, apply: apply, applyTitle: "Keep")
                    if request.phase == .ready, scope != .part { listenBars }
                    Text("Nothing changes until you apply. One Undo brings it back.").font(.caption).foregroundStyle(Color.muted)
                }
                .padding(16)
            }
            .background(Color.ink)
            .navigationTitle("Backing under my phrase").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("phrase.done") }
            }
        }
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request)
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear(perform: prepare)
        .onChange(of: track) { _, _ in rerun() }
        .onChange(of: scope) { _, _ in rerun() }
        .onChange(of: halfBars) { _, _ in rerun() }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    private var scopeOptions: [(Scope, LocalizedStringKey)] {
        selectedBars == nil ? [(.part, "This part"), (.song, "Whole song")] : [(.part, "This part"), (.bars, "Selected bars"), (.song, "Whole song")]
    }

    @ViewBuilder private var sourceRow: some View {
        if melodyTracks.count > 1 {
            Picker("Melody", selection: $track) {
                ForEach(melodyTracks) { item in Text(verbatim: item.displayName).tag(Optional(item.id)) }
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44)
            .accessibilityIdentifier("phrase.track")
        }
    }

    private var heardCard: some View {
        let notes = phrase
        let key = PhraseKeyFinder.key(for: notes, project: project)
        return VStack(alignment: .leading, spacing: 6) {
            SmallHeading(text: "Heard")
            if notes.isEmpty {
                Text(verbatim: GeneratorError.noMelody.localizedDescription).font(.subheadline).foregroundStyle(Color.muted)
                    .accessibilityIdentifier("phrase.empty")
            } else {
                Text(verbatim: key.name).font(.title3.weight(.semibold)).accessibilityIdentifier("phrase.heard.scale")
                Text(verbatim: String(format: NSLocalizedString("%d notes · %@", comment: "Phrase backing"), notes.count, MelodyWriting.title(bars)))
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                if project.scale == nil && key.confidence < 0.3 {
                    Text("The key is not clear from these notes; the chords stay close to the song's key.").font(.caption).foregroundStyle(Color.muted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .modifier(StudioSurface())
    }

    private var listenBars: some View {
        Button { listenToBars() } label: {
            Label(session.harmonyPreview ? "Stop" : "Play these bars", systemImage: session.harmonyPreview ? "stop.fill" : "play.circle")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityIdentifier("phrase.listen-bars")
    }

    // MARK: Actions

    /// Picks the phrase's track (the given one, the open one, or the first that plays in the
    /// part) and makes the first backing at once.
    private func prepare() {
        if selectedBars != nil { scope = .bars }
        let part = GeneratorPreview.bars(of: session.section)
        let plays = { (item: Track) -> Bool in
            guard let index = project.tracks.firstIndex(where: { other in other.id == item.id }) else { return false }
            return !PhraseHarmonizer.phrase(project, track: index, bars: selectedBars ?? part).isEmpty
        }
        if let trackID, melodyTracks.contains(where: { $0.id == trackID }) { track = trackID }
        else if let open = melodyTracks.first(where: { $0.id == session.noteTrackID }), plays(open) { track = open.id }
        else { track = melodyTracks.first(where: plays)?.id ?? melodyTracks.first?.id }
        if !phrase.isEmpty { run(claude: false) }
    }

    private func rerun() {
        guard request.preview != nil || request.phase != .idle else { return }
        if phrase.isEmpty { session.endHarmonyPreview(); request.reset() } else { run(claude: false) }
    }

    private func run(claude: Bool) {
        guard let id = track, !phrase.isEmpty else { return }
        session.endHarmonyPreview()
        let request = request
        let input = PhraseBackingTask.Input(project: session.project, trackID: id, bars: bars, halfBars: halfBars, language: ClaudeRunner.language,
                                            variation: 0, styleMemory: StyleMemoryStore.shared.summaryForRequests)
        let title = NSLocalizedString("Backing under my phrase", comment: "Phrase backing")
        request.start {
            var current = input
            current.variation = request.variation
            let outcome = try await Self.outcome(current, claude: claude)
            let result = outcome.result
            let variants = result.output.variants.map { AIVariant(label: $0.label, candidate: $0.project, rows: $0.rows) }
            return GeneratorPreview.model(title: title, explanation: result.explanation, source: outcome.source, usage: outcome.usage,
                                          repairs: result.repairs, variants: variants, base: result.baseRevision)
        }
    }

    private static func outcome(_ input: PhraseBackingTask.Input, claude: Bool) async throws -> ClaudeOutcome<PhraseBacking.Result> {
        if claude { return try await ClaudeRunner.run(PhraseBackingTask.self, input: input, settings: ClaudeSettings.load()) }
        guard let outcome = try ClaudeRunner.offline(PhraseBackingTask.self, input: input) else { throw GeneratorError.noMelody }
        return outcome
    }

    private func listenToBars() {
        guard let preview = request.preview, preview.variants.indices.contains(request.selected), let candidate = preview.variants[request.selected].candidate else { return }
        GeneratorPreview.play(candidate, bars: bars, session: session)
    }

    private func apply(_ variant: AIVariant) -> Bool {
        guard let candidate = variant.candidate, let base = request.preview?.baseRevision else { return false }
        guard session.applyAI(candidate, base: base, toast: NSLocalizedString("Backing under your phrase · Undo brings it back", comment: "Phrase backing")) else { return false }
        session.sheet = nil
        return true
    }

    private func close() {
        request.cancel()
        session.endHarmonyPreview()
        session.sheet = nil
    }
}
