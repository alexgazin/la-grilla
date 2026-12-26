import SwiftUI
import MusicDomain

/// 56 · The backing sheet: build a song's backing from ready templates. One page per choice
/// (the song table, chords by bars, rhythm, bass, texture); every tap is one Undo and is heard
/// at once. It opens at half height so the tracks stay in view above it.
struct BackingSheet: View {
    @Bindable var session: Session
    @State private var page: HintChip.BackingPage = .song
    @State private var detent: PresentationDetent = .medium
    /// Rhythm scope: 0 this part, 1 selected bars, 2 whole song.
    @State private var rhythmScope = 0
    /// Bass and texture scope: 0 this part, 1 whole song.
    @State private var partScope = 0
    @State private var genre: BeatPreset.Genre?
    @State private var fitsTempo = true
    @State private var busy = false
    @AppStorage("backing.useKit") private var useKit = false
    @AppStorage("chord.lastLength") private var chordBeats = 4
    @State private var cursor = 0
    @State private var autoAdvance = true
    /// 58: the feel row shows A/B instead of the segments; the side playing.
    @State private var comparing = false
    @State private var compareSide: ABCompare.Side?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var part: MusicDomain.Section { session.section }
    private var partIndex: Int { session.project.sections.firstIndex { $0.id == part.id } ?? 0 }
    private var backing: SectionBacking { part.backing ?? SectionBacking() }
    private var partBeats: Int { part.length / barTicks * 4 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    partStrip
                    energyRow
                    feelSection
                    StudioSegments(title: "Page", selection: $page, options: [(.song, "Song"), (.chords, "Chords"), (.rhythm, "Rhythm"), (.bass, "Bass"), (.texture, "Texture")], identifier: "backing.page", surface: .onGlass)
                    pageContent
                }.padding(16)
            }
            .navigationTitle("Backing").navigationBarTitleDisplayMode(.inline)
            // 66 · HIG Sheets: a nonmodal tool over the Grid (the song stays editable behind it) where every tap is
            // heard at once and is one Undo, so nothing waits for a confirmation: one Close on the leading side.
            // Undo and Listen are symbols, one group on the trailing side.
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "backing.close") { session.sheet = nil } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(!session.history.canUndo).accessibilityLabel("Undo").accessibilityIdentifier("backing.undo")
                }
                ToolbarItem(placement: .topBarTrailing) { listenButton }
            }
        }
        .modifier(SheetMessageAlert(session: session))
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .onAppear {
            page = session.backingPage
            if session.backingBars != nil { rhythmScope = 1 }
            placeCursor()
        }
        .onChange(of: page) { _, value in if value == .chords { placeCursor() } }
        .onChange(of: session.section.id) { _, _ in cursor = firstEmptyBeat; session.backingBars = nil; if rhythmScope == 1 { rhythmScope = 0 }; if comparing { stopCompare() } }
        .onDisappear { if comparing { stopCompare() } }
    }

    // MARK: Parts and energy

    private var partStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(session.project.sections.enumerated()), id: \.element.id) { index, section in
                    let selected = section.id == part.id
                    Button { Luz.Haptics.selection(); session.select(section) } label: {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1).fill(SongFormStyle.color(for: section)).frame(width: 3, height: 14).accessibilityHidden(true)
                            Text(verbatim: section.name).font(.system(.caption, weight: .semibold)).lineLimit(1)
                            Text(verbatim: "\(section.length / barTicks)").font(.system(.caption2, design: .monospaced)).foregroundStyle(Color.muted)
                        }.padding(.horizontal, 10).frame(minHeight: 44)
                            .background(selected ? Color.lifted : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous).strokeBorder(selected ? SongFormStyle.color(for: section) : Color.clear, lineWidth: 1.5) }
                    }.buttonStyle(.plain).accessibilityIdentifier("backing.part.\(index)").accessibilityAddTraits(selected ? .isSelected : [])
                }
                nextPartButton
            }
        }
    }

    @ViewBuilder private var nextPartButton: some View {
        if partIndex + 1 < session.project.sections.count {
            Button { session.select(session.project.sections[partIndex + 1]) } label: {
                Label("Next part", systemImage: "arrow.right").font(.system(.caption, weight: .semibold)).padding(.horizontal, 10).frame(minHeight: 44)
            }.buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.mint).accessibilityIdentifier("backing.next")
        } else if let next = BackingEditor.nextPart(session.project, after: part.id) {
            Button { session.perform(.makeNextPart(next)) } label: {
                Label(String(format: NSLocalizedString("Make %@", comment: "Backing"), NSLocalizedString(next.name, comment: "Section name")), systemImage: "plus").font(.system(.caption, weight: .semibold)).padding(.horizontal, 10).frame(minHeight: 44)
            }.buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.mint).accessibilityIdentifier("backing.next")
        }
    }

    private var energyRow: some View {
        StudioSegments(title: "Version", selection: Binding(get: { backing.resolvedEnergy }, set: { setEnergy($0) }),
                       options: SectionEnergy.allCases.map { ($0, LocalizedStringKey($0.title)) }, identifier: "backing.energy")
    }

    private func setEnergy(_ energy: SectionEnergy) {
        let id = part.id
        session.edit { song in try BackingEditor.update([id], in: &song) { $0.energy = energy == .normal ? nil : energy } }
    }

    // MARK: Feel (58)

    /// The part's own feel, else the song's, else on the grid.
    private var partFeel: FeelLevel { session.project.resolvedFeel(for: part) }
    /// What side B of the comparison plays: the part's feel, or Natural when it is on the grid.
    private var compareFeel: FeelLevel { partFeel == FeelLevel.none ? .natural : partFeel }
    private var compareTitle: LocalizedStringKey {
        switch compareFeel {
        case .light: "B · Light"
        case .loose: "B · Loose"
        default: "B · Natural"
        }
    }

    private var feelSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if comparing { feelCompare } else { feelRow }
            feelNotes
        }
        .disabled(session.recording || session.armed)
    }

    private var feelRow: some View {
        HStack(spacing: 8) {
            feelChoice
            Button { startCompare() } label: {
                Text(verbatim: "A/B").font(StudioTypography.label).foregroundStyle(Color.studioText).frame(width: 44, height: 44)
            }
            .buttonStyle(StudioQuietButtonStyle()).accessibilityLabel("Compare").accessibilityIdentifier("backing.feel.compare")
        }
    }

    @ViewBuilder private var feelChoice: some View {
        let binding = Binding(get: { partFeel }, set: { setFeel($0) })
        if typeSize.isAccessibilitySize {
            Picker("Feel", selection: binding) {
                ForEach(FeelLevel.allCases) { level in Text(LocalizedStringKey(level.titleKey)).tag(level) }
            }
            .pickerStyle(.menu).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).accessibilityIdentifier("backing.feel")
        } else {
            StudioSegments(title: "Feel", selection: binding, options: FeelLevel.allCases.map { ($0, LocalizedStringKey($0.titleKey)) }, identifier: "backing.feel",
                           onHold: { holdFeel($0) }, onRelease: { session.endHarmonyPreview() })
                .accessibilityValue(Text(LocalizedStringKey(partFeel.spokenSummary)))
        }
    }

    private var feelCompare: some View {
        ABCompare(playing: compareSide, a: "A · On the grid", b: compareTitle,
                  audition: { side in auditionFeel(side) }, stop: { stopCompare() },
                  identifiers: ("backing.feel.a", "backing.feel.b", "backing.feel.stop"))
    }

    @ViewBuilder private var feelNotes: some View {
        if part.backing?.feel != nil {
            HStack(spacing: 4) {
                Text(String(format: NSLocalizedString("Own feel for “%@”", comment: "Feel"), part.name)).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                Text(verbatim: "·").font(.caption).foregroundStyle(Color.muted).accessibilityHidden(true)
                Button("Use the song's") { resetFeel() }
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.mint).frame(minHeight: 44).accessibilityIdentifier("backing.feel.reset")
            }
        }
        if let suggestion = feelSuggestion {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised").foregroundStyle(Color.mint).accessibilityHidden(true)
                Text(verbatim: suggestion.text).font(.caption).foregroundStyle(Color.muted).frame(maxWidth: .infinity, alignment: .leading)
                Button("Use") { setFeel(suggestion.feel) }
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.mint).frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("backing.feel.suggest")
            }
        }
        if partIsSilent {
            Text("Nothing plays here yet. The feel applies once there are chords or a beat.").font(.caption).foregroundStyle(Color.muted)
        }
    }

    /// No chords and no beat in the part: nothing for the feel to move.
    private var partIsSilent: Bool {
        let project = session.project
        guard BackingEditor.chordSlots(project, sectionID: part.id).isEmpty else { return false }
        guard let drums = project.tracks.first(where: { $0.role == .drums }) else { return true }
        return Arrangement.materialize(project, track: drums, section: part).drums.isEmpty
    }

    /// Offline: the feel the part's beat style usually has, when the part plays another.
    private var feelSuggestion: (text: String, feel: FeelLevel)? {
        guard let genre = backing.rhythm.flatMap(BeatPreset.preset)?.genre else { return nil }
        let usual = RulesBackingComposer.feel(for: genre)
        guard usual != FeelLevel.none, usual != partFeel else { return nil }
        if genre == .lofi && usual == .loose { return (NSLocalizedString("Lo-fi usually plays Loose", comment: "Feel"), usual) }
        let text = String(format: NSLocalizedString("%@ usually plays %@", comment: "Feel"), NSLocalizedString(genre.title, comment: "Genre"), NSLocalizedString(usual.titleKey, comment: "Feel"))
        return (text, usual)
    }

    /// A tap chooses the feel for this part (the song's value stores nothing) and loops the part.
    private func setFeel(_ level: FeelLevel) {
        let id = part.id, before = session.project.revision
        let song = session.project.feel ?? FeelLevel.none
        session.edit { project in try BackingEditor.update([id], in: &project) { $0.feel = level == song ? nil : level } }
        guard session.project.revision != before, !session.audio.playing, !session.recording, !session.armed else { return }
        session.select(part)
        session.setLoop(bars: max(1, part.length / barTicks), enabled: true, byHand: false)
        session.togglePlay()
    }

    private func resetFeel() {
        let id = part.id
        session.edit { project in try BackingEditor.update([id], in: &project) { $0.feel = nil } }
    }

    /// The song with this part playing `level`, for previews (nothing is saved).
    private func candidate(_ level: FeelLevel) -> Project? {
        var project = session.project
        guard let index = project.sections.firstIndex(where: { $0.id == part.id }) else { return nil }
        var choice = project.sections[index].backing ?? SectionBacking()
        choice.feel = level
        project.sections[index].backing = choice.stored
        return project
    }

    /// Holding a segment plays four bars of the part with that feel.
    private func holdFeel(_ level: FeelLevel) -> Bool {
        guard let project = candidate(level) else { return false }
        return session.holdPreview(project, range: HoldPreview.range(project, from: part.start))
    }

    private func startCompare() {
        comparing = true
        auditionFeel(.b)
    }

    /// Both sides play the same four bars from the part's first bar.
    private func auditionFeel(_ side: ABCompare.Side) {
        guard let project = candidate(side == .a ? FeelLevel.none : compareFeel) else { return }
        if session.holdPreview(project, range: HoldPreview.range(project, from: part.start)) { compareSide = side }
    }

    private func stopCompare() {
        session.endHarmonyPreview()
        compareSide = nil
        comparing = false
    }

    private var listenButton: some View {
        Button {
            if session.audio.playing { session.togglePlay() }
            else { session.select(part); session.setLoop(bars: max(1, part.length / barTicks), enabled: true, byHand: false); session.togglePlay() }
        } label: { Image(systemName: session.audio.playing ? "stop.fill" : "play.fill") }
            .accessibilityLabel(LocalizedStringKey(session.audio.playing ? "Stop" : "Listen to this part")).accessibilityIdentifier("backing.listen")
    }

    @ViewBuilder private var pageContent: some View {
        switch page {
        case .song: songPage
        case .chords: chordsPage
        case .rhythm: rhythmPage
        case .bass: bassPage
        case .texture: texturePage
        }
    }

    // MARK: Song table

    private var songPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { session.sheet = .aiComposer } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").font(.title3).foregroundStyle(Color.mint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Compose with Claude").font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText)
                        Text("Key and chords stay under your control.").font(.caption).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Color.muted)
                }.padding(12).modifier(StudioSurface())
            }.buttonStyle(.plain).accessibilityIdentifier("backing.compose")
            Button { session.openGenerator(.phraseBacking) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "waveform.and.mic").font(.title3).foregroundStyle(Color.mint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Backing under my phrase").font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText)
                        Text("Play or hum a phrase; chords and a beat follow it.").font(.caption).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Color.muted)
                }.padding(12).modifier(StudioSurface())
            }.buttonStyle(.plain).accessibilityIdentifier("backing.phrase")
            songFeelMenu
            ForEach(Array(session.project.sections.enumerated()), id: \.element.id) { index, section in
                PartCard(session: session, section: section, index: index, open: { page in session.select(section); self.page = page })
            }
            Text("Tap a part's choice to change it. Texture and bass follow every chord change.").font(.caption).foregroundStyle(Color.muted)
        }
    }

    /// 58 · The song's feel: every part without its own plays it.
    private var songFeelMenu: some View {
        let current = session.project.feel ?? FeelLevel.none
        return Menu {
            SwiftUI.Section("Every part takes this feel") {
                ForEach(FeelLevel.allCases) { level in
                    Button { setSongFeel(level) } label: {
                        if level == current { Label(LocalizedStringKey(level.titleKey), systemImage: "checkmark") } else { Text(LocalizedStringKey(level.titleKey)) }
                    }
                    // The part's Feel segments above carry the same four names, and stay in the
                    // accessibility tree while this menu is open; the items are told apart by identifier.
                    .accessibilityIdentifier("backing.song-feel.\(level.rawValue)")
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised").font(.title3).foregroundStyle(Color.mint).accessibilityHidden(true)
                Text(String(format: NSLocalizedString("Song feel: %@", comment: "Feel"), NSLocalizedString(current.titleKey, comment: "Feel")))
                    .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").foregroundStyle(Color.muted).accessibilityHidden(true)
            }.padding(12).frame(minHeight: 44).modifier(StudioSurface())
        }
        .disabled(session.recording || session.armed)
        .accessibilityIdentifier("backing.song-feel")
    }

    /// One edit: the song's feel, and parts whose own feel now matches it store nothing.
    private func setSongFeel(_ level: FeelLevel) {
        session.edit { song in
            song.feel = level == FeelLevel.none ? nil : level
            let same = song.sections.filter { $0.backing?.feel == level }.map(\.id)
            if !same.isEmpty { try BackingEditor.update(same, in: &song) { $0.feel = nil } }
        }
    }

    // MARK: Chords by bars

    /// The chords cursor starts at the picked bars, else at the first silent beat.
    private func placeCursor() {
        if let bars = session.backingBars { cursor = min(partBeats - 1, bars.lowerBound * 4) } else { cursor = firstEmptyBeat }
    }

    private var firstEmptyBeat: Int {
        BackingEditor.chordTimeline(session.project, sectionID: session.section.id).first { $0.chord == nil }?.beat ?? 0
    }

    private var chordsPage: some View {
        let timeline = BackingEditor.chordTimeline(session.project, sectionID: part.id)
        let diatonic = SongFormBrief.diatonic(keyRoot: session.project.keyRoot, minor: session.project.minor)
        return VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(timeline.enumerated()), id: \.offset) { index, slot in slotTile(slot, index: index) }
                }
            }
            HStack {
                SmallHeading(text: "LENGTH")
                Spacer()
                Toggle("Next bar after each chord", isOn: $autoAdvance).labelsHidden().tint(.mint).accessibilityIdentifier("backing.advance")
                Text("Move on").font(.caption).foregroundStyle(Color.muted)
            }
            StudioSegments(title: "Length", selection: $chordBeats, options: BackingEditor.quickBeats.map { ($0, LocalizedStringKey(lengthLabel($0))) }, identifier: "backing.length")
            SmallHeading(text: "CHORDS OF THE KEY")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Array(diatonic.enumerated()), id: \.offset) { index, chord in chordButton(chord, index: index) }
                Menu {
                    ForEach(Mood.allCases, id: \.self) { mood in
                        SwiftUI.Section(LocalizedStringKey(mood.title)) {
                            ForEach(Array(MoodProgressions.options(mood, keyRoot: session.project.keyRoot).enumerated()), id: \.offset) { _, option in
                                Button(option.chords.map(\.symbol).joined(separator: " ")) { fill(option.chords) }
                            }
                        }
                    }
                } label: {
                    Label("Ready", systemImage: "list.bullet").font(.system(.caption, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                }.accessibilityIdentifier("backing.progressions")
            }
            Text(cursor < partBeats ? String(format: NSLocalizedString("Next chord goes to bar %d, beat %d.", comment: "Backing"), cursor / 4 + 1, cursor % 4 + 1) : NSLocalizedString("This part is full. Pick a slot to replace it, or go to the next part.", comment: "Backing"))
                .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("backing.cursor")
            Button { session.presentEditor(.harmony) } label: { Label("More chords in the Harmony lab", systemImage: "wand.and.stars").font(.caption.weight(.semibold)) }
                .buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.mint)
        }
    }

    private func lengthLabel(_ beats: Int) -> String {
        switch beats { case 2: "½ bar"; case 4: "1 bar"; case 8: "2 bars"; default: "4 bars" }
    }

    private func slotTile(_ slot: (beat: Int, beats: Int, chord: Chord?), index: Int) -> some View {
        let atCursor = slot.beat <= cursor && cursor < slot.beat + slot.beats
        return Button { cursor = slot.beat } label: {
            VStack(spacing: 2) {
                Text(verbatim: slot.chord?.symbol ?? "—").font(.system(.subheadline, weight: .semibold)).foregroundStyle(slot.chord == nil ? Color.muted : Color.studioText)
                Text(verbatim: slot.beats % 4 == 0 ? "\(slot.beats / 4)" : "\(slot.beats)/4").font(.system(.caption2, design: .monospaced)).foregroundStyle(Color.muted)
            }
            .frame(width: max(44, CGFloat(slot.beats) * 13), height: 48)
            .background(slot.chord == nil ? Color.panel : Color.track(.harmony).opacity(0.18), in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous).strokeBorder(atCursor ? Color.mint : Color.outline.opacity(0.5), lineWidth: atCursor ? 2 : 0.75) }
        }
        .buttonStyle(.plain).accessibilityIdentifier("backing.slot.\(index)")
        .contextMenu { if slot.chord != nil { Button("Remove chord", systemImage: "trash", role: .destructive) { remove(at: slot.beat) } } }
    }

    private func chordButton(_ chord: Chord, index: Int) -> some View {
        Button { write(chord) } label: {
            VStack(spacing: 2) {
                Text(verbatim: chord.symbol).font(.system(.subheadline, weight: .semibold))
                Text(verbatim: ["I", "II", "III", "IV", "V", "VI", "VII"][index]).font(.system(.caption2, design: .serif)).foregroundStyle(Color.muted)
            }.frame(maxWidth: .infinity, minHeight: 48).foregroundStyle(Color.studioText)
                .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityIdentifier("backing.chord.\(index)")
        .contextMenu {
            ForEach(sevenths(chord), id: \.symbol) { variant in Button(variant.symbol) { write(variant) } }
        }
    }

    private func sevenths(_ chord: Chord) -> [Chord] {
        let qualities: [Quality] = switch chord.quality { case .major: [.maj7, .seventh, .sus2, .sus4]; case .minor: [.m7, .sus2, .sus4]; default: [.m7] }
        return qualities.map { Chord(root: chord.root, quality: $0) }
    }

    private func write(_ chord: Chord) {
        // A full part says so under the chords; pick a slot to replace.
        guard cursor < partBeats else { Luz.Haptics.warning(); return }
        let id = part.id, at = cursor, beats = chordBeats, before = session.project.revision
        var next = at
        session.edit { song in next = try BackingEditor.setChord(chord, atBeat: at, beats: beats, sectionID: id, in: &song) }
        guard session.project.revision != before else { return }
        session.previewHold(chord: chord)
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(350)); session.endHold() }
        if autoAdvance { cursor = next }
    }

    private func remove(at beat: Int) {
        let id = part.id
        session.edit { song in try BackingEditor.removeChord(atBeat: beat, sectionID: id, in: &song) }
        cursor = beat
    }

    private func fill(_ chords: [Chord]) {
        let id = part.id, beats = chordBeats
        session.edit { song in try BackingEditor.writeChords(chords.map { .init($0, beats: beats) }, sectionID: id, fill: true, in: &song) }
        cursor = partBeats
    }

    // MARK: Rhythm table

    private var rhythmRows: [BeatPreset] {
        let bpm = session.project.bpm
        return BeatPreset.library
            .filter { genre == nil || $0.genre == genre }
            // A chosen style shows all its beats (closest tempo first); "Fits" narrows the full list.
            .filter { genre != nil || !fitsTempo || RulesBackingComposer.fit($0.bpm, bpm) <= 12 }
            .sorted { RulesBackingComposer.fit($0.bpm, bpm) < RulesBackingComposer.fit($1.bpm, bpm) }
    }

    private var rhythmPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSegments(title: "Where", selection: $rhythmScope, options: rhythmScopes, identifier: "backing.scope")
            // 60: the drummer of this part or of the whole song.
            playerCard(.drums, wholeSong: rhythmScope == 2)
            // 85: ghost notes, swing and the snare's place, for every part at once.
            GrooveDisclosure(session: session)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(LocalizedStringKey(String(format: NSLocalizedString("Fits %d BPM", comment: "Backing"), Int(session.project.bpm.rounded()))), on: fitsTempo, id: "backing.fits") { fitsTempo.toggle() }
                    filterChip("All styles", on: genre == nil, id: "backing.genre.all") { genre = nil }
                    ForEach(BeatPreset.Genre.allCases.reversed()) { item in
                        filterChip(LocalizedStringKey(item.title), on: genre == item, id: "backing.genre.\(item.rawValue)") { genre = genre == item ? nil : item }
                    }
                }
            }
            Toggle("Use the beat's drum sounds", isOn: $useKit).tint(.mint).font(.subheadline).accessibilityIdentifier("backing.use-kit")
            if rhythmRows.isEmpty {
                Text("No beat in this style fits the tempo. Turn off the tempo filter.").font(.caption).foregroundStyle(Color.muted)
            }
            LazyVStack(spacing: 6) {
                ForEach(rhythmRows) { preset in RhythmRow(preset: preset, selected: backing.rhythm == preset.id, busy: busy) { apply(preset) } }
            }
            Text("The song keeps its tempo. A beat loops over the chosen bars.").font(.caption).foregroundStyle(Color.muted)
        }
    }

    private var rhythmScopes: [(Int, LocalizedStringKey)] {
        var options: [(Int, LocalizedStringKey)] = [(0, LocalizedStringKey("This part"))]
        if let bars = session.backingBars { options.append((1, LocalizedStringKey(String(format: NSLocalizedString("Bars %d–%d", comment: "Bar selection"), part.start / barTicks + bars.lowerBound + 1, part.start / barTicks + bars.upperBound)))) }
        options.append((2, "Whole song"))
        return options
    }

    private func filterChip(_ title: LocalizedStringKey, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(.caption, weight: .semibold)).padding(.horizontal, 10).frame(minHeight: 44)
                .foregroundStyle(on ? Color.ink : Color.studioText)
                .background(on ? Color.mint : Color.raised, in: Capsule())
        }.buttonStyle(.plain).accessibilityIdentifier(id).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func apply(_ preset: BeatPreset) {
        guard !busy else { return }
        let spans: [BackingEditor.BarSpan]
        switch rhythmScope {
        case 1: spans = [.init(sectionID: part.id, bars: session.backingBars)]
        case 2: spans = session.project.sections.map { .init(sectionID: $0.id) }
        default: spans = [.init(sectionID: part.id)]
        }
        Luz.Haptics.selection()
        busy = useKit
        Task { @MainActor in await session.applyRhythm(preset, spans: spans, useKit: useKit); busy = false }
    }

    // MARK: Bass and texture

    private var bassPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioSegments(title: "Where", selection: $partScope, options: [(0, "This part"), (1, "Whole song")], identifier: "backing.part-scope")
            playerCard(.bass, wholeSong: partScope == 1)
            ForEach(BassStyle.allCases) { style in
                TemplateRow(title: style.title, summary: style.summary, selected: (backing.bass ?? .held) == style, identifier: "backing.bass.\(style.rawValue)",
                            figure: BackingPreview.bass(style, energy: backing.resolvedEnergy)) { setBass(style) }
            }
        }
    }

    private var texturePage: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioSegments(title: "Where", selection: $partScope, options: [(0, "This part"), (1, "Whole song")], identifier: "backing.part-scope")
            playerCard(.harmony, wholeSong: partScope == 1)
            ForEach(ChordTexture.allCases) { texture in
                TemplateRow(title: texture.title, summary: texture.summary, selected: backing.resolvedTexture == texture, identifier: "backing.texture.\(texture.rawValue)",
                            figure: BackingPreview.texture(texture, energy: backing.resolvedEnergy)) { setTexture(texture) }
                if texture == .strum, backing.resolvedTexture == .strum { strumHandRow }
                // 58: the ripple played with another sound → offer the handpan sound in one tap.
                if texture == .handpan, backing.resolvedTexture == .handpan { HandpanRippleOffer(session: session) }
            }
        }
    }

    /// 58 · Under the chosen strum: the hand at the song's tempo (a picture of the strokes) and
    /// "Tight / Normal / Lazy".
    private var strumHandRow: some View {
        let hand = backing.resolvedStrumHand
        let picture = StrumPicture.make(hand: hand, feel: partFeel, energy: backing.resolvedEnergy, bpm: session.project.bpm)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                StrumFigure(picture: picture)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: picture.spoken(hand: hand)))
                    .accessibilityIdentifier("backing.strum.figure")
                Text(String(format: NSLocalizedString("≈ %lld ms per 6 strings", comment: "Strum"), Int64(hand.milliseconds)))
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(Color.muted)
                    .accessibilityIdentifier("backing.strum.ms")
                Spacer(minLength: 0)
            }
            StudioSegments(title: "Hand", selection: Binding(get: { hand }, set: { setStrumHand($0) }),
                           options: StrumHand.allCases.map { ($0, LocalizedStringKey($0.titleKey)) }, identifier: "backing.strum.hand")
        }
        .padding(.leading, 12)
        .disabled(session.recording || session.armed)
    }

    private func setStrumHand(_ hand: StrumHand) {
        let ids = scopeIDs, before = session.project.revision
        session.edit { song in try BackingEditor.update(ids, in: &song) { $0.strumHand = hand } }
        if session.project.revision != before { session.startListening(part.id) }
    }

    private var scopeIDs: [UUID] { partScope == 1 ? session.project.sections.map(\.id) : [part.id] }

    /// 60 · The session player's card (design §7) and the page's footer.
    private func playerCard(_ role: PlayerRole, wholeSong: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            PlayerCard(session: session, role: role, sectionIDs: wholeSong ? session.project.sections.map(\.id) : [part.id], wholeSong: wholeSong)
            PlayersFooter()
        }
        .padding(.bottom, 4)
    }

    private func setBass(_ style: BassStyle) {
        let ids = scopeIDs, before = session.project.revision
        Luz.Haptics.selection()
        session.edit { song in try BackingEditor.update(ids, in: &song) { $0.bass = style } }
        if session.project.revision != before { session.startListening(part.id) }
    }

    private func setTexture(_ texture: ChordTexture) {
        let ids = scopeIDs, before = session.project.revision
        Luz.Haptics.selection()
        session.edit { song in try BackingEditor.update(ids, in: &song) { $0.texture = texture == .sustain ? nil : texture } }
        if session.project.revision != before { session.startListening(part.id) }
    }
}

/// One part in the song table: chords, then the rhythm, bass and texture it plays.
private struct PartCard: View {
    @Bindable var session: Session
    let section: MusicDomain.Section
    let index: Int
    let open: (HintChip.BackingPage) -> Void

    private var backing: SectionBacking { section.backing ?? SectionBacking() }
    private var chords: String {
        let slots = BackingEditor.chordSlots(session.project, sectionID: section.id)
        return slots.isEmpty ? NSLocalizedString("No chords yet", comment: "Backing") : slots.prefix(8).map(\.chord.symbol).joined(separator: " ")
    }
    private var rhythm: String {
        backing.rhythm.flatMap(BeatPreset.preset).map { NSLocalizedString($0.title, comment: "Beat") } ?? NSLocalizedString("Your beat", comment: "Backing")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(SongFormStyle.color(for: section)).frame(width: 3, height: 16)
                Text(verbatim: section.name).font(.system(.subheadline, weight: .semibold))
                Text("\(section.length / barTicks) bars").font(.system(.caption2, design: .monospaced)).foregroundStyle(Color.muted)
                Spacer()
                ownPlayers
                ownFeel
                energyGlyph
            }
            Button { open(.chords) } label: {
                Text(verbatim: chords).font(.system(.footnote, design: .rounded, weight: .medium)).foregroundStyle(Color.studioText).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).padding(.horizontal, 8)
                    .background(Color.track(.harmony).opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }.buttonStyle(.plain).accessibilityIdentifier("backing.card.\(index).chords")
            HStack(spacing: 6) {
                pill(rhythm, symbol: "metronome", color: .drums, id: "backing.card.\(index).rhythm") { open(.rhythm) }
                pill(NSLocalizedString(backing.bass?.title ?? BassStyle.held.title, comment: "Bass style"), symbol: "waveform", color: .bass, id: "backing.card.\(index).bass") { open(.bass) }
                pill(NSLocalizedString(backing.resolvedTexture.title, comment: "Texture"), symbol: "pianokeys", color: .track(.harmony), id: "backing.card.\(index).texture") { open(.texture) }
            }
        }.padding(12).modifier(StudioSurface())
    }

    /// 60 · A part whose session players differ from the song's shows "own players"; a tap opens the drummer.
    @ViewBuilder private var ownPlayers: some View {
        if let players = backing.players, session.project.sections.contains(where: { $0.backing?.players != players }) {
            Button { open(.rhythm) } label: {
                Label { Text(PlayersText.key("own players")).lineLimit(1) } icon: { Image(systemName: "person.fill") }
                    .labelStyle(OwnPlayersLabelStyle(compact: backing.feel != nil))
                    .font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.studioText)
                    .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44).background(Color.mint.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(PlayersText.key("own players")))
            .accessibilityIdentifier("backing.card.\(index).players")
        }
    }

    /// 58 · Only a part with its own feel shows it; a tap selects the part (its feel row is on top).
    @ViewBuilder private var ownFeel: some View {
        if let feel = backing.feel {
            Button { open(.song) } label: {
                Label { Text(LocalizedStringKey(feel.titleKey)).lineLimit(1) } icon: { Image(systemName: "hand.raised") }
                    .font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.studioText)
                    .padding(.horizontal, 8).frame(minHeight: 44)
                    .background(Color.mint.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(String(format: NSLocalizedString("Own feel for “%@”", comment: "Feel"), section.name)))
            .accessibilityValue(Text(LocalizedStringKey(feel.titleKey)))
            .accessibilityIdentifier("backing.card.\(index).feel")
        }
    }

    private var energyGlyph: some View {
        Button {
            let next: SectionEnergy = switch backing.resolvedEnergy { case .calm: .normal; case .normal: .dense; case .dense: .calm }
            let id = section.id
            session.edit { song in try BackingEditor.update([id], in: &song) { $0.energy = next == .normal ? nil : next } }
        } label: { EnergyGlyph(energy: backing.resolvedEnergy) }
            .buttonStyle(.plain).accessibilityLabel(LocalizedStringKey(backing.resolvedEnergy.title)).accessibilityIdentifier("backing.card.\(index).energy")
    }

    private func pill(_ title: String, symbol: String, color: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(verbatim: title).lineLimit(1).minimumScaleFactor(0.85) } icon: { Image(systemName: symbol).foregroundStyle(color) }
                .font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.studioText)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 44)
                .background(color.opacity(0.12), in: Capsule())
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }
}

/// 60 · "own players": the symbol alone when the part's own feel already takes the room.
private struct OwnPlayersLabelStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            if !compact { configuration.title }
        }
    }
}

/// Calm, as written or dense, drawn as one to three bars.
struct EnergyGlyph: View {
    let energy: SectionEnergy
    /// Inside the Grid's parts band the glyph is drawn smaller (the band is the touch area).
    var compact = false
    var body: some View {
        let level = energy == .calm ? 1 : energy == .normal ? 2 : 3
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...3, id: \.self) { bar in
                RoundedRectangle(cornerRadius: 1).fill(bar <= level ? Color.mint : Color.outline.opacity(0.6)).frame(width: 4, height: CGFloat(4 + bar * 4))
            }
        }.frame(minWidth: compact ? 30 : 44, minHeight: compact ? 26 : 44).contentShape(Rectangle())
    }
}

/// A rhythm template row: name, style, tempo, feel, how busy it is and a kick/snare picture.
private struct RhythmRow: View {
    let preset: BeatPreset
    let selected: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        let draft = BeatDraft(preset)
        let perBar = draft.hitCount / max(1, draft.bars)
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(preset.title)).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText)
                    HStack(spacing: 6) {
                        Text(LocalizedStringKey(preset.genre.title))
                        Text(verbatim: "· \(preset.bpm) BPM")
                        if preset.swing > 0.52 { Text("· Swing") }
                        Text(verbatim: "· " + String(repeating: "●", count: perBar < 10 ? 1 : perBar <= 20 ? 2 : 3) + String(repeating: "○", count: perBar < 10 ? 2 : perBar <= 20 ? 1 : 0))
                    }.font(.caption2).foregroundStyle(Color.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                StepPicture(draft: draft).frame(width: 96, height: 26)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Color.mint : Color.outline)
            }.padding(10).background(selected ? Color.lifted : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }.buttonStyle(.plain).disabled(busy).accessibilityIdentifier("backing.rhythm.\(preset.id)").accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Kick (low) and snare or clap (high) of the first bar on 16 steps.
private struct StepPicture: View {
    let draft: BeatDraft
    var body: some View {
        Canvas { context, size in
            let step = size.width / 16
            for index in 0..<16 {
                let x = CGFloat(index) * step
                if index % 4 == 0 { context.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(Color.outline.opacity(0.5))) }
                if draft.hit(pad: 0, step: index).isOn { context.fill(Path(roundedRect: CGRect(x: x + 1, y: size.height - 9, width: step - 2, height: 8), cornerRadius: 1.5), with: .color(.drums)) }
                if draft.hit(pad: 1, step: index).isOn || draft.hit(pad: 4, step: index).isOn || draft.hit(pad: 5, step: index).isOn {
                    context.fill(Path(roundedRect: CGRect(x: x + 1, y: 1, width: step - 2, height: 8), cornerRadius: 1.5), with: .color(Color.mint))
                }
            }
        }.accessibilityHidden(true)
    }
}

/// A bass style or texture row with a picture of its one-bar figure.
private struct TemplateRow: View {
    let title: String
    let summary: String
    let selected: Bool
    let identifier: String
    let figure: [CGRect]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(title)).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText)
                    Text(LocalizedStringKey(summary)).font(.caption2).foregroundStyle(Color.muted).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 6)
                Canvas { context, size in
                    for rect in figure {
                        context.fill(Path(roundedRect: CGRect(x: rect.minX * size.width, y: rect.minY * size.height, width: max(2, rect.width * size.width - 1), height: max(2, rect.height * size.height)), cornerRadius: 1.5),
                                     with: .color(selected ? Color.mint : Color.studioText.opacity(0.55)))
                    }
                }.frame(width: 96, height: 28).accessibilityHidden(true)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Color.mint : Color.outline)
            }.padding(10).background(selected ? Color.lifted : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }.buttonStyle(.plain).accessibilityIdentifier(identifier).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Pictures of the one-bar figures, rendered from the same notes the song plays.
enum BackingPreview {
    static func texture(_ texture: ChordTexture, energy: SectionEnergy) -> [CGRect] {
        var project = Project(name: "Preview", bars: 1)
        project.patterns[0].chords = [ChordEvent(tick: 0, chord: Chord(root: 0))]
        project.sections[0].backing = SectionBacking(texture: texture == .sustain ? nil : texture, energy: energy == .normal ? nil : energy).stored
        return rects(Compiler.notes(project).filter { $0.track == 0 })
    }

    static func bass(_ style: BassStyle, energy: SectionEnergy) -> [CGRect] {
        var project = Project(name: "Preview", bars: 1)
        project.tracks.append(Track(role: .bass))
        project.patterns[0].chords = [ChordEvent(tick: 0, chord: Chord(root: 0))]
        project.sections[0].backing = SectionBacking(bass: style, energy: energy == .normal ? nil : energy)
        return rects(Compiler.notes(project).filter { $0.track == 2 })
    }

    private static func rects(_ notes: [CompiledNote]) -> [CGRect] {
        guard let low = notes.map(\.pitch).min(), let high = notes.map(\.pitch).max() else { return [] }
        let span = CGFloat(max(12, high - low + 1))
        return notes.map { note in
            CGRect(x: CGFloat(note.tick) / CGFloat(barTicks), y: 1 - CGFloat(note.pitch - low + 1) / span,
                   width: CGFloat(note.duration) / CGFloat(barTicks), height: 1 / span)
        }
    }
}

/// 58 · The strokes of one bar of strum, from the notes the song would play: each dot a string,
/// slanted by how long the hand takes at the song's tempo, brighter for a harder hit.
struct StrumPicture {
    struct Dot { var x: CGFloat; var y: CGFloat; var strength: CGFloat }
    struct Stroke { var x: CGFloat; var down: Bool }
    var dots: [Dot] = []
    var strokes: [Stroke] = []

    /// Slant drawn this many times wider than the real spread, so the hand's speed shows.
    static let slant: CGFloat = 3

    static func make(hand: StrumHand, feel: FeelLevel, energy: SectionEnergy, bpm: Double) -> StrumPicture {
        var project = Project(name: "Preview", bars: 1)
        project.bpm = min(240, max(40, bpm))
        project.patterns[0].chords = [ChordEvent(tick: 0, chord: Chord(root: 4))]
        project.sections[0].backing = SectionBacking(texture: .strum, energy: energy == .normal ? nil : energy, feel: feel, strumHand: hand).stored
        let notes = Compiler.notes(project).filter { $0.track == 0 }
        let pitches = Array(Set(notes.map(\.pitch))).sorted()
        let step = barTicks / 16
        var picture = StrumPicture()
        for start in Array(Set(notes.map { $0.tick / step })).sorted() {
            let stroke = notes.filter { $0.tick / step == start }.sorted { $0.tick < $1.tick }
            guard let first = stroke.first else { continue }
            let x = CGFloat(start) / 16
            picture.strokes.append(Stroke(x: x, down: first.pitch == stroke.map(\.pitch).min()))
            for note in stroke {
                let rank = CGFloat(pitches.firstIndex(of: note.pitch) ?? 0) / CGFloat(max(1, pitches.count - 1))
                let lean = CGFloat(note.tick - start * step) / CGFloat(step) / 16 * slant
                picture.dots.append(Dot(x: x + lean, y: 1 - rank, strength: CGFloat(note.velocity) / 127))
            }
        }
        return picture
    }

    /// "Strum: down, down, up, up, down, up. Normal hand, about 32 ms."
    func spoken(hand: StrumHand) -> String {
        let directions = strokes.map { NSLocalizedString($0.down ? "down" : "up", comment: "Strum") }.joined(separator: ", ")
        let handKey = switch hand { case .tight: "Tight hand, about %lld ms"; case .normal: "Normal hand, about %lld ms"; case .lazy: "Lazy hand, about %lld ms" }
        return String(format: NSLocalizedString("Strum: %@", comment: "Strum"), directions) + ". " + String(format: NSLocalizedString(handKey, comment: "Strum"), Int64(hand.milliseconds)) + "."
    }
}

/// 96×28 picture of the strokes with ↓ ↑ above them (decorative; the row speaks for it).
struct StrumFigure: View {
    let picture: StrumPicture

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(picture.strokes.enumerated()), id: \.offset) { _, stroke in
                    Text(verbatim: stroke.down ? "↓" : "↑").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.muted)
                        .offset(x: stroke.x * 96)
                }
            }.frame(width: 96, height: 14, alignment: .topLeading)
            Canvas { context, size in
                for dot in picture.dots {
                    let rect = CGRect(x: dot.x * (size.width - 4), y: 2 + dot.y * (size.height - 4) - 1.6, width: 3.2, height: 3.2)
                    context.fill(Path(ellipseIn: rect), with: .color(Color.mint.opacity(0.3 + 0.7 * Double(dot.strength))))
                }
            }.frame(width: 96, height: 28)
        }
    }
}

/// 56 · ½, 1, 2 or 4 bars for a chord in one tap (instead of counting sixteenths).
struct ChordLengthChips: View {
    @Binding var duration: Int
    let limit: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach([(barTicks / 2, "½ bar"), (barTicks, "1 bar"), (2 * barTicks, "2 bars"), (4 * barTicks, "4 bars")], id: \.0) { ticks, title in
                let on = duration == ticks
                Button { duration = min(ticks, limit) } label: {
                    Text(LocalizedStringKey(title)).font(.system(.caption, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? Color.ink : Color.studioText)
                        .background(on ? Color.mint : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                }.buttonStyle(.plain).disabled(ticks > limit && ticks != barTicks / 2).opacity(ticks > limit ? 0.4 : 1)
                    .accessibilityIdentifier("chord.length.\(ticks / (barTicks / 2))")
            }
        }
    }
}
