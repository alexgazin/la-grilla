import SwiftUI
import MusicDomain

/// 60 · Vocal studio › Words (design §6.1; architect A6; group H): the part's syllables laid on the
/// starts of the sung notes by `LyricAligner` (no speech recognition: the words come from the lyrics
/// the musician or Claude wrote), corrected by hand, one undo per change.
struct LyricsWordsView: View {
    @Bindable var session: Session
    let trackID: UUID
    @State private var data = VocalGraphData()
    @State private var start = 0.0
    @State private var bars = 4.0
    @State private var sectionID: UUID?
    @State private var writing = false
    @State private var editingSlot: Int?
    @State private var draft = ""

    private var analysis: VoiceTakeAnalysis { VoiceTakeAnalysis.shared }
    private var track: AudioTrack? { session.project.audioTracks?.first { $0.id == trackID } }
    /// Parts the track sings in.
    private var sections: [MusicDomain.Section] {
        guard let track else { return [] }
        let notes = SungLine.notes(session.project, track: track)
        return session.project.sections.filter { section in notes.contains { note in note.tick >= section.start && note.tick < section.start + section.length } }
    }
    private var section: MusicDomain.Section? { sections.first { $0.id == sectionID } ?? sections.first }
    private var lyrics: String { section?.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private var slots: [SungLine.Placed] {
        guard let track, let section else { return [] }
        return SyllableEditing.slots(session.project, track: track, section: section)
    }
    private var refreshKey: String { "\(session.project.id)|\(session.project.revision)|\(trackID)|\(analysis.framesVersion)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }.padding(16)
        }
        .background(Color.ink)
        .onChange(of: refreshKey, initial: true) { _, _ in
            data.refresh(session.project, trackID: trackID, framesVersion: analysis.framesVersion) { analysis.frames(for: $0) }
        }
        .task(id: "\(section?.id.uuidString ?? "")|\(lyrics)") { alignIfNeeded() }
        .navigationDestination(isPresented: $writing) { LyricsWriter(session: session, sectionID: section?.id) }
        .alert(VocalText.t("Syllable"), isPresented: Binding(get: { editingSlot != nil }, set: { if !$0 { editingSlot = nil } })) {
            TextField(VocalText.t("Syllable"), text: $draft)
            Button(VocalText.t("Done")) { if let slot = editingSlot { change(.text(draft), at: slot) }; editingSlot = nil }
            Button(VocalText.t("Cancel"), role: .cancel) { editingSlot = nil }
        }
    }

    @ViewBuilder private var content: some View {
        if data.lead.isEmpty {
            LuzEmptyState(symbol: "waveform", title: VocalText.key("No notes found"),
                          detail: VocalText.key("The take seems to be silence or noise. Tuning works with one voice."), art: "vocal-pitch")
                .accessibilityIdentifier("vocal.empty")
        } else {
            source
            if lyrics.isEmpty {
                LuzEmptyState(symbol: "text.quote", title: VocalText.key("Words first"), detail: VocalText.key("Write the part's lyrics and I'll lay the syllables on the sung notes."),
                              action: (VocalText.key("Write lyrics"), { writing = true }), art: "empty-lyrics")
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("vocal.words.empty")
                Button(VocalText.t("Write lyrics")) { writing = true }
                    .buttonStyle(StudioActionStyle(prominent: false)).frame(minHeight: 44)
                    .accessibilityIdentifier("vocal.words.write")
            } else {
                fit
                VocalGraph(data: data, start: $start, bars: $bars, secondsPerBar: 240 / session.project.bpm, playhead: nil, selected: nil, height: 220,
                           name: { MusicalNotation.noteName($0, keyRoot: session.project.keyRoot, minor: session.project.minor) }, leadInteractive: false, showsSyllables: true)
                syllableRow
            }
            Text(VocalText.t("Syllables land on the starts of the sung notes. No speech recognition: the words come from your lyrics."))
                .font(.caption).foregroundStyle(Color.muted)
        }
    }

    // MARK: Source and fit

    private var source: some View {
        let lines = lyrics.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        return Menu {
            ForEach(sections) { part in
                Button(part.name) { sectionID = part.id }
            }
            Button(VocalText.t("Write…")) { writing = true }
        } label: {
            HStack {
                Text(VocalText.f("Words: from %@ · %@ lines ▾", section?.name ?? "", VocalText.number(lines))).font(StudioTypography.action)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("vocal.words.source")
    }

    private var fit: some View {
        let count = LyricAligner.syllables(lyrics).count, notes = slots.count
        // What lies under the notes (a joined syllable counts as its parts) against the part's words.
        let placed = slots.compactMap(\.note.syllable).filter { $0 != LyricAligner.melisma }
            .reduce(0) { total, text in total + max(1, Syllables.line(text.replacingOccurrences(of: "-", with: "")).count) }
        let summary = placed == 0 ? LyricAligner.fitSummary(syllables: count, notes: notes) : LyricAligner.fitSummary(syllables: count, notes: placed)
        let text = summary.fits ? VocalText.t("A syllable for every note")
            : VocalText.f("%@ syllables · %@ notes: %@ extra", VocalText.number(count), VocalText.number(notes), VocalText.number(summary.extra))
        return HStack(spacing: 8) {
            Text(verbatim: text).font(.callout).accessibilityIdentifier("vocal.words.fit")
            Spacer(minLength: 8)
            Button(VocalText.t("Fit")) { align(fitting: true) }
                .buttonStyle(StudioActionStyle(prominent: false)).frame(minHeight: 44)
                .disabled(summary.fits)
                .accessibilityIdentifier("vocal.words.fix")
        }
    }

    // MARK: Syllables

    private var syllableRow: some View {
        let texts = slots.map(\.note.syllable)
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(slots.enumerated()), id: \.element.note.id) { index, slot in
                    SyllableChip(index: index, text: texts[index], note: MusicalNotation.noteName(slot.pitch, keyRoot: session.project.keyRoot, minor: session.project.minor),
                                 edit: { draft = texts[index] ?? ""; editingSlot = index }, change: { edit in change(edit, at: index) })
                }
            }
            .padding(.vertical, 4)
        }
        .accessibilityIdentifier("lyrics.syllables")
    }

    private func alignIfNeeded() {
        guard !lyrics.isEmpty, !slots.isEmpty, slots.allSatisfy({ $0.note.syllable == nil }) else { return }
        align(fitting: false)
    }

    private func align(fitting: Bool) {
        guard let track, let section else { return }
        let words = lyrics, analysis = self.analysis
        let records = Dictionary((session.project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        session.edit { project in
            LyricAligner.apply(lyrics: words, section: section, track: track, to: &project, frames: { id in records[id].flatMap { record in analysis.frames(for: record) } }, fitting: fitting)
        }
    }

    private func change(_ change: SyllableEditing.Change, at index: Int) {
        let current = slots
        guard let next = SyllableEditing.apply(change, at: index, to: current.map(\.note.syllable)) else { Luz.Haptics.selection(); return }
        session.edit { project in SyllableEditing.write(next, slots: current, to: &project) }
    }
}

/// A syllable under its note: tap to edit, hold for the menu; VoiceOver moves it between notes.
struct SyllableChip: View {
    let index: Int
    let text: String?
    let note: String
    let edit: () -> Void
    let change: (SyllableEditing.Change) -> Void

    private var shown: String { text == LyricAligner.melisma ? "—" : (text ?? "·") }

    var body: some View {
        Button(action: edit) {
            VStack(spacing: 2) {
                Text(verbatim: shown).font(StudioTypography.action).foregroundStyle(text == nil ? Color.muted : Color.studioText)
                Text(verbatim: note).font(StudioTypography.index).foregroundStyle(Color.muted)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.cell))
        .contextMenu {
            Button(VocalText.t("Split syllable")) { change(.split) }
            Button(VocalText.t("words.join-next")) { change(.joinNext) }
            Button(VocalText.t("Stretch over the next note")) { change(.stretch) }
            Button(VocalText.t("Shift the rest right")) { change(.shiftRestRight) }
        }
        .accessibilityLabel(Text(verbatim: VocalText.f("Syllable %@, note %@", shown, note)))
        .accessibilityAction(named: Text(VocalText.t("Edit"))) { edit() }
        .accessibilityAction(named: Text(VocalText.t("Move syllable to next note"))) { change(.moveRight) }
        .accessibilityAction(named: Text(VocalText.t("Move syllable to previous note"))) { change(.moveLeft) }
        .accessibilityIdentifier("vocal.syllable.\(index)")
    }
}

/// "Write…": the part's lyrics, one line per phrase, as the Lyrics sheet keeps them (one undo).
struct LyricsWriter: View {
    @Bindable var session: Session
    let sectionID: UUID?
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                .accessibilityLabel(Text(VocalText.t("Lyrics")))
                .accessibilityIdentifier("vocal.words.editor")
            Text(VocalText.f("%@ syllables", VocalText.number(Syllables.count(text)))).font(.caption).foregroundStyle(Color.muted)
        }
        .padding(16)
        .background(Color.ink)
        .navigationTitle(Text(VocalText.t("Write lyrics")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(VocalText.t("Done")) { save(); dismiss() } } }
        .onAppear { text = session.project.sections.first { $0.id == sectionID }?.lyrics ?? "" }
    }

    private func save() {
        guard let id = sectionID else { return }
        let words = String(text.prefix(4_000))
        session.edit { project in
            guard let index = project.sections.firstIndex(where: { part in part.id == id }) else { return }
            project.sections[index].lyrics = words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : words
        }
    }
}

// MARK: - Piano roll and voice → MIDI (design §6.2)

/// The piano roll's tools for words: syllables shown under the notes, and the part's words laid on
/// the notes (by their gaps; there is no take to read onsets from).
struct SyllableTools: View {
    @Bindable var session: Session
    let patternID: UUID
    @AppStorage("notes.syllables") private var show = false

    var body: some View {
        Toggle(VocalText.t("Syllables under notes"), isOn: $show).accessibilityIdentifier("notes.tools.syllables")
        Button(VocalText.t("Lay the part's words")) { lay() }
            .disabled((session.section.lyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("notes.tools.lay-words")
    }

    private func lay() {
        let id = patternID, words = session.section.lyrics ?? "", bpm = session.project.bpm
        session.edit { project in
            guard let index = project.patterns.firstIndex(where: { candidate in candidate.id == id }) else { return }
            project.patterns[index].notes = LyricAligner.assign(words, to: project.patterns[index].notes ?? [], bpm: bpm)
                .map { note in var copy = note; if copy.syllable == LyricAligner.melisma { copy.syllable = nil }; return copy }
        }
        show = true
    }
}

/// Syllables under the notes of the piano roll's pattern, in note order; tap one to change it.
struct PianoSyllableRow: View {
    @Bindable var session: Session
    let patternID: UUID
    @State private var editing: UUID?
    @State private var draft = ""

    private var notes: [NoteEvent] { (session.project.patterns.first { $0.id == patternID }?.notes ?? []).sorted { $0.tick < $1.tick } }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(notes) { note in chip(note) }
            }
            .padding(.vertical, 2)
        }
        .frame(minHeight: 44)
        .alert(VocalText.t("Syllable"), isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField(VocalText.t("Syllable"), text: $draft)
            Button(VocalText.t("Done")) { save() }
            Button(VocalText.t("Cancel"), role: .cancel) { editing = nil }
        }
    }

    private func chip(_ note: NoteEvent) -> some View {
        let name = MusicalNotation.noteName(note.pitch, keyRoot: session.project.keyRoot, minor: session.project.minor)
        return Button { draft = note.syllable ?? ""; editing = note.id } label: {
            Text(verbatim: note.syllable ?? "·").font(.caption).foregroundStyle(note.syllable == nil ? Color.muted : Color.studioText)
                .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.cell))
        .accessibilityLabel(Text(verbatim: VocalText.f("Syllable %@, note %@", note.syllable ?? "·", name)))
        .accessibilityIdentifier("notes.syllable.\(note.id)")
    }

    private func save() {
        guard let id = editing else { return }
        let text = String(draft.trimmingCharacters(in: .whitespaces).prefix(32)), pattern = patternID
        editing = nil
        session.edit { project in
            guard let p = project.patterns.firstIndex(where: { candidate in candidate.id == pattern }), let n = project.patterns[p].notes?.firstIndex(where: { note in note.id == id }) else { return }
            project.patterns[p].notes?[n].syllable = text.isEmpty ? nil : text
        }
    }
}

/// Voice → MIDI's "Words under the notes" (`voice.words`): with the part's lyrics, its syllables go on
/// the transcribed notes ("Add melody" keeps them in `NoteEvent.syllable`); off takes them away.
struct VoiceWordsToggle: View {
    let lyrics: String?
    @Binding var notes: [NoteEvent]
    let bpm: Double

    /// The part's lyrics; `--vocal-fixture=lyrics` lends its words to a part without any (UI tests).
    private var words: String {
        let own = lyrics?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return own.isEmpty && Build60Launch.current.vocalFixture == "lyrics" ? VocalFixture.lyrics : own
    }

    var body: some View {
        if !words.isEmpty {
            Toggle(VocalText.t("Words under the notes"), isOn: Binding(get: { notes.contains { $0.syllable != nil } }, set: { on in set(on) }))
                .tint(.mint).frame(minHeight: 44)
                .accessibilityIdentifier("voice.words")
        }
    }

    private func set(_ on: Bool) {
        if on {
            notes = LyricAligner.assign(words, to: notes, bpm: bpm).map { note in var copy = note; if copy.syllable == LyricAligner.melisma { copy.syllable = nil }; return copy }
        } else {
            notes = notes.map { note in var copy = note; copy.syllable = nil; return copy }
        }
    }
}

/// The piano roll's track list: each harmony voice of the song's vocal tracks, amber, opening its
/// notes (design §3.3).
struct HarmonyTrackRows: View {
    @Bindable var session: Session

    var body: some View {
        ForEach(session.project.audioTracks ?? []) { track in
            ForEach(Array((track.harmonies ?? []).enumerated()), id: \.element.id) { index, line in
                let title = VocalText.f("Harmony %@ · %@", VocalText.number(index + 1), VocalText.t(HarmonyLineRow.intervalKey(line.interval)))
                NavigationLink { HarmonyNotesRoll(session: session, trackID: track.id, lineID: line.id, title: title) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title).foregroundStyle(Color.harmony)
                        Text(VocalText.f("voice: %@", track.name)).font(.caption).foregroundStyle(Color.muted)
                    }
                }
                .accessibilityIdentifier("notes.track.select.\(line.id)")
            }
        }
    }
}

/// The teleprompter (design §1.5): the line being sung, large, and the next one, by the playhead.
/// Group A shows it in the recording panel (`audio.prompter`); lines change by bars, never animated.
struct LyricsTeleprompter: View {
    @Bindable var session: Session
    let trackID: UUID?
    /// The recording card's tick (from the count-in on, the bar the take starts at); nil follows the playhead.
    var at: Int? = nil
    /// The recording card shows the words only when the part has them (design §1.5).
    var hidesWithoutWords = false
    var identifier = "lyrics.teleprompter"

    private var tick: Int { at ?? (session.audio.tick.isFinite ? max(0, Int(session.audio.tick)) : session.section.start) }
    private var lines: [(tick: Int, text: String)] {
        let project = session.project
        guard let section = project.sections.last(where: { $0.start <= tick }) ?? project.sections.first else { return [] }
        let track = trackID.flatMap { id in project.audioTracks?.first { audio in audio.id == id } }
        return LyricAligner.lineStarts(project, section: section, track: track)
    }

    var body: some View {
        let all = lines
        if !all.isEmpty || !hidesWithoutWords { prompter(all) }
    }

    private func prompter(_ all: [(tick: Int, text: String)]) -> some View {
        let current = all.lastIndex { $0.tick <= tick } ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            if all.isEmpty {
                Text(VocalText.t("Words first")).font(.callout).foregroundStyle(Color.muted)
            } else {
                Text(verbatim: all[current].text).font(.title3.weight(.semibold)).foregroundStyle(Color.studioText)
                if current + 1 < all.count { Text(verbatim: all[current + 1].text).font(.callout).foregroundStyle(Color.muted) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}
