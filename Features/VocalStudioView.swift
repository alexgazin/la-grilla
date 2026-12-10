import SwiftUI
import MusicDomain

// MARK: - 60 · The vocal studio (design §2, §3, §6; architect A1.7; group A)
//
// One screen per vocal track, pushed from "Audio tracks" (`audio.vocal.N`): Pitch (live tune and
// group H's pitch graph), Harmony (group H's harmonies and doubles) and Words (group H's words under
// the notes). No lime action here: every edit applies at once and is one undo. No glass on the
// content: the take lanes and the pitch graph are instruments.

/// 60 · Strings of the `Vocal` table (group A owns it; `Localizable.strings` is frozen in 60).
enum VocalCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Vocal", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    /// For components that take a `LocalizedStringKey` (segments, notices): the text already localized.
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(text(key)) }
    /// A counted phrase from `Vocal.stringsdict` ("4 takes", «4 дубля»).
    static func count(_ key: String, _ value: Int) -> String { String.localizedStringWithFormat(text(key), value) }
    /// "20 %" / "20%".
    static func percent(_ value: Double) -> String {
        let formatter = NumberFormatter(); formatter.numberStyle = .percent; formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: max(0, min(1, value)))) ?? "\(Int((value * 100).rounded()))%"
    }
    /// "0:42", "10:00".
    static func clock(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
    /// "8 ms".
    static func milliseconds(_ value: Double) -> String {
        Measurement(value: value.rounded(), unit: UnitDuration.milliseconds).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }
    static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }
}

struct VocalStudioView: View {
    @Bindable var session: Session
    let trackID: UUID
    @State private var mode = 0
    @State private var liveTuning = false
    @Environment(\.dismiss) private var dismiss

    private var lane: Int? { session.project.audioTracks?.firstIndex { $0.id == trackID } }
    private var track: AudioTrack? { lane.map { session.project.audioTracks![$0] } }
    private var hasTakes: Bool { guard let track else { return false }; return !track.clips.isEmpty || !(track.takeGroups ?? []).isEmpty }

    var body: some View {
        content
            .navigationTitle(VocalCopy.text("Vocal studio"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                        .accessibilityLabel("Undo").disabled(!session.history.canUndo).accessibilityIdentifier("vocal.undo")
                }
                // 66 · HIG Toolbars: the Undo symbol and the Done text are two groups, a fixed space apart.
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { session.sheet = nil }.accessibilityIdentifier("vocal.done")
                }
            }
            .navigationDestination(isPresented: $liveTuning) { liveTuningScreen }
    }

    /// With takes: the header, then group H's tools as the screen's own scrolling content (each mode
    /// is a full scroll view, so it never sits inside a list row). Without takes: the empty list.
    @ViewBuilder private var content: some View {
        if hasTakes {
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                VocalToolsPanel(session: session, trackID: trackID, mode: mode)
                    .frame(maxHeight: .infinity)
            }
            .background(Color.ink)
        } else {
            List {
                SwiftUI.Section {
                    subtitleText
                    segments
                }
                emptySection
                SwiftUI.Section {} footer: {
                    Text(VocalCopy.text("Edits never touch the recording: change or remove them any time. Exports sound the same.")).font(.caption)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            subtitleText
            segments
            if mode == 0, lane != nil { liveTuningRow }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var subtitleText: some View {
        Text(verbatim: subtitle).font(.caption).foregroundStyle(Color.muted)
    }

    private var segments: some View {
        StudioSegments(title: VocalCopy.key("Vocal studio"), selection: $mode,
                       options: [(0, VocalCopy.key("Pitch")), (1, VocalCopy.key("Harmony")), (2, VocalCopy.key("Words"))], identifier: "vocal.mode")
    }

    /// "Voice · bars 5–12": the track and the bars its takes cover.
    private var subtitle: String {
        guard let track else { return "" }
        let bpm = session.project.bpm
        let starts = track.clips.map(\.start) + (track.takeGroups ?? []).map(\.start)
        let ends = track.clips.map { $0.end(bpm: bpm) } + (track.takeGroups ?? []).map { $0.start + $0.length }
        guard let first = starts.min(), let last = ends.max() else { return track.name }
        return VocalCopy.format("%@ · bars %@–%@", track.name, "\(first / barTicks + 1)", "\(max(first / barTicks + 1, (last - 1) / barTicks + 1))")
    }

    private var emptySection: some View {
        SwiftUI.Section {
            LuzEmptyState(symbol: "waveform", title: VocalCopy.key("No takes on this track yet"), art: "vocal-pitch")
            // Back to the track, armed, with the recording card open: Record is one tap away.
            Button { session.audioRecord.armed = trackID; session.audioRecord.expanded = true; dismiss() } label: {
                Label(VocalCopy.text("Record"), systemImage: "record.circle").foregroundStyle(Color.record).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(StudioQuietButtonStyle())
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vocal.empty")
        .listRowBackground(Color.panel)
    }

    // MARK: Live tuning (Pitch mode)

    /// Pitch mode: the track's live tuning, one push away (its panel is a list section; the pitch
    /// graph below scrolls on its own).
    private var liveTuningRow: some View {
        Button { liveTuning = true } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(verbatim: liveTuningValue).font(.caption).foregroundStyle(Color.muted)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.muted).accessibilityHidden(true)
                }
            } label: {
                Label { Text(VocalCopy.text("Live tuning")) } icon: { Image(systemName: "tuningfork") }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(verbatim: liveTuningValue))
        .accessibilityIdentifier("vocal.tune.open")
    }

    private var liveTuningValue: String {
        guard let tune = track?.tune, tune.enabled else { return VocalCopy.text("no tuning") }
        switch tune.scale {
        case .song: return VocalCopy.format("As in the song · %@", session.project.scaleName)
        case .chordTones: return VocalCopy.text("Follow the song's chords")
        case .chromatic: return VocalCopy.text("Chromatic")
        }
    }

    @ViewBuilder private var liveTuningScreen: some View {
        if let lane {
            List { LiveTunePanel(session: session, trackID: trackID, lane: lane, compact: false) }
                .navigationTitle(VocalCopy.text("Live tuning"))
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// 60 · The words in front of the singer while recording (design §1.5 `audio.prompter`): group H's
/// `LyricsTeleprompter` (the line under the sung notes and the next one) for the armed track, shown
/// only when the part has words, changing by bars, never animated.
struct RecordingPrompter: View {
    let session: Session
    let tick: Int

    var body: some View {
        LyricsTeleprompter(session: session, trackID: session.audioRecord.armed, at: tick, hidesWithoutWords: true, identifier: "audio.prompter")
            .transaction { $0.animation = nil }
    }
}
