import SwiftUI
import MusicDomain

/// 65 · "⟲ Intro · 1–4 · Play on" above the transport while a loop holds playback inside part of the song.
/// Andrey (build 64): on a 44-bar arrangement only the selected Intro (bars 1–4) looped, and letting the song
/// go on took a search; the loop button showed neither the loop nor its bars. The whole chip is one control:
/// a tap turns the loop off and the transport keeps playing (`Session.releaseLoop`). One glass capsule, no
/// glass inside it: above the transport in portrait and on iPad, alone in a bottom bar in iPhone landscape
/// (the sidebar column has no height to spare).
struct TransportLoopChip: View {
    @Bindable var session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let span = session.partLoop {
            Button { session.releaseLoop() } label: { row(span) }
                .buttonStyle(StudioQuietButtonStyle(radius: 22, plate: false))
                .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Loop: %@, bars %@", comment: "Transport loop chip"), title(span), span.bars)))
                .accessibilityHint(Text("Turns the loop off; the song plays on"))
                .accessibilityIdentifier("transport.loop-chip")
                .luzGlass()
                // A take keeps its loop: `setLoop` refuses while recording, so the chip waits too.
                .disabled(session.recording || session.armed)
                .transition(Luz.Transition.rise(reduceMotion))
        }
    }

    /// A loop outside every part (a drum clip's bars past the song's parts) still names itself.
    private func title(_ span: SongLoop.Span) -> String {
        span.title.isEmpty ? NSLocalizedString("Loop", comment: "Transport loop chip") : span.title
    }

    private func row(_ span: SongLoop.Span) -> some View {
        HStack(spacing: 8) {
            // 66: the loop's own accent (`Color.loop`); words on the glass are hierarchical, so they read on Clear and Tinted.
            Image(systemName: "repeat").font(.footnote.weight(.semibold)).foregroundStyle(Color.loop)
            HStack(spacing: 4) {
                Text(verbatim: title(span)).foregroundStyle(.primary).lineLimit(1)
                Text(verbatim: "· " + span.bars).foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
            .font(.footnote.weight(.medium))
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Play on").font(.footnote.weight(.semibold)).foregroundStyle(.primary).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(minHeight: 36)
                .background(Color.studioText.opacity(0.10), in: Capsule())
        }
        .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: StudioMetrics.hitTarget)
        .contentShape(Rectangle())
    }
}
