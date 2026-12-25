import SwiftUI
import AVFoundation
import MusicDomain

/// 54 · Share the song as a link others open with "Make your version". The music rides inside the
/// link; recorded and imported sounds stay in the project file.
struct RemixShareSection: View {
    @Bindable var session: Session
    @AppStorage("remix.author") private var author = ""
    private var allowed: Bool { RemixLink.allowsRemix(session.project.license) }
    private var link: Result<URL, Error> { Result { try session.remixLink(author: author) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SmallHeading(text: "REMIX LINK")
            if let credit = session.project.remixOf {
                Text(credit.author.map { String(format: NSLocalizedString("Your version of “%@” by %@", comment: "Remix credit"), credit.title, $0) }
                     ?? String(format: NSLocalizedString("Your version of “%@”", comment: "Remix credit"), credit.title))
                    .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("remix.credit")
                // 66 · G: someone else's song can be reported, and its author blocked (Guideline 1.2).
                RemixSafetyRow(session: session, credit: credit)
            }
            if !allowed {
                Text("Choose how others may use the song. A link lets them open it and make their version, with your name on it.")
                    .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    licenceButton(.attribution, title: "Remix with credit", identifier: "remix.allow")
                    licenceButton(.nonCommercial, title: "Not for sale", identifier: "remix.allow-nc")
                }
            } else {
                TextField("Your name on the remix (optional)", text: $author).textInputAutocapitalization(.words)
                    .accessibilityIdentifier("remix.author")
                switch link {
                case .success(let url):
                    ShareLink(item: url, subject: Text(session.project.name), message: Text("Make your version in La Grilla. If the link does not open, copy it and tap Paste in La Grilla › Projects.")) {
                        Label("Share remix link", systemImage: "link").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(StudioActionStyle()).accessibilityIdentifier("remix.share")
                    Text("Notes, chords, beat and mix go in the link; it opens La Grilla directly, nothing is uploaded. Recorded and imported sounds travel only in the project file.")
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                case .failure(let error):
                    Text(error.localizedDescription).font(.caption).foregroundStyle(Color.record).accessibilityIdentifier("remix.error")
                }
            }
        }
        .padding(14)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private func licenceButton(_ licence: SongLicense, title: LocalizedStringKey, identifier: String) -> some View {
        Button { session.edit { $0.license = licence.rawValue } } label: {
            Text(title).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier(identifier)
    }
}

/// 54 · This week's challenge with its rules ticked against the open song, and a clip to post.
struct WeeklyChallengeCard: View {
    @Bindable var session: Session
    private var challenge: WeeklyChallenge { WeeklyChallenge.current() }

    var body: some View {
        let checks = challenge.check(session.project)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Challenge of the week", systemImage: "flag.checkered").font(.caption.weight(.semibold)).foregroundStyle(Color.mint)
                Spacer()
                Text(verbatim: challenge.tag).font(.caption.monospaced()).foregroundStyle(Color.muted).textSelection(.enabled)
            }
            Text(LocalizedStringKey(challenge.title)).font(.headline)
            Text(LocalizedStringKey(challenge.idea)).font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(checks.enumerated()), id: \.offset) { index, check in
                Label(check.rule.title, systemImage: check.met ? "checkmark.circle.fill" : "circle")
                    .font(.callout).foregroundStyle(check.met ? Color.mint : Color.studioText)
                    .accessibilityValue(Text(check.met ? "Done" : "Not yet"))
                    .accessibilityIdentifier("challenge.rule.\(index)")
            }
            if checks.allSatisfy(\.met) {
                Button {
                    session.exportPreset = Session.ExportFormat.video.rawValue
                    session.exportClip = .medium
                    session.sheet = .export
                } label: { Label("Post my entry", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioActionStyle()).accessibilityIdentifier("challenge.post")
            } else {
                Text(String(format: NSLocalizedString("Checked against “%@”.", comment: "Challenge"), session.project.name))
                    .font(.caption2).foregroundStyle(Color.muted)
            }
        }
        .padding(14)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("challenge.card")
    }
}

// MARK: - 54 · Harmony course

/// Lessons with an example to hear and an exercise checked on your song; a teacher section that
/// sends assignments as project files and lists the results of songs sent back.
struct HarmonyCourseView: View {
    @Bindable var session: Session
    @AppStorage("course.done") private var done = ""
    @AppStorage("teacher.name") private var teacher = ""
    @Environment(\.dismiss) private var dismiss
    private var doneIDs: Set<String> { Set(done.split(separator: ",").map(String.init)) }

    var body: some View {
        NavigationStack {
            List {
                // 57 · The teacher checks the open song against a level's exercise and explains.
                Section {
                    NavigationLink {
                        TeacherPanel(session: session).navigationTitle("Harmony teacher").navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Label("Check my song with the teacher", systemImage: "graduationcap").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("course.teacher")
                }
                Section {
                    ForEach(Array(HarmonyCourse.lessons.enumerated()), id: \.element.id) { index, lesson in
                        NavigationLink(value: lesson.id) {
                            HStack(spacing: 12) {
                                Text("\(index + 1)").font(.callout.monospacedDigit().weight(.semibold)).foregroundStyle(Color.muted).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(LocalizedStringKey(lesson.title)).font(.body.weight(.medium))
                                    Text(verbatim: lesson.example.map(\.roman).joined(separator: " – ")).font(.caption.monospaced()).foregroundStyle(Color.muted)
                                }
                                Spacer()
                                if doneIDs.contains(lesson.id) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint).accessibilityLabel("Done")
                                }
                            }.frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("course.lesson.\(lesson.id)")
                    }
                } header: { Text("Lessons") } footer: {
                    Text(String(format: NSLocalizedString("%d of %d done. Each exercise is checked on your own song.", comment: "Course"), doneIDs.intersection(HarmonyCourse.lessons.map(\.id)).count, HarmonyCourse.lessons.count))
                }
                Section {
                    TextField("Your name for students", text: $teacher).textInputAutocapitalization(.words).accessibilityIdentifier("course.teacher-name")
                    Button {
                        guard let assignment = HarmonyAssignment.progression(of: session.project, title: session.project.name, teacher: teacher.isEmpty ? nil : teacher) else { return }
                        Task { await session.shareAssignment(assignment, bars: max(4, min(16, HarmonyCourse.chords(session.project).count))) }
                    } label: { Label("Make an assignment from my chords", systemImage: "square.and.arrow.up") }
                        .disabled(HarmonyCourse.chords(session.project).count < 2)
                        .accessibilityIdentifier("course.assign-mine")
                } header: { Text("For teachers") } footer: {
                    Text("Students open the file, write the chords and send their song back. Opening it here adds their result below.")
                }
                Section {
                    if session.assignmentResults.isEmpty {
                        Text("No songs from students yet.").foregroundStyle(Color.muted)
                    }
                    ForEach(session.assignmentResults) { result in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: result.student).font(.body.weight(.medium))
                                Text(verbatim: result.title).font(.caption).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Text(verbatim: "\(result.met)/\(result.total)").font(.callout.monospacedDigit().weight(.semibold))
                                .foregroundStyle(result.met == result.total ? Color.mint : Color.studioText)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("course.result.\(result.student)")
                    }
                    if !session.assignmentResults.isEmpty {
                        Button("Clear results", role: .destructive) { session.clearAssignmentResults() }
                    }
                } header: { Text("Results from students") }
            }
            .navigationTitle("Harmony course").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                if let lesson = HarmonyCourse.lesson(id) { LessonView(session: session, lesson: lesson, teacher: teacher) }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "course.close") { dismiss() } } }
        }
        .onDisappear { session.endHarmonyPreview() }
    }
}

private struct LessonView: View {
    @Bindable var session: Session
    let lesson: Lesson
    let teacher: String
    @State private var root = 0
    @State private var playing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(LocalizedStringKey(lesson.title)).font(StudioTypography.title)
                ForEach(lesson.text, id: \.self) { paragraph in
                    Text(LocalizedStringKey(paragraph)).fixedSize(horizontal: false, vertical: true)
                }
                Picker("Key", selection: $root) {
                    ForEach(0..<12, id: \.self) { index in
                        Text(verbatim: MusicalNotation.pitchClassName(index, keyRoot: index, minor: lesson.minor) + " " + NSLocalizedString(lesson.minor ? "minor" : "major", comment: "Key mode")).tag(index)
                    }
                }.pickerStyle(.menu).accessibilityIdentifier("lesson.key")
                HStack(spacing: 6) {
                    ForEach(Array(lesson.example.enumerated()), id: \.offset) { _, degree in
                        VStack(spacing: 2) {
                            Text(verbatim: degree.roman).font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                            Text(verbatim: MusicalNotation.chordSymbol(degree.chord(keyRoot: root), keyRoot: root, minor: lesson.minor)).font(.headline)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("lesson.example")
                Button {
                    if playing { session.endHarmonyPreview(); playing = false; return }
                    guard let example = try? HarmonyCourse.example(lesson, root: root) else { return }
                    playing = session.holdPreview(example, range: 0..<example.length)
                } label: { Label(playing ? "Stop" : "Hear the example", systemImage: playing ? "stop.fill" : "play.fill").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("lesson.play")
                SmallHeading(text: "EXERCISE")
                ForEach(Array(lesson.rules.enumerated()), id: \.offset) { _, rule in
                    Label(rule.title, systemImage: "music.note.list").font(.callout)
                }
                Text(LocalizedStringKey(lesson.hint)).font(.caption).foregroundStyle(Color.muted)
                Button {
                    session.endHarmonyPreview()
                    Task { if await session.startLesson(lesson, root: root) { session.sheet = nil } }
                } label: { Label("Try it in a new song", systemImage: "pencil.and.outline").frame(maxWidth: .infinity, minHeight: 48) }
                    .buttonStyle(StudioActionStyle()).accessibilityIdentifier("lesson.try")
                Button {
                    session.endHarmonyPreview()
                    Task { await session.shareAssignment(HarmonyAssignment(lesson: lesson, keyRoot: root, teacher: teacher.isEmpty ? nil : teacher), bars: max(4, lesson.example.count)) }
                } label: { Label("Send to students as an assignment", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("lesson.assign")
            }
            .padding(18)
        }
        .background(Color.ink)
        .navigationTitle(LocalizedStringKey(lesson.title)).navigationBarTitleDisplayMode(.inline)
        .onAppear { root = session.project.minor == lesson.minor ? session.project.keyRoot : 0 }
        .onDisappear { if playing { session.endHarmonyPreview() } }
    }
}

/// 54 · On a song with a lesson's exercise or a teacher's assignment: what is done, and a way to
/// send it back.
struct AssignmentCheckCard: View {
    @Bindable var session: Session
    @AppStorage("course.done") private var done = ""
    @AppStorage("student.name") private var student = ""

    var body: some View {
        if let assignment = session.project.harmonyAssignment {
            let checks = assignment.check(session.project)
            let complete = checks.allSatisfy(\.met)
            VStack(alignment: .leading, spacing: 8) {
                Label(assignment.teacher.map { String(format: NSLocalizedString("Assignment from %@", comment: "Assignment"), $0) } ?? NSLocalizedString("Exercise", comment: "Assignment"),
                      systemImage: "graduationcap").font(.caption.weight(.semibold)).foregroundStyle(Color.mint)
                Text(LocalizedStringKey(assignment.title)).font(.headline)
                ForEach(Array(checks.enumerated()), id: \.offset) { index, check in
                    Label(check.rule.title, systemImage: check.met ? "checkmark.circle.fill" : "circle")
                        .font(.callout).foregroundStyle(check.met ? Color.mint : Color.studioText)
                        .accessibilityValue(Text(check.met ? "Done" : "Not yet"))
                        .accessibilityIdentifier("assignment.rule.\(index)")
                }
                if !complete, let hint = assignment.hint { Text(LocalizedStringKey(hint)).font(.caption).foregroundStyle(Color.muted) }
                if let name = assignment.student, let date = assignment.submittedAt {
                    Text(String(format: NSLocalizedString("Sent by %@, %@", comment: "Assignment"), name, date.formatted(date: .abbreviated, time: .shortened)))
                        .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("assignment.sent")
                } else if complete && assignment.teacher != nil {
                    TextField("Your name", text: $student).textInputAutocapitalization(.words).accessibilityIdentifier("assignment.student")
                    Button { session.submitAssignment(student: student) } label: {
                        Label("Send to the teacher", systemImage: "paperplane").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(StudioActionStyle()).disabled(student.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("assignment.send")
                } else if complete {
                    Text("Done! The next lesson is waiting in the course.").font(.caption).foregroundStyle(Color.mint).accessibilityIdentifier("assignment.done")
                }
            }
            .padding(14)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("assignment.card")
            .onChange(of: complete, initial: true) { _, now in
                guard now, let lesson = assignment.lessonID else { return }
                var ids = Set(done.split(separator: ",").map(String.init))
                if ids.insert(lesson).inserted { done = ids.sorted().joined(separator: ","); session.showToast("Lesson done") }
            }
        }
    }
}

// MARK: - 54 · Audio tracks (60: audio track 2.0, design §1)

/// Record your voice or an instrument over the song, then move, trim and balance the takes.
/// 60: eight tracks, mono or stereo takes up to ten minutes (Int24 on disk), one take, loop takes or
/// punch-in, processing per track, room and echo sends, Best take and the vocal studio. The screen is
/// a matte list: no glass, no lime action except "Add an audio track" on the empty screen. Record is coral.
struct AudioTracksView: View {
    @Bindable var session: Session
    @State private var take = AudioTakeController()
    @State private var lease: UUID?
    @State private var path: [AudioTracksDestination] = []
    @State private var afterTake: AfterTake?
    @State private var cpuBusy = false
    @State private var custom = false
    @State private var renaming: UUID?
    @State private var renameText = ""
    @State private var savedLoop: Bool?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum AudioTracksDestination: Hashable { case inspector(UUID), bestTake(UUID, UUID?), vocal(UUID) }
    /// "Take 3 recorded · Best take · Tuning" after a take, and whether it stopped at the limit.
    struct AfterTake: Equatable { let trackID: UUID; let number: Int; let grouped: Bool; let limit: Bool; let minutes: Int }

    private var tracks: [AudioTrack] { session.project.audioTracks ?? [] }
    private var settings: AudioRecordSettings { session.audioRecord }
    private var target: AudioTrack? { tracks.first { $0.id == settings.armed } ?? tracks.first }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if tracks.isEmpty { emptySection }
                else { howSection }
                if take.state != .idle || take.error != nil { recorderSection }
                if let afterTake { afterTakeSection(afterTake) }
                if cpuBusy || Build60Launch.current.audioFixture == "cpu" { cpuSection }
                ForEach(Array(tracks.enumerated()), id: \.element.id) { lane, track in
                    AudioTrackCard(session: session, track: track, lane: lane, canRecord: take.state == .idle,
                                   record: { record(on: track.id) }, rename: { renameText = track.name; renaming = track.id }, open: { destination in path.append(destination) })
                }
                limitsSection
                SwiftUI.Section {
                    Button { session.presentEditor(.plugins) } label: { Label("Instrument and effect plugins…", systemImage: "puzzlepiece.extension") }
                        .accessibilityIdentifier("audio.plugins")
                } footer: { Text("An instrument plugin can play a track's notes into an audio track here.") }
                if !session.unreadableTakes.isEmpty {
                    SwiftUI.Section { Text(String(format: NSLocalizedString("%d recordings could not be read and are silent.", comment: "Audio tracks"), session.unreadableTakes.count)).foregroundStyle(Color.record) }
                }
                SwiftUI.Section {} footer: {
                    Text(VocalCopy.text("Headphones keep the song out of the take. Processing and tuning never change the recording: turn them off any time.")).font(.caption)
                }
            }
            .navigationTitle("Audio tracks").navigationBarTitleDisplayMode(.inline)
            // 66 · HIG Sheets: the audio hub records and edits through its own buttons, each step undoable, so it has
            // one Close on the leading side; Undo moves to the trailing side.
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "audio.close") { take.cancel(); dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                        .accessibilityLabel("Undo").disabled(!session.history.canUndo || take.isCapturing).accessibilityIdentifier("audio.undo")
                }
            }
            .navigationDestination(for: AudioTracksDestination.self) { destination in screen(destination) }
            .renameAlert("Rename track", item: $renaming, text: $renameText, limit: 40) { id, name in
                session.edit { p in if let index = p.audioTracks?.firstIndex(where: { track in track.id == id }) { p.audioTracks![index].name = name } }
            }
            .task {
                // 84: once a second, and only this; the meters used to draw the whole sheet, menus and all, fifteen times a second.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    if session.audio.playing, session.audio.renderOverBudget() { cpuBusy = true }
                }
            }
            .onAppear { followRoute() }
            .onChange(of: session.audioRoute) { _, _ in followRoute() }
        }
        .onDisappear {
            if take.isCapturing { take.cancel(); restoreTransport() }
            if let lease { session.endMicrophone(lease) }
            session.audio.setMonitor(nil)
        }
    }

    @ViewBuilder private func screen(_ destination: AudioTracksDestination) -> some View {
        switch destination {
        case .inspector(let id): InsertChainView(session: session, trackID: id)
        case .bestTake(let id, let group): CompLanesView(session: session, trackID: id, groupID: group)
        case .vocal(let id): VocalStudioView(session: session, trackID: id)
        }
    }

    /// The Mixer's processing slot, Grid and "Sing" open this sheet on a screen.
    private func followRoute() {
        guard let route = session.audioRoute else { return }
        session.audioRoute = nil
        switch route {
        case .inspector(let id): path = [.inspector(id)]
        case .bestTake(let id): path = [.bestTake(id, nil)]
        case .vocalStudio(let id): path = [.vocal(id)]
        }
    }

    // MARK: Empty, limits, notices

    private var emptyDetail: String { VocalCopy.format("Each take lands where you recorded it. Up to eight tracks, up to %@ minutes a take.", "10") }

    private var emptySection: some View {
        SwiftUI.Section {
            LuzEmptyState(symbol: "mic", title: VocalCopy.key("Sing or play over your song"), detail: LocalizedStringKey(emptyDetail), art: "vocal-takes")
            Button { session.audioRecord.armed = session.addAudioTrack() } label: { Text("Add an audio track") }
                .buttonStyle(StudioActionStyle())
                .accessibilityIdentifier("audio.add")
        }
        .listRowBackground(Color.panel)
    }

    @ViewBuilder private var limitsSection: some View {
        if !tracks.isEmpty {
            SwiftUI.Section {
                if tracks.count < AudioTrackEditing.audio2MaximumTracks {
                    Button { session.audioRecord.armed = session.addAudioTrack() } label: { Label("Add an audio track", systemImage: "plus") }
                        .accessibilityIdentifier("audio.add-more")
                } else {
                    Text(VocalCopy.format("The song already has %@ audio tracks. Delete one to add another.", "\(AudioTrackEditing.audio2MaximumTracks)"))
                        .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("audio.tracks-limit")
                }
                let recordings = session.project.audioAssets?.count ?? 0
                if recordings >= AudioTrackEditing.audio2MaximumTakes - 4 {
                    Text(VocalCopy.format("The song has %@ of %@ recordings. Delete unused takes to record more.", "\(recordings)", "\(AudioTrackEditing.audio2MaximumTakes)"))
                        .font(.caption).foregroundStyle(Color.studioText).accessibilityIdentifier("audio.takes-limit")
                }
            }
            .listRowBackground(Color.panel)
        }
    }

    private var cpuSection: some View {
        SwiftUI.Section {
            LuzNotice(kind: .caution, text: VocalCopy.key("The iPhone can't keep up with every track. Saturation and echo are off while the song plays."))
                .accessibilityIdentifier("audio.cpu")
        }
        .listRowBackground(Color.clear)
    }

    private func afterTakeSection(_ done: AfterTake) -> some View {
        SwiftUI.Section {
            VStack(alignment: .leading, spacing: 8) {
                if done.limit {
                    Text(VocalCopy.format("%@-minute limit reached; recording stopped", "\(done.minutes)")).font(.caption).foregroundStyle(Color.record)
                        .accessibilityIdentifier("audio.limit")
                }
                Text(VocalCopy.format("Take %@ recorded · Best take · Tuning", "\(done.number)")).font(.callout)
                HStack(spacing: 12) {
                    if done.grouped {
                        Button(VocalCopy.text("Best take")) { path.append(.bestTake(done.trackID, nil)) }.frame(minHeight: 44)
                    }
                    Button(VocalCopy.text("Vocal studio")) { path.append(.vocal(done.trackID)) }.frame(minHeight: 44)
                    Spacer()
                    Button { afterTake = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("Close")
                }
                .buttonStyle(.borderless)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("audio.after-take")
        }
        .listRowBackground(Color.panel)
    }

    // MARK: How to record (design §1.5)

    @ViewBuilder private var howSection: some View {
        howCard
        // The live tune of the armed track (or the first one): off on a new track.
        if settings.expanded, let target, let lane = tracks.firstIndex(where: { $0.id == target.id }) {
            LiveTunePanel(session: session, trackID: target.id, lane: lane, compact: true)
        }
    }

    private var howCard: some View {
        SwiftUI.Section {
            Button { withAnimation(reduceMotion ? nil : Luz.Motion.morph) { session.audioRecord.expanded.toggle() } } label: {
                HStack {
                    Text(verbatim: howSummary).font(.callout).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(settings.expanded ? 0 : -90)).foregroundStyle(Color.muted).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(settings.expanded ? .isSelected : [])
            .accessibilityIdentifier("audio.how")
            if settings.expanded {
                StudioSegments(title: VocalCopy.key("One take"), selection: $session.audioRecord.mode,
                               options: [(.single, VocalCopy.key("One take")), (.loop, VocalCopy.key("Loop takes")), (.punch, VocalCopy.key("Punch-in"))], identifier: "audio.mode")
                Text(verbatim: modeCaption).font(.caption).foregroundStyle(Color.muted)
                if settings.mode != .single { barsRow }
                Toggle(isOn: $session.audioRecord.countIn) { Text(VocalCopy.text("One-bar count-in")) }.frame(minHeight: 44).accessibilityIdentifier("audio.count-in")
                monitorRow
                latencyRow
                storageRow
            }
        }
        .listRowBackground(Color.panel)
    }

    private var howSummary: String {
        let mode = VocalCopy.text(settings.mode == .single ? "One take" : settings.mode == .loop ? "Loop takes" : "Punch-in")
        var parts = [mode]
        if settings.countIn { parts.append(VocalCopy.text("One-bar count-in")) }
        if let tune = target?.tune, tune.enabled { parts.append(VocalCopy.format("Live tuning · %@", session.project.scaleName)) } else { parts.append(VocalCopy.text("no tuning")) }
        return parts.joined(separator: " · ") + " ›"
    }

    private var barsText: (String, String) {
        let bars = settings.bars(in: session.project)
        return ("\(bars.lowerBound / barTicks + 1)", "\(bars.upperBound / barTicks)")
    }

    private var modeCaption: String {
        let (from, to) = barsText
        switch settings.mode {
        case .single: return VocalCopy.text("The song plays from a bar before the part; recording starts at the next bar.")
        case .loop: return VocalCopy.format("Bars %@–%@ loop: each pass is a new take. Stop when you have enough.", from, to)
        case .punch: return VocalCopy.format("Only bars %@–%@ are recorded again: one bar of run-up before, and it stops on its own after.", from, to)
        }
    }

    @ViewBuilder private var barsRow: some View {
        let (from, to) = barsText
        Menu {
            Button(VocalCopy.text("Selected part")) { usePart() }
            Button(VocalCopy.text("Custom…")) { custom = true }
        } label: {
            Text(VocalCopy.format("Bars %@–%@ ▾", from, to)).foregroundStyle(Color.mint).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        .accessibilityIdentifier("audio.punch.range")
        if custom {
            let bars = max(1, session.project.length / barTicks)
            Stepper(value: Binding(get: { settings.fromBar }, set: { value in session.audioRecord.fromBar = value; session.audioRecord.toBar = max(value, settings.toBar) }), in: 1...bars) {
                Text(verbatim: VocalCopy.text("From bar") + " " + "\(settings.fromBar)")
            }
            .accessibilityValue(Text(verbatim: "\(settings.fromBar)"))
            .accessibilityIdentifier("audio.punch.from")
            Stepper(value: Binding(get: { settings.toBar }, set: { value in session.audioRecord.toBar = max(settings.fromBar, value) }), in: 1...bars) {
                Text(verbatim: VocalCopy.text("To bar") + " " + "\(settings.toBar)")
            }
            .accessibilityValue(Text(verbatim: "\(settings.toBar)"))
            .accessibilityIdentifier("audio.punch.to")
        }
    }

    /// The selected part's bars (at most eight for loop takes).
    private func usePart() {
        custom = false
        let part = session.section
        session.audioRecord.fromBar = part.start / barTicks + 1
        session.audioRecord.toBar = part.start / barTicks + max(1, min(settings.mode == .loop ? 8 : part.length / barTicks, part.length / barTicks))
    }

    private var monitorRow: some View {
        let headphones = MonitorInput.monitoringAllowed(session.audio)
        return VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: $session.audioRecord.monitor) { Text(VocalCopy.text("Hear yourself")) }
                .frame(minHeight: 44).disabled(!headphones).accessibilityIdentifier("audio.monitor")
            Text(VocalCopy.text(headphones ? "Your voice through the track's processing, in your headphones." : "Put on wired headphones so the mic doesn't hear itself."))
                .font(.caption).foregroundStyle(Color.muted)
        }
    }

    @ViewBuilder private var latencyRow: some View {
        if session.routeLatency[session.currentRouteKey] == nil {
            Button { LatencyLabRoute.open(session) } label: {
                Text(VocalCopy.format("This output's latency isn't measured; takes may land a little late. Check · %@ ›", "10 s"))
                    .font(.caption).foregroundStyle(Color.studioText).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("audio.latency-unknown")
        }
    }

    @ViewBuilder private var storageRow: some View {
        let channels = target?.input == .stereo ? 2 : 1
        if let room = TakeStore.roomSeconds(channels: channels) {
            let tenMinutes = Int64(TakeStore.bytesPerSecond(channels: 2) * 600)
            let short = room < 600
            Text(short ? VocalCopy.format("Room for %@ of recording · takes stop at %@", Self.duration(room), VocalCopy.clock(room))
                       : VocalCopy.format("Room for %@ of recording · %@ stereo ≈ %@", Self.duration(room), Self.duration(600), VocalCopy.bytes(tenMinutes)))
                .font(.caption).foregroundStyle(short ? Color.studioText : Color.muted)
                .accessibilityIdentifier("audio.storage")
        }
    }

    static func duration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds >= 3_600 ? [.hour, .minute] : seconds >= 60 ? [.minute, .second] : [.second]
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: seconds.rounded(.down)) ?? VocalCopy.clock(seconds)
    }

    // MARK: Recording (design §1.5)

    private var recorderSection: some View {
        SwiftUI.Section {
            switch take.state {
            case .waiting:
                LiveReading({ max(1, take.waitingSeconds.rounded(.up)) }) { seconds in
                    Label(String(format: NSLocalizedString("Recording starts in %.0f s — at the next bar", comment: "Audio take"), seconds), systemImage: "timer")
                        .accessibilityIdentifier("audio.waiting")
                }
                // The words are in front of the singer from the count-in on.
                if session.audioPrompter, let plan = take.plan {
                    let first = plan.punch?.lowerBound ?? plan.startTick
                    LiveReading({ max(Int(session.audio.tick), first) }) { tick in RecordingPrompter(session: session, tick: tick) }
                }
            case .recording:
                RecordingRows(session: session, take: take, liveTune: liveTune)
            case .finishing:
                LoadingSkeleton(rows: 1, caption: VocalCopy.key("Saving the take…")).accessibilityIdentifier("audio.saving")
            case .idle:
                EmptyView()
            }
            if take.isCapturing {
                Button(role: .destructive) { take.stop() } label: { Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 44) }
                    .accessibilityIdentifier("audio.stop")
            }
            if let error = take.error { Text(error).font(.caption).foregroundStyle(Color.record).accessibilityIdentifier("audio.error") }
        }
        .listRowBackground(Color.panel)
    }

    /// "Live tuning · A minor" while the armed track is tuned.
    private var liveTune: String? {
        guard let tune = tracks.first(where: { $0.id == settings.armed })?.tune, tune.enabled else { return nil }
        return VocalCopy.format("Live tuning · %@", session.project.scaleName)
    }

    /// The song plays from a run-up before the take (or keeps playing for one take) and the take
    /// starts at its planned bar; loop takes and punch-in play only their bars meanwhile.
    private func record(on trackID: UUID) {
        take.error = nil; afterTake = nil
        guard session.ensureAudio() else { take.error = session.audio.error; return }
        guard let lane = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        let stereo = tracks[lane].input == .stereo
        let maximum = min(AudioAssetRecord.audio2MaximumDuration - 0.25, TakeStore.roomSeconds(channels: stereo ? 2 : 1) ?? 600)
        guard maximum >= 5 else { // 84: it said that the sound could not be saved fast enough
            take.error = String(format: NSLocalizedString("Not enough space: free up %@ more", comment: "Audio take"),
                                ByteCountFormatter.string(fromByteCount: TakeStore.missingBytes(channels: stereo ? 2 : 1), countStyle: .file))
            return
        }
        // 84: the take goes on behind another app or a locked screen, like the song it is recorded over.
        guard let owner = session.beginMicrophone(goesOn: true, stop: { take.stop() }) else { return }
        lease = owner
        session.audioRecord.armed = trackID
        let chosen = session.audioRecord, projectID = session.project.id, bpm = session.project.bpm
        let monitor = chosen.monitor && MonitorInput.monitoringAllowed(session.audio)
        // 84: also when the take ends without a recording; the microphone, the screen and the song's bars stayed held until the sheet closed.
        let letGo: @MainActor () -> Void = {
            restoreTransport(); session.audio.setMonitor(nil); session.endMicrophone(owner)
            if lease == owner { lease = nil }
        }
        Task {
            await take.start(audio: session.audio, bpm: bpm, maximum: maximum, channels: stereo ? 2 : 1, monitor: monitor ? session.audio.monitorKernel : nil,
                             latency: session.recordingLatency, schedule: { lead in
                guard session.ownsMicrophone(owner), session.project.id == projectID else { return nil }
                return plan(chosen, lane: lane, lead: lead, maximum: maximum, monitor: monitor)
            }, finished: { recorded in
                Task { await finish(recorded, trackID: trackID, projectID: projectID, owner: owner, maximum: maximum) }
            }, dropped: letGo)
            if !take.isCapturing, take.state == .idle { letGo() }
        }
    }

    /// Starts the transport for the take and plans it (called once the microphone is ready).
    private func plan(_ chosen: AudioRecordSettings, lane: Int, lead: Double, maximum: Double, monitor: Bool) -> TakePlan? {
        let project = session.project, section = session.section, bars = chosen.bars(in: project)
        if chosen.mode != .single {
            if session.audio.playing { session.togglePlay() }
            if savedLoop == nil { savedLoop = session.loop }
            session.loop = chosen.mode == .loop
            session.audioTakeRange = chosen.mode == .loop ? bars : TakePlan.transportStart(.punch, section: section, bars: bars, countIn: chosen.countIn, bpm: project.bpm) ..< min(project.length, bars.upperBound + barTicks)
            session.sync()
        }
        if !session.audio.playing {
            session.audio.seek(TakePlan.transportStart(chosen.mode, section: section, bars: bars, countIn: chosen.countIn, bpm: project.bpm))
            session.togglePlay()
        }
        session.audio.refreshClock()
        guard let made = TakePlan.make(project, mode: chosen.mode, section: section, bars: bars, tick: session.audio.tick, loopOn: session.loop,
                                       loopRange: session.loopRange, lead: lead, maximum: maximum) else { return nil }
        session.audio.setMonitor(MonitorPlan(lane: lane, enabled: monitor, punchIn: made.punch?.lowerBound, punchOut: made.punch?.upperBound, hearLane: made.mode != .single))
        return made
    }

    private func finish(_ recorded: RecordedTake, trackID: UUID, projectID: UUID, owner: UUID, maximum: Double) async {
        // 84: a take that ends with the app left (a call, the song's end) is still written into the song.
        let time = BackgroundTime("Take"); defer { time.end() }
        let limit = take.limitReached
        restoreTransport()
        session.audio.setMonitor(nil)
        let number = await session.applyRecordedTake(recorded, trackID: trackID, projectID: projectID)
        take.clear()
        if let number { afterTake = AfterTake(trackID: trackID, number: number, grouped: recorded.plan.mode != .single, limit: limit, minutes: Int((maximum / 60).rounded())) }
        session.endMicrophone(owner); if lease == owner { lease = nil }
    }

    private func restoreTransport() {
        guard session.audioTakeRange != nil || savedLoop != nil else { return }
        if session.audio.playing, session.audioTakeRange != nil { session.togglePlay() }
        session.audioTakeRange = nil
        if let savedLoop { session.loop = savedLoop }
        savedLoop = nil
        session.sync()
    }
}

/// 60 · The mini strip of loop takes and punch-in (24 pt): the bars, coral marks at the start and end
/// of what records, an ivory playhead. Read 30 times a second from the transport snapshot.
private struct TakeStrip: View {
    let plan: TakePlan
    let audio: AudioController

    var body: some View {
        let range = plan.loop ?? (plan.startTick ..< (plan.punch?.upperBound ?? plan.startTick + barTicks) + barTicks)
        Canvas { context, size in
            func x(_ tick: Int) -> CGFloat { CGFloat(tick - range.lowerBound) / CGFloat(max(1, range.count)) * size.width }
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6), with: .color(Color.raised))
            for bar in stride(from: range.lowerBound, to: range.upperBound, by: barTicks) { context.fill(Path(CGRect(x: x(bar), y: 4, width: 1, height: size.height - 8)), with: .color(Color.outline)) }
            let marks = plan.punch.map { [$0.lowerBound, $0.upperBound] } ?? [range.lowerBound, range.upperBound - 1]
            for mark in marks { context.fill(Path(CGRect(x: x(mark) - 1, y: 0, width: 2, height: size.height)), with: .color(Color.record)) }
            let head = Int(audio.tick)
            if range.contains(head) { context.fill(Path(CGRect(x: x(head) - 1, y: 0, width: 2, height: size.height)), with: .color(Color.studioText)) }
        }
        .frame(height: 24)
        .accessibilityHidden(true)
    }
}

/// The rows of a running take: its time, level, strip and words. 84: rows of their own, because they are drawn with every read of the engine
/// and the sheet around them holds the tracks' menus.
private struct RecordingRows: View {
    let session: Session
    let take: AudioTakeController
    let liveTune: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "record.circle.fill").foregroundStyle(Color.record)
                .symbolEffect(.pulse, isActive: !reduceMotion).accessibilityHidden(true)
            Text(verbatim: VocalCopy.clock(take.elapsed) + " / " + VocalCopy.clock(take.limitSeconds))
                .font(.title2.monospacedDigit()).accessibilityIdentifier("audio.elapsed")
            Spacer()
            if take.plan?.mode == .loop {
                Text(VocalCopy.format("Take %@", "\(take.pass)")).font(.headline).accessibilityIdentifier("audio.take-number")
            } else if let punch = take.plan?.punch {
                Text(VocalCopy.format("Punch-in · bars %@–%@", "\(punch.lowerBound / barTicks + 1)", "\(max(punch.lowerBound / barTicks + 1, punch.upperBound / barTicks))")).font(.caption)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("audio.recording")
        LuzLevelMeter(level: take.level > 0 ? 20 * log10(take.level) : -60, segments: 12, height: take.channels == 2 ? 6 : 12)
        if take.plan?.mode != .single, let plan = take.plan { TakeStrip(plan: plan, audio: session.audio) }
        if take.limitSeconds >= 60, take.plannedDuration >= take.limitSeconds - 0.05, take.limitSeconds - take.elapsed <= 30 {
            Text(VocalCopy.format("%@ left", VocalCopy.clock(max(0, take.limitSeconds - take.elapsed)))).font(.caption).foregroundStyle(Color.record)
        }
        if session.audioPrompter { RecordingPrompter(session: session, tick: Int(session.audio.tick)) }
        if let liveTune { CapsuleLabel(text: liveTune, color: .mint) }
    }
}

/// The level of one track's input lane.
private struct AudioLaneMeter: View {
    let audio: AudioController
    let lane: Int
    let height: CGFloat
    var body: some View {
        let level = Double(EngineMeter.recording(lane).level(audio))
        LuzLevelMeter(level: level > 0 ? 20 * log10(level) : -60, segments: 10, height: height)
            .accessibilityIdentifier("audio.level.\(lane)")
    }
}

/// 60 · One track's card (design §1.3): header, mixer row, processing, room, level and pan, the vocal
/// studio, then its takes (clips, and stacks of take groups with "Best take").
private struct AudioTrackCard: View {
    @Bindable var session: Session
    let track: AudioTrack
    let lane: Int
    let canRecord: Bool
    let record: () -> Void
    let rename: () -> Void
    let open: (AudioTracksView.AudioTracksDestination) -> Void
    @State private var mixOpen = false

    var body: some View {
        SwiftUI.Section {
            header
            mixerRow
            NavigationLink(value: AudioTracksView.AudioTracksDestination.inspector(track.id)) {
                LabeledContent { Text(verbatim: ChainEditing.presetTitle(track.inserts)) } label: {
                    HStack(spacing: 10) {
                        LuzArtTile(asset: presetArt, symbol: "slider.horizontal.3", shape: RoundedRectangle(cornerRadius: 8, style: .continuous), side: 36)
                        Text(VocalCopy.text("Processing"))
                    }
                }
            }
            .accessibilityValue(Text(verbatim: ChainEditing.presetTitle(track.inserts)))
            .accessibilityIdentifier("audio.fx.\(lane)")
            roomRow
            DisclosureGroup(isExpanded: $mixOpen) { levelAndPan } label: {
                Text(String(format: NSLocalizedString("Level %.0f dB", comment: "Audio track"), track.gain)).font(.callout)
            }
            NavigationLink(value: AudioTracksView.AudioTracksDestination.vocal(track.id)) {
                LabeledContent { Text(verbatim: vocalValue).font(.caption) } label: {
                    Label { Text(VocalCopy.text("Vocal studio")) } icon: { Image(systemName: "waveform.and.magnifyingglass") }
                }
            }
            .accessibilityValue(Text(verbatim: vocalValue))
            .accessibilityIdentifier("audio.vocal.\(lane)")
            takesRows
        }
        .listRowBackground(Color.panel)
    }

    private var presetArt: String {
        guard let preset = track.inserts?.preset else { return "preset-clean-vocal" }
        return ChainEditing.presets.first { $0.preset == preset }?.art ?? "preset-clean-vocal"
    }

    private var stereo: Bool { track.input == .stereo }

    private var vocalValue: String {
        guard let tune = track.tune, tune.enabled else { return VocalCopy.text("no tuning") }
        return VocalCopy.format("tuning %@ · %@ harmonies", VocalCopy.percent(tune.speed), "\(track.harmonies?.count ?? 0)")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.fill").font(.title3).foregroundStyle(Color.record).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: track.name).font(.headline).lineLimit(1)
                Text(verbatim: ChainEditing.summary(track, project: session.project)).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                if stereo { CapsuleLabel(text: stereoLabel) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: cardLabel))
            Spacer(minLength: 4)
            Button(action: record) { Image(systemName: "record.circle").font(.title2).foregroundStyle(Color.record).frame(width: 44, height: 44) }
                .buttonStyle(.borderless).disabled(!canRecord).accessibilityLabel("Record").accessibilityIdentifier("audio.record.\(lane)")
            trackMenu
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("audio.track.\(lane)")
    }

    private var stereoLabel: String { VocalCopy.text("Stereo") }

    /// "Voice, mono, Clean vocal, room 20%".
    private var cardLabel: String {
        [track.name, VocalCopy.text(stereo ? "stereo" : "mono"), ChainEditing.summary(track, project: session.project)].joined(separator: ", ")
    }

    private var trackMenu: some View {
        Menu {
            Button("Rename", systemImage: "pencil", action: rename)
            Menu(VocalCopy.text("Input: mono / stereo")) { inputButtons }
            Button(VocalCopy.text("Vocal studio…"), systemImage: "waveform.and.magnifyingglass") { open(.vocal(track.id)) }
            Button(VocalCopy.text("Best take…"), systemImage: "square.stack.3d.up") { open(.bestTake(track.id, nil)) }.disabled((track.takeGroups ?? []).isEmpty)
            Button("Delete track", systemImage: "trash", role: .destructive) { session.edit { AudioTrackEditing.removeTrack(track.id, from: &$0) } }
        } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
            .accessibilityLabel("Track menu").accessibilityIdentifier("audio.track-menu.\(lane)")
    }

    @ViewBuilder private var inputButtons: some View {
        Button(VocalCopy.text("Mono — voice")) { setInput(stereo: false) }
        Button(VocalCopy.text("Stereo — instrument")) { setInput(stereo: true) }.disabled(!MonitorInput.stereoInputAvailable(session.audio))
        if !MonitorInput.stereoInputAvailable(session.audio) { Text(VocalCopy.text("For stereo, connect a USB interface with two inputs.")) }
    }

    /// From the next take on; earlier takes keep what they were.
    private func setInput(stereo: Bool) {
        session.edit { p in
            guard let index = p.audioTracks?.firstIndex(where: { item in item.id == track.id }) else { return }
            p.audioTracks![index].input = stereo ? .stereo : (p.audioTracks![index].input == nil ? nil : .first)
            if stereo || p.audioTracks![index].kind != nil { p.audioTracks![index].kind = stereo ? .instrument : .vocal }
            AudioTrackEditing.normalize(&p)
        }
    }

    private var mixerRow: some View {
        HStack(spacing: 10) {
            Button { session.mixerImmediate { AudioTrackEditing.setMix(track.id, mute: !track.mute, in: &$0) } } label: {
                Text(verbatim: "M").font(.headline).frame(width: 44, height: 44).foregroundStyle(track.mute ? Color.ink : Color.studioText)
                    .background(track.mute ? Color.studioText : Color.raised, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.borderless).accessibilityLabel(Text(LocalizedStringKey(track.mute ? "Unmute" : "Mute"))).accessibilityValue(Text(LocalizedStringKey(track.mute ? "On" : "Off")))
            .accessibilityIdentifier("audio.mute.\(lane)")
            Button { session.mixerImmediate { AudioTrackEditing.setMix(track.id, solo: !track.solo, in: &$0) } } label: {
                Text(verbatim: "S").font(.headline).frame(width: 44, height: 44).foregroundStyle(track.solo ? Color.ink : Color.studioText)
                    .background(track.solo ? Color.mint : Color.raised, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.borderless).accessibilityLabel("Solo").accessibilityValue(Text(LocalizedStringKey(track.solo ? "On" : "Off")))
            .accessibilityIdentifier("audio.solo.\(lane)")
            AudioLaneMeter(audio: session.audio, lane: lane, height: stereo ? 4 : 8)
            Menu { inputButtons } label: {
                Text(VocalCopy.text(stereo ? "Stereo ▾" : "Mono ▾")).font(.caption.weight(.semibold)).foregroundStyle(Color.mint).frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityIdentifier("audio.input.\(lane)")
        }
    }

    private var roomRow: some View {
        let room = ChainEditing.room(track, project: session.project)
        return VStack(alignment: .leading, spacing: 2) {
            HStack { Text(VocalCopy.text("Room")); Spacer(); Text(verbatim: VocalCopy.percent(room)).font(.body.monospacedDigit()).foregroundStyle(Color.muted) }
            SteadySlider(value: room, in: 0...1, starts: { session.mixerGesture = false }, moves: { value in setRoom(value) }, settles: { value in setRoom(value); session.mixerGesture = false })
            .accessibilityLabel(Text(VocalCopy.text("Room"))).accessibilityValue(Text(verbatim: VocalCopy.percent(room)))
            .accessibilityIdentifier("audio.room.\(lane)")
            if session.project.studioMix == nil, track.sends != nil {
                Text(VocalCopy.text("The Studio room is off, so the send is silent.")).font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    private func setRoom(_ value: Double) {
        session.mixerEdit { p in
            guard let index = p.audioTracks?.firstIndex(where: { item in item.id == track.id }) else { return }
            var sends = p.audioTracks![index].sends ?? AudioSends(); sends.room = value; p.audioTracks![index].sends = sends
            AudioTrackEditing.normalize(&p)
        }
    }

    private var levelAndPan: some View {
        VStack(alignment: .leading, spacing: 2) {
            SteadySlider(Binding(get: { track.gain }, set: { value in session.mixerEdit { p in AudioTrackEditing.setMix(track.id, gain: value, in: &p) } }), in: -40...6, step: 1, ends: { session.mixerGesture = false })
                .accessibilityLabel("Level").accessibilityIdentifier("audio.gain.\(lane)")
            Text(String(format: NSLocalizedString("Pan %+.0f", comment: "Audio track"), track.pan * 100)).font(.caption).foregroundStyle(Color.muted)
            SteadySlider(Binding(get: { track.pan }, set: { value in session.mixerEdit { p in AudioTrackEditing.setMix(track.id, pan: value, in: &p) } }), in: -1...1, step: 0.05, ends: { session.mixerGesture = false })
                .accessibilityLabel("Pan").accessibilityIdentifier("audio.pan.\(lane)")
        }
    }

    @ViewBuilder private var takesRows: some View {
        let groups = track.takeGroups ?? []
        if track.clips.isEmpty && groups.isEmpty {
            Text("No takes yet. Tap Record: the song plays and recording starts at the next bar.").font(.caption).foregroundStyle(Color.muted)
        }
        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
            Button { open(.bestTake(track.id, group.id)) } label: {
                Text(verbatim: stackLabel(group)).font(.callout).foregroundStyle(Color.studioText).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: stackLabel(group)))
            .accessibilityIdentifier("audio.stack.\(lane).\(index)")
        }
        if !groups.isEmpty {
            Button { open(.bestTake(track.id, nil)) } label: { Text(VocalCopy.text("Best take ›")).frame(minHeight: 44) }
                .accessibilityIdentifier("audio.takes.\(lane)")
        }
        ForEach(Array(track.clips.enumerated()), id: \.element.id) { index, clip in
            AudioClipRow(session: session, clip: clip, lane: lane, index: index)
        }
    }

    /// "Bars 5–8 · 4 takes · comp of 2 and 3".
    private func stackLabel(_ group: TakeGroup) -> String {
        let first = group.start / barTicks + 1, last = max(first, (group.start + group.length - 1) / barTicks + 1)
        var numbers: [Int] = []
        for segment in group.comp { if let take = group.takes.first(where: { $0.id == segment.take }), !numbers.contains(take.number) { numbers.append(take.number) } }
        return VocalCopy.format("Bars %@–%@ · %@ · comp of %@", "\(first)", "\(last)", VocalCopy.count("%lld takes", group.takes.count),
                                ListFormatter.localizedString(byJoining: numbers.map { "\($0)" }))
    }
}

/// 54 · One clip: where it plays and its edit menu (moves, trims, level, fades, duplicate, delete).
private struct AudioClipRow: View {
    @Bindable var session: Session
    let clip: AudioClip
    let lane: Int
    let index: Int

    var body: some View {
        let bar = clip.start / barTicks + 1, beat = Double(clip.start % barTicks) / Double(ppq) + 1
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: NSLocalizedString("Bar %d, beat %.2g", comment: "Audio clip position"), bar, beat)).font(.body.monospacedDigit())
                Text(String(format: NSLocalizedString("%.1f s · %+.0f dB", comment: "Audio clip"), clip.duration, clip.gain)).font(.caption).foregroundStyle(Color.muted)
            }
            Spacer()
            Button { session.audio.seek(clip.start); if !session.audio.playing { session.togglePlay() } } label: { Image(systemName: "play.circle").frame(width: 44, height: 44) }
                .buttonStyle(.borderless).accessibilityLabel("Play from here")
            clipMenu
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("audio.clip.\(lane).\(index)")
    }

    private var clipMenu: some View {
        Menu {
            Button("A bar earlier", systemImage: "backward.end") { change { try AudioTrackEditing.move(clip.id, by: -barTicks, in: &$0) } }
            Button("A bar later", systemImage: "forward.end") { change { try AudioTrackEditing.move(clip.id, by: barTicks, in: &$0) } }
            Button("A beat earlier", systemImage: "chevron.left") { change { try AudioTrackEditing.move(clip.id, by: -ppq, in: &$0) } }
            Button("A beat later", systemImage: "chevron.right") { change { try AudioTrackEditing.move(clip.id, by: ppq, in: &$0) } }
            Button("10 ms earlier") { change { try AudioTrackEditing.move(clip.id, by: -AudioTrackEditing.ticks(seconds: 0.01, bpm: session.project.bpm), in: &$0) } }
            Button("10 ms later") { change { try AudioTrackEditing.move(clip.id, by: AudioTrackEditing.ticks(seconds: 0.01, bpm: session.project.bpm), in: &$0) } }
            Divider()
            Button("Trim a beat from the start") { change { try AudioTrackEditing.trimStart(clip.id, by: AudioTrackEditing.seconds(ticks: ppq, bpm: session.project.bpm), in: &$0) } }
            Button("Trim a beat from the end") { change { try AudioTrackEditing.trimEnd(clip.id, by: AudioTrackEditing.seconds(ticks: ppq, bpm: session.project.bpm), in: &$0) } }
            Button("Restore the whole take") { change { try AudioTrackEditing.trimStart(clip.id, by: -clip.offset, in: &$0); try AudioTrackEditing.trimEnd(clip.id, by: -1000, in: &$0) } }
            Divider()
            Button("3 dB louder") { change { try AudioTrackEditing.setGain(clip.id, to: clip.gain + 3, in: &$0) } }
            Button("3 dB quieter") { change { try AudioTrackEditing.setGain(clip.id, to: clip.gain - 3, in: &$0) } }
            Button(LocalizedStringKey(clip.fadeIn > 0 || clip.fadeOut > 0 ? "No fades" : "Soft fades")) {
                change { try AudioTrackEditing.setFades(clip.id, fadeIn: clip.fadeIn > 0 ? 0 : 0.05, fadeOut: clip.fadeOut > 0 ? 0 : 0.3, in: &$0) }
            }
            Divider()
            Button("Duplicate a bar later", systemImage: "plus.square.on.square") { change { _ = try AudioTrackEditing.duplicate(clip.id, by: barTicks, in: &$0) } }
            Button("Delete take", systemImage: "trash", role: .destructive) { session.edit { AudioTrackEditing.delete(clip.id, from: &$0) } }
        } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
            .accessibilityLabel("Take menu").accessibilityIdentifier("audio.clip-menu.\(lane).\(index)")
    }

    private func change(_ edit: (inout Project) throws -> Void) { session.edit(edit) }
}

// MARK: - 54 · Plugins (AUv3)

/// Effect plugins after the mix (heard live and in exports) and instrument plugins that play a
/// track's notes into an audio track.
struct PluginsView: View {
    @Bindable var session: Session
    @State private var effects: [PluginCatalog.Entry] = []
    @State private var instruments: [PluginCatalog.Entry] = []
    @State private var source: UUID?
    @State private var instrument: PluginReference?
    @State private var editing: EditingUnit?
    @State private var bouncing = false
    @Environment(\.dismiss) private var dismiss

    struct EditingUnit: Identifiable { let id = UUID(); let unit: AVAudioUnit; let title: String; let save: (Data?) -> Void }

    private var melodicTracks: [Track] { session.project.tracks.filter { $0.role != .drums } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(session.project.masterPlugins ?? []) { plugin in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: plugin.name).font(.body.weight(.medium))
                                Text(verbatim: plugin.maker).font(.caption).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Toggle("On", isOn: Binding(get: { plugin.bypassed != true }, set: { on in session.edit { PluginEditing.setBypassed(!on, of: plugin.id, in: &$0) } }))
                                .labelsHidden().accessibilityIdentifier("plugins.master.on.\(plugin.name)")
                            Button { open(plugin) } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                                .buttonStyle(.borderless).accessibilityLabel("Open plugin").disabled(plugin.bypassed == true)
                            Button(role: .destructive) { session.edit { PluginEditing.removeMasterEffect(plugin.id, from: &$0) } } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                                .buttonStyle(.borderless).accessibilityLabel("Remove")
                        }
                        .accessibilityElement(children: .contain).accessibilityIdentifier("plugins.master.\(plugin.name)")
                    }
                    Menu {
                        ForEach(effects) { entry in
                            Button { session.edit { var made = entry.reference; made.id = UUID(); try PluginEditing.addMasterEffect(made, to: &$0) } } label: {
                                Text(verbatim: entry.reference.name + " · " + entry.reference.maker)
                            }
                        }
                    } label: {
                        // The whole row opens the menu, not only the words on the left.
                        Label("Add an effect", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                        .disabled(effects.isEmpty || (session.project.masterPlugins?.count ?? 0) >= PluginEditing.maximumMasterEffects)
                        .accessibilityIdentifier("plugins.add-effect")
                } header: { Text("Effects after the mix") } footer: {
                    Text("Heard while you play and in WAV, AAC, video and ringtone exports. Stems stay without them.")
                }
                Section {
                    Picker("Track", selection: $source) {
                        Text("Choose a track").tag(UUID?.none)
                        ForEach(melodicTracks) { track in Text(verbatim: track.displayName).tag(Optional(track.id)) }
                    }.accessibilityIdentifier("plugins.source")
                    Menu {
                        ForEach(instruments) { entry in
                            Button { instrument = entry.reference } label: { Text(verbatim: entry.reference.name + " · " + entry.reference.maker) }
                        }
                    } label: {
                        LabeledContent("Instrument") { Text(verbatim: instrument?.name ?? NSLocalizedString("Choose", comment: "Plugins")) }
                    }
                    .disabled(instruments.isEmpty).accessibilityIdentifier("plugins.instrument")
                    if let instrument {
                        Button { openInstrument(instrument) } label: { Label("Open its screen", systemImage: "slider.horizontal.3") }
                            .accessibilityIdentifier("plugins.instrument-open")
                    }
                    Button {
                        guard let source, let instrument else { return }
                        bouncing = true
                        Task { await session.bounce(trackID: source, plugin: instrument); bouncing = false }
                    } label: {
                        if let progress = session.bounceProgress {
                            ProgressView(value: progress) { Text("Playing the notes through the plugin…") }
                        } else {
                            Label("Bounce to an audio track", systemImage: "waveform.badge.plus").frame(minHeight: 44)
                        }
                    }
                    .disabled(source == nil || instrument == nil || bouncing)
                    .accessibilityIdentifier("plugins.bounce")
                } header: { Text("Instrument plugins") } footer: {
                    Text("The plugin plays the track's notes offline, sample-accurately, into an audio track; the original track is muted. After changing the notes, bounce again.")
                }
                let bounced = (session.project.audioTracks ?? []).filter { $0.bounce != nil }
                if !bounced.isEmpty {
                    Section("Bounced tracks") {
                        ForEach(bounced) { track in
                            HStack {
                                Text(verbatim: track.name)
                                Spacer()
                                Button("Bounce again") {
                                    guard let bounce = track.bounce else { return }
                                    bouncing = true
                                    Task { await session.bounce(trackID: bounce.sourceTrack, plugin: bounce.plugin); bouncing = false }
                                }.disabled(bouncing)
                            }
                        }
                    }
                }
                if effects.isEmpty && instruments.isEmpty {
                    Section { Text("No Audio Unit plugins were found. Install AUv3 instruments and effects from the App Store; they appear here.").foregroundStyle(Color.muted) }
                }
                // 61 · U (PluginsView 2.0): plug-ins that play tracks live, with their screens; "Put a plugin on a track…".
                // After the 54 sections, so their rows stay where the 54 tests find them.
                if PluginUI.visible { PluginTracksSection(session: session, target: source ?? melodicTracks.first?.id) }
            }
            .navigationTitle("Plugins").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "plugins.close") { dismiss() } } }
            .task {
                effects = PluginCatalog.installed(.effect); instruments = PluginCatalog.installed(.instrument)
                if source == nil { source = session.noteTrackID ?? melodicTracks.first?.id }
            }
            .sheet(item: $editing) { item in PluginScreen(unit: item.unit, title: item.title, save: item.save) }
        }
    }

    private func open(_ plugin: PluginReference) {
        guard let unit = session.liveMasterUnit(plugin.id) else { session.syncMasterPlugins(); return }
        editing = EditingUnit(unit: unit, title: plugin.name) { state in
            session.edit { try PluginEditing.setState(state, of: plugin.id, in: &$0) }
        }
    }

    private func openInstrument(_ reference: PluginReference) {
        Task {
            do {
                let unit = try await PluginHost.instantiateLive(reference)
                editing = EditingUnit(unit: unit, title: reference.name) { state in instrument?.state = state }
            } catch { session.message = error.localizedDescription }
        }
    }
}

// 61: a plugin's own screen is `PluginScreen` 2.0 (PluginScreen.swift): the same Done (`plugin.done`) for effects
// and the bounce's instrument, plus the keyboard and the "…" menu for a plug-in that plays a track.
