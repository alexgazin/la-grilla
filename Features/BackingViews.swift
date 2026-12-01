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
                    StudioSegments(title: "Page", selection: $page, options: [(.song, "Song"), (.chords, "Chords"), (.rhythm, "Rhythm"), (.bass, "Bass"), (.texture, "Texture")], identifier: "backing.page")
                    pageContent
                }.padding(16)
            }
            .navigationTitle("Backing").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(!session.history.canUndo).accessibilityLabel("Undo").accessibilityIdentifier("backing.undo")
                }
                ToolbarItem(placement: .topBarTrailing) { listenButton }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { session.sheet = nil }.accessibilityIdentifier("backing.done") }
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
        .onChange(of: session.section.id) { _, _ in cursor = firstEmptyBeat; session.backingBars = nil; if rhythmScope == 1 { rhythmScope = 0 } }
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

    private var listenButton: some View {
        Button {
            if session.audio.playing { session.togglePlay() }
            else { session.select(part); session.setLoop(bars: max(1, part.length / barTicks), enabled: true); session.togglePlay() }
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
                        Text("Compose with AI").font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText)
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
            ForEach(Array(session.project.sections.enumerated()), id: \.element.id) { index, section in
                PartCard(session: session, section: section, index: index, open: { page in session.select(section); self.page = page })
            }
            Text("Tap a part's choice to change it. Texture and bass follow every chord change.").font(.caption).foregroundStyle(Color.muted)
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
            ForEach(BassStyle.allCases) { style in
                TemplateRow(title: style.title, summary: style.summary, selected: (backing.bass ?? .held) == style, identifier: "backing.bass.\(style.rawValue)",
                            figure: BackingPreview.bass(style, energy: backing.resolvedEnergy)) { setBass(style) }
            }
        }
    }

    private var texturePage: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioSegments(title: "Where", selection: $partScope, options: [(0, "This part"), (1, "Whole song")], identifier: "backing.part-scope")
            ForEach(ChordTexture.allCases) { texture in
                TemplateRow(title: texture.title, summary: texture.summary, selected: backing.resolvedTexture == texture, identifier: "backing.texture.\(texture.rawValue)",
                            figure: BackingPreview.texture(texture, energy: backing.resolvedEnergy)) { setTexture(texture) }
            }
        }
    }

    private var scopeIDs: [UUID] { partScope == 1 ? session.project.sections.map(\.id) : [part.id] }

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
