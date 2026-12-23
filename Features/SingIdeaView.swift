import SwiftUI
import MusicDomain

/// 60 · Voice 2.0 (group G, design §21.3, architect A11.6): "Your melody" in Whole Song. Hum up to 60 s (59's voice
/// → MIDI, free take, melody mode); the notes become the locked melody of one part, note for note. Claude gets the
/// notes as text, never the recording. Group C's Whole Song screen hosts `SungIdeaCard` and passes the idea in its
/// brief (`WholeSongBrief.sungIdea`).
private func voiceText(_ key: String) -> String { NSLocalizedString(key, tableName: "Voice", comment: "Sung idea") }

struct SungIdeaCard: View {
    @Bindable var session: Session
    @Binding var idea: SungIdea?
    @State private var capturing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let idea { filled(idea) } else { empty }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("song.melody.card")
        .sheet(isPresented: $capturing) {
            NavigationStack { SingIdeaCaptureView(session: session) { captured in idea = captured; capturing = false } }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label { Text("Hum a melody and the song grows around it, note for note.", tableName: "Voice") } icon: { Image(systemName: "waveform.badge.mic") }
                .font(.footnote).foregroundStyle(Color.studioText)
            Button { capturing = true } label: { Text("Hum it · up to 60 s", tableName: "Voice").font(StudioTypography.action).frame(minHeight: 44) }
                .buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.mint).accessibilityIdentifier("song.melody.sing")
        }
    }

    @ViewBuilder private func filled(_ value: SungIdea) -> some View {
        SungIdeaRoll(notes: value.partNotes, bars: value.bars).frame(height: 56).accessibilityHidden(true)
        Text(verbatim: String(format: voiceText("%1$@ notes · %2$@ · ≈ %3$@ BPM"), String(value.partNotes.count), value.key.name, String(Int(value.tempo.rounded()))))
            .font(.footnote).foregroundStyle(Color.studioText)
        if value.isShort {
            Text("The melody is shorter than two bars; the song will repeat it.", tableName: "Voice").font(.caption).foregroundStyle(Color.muted)
                .accessibilityIdentifier("song.melody.short")
        }
        roleMenu(value)
        // Through the idea's own binding (no Bool setter closure: see GuideVoiceRenderer.prepare).
        if let bound = Binding($idea) {
            Toggle(isOn: bound.exact) { Text("Note for note", tableName: "Voice") }
                .accessibilityIdentifier("song.melody.exact")
        }
        if !value.exact { Text("Claude may adjust the rhythm and a few notes", tableName: "Voice").font(.caption).foregroundStyle(Color.muted) }
        HStack(spacing: 16) {
            quiet("Play", id: "song.melody.play") { session.previewSungIdea(value) }
            quiet("Hum again", id: "song.melody.redo") { capturing = true }
            quiet("Remove", id: "song.melody.remove") { idea = nil }
        }
        Label { Text("Claude gets the melody's notes, not your voice recording.", tableName: "Voice") } icon: { Image(systemName: "lock.circle") }
            .font(.caption).foregroundStyle(Color.muted)
    }

    private func roleMenu(_ value: SungIdea) -> some View {
        Menu {
            Button { idea?.role = "Chorus" } label: { Text("Chorus", tableName: "Voice") }
            Button { idea?.role = "Verse" } label: { Text("Verse", tableName: "Voice") }
            Button { idea?.role = "" } label: { Text("Claude decides", tableName: "Voice") }
        } label: {
            let role = value.role.isEmpty ? voiceText("Claude decides") : voiceText(value.role)
            Text(verbatim: String(format: voiceText("This is: %@"), role) + " ▾").font(.footnote).frame(minHeight: 44)
        }
        .accessibilityIdentifier("song.melody.role")
    }

    private func quiet(_ key: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(LocalizedStringKey(key), tableName: "Voice").font(.footnote.weight(.semibold)).frame(minHeight: 44) }
            .buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.mint).accessibilityIdentifier(id)
    }
}

/// A mini roll of the idea (functional drawing: lime bars, no editing).
struct SungIdeaRoll: View {
    let notes: [NoteEvent]
    let bars: Int
    var body: some View {
        Canvas { context, size in
            guard let low = notes.map(\.pitch).min(), let high = notes.map(\.pitch).max() else { return }
            let span = Double(max(1, bars * barTicks)), range = Double(max(6, high - low + 1))
            for note in notes {
                let x = Double(note.tick) / span * size.width, w = max(2, Double(note.duration) / span * size.width - 1)
                let y = (1 - Double(note.pitch - low + 1) / range) * (size.height - 4)
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: 4), cornerRadius: 2), with: .color(.mint))
            }
        }
        .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
    }
}

/// Hum the idea: a free melody take (59's capture), then tempo, key and part, then "Use in the song".
struct SingIdeaCaptureView: View {
    @Bindable var session: Session
    let onUse: (SungIdea) -> Void
    @State private var capture = VoiceCaptureController()
    @State private var idea: SungIdea?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Hum a melody and the song grows around it, note for note.", tableName: "Voice").font(.footnote).foregroundStyle(Color.muted)
                recordButton
                if capture.state == .recording {
                    LiveReading({ Int(capture.elapsed) }) { seconds in
                        Text(verbatim: String(format: "%d:%02d", seconds / 60, seconds % 60)).font(.title3.monospacedDigit())
                    }
                    LiveReading({ capture.elapsed >= SungIdea.maximumSeconds - 0.5 }) { full in
                        if full { Text("60 seconds: enough for a chorus and a verse.", tableName: "Voice").font(.caption).accessibilityIdentifier("song.melody.limit") }
                    }
                }
                if capture.state == .interrupted { kept }
                if capture.state == .analyzing { ProgressView() }
                if let error = capture.error { Text(verbatim: error).font(.footnote).foregroundStyle(Color.record).accessibilityIdentifier("voice.notice.error") }
                if let idea { result(idea) }
            }
            .padding(18)
        }
        .background(Color.ink)
        .navigationTitle(Text("Sing an idea", tableName: "Voice"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button { capture.stop(); dismiss() } label: { Text("Cancel", tableName: "Voice") } } }
        .onChange(of: capture.resultVersion) { _, _ in build() }
        .onDisappear { capture.stop(); capture.dropInterrupted() }
        .accessibilityIdentifier("idea.sing")
    }

    /// 84: the input ended by itself: what was hummed before that waits, as in Voice to MIDI. Record above starts a new take.
    private var kept: some View {
        LuzNotice(kind: .caution, text: LocalizedStringKey(String(format: NSLocalizedString("Recording was interrupted. %@ was kept; analyse it?", comment: "Voice"), VoiceToMIDIView.clock(capture.keptSeconds))),
                  actions: [("Analyse", { capture.analyzeInterrupted() })])
            .accessibilityIdentifier("voice.notice.interrupted")
    }

    private var recordButton: some View {
        let recording = capture.state == .recording || capture.state == .waiting
        return Button {
            if recording { capture.stop() } else { Task { await capture.start(audio: session.audio, bpm: session.project.bpm, duration: SungIdea.maximumSeconds, countIn: false, mode: .melody, freeTake: true) } }
        } label: {
            Label { Text(LocalizedStringKey(recording ? "Stop" : "Record"), tableName: "Voice") } icon: { Image(systemName: recording ? "stop.fill" : "record.circle") }
                .font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(StudioQuietButtonStyle()).foregroundStyle(recording ? Color.record : Color.mint)
        .accessibilityIdentifier("idea.record")
    }

    @ViewBuilder private func result(_ value: SungIdea) -> some View {
        SungIdeaRoll(notes: value.partNotes, bars: value.bars).frame(height: 56).accessibilityHidden(true)
        Stepper(value: Binding(get: { value.tempo.rounded() }, set: { idea?.tempo = $0 }), in: 40...240, step: 1) {
            Text(verbatim: voiceText("Tempo") + " · " + String(Int(value.tempo.rounded())) + " BPM")
        }
        .accessibilityIdentifier("idea.tempo")
        Text(verbatim: voiceText("Key") + " · " + value.key.name).font(.footnote).accessibilityIdentifier("idea.key")
        LabeledContent {   // 84: outside a form a picker shows its value alone
            Picker(selection: Binding(get: { value.role }, set: { idea?.role = $0 })) {
                Text("Chorus", tableName: "Voice").tag("Chorus")
                Text("Verse", tableName: "Voice").tag("Verse")
                Text("Claude decides", tableName: "Voice").tag("")
            } label: { Text("Part", tableName: "Voice") }
                .labelsHidden().accessibilityIdentifier("idea.part")
        } label: { Text("Part", tableName: "Voice") }
        Button { onUse(value) } label: { Text("Use in the song", tableName: "Voice").font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: 48) }
            .buttonStyle(StudioActionStyle())
            .accessibilityIdentifier("idea.use")
    }

    private func build() {
        guard let transcription = capture.result?.transcription else { return }
        let first = transcription.notes.first?.onset ?? 0
        let tempo = transcription.tempo.map { Double($0.bpm) } ?? session.project.bpm
        let key = transcription.keys.first
        let context = VoiceNoteContext(bpm: tempo, length: SungIdea.maximumBars * barTicks, keyRoot: key?.root ?? session.project.keyRoot, startSeconds: max(0, first - 0.02))
        let notes = VoiceNotes.events(transcription.notes, options: TranscriptionOptions(mode: .melody, rhythm: .soft, freeTake: true), context: context)
        idea = SungIdea.make(from: notes, tempo: tempo, source: capture.result?.record.id)
    }
}

extension Session {
    /// Plays the idea's notes once on the melody sound (an audition, nothing is written).
    func previewSungIdea(_ idea: SungIdea) {
        guard ensureAudio() else { return }
        let track = project.tracks.firstIndex { $0.role == .melody } ?? 0
        for note in idea.partNotes.prefix(64) {
            let delay = Double(note.tick) / Double(ppq) * 60 / idea.tempo
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(max(0, delay)))
                audio.previewNote(note.pitch, track: track)
            }
        }
    }
}

/// 60 · Voice 2.0 (group G, design §21.4): "The guide voice sings the words" for a melody track, hosted by Whole
/// Song's preview (`song.guide-voice`, group C) and the Piano Roll's guide row (`notes.track.guide-voice`, group H).
/// Our own formant synth, not AI and nobody's voice; off = the "oo" choir as before.
struct GuideVoiceToggle: View {
    @Bindable var session: Session
    let trackID: UUID
    var identifier = "song.guide-voice"
    @State private var preparing = false

    private var track: Track? { session.project.tracks.first { $0.id == trackID } }
    private var lyricsLanguage: VoiceLanguage? {
        guard let track else { return nil }
        let ids = Set(track.clips.map(\.patternID))
        let text = session.project.patterns.filter { ids.contains($0.id) }
            .flatMap { $0.notes ?? [] }.compactMap(\.syllable).joined(separator: " ")
        return text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : G2P.language(of: text)
    }
    private var hasLyrics: Bool {
        guard let track else { return false }
        let ids = Set(track.clips.map(\.patternID))
        return session.project.patterns.filter { ids.contains($0.id) }.flatMap { $0.notes ?? [] }.contains { $0.syllable != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { track?.guideVoice?.enabled == true }, set: { on in toggleGuide(on) })) { Text("The guide voice sings the words", tableName: "Voice") }
                .disabled(!hasLyrics || track?.role != .melody)
                .accessibilityIdentifier(identifier)
            if !hasLyrics {
                Text("No lyrics, so the “oo” choir sings.", tableName: "Voice").font(.caption).foregroundStyle(Color.muted)
            } else if lyricsLanguage == nil {
                Text("The guide can't sing this language yet; it sings “oo”.", tableName: "Voice").font(.caption).foregroundStyle(Color.muted)
            } else if preparing {
                Text("Getting the guide voice ready…", tableName: "Voice").font(.caption).foregroundStyle(Color.muted)
            }
            Text("Our own synth on the iPhone: not AI, not anyone's voice. It's a guide for learning the melody, not a release vocal.", tableName: "Voice")
                .font(.caption2).foregroundStyle(Color.muted)
        }
    }

    private func toggleGuide(_ on: Bool) {
        session.edit { project in
            guard let index = project.tracks.firstIndex(where: { $0.id == trackID }), project.tracks[index].role == .melody else { return }
            project.tracks[index].guideVoice = on ? GuideVoiceSettings(enabled: true) : nil
        }
        guard on else { return }
        preparing = true
        let project = session.project
        Task { @MainActor in
            await GuideVoiceRenderer.shared.prepare(project)
            preparing = false
            session.sync()
        }
    }
}
