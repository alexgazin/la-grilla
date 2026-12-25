import SwiftUI
import MusicDomain

/// 60 · Vocal studio › Pitch (design §2; architect A2.3; group H): the take's sung notes on the pitch
/// graph, dragged by semitones or cents, snapped to the song's scale, a chosen scale or one of the 9
/// handpan layouts, with "Snap to scale" and "Speed". Every gesture is one undo; edits never touch
/// the recording (the render queue plays a cached render, live and in exports).
struct PitchGraphView: View {
    @Bindable var session: Session
    let trackID: UUID
    @State private var data = VocalGraphData()
    @State private var start = 0.0
    @State private var bars = 4.0
    @State private var selected: UUID?
    @State private var handpans = false
    @State private var graphHeight: CGFloat = 260
    @State private var snapHold = SliderHold()
    @State private var speedHold = SliderHold()
    @Environment(\.dismiss) private var dismiss

    private var analysis: VoiceTakeAnalysis { VoiceTakeAnalysis.shared }
    private var renders: TuneRenderQueue { TuneRenderQueue.shared }
    private var records: [AudioAssetRecord] { VoiceTakeAnalysis.records(session.project, trackID: trackID) }
    private var takes: [VoiceTakeData] { records.compactMap { session.project.voiceTake($0.id) } }
    private var track: AudioTrack? { session.project.audioTracks?.first { $0.id == trackID } }
    private var secondsPerBar: Double { 240 / session.project.bpm }
    private var refreshKey: String { "\(session.project.id)|\(session.project.revision)|\(trackID)|\(analysis.framesVersion)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }.padding(16)
        }
        .background(Color.ink)
        .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.height } action: { height in graphHeight = min(320, max(220, height * 0.36)) }
        .onChange(of: refreshKey, initial: true) { _, _ in refresh() }
        .task(id: trackID) { analysis.ensure(session, trackID: trackID); renders.schedule(session) }
        .onEngineChange(of: { playheadPage }) { _, page in if let page, session.audio.playing { start = page } }
    }

    private func refresh() {
        data.refresh(session.project, trackID: trackID, framesVersion: analysis.framesVersion) { analysis.frames(for: $0) }
    }

    // MARK: States (design §2.6)

    @ViewBuilder private var content: some View {
        if records.isEmpty {
            LuzEmptyState(symbol: "waveform", title: VocalText.key("No takes on this track yet"), action: (VocalText.key("Record"), { dismiss() }), art: "vocal-pitch")
                .accessibilityIdentifier("vocal.empty")
        } else if takes.count < records.count, let progress = analysingProgress {
            analysing(progress)
        } else if data.lead.isEmpty {
            LuzEmptyState(symbol: "waveform", title: VocalText.key("No notes found"),
                          detail: VocalText.key("The take seems to be silence or noise. Tuning works with one voice."),
                          action: (VocalText.key("Play the take"), { session.togglePlay() }), art: "vocal-pitch")
                .accessibilityIdentifier("vocal.empty")
        } else {
            ready
        }
    }

    private var analysingProgress: (done: Double, total: Double)? {
        guard let record = records.first(where: { analysis.running[$0.id] != nil }) else { return nil }
        return (analysis.running[record.id] ?? 0, record.duration)
    }

    private func analysing(_ progress: (done: Double, total: Double)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LoadingSkeleton(caption: VocalText.key("Listening to the take: finding the notes…"))
            Text(verbatim: VocalText.f("%@ of %@", VocalText.number(Int(progress.done)), VocalText.f("%@ s", VocalText.number(Int(progress.total.rounded())))))
                .font(StudioTypography.index).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vocal.analyzing")
    }

    @ViewBuilder private var ready: some View {
        notices
        graph
        if renders.busy { rendering }
        if let blob = selectedBlob { NoteRow(blob: blob, name: name(Int(blob.target.rounded())), edit: noteEdit(blob)) { change in apply(change, to: blob) } }
        ScaleChips(session: session, takes: takes, handpans: $handpans) { change in editTakes(change) }
        snapControls
        ABCompare(playing: playingSide, a: VocalText.key("A · As sung"), b: VocalText.key("B · In key"), audition: audition, stop: stopAudition,
                  identifiers: ("vocal.ab.a", "vocal.ab.b", "vocal.ab.stop"))
        Button(VocalText.t("Make a melody from the voice"), systemImage: "pianokeys") { makeMelody() }
            .buttonStyle(StudioActionStyle(prominent: false)).frame(minHeight: 44)
            .disabled(session.project.tracks.count >= 8)
            .accessibilityIdentifier("vocal.to-midi")
        Text(VocalText.t("Edits never touch the recording: change or remove them any time. Exports sound the same."))
            .font(.caption).foregroundStyle(Color.muted)
    }

    @ViewBuilder private var notices: some View {
        let quality = records.compactMap { analysis.quality[$0.id] }
        if quality.contains(where: \.polyphonic) {
            LuzNotice(kind: .caution, text: VocalText.key("This sounds like chords or an instrument. Tuning, harmonies and words work with one voice."))
                .accessibilityIdentifier("vocal.notice.polyphonic")
        }
        let unsure = data.lead.filter { $0.unsure && !$0.edited }.count
        if unsure >= 3, Double(unsure) > 0.2 * Double(data.lead.count) {
            LuzNotice(kind: .caution, text: VocalText.countKey("vt.unsure.notes", unsure))
                .accessibilityIdentifier("vocal.notice.noisy")
        }
        if records.contains(where: { renders.takeStatus[$0.id] == .failed }) {
            LuzNotice(kind: .danger, text: VocalText.key("Couldn't re-render the voice; it plays as sung."), actions: [(VocalText.key("Retry"), { renders.retry(session) })])
                .accessibilityIdentifier("vocal.notice.render-failed")
        }
        if renders.queued > 1 {
            LuzNotice(kind: .info, text: VocalText.key("Re-rendering tracks one by one; playback may lag behind."))
                .accessibilityIdentifier("vocal.notice.queue")
        }
    }

    private var graph: some View {
        let polyphonic = records.contains { analysis.quality[$0.id]?.polyphonic == true }
        return VocalGraph(data: data, start: $start, bars: $bars, secondsPerBar: secondsPerBar, playhead: { playhead }, selected: selected, height: graphHeight,
                          name: name, leadInteractive: !polyphonic,
                          onSelect: { blob in selected = blob.id }, onPitch: setPitch, onToggle: toggle, onShift: shift)
            .disabled(polyphonic)
            .opacity(polyphonic ? 0.5 : 1)
    }

    private var rendering: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(VocalText.t("Re-rendering the voice…")).font(.caption).foregroundStyle(Color.muted)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color.raised, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vocal.rendering")
    }

    private var snapControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 84: each value re-renders the voice, so the song gets eleven a second at most and the last one always; the knob stays under
            // the finger. A quick drag to the end used to spring back to a quarter of the way.
            labelled(VocalText.t("Snap to scale"), value: VocalText.percent(snap)) {
                HStack(spacing: 8) {
                    sliderEnd("As sung")
                    SteadySlider(value: takes.first?.amount ?? 0, in: 0...1, hold: $snapHold, pace: 0.09, starts: { session.mixerGesture = false }, moves: { value in setSnap(value) },
                                 settles: { value in setSnap(value); session.mixerGesture = false }, caption: { Text(VocalText.t("Snap to scale")) })
                        .accessibilityValue(Text(verbatim: VocalText.percent(snap)))
                        .accessibilityIdentifier("vocal.snap")
                    sliderEnd("Right on the note")
                }
            }
            labelled(VocalText.t("Speed"), value: VocalText.milliseconds(shownSpeedMs)) {
                HStack(spacing: 8) {
                    sliderEnd("Natural")
                    SteadySlider(value: 1 - speedMs / VoiceTakeData.maximumSpeedMs, in: 0...1, hold: $speedHold, pace: 0.09, starts: { session.mixerGesture = false }, moves: { value in setSpeed(value) },
                                 settles: { value in setSpeed(value); session.mixerGesture = false }, caption: { Text(VocalText.t("Speed")) })
                        .accessibilityValue(Text(verbatim: VocalText.milliseconds(shownSpeedMs)))
                        .accessibilityIdentifier("vocal.speed")
                    sliderEnd("Robot")
                }
            }
            Toggle(VocalText.t("Leave vibrato alone"), isOn: Binding(get: { takes.first?.keepVibrato != false },
                                                                     set: { on in editTakes { take in take.keepVibrato = on ? nil : false } }))
                .tint(.mint).frame(minHeight: 44)
                .accessibilityIdentifier("vocal.keep-vibrato")
        }
    }

    private var speedMs: Double { takes.first?.speedMs ?? VoiceTakeData.defaultSpeedMs }
    /// What the labels say: the value under the finger, else the take's.
    private var snap: Double { snapHold.value ?? takes.first?.amount ?? 0 }
    private var shownSpeedMs: Double { speedHold.value.map { (1 - $0) * VoiceTakeData.maximumSpeedMs } ?? speedMs }
    private func setSnap(_ value: Double) { editTakes(coalescing: true) { take in take.amount = value > 0.005 ? value : nil } }
    private func setSpeed(_ value: Double) { editTakes(coalescing: true) { take in take.speedMs = (1 - value) * VoiceTakeData.maximumSpeedMs } }

    private func labelled<Control: View>(_ title: String, value: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(StudioTypography.action)
                Spacer()
                Text(verbatim: value).font(StudioTypography.index).foregroundStyle(Color.muted).monospacedDigit()
            }
            control()
        }
    }

    private func sliderEnd(_ key: String) -> some View { Text(VocalText.t(key)).font(StudioTypography.detail).foregroundStyle(Color.muted).accessibilityHidden(true) }

    // MARK: Playback and the A/B

    private var playhead: Double? {
        guard session.audio.playing, session.audio.tick.isFinite else { return nil }
        return session.audio.tick / Double(ppq) * 60 / session.project.bpm
    }
    /// The 4-bar page the playhead is on (the view follows it by pages, also with Reduce Motion).
    private var playheadPage: Double? {
        guard let playhead else { return nil }
        let window = bars * secondsPerBar
        return (playhead / window).rounded(.down) * window
    }
    private var playingSide: ABCompare.Side? {
        guard session.audio.playing, let side = renders.audition else { return nil }
        return side == .asSung ? .a : .b
    }
    private func audition(_ side: ABCompare.Side) {
        renders.setAudition(side == .a ? .asSung : .edited)
        if !session.audio.playing { session.togglePlay() }
    }
    private func stopAudition() {
        renders.setAudition(nil)
        if session.audio.playing { session.togglePlay() }
    }

    // MARK: Edits (one undo each)

    private var selectedBlob: VocalBlob? { data.lead.first { $0.id == selected } }
    private func name(_ pitch: Int) -> String { MusicalNotation.noteName(pitch, keyRoot: session.project.keyRoot, minor: session.project.minor) }

    private func editTakes(coalescing: Bool = false, _ change: @escaping (inout VoiceTakeData) -> Void) {
        let ids = Set(records.map(\.id))
        let apply: (inout Project) -> Void = { project in
            for index in (project.voiceTakes ?? []).indices where ids.contains(project.voiceTakes![index].assetID) { change(&project.voiceTakes![index]) }
        }
        if coalescing { session.coalescedMusicEdit(apply) } else { session.edit(apply) }
        renders.schedule(session)
    }

    private func editNote(_ blob: VocalBlob, _ change: @escaping (inout VoiceTakeData, SungNote, PitchCurve.Snap) -> Void) {
        guard let asset = blob.assetID, let track else { return }
        session.edit { project in
            guard let index = project.voiceTakes?.firstIndex(where: { take in take.assetID == asset }),
                  let note = project.voiceTakes![index].notes.first(where: { sung in sung.id == blob.id }) else { return }
            let snap = PitchCurve.snap(for: project.voiceTakes![index], project: project, track: track)
            change(&project.voiceTakes![index], note, snap)
        }
        renders.schedule(session)
    }

    private func noteEdit(_ blob: VocalBlob) -> PitchEdit? {
        blob.assetID.flatMap { session.project.voiceTake($0)?.edit(for: blob.id) }
    }

    private func setPitch(_ blob: VocalBlob, _ centre: Double) {
        selected = blob.id
        editNote(blob) { take, note, _ in
            var edit = take.edit(for: note.id) ?? PitchEdit(note: note.id)
            let clamped = max(0, min(127, centre))
            edit.center = abs(clamped - note.pitch) < 0.005 ? nil : clamped
            take.setEdit(edit)
        }
    }

    /// Double tap: "in key" ↔ "as sung" for this note.
    private func toggle(_ blob: VocalBlob) {
        editNote(blob) { take, note, snap in
            var edit = take.edit(for: note.id) ?? PitchEdit(note: note.id)
            let heading = PitchCurve.targetCenter(of: note, take: take, snap: snap)
            if PitchCurve.inKey(heading, snap: snap, at: note.onset) && abs(heading - note.pitch) > 0.005 {
                Self.keepAsSung(&take, note)
                return
            }
            edit.center = PitchCurve.snapped(note.pitch, to: snap.classes(at: note.onset))
            take.setEdit(edit)
        }
    }

    /// The note as sung: no edit, or, while the take snaps, its own centre held where it was sung.
    static func keepAsSung(_ take: inout VoiceTakeData, _ note: SungNote) {
        take.setEdit(PitchEdit(note: note.id, center: (take.amount ?? 0) > 0 && !note.isUnsure ? note.pitch : nil))
    }

    private func shift(_ blob: VocalBlob, _ startBy: Double, _ endBy: Double) {
        editNote(blob) { take, note, _ in
            var edit = take.edit(for: note.id) ?? PitchEdit(note: note.id)
            if startBy != 0 { edit.startShift = max(-1, min(1, (edit.startShift ?? 0) + startBy)) }
            if endBy != 0 { edit.endShift = max(-1, min(1, (edit.endShift ?? 0) + endBy)) }
            take.setEdit(edit)
        }
    }

    private func apply(_ change: NoteRow.Change, to blob: VocalBlob) {
        switch change {
        case .asSung: editNote(blob) { take, note, _ in Self.keepAsSung(&take, note) }
        case .steadier: editNote(blob) { take, note, _ in var edit = take.edit(for: note.id) ?? PitchEdit(note: note.id); edit.flatten = 1; take.setEdit(edit) }
        case .vibrato(let scale): editNote(blob) { take, note, _ in var edit = take.edit(for: note.id) ?? PitchEdit(note: note.id); edit.vibratoScale = scale; take.setEdit(edit) }
        case .semitone(let step): setPitch(blob, blob.target.rounded() + Double(step))
        case .split: editNote(blob) { take, note, _ in take.split(note.id) }
        case .join: editNote(blob) { take, note, _ in take.join(note.id) }
        }
    }

    private func makeMelody() {
        let id = trackID
        session.edit { project in try SungLine.makeMelody(from: id, in: &project) }
    }
}

/// The selected note's row under the graph (design §2.2): as sung, steadier, vibrato and more.
struct NoteRow: View {
    enum Change { case asSung, steadier, vibrato(Double?), semitone(Int), split, join }
    let blob: VocalBlob
    let name: String
    let edit: PitchEdit?
    let change: (Change) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: VocalText.f("%@ · was %@", name, VocalText.cents(blob.sung - blob.target.rounded())))
                .font(StudioTypography.action).monospacedDigit()
            HStack(spacing: 8) {
                Button(VocalText.t("As sung")) { change(.asSung) }.disabled(edit == nil && abs(blob.target - blob.sung) < 0.005).accessibilityIdentifier("vocal.note.as-sung")
                Button(VocalText.t("Steadier")) { change(.steadier) }.accessibilityIdentifier("vocal.note.flatten")
                vibrato
                more
            }
            .buttonStyle(StudioActionStyle(prominent: false))
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private var vibrato: some View {
        Menu {
            Button(VocalText.t("As sung")) { change(.vibrato(nil)) }
            Button(VocalText.t("Gentler")) { change(.vibrato(0.5)) }
            Button(VocalText.t("None")) { change(.vibrato(0)) }
        } label: {
            Text(VocalText.t("Vibrato ▾")).font(StudioTypography.action).frame(minHeight: 44)
        }
        .accessibilityIdentifier("vocal.note.vibrato")
    }

    private var more: some View {
        Menu {
            Button(VocalText.t("Up a semitone")) { change(.semitone(1)) }
            Button(VocalText.t("Down a semitone")) { change(.semitone(-1)) }
            Button(VocalText.t("Split")) { change(.split) }
            Button(VocalText.t("Join with next")) { change(.join) }
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44)
        }
        .accessibilityLabel(Text(VocalText.t("More")))
        .accessibilityIdentifier("vocal.note.more")
    }
}

/// "Scale": the tonic, the song's scale, plain scales, the 9 handpan layouts and "Follow the song's
/// chords" (design §2.4). The choice changes only this track's tuning, never the song's key.
struct ScaleChips: View {
    @Bindable var session: Session
    let takes: [VoiceTakeData]
    @Binding var handpans: Bool
    let edit: (@escaping (inout VoiceTakeData) -> Void) -> Void

    private var project: Project { session.project }
    private var first: VoiceTakeData? { takes.first }
    private var tonic: Int { first?.snapScale?.root ?? project.keyRoot }
    private var chords: Bool { first?.scale == .chordTones }
    private var current: String {
        if first?.scale == .chromatic { return "chromatic" }
        guard let kind = first?.snapScale?.kind else { return "song" }
        if kind.hasSuffix("pentatonic") { return "pentatonic" }
        return kind
    }
    private var hasChords: Bool { !ChordTones.timeline(project).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmallHeading(verbatim: VocalText.t("Scale"))
            ChipFlow {
                tonicMenu
                chip(VocalText.f("As in the song · %@", project.scaleName), id: "vocal.scale.song", on: current == "song") { choose(nil, kind: "song") }
                chip(VocalText.t("Major"), id: "vocal.scale.major", on: current == "major") { choose("major", kind: "major") }
                chip(VocalText.t("Minor"), id: "vocal.scale.minor", on: current == "minor") { choose("minor", kind: "minor") }
                chip(VocalText.t("Pentatonic"), id: "vocal.scale.pentatonic", on: current == "pentatonic") {
                    choose(project.minor ? "minor-pentatonic" : "major-pentatonic", kind: "pentatonic")
                }
                chip(VocalText.t("Chromatic"), id: "vocal.scale.chromatic", on: current == "chromatic") { choose(nil, kind: "chromatic") }
                chip(VocalText.t("Handpan ▾"), id: "vocal.scale.handpan", on: ScaleCatalog.kind(current)?.isHandpan == true) { handpans.toggle() }
                chip(VocalText.t("Follow the song's chords"), id: "vocal.scale.chords", on: chords) { toggleChords() }
                    .disabled(!hasChords)
            }
            if handpans { handpanChips }
            if !hasChords { Text(VocalText.t("No chords in these bars")).font(.caption).foregroundStyle(Color.muted) }
            if current != "song" {
                Text(VocalText.f("The song is in %@; the voice snaps to %@.", project.scaleName, chosenName)).font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    private var chosenName: String {
        if current == "chromatic" { return VocalText.t("Chromatic") }
        guard let snap = first?.snapScale, let kind = snap.catalog else { return project.scaleName }
        return Chord.roots[snap.root] + " " + NSLocalizedString(kind.name, comment: "Scale")
    }

    private var handpanChips: some View {
        ChipFlow {
            ForEach(ScaleCatalog.handpans) { kind in
                chip(NSLocalizedString(kind.name, comment: "Scale"), id: "vocal.scale.handpan.\(kind.id)", on: current == kind.id) { choose(kind.id, kind: kind.id) }
            }
        }
    }

    private var tonicMenu: some View {
        Menu {
            ForEach(0..<12, id: \.self) { root in
                Button(MusicalNotation.pitchClassName(root, keyRoot: project.keyRoot, minor: project.minor)) { setTonic(root) }
            }
        } label: {
            Text(verbatim: MusicalNotation.pitchClassName(tonic, keyRoot: project.keyRoot, minor: project.minor) + " ▾")
                .font(StudioTypography.action).padding(.horizontal, 14).frame(minHeight: 44)
                .background(Color.raised, in: Capsule())
        }
        .accessibilityLabel(Text(VocalText.t("Tonic")))
        .accessibilityValue(Text(verbatim: MusicalNotation.pitchClassName(tonic, keyRoot: project.keyRoot, minor: project.minor)))
        .accessibilityIdentifier("vocal.key")
    }

    private func chip(_ title: String, id: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if on { Image(systemName: "checkmark").font(StudioTypography.label).accessibilityHidden(true) }
                Text(verbatim: title).font(StudioTypography.action)
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .overlay { Capsule().strokeBorder(on ? Color.mint : Color.outline, lineWidth: on ? 1.5 : 0.75) }
            .contentShape(Capsule())
        }
        .buttonStyle(StudioQuietButtonStyle(radius: 22))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func choose(_ id: String?, kind: String) {
        let root = tonic, follow = chords
        edit { take in
            switch kind {
            case "song": take.snapScale = nil; take.scale = follow ? .chordTones : nil
            case "chromatic": take.snapScale = nil; take.scale = .chromatic
            default:
                guard let id else { return }
                take.snapScale = VocalSnapScale(kind: id, root: root); take.scale = follow ? .chordTones : nil
            }
        }
    }

    private func setTonic(_ root: Int) {
        let songKind = project.scale.flatMap { ScaleCatalog.kind($0.kind)?.id } ?? (project.minor ? "minor" : "major")
        edit { take in
            let kind = take.snapScale?.kind ?? songKind
            take.snapScale = VocalSnapScale(kind: kind, root: root)
            if take.scale == .chromatic { take.scale = nil }
        }
    }

    private func toggleChords() {
        let on = !chords
        edit { take in take.scale = on ? .chordTones : (take.scale == .chordTones ? nil : take.scale) }
    }
}
