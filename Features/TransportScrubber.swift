import SwiftUI
import MusicDomain

/// 77 · A progress slider for the whole song: drag it to any second (a long ambient intro no longer has to be
/// sat through again after Stop). Times are minutes and seconds at the song's tempo. Hidden while a drum take
/// is armed or recording, and in the performance view, where the position belongs to the take.
struct TransportScrubber: View {
    @Bindable var session: Session
    @State private var hold = SliderHold()
    @State private var showVolume = false

    var body: some View {
        if session.recording || session.armed || session.performance.contextActive || session.project.length <= 0 {
            EmptyView()
        } else {
            let total = Double(session.project.length)
            let live = session.audio.tick.isFinite ? session.audio.tick : 0
            let current = min(total, max(0, hold.value ?? live))
            HStack(spacing: StudioMetrics.tight) {
                Text(verbatim: Self.clock(current, bpm: session.project.bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .frame(minWidth: 38, alignment: .trailing)
                // 84: the place the finger chose counts in every order iOS 26 reports the touch (`SteadySlider`): after a quick drag the
                // song could stay where it was, and the slider could stop following it.
                SteadySlider(value: current, in: 0...total, hold: $hold) { place in session.seek(to: Int(place)) }
                .tint(Color.mint)
                .accessibilityLabel(Text("Song position"))
                .accessibilityValue(Text(verbatim: Self.clock(current, bpm: session.project.bpm) + " / " + Self.clock(total, bpm: session.project.bpm)))
                .accessibilityIdentifier("transport.scrubber")
                Text(verbatim: Self.clock(total, bpm: session.project.bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .frame(minWidth: 38, alignment: .leading)
                // 78 · The output level in reach of the player: the master fader (−24…+6 dB).
                Button { showVolume.toggle() } label: {
                    Image(systemName: session.project.master <= -24 ? "speaker.fill" : session.project.master < -9 ? "speaker.wave.1.fill" : session.project.master < -3 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(Text("Volume")).accessibilityValue(Text(verbatim: String(format: "%+.1f dB", session.project.master)))
                .accessibilityIdentifier("transport.volume")
                .popover(isPresented: $showVolume) { volume.presentationCompactAdaptation(.popover) }
            }
            .padding(.horizontal, 12)
        }
    }

    private var volume: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            HStack {
                Text("Volume").font(.subheadline.weight(.semibold))
                Spacer()
                Text(verbatim: String(format: "%+.1f dB", session.project.master)).font(.subheadline.monospacedDigit()).foregroundStyle(Color.muted)
            }
            SteadySlider(value: min(6, max(-24, session.project.master)), in: -24...6, starts: { session.mixerGesture = false }, moves: { level in set(level) },
                         settles: { level in set(level); session.mixerGesture = false })
                .tint(Color.mint).accessibilityLabel(Text("Volume")).accessibilityIdentifier("transport.volume.slider")
            // 84: 0 dB, as the Mixer's reset.
            Button("Reset") { session.mixerImmediate { $0.master = 0 } }.font(.caption.weight(.semibold))
                .frame(minHeight: 44).accessibilityIdentifier("transport.volume.reset")
        }
        .padding(16).frame(width: 280)
    }

    private func set(_ level: Double) { session.mixerEdit { $0.master = (level * 2).rounded() / 2 } }

    /// "m:ss" of a tick position at `bpm`.
    static func clock(_ tick: Double, bpm: Double) -> String {
        let seconds = max(0, Int((tick / Double(ppq) * 60 / max(1, bpm)).rounded()))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
