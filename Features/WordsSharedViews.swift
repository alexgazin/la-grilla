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
            label.font(.system(.footnote, weight: .semibold)).lineLimit(1)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .foregroundStyle(selected ? Color.ink : Color.studioText)
                .background(selected ? Color.mint : Color.raised, in: Capsule())
        }
        .buttonStyle(.plain).accessibilityIdentifier(identifier).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A row of chips that scrolls sideways.
struct WordsChipRow: View {
    /// English keys; the app localizes them (and inserts the localized phrase).
    let phrases: [String]
    let prefix: String
    let pick: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(phrases.enumerated()), id: \.offset) { index, phrase in
                    WordsChip(title: LocalizedStringKey(phrase), identifier: "\(prefix).\(index)") { pick(NSLocalizedString(phrase, comment: "Word tools hint")) }
                }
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
        case .working: working
        case .failed(let message): failure(message)
        default: EmptyView()
        }
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) { ProgressView(); Text("Claude is thinking…").font(.subheadline) }.accessibilityIdentifier("ai.working")
            HStack {
                Button("Cancel", role: .cancel) { request.cancel() }.frame(minHeight: 44).accessibilityIdentifier("ai.cancel")
                Spacer()
                if let offline { Button { request.cancel(); offline() } label: { Label("Do it on this iPhone", systemImage: "iphone") }.frame(minHeight: 44).accessibilityIdentifier("ai.offline") }
            }.font(.subheadline.weight(.semibold))
        }.padding(12).modifier(StudioSurface())
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: message).font(.footnote).foregroundStyle(Color.record).accessibilityIdentifier("ai.error")
            HStack {
                Button { request.retry() } label: { Label("Try again", systemImage: "arrow.clockwise") }.frame(minHeight: 44).accessibilityIdentifier("ai.again")
                Spacer()
                if let offline { Button { offline() } label: { Label("Do it on this iPhone", systemImage: "iphone") }.frame(minHeight: 44).accessibilityIdentifier("ai.offline") }
            }.font(.subheadline.weight(.semibold))
        }.padding(12).modifier(StudioSurface())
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

/// Where a result came from and what it cost.
struct WordsCostLine: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(.caption.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("ai.cost")
    }
}

/// A Listen / Stop button for a candidate song.
struct WordsListenButton: View {
    @Bindable var session: Session
    let identifier: String
    let play: () -> Void

    var body: some View {
        Button { if session.harmonyPreview { session.endHarmonyPreview() } else { play() } } label: {
            Label(session.harmonyPreview ? "Stop" : "Listen", systemImage: session.harmonyPreview ? "stop.fill" : "play.fill").font(.footnote.weight(.semibold))
                .padding(.horizontal, 12).frame(minHeight: 44)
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
