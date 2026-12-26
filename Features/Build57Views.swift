import SwiftUI
import UIKit
import MusicDomain

// MARK: - 1 · Handpan map

/// 57 · A handpan seen from above: the ding in the middle and the tone fields around it,
/// rising in a zig-zag from the bottom. Fields light mint while touched; the current chord's
/// tones get a ring (the root a dot). Every field is at least 44 pt.
///
/// 58 (A12): with `touchStrength` the velocity comes from where the finger lands — about 112 in
/// the middle of a field, 44 at its rim (`HandpanTouch`). A thin ring marks the sweet spot at 55 %
/// of the radius, the contact point shows, the mint fill and the haptic follow the strength, and
/// sliding never strikes again. Off, every hit is 100 as in 57. `play` gets (pitch, down, velocity).
struct HandpanMapView: View {
    let notes: [Int]
    let keyRoot: Int
    let minor: Bool
    var highlight: ChordTones.Highlight? = nil
    var interactive = true
    var touchStrength = false
    /// 76 · Field numbers ("D", "1"…, or "B1"… on the underside), one per note: the big text of a field; its note name
    /// goes small underneath. Nil keeps the note name alone, as before.
    var labels: [String]? = nil
    /// 76 · The underside: no ding in the middle, every note on the ring.
    var ringAll = false
    let play: (Int, Bool, Int) -> Void
    /// Held fields by pitch: the strength and where the finger landed (in the field's frame).
    @State private var held: [Int: HandpanStrike] = [:]
    /// The last strength played, reported to UI tests in the map's value.
    @State private var lastVelocity: Int?

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            // Played fields are at least 44 pt; a thumbnail (not played) keeps its fields apart instead.
            let fieldSize = interactive ? max(44, side * 0.2) : side * 0.2
            ZStack {
                Circle().fill(LinearGradient(colors: [Color.raised, Color.panel], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(Color.outline.opacity(0.7), lineWidth: 1))
                    .frame(width: side, height: side)
                ForEach(Array(notes.enumerated()), id: \.offset) { index, pitch in
                    field(pitch, index: index, size: index == 0 && !ringAll ? fieldSize * 1.25 : fieldSize)
                        .position(position(index, side: side, center: CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityValue(Text(verbatim: lastVelocity.map(String.init) ?? ""))
        .accessibilityIdentifier("handpan.map")
    }

    /// The ding sits in the centre; tones alternate right and left around the ring, lowest at the bottom.
    private func position(_ index: Int, side: CGFloat, center: CGPoint) -> CGPoint {
        if ringAll {
            let angle = Double.pi / 2 + Double(index) * 2 * Double.pi / Double(max(1, notes.count))
            let radius = Double(side) * 0.34
            return CGPoint(x: center.x + CGFloat(cos(angle) * radius), y: center.y + CGFloat(sin(angle) * radius))
        }
        guard index > 0 else { return center }
        let count = max(1, notes.count - 1)
        let order = index - 1
        let step = Double((order + 1) / 2)
        let sign: Double = order % 2 == 0 ? 1 : -1
        let angle = Double.pi / 2 + sign * step * (2 * Double.pi / Double(count + 1))
        let radius = Double(side) * 0.36
        return CGPoint(x: center.x + CGFloat(cos(angle) * radius), y: center.y + CGFloat(sin(angle) * radius))
    }

    private func field(_ pitch: Int, index: Int, size: CGFloat) -> some View {
        let strike = held[pitch]
        let inChord = highlight?.contains(pitch) ?? false
        let isRoot = highlight?.isRoot(pitch) ?? false
        let name = MusicalNotation.noteName(pitch, keyRoot: keyRoot, minor: minor)
        let frame = CGSize(width: size, height: size * (index == 0 && !ringAll ? 1 : 0.86))
        let number = labels.flatMap { index < $0.count ? $0[index] : nil }
        let fill = strike.map { touchStrength ? HandpanTouch.fill(velocity: $0.velocity) : 1 } ?? 0
        return ZStack {
            Ellipse().fill(Color.lifted)
            if strike != nil { Ellipse().fill(Color.mint.opacity(fill)) }
            Ellipse().strokeBorder(inChord ? Color.harmony : Color.outline.opacity(0.6), lineWidth: inChord ? 2.5 : 1)
            if interactive && touchStrength {
                HandpanTouchMarks(frame: frame, contact: strike?.location)
            }
            if interactive {
                VStack(spacing: 1) {
                    if let number {
                        // 76 · The number as a player reads it, large; the note small underneath.
                        Text(verbatim: number).font(.system(.title3, design: .rounded, weight: .bold)).minimumScaleFactor(0.7)
                        Text(verbatim: name).font(.system(size: 11, weight: .medium, design: .rounded)).opacity(0.75)
                    } else {
                        Text(verbatim: name).font(.system(.caption, design: .rounded, weight: .bold))
                    }
                    if isRoot { Circle().fill(Color.mint).frame(width: 6, height: 6).accessibilityHidden(true) }
                }.foregroundStyle(fill > 0.6 ? Color.ink : Color.studioText)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .contentShape(Ellipse())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in press(pitch, at: value.startLocation, in: frame) }.onEnded { _ in release(pitch) })
        .accessibilityElement().accessibilityLabel(Text(verbatim: number.map { "\($0), \(name)" } ?? name))
        .accessibilityValue(LocalizedStringKey(isRoot ? "Chord root" : inChord ? "Chord tone" : ""))
        .accessibilityHint(LocalizedStringKey(touchStrength ? "Closer to the centre is louder" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap(pitch, velocity: touchStrength ? KeyboardPerformance.accessibleVelocity : KeyboardPerformance.velocity) }
        .accessibilityActions {
            if touchStrength && interactive {
                Button("Soft") { tap(pitch, velocity: HandpanTouch.soft) }
                Button("Strong") { tap(pitch, velocity: HandpanTouch.strong) }
            }
        }
        .accessibilityIdentifier(ringAll ? "handpan.under.\(index + 1)" : index == 0 ? "handpan.ding" : "handpan.tone.\(index)")
    }

    /// The first contact decides the strength (no extra latency); sliding on does not strike again.
    private func press(_ pitch: Int, at point: CGPoint, in frame: CGSize) {
        guard interactive, held[pitch] == nil else { return }
        let touch = HandpanTouch.velocity(x: Double(point.x), y: Double(point.y), width: Double(frame.width), height: Double(frame.height))
        strike(pitch, velocity: KeyboardPerformance.velocity(touch: touch, touchStrength: touchStrength), at: point)
    }

    private func strike(_ pitch: Int, velocity: Int, at point: CGPoint?) {
        held[pitch] = HandpanStrike(velocity: velocity, location: point)
        lastVelocity = velocity
        if touchStrength { Luz.Haptics.hit(velocity: velocity) } else { Luz.Haptics.selection() }
        play(pitch, true, velocity)
    }

    /// VoiceOver: a strike at a set strength, released at once (the handpan rings on).
    private func tap(_ pitch: Int, velocity: Int) {
        guard interactive, held[pitch] == nil else { return }
        strike(pitch, velocity: velocity, at: nil)
        release(pitch)
    }

    private func release(_ pitch: Int) {
        guard held.removeValue(forKey: pitch) != nil else { return }
        play(pitch, false, 0)
    }
}

/// 58 · One held strike on the handpan map.
struct HandpanStrike: Equatable {
    let velocity: Int
    /// Where the finger landed in the field's frame (nil for a VoiceOver strike).
    let location: CGPoint?
}

/// 58 · The sweet-spot ring at 55 % of a field's radius and the contact point of a held strike.
/// Decoration only: hidden from VoiceOver, never hit-tested.
private struct HandpanTouchMarks: View {
    let frame: CGSize
    let contact: CGPoint?

    var body: some View {
        ZStack {
            Ellipse().stroke(Color.outline.opacity(0.55), style: StrokeStyle(lineWidth: 0.75, dash: [2, 3]))
                .frame(width: frame.width * HandpanTouch.sweetSpot, height: frame.height * HandpanTouch.sweetSpot)
            if let contact {
                Circle().fill(Color.ink.opacity(0.6)).frame(width: 9, height: 9).position(contact)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - 1 · Scale picker

/// 57 · Put the song in a scale or a handpan tuning. Chord strips, hints, generators and the AI
/// keep to it; the notes already written stay as they are.
struct ScalePickerView: View {
    @Bindable var session: Session
    @State private var root = 2
    @State private var selected: String?
    /// 58: the handpan sound goes on the melody when a song first gets a handpan tuning.
    @AppStorage("scale.handpan-sound") private var handpanSoundDefault = true
    @State private var preparingSound = false
    /// 66 · The song as the sheet found it, for Cancel.
    @State private var opened: Project?
    /// 76 · The player's own pan.
    @State private var showPanEditor = false
    private var customPan: Bool { session.project.scale?.kind == "custom" }

    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Section {
                    ArtPlate(asset: "scale-handpan", height: 120)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                SwiftUI.Section {
                    Picker("Root", selection: $root) {
                        ForEach(0..<12, id: \.self) { value in Text(verbatim: Chord.roots[value]).tag(value) }
                    }.accessibilityIdentifier("scale.root")
                    noScaleRow
                } footer: { Text("Notes already written stay as they are. Chords, hints, generators and Claude follow the scale.") }
                SwiftUI.Section("Handpan") {
                    ForEach(ScaleCatalog.handpans) { kind in handpanRow(kind) }
                }
                // 76 · A pan that is not in the list: type its notes in.
                SwiftUI.Section {
                    Button { showPanEditor = true } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(LocalizedStringKey(customPan ? "Edit my pan" : "My own pan")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                                Text("Type in its notes: any layout, extra fields, the underside.").font(.caption).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Image(systemName: customPan ? "checkmark.circle.fill" : "chevron.right")
                                .foregroundStyle(customPan ? Color.mint : Color.outline).accessibilityHidden(true)
                        }.frame(minHeight: StudioMetrics.hitTarget).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("scale.custom")
                }
                SwiftUI.Section {
                    handpanSoundToggle
                    HandpanRippleOffer(session: session)
                }
                SwiftUI.Section("Scales") {
                    ForEach(ScaleCatalog.all.filter { kind in !kind.isHandpan }) { kind in scaleRow(kind) }
                }
            }
            .luzForm()
            .navigationTitle("Scale or handpan").navigationBarTitleDisplayMode(.inline)
            // 66 · HIG Sheets: an editing sheet. Cancel (leading) puts the key and scale back as the sheet found them, Done keeps them.
            .toolbar { SheetEditButtons(session: session, opened: opened, prefix: "scale", close: { session.sheet = nil }) }
            .rememberingOpenedSong(session, in: $opened)
            .onAppear { root = session.project.keyRoot }
        }
        .modifier(SheetMessageAlert(session: session))
        .sheet(isPresented: $showPanEditor) {
            PanEditorView(session: session) { had in putHandpanSoundOnTheMelody(after: true, hadHandpan: had) }
        }
    }

    private func names(_ kind: ScaleKind) -> String {
        kind.intervals.map { Chord.roots[($0 + root) % 12] }.joined(separator: " ")
    }

    private var noScaleRow: some View {
        let on = session.project.scale == nil
        return Button { choose(nil) } label: {
            row(title: NSLocalizedString("Major or minor key (no scale)", comment: "Scale picker"), detail: session.project.keyName, on: on)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("scale.none")
    }

    private func scaleRow(_ kind: ScaleKind) -> some View {
        let on = session.project.scale?.kind == kind.id && session.project.keyRoot == root
        return Button { choose(kind) } label: {
            row(title: Chord.roots[root] + " " + NSLocalizedString(kind.name, comment: "Scale"), detail: names(kind), on: on)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("scale.kind.\(kind.id)")
    }

    private func row(title: String, detail: String, on: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                Text(verbatim: detail).font(.caption).foregroundStyle(Color.muted)
            }
            Spacer()
            checkmark(on)
        }.frame(minHeight: StudioMetrics.hitTarget).contentShape(Rectangle())
    }

    /// The chosen row's mark; VoiceOver hears "Selected" from the row instead.
    private func checkmark(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.mint : Color.outline).accessibilityHidden(true)
    }

    private func handpanRow(_ kind: ScaleKind) -> some View {
        let ding = 12 * ((kind.dingOctave ?? 3) + 1) + root
        let notes = (kind.layout ?? []).map { offset in ding + offset }
        let minor = kind.pitchSet().isMinor
        let on = session.project.scale?.kind == kind.id && session.project.keyRoot == root
        return Button { choose(kind) } label: {
            HStack(spacing: StudioMetrics.compact) {
                HandpanMapView(notes: notes, keyRoot: root, minor: minor, interactive: false) { _, _, _ in }
                    .frame(width: 72, height: 72).allowsHitTesting(false).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: Chord.roots[root] + " " + NSLocalizedString(kind.name, comment: "Scale") + " \(notes.count)").font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                    Text(verbatim: notes.map { pitch in MusicalNotation.noteName(pitch, keyRoot: root, minor: minor) }.joined(separator: " "))
                        .font(.caption.monospaced()).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: StudioMetrics.tight)
                checkmark(on)
            }.contentShape(Rectangle())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("scale.kind.\(kind.id)")
    }

    private func choose(_ kind: ScaleKind?) {
        Luz.Haptics.selection()
        let value = root
        let hadHandpan = session.project.instrumentPitches != nil
        session.edit { song in try ScaleEditing.setScale(kind, root: kind == nil ? nil : value, in: &song) }
        if let kind { session.showToast(Chord.roots[value] + " " + NSLocalizedString(kind.name, comment: "Scale")) }
        putHandpanSoundOnTheMelody(after: kind?.isHandpan == true, hadHandpan: hadHandpan)
    }

    /// 58: the first handpan tuning of a song puts the handpan sound on its melody, unless the
    /// melody already has a sound of its own or the player turned the option off. (76: also for the player's own pan.)
    private func putHandpanSoundOnTheMelody(after isHandpan: Bool, hadHandpan: Bool) {
        if isHandpan, !hadHandpan, session.project.instrumentPitches != nil, handpanSoundDefault,
           let track = HandpanSound.track(in: session.project),
           track.instrumentSample == nil, track.studioSound == nil {
            assignHandpan(to: track.id, quiet: true)
        }
    }

    // MARK: 58 · Handpan sound

    /// On a handpan song: whether the melody plays the handpan; otherwise the remembered choice.
    private var handpanSoundOn: Bool {
        guard session.project.instrumentPitches != nil, let track = HandpanSound.track(in: session.project) else { return handpanSoundDefault }
        return HandpanSound.plays(track)
    }

    private var handpanSoundToggle: some View {
        Toggle("Handpan sound on the melody", isOn: Binding(get: { handpanSoundOn }, set: { on in setHandpanSound(on) }))
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: StudioMetrics.hitTarget)
            .disabled(preparingSound)
            .accessibilityIdentifier("scale.handpan-sound")
    }

    private func setHandpanSound(_ on: Bool) {
        handpanSoundDefault = on
        guard session.project.instrumentPitches != nil, let track = HandpanSound.track(in: session.project) else { return }
        if on { assignHandpan(to: track.id) } else { HandpanSound.remove(from: track.id, session: session) }
    }

    /// `quiet`: the automatic first assignment gives way silently when the song changed meanwhile.
    private func assignHandpan(to trackID: UUID, quiet: Bool = false) {
        let projectID = session.project.id, revision = session.project.revision
        preparingSound = true
        Task {
            defer { preparingSound = false }
            do {
                try await session.assignFactoryInstrument(.handpan, trackID: trackID, projectID: projectID, revision: revision)
            } catch is CancellationError {
                return
            } catch {
                if !quiet { session.message = error.localizedDescription }
            }
        }
    }
}

// MARK: - 58 · Handpan sound

/// 58 · Where the handpan sound goes and whether a track already plays it.
@MainActor enum HandpanSound {
    /// The track the handpan map plays: the melody, else harmony, else any pitched track.
    static func track(in project: Project) -> Track? {
        project.tracks.first { $0.role == .melody }
            ?? project.tracks.first { $0.role == .harmony }
            ?? project.tracks.first { $0.role != .drums }
    }

    static func plays(_ track: Track) -> Bool { FactoryInstrument.handpan.plays(on: track) }

    /// Back to the track's built-in sound (one Undo).
    static func remove(from trackID: UUID, session: Session) {
        session.edit { project in
            guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { throw MusicError.invalidProject }
            project.tracks[index].instrumentSample = nil
            project.tracks[index].studioSound = nil
        }
    }

    /// The chords track that plays a handpan ripple with another sound, if any.
    static func rippleTrack(in project: Project) -> Track? {
        guard project.instrumentPitches != nil, project.sections.contains(where: { $0.backing?.texture == .handpan }) else { return nil }
        return project.tracks.first { $0.role == .harmony && !$0.clips.isEmpty && !plays($0) }
    }
}

/// 58 · "The ripple plays with Piano. Use the handpan?" [Use]: the chords of a handpan ripple
/// get the handpan sound in one edit. Shown in the scale picker; the Backing sheet's texture page
/// can show it too.
struct HandpanRippleOffer: View {
    @Bindable var session: Session
    var identifier = "backing.texture.handpan-sound"
    @State private var working = false

    var body: some View {
        if let track = HandpanSound.rippleTrack(in: session.project) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "circle.hexagongrid").foregroundStyle(Color.mint).accessibilityHidden(true)
                Text(verbatim: String(format: NSLocalizedString("The ripple plays with %@. Use the handpan?", comment: "Handpan sound offer"), TrackSoundNames.current(track)))
                    .font(.callout).foregroundStyle(Color.studioText).frame(maxWidth: .infinity, alignment: .leading)
                Button("handpan-sound.use") { use(track.id) }
                    .font(StudioTypography.action).foregroundStyle(Color.mint)
                    .frame(minWidth: 44, minHeight: 44).buttonStyle(StudioQuietButtonStyle())
                    .disabled(working)
                    .accessibilityIdentifier(identifier)
            }
        }
    }

    private func use(_ trackID: UUID) {
        let projectID = session.project.id, revision = session.project.revision
        working = true
        Task {
            defer { working = false }
            do {
                try await session.assignFactoryInstrument(.handpan, trackID: trackID, projectID: projectID, revision: revision)
            } catch is CancellationError {
                return
            } catch { session.message = error.localizedDescription }
        }
    }
}

// MARK: - 8 · Restyle in one tap

/// 57 · The same chords in another style: the beat, bass, texture and calm/dense shape change
/// in every part at once; one Undo. Instant on this iPhone; Claude can suggest a finer version.
struct RestyleView: View {
    @Bindable var session: Session
    @State private var request = AIRequest()
    @State private var genre: BeatPreset.Genre?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    Text("Your chords stay; the beat, bass and texture change in every part.").font(.subheadline).foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    // Each style is a Make: a tap previews it at once, on this iPhone.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: StudioMetrics.tight)], spacing: StudioMetrics.tight) {
                        ForEach(BeatPreset.Genre.allCases.reversed()) { item in genreButton(item) }
                    }
                    if genre != nil {
                        AIRunControls(request: request, prefix: "restyle", claudeTitle: "A finer version with Claude", claudeProfile: BackingTask.profile,
                                      claude: { improve() })
                    }
                    // 58-LG §3а: a new style replaces every part, so it slides to confirm.
                    AIResultPanel(session: session, request: request, offline: { if let genre { preview(genre) } }, apply: { variant in apply(variant) },
                                  applyTitle: "Apply to the song", listen: { variant in listen(variant) }, slideToApply: true)
                    AIUndoNote()
                }.padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            .navigationTitle("Restyle").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "restyle.close") { session.endHarmonyPreview(); session.sheet = nil } } }
        }
        .aiConsent(request, offline: genre == nil ? nil : { if let genre { preview(genre) } })
        .modifier(SheetMessageAlert(session: session))
        .onDisappear { session.endHarmonyPreview() }
    }

    private func genreButton(_ item: BeatPreset.Genre) -> some View {
        let on = genre == item
        return Button { genre = item; preview(item) } label: {
            VStack(spacing: 6) {
                Image(systemName: item.symbol).font(.title3).accessibilityHidden(true)
                Text(LocalizedStringKey(item.title)).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
            }
            .padding(.horizontal, StudioMetrics.micro)
            .frame(maxWidth: .infinity, minHeight: 72)
            .foregroundStyle(on ? Color.ink : Color.studioText)
            .background(RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).fill(on ? Color.mint : Color.raised))
        }.buttonStyle(.plain).accessibilityIdentifier("restyle.genre.\(item.rawValue)").accessibilityAddTraits(on ? .isSelected : [])
    }

    private func apply(_ variant: AIVariant) -> Bool {
        guard let candidate = variant.candidate, let preview = request.preview else { return false }
        return session.applyAI(candidate, base: preview.baseRevision, toast: NSLocalizedString("New style applied", comment: "Restyle"))
    }

    /// A new style changes every part, so Listen plays the whole song Apply writes, not only the
    /// selected part (whose new beat said little about the others).
    private func listen(_ variant: AIVariant) {
        guard let candidate = variant.candidate, let first = candidate.sections.first else { return }
        session.previewAssistant(candidate, wholeSong: true, sectionID: first.id)
    }

    private var brief: BackingBrief {
        BackingBrief(style: genre?.title ?? "", form: .keep, lockedSections: Set(session.project.sections.map(\.id)), variation: request.variation,
                     styleSummary: StyleMemoryStore.shared.summaryForRequests)
    }

    /// The rules version: the style's beat (closest to the song's tempo), bass and texture in
    /// every part, chords kept.
    private func preview(_ item: BeatPreset.Genre) {
        let snapshot = session.project, brief = brief
        do {
            var input = BackingTask.Input(brief: brief, project: snapshot, language: ClaudeRunner.language)
            input.brief.style = item.title
            guard let outcome = try ClaudeRunner.offline(BackingTask.self, input: input) else { return }
            request.show(model(outcome, title: item.title))
        } catch { session.message = error.localizedDescription }
    }

    private func improve() {
        guard let item = genre else { return }
        let snapshot = session.project
        var brief = brief
        brief.style = item.title
        let input = BackingTask.Input(brief: brief, project: snapshot, language: ClaudeRunner.language)
        request.start {
            let outcome = try await ClaudeRunner.run(BackingTask.self, input: input, settings: ClaudeSettings.load())
            return self.model(outcome, title: item.title)
        }
    }

    private func model(_ outcome: ClaudeOutcome<ClaudeBacking.Result>, title: String) -> AIPreviewModel {
        let rows = outcome.result.output.changes.map { change in
            change.part + ": " + [change.rhythm.isEmpty ? nil : GrooveLibrary.localizedBeat(change.rhythm), NSLocalizedString(change.bass.title, comment: "Bass style"),
                                  NSLocalizedString(change.texture.title, comment: "Texture"), NSLocalizedString(change.energy.title, comment: "Energy"),
                                  change.localizedFeel].compactMap { $0 }.joined(separator: " · ")
        }
        return AIPreviewModel(title: title, explanation: outcome.result.explanation, costLine: AIPreviewModel.cost(outcome.source, usage: outcome.usage),
                              repairs: outcome.result.repairs, variants: [AIVariant(label: NSLocalizedString(title, comment: "Genre"), candidate: outcome.result.output.project, rows: rows)],
                              baseRevision: outcome.result.baseRevision)
    }
}

// MARK: - 19 · Your style

/// 57 · What the app has learned about the musician's usual choices: visible, editable,
/// clearable, and sent to Claude only when allowed.
struct StyleMemoryView: View {
    @State private var profile = StyleMemoryStore.shared.profile
    @State private var learning = StyleMemoryStore.shared.learning
    @State private var sendToClaude = AIConsent.granted().contains(.styleMemory)

    var body: some View {
        List {
            SwiftUI.Section {
                Toggle("Learn from my songs", isOn: $learning).tint(.mint)
                    .onChange(of: learning) { _, value in UserDefaults.standard.set(value, forKey: StyleMemoryStore.enabledKey) }
                    .accessibilityIdentifier("style.learning")
                Toggle("Use it in Claude requests", isOn: $sendToClaude).tint(.mint)
                    .onChange(of: sendToClaude) { _, value in
                        if value { AIConsent.grant(.styleMemory) } else { AIConsent.withdrawScope(.styleMemory) }
                    }.accessibilityIdentifier("style.send")
            } footer: { Text("Kept only on this iPhone. With \"Use it in Claude requests\", Claude gets one short line like \"usually 85–95 BPM, handpan ripple, low ostinato\".") }
            if let summary = profile.summary {
                SwiftUI.Section("What Claude would read") { Text(verbatim: summary).font(.footnote).accessibilityIdentifier("style.summary") }
            }
            ForEach(StyleMemoryProfile.Category.allCases, id: \.self) { category in
                let entries = (profile.weights[category] ?? [:]).sorted { $0.value > $1.value }
                if !entries.isEmpty {
                    SwiftUI.Section {
                        ForEach(entries, id: \.key) { entry in
                            HStack {
                                Text(LocalizedStringKey(entry.key)).font(.subheadline)
                                Spacer()
                                Capsule().fill(Color.mint.opacity(0.6)).frame(width: CGFloat(min(80, 16 + entry.value * 20)), height: 6).accessibilityHidden(true)
                            }
                            .swipeActions { Button("Forget", role: .destructive) { StyleMemoryStore.shared.remove(category, entry.key); profile = StyleMemoryStore.shared.profile } }
                        }
                    } header: {
                        // 58: one identifier per category (`style.feel`, `style.texture`…) for UI tests.
                        Text(LocalizedStringKey(category.title)).accessibilityIdentifier("style.\(category.rawValue)")
                    }
                }
            }
            if profile.songs == 0 {
                if ArtPlate.exists("memory-style") {
                    ArtPlate(asset: "memory-style", height: 120).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                Text("Nothing yet. Apply a backing or a few edits and your usual choices show up here.").font(.footnote).foregroundStyle(Color.muted)
            } else {
                Button("Forget everything", role: .destructive) { StyleMemoryStore.shared.clear(); profile = StyleMemoryStore.shared.profile }
                    .accessibilityIdentifier("style.clear")
            }
        }
        .luzForm()
        .navigationTitle("Your style")
    }
}

extension AIConsent {
    /// Withdraws one kind of data only.
    static func withdrawScope(_ scope: ClaudeDataScope, _ defaults: UserDefaults = .standard) {
        defaults.set(granted(defaults).subtracting(scope).rawValue, forKey: key)
    }
}

/// 57 · A generated illustration on a graphite plate; decorative, hidden from VoiceOver.
/// 58: `hero` is the edge-to-edge cover of What's New: square corners, under the glass toolbar.
struct ArtPlate: View {
    let asset: String
    var height: CGFloat = 140
    var hero = false
    /// The art is drawn on graphite: the plate keeps that graphite in Light too.
    static let graphite = Color(red: 0.055, green: 0.059, blue: 0.071)

    static func exists(_ asset: String) -> Bool { UIImage(named: asset) != nil }

    var body: some View {
        if hero { picture.backgroundExtensionEffect().ignoresSafeArea(edges: .top) }
        else { picture.clipShape(RoundedRectangle(cornerRadius: Luz.Radius.surface, style: .continuous)) }
    }

    private var picture: some View {
        Image(asset).resizable().aspectRatio(contentMode: .fill)
            .frame(maxWidth: .infinity).frame(height: height).clipped()
            .background(Self.graphite)
            // 84 · `clipped()` hides what a filled picture leaves outside its frame but does not stop it taking touches: the
            // unseen edge lay over the controls above (Melody, Beatbox and Chords in Voice to MIDI did not answer a tap).
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
