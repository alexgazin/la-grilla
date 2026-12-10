import SwiftUI
import MusicDomain

/// 57 · Small pieces shared by the word tools (bar edits, lyrics, explain, doctor, mix, sharing).

/// A 44 pt capsule with a short phrase (hints, quick changes).
struct WordsChip: View {
    let label: Text
    var selected = false
    var identifier: String
    let action: () -> Void

    init(title: LocalizedStringKey, selected: Bool = false, identifier: String, action: @escaping () -> Void) {
        label = Text(title); self.selected = selected; self.identifier = identifier; self.action = action
    }
    /// A chip with text that is already in the right language (a rhyme, a title).
    init(verbatim: String, selected: Bool = false, identifier: String, action: @escaping () -> Void) {
        label = Text(verbatim: verbatim); self.selected = selected; self.identifier = identifier; self.action = action
    }

    var body: some View {
        Button(action: action) {
            label.font(.system(.footnote, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                .padding(.horizontal, StudioMetrics.compact).padding(.vertical, StudioMetrics.micro)
                .frame(minHeight: StudioMetrics.hitTarget)
                .foregroundStyle(selected ? Color.ink : Color.studioText)
                .background(selected ? Color.mint : Color.raised, in: Capsule())
        }
        .buttonStyle(.plain).accessibilityIdentifier(identifier).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Phrase chips that wrap onto the next line.
struct WordsChipRow: View {
    /// English keys; the app localizes them (and inserts the localized phrase).
    let phrases: [String]
    let prefix: String
    let pick: (String) -> Void

    var body: some View {
        ChipFlow {
            ForEach(Array(phrases.enumerated()), id: \.offset) { index, phrase in
                WordsChip(title: LocalizedStringKey(phrase), identifier: "\(prefix).\(index)") { pick(NSLocalizedString(phrase, comment: "Word tools hint")) }
            }
        }
    }
}

/// Claude is working or failed (with the version on this iPhone as a way out); nothing when idle or ready.
struct WordsStatusCard: View {
    @Bindable var request: AIRequest
    var offline: (() -> Void)?

    var body: some View {
        switch request.phase {
        case .working: AIWorkingCard(request: request, offline: offline)
        case .failed(let message): AIFailureCard(message: message, retry: { request.retry() }, offline: offline)
        default: EmptyView()
        }
    }
}

/// Corrections made to an answer, folded.
struct WordsRepairs: View {
    let repairs: [String]
    var body: some View {
        if !repairs.isEmpty {
            DisclosureGroup(String(format: NSLocalizedString("%d corrections to the answer", comment: "AI composer"), repairs.count)) {
                ForEach(repairs, id: \.self) { Text(verbatim: $0).font(.caption).frame(maxWidth: .infinity, alignment: .leading) }
            }.font(.caption).accessibilityIdentifier("ai.repairs")
        }
    }
}

/// Where a result came from and what it cost. 66: with the quiet mark of who made it
/// ("Claude · Anthropic" or "On this iPhone").
struct WordsCostLine: View {
    let text: String
    var body: some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                AIOriginMark(origin: text == AICost.free ? .onDevice : .claude)
                Text(verbatim: text).font(.caption.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("ai.cost")
            }
        }
    }
}

/// A Listen / Stop button for a candidate song.
struct WordsListenButton: View {
    @Bindable var session: Session
    let identifier: String
    let play: () -> Void

    var body: some View {
        Button { if session.harmonyPreview { session.endHarmonyPreview() } else { play() } } label: {
            Label(LocalizedStringKey(session.harmonyPreview ? "Stop" : "Listen"), systemImage: session.harmonyPreview ? "stop.fill" : "play.fill")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, StudioMetrics.compact).frame(minHeight: StudioMetrics.hitTarget)
        }
        .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier(identifier)
    }
}

enum WordsTools {
    /// The part that holds a song bar (from 0), or the selected part.
    @MainActor static func part(at bar: Int, in session: Session) -> MusicDomain.Section {
        let tick = bar * barTicks
        return session.project.sections.first { $0.start <= tick && tick < $0.start + $0.length } ?? session.section
    }

    /// Plays a candidate from the part that holds `bar` (or the selected part).
    @MainActor static func listen(_ candidate: Project, bar: Int? = nil, session: Session) {
        let target = bar.map { part(at: $0, in: session).id } ?? session.section.id
        let id = candidate.sections.contains { $0.id == target } ? target : (candidate.sections.first?.id ?? target)
        session.previewAssistant(candidate, wholeSong: false, sectionID: id)
    }
}
