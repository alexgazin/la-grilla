import SwiftUI
import MusicDomain

/// 57 · Jam's third surface when the song has a handpan scale: the handpan map, played on the
/// melody track. The notes of the chord under the playhead have rings, the tonic has a dot.
/// 58: with "Touch strength" (on by default, shared with Settings) a hit near the centre of a
/// field is louder than one at its rim; off, every hit is 100 as in 57.
struct JamScaleSurface: View {
    @Bindable var session: Session
    var height: CGFloat
    @AppStorage("keyboard.chordTones") private var chordTones = true
    @AppStorage(SoundDefaults.Key.touchStrength) private var touchStrength = true
    @State private var highlight: ChordTones.Highlight?
    @State private var held: Set<Int> = []

    /// The melody track, else harmony, else any pitched track.
    private var track: Track? { HandpanSound.track(in: session.project) }

    var body: some View {
        VStack(spacing: 8) {
            if let notes = session.project.instrumentPitches, let track {
                HandpanMapView(notes: notes, keyRoot: session.project.keyRoot, minor: session.project.minor,
                               highlight: chordTones ? highlight : nil, touchStrength: touchStrength) { pitch, down, velocity in
                    play(pitch, down: down, velocity: velocity, track: track)
                }
                .frame(maxWidth: .infinity, maxHeight: height)
                footer(track)
            } else {
                VStack(spacing: StudioMetrics.tight) {
                    Text("Pick a handpan scale to play it here.").font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                    Button { session.presentEditor(.scalePicker) } label: { Label("Scale or handpan", systemImage: "circle.hexagongrid") }
                        .font(StudioTypography.action).frame(minHeight: StudioMetrics.hitTarget)
                        .accessibilityIdentifier("jam.scale.pick")
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .background { ChordTonesTracker(session: session, enabled: chordTones, highlight: $highlight) }
        .onDisappear { release() }
        // A container: an identifier on the bare stack is copied onto every element inside it, so the
        // map lost "handpan.map" and the footer's toggles lost "jam.scale.chord-tones" and
        // "jam.scale.touch-strength" (all four read "jam.scale").
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("jam.scale")
    }

    private func footer(_ track: Track) -> some View {
        HStack(spacing: StudioMetrics.tight) {
            Text(verbatim: session.project.scaleName).font(.caption.weight(.semibold)).lineLimit(1)
            Text(verbatim: "·").foregroundStyle(Color.muted).accessibilityHidden(true)
            Text(verbatim: track.displayName).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
            Spacer(minLength: StudioMetrics.micro)
            Toggle("Chord tones", isOn: $chordTones).toggleStyle(.button).font(.caption.weight(.semibold))
                .frame(minHeight: 44).layoutPriority(1).accessibilityIdentifier("jam.scale.chord-tones")
            Toggle("Touch strength", isOn: $touchStrength).toggleStyle(.button).font(.caption.weight(.semibold))
                .frame(minHeight: 44).layoutPriority(1).accessibilityIdentifier("jam.scale.touch-strength")
        }
    }

    private func play(_ pitch: Int, down: Bool, velocity: Int, track: Track) {
        guard let index = session.project.tracks.firstIndex(where: { $0.id == track.id }) else { return }
        if down && !session.ensureAudio() { return }
        if down { held.insert(pitch) } else { held.remove(pitch) }
        _ = session.midi.playKey(pitch, down: down, track: track, index: index, velocity: velocity)
    }

    private func release() {
        guard let track, let index = session.project.tracks.firstIndex(where: { $0.id == track.id }) else { return }
        for pitch in held { _ = session.midi.playKey(pitch, down: false, track: track, index: index) }
        held = []
    }
}
