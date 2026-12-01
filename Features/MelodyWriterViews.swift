import SwiftUI
import MusicDomain

// MARK: - 57 · Shared pieces of the generator sheets (melody, phrase, part variants, continue)

/// A 44 pt capsule that selects one option.
struct GeneratorChip: View {
    let title: LocalizedStringKey
    let selected: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(.subheadline, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? Color.ink : Color.studioText)
                .background(selected ? Color.mint : Color.raised, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// "Make 3 variants" (rules on this iPhone, instant) and "More ideas with Claude".
struct GeneratorRunButtons: View {
    let makeTitle: LocalizedStringKey
    let prefix: String
    let disabled: Bool
    let working: Bool
    let offline: () -> Void
    let claude: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(action: offline) {
                Label(makeTitle, systemImage: "iphone").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(StudioActionStyle())
            .disabled(disabled || working)
            .accessibilityIdentifier("\(prefix).make")
            Button(action: claude) {
                Label("More ideas with Claude", systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(StudioQuietButtonStyle())
            .disabled(disabled || working)
            .accessibilityIdentifier("\(prefix).claude")
        }
    }
}

/// Turns a task outcome into the shared preview.
@MainActor enum GeneratorPreview {
    static func model(title: String, explanation: String, source: ClaudeSource, usage: ClaudeUsage?, repairs: [String], variants: [AIVariant], base: Int) -> AIPreviewModel {
        AIPreviewModel(title: title, explanation: explanation, costLine: AIPreviewModel.cost(source, usage: usage), repairs: repairs, variants: variants, baseRevision: base)
    }

    /// Song bars (0-based) of a part.
    static func bars(of section: MusicDomain.Section) -> ClosedRange<Int> {
        (section.start / barTicks)...max(section.start / barTicks, (section.start + section.length) / barTicks - 1)
    }

    /// Plays a candidate over song bars (looping), from the part they start in.
    static func play(_ candidate: Project, bars: ClosedRange<Int>, session: Session) {
        if session.harmonyPreview { session.endHarmonyPreview(); return }
        let start = bars.lowerBound * barTicks, end = min(candidate.length, (bars.upperBound + 1) * barTicks)
        guard end > start, let part = candidate.sections.first(where: { $0.start <= start && start < $0.start + $0.length }) else { return }
        session.previewAssistant(candidate, wholeSong: false, sectionID: part.id, rangeOverride: start..<end)
    }
}

// MARK: - 57 · F2 Melody / ostinato writer

/// Writes a melody or an ostinato in the song's scale for this part, the selected bars or the
/// whole song: three variants at once on this iPhone, more ideas from Claude. Keep writes to a
/// new "Melody (AI)" track or replaces those bars of the chosen melody track (one Undo).
struct MelodyWriterView: View {
    @Bindable var session: Session
    /// Song bars from a Grid selection (0-based, inclusive); nil starts on the selected part.
    var selectedBars: ClosedRange<Int>? = nil
    @State private var request = AIRequest()
    @State private var target: Target = .part
    @State private var kind: MelodyKind = .melody
    @State private var character: MelodyCharacter = .flowing
    /// Replace the chosen bars of the selected melody track instead of writing a new track.
    @State private var intoTrack = false
    @State private var detent: PresentationDetent = .medium

    enum Target: Hashable { case part, bars, song }

    private var project: Project { session.project }
    private var songBars: Int { project.length / barTicks }

    private var bars: ClosedRange<Int> {
        switch target {
        case .part: return GeneratorPreview.bars(of: session.section)
        case .bars:
            if let selectedBars, selectedBars.lowerBound >= 0, selectedBars.upperBound < songBars { return selectedBars }
            return GeneratorPreview.bars(of: session.section)
        case .song: return 0...max(0, songBars - 1)
        }
    }

    /// The melody track the notes can replace: the one open in the notes editor, else the first.
    private var melodyTrack: Track? {
        project.tracks.first { $0.id == session.noteTrackID && $0.role == .melody } ?? project.tracks.first { $0.role == .melody }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    heading
                    StudioSegments(title: "Where", selection: $target, options: targetOptions, identifier: "melody.target")
                    StudioSegments(title: "Kind", selection: $kind, options: [(.melody, "Melody"), (.ostinato, "Ostinato")], identifier: "melody.kind")
                    characterRow
                    if let track = melodyTrack, track.locked != true { trackToggle(track) }
                    GeneratorRunButtons(makeTitle: "Make 3 variants", prefix: "melody", disabled: false, working: request.isWorking,
                                        offline: { run(claude: false) }, claude: { run(claude: true) })
                    AIResultPanel(session: session, request: request, offline: { run(claude: false) }, apply: apply, applyTitle: "Keep")
                    if request.phase == .ready, target != .part { listenBars }
                    Text("Nothing changes until you apply. One Undo brings it back.").font(.caption).foregroundStyle(Color.muted)
                }
                .padding(16)
            }
            .background(Color.ink)
            .navigationTitle("Write in the scale").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { close() }.accessibilityIdentifier("melody.done") }
            }
        }
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request)
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear {
            if selectedBars != nil { target = .bars }
            run(claude: false)
        }
        .onChange(of: target) { _, _ in rerun() }
        .onChange(of: kind) { _, _ in rerun() }
        .onChange(of: character) { _, _ in rerun() }
        .onChange(of: intoTrack) { _, _ in rerun() }
        .onDisappear { request.cancel(); session.endHarmonyPreview() }
    }

    private var targetOptions: [(Target, LocalizedStringKey)] {
        selectedBars == nil ? [(.part, "This part"), (.song, "Whole song")] : [(.part, "This part"), (.bars, "Selected bars"), (.song, "Whole song")]
    }

    @ViewBuilder private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: String(format: NSLocalizedString("Write in %@ · %@", comment: "Melody writer"), project.scaleName, MelodyWriting.title(bars)))
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("melody.scope")
            if project.scale == nil {
                Text("Choose a scale, or write in the key.").font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    private var characterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(MelodyCharacter.allCases.enumerated()), id: \.element) { index, value in
                    GeneratorChip(title: LocalizedStringKey(value.title), selected: character == value, identifier: "melody.character.\(index)") {
                        Luz.Haptics.selection()
                        character = value
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Character"))
    }

    private func trackToggle(_ track: Track) -> some View {
        Toggle(isOn: $intoTrack) {
            Text(verbatim: String(format: NSLocalizedString("Replace these bars in %@", comment: "Melody writer"), track.displayName))
                .font(.subheadline)
        }
        .tint(.mint)
        .frame(minHeight: 44)
        .accessibilityIdentifier("melody.into-track")
    }

    private var listenBars: some View {
        Button { listenToBars() } label: {
            Label(session.harmonyPreview ? "Stop" : "Play these bars", systemImage: session.harmonyPreview ? "stop.fill" : "play.circle")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityIdentifier("melody.listen-bars")
    }

    // MARK: Actions

    private func rerun() {
        guard request.phase != .idle || request.preview != nil else { return }
        run(claude: false)
    }

    private func run(claude: Bool) {
        session.endHarmonyPreview()
        let request = request
        let input = MelodyTask.Input(project: session.project, bars: bars, trackID: intoTrack ? melodyTrack?.id : nil, kind: kind, character: character,
                                     language: ClaudeRunner.language, variation: 0, styleMemory: StyleMemoryStore.shared.summaryForRequests)
        let title = NSLocalizedString("Write in the scale", comment: "Melody writer")
        request.start {
            var current = input
            current.variation = request.variation
            let outcome = try await Self.outcome(current, claude: claude)
            let result = outcome.result
            let variants = result.output.candidates.map { AIVariant(label: $0.label, candidate: $0.project, rows: $0.rows) }
            return GeneratorPreview.model(title: title, explanation: result.explanation, source: outcome.source, usage: outcome.usage,
                                          repairs: result.repairs, variants: variants, base: result.baseRevision)
        }
    }

    private static func outcome(_ input: MelodyTask.Input, claude: Bool) async throws -> ClaudeOutcome<MelodyWriter.Result> {
        if claude { return try await ClaudeRunner.run(MelodyTask.self, input: input, settings: ClaudeSettings.load()) }
        guard let outcome = try ClaudeRunner.offline(MelodyTask.self, input: input) else { throw GeneratorError.emptyAnswer }
        return outcome
    }

    private func listenToBars() {
        guard let preview = request.preview, preview.variants.indices.contains(request.selected), let candidate = preview.variants[request.selected].candidate else { return }
        GeneratorPreview.play(candidate, bars: bars, session: session)
    }

    private func apply(_ variant: AIVariant) -> Bool {
        guard let candidate = variant.candidate, let base = request.preview?.baseRevision else { return false }
        let toast = String(format: NSLocalizedString("Melody %@ written · Undo brings it back", comment: "Melody writer"), variant.label)
        guard session.applyAI(candidate, base: base, toast: toast) else { return false }
        session.sheet = nil
        return true
    }

    private func close() {
        request.cancel()
        session.endHarmonyPreview()
        session.sheet = nil
    }
}
