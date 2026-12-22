import SwiftUI
import MusicDomain

/// 80 · Under «Listen» on a written plan: a progress slider and a chip for every part, so the beat or the climax is one
/// drag or tap away instead of the whole intro again. Works on the preview the sheet is playing (the plan, or «Before»);
/// a drag or a tap while nothing plays starts the plan there.
struct PreviewScrubber: View {
    @Bindable var session: Session
    /// The song the sliding is over (the one that plays now, else the plan).
    let song: Project
    /// Starts the preview of `song` when it is not playing.
    let start: () -> Void
    @State private var dragging = false
    @State private var dragTick = 0.0

    var body: some View {
        let total = Double(max(1, song.length))
        let playing = session.harmonyPreview
        let live = playing && session.audio.tick.isFinite ? session.audio.tick : 0
        let current = min(total, max(0, dragging ? dragTick : live))
        VStack(spacing: StudioMetrics.tight) {
            HStack(spacing: StudioMetrics.tight) {
                Text(verbatim: TransportScrubber.clock(current, bpm: song.bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .frame(minWidth: 38, alignment: .trailing)
                Slider(value: Binding(get: { current }, set: { dragTick = $0 }), in: 0...total) { editing in
                    if editing { dragTick = live; dragging = true } else { jump(to: Int(dragTick)); dragging = false }
                }
                .tint(Color.mint)
                .accessibilityLabel(Text("Song position"))
                .accessibilityValue(Text(verbatim: TransportScrubber.clock(current, bpm: song.bpm) + " / " + TransportScrubber.clock(total, bpm: song.bpm)))
                .accessibilityIdentifier("ai.scrubber")
                Text(verbatim: TransportScrubber.clock(total, bpm: song.bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .frame(minWidth: 38, alignment: .leading)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(song.sections.enumerated()), id: \.element.id) { index, section in
                        let inside = playing && Int(current) >= section.start && Int(current) < section.start + section.length
                        Button { jump(to: section.start) } label: {
                            Text(verbatim: section.name).font(.system(.caption, weight: .semibold)).padding(.horizontal, 10).frame(minHeight: 34)
                                .foregroundStyle(inside ? Color.ink : Color.studioText).background(inside ? Color.mint : Color.raised, in: Capsule())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(inside ? .isSelected : []).accessibilityIdentifier("ai.jump.\(index)")
                    }
                }
            }
        }
    }

    private func jump(to tick: Int) {
        if !session.harmonyPreview { start() }
        guard session.harmonyPreview else { return }
        let target = max(0, min(max(0, song.length - 1), tick))
        session.audio.restartAt(target)
        Luz.Haptics.selection()
    }
}
