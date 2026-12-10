import SwiftUI
import MusicDomain

/// 59 · Whether Claude can answer now: a key or the server is set, or the UI-test fixture.
/// `ClaudeTransport.isConfigured` reads the real Keychain, which outlives a reinstall on a
/// Simulator, so UI tests without `--ai-fixture` always see Claude as not connected.
enum ClaudeAccess {
    static var ready: Bool {
        if ClaudeRunner.fixture { return true }
        if ProcessInfo.processInfo.arguments.contains("--uitesting") { return false }
        return ClaudeTransport.isConfigured(ClaudeSettings.load())
    }
}

/// 59 · Claude's settings in a sheet, so a screen keeps its words while the musician connects.
struct ClaudeSetupSheet: View {
    var done: () -> Void

    var body: some View {
        NavigationStack {
            Form { ClaudeSettingsSection() }
                .navigationTitle("Claude").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { done() }.accessibilityIdentifier("claude.setup.done") } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 59 · Where a request needs Claude and it isn't connected: how to connect, and that exact
/// commands keep working on this iPhone.
struct ClaudeConnectCard: View {
    /// A version on this iPhone, when there is one ("Build it on this iPhone").
    var offlineTitle: LocalizedStringKey? = nil
    var settings: () -> Void
    var offline: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Label {
                Text("Connect Claude in Settings › Claude to compose in words").font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "sparkles").foregroundStyle(Color.mint).accessibilityHidden(true)
            }
            Text("Exact commands like “tempo 92” or “transpose up 2” keep working on this iPhone, free.")
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            Button(action: settings) { Label("Connect Claude", systemImage: "key") }
                .buttonStyle(StudioActionStyle()).accessibilityIdentifier("assistant.claude-settings")
            if let offline, let offlineTitle {
                Button(action: offline) { Label(offlineTitle, systemImage: "iphone") }
                    .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("assistant.claude-offline")
            }
        }
        .padding(StudioMetrics.compact)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StudioSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("assistant.claude-connect")
    }
}

/// 59 · The top of the Assistant: Claude by name, what to ask, and whether it is connected.
struct AssistantClaudeHeader: View {
    let ready: Bool
    let commandsOnly: Bool

    private var statusKey: String {
        if commandsOnly { return "Commands only: everything stays on this iPhone." }
        return ready ? "Claude is connected." : "Claude is not connected. Exact commands still work."
    }
    /// For UI tests: commands, claude or notConnected.
    private var diagnostic: String {
        guard ProcessInfo.processInfo.arguments.contains("--uitesting") else { return "" }
        return commandsOnly ? "commands" : ready ? "claude" : "notConnected"
    }

    var body: some View {
        HStack(alignment: .top, spacing: StudioMetrics.compact) {
            Image(systemName: "sparkles").font(.title2).foregroundStyle(Color.mint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                Text("Claude, your co-author").font(.headline)
                // 66: who answers, said quietly (Anthropic's Usage Policy): Claude by Anthropic, or only this iPhone.
                AIOriginMark(origin: commandsOnly ? .onDevice : .claude)
                Text("Describe a change or a new song in words: “make the chorus sadder”, “compose a lo-fi track”. Exact commands work on this iPhone, free.")
                    .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                Text(LocalizedStringKey(statusKey)).font(.caption.weight(.semibold)).foregroundStyle(ready && !commandsOnly ? Color.mint : Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("assistant.ai-status")
                    .accessibilityValue(Text(verbatim: diagnostic))
            }
        }
    }
}

/// 59 · Claude behind the Assistant: a bar edit or mix words, previewed with Listen, applied as
/// one Undo, "Try again" for another answer. Transpose shows here too, on this iPhone.
@MainActor @Observable final class AssistantClaude {
    let request = AIRequest()
    private(set) var ready = false
    /// The bars a bar edit works on (song bars from 0); nil for mix words and transpose.
    private(set) var bars: ClosedRange<Int>?
    /// The changes of a mix preview, applied through the mixer.
    private(set) var mixActions: [SongAction] = []
    /// The song actions of the bar edit on screen (its instrument chips edit them).
    private(set) var editActions: [SongAction] = []
    /// The preview on screen came from Claude (not the rules on this iPhone).
    private(set) var answeredByClaude = false
    /// A request needed Claude and it isn't connected.
    var needsConnection = false
    /// What a bar edit asked, for "Do it on this iPhone".
    @ObservationIgnored private var asked: (text: String, project: Project)?

    func refresh() { ready = ClaudeAccess.ready }

    func reset() {
        request.reset()
        bars = nil; mixActions = []; editActions = []; answeredByClaude = false; needsConnection = false; asked = nil
    }

    /// Claude changes these bars of the song as the words say.
    func edit(_ text: String, project: Project, bars scope: ClosedRange<Int>) {
        reset()
        bars = scope; asked = (text, project)
        let style = StyleMemoryStore.shared.summaryForRequests, language = ClaudeRunner.language, ask = request
        request.start { [weak self] in
            let input = BarEditTask.Input(project: project, bars: scope, text: text, language: language, style: style, variation: ask.variation)
            let outcome = try await ClaudeRunner.run(BarEditTask.self, input: input, settings: ClaudeSettings.load())
            // A request replaced by "Try again" must not leave its actions behind the newer preview.
            try Task.checkCancellation()
            self?.answeredByClaude = outcome.source != .offline
            let output = outcome.result.output
            self?.editActions = output.actions
            return AssistantClaude.preview(output.project, rows: output.rows, explanation: outcome.result.explanation, source: outcome.source,
                                usage: outcome.usage, repairs: outcome.result.repairs, base: project.revision)
        }
    }

    /// The same bar edit from the words this iPhone knows: nil when its preview is on screen, else
    /// why not (an English key for the caller to localize).
    @discardableResult
    func editOnThisIPhone() -> String? {
        switch onDevicePreview() {
        case .success(let model): request.show(model); return nil
        case .failure(let reason): return reason.key
        }
    }

    /// 65 · Claude isn't connected: whether this iPhone can make the bar edit of these words. The
    /// connect card then offers it ("Do it on this iPhone"); nothing is shown or applied until then.
    func prepareOnThisIPhone(_ text: String, project: Project, bars scope: ClosedRange<Int>) -> Bool {
        bars = scope; asked = (text, project)
        if case .success = onDevicePreview() { return true }
        bars = nil; asked = nil
        return false
    }

    /// 65 · The connect card's "Do it on this iPhone": the edit `prepareOnThisIPhone` found. The card
    /// gives way to the preview, and comes back if the edit can't be made after all.
    func editPreparedOnThisIPhone() -> String? {
        guard let asked, let bars else { return AssistantClaude.unknownWords }
        let reason = editOnThisIPhone(asked.text, project: asked.project, bars: bars)
        if reason != nil { needsConnection = true }
        return reason
    }

    /// 65 · A bar edit on this iPhone (Commands, or the card's choice): nil when its preview is on screen.
    @discardableResult
    func editOnThisIPhone(_ text: String, project: Project, bars scope: ClosedRange<Int>) -> String? {
        reset()
        bars = scope; asked = (text, project)
        switch onDevicePreview() {
        case .success(let model):
            // Started as a request on this iPhone, so "Try again" shows it again rather than an older request.
            request.start(onDevice: true) { model }
            return nil
        case .failure(let reason):
            bars = nil; asked = nil
            return reason.key
        }
    }

    struct OnDeviceFailure: Error { let key: String }
    static let unknownWords = "This iPhone doesn't know these words. Ask Claude, or try a command."
    static let nothingChanges = "Nothing would change in these bars. Reword the request or ask Claude."

    /// 65 · The bar edit's planner first (note edits, instruments, a key, drums left out), as the
    /// Grid's bar edit does; then the words of the offline plan, each change kept inside the bars.
    private func onDevicePreview() -> Result<AIPreviewModel, OnDeviceFailure> {
        guard let asked, let bars else { return .failure(OnDeviceFailure(key: AssistantClaude.unknownWords)) }
        switch BarEditPlanner.local(asked.text, project: asked.project, bars: bars) {
        case .ready(let candidate, let rows, let explanation, let repairs):
            answeredByClaude = false; editActions = []
            return .success(AssistantClaude.preview(candidate, rows: rows, explanation: explanation, source: .offline,
                                                    usage: nil, repairs: repairs, base: asked.project.revision))
        case .needsClaude(let reasons) where reasons.contains(BarEditPlanner.nothingChanges):
            return .failure(OnDeviceFailure(key: AssistantClaude.nothingChanges))
        case .choose, .needsClaude: break
        }
        let input = BarEditTask.Input(project: asked.project, bars: bars, text: asked.text, language: ClaudeRunner.language)
        guard let outcome = try? ClaudeRunner.offline(BarEditTask.self, input: input) else { return .failure(OnDeviceFailure(key: AssistantClaude.unknownWords)) }
        answeredByClaude = false
        let output = outcome.result.output
        editActions = output.actions
        return .success(AssistantClaude.preview(output.project, rows: output.rows, explanation: outcome.result.explanation, source: .offline,
                                                usage: nil, repairs: outcome.result.repairs, base: asked.project.revision))
    }

    /// 59 · The musician swapped or removed an instrument chip: the same edit with these actions,
    /// worked out on this iPhone (no second request), keeping Claude's explanation and cost line.
    func revise(_ actions: [SongAction]) {
        guard let asked, let bars, let current = request.preview, !actions.isEmpty else { return }
        let input = BarEditTask.Input(project: asked.project, bars: bars, text: asked.text, language: ClaudeRunner.language)
        guard let result = try? BarEditTask.result(BarEditPlan(explanation: current.explanation, actions: actions), input: input) else { return }
        editActions = result.output.actions
        let variant = AIVariant(label: "A", candidate: result.output.project, rows: result.output.rows)
        request.show(AIPreviewModel(title: current.title, explanation: current.explanation, costLine: current.costLine, repairs: result.repairs,
                                    variants: [variant], baseRevision: current.baseRevision))
    }

    /// Mix words: the words this iPhone knows first (free); Claude for the rest and for "Try again".
    /// False when only Claude could answer and it isn't connected.
    @discardableResult
    func mix(_ text: String, project: Project) -> Bool {
        reset()
        let input = MixWordsTask.Input(text: text, project: project, language: ClaudeRunner.language)
        let local = MixWordsTask.offlinePlan(input) != nil
        guard local || ready else { needsConnection = true; return false }
        let ask = request
        // Not marked "on this iPhone": "Try again" asks Claude, and the working card says so.
        request.start { [weak self] in
            var words = input
            words.variation = ask.variation
            let outcome = try await AssistantClaude.mixOutcome(words, local: local && ask.variation == 0)
            try Task.checkCancellation()
            self?.mixActions = outcome.result.output.actions
            self?.answeredByClaude = outcome.source != .offline
            return AssistantClaude.preview(outcome.result.output.project, rows: outcome.result.output.rows, explanation: outcome.result.explanation,
                                source: outcome.source, usage: outcome.usage, repairs: outcome.result.repairs, base: project.revision)
        }
        return true
    }

    /// A change made on this iPhone (transpose), in the same preview.
    func showLocal(_ candidate: Project, rows: [String], explanation: String, base: Int) {
        reset()
        let model = AssistantClaude.preview(candidate, rows: rows, explanation: explanation, source: .offline, usage: nil, repairs: [], base: base)
        request.start(onDevice: true) { model }
    }

    private static func mixOutcome(_ input: MixWordsTask.Input, local: Bool) async throws -> ClaudeOutcome<MixWordsResult> {
        if local, let outcome = try ClaudeRunner.offline(MixWordsTask.self, input: input) { return outcome }
        guard ClaudeAccess.ready else { throw ClaudeTaskError.notConfigured }
        return try await ClaudeRunner.run(MixWordsTask.self, input: input, settings: ClaudeSettings.load())
    }

    private static func preview(_ candidate: Project, rows: [String], explanation: String, source: ClaudeSource, usage: ClaudeUsage?,
                                repairs: [String], base: Int) -> AIPreviewModel {
        AIPreviewModel(title: NSLocalizedString("Claude", comment: "Assistant"), explanation: explanation, costLine: AIPreviewModel.cost(source, usage: usage),
                       repairs: repairs, variants: [AIVariant(label: "A", candidate: candidate, rows: rows)], baseRevision: base)
    }
}

/// 59 · The new-project sheet's first card: a track with Claude, described in words.
struct NewProjectClaudeCard: View {
    var body: some View {
        HStack(spacing: StudioMetrics.compact) {
            Image(systemName: "sparkles").font(.title2.weight(.semibold)).foregroundStyle(Color.ink)
                .frame(width: 52, height: 52)
                .background(Color.mint, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                Text("Track with Claude").font(.headline).foregroundStyle(Color.studioText)
                Text("Describe the song in words: genre, mood, parts.").font(.subheadline).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: StudioMetrics.tight)
            Image(systemName: "chevron.right").foregroundStyle(Color.muted).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
