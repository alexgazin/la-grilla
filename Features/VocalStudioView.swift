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
    @Environment(\.dismiss) private var dismiss

    private var lane: Int? { session.project.audioTracks?.firstIndex { $0.id == trackID } }
    private var track: AudioTrack? { lane.map { session.project.audioTracks![$0] } }
    private var hasTakes: Bool { guard let track else { return false }; return !track.clips.isEmpty || !(track.takeGroups ?? []).isEmpty }

    var body: some View {
        List {
            SwiftUI.Section {
                Text(verbatim: subtitle).font(.caption).foregroundStyle(Color.muted)
                StudioSegments(title: VocalCopy.key("Vocal studio"), selection: $mode,
                               options: [(0, VocalCopy.key("Pitch")), (1, VocalCopy.key("Harmony")), (2, VocalCopy.key("Words"))], identifier: "vocal.mode")
            }
            if !hasTakes { emptySection }
            else { modeSections }
            SwiftUI.Section {} footer: {
                Text(VocalCopy.text("Edits never touch the recording: change or remove them any time. Exports sound the same.")).font(.caption)
            }
        }
        .navigationTitle(VocalCopy.text("Vocal studio"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                    .accessibilityLabel("Undo").disabled(!session.history.canUndo).accessibilityIdentifier("vocal.undo")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { session.sheet = nil }.accessibilityIdentifier("vocal.done")
            }
        }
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

    @ViewBuilder private var modeSections: some View {
        switch mode {
        case 1: VocalHarmonySlot(session: session, trackID: trackID)
        case 2: VocalWordsSlot(session: session, trackID: trackID)
        default:
            if let lane { LiveTunePanel(session: session, trackID: trackID, lane: lane, compact: false) }
            VocalPitchSlot(session: session, trackID: trackID)
        }
    }
}

// MARK: Group H's modes plug in here
//
// Group H owns the pitch graph (`PitchGraphView`), harmonies and doubles (`HarmonyView`) and words
// under the notes; at integration each slot's body becomes that view. The slots stay empty on
// group A's branch so the studio builds without them.

struct VocalPitchSlot: View {
    @Bindable var session: Session
    let trackID: UUID
    var body: some View { EmptyView() }
}

struct VocalHarmonySlot: View {
    @Bindable var session: Session
    let trackID: UUID
    var body: some View { EmptyView() }
}

struct VocalWordsSlot: View {
    @Bindable var session: Session
    let trackID: UUID
    var body: some View { EmptyView() }
}

/// 60 · The words in front of the singer while recording (design §1.5 `audio.prompter`): the line of
/// the part being sung and the next one, changing by bars, never animated. Group H's
/// `LyricsTeleprompter` (syllables under sung notes) replaces this body at integration.
struct RecordingPrompter: View {
    let session: Session
    let tick: Int

    private var section: MusicDomain.Section? { session.project.sections.first { $0.start <= tick && tick < $0.start + $0.length } }
    private var lines: [String] {
        (section?.lyrics ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        if let section, !lines.isEmpty {
            let index = min(lines.count - 1, max(0, (tick - section.start) * lines.count / max(1, section.length)))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: lines[index]).font(.title3.weight(.semibold)).foregroundStyle(Color.studioText)
                if index + 1 < lines.count { Text(verbatim: lines[index + 1]).font(.callout).foregroundStyle(Color.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transaction { $0.animation = nil }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("audio.prompter")
        }
    }
}
