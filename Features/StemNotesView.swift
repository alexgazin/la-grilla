import SwiftUI
import MusicDomain

/// 61 · Chords and notes from a stem (BUILD61_DESIGN §1.10; group T owns this file): the stem, what to find, where,
/// then 59's voice-to-MIDI review components (the chord strip with confidence dots, the mini roll with bends, the
/// beatbox lanes). `Session.Sheet.stemNotes`, `.large`. Everything is analysed on the iPhone; applying is one edit
/// with one Undo, and the stem never changes.
struct StemNotesView: View {
    @Bindable var session: Session
    @State private var stem: StemKind?
    @State private var kind: StemNotes.Kind = .chords
    @State private var where_: StemNotesRange = .song
    @State private var working = false
    @State private var progress = 0.0
    @State private var task: Task<Void, Never>?
    @State private var result: StemNotesResult?
    @State private var notes: [NoteEvent] = []
    @State private var chords: [TranscribedChord] = []
    @State private var hits: [TranscribedHit] = []
    @State private var selected: UUID?
    @State private var error: String?

    private var lanes: [Int] { StemLibrary.stemLanes(session.project).filter { !(session.project.audioTracks?[$0].clips.isEmpty ?? true) } }
    private var kinds: [StemKind] { lanes.compactMap { session.project.audioTracks?[$0].stem?.kind } }
    private var current: StemKind? { stem ?? kinds.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if kinds.isEmpty {
                        LuzEmptyState(symbol: "music.note.list", title: StemsCopy.key("Chords and notes from a stem…"), art: "stem-other")
                    } else {
                        sources
                        if let current { kindPicker(current) }
                        rangePicker
                        Label { Text(verbatim: StemsCopy.text(kind.accuracyKey)) } icon: { Image(systemName: "info.circle") }
                            .font(.caption).foregroundStyle(Color.muted).accessibilityElement(children: .combine).accessibilityIdentifier("stem-notes.accuracy")
                        if working { LoadingSkeleton(caption: LocalizedStringKey(listening)) }
                        if let result, !working { review(result) }
                        if let error { Text(verbatim: error).font(.callout).foregroundStyle(Color.record) }
                    }
                }
                .padding(16)
            }
            .background(Color.ink)
            .navigationTitle(StemsCopy.text("Chords and notes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 66 · HIG Sheets: Cancel stops a running analysis; otherwise nothing is pending and the sheet has one Close.
                ToolbarItem(placement: .cancellationAction) {
                    if working { Button(StemsCopy.text("Cancel")) { cancel() }.accessibilityIdentifier("stem-notes.cancel") }
                    else { SheetCloseButton(id: "stem-notes.close") { session.sheet = nil } }
                }
            }
            .safeAreaBar(edge: .bottom) { if !kinds.isEmpty { bottomBar } }
        }
        .tint(.mint)
        .onAppear { appeared() }
        .onDisappear { task?.cancel() }
    }

    // MARK: Choices

    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmallHeading(verbatim: StemsCopy.text("From which stem"))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(kinds, id: \.self) { item in
                    SelectableTile(isSelected: current == item, tint: Color.trackPalette[item.color], symbol: nil, title: StemsCopy.key(item.titleKey),
                                   action: { choose(item) }) { LuzArtTile(asset: item.art, symbol: "waveform", shape: RoundedRectangle(cornerRadius: 8, style: .continuous), side: 44) }
                        .accessibilityIdentifier("stem-notes.source." + item.rawValue)
                }
            }
        }
    }

    private func kindPicker(_ stem: StemKind) -> some View {
        let options = StemNotes.kinds(for: stem).map { item in (item, StemsCopy.key(item.titleKey)) }
        return VStack(alignment: .leading, spacing: 8) {
            SmallHeading(verbatim: StemsCopy.text("What to find"))
            StudioSegments(title: StemsCopy.key("What to find"), selection: Binding(get: { kind }, set: { value in kind = value; result = nil }),
                           options: options, identifier: "stem-notes.kind")
        }
    }

    private var rangePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmallHeading(verbatim: StemsCopy.text("Where"))
            Menu {
                ForEach(StemNotesRange.options(session), id: \.self) { option in
                    Button(option.title(session)) { where_ = option; result = nil }
                }
            } label: {
                HStack {
                    Text(verbatim: where_.title(session)).foregroundStyle(Color.studioText)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(Color.muted).accessibilityHidden(true)
                }
                .frame(minHeight: 44).padding(.horizontal, 12)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            }
            .accessibilityIdentifier("stem-notes.range")
        }
    }

    private var listening: String {
        StemsCopy.format("Listening to “%@”… %@%%", (current ?? .other).title, String(Int((progress * 100).rounded())))
    }

    // MARK: The review (59's components)

    @ViewBuilder private func review(_ result: StemNotesResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: StemsCopy.format("From the “%@” stem", result.stem.title)).font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                .accessibilityIdentifier("stem-notes.from")
            if result.clipped { Text(verbatim: StemsCopy.text("Only the first 5 minutes are analysed. Choose a part for the rest.")).font(.caption).foregroundStyle(Color.muted) }
            if result.isEmpty {
                LuzNotice(kind: .info, text: StemsCopy.key("Nothing found in this part. Try another stem or part."))
            } else {
                switch result.kind {
                case .chords:
                    VoiceChordStrip(chords: chords, choose: { index, chord in if chords.indices.contains(index) { chords[index].chord = chord } },
                                    remove: { index in if chords.indices.contains(index) { chords.remove(at: index) } })
                case .rhythm:
                    VoiceBeatboxLanes(hits: hits, duration: result.duration, change: { index, choice in change(hit: index, to: choice) })
                case .melody, .bassLine, .topLine:
                    VoiceMiniRoll(notes: notes, length: result.lengthTicks, bpm: session.project.bpm, selected: $selected,
                                  name: { pitch in MusicalNotation.noteName(pitch, keyRoot: session.project.keyRoot, minor: session.project.minor) })
                        .frame(minHeight: 180)
                }
                Text(verbatim: StemsCopy.text("Chords go on the chord track; the stem stays as it is. One Undo brings back what was there."))
                    .font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    private func change(hit index: Int, to choice: BeatboxClass?) {
        guard hits.indices.contains(index) else { return }
        if let choice { hits[index].kind = choice } else { hits.remove(at: index) }
    }

    @ViewBuilder private var bottomBar: some View {
        let ready = result.map { found in !found.isEmpty } ?? false
        Button { if ready { apply() } else { run() } } label: {
            Text(verbatim: StemsCopy.text(ready ? kind.applyKey : kind.runKey)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
        }
        .luzFloatingAction(prominent: true)
        .disabled(working || current == nil)
        .accessibilityIdentifier(ready ? "stem-notes.apply" : "stem-notes.run")
        .padding(.horizontal, StudioMetrics.standard).padding(.bottom, 6)
    }

    // MARK: Actions

    private func appeared() {
        if let asked = StemNotesRequest.shared.kind, kinds.contains(asked) { stem = asked }
        if let current { kind = StemNotes.kinds(for: current).first ?? .melody }
    }

    private func choose(_ item: StemKind) {
        stem = item
        kind = StemNotes.kinds(for: item).first ?? .melody
        result = nil
    }

    private func cancel() { task?.cancel(); task = nil; working = false }

    private func run() {
        guard let stem = current, let lane = lanes.first(where: { session.project.audioTracks?[$0].stem?.kind == stem }),
              let track = session.project.audioTracks?[lane], let clip = track.clips.first,
              let asset = session.project.audioAssets?.first(where: { $0.id == clip.assetID }) else { return }
        let project = session.project
        let ticks = where_.ticks(session)
        let input = StemNotesInput(file: TakeStore.assetURL(asset, root: session.store.root, projectID: project.id), clip: clip, bpm: project.bpm,
                                   rangeTicks: ticks, stem: stem, kind: kind, chords: VoiceNotes.chords(project, range: ticks),
                                   fixture: Luz.uiTesting ? Build59Launch.current.voiceFixture : nil)
        working = true; progress = 0; error = nil; result = nil
        task = Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<StemNotesResult, Error> in
                Result { try StemNotesInput.analyze(input) { value in Task { @MainActor in progress = value } } }
            }.value
            guard !Task.isCancelled else { return }
            working = false
            switch outcome {
            case .success(let found): adopt(found)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private func adopt(_ found: StemNotesResult) {
        result = found
        chords = found.transcription.chords
        hits = found.transcription.hits
        notes = VoiceNotes.events(found.transcription.notes, options: TranscriptionOptions(mode: .melody),
                                  context: VoiceNoteContext(bpm: session.project.bpm, length: max(1, found.lengthTicks)))
        selected = notes.first?.id
    }

    private func apply() {
        guard let found = result, let stem = current else { return }
        let start = found.rangeTicks.lowerBound, end = found.rangeTicks.upperBound
        let project = session.project
        do {
            let next: Project
            switch found.kind {
            case .chords:
                next = try StemNotes.chordsCandidate(project, chords: chords, rangeStart: start, rangeEnd: end)
            case .rhythm:
                let placed = hits.map { hit in (tick: start + AudioTrackEditing.ticks(seconds: hit.onset, bpm: project.bpm), pad: hit.kind.pad, velocity: hit.velocity) }
                next = try StemNotes.rhythmCandidate(project, hits: placed.filter { $0.tick < end })
            case .melody, .bassLine, .topLine:
                guard let source = project.audioAssets?.first(where: { $0.stem?.kind == stem }) else { return }
                let placed = notes.map { note in var moved = note; moved.tick += start; return moved }
                let name = StemsCopy.text(found.kind == .melody ? "Vocals as notes" : found.kind.titleKey)
                next = try StemNotes.melodyCandidate(project, notes: placed, name: name, source: source).project
            }
            let before = session.project.revision
            session.edit { song in song = next }
            if session.project.revision != before { session.sheet = nil }
        } catch { self.error = error.localizedDescription }
    }
}

/// Where to look (design §1.10 item 3): the whole song, the loop, or the part being edited.
enum StemNotesRange: Hashable {
    case song, loop, part

    @MainActor static func options(_ session: Session) -> [StemNotesRange] {
        var options: [StemNotesRange] = [.song]
        if session.loop, session.loopRange != 0..<session.project.length { options.append(.loop) }
        options.append(.part)
        return options
    }
    @MainActor func ticks(_ session: Session) -> Range<Int> {
        switch self {
        case .song: 0..<session.project.length
        case .loop: session.loopRange
        case .part: session.section.start..<(session.section.start + session.section.length)
        }
    }
    @MainActor func title(_ session: Session) -> String {
        let bpm = session.project.bpm
        switch self {
        case .song: return StemsCopy.text("Whole song")
        case .loop:
            let range = session.loopRange
            return StemsCopy.format("Loop %@–%@", StemsText.clock(AudioTrackEditing.seconds(ticks: range.lowerBound, bpm: bpm)),
                                    StemsText.clock(AudioTrackEditing.seconds(ticks: range.upperBound, bpm: bpm)))
        case .part: return StemsCopy.format("Part “%@”", session.section.name)
        }
    }
}

/// What a run found, with where it was looked for.
struct StemNotesResult: Sendable {
    var stem: StemKind
    var kind: StemNotes.Kind
    var rangeTicks: Range<Int>
    var duration: Double
    var clipped: Bool
    var transcription: VoiceTranscription
    var lengthTicks: Int { rangeTicks.upperBound - rangeTicks.lowerBound }
    var isEmpty: Bool { transcription.isEmpty }
}

/// One analysis of a stem (worker thread): the stem's file read in 1 s chunks into 59's analyser, window by window,
/// joined, and for a bass line the octave rule against the song's chords. Under `--voice-fixture` the named 59 take
/// stands in for the stem (UI tests).
struct StemNotesInput: Sendable {
    var file: URL
    var clip: AudioClip
    var bpm: Double
    var rangeTicks: Range<Int>
    var stem: StemKind
    var kind: StemNotes.Kind
    var chords: [ChordEvent]
    var fixture: String?

    static func analyze(_ input: StemNotesInput, progress: @escaping @Sendable (Double) -> Void) throws -> StemNotesResult {
        let mode = input.kind.mode
        let songRange = AudioTrackEditing.seconds(ticks: input.rangeTicks.lowerBound, bpm: input.bpm)..<AudioTrackEditing.seconds(ticks: input.rangeTicks.upperBound, bpm: input.bpm)
        let (range, clipped) = StemNotes.analysisRange(songRange)
        let ticks = input.rangeTicks.lowerBound..<min(input.rangeTicks.upperBound, input.rangeTicks.lowerBound + AudioTrackEditing.ticks(seconds: range.upperBound - range.lowerBound, bpm: input.bpm))
        var transcription: VoiceTranscription
        if let name = input.fixture, let fixture = VoiceFixtures.make(name, bpm: input.bpm) {
            transcription = VoiceTranscriber.transcribe(fixture.signal, mode: mode, bpm: input.bpm, freeTake: false)
            progress(1)
        } else {
            let reader = try StemCAFReader(url: input.file)
            var parts: [(offset: Double, transcription: VoiceTranscription)] = []
            let windows = StemNotes.windows(range)
            for (index, window) in windows.enumerated() {
                let session = VoiceAnalysisSession(inputRate: reader.rate, mode: mode, maxSeconds: Int((window.upperBound - window.lowerBound).rounded(.up)))
                let from = max(0, StemNotes.fileSeconds(songSeconds: window.lowerBound, clip: input.clip, bpm: input.bpm))
                let to = max(from, StemNotes.fileSeconds(songSeconds: window.upperBound, clip: input.clip, bpm: input.bpm))
                var position = Int64((from * reader.rate).rounded())
                let stop = min(reader.frames, Int64((to * reader.rate).rounded()))
                let lead = max(0, AudioTrackEditing.seconds(ticks: input.clip.start, bpm: input.bpm) - window.lowerBound)
                if lead > 0 { session.push([Float](repeating: 0, count: Int(lead * reader.rate))) }
                while position < stop {
                    try Task.checkCancellation()
                    let count = Int(min(Int64(reader.rate), stop - position))
                    let mono = try reader.mono(from: position, count: count)
                    guard !mono.isEmpty else { break }
                    session.push(mono)
                    position += Int64(count)
                    let windowDone = Double(position) / Double(max(1, stop))
                    progress(min(0.99, (Double(index) + windowDone) / Double(max(1, windows.count))))
                }
                let found = VoiceTranscriber.transcribe(session.finish(), mode: mode, bpm: input.bpm, freeTake: false)
                parts.append((window.lowerBound - range.lowerBound, found))
            }
            transcription = StemNotes.joined(parts, mode: mode)
        }
        if input.kind == .bassLine {
            // `VoiceNotes.chords` gives ticks from the range's start, as the transcription's times are.
            let chords = input.chords.map { event in
                TranscribedChord(onset: AudioTrackEditing.seconds(ticks: event.tick, bpm: input.bpm),
                                 duration: AudioTrackEditing.seconds(ticks: event.duration, bpm: input.bpm), chord: event.chord, confidence: 1)
            }
            transcription.notes = StemNotes.bassOctave(transcription.notes, chords: chords)
        }
        return StemNotesResult(stem: input.stem, kind: input.kind, rangeTicks: ticks, duration: range.upperBound - range.lowerBound, clipped: clipped,
                               transcription: transcription)
    }
}
