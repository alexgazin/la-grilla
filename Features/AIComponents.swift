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

    var isWorking: Bool { phase == .working }
    var isFailed: Bool { if case .failed = phase { return true }; return false }

    /// Starts a request; `onDevice` marks the rules on this iPhone (no Claude, nothing to fall back to).
    func start(onDevice: Bool = false, _ work: @escaping @MainActor () async throws -> AIPreviewModel) {
        task?.cancel()
        last = work
        lastOnDevice = onDevice
        self.onDevice = onDevice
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

/// 57 · A request in progress: who works on it, Cancel and, for Claude, the version on this iPhone.
struct AIWorkingCard: View {
    @Bindable var request: AIRequest
    var offline: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            HStack(spacing: StudioMetrics.compact) {
                ProgressView()
                Text(LocalizedStringKey(request.onDevice ? "Working on this iPhone…" : "Claude is thinking…")).font(.subheadline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ai.working")
            HStack {
                Button("Cancel", role: .cancel) { request.cancel() }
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
    /// 58: the selected variant's lime fill slides to the chip chosen next (plan §3a).
    @Namespace private var chipPuck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    }

    private func resultCard(_ preview: AIPreviewModel) -> some View {
        VStack(alignment: .leading, spacing: StudioMetrics.compact) {
            if !preview.explanation.isEmpty {
                Text(verbatim: preview.explanation).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ai.explanation")
            }
            if preview.variants.count > 1 { variantChips(preview) }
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
        return VStack(spacing: StudioMetrics.tight) {
            if slideToApply {
                if variant?.candidate != nil { listenButton(preview) }
                LuzSlideToConfirm(title: applyTitle, identifier: "ai.apply", action: { applyVariant(variant) })
                    .disabled(variant == nil)
            } else {
                HStack(spacing: StudioMetrics.tight) {
                    if variant?.candidate != nil { listenButton(preview) }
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

    private func listenButton(_ preview: AIPreviewModel) -> some View {
        let playing = session.harmonyPreview
        return Button { toggleListening(preview) } label: {
            Label(LocalizedStringKey(playing ? "Stop" : "Listen"), systemImage: playing ? "stop.fill" : "play.fill")
                .glassActionLabel(prominent: false)
        }
        .luzFloatingAction()
        .accessibilityIdentifier("ai.listen")
    }

    private func applyVariant(_ variant: AIVariant?) {
        guard let variant else { return }
        session.endHarmonyPreview()
        if apply(variant) { request.reset() }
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
        if session.harmonyPreview { play(preview) }
    }

    private func toggleListening(_ preview: AIPreviewModel) {
        if session.harmonyPreview { session.endHarmonyPreview(); return }
        play(preview)
    }

    /// Plays the selected variant: over its own bars when the screen says which, else from the part being worked on.
    private func play(_ preview: AIPreviewModel) {
        guard preview.variants.indices.contains(request.selected) else { return }
        let variant = preview.variants[request.selected]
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
struct AIConsentSheet: View {
    let scope: ClaudeDataScope
    var allow: () -> Void
    var cancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.compact) {
                    Image(systemName: "hand.raised.circle").font(.largeTitle).foregroundStyle(Color.mint).accessibilityHidden(true)
                    Text("Send this to Claude?").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text("This feature sends the following to Claude, an AI by Anthropic:").font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(scope.titles, id: \.self) { title in Label(Self.title(title), systemImage: "arrow.up.circle").font(.footnote) }
                    // 60 · "Words" (manager D4): what Claude writes, and that your own words go only when you ask.
                    if scope.contains(.words) {
                        Text(WholeSongStrings.t("Claude writes a lyrics draft from your description, genre and mood. Your own lyrics go to Claude only when you ask a feature that reads them. The draft is yours to change."))
                            .font(.footnote).foregroundStyle(Color.studioText).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ai.scope.words")
                    }
                    Text("Never sent: audio, the project name, your name, contacts or other projects. You can withdraw this in Settings › Claude.")
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(StudioMetrics.section)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // 58: a partial-detent sheet shows the system glass; the buttons float on a bar without a fill.
            .safeAreaBar(edge: .bottom) { buttons }
        }
        .presentationDetents([.medium, .large])
    }

    /// A kind's line: 60's lines (Words, the honest lyrics line) from `WholeSong.strings`, the others
    /// from the main table.
    static func title(_ key: String) -> String {
        let missing = "\u{1}"
        let own = Bundle.main.localizedString(forKey: key, value: missing, table: WholeSongStrings.table)
        return own == missing ? Bundle.main.localizedString(forKey: key, value: key, table: nil) : own
    }

    private var buttons: some View {
        VStack(spacing: StudioMetrics.tight) {
            Button { AIConsent.grant(scope); allow() } label: { Text("Allow and continue").glassActionLabel(prominent: true) }
                .luzFloatingAction(prominent: true).accessibilityIdentifier("ai.scope.allow")
            Button { cancel() } label: { Text("Not now").glassActionLabel(prominent: false) }
                .luzFloatingAction().accessibilityIdentifier("ai.scope.later")
        }
        .padding(.horizontal, StudioMetrics.section)
        .padding(.vertical, StudioMetrics.tight)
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
    /// Shows the scope consent sheet when a request needs it and reruns the request after "Allow".
    func aiConsent(_ request: AIRequest) -> some View {
        sheet(isPresented: Binding(get: { request.consentNeeded != nil }, set: { if !$0 { request.consentNeeded = nil } })) {
            if let scope = request.consentNeeded {
                AIConsentSheet(scope: scope, allow: { request.consentNeeded = nil; request.retry() }, cancel: { request.consentNeeded = nil })
            }
        }
    }
}
