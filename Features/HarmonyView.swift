import SwiftUI
import MusicDomain

/// 60 · Vocal studio › Harmony (design §3; architect A3; group H): harmony voices are ordinary,
/// editable notes written from the chord track by rules (`HarmonyWriter`), sung in the singer's own
/// voice (`HarmonyRenderPlan`, group T's engine) and played on the track's lane; plus the double.
struct HarmonyView: View {
    @Bindable var session: Session
    let trackID: UUID
    @State private var data = VocalGraphData()
    @State private var start = 0.0
    @State private var bars = 4.0
    @State private var selectedLine: UUID?
    @State private var selectedNote: UUID?
    @State private var drawing: UUID?
    @State private var expanded: Set<UUID> = []
    @Environment(\.dynamicTypeSize) private var typeSize

    private var analysis: VoiceTakeAnalysis { VoiceTakeAnalysis.shared }
    private var renders: TuneRenderQueue { TuneRenderQueue.shared }
    private var track: AudioTrack? { session.project.audioTracks?.first { $0.id == trackID } }
    private var lines: [HarmonyLine] { track?.harmonies ?? [] }
    private var lead: [SungLine.Placed] { track.map { HarmonyWriter.lead(session.project, track: $0) } ?? [] }
    private var refreshKey: String { "\(session.project.id)|\(session.project.revision)|\(trackID)|\(analysis.framesVersion)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }.padding(16)
        }
        .background(Color.ink)
        .onChange(of: refreshKey, initial: true) { _, _ in
            data.refresh(session.project, trackID: trackID, framesVersion: analysis.framesVersion) { analysis.frames(for: $0) }
        }
        .task(id: trackID) { analysis.ensure(session, trackID: trackID); renders.schedule(session) }
    }

    @ViewBuilder private var content: some View {
        if data.lead.isEmpty {
            LuzEmptyState(symbol: "waveform", title: VocalText.key("No notes found"),
                          detail: VocalText.key("The take seems to be silence or noise. Tuning works with one voice."), art: "vocal-pitch")
                .accessibilityIdentifier("vocal.empty")
        } else {
            graph
            chordsCaption
            if lines.isEmpty, ArtPlate.exists("vocal-harmony") { ArtPlate(asset: "vocal-harmony", height: 120) }
            if drawing != nil { drawBar }
            addTiles
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                HarmonyLineRow(session: session, trackID: trackID, line: line, index: index, lead: lead, expanded: expandedBinding(line.id))
            }
            notices
            if !lines.isEmpty {
                Button(VocalText.t("Rebuild from the voice"), systemImage: "arrow.triangle.2.circlepath") { rebuild() }
                    .buttonStyle(StudioActionStyle(prominent: false)).frame(minHeight: 44)
                    .accessibilityIdentifier("harmony.rebuild")
                ABCompare(playing: playingSide, a: VocalText.key("A · No harmonies"), b: VocalText.key("B · With harmonies"), audition: audition, stop: stopAudition,
                          identifiers: ("vocal.harmony.ab.a", "vocal.harmony.ab.b", "vocal.harmony.ab.stop"))
            }
            DoublingCard(session: session, trackID: trackID)
            Text(VocalText.t("This is your own voice moved to the notes. Not a synth, not AI.")).font(.caption).foregroundStyle(Color.muted)
        }
    }

    // MARK: Graph and chords

    private var harmonyBlobs: [VocalBlob] {
        let bpm = session.project.bpm
        var result: [VocalBlob] = []
        for line in lines where line.muted != true {
            let focus = selectedLine == nil || selectedLine == line.id
            for note in line.notes {
                let start = AudioTrackEditing.seconds(ticks: note.tick, bpm: bpm)
                result.append(VocalBlob(id: note.id, index: result.count, assetID: nil, start: start, end: start + AudioTrackEditing.seconds(ticks: note.duration, bpm: bpm),
                                        sung: Double(note.pitch), target: Double(note.pitch), inKey: true, unsure: false, edited: note.edited == true,
                                        syllable: nil, harmony: true, dimmed: !focus))
            }
        }
        return result
    }

    private var drawAction: ((Double, Int) -> Void)? {
        guard drawing != nil else { return nil }
        return { seconds, pitch in draw(seconds, pitch) }
    }

    private var graph: some View {
        VocalGraph(data: data, harmonies: harmonyBlobs, start: $start, bars: $bars, secondsPerBar: 240 / session.project.bpm, playhead: nil, selected: selectedNote,
                   height: 240, name: { MusicalNotation.noteName($0, keyRoot: session.project.keyRoot, minor: session.project.minor) }, leadInteractive: false,
                   onSelect: select, onPitch: move, onToggle: { _ in }, onShift: { _, _, _ in }, onTapEmpty: drawAction)
    }

    private var chordsCaption: some View {
        let timeline = ChordTones.timeline(session.project)
        var symbols: [String] = []
        for placed in lead {
            guard let chord = ChordTones.span(at: placed.tick, in: timeline)?.chord else { continue }
            let name = MusicalNotation.chordSymbol(chord, keyRoot: session.project.keyRoot, minor: session.project.minor)
            if symbols.last != name, symbols.count < 8 { symbols.append(name) }
        }
        return Group {
            if symbols.isEmpty {
                LuzNotice(kind: .info, text: VocalText.keyed("These bars have no chords, so harmonies follow %@.", session.project.scaleName))
                    .accessibilityIdentifier("vocal.harmony.scale-notice")
            } else {
                Text(VocalText.f("Chords: %@", symbols.joined(separator: " · "))).font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    private var drawBar: some View {
        HStack {
            Text(VocalText.t("Touch the graph; notes snap to the scale. Drag to lengthen.")).font(.caption).foregroundStyle(Color.studioText)
            Spacer(minLength: 8)
            Button(VocalText.t("Done")) { drawing = nil }.buttonStyle(StudioActionStyle(prominent: false)).frame(minHeight: 44)
        }
        .padding(12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vocal.harmony.draw")
    }

    // MARK: Adding voices

    private var addTiles: some View {
        let full = lines.count >= HarmonyLine.maximumLines
        let columns = [GridItem(.flexible(), spacing: 12)] + (typeSize.isAccessibilitySize ? [] : [GridItem(.flexible(), spacing: 12)])
        return VStack(alignment: .leading, spacing: 8) {
            SmallHeading(verbatim: VocalText.t("Add harmony"))
            LazyVGrid(columns: columns, spacing: 12) {
                tile("Third above", detail: "the chord tone above your note", symbol: "arrow.up", id: "vocal.harmony.add.third-up", interval: .thirdAbove)
                tile("Fifth", detail: "the chord's fifth, above", symbol: "arrow.up.to.line", id: "vocal.harmony.add.fifth", interval: .fifthAbove)
                tile("Octave", detail: "an octave below, fuller", symbol: "arrow.down.to.line", id: "vocal.harmony.add.octave", interval: .octaveBelow)
                tile("Your own line", detail: "draw the notes yourself", symbol: "pencil.line", id: "vocal.harmony.add.custom", interval: .custom)
            }
            .disabled(full)
            if full {
                Text(VocalText.t("Up to three harmony voices a track.")).font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("vocal.harmony.limit")
            }
        }
    }

    private func tile(_ title: String, detail: String, symbol: String, id: String, interval: HarmonyInterval) -> some View {
        SelectableTile(isSelected: false, tint: .harmony, symbol: symbol, title: VocalText.key(title), detail: VocalText.key(detail)) { add(interval) }
            .accessibilityIdentifier(id)
    }

    private func add(_ interval: HarmonyInterval) {
        var made: UUID?
        let id = trackID
        session.edit { project in made = try HarmonyWriter.addLine(interval, track: id, to: &project) }
        if let made {
            selectedLine = made
            if interval == .custom { drawing = made }
        }
        renders.schedule(session)
    }

    @ViewBuilder private var notices: some View {
        if let line = lines.first(where: { HarmonyWriter.farFromVoice($0, lead: lead) > 0 }) {
            let count = HarmonyWriter.farFromVoice(line, lead: lead)
            LuzNotice(kind: .caution, text: VocalText.keyed("%@ harmony notes are far from your voice and sound unnatural.", VocalText.number(count)),
                      actions: [(VocalText.key("An octave down"), { octaveDownFar(line) })])
                .accessibilityIdentifier("vocal.harmony.range")
        }
        if lines.contains(where: { renders.choirLines.contains($0.id) }) {
            LuzNotice(kind: .danger, text: VocalText.key("The harmony didn't render; the notes are kept and the “oo” choir plays them."),
                      actions: [(VocalText.key("Retry"), { renders.retry(session) })])
                .accessibilityIdentifier("vocal.harmony.failed")
        }
    }

    // MARK: Edits

    private func expandedBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) }, set: { open in if open { expanded.insert(id) } else { expanded.remove(id) } })
    }

    private func select(_ blob: VocalBlob) {
        selectedNote = blob.id
        selectedLine = lines.first { line in line.notes.contains { note in note.id == blob.id } }?.id
    }

    private func editLine(_ id: UUID, _ change: @escaping (inout HarmonyLine) -> Void) {
        let track = trackID
        session.edit { project in
            guard let t = project.audioTracks?.firstIndex(where: { audio in audio.id == track }), let l = project.audioTracks![t].harmonies?.firstIndex(where: { voice in voice.id == id }) else { return }
            change(&project.audioTracks![t].harmonies![l])
        }
        renders.schedule(session)
    }

    private func move(_ blob: VocalBlob, _ centre: Double) {
        guard let line = lines.first(where: { line in line.notes.contains { note in note.id == blob.id } }) else { return }
        let pitch = max(0, min(127, Int(centre.rounded())))
        editLine(line.id) { line in
            guard let n = line.notes.firstIndex(where: { note in note.id == blob.id }) else { return }
            line.notes[n].pitch = pitch; line.notes[n].edited = true
        }
    }

    private func draw(_ seconds: Double, _ pitch: Int) {
        guard let id = drawing else { return }
        let project = session.project
        let tick = max(0, min(project.length - ppq / 2, (AudioTrackEditing.ticks(seconds: seconds, bpm: project.bpm) / (ppq / 4)) * (ppq / 4)))
        let snapped = Int(PitchCurve.snapped(Double(pitch), to: project.pitchClasses))
        editLine(id) { line in
            guard !line.notes.contains(where: { note in note.tick <= tick && tick < note.tick + note.duration }) else { return }
            line.notes.append(HarmonyNote(tick: tick, duration: min(ppq, project.length - tick), pitch: max(0, min(127, snapped)), edited: true))
            line.notes.sort { first, second in first.tick < second.tick }
        }
    }

    private func octaveDownFar(_ line: HarmonyLine) {
        let sung = Dictionary(lead.map { ($0.note.id, $0.note.pitch) }, uniquingKeysWith: { first, _ in first })
        editLine(line.id) { line in
            for index in line.notes.indices {
                guard let source = line.notes[index].source.flatMap({ id in sung[id] }), abs(Double(line.notes[index].pitch) - source) > 7 else { continue }
                line.notes[index].pitch = max(0, line.notes[index].pitch - 12); line.notes[index].edited = true
            }
        }
    }

    private func rebuild() {
        let id = trackID
        session.edit { project in HarmonyWriter.rebuildAll(track: id, in: &project) }
        renders.schedule(session)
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
}

/// One harmony voice (design §3.1 item 4): name, notes, mute, its notes, the menu, and three knobs.
struct HarmonyLineRow: View {
    @Bindable var session: Session
    let trackID: UUID
    let line: HarmonyLine
    let index: Int
    let lead: [SungLine.Placed]
    @Binding var expanded: Bool

    private var renders: TuneRenderQueue { TuneRenderQueue.shared }
    private var title: String { VocalText.f("Harmony %@ · %@", VocalText.number(index + 1), VocalText.t(Self.intervalKey(line.interval))) }

    static func intervalKey(_ interval: HarmonyInterval) -> String {
        switch interval {
        case .thirdAbove: "third above"
        case .thirdBelow: "third below"
        case .fifthAbove: "fifth above"
        case .fifthBelow: "fifth below"
        case .sixthAbove: "sixth above"
        case .octaveAbove: "an octave above"
        case .octaveBelow: "an octave below"
        case .custom: "your own line"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if renders.harmonyStatus[line.id] == .rendering { rendering }
            if expanded { knobs }
        }
        .padding(12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vocal.harmony.row.\(index)")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { withAnimation(Luz.Motion.morph) { expanded.toggle() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "music.note.list").foregroundStyle(Color.harmony).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title).font(StudioTypography.action).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
                        Text(verbatim: VocalText.count("vt.harmony.notes", line.notes.count)).font(.caption).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(StudioQuietButtonStyle())
            .accessibilityLabel(Text(verbatim: title + ", " + VocalText.count("vt.harmony.notes", line.notes.count)))
            .accessibilityValue(Text(VocalText.t(expanded ? "open" : "closed")))
            Button { edit { $0.muted = $0.muted == true ? nil : true } } label: {
                Text(verbatim: "M").font(StudioTypography.action).frame(width: 44, height: 44)
                    .foregroundStyle(line.muted == true ? Color.ink : Color.studioText)
                    .background(line.muted == true ? Color.harmony : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            }
            .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.cell))
            .accessibilityLabel(Text(VocalText.t("Mute")))
            .accessibilityValue(Text(VocalText.t(line.muted == true ? "On" : "Off")))
            .accessibilityIdentifier("vocal.harmony.mute.\(index)")
            NavigationLink { HarmonyNotesRoll(session: session, trackID: trackID, lineID: line.id, title: title) } label: {
                Text(VocalText.t("Notes ›")).font(StudioTypography.action).frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityIdentifier("vocal.harmony.notes.\(index)")
            menu
        }
    }

    private var menu: some View {
        Menu {
            Button(VocalText.t("An octave above")) { edit { line in for n in line.notes.indices { line.notes[n].pitch = min(127, line.notes[n].pitch + 12); line.notes[n].edited = true } } }
            Button(VocalText.t("An octave down")) { edit { line in for n in line.notes.indices { line.notes[n].pitch = max(0, line.notes[n].pitch - 12); line.notes[n].edited = true } } }
            Button(VocalText.t("Rebuild from the voice")) { rebuild() }
            Button(VocalText.t("Delete voice"), role: .destructive) { delete() }
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44)
        }
        .accessibilityLabel(Text(VocalText.t("More")))
        .accessibilityIdentifier("vocal.harmony.menu.\(index)")
    }

    private var rendering: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(VocalText.f("Building from your voice · %@ of %@", VocalText.number(index + 1), VocalText.number(max(1, (session.project.audioTracks?.first { $0.id == trackID }?.harmonies?.count ?? 1)))))
                .font(.caption).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vocal.harmony.rendering")
    }

    private var knobs: some View {
        HStack(spacing: 12) {
            LuzKnob(title: VocalText.key("Tone"), value: binding(\.formantSemitones, fallback: 0), range: -3...3, defaultValue: 0, detents: [0], bipolar: true, tint: .harmony,
                    format: { String(format: "%+.1f", $0) }, onEditingChanged: finished, identifier: "vocal.harmony.formant.\(index)")
            LuzKnob(title: VocalText.key("Looseness"), value: binding(\.spreadMs, fallback: 15), range: 10...30, defaultValue: 15, tint: .harmony,
                    format: { VocalText.milliseconds($0) }, onEditingChanged: finished, identifier: "vocal.harmony.spread.\(index)")
            LuzKnob(title: VocalText.key("Pan"), value: binding(\.pan, fallback: 0), range: -1...1, defaultValue: 0, detents: [0], bipolar: true, tint: .harmony,
                    format: { VocalText.number(Int(($0 * 100).rounded())) }, onEditingChanged: finished, identifier: "vocal.harmony.pan.\(index)")
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottomLeading) { Text(VocalText.t("lower is darker")).font(StudioTypography.detail).foregroundStyle(Color.muted).offset(y: 16) }
        .padding(.bottom, 16)
    }

    private func binding(_ path: WritableKeyPath<HarmonyLine, Double?>, fallback: Double) -> Binding<Double> {
        Binding(get: { line[keyPath: path] ?? fallback }, set: { value in
            let id = line.id, track = trackID
            session.coalescedMusicEdit { project in
                guard let t = project.audioTracks?.firstIndex(where: { audio in audio.id == track }), let l = project.audioTracks![t].harmonies?.firstIndex(where: { voice in voice.id == id }) else { return }
                project.audioTracks![t].harmonies![l][keyPath: path] = value
            }
        })
    }

    private func finished(_ editing: Bool) {
        guard !editing else { return }
        session.mixerGesture = false
        renders.schedule(session)
    }

    private func edit(_ change: @escaping (inout HarmonyLine) -> Void) {
        let id = line.id, track = trackID
        session.edit { project in
            guard let t = project.audioTracks?.firstIndex(where: { audio in audio.id == track }), let l = project.audioTracks![t].harmonies?.firstIndex(where: { voice in voice.id == id }) else { return }
            change(&project.audioTracks![t].harmonies![l])
        }
        renders.schedule(session)
    }

    private func rebuild() {
        let lead = self.lead
        edit { line in
            let project = session.project
            line = HarmonyWriter.rebuild(line, lead: lead, project: project)
        }
    }

    private func delete() {
        let id = line.id, track = trackID
        session.edit { project in
            guard let t = project.audioTracks?.firstIndex(where: { audio in audio.id == track }) else { return }
            let left = (project.audioTracks![t].harmonies ?? []).filter { voice in voice.id != id }
            project.audioTracks![t].harmonies = left.isEmpty ? nil : left
            AudioTrackEditing.normalize(&project)
        }
        renders.schedule(session)
    }
}

/// A harmony voice's notes as a list (design §3.3): each note moves by semitones or goes; edited
/// notes stay when the line is rebuilt. Reached from "Notes ›" and from the piano roll's tracks.
struct HarmonyNotesRoll: View {
    @Bindable var session: Session
    let trackID: UUID
    let lineID: UUID
    let title: String

    private var line: HarmonyLine? { session.project.audioTracks?.first { $0.id == trackID }?.harmonies?.first { $0.id == lineID } }
    private var voiceName: String { session.project.audioTracks?.first { $0.id == trackID }?.name ?? "" }

    var body: some View {
        List {
            SwiftUI.Section {
                Text(VocalText.t("Plays in your voice")).font(.caption).foregroundStyle(Color.muted)
                Text(VocalText.f("voice: %@", voiceName)).font(.caption).foregroundStyle(Color.harmony)
            }
            SwiftUI.Section {
                ForEach(Array((line?.notes ?? []).enumerated()), id: \.element.id) { index, note in row(note, index: index) }
                    .onDelete(perform: delete)
            }
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("harmony.notes")
    }

    private func row(_ note: HarmonyNote, index: Int) -> some View {
        let name = MusicalNotation.noteName(note.pitch, keyRoot: session.project.keyRoot, minor: session.project.minor)
        return Stepper {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(StudioTypography.action)
                Text(verbatim: MusicalPosition(tick: note.tick).description + (note.edited == true ? " · " + VocalText.t("edited") : "")).font(.caption).foregroundStyle(Color.muted)
            }
        } onIncrement: { setPitch(note, note.pitch + 1) } onDecrement: { setPitch(note, note.pitch - 1) }
        .accessibilityValue(Text(verbatim: name))
        .accessibilityIdentifier("harmony.notes.row.\(index)")
    }

    private func edit(_ change: @escaping (inout HarmonyLine) -> Void) {
        let track = trackID, id = lineID
        session.edit { project in
            guard let t = project.audioTracks?.firstIndex(where: { audio in audio.id == track }), let l = project.audioTracks![t].harmonies?.firstIndex(where: { voice in voice.id == id }) else { return }
            change(&project.audioTracks![t].harmonies![l])
        }
        TuneRenderQueue.shared.schedule(session)
    }

    private func setPitch(_ note: HarmonyNote, _ pitch: Int) {
        edit { line in
            guard let n = line.notes.firstIndex(where: { other in other.id == note.id }) else { return }
            line.notes[n].pitch = max(0, min(127, pitch)); line.notes[n].edited = true
        }
    }

    private func delete(_ offsets: IndexSet) {
        let ids = offsets.compactMap { line?.notes.indices.contains($0) == true ? line?.notes[$0].id : nil }
        edit { line in line.notes.removeAll { note in ids.contains(note.id) } }
    }
}

/// "Doubling" (design §3.4): one amount, artificial (a seeded ADT copy left and right, nothing
/// rendered) or a second take of the same bars panned opposite.
struct DoublingCard: View {
    @Bindable var session: Session
    let trackID: UUID

    private var track: AudioTrack? { session.project.audioTracks?.first { $0.id == trackID } }
    private var double: DoubleSettings? { track?.double }
    /// 85: a slider pulled to 0 takes the doubling away. The way up again brings the second take back; it used to become the artificial copy.
    @State private var second: DoubleSettings?
    private var bySecondTake: Bool { (double ?? second)?.mode == .real }
    private var canReal: Bool { track.map(VocalExtras.canDoubleWithSecondTake) ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SmallHeading(verbatim: VocalText.t("Doubling"))
            HStack {
                Text(VocalText.t("Doubling")).font(StudioTypography.action)
                Spacer()
                Text(verbatim: VocalText.percent(double?.amount ?? 0)).font(StudioTypography.index).foregroundStyle(Color.muted)
            }
            SteadySlider(value: double?.amount ?? 0, in: 0...1, starts: { session.mixerGesture = false }, moves: { amount in setAmount(amount) }, settles: { amount in
                setAmount(amount); session.mixerGesture = false; TuneRenderQueue.shared.schedule(session)
            }, caption: { Text(VocalText.t("Doubling")) })
                .accessibilityValue(Text(verbatim: VocalText.percent(double?.amount ?? 0)))
                .accessibilityIdentifier("vocal.double.amount")
            Text(VocalText.t("A copy of the voice, slightly detuned and delayed, left and right.")).font(.caption).foregroundStyle(Color.muted)
            HStack(spacing: 4) {
                kind(VocalText.t("Artificial"), real: false, id: "vocal.double.kind.0")
                kind(VocalText.t("Second take"), real: true, id: "vocal.double.kind.1").disabled(!canReal)
            }
            .padding(4)
            .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            if !canReal { Text(VocalText.t("These bars need a second take: record them in a loop.")).font(.caption).foregroundStyle(Color.muted) }
        }
        .padding(12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private func kind(_ title: String, real: Bool, id: String) -> some View {
        let on = bySecondTake == real
        return Button { choose(real: real) } label: {
            Text(verbatim: title).font(StudioTypography.label).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? Color.ink : Color.studioText)
                .background(on ? Color.mint : Color.clear, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.cell))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func setAmount(_ amount: Double) {
        if let double { second = double.mode == .real ? double : nil }
        let id = trackID, real = bySecondTake && canReal, take = second?.take
        session.coalescedMusicEdit { project in
            guard let t = project.audioTracks?.firstIndex(where: { audio in audio.id == id }) else { return }
            var next = DoubleSettings.artificial(amount: amount)
            if real, next != nil { next?.mode = .real; next?.take = take }
            project.audioTracks![t].double = next
            AudioTrackEditing.normalize(&project)
        }
    }

    private func choose(real: Bool) {
        guard !real || canReal else { return }
        second = nil
        let id = trackID
        session.edit { project in
            guard let t = project.audioTracks?.firstIndex(where: { audio in audio.id == id }) else { return }
            let track = project.audioTracks![t]
            var settings = track.double ?? DoubleSettings.artificial(amount: 0.5) ?? DoubleSettings(mode: .artificial)
            if real {
                settings.mode = .real
                settings.take = AudioComp.secondTake(track)
            } else {
                settings.mode = .artificial; settings.take = nil
            }
            project.audioTracks![t].double = settings
            AudioTrackEditing.normalize(&project)
        }
        TuneRenderQueue.shared.schedule(session)
    }
}
