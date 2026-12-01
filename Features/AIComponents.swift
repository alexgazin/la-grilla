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
        case .offline: return NSLocalizedString("On this iPhone · free", comment: "AI cost")
        case .fixture: return NSLocalizedString("Test answer", comment: "AI cost")
        case .claude(let model):
            let dollars = usage?.dollars ?? 0
            return String(format: NSLocalizedString("Claude · %@ · about $%.3f", comment: "AI cost"), NSLocalizedString(model.title, comment: "AI model"), dollars)
        }
    }
}

/// 57 · Runs one AI request for a view: working, failed (with an offline way out), or a preview.
@MainActor @Observable final class AIRequest {
    enum Phase: Equatable { case idle, working, failed(String), ready }
    private(set) var phase: Phase = .idle
    private(set) var preview: AIPreviewModel?
    /// The kinds of data the request still needs consent for.
    var consentNeeded: ClaudeDataScope?
    var selected = 0
    var variation = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var last: (@MainActor () async throws -> AIPreviewModel)?

    var isWorking: Bool { phase == .working }

    func start(_ work: @escaping @MainActor () async throws -> AIPreviewModel) {
        task?.cancel()
        last = work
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
        if let last { start(last) }
    }
    func cancel() { task?.cancel(); phase = .idle }
    func reset() { task?.cancel(); preview = nil; phase = .idle; selected = 0; variation = 0 }
    func show(_ model: AIPreviewModel) { preview = model; selected = 0; phase = .ready }
}

/// 57 · Request → working → preview → apply, the same for every AI feature.
struct AIResultPanel: View {
    @Bindable var session: Session
    @Bindable var request: AIRequest
    /// Runs the version on this iPhone (shown on failure, and as a choice while working).
    var offline: (() -> Void)?
    /// Applies the selected variant; returns false to keep the preview open.
    var apply: (AIVariant) -> Bool
    var applyTitle: LocalizedStringKey = "Apply"

    var body: some View {
        switch request.phase {
        case .working: working
        case .failed(let message): failure(message)
        case .ready: if let preview = request.preview { previewView(preview) }
        case .idle: EmptyView()
        }
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) { ProgressView(); Text("Claude is thinking…").font(.subheadline) }.accessibilityIdentifier("ai.working")
            HStack {
                Button("Cancel", role: .cancel) { request.cancel() }.frame(minHeight: 44)
                Spacer()
                if let offline { Button { request.cancel(); offline() } label: { Label("Do it on this iPhone", systemImage: "iphone") }.frame(minHeight: 44).accessibilityIdentifier("ai.offline") }
            }.font(.subheadline.weight(.semibold))
        }.padding(12).modifier(StudioSurface())
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: message).font(.footnote).foregroundStyle(Color.record).accessibilityIdentifier("ai.error")
            HStack {
                Button { request.retry() } label: { Label("Try again", systemImage: "arrow.clockwise") }.frame(minHeight: 44)
                Spacer()
                if let offline { Button { offline() } label: { Label("Do it on this iPhone", systemImage: "iphone") }.frame(minHeight: 44).accessibilityIdentifier("ai.offline") }
            }.font(.subheadline.weight(.semibold))
        }.padding(12).modifier(StudioSurface())
    }

    private func previewView(_ preview: AIPreviewModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !preview.explanation.isEmpty {
                Text(verbatim: preview.explanation).font(.subheadline).accessibilityIdentifier("ai.explanation")
            }
            if preview.variants.count > 1 { variantChips(preview) }
            changeRows(preview)
            if !preview.repairs.isEmpty {
                DisclosureGroup(String(format: NSLocalizedString("%d corrections to the answer", comment: "AI composer"), preview.repairs.count)) {
                    ForEach(preview.repairs, id: \.self) { Text(verbatim: $0).font(.caption) }
                }.font(.caption).accessibilityIdentifier("ai.repairs")
            }
            Text(verbatim: preview.costLine).font(.caption.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("ai.cost")
            buttons(preview)
        }.padding(12).modifier(StudioSurface())
    }

    private func variantChips(_ preview: AIPreviewModel) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(preview.variants.enumerated()), id: \.element.id) { index, variant in
                let on = request.selected == index
                Button { request.selected = index; if session.harmonyPreview { play(preview) } } label: {
                    Text(verbatim: variant.label).font(.system(.subheadline, weight: .bold)).frame(minWidth: 44, minHeight: 44)
                        .foregroundStyle(on ? Color.ink : Color.studioText)
                        .background(RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous).fill(on ? Color.mint : Color.raised))
                }.buttonStyle(.plain).accessibilityIdentifier("ai.variant.\(index)").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func changeRows(_ preview: AIPreviewModel) -> some View {
        if preview.variants.indices.contains(request.selected) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(preview.variants[request.selected].rows.enumerated()), id: \.offset) { index, row in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(Color.mint).frame(width: 5, height: 5).accessibilityHidden(true)
                        Text(verbatim: row).font(.footnote)
                    }.accessibilityIdentifier("ai.row.\(index)")
                }
            }
        }
    }

    private func buttons(_ preview: AIPreviewModel) -> some View {
        let variant = preview.variants.indices.contains(request.selected) ? preview.variants[request.selected] : nil
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                if variant?.candidate != nil {
                    Button { listen(preview) } label: {
                        Label(session.harmonyPreview ? "Stop" : "Listen", systemImage: session.harmonyPreview ? "stop.fill" : "play.fill").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("ai.listen")
                }
                Button {
                    guard let variant else { return }
                    session.endHarmonyPreview()
                    if apply(variant) { request.reset() }
                } label: { Label(applyTitle, systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioActionStyle()).disabled(variant == nil).accessibilityIdentifier("ai.apply")
            }
            HStack {
                Button { session.endHarmonyPreview(); request.retry(newVariation: true) } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .frame(minHeight: 44).accessibilityIdentifier("ai.again")
                Spacer()
                Button("Discard") { session.endHarmonyPreview(); request.reset() }.frame(minHeight: 44).accessibilityIdentifier("ai.discard")
            }.font(.subheadline.weight(.semibold))
        }
    }

    private func listen(_ preview: AIPreviewModel) {
        if session.harmonyPreview { session.endHarmonyPreview(); return }
        play(preview)
    }

    /// Plays the selected variant from the part being worked on.
    private func play(_ preview: AIPreviewModel) {
        guard preview.variants.indices.contains(request.selected), let candidate = preview.variants[request.selected].candidate else { return }
        let target = session.section.id
        let part = candidate.sections.contains { $0.id == target } ? target : (candidate.sections.first?.id ?? target)
        session.previewAssistant(candidate, wholeSong: false, sectionID: part)
    }
}

/// 57 · Asks once for a new kind of data (notes, lyrics, a photo, style memory) before it is sent.
struct AIConsentSheet: View {
    let scope: ClaudeDataScope
    var allow: () -> Void
    var cancel: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "hand.raised.circle").font(.largeTitle).foregroundStyle(Color.mint)
                Text("Send this to Claude?").font(.title3.weight(.semibold))
                Text("This feature sends the following to Claude, an AI by Anthropic:").font(.subheadline)
                ForEach(scope.titles, id: \.self) { title in Label(LocalizedStringKey(title), systemImage: "arrow.up.circle").font(.footnote) }
                Text("Never sent: audio, the project name, your name, contacts or other projects. You can withdraw this in AI settings.").font(.caption).foregroundStyle(Color.muted)
                Spacer()
                Button { AIConsent.grant(scope); allow() } label: { Text("Allow and continue").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioActionStyle()).accessibilityIdentifier("ai.scope.allow")
                Button { cancel() } label: { Text("Not now").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("ai.scope.later")
            }.padding(20)
        }.presentationDetents([.medium])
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
