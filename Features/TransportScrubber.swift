import SwiftUI
import MusicDomain

/// 77 · A progress slider for the whole song: drag it to any second (a long ambient intro no longer has to be
/// sat through again after Stop). Times are minutes and seconds at the song's tempo. Hidden while a drum take
/// is armed or recording, and in the performance view, where the position belongs to the take.
struct TransportScrubber: View {
    @Bindable var session: Session
    @State private var dragging = false
    @State private var dragTick = 0.0

    var body: some View {
        if session.recording || session.armed || session.performance.contextActive || session.project.length <= 0 {
            EmptyView()
        } else {
            let total = Double(session.project.length)
            let live = session.audio.tick.isFinite ? session.audio.tick : 0
            let current = min(total, max(0, dragging ? dragTick : live))
            HStack(spacing: StudioMetrics.tight) {
                Text(verbatim: Self.clock(current, bpm: session.project.bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .frame(minWidth: 38, alignment: .trailing)
                Slider(value: Binding(get: { current }, set: { dragTick = $0 }), in: 0...total) { editing in
                    if editing { dragTick = live; dragging = true } else { session.seek(to: Int(dragTick)); dragging = false }
                }
                .tint(Color.mint)
                .accessibilityLabel(Text("Song position"))
                .accessibilityValue(Text(verbatim: Self.clock(current, bpm: session.project.bpm) + " / " + Self.clock(total, bpm: session.project.bpm)))
                .accessibilityIdentifier("transport.scrubber")
                Text(verbatim: Self.clock(total, bpm: session.project.bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .frame(minWidth: 38, alignment: .leading)
            }
            .padding(.horizontal, 12)
        }
    }

    /// "m:ss" of a tick position at `bpm`.
    static func clock(_ tick: Double, bpm: Double) -> String {
        let seconds = max(0, Int((tick / Double(ppq) * 60 / max(1, bpm)).rounded()))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
