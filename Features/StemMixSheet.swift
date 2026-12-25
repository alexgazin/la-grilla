import SwiftUI
import MusicDomain

/// 61 · The stems panel (BUILD61_DESIGN §1.7; group T owns this file): quick chips, a `StemRow` per stem (mute, solo,
/// volume, meter) in the stems' role colours, chords and notes, karaoke and practice. `Session.Sheet.stemMix`, glass on
/// a partial detent; a side panel on iPad. Every chip and switch is one mixer edit with one Undo; M and S are the same
/// state as in the Grid and the Mixer.
struct StemMixSheet: View {
    @Bindable var session: Session
    @State private var separator = StemSeparator.shared
    @State private var removing: Int?

    private var lanes: [Int] { StemLibrary.stemLanes(session.project) }
    private var hasChords: Bool {
        guard let harmony = session.project.tracks.first else { return false }
        return harmony.clips.contains { clip in !(session.project.patterns.first { $0.id == clip.patternID }?.chords.isEmpty ?? true) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    if lanes.isEmpty {
                        LuzEmptyState(symbol: "slider.vertical.3", title: StemsCopy.key("Stems panel"), detail: StemsCopy.key("Take any song apart"),
                                      action: (title: StemsCopy.key("Any song"), run: { session.presentEditor(.stems) }), art: "stems-hero")
                    } else {
                        presets
                        rows
                        if hasChords { backingCard }
                        notesButton
                        footer
                    }
                }
                .padding(StudioMetrics.standard)
            }
            .navigationTitle(StemsCopy.text("Stems"))
            .navigationBarTitleDisplayMode(.inline)
            // 66 · HIG Sheets: each move is one step of the sheet's own Undo, so one Close on the leading side.
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "stem-mix.close") { session.sheet = nil } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                        .disabled(!session.history.canUndo).accessibilityLabel("Undo").accessibilityIdentifier("stem-mix.undo")
                }
            }
            .safeAreaBar(edge: .bottom) { if !lanes.isEmpty { bottomBar } }
        }
        .tint(.mint)
        .presentationDetents([.medium, .large])
        .modifier(StemRemoveLaneDialog(lane: $removing, session: session))
        .task { separator.refresh() }
    }

    // MARK: Quick chips

    private var presets: some View {
        ChipFlow {
            chip(StemsCopy.text("Mute vocals"), id: "stem-mix.preset.no-vocals") { project in StemMixing.muteVocals(&project) }
            chip(StemsCopy.text("Vocals only"), id: "stem-mix.preset.vocals-only") { project in StemMixing.vocalsOnly(&project) }
            chip(StemsCopy.text("Back to all"), id: "stem-mix.preset.all") { project in StemMixing.all(&project) }
        }
    }

    private func chip(_ title: String, id: String, change: @escaping (inout Project) -> Void) -> some View {
        Button { session.mixerImmediate { project in change(&project) } } label: {
            Text(verbatim: title).font(StudioTypography.label).foregroundStyle(Color.studioText)
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(Color.raised, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.outline.opacity(0.6), lineWidth: 0.75) }
        }
        .buttonStyle(StudioQuietButtonStyle(radius: 22, plate: false))
        .accessibilityIdentifier(id)
    }

    // MARK: Rows

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(lanes, id: \.self) { lane in
                StemRow(session: session, lane: lane, record: record(lane), remove: { removing = lane })
                if lane != lanes.last { Divider().overlay(Color.outline.opacity(0.4)) }
            }
        }
        .padding(.horizontal, 12)
        .modifier(StudioSurface())
    }

    private func record(_ lane: Int) -> StemSetRecord? {
        guard let set = session.project.audioTracks?[lane].stem?.set else { return nil }
        return separator.record(set)
    }

    private var backingCard: some View {
        HStack(spacing: 10) {
            Text(verbatim: StemsCopy.text("Chords found: you can play your own backing")).font(.callout).foregroundStyle(Color.studioText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(StemsCopy.text("Backing track")) { session.presentEditor(.backing) }
                .font(StudioTypography.action).foregroundStyle(Color.mint).frame(minHeight: 44).buttonStyle(StudioQuietButtonStyle())
        }
        .padding(12)
        .modifier(StudioSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stems.backing")
    }

    private var notesButton: some View {
        Button { StemNotesRequest.shared.kind = nil; session.presentEditor(.stemNotes) } label: {
            Label { Text(verbatim: StemsCopy.text("Chords and notes from a stem…")) } icon: { Image(systemName: "music.note.list") }
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(StudioActionStyle(prominent: false))
        .accessibilityIdentifier("stem-mix.notes")
    }

    private var footer: some View {
        let bytes = Set(lanes.compactMap { record($0)?.id }).compactMap { separator.record($0)?.stemBytes }.reduce(0, +)
        return VStack(alignment: .leading, spacing: 4) {
            StemRightsLine()
            Text(verbatim: StemsCopy.format("Stems use %@ · remove them in Settings › Storage.", StemsText.bytes(bytes))).font(.caption).foregroundStyle(Color.muted)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button { session.presentEditor(.karaoke) } label: {
                Label { Text(verbatim: StemsCopy.text("Karaoke")) } icon: { Image(systemName: "music.mic") }
                    .frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
            }
            .luzFloatingAction().accessibilityIdentifier("stem-mix.karaoke")
            Button { session.presentEditor(.practicePlayer) } label: {
                Label { Text(verbatim: StemsCopy.text("Practice")) } icon: { Image(systemName: "metronome") }
                    .frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
            }
            .luzFloatingAction().accessibilityIdentifier("stem-mix.practice")
        }
        .padding(.horizontal, StudioMetrics.standard).padding(.bottom, 6)
    }
}

/// One stem (`stem-mix.row.<stem>`): cover, name, gain and pan, M and S, a meter and the volume slider. No animation:
/// this is an instrument.
private struct StemRow: View {
    @Bindable var session: Session
    let lane: Int
    let record: StemSetRecord?
    let remove: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var track: AudioTrack? { session.project.audioTracks?.indices.contains(lane) == true ? session.project.audioTracks?[lane] : nil }
    private var kind: StemKind { track?.stem?.kind ?? .other }
    private var tint: Color { Color.trackPalette[min(Color.trackPalette.count - 1, max(0, kind.color))] }
    private var id: String { "stem-mix.row." + kind.rawValue }

    var body: some View {
        if let track {
            VStack(alignment: .leading, spacing: 8) {
                // The menu hangs on the heading: over the slider, a finger that rested on the knob would open it.
                Group { if typeSize.isAccessibilitySize { headingColumn(track) } else { headingRow(track) } }
                    .contentShape(Rectangle()).contextMenu { menu(track) }
                if track.clips.isEmpty { silent } else { volume(track) }
            }
            .padding(.vertical, 10)
            .frame(minHeight: 92)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id)
            .accessibilityAction(named: Text(verbatim: StemsCopy.text("Only this one"))) { only() }
            .accessibilityAction(named: Text(verbatim: StemsCopy.text("3 dB louder"))) { nudge(3) }
            .accessibilityAction(named: Text(verbatim: StemsCopy.text("3 dB quieter"))) { nudge(-3) }
        }
    }

    private func headingRow(_ track: AudioTrack) -> some View {
        HStack(spacing: 10) {
            LuzArtTile(asset: kind.art, symbol: "waveform", shape: RoundedRectangle(cornerRadius: 10, style: .continuous), side: 40)
            name(track)
            switches(track)
        }
    }

    private func headingColumn(_ track: AudioTrack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            name(track)
            switches(track)
        }
    }

    private func name(_ track: AudioTrack) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: track.name).font(.headline).foregroundStyle(tint)
            Text(verbatim: StemsCopy.format("%@ dB · %@", StemMixing.decibels(track.gain), StemMixing.pan(track.pan))).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
            StemMeter(audio: session.audio, lane: lane, tint: tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func switches(_ track: AudioTrack) -> some View {
        HStack(spacing: 6) {
            Button { session.mixerImmediate { project in AudioTrackEditing.setMix(track.id, mute: !track.mute, in: &project) } } label: {
                Image(systemName: track.mute ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 44, height: 44)
                    .foregroundStyle(track.mute ? Color.ink : Color.studioText)
                    .background(track.mute ? Color.studioText : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            }
            .buttonStyle(StudioQuietButtonStyle(plate: false))
            .accessibilityLabel(Text(verbatim: StemsCopy.text("Mute")))
            .accessibilityValue(Text(LocalizedStringKey(track.mute ? "On" : "Off")))
            .accessibilityIdentifier("stem-mix.mute." + kind.rawValue)
            Button { session.mixerImmediate { project in AudioTrackEditing.setMix(track.id, solo: !track.solo, in: &project) } } label: {
                Text(verbatim: "S").font(.system(.body, design: .monospaced, weight: .semibold)).frame(width: 44, height: 44)
                    .foregroundStyle(track.solo ? Color.ink : Color.studioText)
                    .background(track.solo ? Color.mint : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            }
            .buttonStyle(StudioQuietButtonStyle(plate: false))
            .accessibilityLabel(Text(verbatim: StemsCopy.text("Solo")))
            .accessibilityValue(Text(LocalizedStringKey(track.solo ? "On" : "Off")))
            .accessibilityIdentifier("stem-mix.solo." + kind.rawValue)
        }
    }

    private func volume(_ track: AudioTrack) -> some View {
        HStack(spacing: 10) {
            SteadySlider(value: max(-40, min(6, track.gain)), in: -40...6, starts: { session.mixerGesture = false }, moves: { value in setGain(value.rounded()) },
                         settles: { value in setGain(value.rounded()); session.mixerGesture = false })
                .tint(tint)
                .accessibilityLabel(Text(verbatim: track.name))
                .accessibilityValue(Text(verbatim: StemsCopy.format("%@ dB", StemMixing.decibels(track.gain))))
                .accessibilityIdentifier("stem-mix.volume." + kind.rawValue)
            Text(verbatim: StemsCopy.format("%@ dB", StemMixing.decibels(track.gain))).font(.callout.monospacedDigit()).frame(width: 52, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    /// "audio removed" (or "audio on the original device") with "Separate again" (`stem-mix.reseparate`).
    private var silent: some View {
        HStack(spacing: 10) {
            CapsuleLabel(text: StemsCopy.text(record == nil ? "audio on the original device" : "audio removed"))
            Spacer(minLength: 0)
            Button(StemsCopy.text("Separate again")) { reseparate() }
                .font(StudioTypography.action).foregroundStyle(Color.mint).frame(minHeight: 44).buttonStyle(StudioQuietButtonStyle())
                .accessibilityIdentifier("stem-mix.reseparate")
        }
    }

    @ViewBuilder private func menu(_ track: AudioTrack) -> some View {
        Button(StemsCopy.text("Chords and notes from this stem…")) { StemNotesRequest.shared.kind = kind; session.presentEditor(.stemNotes) }
            .accessibilityIdentifier("stem-mix.row.\(kind.rawValue).notes")
        Button(StemsCopy.text("Only this one")) { only() }
        Button(StemsCopy.text("Reset volume")) { session.mixerImmediate { project in AudioTrackEditing.setMix(track.id, gain: 0, in: &project) } }
        Button(StemsCopy.text("Export stem…")) { session.presentEditor(.export) }
        Button(StemsCopy.text("Remove stem"), role: .destructive, action: remove)
    }

    private func setGain(_ value: Double) {
        guard let id = track?.id else { return }
        session.mixerEdit { project in AudioTrackEditing.setMix(id, gain: value, in: &project) }
    }
    private func nudge(_ step: Double) {
        guard let track else { return }
        session.mixerImmediate { project in AudioTrackEditing.setMix(track.id, gain: max(-40, min(6, track.gain + step)), in: &project) }
    }
    private func only() {
        let lane = self.lane
        session.mixerImmediate { project in StemMixing.only(lane, in: &project) }
    }
    private func reseparate() {
        let separator = StemSeparator.shared
        if separator.relink(session) > 0 { return }
        session.presentEditor(.stems)
    }
}

/// A 3 pt opaque level bar (15 Hz from the kernel's snapshot, as the Grid's `LevelBar`).
/// 84: it reads the engine itself. The row above it reads nothing that changes while the song plays, so the meter stood still.
private struct StemMeter: View {
    let audio: AudioController
    let lane: Int
    let tint: Color
    var body: some View {
        let level = EngineMeter.recording(lane).level(audio)
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.raised)
                Capsule().fill(tint).frame(width: geometry.size.width * CGFloat(min(1, max(0, level.squareRoot()))))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// "Remove stem" with its size (design §1.7 menu): the lane and its recording leave the song (one Undo).
private struct StemRemoveLaneDialog: ViewModifier {
    @Binding var lane: Int?
    @Bindable var session: Session

    func body(content: Content) -> some View {
        content.confirmationDialog(Text(verbatim: StemsCopy.text("Remove stem")),
                                   isPresented: Binding(get: { lane != nil }, set: { shown in if !shown { lane = nil } }), titleVisibility: .visible) {
            Button(StemsCopy.text("Remove stem"), role: .destructive) {
                if let lane, let id = session.project.audioTracks?[lane].id { session.edit { project in AudioTrackEditing.removeTrack(id, from: &project) } }
                lane = nil
            }
            Button(StemsCopy.text("Cancel"), role: .cancel) { lane = nil }
        }
    }
}

/// The panel's mixer edits (each one edit, one Undo).
enum StemMixing {
    static func lanes(_ project: Project) -> [Int] { StemLibrary.stemLanes(project) }
    static func muteVocals(_ project: inout Project) {
        for lane in lanes(project) where project.audioTracks![lane].stem?.kind == .vocals { project.audioTracks![lane].mute = true; project.audioTracks![lane].solo = false }
    }
    static func vocalsOnly(_ project: inout Project) {
        for lane in lanes(project) {
            let vocals = project.audioTracks![lane].stem?.kind == .vocals
            project.audioTracks![lane].solo = vocals
            if vocals { project.audioTracks![lane].mute = false }
        }
    }
    static func all(_ project: inout Project) {
        for lane in lanes(project) { project.audioTracks![lane].mute = false; project.audioTracks![lane].solo = false }
    }
    static func only(_ chosen: Int, in project: inout Project) {
        for lane in lanes(project) { project.audioTracks![lane].solo = lane == chosen; if lane == chosen { project.audioTracks![lane].mute = false } }
    }
    /// "−6", "0", "+3".
    static func decibels(_ gain: Double) -> String {
        let value = Int(gain.rounded())
        return value > 0 ? "+\(value)" : value < 0 ? "−\(-value)" : "0"
    }
    /// "centre", "L30", "R30".
    static func pan(_ pan: Double) -> String {
        if abs(pan) < 0.01 { return StemsCopy.text("centre") }
        return (pan < 0 ? "L" : "R") + String(Int((abs(pan) * 50).rounded()))
    }
}

/// Which stem "Chords and notes" opens on (the panel's row menu); nil = the first that makes sense.
@MainActor @Observable
final class StemNotesRequest {
    static let shared = StemNotesRequest()
    var kind: StemKind?
}

/// A stem lane in the Grid: its label and blocks open the stems panel, in the stem's role colour; a recorded lane keeps
/// the 54 audio tracks screen, the microphone and coral.
enum StemLane {
    static func color(_ track: AudioTrack) -> Color {
        guard let kind = track.stem?.kind else { return Color.record }
        return Color.trackPalette[min(Color.trackPalette.count - 1, max(0, kind.color))]
    }
    static func sheet(_ track: AudioTrack) -> Session.Sheet { track.stem == nil ? .audioTracks : .stemMix }
    static func symbol(_ track: AudioTrack) -> String { track.stem == nil ? "mic.fill" : "waveform" }
}
