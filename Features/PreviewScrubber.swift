import SwiftUI
import MusicDomain

/// 80 · Under «Listen» on a written plan: a progress slider and a chip for every part, so the beat or the climax is one
/// drag or tap away instead of the whole intro again. Works on the preview the sheet is playing (the plan, or «Before»);
/// a drag or a tap while nothing plays starts the plan there.
struct PreviewScrubber: View {
    @Bindable var session: Session
    /// The song the sliding is over (the one that plays now, else the plan).
    let song: Project
    /// The parts as chips under the slider (a sheet with a table of its parts leaves them out).
    var showsParts = true
    /// Starts the preview of `song`, from `session.previewPlace`, when it is not playing.
    let start: () -> Void
    @State private var hold = SliderHold()

    var body: some View {
        let total = Double(max(1, song.length))
        let playing = session.harmonyPreview
        // 84: stopped, the slider stays where the listening ended, and «Listen» goes on from there.
        let live = playing && session.audio.tick.isFinite ? session.audio.tick : Double(session.previewPlace)
        let current = min(total, max(0, hold.value ?? live))
        VStack(spacing: StudioMetrics.tight) {
            HStack(spacing: StudioMetrics.tight) {
                Text(verbatim: TransportScrubber.clock(current, bpm: song.bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .frame(minWidth: 38, alignment: .trailing)
                // Put away under a finger (Change the request, Close), the plan keeps the place and stays silent.
                SteadySlider(value: current, in: 0...total, hold: $hold, leaves: { place in session.previewPlace = clamped(Int(place)) }) { place in jump(to: Int(place)) }
                .tint(Color.mint)
                .accessibilityLabel(Text("Song position"))
                .accessibilityValue(Text(verbatim: TransportScrubber.clock(current, bpm: song.bpm) + " / " + TransportScrubber.clock(total, bpm: song.bpm)))
                .accessibilityIdentifier("ai.scrubber")
                Text(verbatim: TransportScrubber.clock(total, bpm: song.bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .frame(minWidth: 38, alignment: .leading)
            }
            if showsParts { parts(playing: playing, current: Int(current)) }
        }
    }

    private func parts(playing: Bool, current: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(song.sections.enumerated()), id: \.element.id) { index, section in
                    let inside = playing && current >= section.start && current < section.start + section.length
                    Button { jump(to: section.start) } label: {
                        Text(verbatim: section.name).font(.system(.caption, weight: .semibold)).padding(.horizontal, 10).frame(minHeight: 34)
                            .foregroundStyle(inside ? Color.ink : Color.studioText).background(inside ? Color.mint : Color.raised, in: Capsule())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(inside ? .isSelected : []).accessibilityIdentifier("ai.jump.\(index)")
                }
            }
        }
    }

    private func clamped(_ tick: Int) -> Int { max(0, min(max(0, song.length - 1), tick)) }

    private func jump(to tick: Int) {
        let target = clamped(tick)
        if session.harmonyPreview {
            session.jumpPreview(to: target)
        } else {
            session.previewPlace = target
            start()
        }
        Luz.Haptics.selection()
    }
}
