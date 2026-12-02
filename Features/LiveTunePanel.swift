import SwiftUI
import MusicDomain

// MARK: - 60 · Live tuning on a track (design §1.5 item 5, §2.5; architect A2.2; group A)
//
// The kernel's live tune insert (group T's `LiveTune.hpp`, wired by group K, sent by group V's
// `applyAudioTune`) snaps the track to the song's scale, to the chord tones or to every semitone. It
// is off on a new track (manager decision D1). "Hear with tuning" puts it on the monitor while
// recording, off by default: the clean voice is always what is recorded, and the tuning stays an
// edit. Monitoring through it needs wired headphones (Bluetooth lags 150–250 ms; the speaker would
// feed back). In the recording card the whole switch waits for wired headphones; in the vocal studio
// tuning on playback works on any route and only "Hear with tuning" waits.

struct LiveTunePanel: View {
    @Bindable var session: Session
    let trackID: UUID
    let lane: Int
    /// The recording card's version (ids `audio.live-tune…`); the vocal studio's otherwise (`vocal.tune…`).
    let compact: Bool

    private var track: AudioTrack? { session.project.audioTracks?.first { $0.id == trackID } }
    private var tune: LiveTuneSettings? { track?.tune }
    private var on: Bool { tune?.enabled == true }
    private var listening: MonitorInput.Listening { MonitorInput.listening(session.audio) }
    private var headphones: Bool { MonitorInput.monitoringAllowed(session.audio) }
    private var range: VoiceRange { tune?.range ?? .mid }

    var body: some View {
        SwiftUI.Section {
            switchRow
            if on {
                scaleRow
                speedRow
                if !compact { rangeRow }
                hearRow
            }
            hintRow
        } header: {
            SmallHeading(verbatim: VocalCopy.text("Live tuning"))
        } footer: {
            Text(VocalCopy.text("Your clean voice is recorded. The tuning lands as an edit you can change in the vocal studio.")).font(.caption)
        }
        .listRowBackground(Color.panel)
    }

    private var switchRow: some View {
        Toggle(isOn: Binding(get: { on }, set: { value in change { settings in settings.enabled = value } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(VocalCopy.text("Live tuning")).font(.body)
                Text(VocalCopy.format("Wired headphones only · adds %@", VocalCopy.milliseconds(1_000 / range.minimumHz))).font(.caption).foregroundStyle(Color.muted)
            }
        }
        .frame(minHeight: 44)
        .disabled(compact && !headphones)
        .accessibilityIdentifier(compact ? "audio.live-tune" : "vocal.tune.\(lane)")
    }

    private var scaleTitle: String {
        switch tune?.scale ?? .song {
        case .song: VocalCopy.format("As in the song · %@", session.project.scaleName)
        case .chordTones: VocalCopy.text("Follow the song's chords")
        case .chromatic: VocalCopy.text("Chromatic")
        }
    }

    private var hasChords: Bool { session.project.patterns.contains { !$0.chords.isEmpty } }

    private var scaleRow: some View {
        Menu {
            Button(VocalCopy.format("As in the song · %@", session.project.scaleName)) { change { $0.scale = .song } }
            Button(VocalCopy.text("Follow the song's chords")) { change { $0.scale = .chordTones } }.disabled(!hasChords)
            Button(VocalCopy.text("Chromatic")) { change { $0.scale = .chromatic } }
        } label: {
            LabeledContent { Text(verbatim: scaleTitle + " ▾").foregroundStyle(Color.mint) } label: { Text(VocalCopy.text("Scale")) }
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier(compact ? "audio.live-tune.key" : "vocal.tune.scale")
    }

    private var speedRow: some View {
        let selection = Binding<Int>(get: { Self.speedStep(tune?.speed ?? 0.5) }, set: { step in change { settings in settings.speed = Self.speeds[step] } })
        return StudioSegments(title: VocalCopy.key("Speed"), selection: selection,
                              options: [(0, VocalCopy.key("Natural")), (1, VocalCopy.key("Tight")), (2, VocalCopy.key("Robot"))],
                              identifier: compact ? "audio.live-tune.speed" : "vocal.tune.speed")
    }

    /// Natural, tight and robot (0 natural … 1 robot in `LiveTuneSettings.speed`).
    static let speeds = [0.15, 0.55, 1.0]
    static func speedStep(_ speed: Double) -> Int { speed < 0.35 ? 0 : speed < 0.8 ? 1 : 2 }

    private var rangeRow: some View {
        let selection = Binding<VoiceRange>(get: { range }, set: { value in change { settings in settings.range = value } })
        return StudioSegments(title: VocalCopy.key("Voice range"), selection: selection,
                              options: [(.low, VocalCopy.key("Low voice")), (.mid, VocalCopy.key("Middle")), (.high, VocalCopy.key("High voice"))],
                              identifier: "vocal.tune.range")
    }

    private var hearRow: some View {
        Toggle(isOn: Binding(get: { tune?.onMonitor ?? true }, set: { value in change { settings in settings.onMonitor = value } })) {
            Text(VocalCopy.text("Hear with tuning"))
        }
        .frame(minHeight: 44)
        .disabled(!headphones)
        .accessibilityIdentifier(compact ? "audio.live-tune.hear" : "vocal.tune.hear")
    }

    @ViewBuilder private var hintRow: some View {
        switch listening {
        case .bluetooth:
            Text(VocalCopy.format("Over Bluetooth tuning lags %@–%@. Plug in wired headphones.", VocalCopy.milliseconds(150), VocalCopy.milliseconds(250)))
                .font(.caption).foregroundStyle(Color.muted)
                .accessibilityIdentifier(compact ? "audio.live-tune.hint" : "vocal.bluetooth")
        case .speaker:
            Text(VocalCopy.text("Put on wired headphones so the mic doesn't hear itself."))
                .font(.caption).foregroundStyle(Color.muted)
                .accessibilityIdentifier(compact ? "audio.live-tune.hint" : "vocal.bluetooth")
        case .headphones:
            EmptyView()
        }
    }

    /// One undoable edit of the track's tune. Turning it on starts natural-ish in the song's scale.
    /// Live tune itself is off on a new track; once it is on, "Hear with tuning" defaults on
    /// (manager decision, BUILD60.md §3 D1: `onMonitor` nil = true).
    private func change(_ edit: @escaping (inout LiveTuneSettings) -> Void) {
        session.edit { p in
            guard let index = p.audioTracks?.firstIndex(where: { track in track.id == trackID }) else { return }
            var value = p.audioTracks![index].tune ?? LiveTuneSettings(enabled: true, scale: .song, speed: 0.5)
            edit(&value)
            p.audioTracks![index].tune = value
            AudioTrackEditing.normalize(&p)
        }
    }
}
