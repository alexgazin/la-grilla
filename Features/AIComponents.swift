import SwiftUI
import MusicDomain

/// 57 · One proposal to preview: what it changes, how to hear it, and how to apply it.
struct AIVariant: Identifiable {
    let id = UUID()
    /// "A", "B", "C" or a short name.
    var label: String
    /// The song with this variant applied (nil for proposals applied by `apply` alone).
    var candidate: Project?
    /// What changes, one line each.
    var rows: [String]
}

/// 57 · The shared preview of every AI feature (Claude or the rules on this iPhone).
struct AIPreviewModel {
    var title: String
    var explanation: String
    var costLine: String
    var repairs: [String]
    var variants: [AIVariant]
    var baseRevision: Int

    static func cost(_ source: ClaudeSource, usage: ClaudeUsage?) -> String {
        switch source {
        case .offline: return AICost.free
        case .fixture: return NSLocalizedString("Test answer", comment: "AI cost")
        case .claude(let model):
            let dollars = usage?.dollars ?? 0
            return String(format: NSLocalizedString("Claude · %@ · about $%.3f", comment: "AI cost"), NSLocalizedString(model.title, comment: "AI model"), dollars)
        }
    }

    /// 66 · Who made the preview. Every feature builds its price line with `cost(_:usage:)`, where
    /// the rules on this iPhone are "On this iPhone · free"; the canned UI-test answer stands for Claude.
    var origin: AIOrigin { costLine == AICost.free ? .onDevice : .claude }
}

/// 66 · Claude (Anthropic) or the rules on this iPhone.
enum AIOrigin: Equatable { case claude, onDevice }

/// 66 · Who made a result, said quietly wherever it is shown: "Claude · Anthropic" (Anthropic's
/// Usage Policy: people know they are dealing with an AI) or "On this iPhone" (the local planner,
/// never mistaken for Claude). Text, not a bare sparkle.
struct AIOriginMark: View {
    let origin: AIOrigin

    var body: some View {
        Label {
            Text(verbatim: origin == .claude ? ClaudeDisclosure.mark : AIStrings.t(ClaudeDisclosure.onDevice))
        } icon: {
            Image(systemName: origin == .claude ? "sparkle" : "iphone").accessibilityHidden(true)
        }
        .labelStyle(.titleAndIcon)
        .font(.caption.weight(.semibold))
        .foregroundStyle(Color.muted)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(AIStrings.t(origin == .claude ? ClaudeDisclosure.markSpoken : ClaudeDisclosure.onDeviceSpoken)))
        // 84: a line to read. Without the trait it counts as something to touch, 15 pt high (the audit of the Assistant's screen).
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier(origin == .claude ? "ai.mark.claude" : "ai.mark.local")
    }
}

/// 57 · What a request costs, said before it is sent: free on this iPhone, or Claude's price.
enum AICost {
    static var free: String { NSLocalizedString("On this iPhone · free", comment: "AI cost") }

    /// "Claude · Best (Opus) · about $0.068" for one request of this kind; nil when Claude isn't connected.
    static func estimate(_ profile: ClaudeTaskProfile) -> String? {
        let settings = ClaudeSettings.load()
        guard ClaudeRunner.fixture || ClaudeTransport.isConfigured(settings) else { return nil }
        let model = ClaudePipeline.model(for: profile, chosen: settings.model, everyTask: UserDefaults.standard.bool(forKey: ClaudeRunner.everyTaskKey))
        let price = model.pricePerMillion
        // A typical request, as in the composer: about 4 500 tokens in and half the answer budget out.
        let output = Double(min(2500, profile.maxTokens / 2))
        let dollars = (4500 * price.input + output * price.output) / 1_000_000
        return String(format: NSLocalizedString("Claude · %@ · about $%.3f", comment: "AI cost"), NSLocalizedString(model.title, comment: "AI model"), dollars)
    }
}

/// 57 · Runs one AI request for a view: working, failed (with an offline way out), or a preview.
@MainActor @Observable final class AIRequest {
    enum Phase: Equatable { case idle, working, failed(String), ready }
    private(set) var phase: Phase = .idle
    private(set) var preview: AIPreviewModel?
    /// True while the rules on this iPhone work (rather than Claude).
    private(set) var onDevice = false
    /// The kinds of data the request still needs consent for.
    var consentNeeded: ClaudeDataScope?
    var selected = 0
    var variation = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var last: (@MainActor () async throws -> AIPreviewModel)?
    @ObservationIgnored private var lastOnDevice = false
    /// 66 · When the request started, for the working card's status line.
    @ObservationIgnored private(set) var startedAt = Date()

    var isWorking: Bool { phase == .working }
    var isFailed: Bool { if case .failed = phase { return true }; return false }

    /// Starts a request; `onDevice` marks the rules on this iPhone (no Claude, nothing to fall back to).
    func start(onDevice: Bool = false, _ work: @escaping @MainActor () async throws -> AIPreviewModel) {
        task?.cancel()
        last = work
        lastOnDevice = onDevice
        self.onDevice = onDevice
        startedAt = Date()
        phase = .working
        task = Task { @MainActor in
            do {
                let model = try await work()
                try Task.checkCancellation()
                preview = model; selected = 0; phase = .ready
                Luz.Haptics.success()
            } catch is CancellationError {
            } catch {
                // A cancelled request can still end with its own error (URLSession throws
                // URLError.cancelled, not CancellationError); it must not replace the request
                // that took its place, or bring back an error after Cancel.
                guard !Task.isCancelled else { return }
                if let scope = (error as? ClaudeTaskError)?.missingScope { consentNeeded = scope; phase = .idle } else { phase = .failed(error.localizedDescription) }
            }
        }
    }
    /// Runs the last request again (after consent, or "Try again" with a new variation).
    func retry(newVariation: Bool = false) {
        if newVariation { variation += 1 }
        if let last { start(onDevice: lastOnDevice, last) }
    }
    func cancel() { task?.cancel(); phase = .idle }
    func reset() { task?.cancel(); preview = nil; phase = .idle; selected = 0; variation = 0 }
    /// Shows a preview made on this iPhone. A request still running is cancelled, so its answer
    /// cannot replace this preview after the musician has listened to it (Apply writes what's shown).
    func show(_ model: AIPreviewModel) { task?.cancel(); preview = model; selected = 0; phase = .ready }
}

// MARK: - The request block

/// 57 · The request block of every AI sheet, right under its parameters: the primary Make (on
/// this iPhone, free) and the Claude alternative, each with its price. Make is the screen's one
/// prominent action until a preview is on screen; then Apply is. While a request runs or after
/// it failed the result panel takes over (Cancel, Retry, "Do it on this iPhone").
struct AIRunControls: View {
    @Bindable var request: AIRequest
    /// Identifiers: "<prefix>.make" and "<prefix>.claude".
    let prefix: String
    /// Make's identifier when the screen had its own before (default "<prefix>.make").
    var makeIdentifier: String? = nil
    var makeTitle: LocalizedStringKey? = nil
    var makeSymbol = "iphone"
    /// The price under Make (default: "On this iPhone · free").
    var makeCost: String? = nil
    /// One more line under Make's price (what it checks or sends).
    var makeNote: LocalizedStringKey? = nil
    var claudeTitle: LocalizedStringKey = "More ideas with Claude"
    /// The Claude task behind the second button, for the price shown before asking.
    var claudeProfile: ClaudeTaskProfile? = nil
    /// Said instead of a price when Claude isn't connected (default: how to connect it).
    var claudeFallback: String? = nil
    /// One more line under Claude's price (what is sent).
    var claudeNote: LocalizedStringKey? = nil
    var disabled = false
    /// Generators remake on every change: once variants are on screen, Make steps aside.
    var hidesMakeWithPreview = false
    /// For screens that keep their own result: whether one is on screen (default: the request's preview).
    var showsPreview: Bool? = nil
    var make: (() -> Void)? = nil
    var claude: (() -> Void)? = nil
    @State private var estimate: String?

    private var previewShown: Bool { showsPreview ?? (request.phase == .ready) }
    private var visible: Bool { request.phase == .idle || request.phase == .ready }

    var body: some View {
        if visible {
            VStack(spacing: StudioMetrics.compact) {
                if let make, let makeTitle, !(hidesMakeWithPreview && previewShown) { makeBlock(make, title: makeTitle) }
                if let claude { claudeBlock(claude) }
            }
            .frame(maxWidth: .infinity)
            .onAppear { if let claudeProfile { estimate = AICost.estimate(claudeProfile) } }
        }
    }

    /// 58: the request block floats on glass; Make is the lime action until a preview is shown.
    private func makeBlock(_ action: @escaping () -> Void, title: LocalizedStringKey) -> some View {
        VStack(spacing: StudioMetrics.micro) {
            Button(action: action) { Label(title, systemImage: makeSymbol).glassActionLabel(prominent: !previewShown) }
                .luzFloatingAction(prominent: !previewShown)
                .disabled(disabled)
                .accessibilityIdentifier(makeIdentifier ?? "\(prefix).make")
            AICostCaption(text: makeCost ?? AICost.free, note: makeNote)
        }
    }

    private func claudeBlock(_ action: @escaping () -> Void) -> some View {
        let connect = NSLocalizedString("Connect Claude: add your key or the server", comment: "AI cost")
        return VStack(spacing: StudioMetrics.micro) {
            Button(action: action) { Label(claudeTitle, systemImage: "sparkles").glassActionLabel(prominent: false) }
                .luzFloatingAction()
                .disabled(disabled)
                .accessibilityIdentifier("\(prefix).claude")
            AICostCaption(text: estimate ?? claudeFallback ?? connect, note: claudeNote)
        }
    }
}

/// 57 · The price of an action, centred under its button, with an optional note.
struct AICostCaption: View {
    let text: String
    var note: LocalizedStringKey? = nil

    var body: some View {
        VStack(spacing: StudioMetrics.micro) {
            Text(verbatim: text).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
            if let note { Text(note).font(.caption).foregroundStyle(Color.muted) }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ai.estimate")
    }
}

/// 57 · What an AI sheet works on, first on the sheet: "Bars 5–8 · Verse".
struct AIScopeLine: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "rectangle.dashed").foregroundStyle(Color.mint).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 57 · The promise at the foot of every AI sheet.
struct AIUndoNote: View {
    var text: LocalizedStringKey = "Nothing changes until you apply. One Undo brings it back."

    var body: some View {
        Text(text).font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// 57 · After Claude answered on a screen that also works on this iPhone: another answer, or
/// back to the free version.
struct AIAgainRow: View {
    let again: () -> Void
    let offline: () -> Void

    var body: some View {
        HStack {
            Button(action: again) { Label("Try again", systemImage: "arrow.clockwise") }
                .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.again")
            Spacer(minLength: StudioMetrics.tight)
            Button(action: offline) { Label("Do it on this iPhone", systemImage: "iphone") }
                .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.offline")
        }
        .font(StudioTypography.action)
    }
}

// MARK: - Working, failed, preview

/// 57 · A request in progress: who works on it, Stop and, for Claude, the version on this iPhone.
/// 66: who works is marked ("Claude · Anthropic" or "On this iPhone") and the line says what is
/// being done for this feature ("Claude is rewriting the chosen bars…"), never "Processing…".
struct AIWorkingCard: View {
    @Bindable var request: AIRequest
    var offline: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            AIOriginMark(origin: request.onDevice ? .onDevice : .claude)
            HStack(spacing: StudioMetrics.compact) {
                ProgressView()
                TimelineView(.periodic(from: request.startedAt, by: 0.5)) { context in
                    Text(verbatim: AIStrings.t(Self.status(onDevice: request.onDevice, started: request.startedAt, now: context.date)))
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ai.working")
            HStack {
                Button(role: .cancel) { request.cancel() } label: { Label(AIStrings.t("Stop"), systemImage: "stop.circle") }
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.cancel")
                Spacer(minLength: StudioMetrics.tight)
                if let offline, !request.onDevice {
                    Button { request.cancel(); offline() } label: { Label("Do it on this iPhone", systemImage: "iphone") }
                        .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.offline")
                }
            }
            .font(StudioTypography.action)
        }
        .padding(StudioMetrics.compact)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StudioSurface())
    }

    /// The status key: the Claude task on its way (the runner says which), else the request's own clock.
    static func status(onDevice: Bool, started: Date, now: Date) -> String {
        guard !onDevice else { return ClaudeProgress.status(task: nil, elapsed: 0) }
        if let current = ClaudeActivity.shared.current {
            return ClaudeProgress.status(task: current.task, elapsed: now.timeIntervalSince(current.started))
        }
        return ClaudeProgress.status(task: "", elapsed: now.timeIntervalSince(started))
    }
}

/// 57 · A request that failed: what happened, Retry and the version on this iPhone.
struct AIFailureCard: View {
    let message: String
    let retry: () -> Void
    var offline: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Text(verbatim: message).font(.footnote).foregroundStyle(Color.record)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("ai.error")
            HStack {
                Button(action: retry) { Label("Retry", systemImage: "arrow.clockwise") }
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.again")
                Spacer(minLength: StudioMetrics.tight)
                if let offline {
                    Button(action: offline) { Label("Do it on this iPhone", systemImage: "iphone") }
                        .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.offline")
                }
            }
            .font(StudioTypography.action)
        }
        .padding(StudioMetrics.compact)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StudioSurface())
    }
}

/// 57 · Request → working → preview → apply, the same for every AI feature.
struct AIResultPanel: View {
    @Bindable var session: Session
    @Bindable var request: AIRequest
    /// Runs the version on this iPhone (shown on failure, and as a choice while Claude works).
    var offline: (() -> Void)?
    /// Applies the selected variant; returns false to keep the preview open.
    var apply: (AIVariant) -> Bool
    var applyTitle: LocalizedStringKey = "Apply"
    /// Plays a variant over the bars it changes (default: the part being worked on). Called to
    /// start or switch playback, never to stop it.
    var listen: ((AIVariant) -> Void)? = nil
    /// 58-LG §3а: an apply that replaces the whole song (Restyle) slides to confirm, on its own row.
    /// VoiceOver and UI tests get one "ai.apply" button, so a single touch confirms there.
    var slideToApply = false
    /// 59: more of the review inside the result card, under the change rows (the Assistant's
    /// instrument chips).
    var details: AnyView? = nil
    /// 66: the bars the request worked on, for the strip of changed bars (nil: the whole song).
    var scope: ClosedRange<Int>? = nil
    /// 58: the selected variant's lime fill slides to the chip chosen next (plan §3a).
    @Namespace private var chipPuck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 66: what the selected variant changes, worked out once per variant off the main thread.
    @State private var change: (variant: UUID, summary: AIChangeSummary)?
    /// 66: which side of the A/B comparison is playing.
    @State private var playingSide: ABSide?
    enum ABSide { case before, after }

    var body: some View {
        switch request.phase {
        case .working: AIWorkingCard(request: request, offline: offline)
        case .failed(let message): AIFailureCard(message: message, retry: { request.retry() }, offline: offline)
        case .ready: if let preview = request.preview { previewView(preview) }
        case .idle: EmptyView()
        }
    }

    /// 58: the result stays a solid card, legible over any sheet; Listen and Apply float on glass under it.
    private func previewView(_ preview: AIPreviewModel) -> some View {
        VStack(alignment: .leading, spacing: StudioMetrics.compact) {
            resultCard(preview)
            buttons(preview)
        }
        .task(id: selectedVariant(preview)?.id) { await workOutChange(preview) }
        .onDisappear { AIDiffHighlight.shared.clear() }
    }

    private func selectedVariant(_ preview: AIPreviewModel) -> AIVariant? {
        preview.variants.indices.contains(request.selected) ? preview.variants[request.selected] : nil
    }

    /// 66: the selected variant against the song as it is (only while the preview still fits it).
    private func workOutChange(_ preview: AIPreviewModel) async {
        guard let variant = selectedVariant(preview), let candidate = variant.candidate, preview.baseRevision == session.project.revision else {
            change = nil; AIDiffHighlight.shared.clear(); return
        }
        if let change, change.variant == variant.id { AIDiffHighlight.shared.show(change.summary.changedBars.map(\.index)); return }
        let source = session.project, scope = scope
        let summary = await Task.detached(priority: .userInitiated) { AIChangeSummary(before: source, after: candidate, scope: scope) }.value
        guard !Task.isCancelled else { return }
        change = (variant.id, summary)
        AIDiffHighlight.shared.show(summary.changedBars.map(\.index))
    }

    private func resultCard(_ preview: AIPreviewModel) -> some View {
        VStack(alignment: .leading, spacing: StudioMetrics.compact) {
            // 66: who made it, always (Anthropic Usage Policy; the local planner says so too).
            AIOriginMark(origin: preview.origin)
            if !preview.explanation.isEmpty {
                Text(verbatim: preview.explanation).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ai.explanation")
            }
            if preview.variants.count > 1 { variantChips(preview) }
            if let change, change.variant == selectedVariant(preview)?.id { AIChangePreview(summary: change.summary) }
            changeRows(preview)
            if let details { details }
            WordsRepairs(repairs: preview.repairs)
            Text(verbatim: preview.costLine).font(.caption.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("ai.cost")
        }
        .padding(StudioMetrics.compact)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StudioSurface())
    }

    private func variantChips(_ preview: AIPreviewModel) -> some View {
        ChipFlow {
            ForEach(Array(preview.variants.enumerated()), id: \.element.id) { index, variant in
                variantChip(variant, index: index, preview: preview)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Variants"))
    }

    private func variantChip(_ variant: AIVariant, index: Int, preview: AIPreviewModel) -> some View {
        let on = request.selected == index
        let shape = RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)
        return Button { select(index, in: preview) } label: {
            Text(verbatim: variant.label).font(.system(.subheadline, design: .rounded, weight: .bold))
                .padding(.horizontal, StudioMetrics.compact)
                .frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
                .foregroundStyle(on ? Color.ink : Color.studioText)
                .background {
                    shape.fill(Color.raised)
                    if on { shape.fill(Color.mint).matchedGeometryEffect(id: "variant", in: chipPuck) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ai.variant.\(index)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func changeRows(_ preview: AIPreviewModel) -> some View {
        if preview.variants.indices.contains(request.selected) {
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                ForEach(Array(preview.variants[request.selected].rows.enumerated()), id: \.offset) { index, row in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(Color.mint).frame(width: 5, height: 5).accessibilityHidden(true)
                        Text(verbatim: row).font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }.accessibilityIdentifier("ai.row.\(index)")
                }
            }
        }
    }

    private func buttons(_ preview: AIPreviewModel) -> some View {
        let variant = preview.variants.indices.contains(request.selected) ? preview.variants[request.selected] : nil
        let audible = variant?.candidate != nil
        return VStack(spacing: StudioMetrics.tight) {
            // 66: A/B — the song as it is, then the proposal, over the same bars.
            if slideToApply {
                if audible { listenRow(preview) }
                LuzSlideToConfirm(title: applyTitle, identifier: "ai.apply", action: { applyVariant(variant) })
                    .disabled(variant == nil)
            } else if audible, comparable(preview) {
                listenRow(preview)
                applyButton(variant)
            } else {
                HStack(spacing: StudioMetrics.tight) {
                    if audible { listenButton(.after, preview, single: true) }
                    applyButton(variant)
                }
            }
            HStack {
                Button { session.endHarmonyPreview(); request.retry(newVariation: true) } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.again")
                Spacer(minLength: StudioMetrics.tight)
                Button("Discard") { session.endHarmonyPreview(); request.reset() }
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.discard")
            }
            .font(StudioTypography.action)
        }
    }

    /// A needs the same bars in the song as it is (a continuation adds bars, so it has only B).
    private func listenRow(_ preview: AIPreviewModel) -> some View {
        let comparable = comparable(preview)
        return HStack(spacing: StudioMetrics.tight) {
            if comparable { listenButton(.before, preview) }
            listenButton(.after, preview, single: !comparable)
        }
    }

    private func comparable(_ preview: AIPreviewModel) -> Bool {
        guard let candidate = selectedVariant(preview)?.candidate else { return false }
        return candidate.length == session.project.length && preview.baseRevision == session.project.revision
    }

    /// "A · Before" plays the song as it is, "B · After" the proposal ("ai.listen", as before).
    private func listenButton(_ side: ABSide, _ preview: AIPreviewModel, single: Bool = false) -> some View {
        let playing = session.harmonyPreview && (playingSide ?? .after) == side
        let title = playing ? "Stop" : side == .before ? "A · Before" : single ? "Listen" : "B · After"
        return Button { toggleListening(side, preview) } label: {
            Label(AIStrings.t(title), systemImage: playing ? "stop.fill" : "play.fill")
                .glassActionLabel(prominent: false)
        }
        .luzFloatingAction()
        .accessibilityIdentifier(side == .before ? "ai.listen.a" : "ai.listen")
    }

    private func applyVariant(_ variant: AIVariant?) {
        guard let variant else { return }
        session.endHarmonyPreview()
        let summary = change?.variant == variant.id ? change?.summary : nil
        if apply(variant) {
            // 66: one Undo, then a short "What changed" (bars, chords, parts), longer than a plain toast.
            if variant.candidate != nil, let summary, !summary.isEmpty { session.showChangeSummary(summary.applied) }
            request.reset()
        }
    }

    private func applyButton(_ variant: AIVariant?) -> some View {
        Button { applyVariant(variant) } label: { Label(applyTitle, systemImage: "checkmark").glassActionLabel(prominent: true) }
            .luzFloatingAction(prominent: true)
            .disabled(variant == nil)
            .accessibilityIdentifier("ai.apply")
    }

    private func select(_ index: Int, in preview: AIPreviewModel) {
        withAnimation(reduceMotion ? nil : Luz.Motion.morph) { request.selected = index }
        Luz.Haptics.selection()
        // While one variant plays, choosing another plays that one instead.
        if session.harmonyPreview, playingSide != .before { play(preview) }
    }

    private func toggleListening(_ side: ABSide, _ preview: AIPreviewModel) {
        if session.harmonyPreview, (playingSide ?? .after) == side { session.stopPreview(); return }
        playingSide = side
        play(preview, original: side == .before)
    }

    /// Plays the selected variant (or, for A, the song as it is now over the same bars): over its
    /// own bars when the screen says which, else from the part being worked on.
    private func play(_ preview: AIPreviewModel, original: Bool = false) {
        guard preview.variants.indices.contains(request.selected) else { return }
        var variant = preview.variants[request.selected]
        if original {
            guard variant.candidate != nil else { return }
            variant = AIVariant(label: "A", candidate: session.project, rows: [])
        }
        if let listen { listen(variant); return }
        guard let candidate = variant.candidate else { return }
        let target = session.section.id
        let part = candidate.sections.contains { section in section.id == target } ? target : (candidate.sections.first?.id ?? target)
        session.previewAssistant(candidate, wholeSong: false, sectionID: part)
    }
}

// MARK: - Chips that wrap

/// 57 · Lays chips out in rows that wrap, so long Russian labels never scroll away or truncate.
struct ChipFlow: Layout {
    var spacing: CGFloat = StudioMetrics.tight

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        let rows = arrange(width: limit, subviews: subviews)
        let used = rows.map(\.width).max() ?? 0
        let height = rows.reduce(CGFloat(0)) { total, row in total + row.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: limit.isFinite ? limit : used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            // A chip wider than the line wraps its own text instead.
            if size.width > width { size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width { rows.append(Row()) }
            let last = rows.count - 1
            rows[last].width += (rows[last].items.isEmpty ? 0 : spacing) + size.width
            rows[last].height = max(rows[last].height, size.height)
            rows[last].items.append((index: index, size: size))
        }
        return rows.filter { row in !row.items.isEmpty }
    }
}

// MARK: - Consent

/// 57 · Asks once for a new kind of data (notes, lyrics, a photo, style memory) before it is sent.
/// 66 · App Store 5.1.2(i): before anything goes, the sheet says who gets it (Claude, an AI by
/// Anthropic), what is sent and never sent, where it goes (the La Grilla server or Anthropic
/// directly), how long it is kept and that it trains no model, links both privacy policies and
/// says how to take it back. Two choices: "Send to Claude" or "Not now — on this iPhone", which
/// runs the feature's own version here (5.1.1(ii), (iv): declining keeps the app useful).
struct AIConsentSheet: View {
    let scope: ClaudeDataScope
    /// The feature has a version on this iPhone: "Not now — on this iPhone" runs it (via `cancel`).
    var onDevice: Bool = false
    var allow: () -> Void
    var cancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.compact) {
                    Image(systemName: "hand.raised.circle").font(.largeTitle).foregroundStyle(Color.mint).accessibilityHidden(true)
                    Text(AIStrings.t(ClaudeDisclosure.title)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("ai.consent.title")
                    AIOriginMark(origin: .claude)
                    AIConsentFacts(scope: scope)
                }
                .padding(StudioMetrics.section)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // 58: a partial-detent sheet shows the system glass; the buttons float on a bar without a fill.
            .safeAreaBar(edge: .bottom) { buttons }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(false)
    }

    /// A kind's line: 60's lines (Words, the honest lyrics line) from `WholeSong.strings`, 66's from
    /// `AI.strings`, the others from the main table.
    static func title(_ key: String) -> String {
        let missing = "\u{1}"
        for table in [WholeSongStrings.table, AIStrings.table] {
            let own = Bundle.main.localizedString(forKey: key, value: missing, table: table)
            if own != missing { return own }
        }
        return Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }

    private var buttons: some View {
        VStack(spacing: StudioMetrics.tight) {
            Button { AIConsent.grant(scope); allow() } label: { Text(AIStrings.t(ClaudeDisclosure.send)).glassActionLabel(prominent: true) }
                .luzFloatingAction(prominent: true).accessibilityIdentifier("ai.scope.allow")
            Button { cancel() } label: {
                Text(AIStrings.t(onDevice ? ClaudeDisclosure.notNowOnDevice : ClaudeDisclosure.notNow)).glassActionLabel(prominent: false)
            }
            .luzFloatingAction().accessibilityIdentifier("ai.scope.later")
        }
        .padding(.horizontal, StudioMetrics.section)
        .padding(.vertical, StudioMetrics.tight)
    }
}

/// 66 · The facts of the consent (the sheet and the composer's first screen say the same): what
/// is sent, what never is, where it goes, retention and training, the two privacy policies and
/// how to take it back.
struct AIConsentFacts: View {
    let scope: ClaudeDataScope

    /// The La Grilla server (test access or an access code) unless the musician's own key is used.
    private var throughServer: Bool { ClaudeSettings.load().effective.route == .server }
    private var russian: Bool { Locale.current.language.languageCode?.identifier == "ru" }

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Text(AIStrings.t(ClaudeDisclosure.lead)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                ForEach(Array(ClaudeDisclosure.sent(scope).enumerated()), id: \.offset) { index, key in
                    Label(AIConsentSheet.title(key), systemImage: "arrow.up.circle").font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ai.consent.sent.\(index)")
                }
            }
            // 60 · "Words" (manager D4): what Claude writes, and that your own words go only when you ask.
            if scope.contains(.words) {
                Text(WholeSongStrings.t("Claude writes a lyrics draft from your description, genre and mood. Your own lyrics go to Claude only when you ask a feature that reads them. The draft is yours to change."))
                    .font(.footnote).foregroundStyle(Color.studioText).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ai.scope.words")
            }
            fact(ClaudeDisclosure.neverSent(scope), symbol: "lock.circle", identifier: "ai.consent.never")
            fact(ClaudeDisclosure.destination(throughServer: throughServer), symbol: "server.rack", identifier: "ai.consent.where")
            fact(ClaudeDisclosure.retention(throughServer: throughServer), symbol: "clock.arrow.circlepath", identifier: "ai.consent.retention")
            fact(ClaudeDisclosure.withdraw, symbol: "arrow.uturn.backward.circle", identifier: "ai.consent.withdraw-note")
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                Link(AIStrings.t(ClaudeDisclosure.ourPolicy), destination: ClaudeDisclosure.privacyPolicy(russian: russian))
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.consent.policy")
                Link(AIStrings.t(ClaudeDisclosure.anthropicPolicy), destination: ClaudeDisclosure.anthropicPrivacy)
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("ai.consent.anthropic-policy")
            }
            .font(.footnote.weight(.semibold))
        }
    }

    private func fact(_ key: String, symbol: String, identifier: String) -> some View {
        Label(AIStrings.t(key), systemImage: symbol)
            .font(.footnote).foregroundStyle(Color.studioText).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }
}

/// 66 · What a proposal changes before Apply: the scope's bars on a strip that wraps, changed bars
/// outlined, the old chord struck through above the new one; then the lines worked out from the
/// two songs (the truth beside the answer's own words).
struct AIChangePreview: View {
    let summary: AIChangeSummary

    var body: some View {
        let bars = summary.displayBars()
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            if bars.contains(where: \.changed) {
                ChipFlow(spacing: 6) {
                    ForEach(bars) { bar in AIDiffBarCell(bar: bar) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(AIStrings.t("Changed bars")))
                .accessibilityIdentifier("ai.diff")
            }
            ForEach(Array(summary.lines.prefix(4).enumerated()), id: \.offset) { index, line in
                Text(verbatim: line).font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ai.diff.line.\(index)")
            }
        }
    }
}

/// 66 · The bars the proposal on screen changes, for the grid under a half-height sheet: the
/// musician sees the diff in the song's own bars before Apply. Set while a preview is shown,
/// cleared when it goes.
@MainActor @Observable final class AIDiffHighlight {
    static let shared = AIDiffHighlight()
    private(set) var bars: [Int] = []
    func show(_ bars: [Int]) { if self.bars != bars { self.bars = bars } }
    func clear() { if !bars.isEmpty { bars = [] } }

    struct Run: Hashable { var start: Int; var count: Int }

    /// Consecutive bars as one run.
    var runs: [Run] {
        var result: [Run] = []
        for bar in bars.sorted() {
            if let last = result.last, last.start + last.count == bar { result[result.count - 1].count += 1 }
            else { result.append(Run(start: bar, count: 1)) }
        }
        return result
    }
}

/// 66 · The outlines on the grid's timeline: one lime frame per run of changed bars. Drawn over
/// the lanes, never in the way of a touch.
struct AIDiffGridOutline: View {
    let barWidth: CGFloat
    let top: CGFloat
    let height: CGFloat

    var body: some View {
        let runs = AIDiffHighlight.shared.runs
        ZStack(alignment: .topLeading) {
            ForEach(runs, id: \.self) { run in
                let shape = RoundedRectangle(cornerRadius: Luz.Radius.key, style: .continuous)
                shape.fill(Color.mint.opacity(0.10))
                    .overlay(shape.strokeBorder(Color.mint, lineWidth: 2))
                    .frame(width: max(2, CGFloat(run.count) * barWidth - 4), height: max(0, height))
                    // The lanes start under the 28 pt ruler, as the playhead's line does.
                    .offset(x: CGFloat(run.start) * barWidth + 2, y: 28 + top)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 66 · One bar of the strip.
struct AIDiffBarCell: View {
    let bar: AIChangeSummary.Bar

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: String(bar.index + 1)).font(.caption2.monospacedDigit()).foregroundStyle(Color.muted)
            if bar.chordsChanged, !bar.before.isEmpty {
                Text(verbatim: bar.before.joined(separator: " ")).font(.caption2).strikethrough().foregroundStyle(Color.muted)
            }
            Text(verbatim: bar.after.isEmpty ? "—" : bar.after.joined(separator: " "))
                .font(.caption.weight(bar.changed ? .semibold : .regular))
                .foregroundStyle(bar.changed ? Color.harmony : Color.muted)
        }
        .padding(6)
        .frame(minWidth: 52, minHeight: StudioMetrics.hitTarget, alignment: .topLeading)
        .background(shape.fill(Color.raised.opacity(bar.changed ? 1 : 0.45)))
        .overlay(shape.strokeBorder(bar.changed ? Color.mint : Color.clear, lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
        .accessibilityValue(Text(AIStrings.t(bar.changed ? "changed" : "unchanged")))
        .accessibilityIdentifier("ai.diff.bar.\(bar.index)")
    }

    private var spoken: String {
        let number = Int64(bar.index + 1)
        guard bar.changed else { return AIStrings.t("Bar %lld", number) }
        if bar.chordsChanged {
            let before = bar.before.isEmpty ? "—" : bar.before.joined(separator: " "), after = bar.after.isEmpty ? "—" : bar.after.joined(separator: " ")
            return AIStrings.t("Bar %lld: %@ becomes %@", number, before, after)
        }
        return AIStrings.t("Bar %lld", number) + ": " + AIStrings.t("changes in %@", bar.parts.map(AIChangeSummary.partName).joined(separator: ", "))
    }
}

// MARK: - 58 · Floating actions on glass

/// 58 · A button of the floating layer (plan §3): the screen's one lime action, or regular glass.
/// The same as `luzFloatingAction(prominent:)` outside Jam and Perform; sheets are never solid.
extension View {
    /// The label of a floating action: full width and 48 pt, ink on lime or the primary style on glass.
    func glassActionLabel(prominent: Bool) -> some View {
        font(StudioTypography.action)
            .foregroundStyle(prominent ? AnyShapeStyle(Color.ink) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
    }
}

extension View {
    /// Shows the scope consent sheet when a request needs it and reruns the request after "Send to
    /// Claude". 66 · With `offline`, the second button reads "Not now — on this iPhone" and runs the
    /// feature's own version here, so declining never leaves the musician with nothing.
    func aiConsent(_ request: AIRequest, offline: (() -> Void)? = nil) -> some View {
        sheet(isPresented: Binding(get: { request.consentNeeded != nil }, set: { if !$0 { request.consentNeeded = nil } })) {
            if let scope = request.consentNeeded {
                AIConsentSheet(scope: scope, onDevice: offline != nil,
                               allow: { request.consentNeeded = nil; request.retry() },
                               cancel: {
                                   request.consentNeeded = nil
                                   if let offline { request.reset(); offline() }
                               })
            }
        }
    }
}
