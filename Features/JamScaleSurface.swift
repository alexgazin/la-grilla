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
    /// 76 · Field numbers ("D", 1…N) as the big text of each field; off shows the note names alone, as in 57.
    @AppStorage("handpan.numbers") private var numbers = true
    @State private var highlight: ChordTones.Highlight?
    @State private var held: Set<Int> = []
    @State private var showUnderside = false
    @State private var showIdeas = false

    /// The melody track, else harmony, else any pitched track.
    private var track: Track? { HandpanSound.track(in: session.project) }

    var body: some View {
        VStack(spacing: 8) {
            if let notes = session.project.instrumentPitches, let track {
                // 76 · The underside of a pan that has one: its own ring, numbered B1….
                let under = showUnderside ? session.project.undersidePitches : nil
                HandpanMapView(notes: under ?? notes, keyRoot: session.project.keyRoot, minor: session.project.minor,
                               highlight: chordTones ? highlight : nil, touchStrength: touchStrength,
                               labels: numbers ? (under != nil ? under!.indices.map(HandpanTab.undersideLabel) : HandpanTab.labels(notes)) : nil,
                               ringAll: under != nil) { pitch, down, velocity in
                    play(pitch, down: down, velocity: velocity, track: track)
                }
                .frame(maxWidth: .infinity, maxHeight: height)
                HandpanChordLine(session: session, notes: notes)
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
        .sheet(isPresented: $showIdeas) {
            if let notes = session.project.instrumentPitches, let track { HandpanIdeasView(session: session, notes: notes, track: track).presentationDetents([.medium, .large]) }
        }
        .onDisappear { release() }
        // A container: an identifier on the bare stack is copied onto every element inside it, so the
        // map lost "handpan.map" and the footer's toggles lost "jam.scale.chord-tones" and
        // "jam.scale.touch-strength" (all four read "jam.scale").
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("jam.scale")
    }

    private func footer(_ track: Track) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: StudioMetrics.tight) {
                Text(verbatim: session.project.scaleName).font(.caption.weight(.semibold)).lineLimit(1)
                Text(verbatim: "·").foregroundStyle(Color.muted).accessibilityHidden(true)
                Text(verbatim: track.displayName).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                Spacer(minLength: StudioMetrics.micro)
                Button { showIdeas = true } label: { Label("Ideas", systemImage: "wand.and.stars") }.font(.caption.weight(.semibold))
                    .frame(minHeight: 44).layoutPriority(1).accessibilityIdentifier("jam.scale.ideas")
            }
            // 76 · The switches scroll sideways: five of them do not fit an iPhone's width side by side.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: StudioMetrics.tight) {
                    Toggle("Numbers", isOn: $numbers).toggleStyle(.button).font(.caption.weight(.semibold))
                        .frame(minHeight: 44).accessibilityIdentifier("jam.scale.numbers")
                    if session.project.undersidePitches != nil {
                        Toggle("Bottom", isOn: $showUnderside).toggleStyle(.button).font(.caption.weight(.semibold))
                            .frame(minHeight: 44).accessibilityIdentifier("jam.scale.underside")
                    }
                    Toggle("Chord tones", isOn: $chordTones).toggleStyle(.button).font(.caption.weight(.semibold))
                        .frame(minHeight: 44).accessibilityIdentifier("jam.scale.chord-tones")
                    Toggle("Touch strength", isOn: $touchStrength).toggleStyle(.button).font(.caption.weight(.semibold))
                        .frame(minHeight: 44).accessibilityIdentifier("jam.scale.touch-strength")
                }
            }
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
