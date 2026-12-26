import AVFoundation
import MusicDomain
import SwiftUI
import UIKit

/// Beat machine · A groovebox inside the song: pick a genre and a ready beat, change
/// the kit and the 808, tap steps and pads, hear it with the song's chords, then put
/// it into a section or the whole song in one Undo.
struct BeatMachineView: View {
    @Bindable var session: Session
    @State private var genre: BeatPreset.Genre = .trap
    @State private var draft = BeatDraft(BeatPreset.library[0])
    @State private var selectedPad = 0
    @State private var page = 0
    @State private var bassStep: Int?
    /// U29: a held preset card plays its beat; its release is not a tap.
    @State private var heldPreset = false
    @State private var wholeSong = false
    @State private var useTempo = true
    @State private var muteChordBass = true
    @State private var kits: [FactoryDrumKit: [(pad: Int, asset: SampleAsset, data: Data)]] = [:]
    @State private var basses: [FactorySynth: (asset: SampleAsset, data: Data)] = [:]
    /// The musician's own sound for the 808 line (one note from a file, played on every key).
    @State private var ownBass: (asset: SampleAsset, data: Data)?
    @State private var useOwnBass = false
    @State private var importingBass = false
    @State private var preparingBass = false
    @State private var player: AVAudioPlayer?
    @State private var flash: Int?
    @State private var error: String?
    @State private var applying = false
    @State private var varySeed: UInt64 = 1
    /// 59: Recorded (0) or Synth (1) kits. The recorded kit itself is `draft.recordedKit` (group C):
    /// a catalog id played over the beat's built-in kit, which the pads keep as the fallback.
    @State private var kitSource = 1
    @State private var showMoreKits = false
    /// 85: the swing was chosen here by hand, not brought by a ready beat.
    @State private var choseSwing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    display
                    genres
                    presets
                    padGrid
                    sequencer
                    bassLane
                    kitPicker
                    soundPicker
                    applyPanel
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .background(Color.ink)
            .navigationTitle("Beat machine").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton(id: "beat.close") { close() }
                }
            }
            // 59: "More…" opens the kit browser inside this navigation.
            .navigationDestination(isPresented: $showMoreKits) {
                if let drums = drumTrack { InstrumentBrowser(session: session, mode: .kits(drums.id), onFinish: { showMoreKits = false }) }
            }
        }
        .tint(.mint)
        .onAppear {
            if let id = session.beatMachinePreset, let preset = BeatPreset.preset(id) { genre = preset.genre; draft = BeatDraft(preset); wholeSong = true }
            session.beatMachinePreset = nil
            // 59: a drum track that plays a recorded kit opens on it.
            if let kit = KitPads.kit(of: drumTrack), recordedKits.contains(where: { entry in entry.id == kit.id }) { draft.recordedKit = kit.id }
            if !recordedKits.isEmpty, draft.recordedKit != nil { kitSource = 0 }
        }
        .task(id: draft.kit) { await loadKit(draft.kit) }
        .task(id: draft.recordedKit) { await loadRecordedKit() }
        .task(id: draft.bass) { if let bass = draft.bass { await loadBass(bass) } }
        .onChange(of: draft) { _, _ in if session.harmonyPreview { play() } }
        .onChange(of: choseSwing) { _, chosen in if chosen, session.harmonyPreview { play() } }
        .onDisappear { session.endHarmonyPreview(); player?.stop() }
    }

    // MARK: Display

    private var preset: BeatPreset? { BeatPreset.preset(draft.presetID) }

    private var display: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(preset?.title ?? "Your beat")).font(.title2.weight(.bold)).foregroundStyle(.white)
                        .accessibilityIdentifier("beat.title")
                    Text(verbatim: "\(NSLocalizedString(preset?.genre.title ?? genre.title, comment: "Genre")) · \(draft.kit.title)")
                        .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: "\(draft.bpm)").font(.system(.largeTitle, design: .monospaced, weight: .bold)).foregroundStyle(.white)
                        .contentTransition(.numericText()).accessibilityIdentifier("beat.bpm")
                    Text("BPM").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.7))
                }
            }
            BeatLights(session: session, steps: draft.steps, start: session.section.start, active: session.harmonyPreview)
                .frame(height: 10)
            HStack(spacing: 8) {
                stepper(symbol: "minus") { draft.bpm = max(60, draft.bpm - 1) }.accessibilityLabel("Slower").accessibilityIdentifier("beat.tempo.down")
                stepper(symbol: "plus") { draft.bpm = min(200, draft.bpm + 1) }.accessibilityLabel("Faster").accessibilityIdentifier("beat.tempo.up")
                Spacer(minLength: 4)
                Menu {
                    ForEach([50, 54, 58, 62, 66], id: \.self) { value in
                        Button { choseSwing = true; draft.swing = Double(value) / 100 } label: {
                            let text = value == 50 ? NSLocalizedString("Straight", comment: "Swing") : "\(value)%"
                            if Int((heardSwing * 100).rounded()) == value { Label(text, systemImage: "checkmark") } else { Text(verbatim: text) }
                        }
                    }
                } label: { chip(symbol: "metronome", text: Text(verbatim: swingText)) }
                    .accessibilityLabel("Swing").accessibilityValue(Text(verbatim: swingText)).accessibilityIdentifier("beat.swing")
                Button { withAnimation(Luz.Motion.snap) { draft.setBars(draft.bars == 1 ? 2 : 1); page = 0 } } label: {
                    chip(symbol: "square.split.2x1", text: Text("\(draft.bars) bars"))
                }.buttonStyle(.plain).accessibilityIdentifier("beat.bars")
            }
        }
        .padding(16)
        .background {
            GenreBackdrop(genre: preset?.genre ?? genre)
                .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.card + 4, style: .continuous))
        }
        .animation(reduceMotion ? nil : Luz.Motion.morph, value: draft.presetID)
    }

    /// 85: a song with a swing of its own (`DrumTouch.swing`) plays every beat with it, until another one is chosen here.
    private var heardSwing: Double { choseSwing ? draft.swing : session.project.drumTouch?.swing ?? draft.swing }

    private var swingText: String {
        heardSwing <= 0.5 ? NSLocalizedString("Straight", comment: "Swing") : "\(Int((heardSwing * 100).rounded()))%"
    }

    private func stepper(symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.headline).frame(width: 44, height: 36)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).foregroundStyle(.white)
        }.buttonStyle(.plain)
    }

    private func chip(symbol: String, text: Text) -> some View {
        Label { text } icon: { Image(systemName: symbol) }.font(.caption.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 10).frame(minHeight: 36)
            .background(.white.opacity(0.16), in: Capsule())
    }

    // MARK: Genres and presets

    private var genres: some View {
        VStack(alignment: .leading, spacing: 8) {
            header("Genres")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(BeatPreset.Genre.allCases) { item in
                        Button { withAnimation(Luz.Motion.snap) { genre = item } } label: { GenreArt(genre: item, selected: genre == item) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(LocalizedStringKey(item.title))
                            .accessibilityAddTraits(genre == item ? .isSelected : [])
                            .accessibilityIdentifier("beat.genre.\(item.rawValue)")
                    }
                }.padding(.vertical, 2)
            }
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 8) {
            header("Ready beats")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(BeatPreset.presets(genre)) { item in
                        Button { if heldPreset { heldPreset = false } else { choose(item) } } label: { PresetCard(preset: item, selected: draft.presetID == item.id) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(draft.presetID == item.id ? .isSelected : [])
                            .accessibilityIdentifier("beat.preset.\(item.id)")
                            .holdToPreview(suppressTap: $heldPreset, start: {
                                guard let beat = try? HoldPreview.beat(preset: item, root: session.project.keyRoot, minor: session.project.minor),
                                      let library = try? session.paletteLibrary(beat.kit) else { return false }
                                return session.holdPreview(beat.project, range: HoldPreview.range(beat.project), samples: library)
                            }, stop: { session.endHarmonyPreview() })
                    }
                }.padding(.vertical, 2)
            }
        }
    }

    private func choose(_ item: BeatPreset) {
        withAnimation(reduceMotion ? nil : Luz.Motion.morph) { draft = BeatDraft(item); choseSwing = false; page = 0; bassStep = nil }
        // 59: rock, funk, jazz, pop, R&B and acoustic beats switch to their recorded kit by themselves.
        // (BeatDraft takes the beat's recorded kit itself, off under UI tests; the segment follows.)
        if !recordedKits.isEmpty { kitSource = draft.recordedKit == nil ? 1 : 0 }
        Luz.Haptics.selection()
    }

    // MARK: Pads

    private var padGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            header("Pads")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(Self.padOrder, id: \.self) { pad in
                    Button { tapPad(pad) } label: {
                        BeatPad(pad: pad, selected: selectedPad == pad, used: draft.grid[pad] != nil, flashing: flash == pad,
                                session: session, draft: draft, active: session.harmonyPreview, name: KitPads.name(pad, labels: kitLabels))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: KitPads.name(pad, labels: kitLabels)))
                    .accessibilityAddTraits(selectedPad == pad ? .isSelected : [])
                    // 66 · J: VoiceOver users play the pads directly, without speech over the hits.
                    .accessibilityDirectTouch(options: .silentOnTouch)
                    .accessibilityIdentifier("beat.pad.\(pad)")
                }
            }
        }
    }

    /// Kick, snare, clap, hats first — the order beats are built in.
    static let padOrder = [0, 1, 4, 5, 2, 3, 9, 10, 6, 7, 8, 15, 11, 12, 13, 14]

    private func tapPad(_ pad: Int) {
        selectedPad = pad
        flash = pad
        Luz.Haptics.hit(velocity: 110)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            if flash == pad { flash = nil }
        }
        let kit = draft.kit
        Task { @MainActor in
            guard session.ensureAudio(), let wave = try? await Task.detached(operation: { try kit.oneShotWAV(pad: pad) }).value,
                  let audio = try? AVAudioPlayer(data: wave) else { return }
            player?.stop(); player = audio; audio.play()
        }
    }

    // MARK: Step sequencer

    private var lanes: [Int] {
        let used = Set(draft.activePads).union([selectedPad])
        return Self.padOrder.filter(used.contains)
    }

    private var sequencer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                header("Steps")
                Spacer()
                if draft.bars == 2 {
                    StudioSegments(title: "Bar", selection: $page, options: [(0, "Bar 1"), (1, "Bar 2")], identifier: "beat.page").frame(width: 170)
                }
            }
            VStack(spacing: 6) {
                ForEach(lanes, id: \.self) { pad in stepRow(pad) }
            }
            HStack(spacing: 8) {
                Button { varySeed &+= 1; withAnimation(reduceMotion ? nil : Luz.Motion.snap) { draft.vary(seed: varySeed) } } label: {
                    Label("Variation", systemImage: "dice").frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(StudioActionStyle(color: .drums, prominent: false)).accessibilityIdentifier("beat.vary")
                Button { withAnimation(reduceMotion ? nil : Luz.Motion.snap) { draft.clear(); bassStep = nil } } label: {
                    Label("Clear", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 40)
                }.buttonStyle(StudioActionStyle(color: .record, prominent: false)).accessibilityIdentifier("beat.clear")
            }
            Text("Tap a step to add a hit, touch and hold for accent, ghost or a roll.").font(.caption).foregroundStyle(Color.muted)
        }
    }

    private func stepRow(_ pad: Int) -> some View {
        HStack(spacing: 6) {
            Button { tapPad(pad) } label: {
                HStack(spacing: 5) {
                    Circle().fill(BeatPad.color(pad)).frame(width: 8, height: 8)
                    Text(verbatim: KitPads.name(pad, labels: kitLabels)).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(selectedPad == pad ? Color.studioText : Color.muted)
                }.frame(width: 62, alignment: .leading)
            }.buttonStyle(.plain)
            HStack(spacing: 3) {
                ForEach(0..<16, id: \.self) { index in
                    let step = page * 16 + index
                    Button { withAnimation(reduceMotion ? nil : .snappy(duration: 0.15)) { draft.toggle(pad: pad, step: step) }; Luz.Haptics.selection() } label: {
                        StepCell(hit: draft.hit(pad: pad, step: step), color: BeatPad.color(pad), downbeat: index % 4 == 0)
                    }
                    .buttonStyle(StudioQuietButtonStyle(radius: 4, plate: false))
                    .contextMenu { stepMenu(pad: pad, step: step) }
                    // 66 · J: "Kick, step 3"; the touch-and-hold levels are VoiceOver actions too.
                    .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("%@, step %lld", comment: "Step"), KitPads.name(pad, labels: kitLabels), step + 1)))
                    .accessibilityValue(LocalizedStringKey(Self.hitName(draft.hit(pad: pad, step: step))))
                    .accessibilityActions { stepMenu(pad: pad, step: step) }
                    .accessibilityIdentifier("beat.step.\(pad).\(step)")
                }
            }
            .overlay { StepPlayhead(session: session, steps: draft.steps, page: page, start: session.section.start, active: session.harmonyPreview) }
        }
    }

    static func hitName(_ hit: StepHit) -> String {
        switch hit {
        case .off: "Off"
        case .ghost: "Ghost"
        case .normal: "Hit"
        case .accent: "Accent"
        case .roll: "Roll"
        }
    }

    @ViewBuilder private func stepMenu(pad: Int, step: Int) -> some View {
        Button("Accent", systemImage: "exclamationmark") { draft.set(pad: pad, step: step, .accent) }
        Button("Hit", systemImage: "circle.fill") { draft.set(pad: pad, step: step, .normal) }
        Button("Ghost", systemImage: "circle.dotted") { draft.set(pad: pad, step: step, .ghost) }
        Button("Roll ×2", systemImage: "2.circle") { draft.set(pad: pad, step: step, .roll(2)) }
        Button("Roll ×3", systemImage: "3.circle") { draft.set(pad: pad, step: step, .roll(3)) }
        Button("Roll ×4", systemImage: "4.circle") { draft.set(pad: pad, step: step, .roll(4)) }
        Button("Off", systemImage: "xmark", role: .destructive) { draft.set(pad: pad, step: step, .off) }
    }

    // MARK: 808 lane

    private var bassLane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                header("808 and bass")
                Spacer()
                if let step = bassStep, let note = draft.bassNotes.first(where: { $0.step == step }) {
                    Text(verbatim: noteName(note.semitones)).font(.caption.monospaced().weight(.bold)).foregroundStyle(Color.bass)
                        .accessibilityIdentifier("beat.bass.note")
                }
            }
            HStack(spacing: 3) {
                ForEach(0..<16, id: \.self) { index in
                    let step = page * 16 + index
                    Button { tapBass(step) } label: {
                        BassCell(note: draft.bassNote(at: step), step: step, selected: bassStep != nil && draft.bassNote(at: step)?.step == bassStep,
                                 downbeat: index % 4 == 0, label: draft.bassNotes.first { $0.step == step }.map { noteName($0.semitones) })
                    }
                    .buttonStyle(StudioQuietButtonStyle(radius: 4, plate: false))
                    .accessibilityLabel(Text(verbatim: "808 \(step + 1)"))
                    .accessibilityValue(Text(verbatim: draft.bassNote(at: step).map { noteName($0.semitones) } ?? NSLocalizedString("Off", comment: "Step")))
                    .accessibilityIdentifier("beat.bass.\(step)")
                }
            }.padding(.leading, 68)
            if let step = bassStep, draft.bassNotes.contains(where: { $0.step == step }) {
                HStack(spacing: 8) {
                    bassKey("chevron.down", "Lower") { draft.transposeBass(step: step, by: -1) }.accessibilityIdentifier("beat.bass.down")
                    bassKey("chevron.up", "Higher") { draft.transposeBass(step: step, by: 1) }.accessibilityIdentifier("beat.bass.up")
                    bassKey("arrow.down.to.line", "Octave down") { draft.transposeBass(step: step, by: -12) }
                    bassKey("arrow.up.to.line", "Octave up") { draft.transposeBass(step: step, by: 12) }
                    Spacer()
                    let sliding = draft.bassNotes.first(where: { $0.step == step })?.slide == true
                    Button { draft.toggleSlide(step: step); Luz.Haptics.selection() } label: {
                        Image(systemName: "arrow.up.right").font(.subheadline.weight(.semibold)).frame(width: 40, height: 36)
                    }
                    .buttonStyle(StudioActionStyle(color: .bass, prominent: sliding))
                    .accessibilityLabel("Slide into the next note").accessibilityAddTraits(sliding ? .isSelected : [])
                    .accessibilityIdentifier("beat.bass.slide")
                    bassKey("minus", "Shorter") { if let note = draft.bassNotes.first(where: { $0.step == step }) { draft.setBassLength(step: step, note.length - 1) } }
                    bassKey("plus", "Longer") { if let note = draft.bassNotes.first(where: { $0.step == step }) { draft.setBassLength(step: step, note.length + 1) } }
                }
            }
            Text("Notes follow the song's key. Tap a step for a note, tap it again to pick its pitch, length and a slide into the next note.").font(.caption).foregroundStyle(Color.muted)
        }
    }

    private func tapBass(_ step: Int) {
        Luz.Haptics.selection()
        if let note = draft.bassNote(at: step), bassStep != note.step { bassStep = note.step; return }
        withAnimation(.snappy(duration: 0.15)) {
            draft.toggleBass(step: step)
            bassStep = draft.bassNotes.first { $0.step == step }?.step
        }
    }

    private func noteName(_ semitones: Int) -> String {
        let pitch = BeatDraft.bassRoot(keyRoot: session.project.keyRoot) + BeatDraft.fitted(semitones, writtenMinor: draft.minor, songMinor: session.project.minor)
        return MusicalNotation.pitchClassName(pitch % 12, keyRoot: session.project.keyRoot, minor: session.project.minor) + String(pitch / 12 - 1)
    }

    private func bassKey(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.subheadline.weight(.semibold)).frame(width: 40, height: 36) }
            .buttonStyle(StudioActionStyle(color: .bass, prominent: false)).accessibilityLabel(label)
    }

    // MARK: Sounds

    private var kitPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            header("Drum kit")
            // 59: recorded kits sit next to the synths, one row either way.
            if !recordedKits.isEmpty {
                StudioSegments(title: "Drum kit", selection: $kitSource, options: [(0, "Recorded"), (1, "Synth")], identifier: "beat.kits")
            }
            if kitSource == 0 && !recordedKits.isEmpty { recordedRow } else { synthRow }
            kitNotice
        }
    }

    private var synthRow: some View {
            // 55: the row follows the kit a ready beat chose, so the choice is always in view.
            ScrollViewReader { row in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(FactoryDrumKit.allCases, id: \.self) { kit in
                        let chosen = draft.recordedKit == nil && kit == draft.kit
                        Button { draft.recordedKit = nil; draft.kit = kit; tapPad(selectedPad) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Image(systemName: chosen ? "checkmark.circle.fill" : "square.grid.2x2.fill")
                                    .foregroundStyle(chosen ? Color.mint : Color.drums)
                                Text(verbatim: kit.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                                Text(LocalizedStringKey(kit.brief)).font(.caption2).foregroundStyle(Color.muted).lineLimit(2)
                            }
                            .padding(10).frame(width: 150, height: 96, alignment: .topLeading)
                            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(chosen ? Color.mint : Color.outline, lineWidth: chosen ? 2 : 0.75) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .accessibilityIdentifier("beat.kit.\(kit.rawValue)")
                        .id(kit)
                    }
                }.padding(.vertical, 2)
            }
            .onChange(of: draft.kit, initial: true) { _, kit in
                withAnimation(reduceMotion ? nil : Luz.Motion.snap) { row.scrollTo(kit, anchor: .center) }
            }
            }
    }

    // MARK: 59 · Recorded kits

    private var drumTrack: Track? { session.project.tracks.first { track in track.role == .drums } }

    /// Recorded kits and percussion this iPhone can play now or a pack can bring.
    private var recordedKits: [InstrumentEntry] {
        InstrumentCatalog.all.filter { entry in entry.isKit && (entry.core == nil ? entry.full != nil : StudioInstruments.isPlayable(entry)) }
    }

    private var kitLabels: [Int: String] { KitPads.labels(of: InstrumentCatalog.entry(draft.recordedKit)) }

    private var recordedRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(recordedKits) { entry in recordedCard(entry) }
                if drumTrack != nil {
                    Button { showMoreKits = true } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(systemName: "ellipsis.circle").foregroundStyle(Color.drums)
                            Text("More…").font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                        }
                        .padding(10).frame(width: 110, height: 112, alignment: .topLeading)
                        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline, lineWidth: 0.75) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("beat.kit.more")
                }
            }.padding(.vertical, 2)
        }
    }

    /// 150 × 112: cover, check, name, "Brushes · 4 layers · jazz" and the tier line (§2.1).
    private func recordedCard(_ entry: InstrumentEntry) -> some View {
        let selected = draft.recordedKit == entry.id
        return Button { chooseRecorded(entry) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    ArtCover(asset: BrowserItem.catalog(entry.id).artwork, symbol: "square.grid.2x2.fill", width: 32, height: 32, corner: 8)
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint) }
                }
                Text(verbatim: InstrumentNames.title(entry)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(1)
                Text(verbatim: kitDescription(entry)).font(.caption2).foregroundStyle(Color.muted).lineLimit(1)
                Text(verbatim: TierBadge.text(InstrumentLibrary.shared.badge(entry))).font(.caption2).foregroundStyle(Color.muted).lineLimit(1)
            }
            .padding(10).frame(width: 150, height: 112, alignment: .topLeading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(selected ? Color.mint : Color.outline, lineWidth: selected ? 2 : 0.75) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("beat.kit.\(entry.id)")
        .overlay(alignment: .topLeading) { TestProbe(identifier: "beat.kit.\(entry.id).tier", text: TierBadge.text(InstrumentLibrary.shared.badge(entry))) }
    }

    private func kitDescription(_ entry: InstrumentEntry) -> String {
        let layers = entry.core?.layers ?? entry.full?.layers ?? 1
        let genre = entry.genres.first.map { genre in NSLocalizedString(genre.title, comment: "Genre").lowercased() } ?? ""
        return String.localizedStringWithFormat(NSLocalizedString("%@ · %lld layers · %@", comment: "Recorded kit"),
                                                NSLocalizedString(entry.family.titleKey, comment: "Instrument family"), Int64(layers), genre)
    }

    /// The recorded kit plays over its genre's built-in kit, which the pads keep as the fallback.
    private func chooseRecorded(_ entry: InstrumentEntry) {
        draft.recordedKit = entry.id
        if let fallback = FactoryDrumKit(rawValue: entry.fallback) { draft.kit = fallback }
        if let clip = StudioInstruments.preview(entry.id), session.ensureAudio(), let audio = try? AVAudioPlayer(contentsOf: clip) {
            player?.stop(); player = audio; audio.play()
        } else { tapPad(selectedPad) }
        Luz.Haptics.selection()
    }

    /// A pack-only kit without its pack: the beat plays the built-in kit until it is downloaded.
    @ViewBuilder private var kitNotice: some View {
        if let entry = InstrumentCatalog.entry(draft.recordedKit), entry.core == nil, let full = entry.full,
           InstrumentLibrary.shared.state(full.packID)?.isPlayable != true {
            let bytes = InstrumentLibrary.shared.downloadBytes(full.packID) ?? full.installBytes
            let text = String(format: NSLocalizedString("Until the pack is downloaded, the beat plays the %@ kit.", comment: "Kit notice"), InstrumentNames.fallback(entry))
            let download = String(format: NSLocalizedString("Download · %@", comment: "Kit notice"), InstrumentNames.bytes(bytes))
            LuzNotice(kind: .info, symbol: "arrow.down.circle", text: LocalizedStringKey(text),
                      actions: [(LocalizedStringKey(download), { InstrumentLibrary.shared.download([full.packID]) })])
                .accessibilityIdentifier("beat.kit.notice")
        }
    }

    private var soundPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            header("Bass sound")
            ScrollViewReader { row in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    soundChip(nil).id("none")
                    ownSoundChip
                    ForEach(FactorySynth.basses) { synth in soundChip(synth).id(synth.rawValue) }
                }.padding(.vertical, 2)
            }
            .onChange(of: draft.bass, initial: true) { _, bass in
                guard !useOwnBass else { return }
                withAnimation(reduceMotion ? nil : Luz.Motion.snap) { row.scrollTo(bass?.rawValue ?? "none", anchor: .center) }
            }
            }
        }
    }

    /// "My sound": one note from a file becomes the 808, on every key, in the key of the song.
    private var ownSoundChip: some View {
        Button {
            if ownBass == nil { importingBass = true } else {
                useOwnBass = true
                if draft.bass == nil { draft.bass = FactorySynth.basses.first }
                if session.harmonyPreview { play() }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: preparingBass ? "hourglass" : "waveform.badge.plus").foregroundStyle(useOwnBass ? Color.mint : Color.bass)
                Text(verbatim: ownBass?.asset.name ?? NSLocalizedString("My sound", comment: "Beat machine")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(1)
                Text(LocalizedStringKey(ownBass == nil ? "Import one note; it plays the bass line." : "Your sound plays the bass line.")).font(.caption2).foregroundStyle(Color.muted).lineLimit(2)
            }
            .padding(10).frame(width: 150, height: 96, alignment: .topLeading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(useOwnBass ? Color.mint : Color.outline, lineWidth: useOwnBass ? 2 : 0.75) }
        }
        .buttonStyle(.plain)
        .disabled(preparingBass)
        .accessibilityAddTraits(useOwnBass ? .isSelected : [])
        .accessibilityIdentifier("beat.sound.own")
        .contextMenu { if ownBass != nil { Button("Choose another sound…", systemImage: "square.and.arrow.down") { importingBass = true } } }
        .fileImporter(isPresented: $importingBass, allowedContentTypes: [.audio, .movie]) { result in
            guard case let .success(url) = result else { return }
            preparingBass = true
            Task { @MainActor in
                defer { preparingBass = false }
                do {
                    let sound = try await SoundFileReader.instrument(url, name: url.deletingPathExtension().lastPathComponent)
                    ownBass = (sound.asset, sound.data)
                    useOwnBass = true
                    if draft.bass == nil { draft.bass = FactorySynth.basses.first }
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
        }
    }

    private func soundChip(_ synth: FactorySynth?) -> some View {
        let selected = draft.bass == synth && !useOwnBass
        return Button {
            useOwnBass = false
            draft.bass = synth
            if let synth { audition(synth) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: synth == nil ? "speaker.slash" : "waveform").foregroundStyle(selected ? Color.mint : Color.bass)
                Text(LocalizedStringKey(synth?.title ?? "No bass")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(1)
                Text(LocalizedStringKey(synth?.brief ?? "Drums only; the song's bass stays.")).font(.caption2).foregroundStyle(Color.muted).lineLimit(2)
            }
            .padding(10).frame(width: 150, height: 96, alignment: .topLeading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(selected ? Color.mint : Color.outline, lineWidth: selected ? 2 : 0.75) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("beat.sound.\(synth?.rawValue ?? "none")")
    }

    private func audition(_ synth: FactorySynth) {
        Task { @MainActor in
            guard session.ensureAudio(), let wave = try? await Task.detached(operation: { try synth.previewWAV() }).value,
                  let audio = try? AVAudioPlayer(data: wave) else { return }
            player?.stop(); player = audio; audio.play()
        }
    }

    // MARK: Apply

    private var applyPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            let sectionLabel = String(format: NSLocalizedString("Section · %@", comment: "Beat scope"), session.section.name)
            StudioSegments(title: "Where", selection: $wholeSong, options: [(false, LocalizedStringKey(sectionLabel)), (true, "Whole song")],
                           identifier: "beat.scope")
            Toggle(isOn: $useTempo) { Text(String(format: NSLocalizedString("Use the beat's tempo (%lld BPM)", comment: "Beat machine"), draft.bpm)) }
                .accessibilityIdentifier("beat.use-tempo")
            if draft.bass != nil && !draft.bassNotes.isEmpty && session.project.tracks.contains(where: { $0.role == .bass }) {
                Toggle("Mute the chord bass in the whole song", isOn: $muteChordBass).accessibilityIdentifier("beat.mute-bass")
            }
            Button { session.harmonyPreview ? session.endHarmonyPreview() : play() } label: {
                Label(LocalizedStringKey(session.harmonyPreview ? "Stop" : "Play with the song"), systemImage: session.harmonyPreview ? "stop.fill" : "play.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(StudioActionStyle(color: session.harmonyPreview ? .record : .mint))
            .disabled(!ready)
            .accessibilityIdentifier("beat.play")
            Button { apply() } label: {
                Group {
                    if applying { ProgressView() } else { Label("Put the beat in the song", systemImage: "square.and.arrow.down.on.square") }
                }.font(.headline).frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(StudioActionStyle(color: .drums))
            .disabled(!ready || applying || session.recording || session.armed)
            .accessibilityIdentifier("beat.apply")
            if let error { Text(error).font(.caption).foregroundStyle(Color.record).accessibilityIdentifier("beat.error") }
            Text("Nothing changes until you put the beat in. One Undo takes it back. Every sound is made on this iPhone and is yours to use.")
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    /// 66: the Luz section heading, in sentence case (no capitals), read by VoiceOver as a heading.
    private func header(_ title: LocalizedStringKey) -> some View {
        SmallHeading(text: title)
    }

    private var ready: Bool {
        guard kits[draft.kit] != nil, draft.hitCount > 0 || !draft.bassNotes.isEmpty else { return false }
        if useOwnBass, draft.bass != nil, !draft.bassNotes.isEmpty { return ownBass != nil }
        if let bass = draft.bass, !draft.bassNotes.isEmpty { return basses[bass] != nil }
        return true
    }

    private var sounds: [(pad: Int, asset: SampleAsset, data: Data)] {
        var result = kits[draft.kit] ?? []
        if useOwnBass, let own = ownBass { result.append((pad: -1, asset: own.asset, data: own.data)) }
        else if let bass = draft.bass, let sound = basses[bass] { result.append((pad: -1, asset: sound.asset, data: sound.data)) }
        return result
    }

    private func candidate() throws -> Project? {
        guard ready, let kit = kits[draft.kit] else { return nil }
        let assets = Dictionary(uniqueKeysWithValues: kit.map { ($0.pad, $0.asset) })
        let bass = useOwnBass ? ownBass?.asset : draft.bass.flatMap { basses[$0]?.asset }
        // 85: the last swing chosen counts for the song, or the choice here would not be heard.
        var song = session.project
        if choseSwing, song.drumTouch?.swing != nil { song.drumTouch?.swing = draft.swing }
        // 59: the draft's recorded kit goes on the drum track over the built-in pads (group C's setKit).
        return try BeatMachine.candidate(song, draft: draft, scope: wholeSong ? .song : .section(session.section.id), kit: assets, bass: bass,
                                         options: .init(useTempo: useTempo, muteChordBass: muteChordBass))
    }

    private func play() {
        do {
            guard let project = try candidate() else { return }
            error = nil
            let section = session.section
            var samples = try session.paletteLibrary(sounds)
            if let id = draft.recordedKit, let bank = InstrumentBankCache.shared.bank(id) { samples.insertStudio(bank) }
            session.previewPalette(project, range: section.start..<min(project.length, section.start + section.length), samples: samples)
        } catch { self.error = error.localizedDescription }
    }

    private func apply() {
        let id = session.project.id, revision = session.project.revision
        do {
            guard let project = try candidate() else { return }
            applying = true
            let staged = sounds
            Task { @MainActor in
                do {
                    try await session.applyPalette(project, kit: staged, projectID: id, revision: revision)
                    applying = false
                    session.showToast("Beat added")
                    Luz.Haptics.success()
                    close()
                } catch {
                    applying = false
                    self.error = error.localizedDescription
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func close() { session.endHarmonyPreview(); player?.stop(); session.sheet = nil }

    private func loadKit(_ kit: FactoryDrumKit) async {
        guard kits[kit] == nil else { return }
        do {
            let made = try await Task.detached(priority: .userInitiated) { try PaletteEngine.kit(kit) }.value
            kits[kit] = made
            if session.harmonyPreview { play() }
        } catch { self.error = error.localizedDescription }
    }

    /// 59: decodes the chosen recorded kit, so the preview and the song hear it; a kit that does not
    /// open says which built-in kit plays.
    private func loadRecordedKit() async {
        guard let id = draft.recordedKit, let entry = InstrumentCatalog.entry(id) else { return }
        do {
            _ = try await InstrumentLoader.shared.load(id, availability: InstrumentLibrary.shared.availability)
            if session.harmonyPreview { play() }
        } catch {
            guard entry.core != nil else { return }
            self.error = String(format: NSLocalizedString("The kit didn't open; %@ plays.", comment: "Beat machine"), InstrumentNames.fallback(entry))
        }
    }

    private func loadBass(_ synth: FactorySynth) async {
        guard basses[synth] == nil else { return }
        do {
            let made = try await Task.detached(priority: .userInitiated) { try synth.asset() }.value
            basses[synth] = made
            if session.harmonyPreview { play() }
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Graphics

/// Genre artwork: the genre's cover (`genre-<id>` in the asset catalog), else a flat tile.
private struct GenreArt: View {
    let genre: BeatPreset.Genre
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The cover's asset name, or nil while the catalog has none for this genre.
    static func asset(_ genre: BeatPreset.Genre) -> String? {
        let name = "genre-" + genre.rawValue
        return UIImage(named: name) == nil ? nil : name
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(spacing: 6) {
            cover
                .frame(width: 76, height: 76)
                .clipShape(shape)
                .overlay { shape.strokeBorder(selected ? Color.mint : .clear, lineWidth: 3) }
                .scaleEffect(selected && !reduceMotion ? 1.04 : 1)
            Text(LocalizedStringKey(genre.title)).font(.caption.weight(.semibold)).foregroundStyle(selected ? Color.studioText : Color.muted)
                .lineLimit(1).frame(width: 84)
        }
        .animation(reduceMotion ? nil : Luz.Motion.snap, value: selected)
    }

    @ViewBuilder private var cover: some View {
        if let name = Self.asset(genre) {
            Image(name).resizable().scaledToFill().accessibilityHidden(true)
        } else {
            Color.raised
        }
    }
}

/// The beat machine's header behind its white type: the genre's cover dimmed on graphite, or the
/// graphite alone while the catalog has no cover.
private struct GenreBackdrop: View {
    let genre: BeatPreset.Genre

    var body: some View {
        ArtPlate.graphite
            .overlay {
                if let name = GenreArt.asset(genre) { Image(name).resizable().scaledToFill().allowsHitTesting(false).opacity(0.45) }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// A preset card with a miniature of its pattern: one row of dots per pad.
private struct PresetCard: View {
    let preset: BeatPreset
    let selected: Bool
    var body: some View {
        let draft = BeatDraft(preset)
        VStack(alignment: .leading, spacing: 8) {
            Canvas { context, size in
                let pads = draft.activePads.prefix(5)
                let rows = max(1, pads.count)
                let cell = min(size.width / Double(draft.steps), size.height / Double(rows))
                for (row, pad) in pads.enumerated() {
                    for step in 0..<draft.steps {
                        let hit = draft.hit(pad: pad, step: step)
                        let rect = CGRect(x: Double(step) * size.width / Double(draft.steps), y: Double(row) * size.height / Double(rows),
                                          width: max(1.5, cell - 1.5), height: max(1.5, cell - 1.5))
                        let level: Double = switch hit { case .off: 0.08; case .ghost: 0.35; case .accent: 1; default: 0.75 }
                        context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(BeatPad.color(pad).opacity(level)))
                    }
                }
            }
            .frame(height: 40)
            Text(LocalizedStringKey(preset.title)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(1)
            HStack(spacing: 6) {
                Text(verbatim: "\(preset.bpm) BPM").font(.caption2.monospacedDigit())
                Text(verbatim: "·")
                Text(verbatim: preset.kit.title).font(.caption2)
                if let bass = preset.bass { Text(verbatim: "·"); Text(LocalizedStringKey(bass.title)).font(.caption2) }
            }.foregroundStyle(Color.muted).lineLimit(1)
        }
        .padding(10).frame(width: 196, alignment: .leading)
        .background(selected ? Color(hue: preset.genre.hues.0, saturation: 0.5, brightness: 0.35).opacity(0.55) : Color.panel,
                    in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(selected ? Color.mint : Color.outline, lineWidth: selected ? 2 : 0.75) }
    }
}

/// One of the sixteen pads. It glows when its step plays in the audition.
private struct BeatPad: View {
    let pad: Int
    let selected: Bool
    let used: Bool
    let flashing: Bool
    let session: Session
    let draft: BeatDraft
    let active: Bool
    /// 59: the kit's own name for the pad ("Cajón · bass"), else the classic one.
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func color(_ pad: Int) -> Color {
        switch pad {
        case 0: .record
        case 1, 4, 5: .harmony
        case 2, 3, 9, 10: .mint
        case 6, 7, 8: .drums
        default: .bass
        }
    }

    var body: some View {
        let color = Self.color(pad)
        let lit = flashing || playingNow
        VStack(spacing: 4) {
            // 66 · J: a used pad has a filled dot, an unused one a ring (not colour alone).
            Group { if used { Circle().fill(color) } else { Circle().strokeBorder(color.opacity(0.6), lineWidth: 1) } }.frame(width: 6, height: 6)
            Text(verbatim: name).font(StudioTypography.pad).foregroundStyle(lit ? Color.ink : Color.studioText)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity).frame(height: 64)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(lit ? AnyShapeStyle(color) : AnyShapeStyle(LinearGradient(colors: [color.opacity(used ? 0.32 : 0.14), color.opacity(0.06)], startPoint: .top, endPoint: .bottom)))
        }
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? color : Color.outline.opacity(0.6), lineWidth: selected ? 2 : 0.75) }
        .shadow(color: lit ? color.opacity(0.7) : .clear, radius: lit ? 12 : 0)
        .scaleEffect(flashing && !reduceMotion ? 0.95 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: lit)
    }

    private var playingNow: Bool {
        guard active else { return false }
        let tick = Int(session.audio.tick) - session.section.start
        guard tick >= 0 else { return false }
        let step = (tick % max(1, draft.length)) / 240
        return draft.hit(pad: pad, step: step).isOn
    }
}

private struct StepCell: View {
    let hit: StepHit
    let color: Color
    let downbeat: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack {
            shape.fill(fill)
            // 66 · J: each level has its own mark, not only its shade: a dot for a ghost, a bar for an accent.
            if hit == .ghost { Circle().fill(Color.ink.opacity(0.7)).frame(width: 5, height: 5) }
            if hit == .accent { Capsule().fill(Color.ink.opacity(0.75)).frame(width: 3, height: 14) }
            if case let .roll(count) = hit {
                HStack(spacing: 1) { ForEach(0..<count, id: \.self) { _ in Capsule().fill(Color.ink.opacity(0.7)).frame(width: 2) } }.padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 30)
        .overlay { shape.strokeBorder(hit == .accent ? Color.studioText.opacity(0.8) : .clear, lineWidth: 1.5) }
        .contentShape(shape)
    }
    private var fill: Color {
        switch hit {
        case .off: downbeat ? Color.lifted : Color.raised
        case .ghost: color.opacity(0.4)
        case .normal, .roll: color.opacity(0.85)
        case .accent: color
        }
    }
}

private struct BassCell: View {
    let note: BassStep?
    let step: Int
    let selected: Bool
    let downbeat: Bool
    let label: String?
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        ZStack {
            shape.fill(note == nil ? (downbeat ? Color.lifted : Color.raised) : Color.bass.opacity(note?.step == step ? 0.95 : 0.55))
            if let label {
                Text(verbatim: label).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Color.ink)
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 1)
            }
            if let note, note.slide, note.step + note.length - 1 == step {
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(2)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 34)
        .overlay { shape.strokeBorder(selected ? Color.studioText : .clear, lineWidth: 1.5) }
        .contentShape(shape)
    }
}

/// The playing step across the visible bar of the sequencer.
private struct StepPlayhead: View {
    let session: Session
    let steps: Int
    let page: Int
    let start: Int
    let active: Bool
    var body: some View {
        GeometryReader { proxy in
            if active, let index = index {
                let width = proxy.size.width / 16
                RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.18))
                    .frame(width: width, height: proxy.size.height)
                    .offset(x: Double(index) * width)
                    .transaction { $0.animation = nil }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private var index: Int? {
        let tick = Int(session.audio.tick) - start
        guard tick >= 0 else { return nil }
        let step = (tick % max(1, steps * 240)) / 240
        return step / 16 == page ? step % 16 : nil
    }
}

/// Sixteen or thirty-two lights that chase the playing step, like a drum machine's LEDs.
private struct BeatLights: View {
    let session: Session
    let steps: Int
    let start: Int
    let active: Bool
    var body: some View {
        let current: Int? = {
            guard active else { return nil }
            let tick = Int(session.audio.tick) - start
            return tick >= 0 ? (tick % max(1, steps * 240)) / 240 : nil
        }()
        HStack(spacing: steps > 16 ? 2 : 3) {
            ForEach(0..<steps, id: \.self) { step in
                Capsule().fill(step == current ? Color.white : Color.white.opacity(step % 4 == 0 ? 0.35 : 0.18))
                    .shadow(color: step == current ? .white : .clear, radius: 4)
            }
        }
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }
}

/// Artwork for an instrument: the photo for recorded and modelled ones, the family's art for
/// synths (bass, lead, keys, pad), else a flat tile. Decorative: rows name the instrument.
struct InstrumentArtwork: View {
    let instrument: FactoryInstrument

    private var asset: String { instrument.synth.map { synth in Self.asset(synth.family) } ?? instrument.artwork }

    var body: some View {
        Group {
            if UIImage(named: asset) != nil { Image(asset).resizable().scaledToFill() } else { Color.raised }
        }
        // 84: in a frame of another shape the part outside it is hidden but would take touches; the cards under it answer them.
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Every on-device synth belongs to one of four families (`FactorySynth.family`).
    static func asset(_ family: FactorySynth.Family) -> String {
        switch family {
        case .bass: "instrument-synth-bass"
        case .lead: "instrument-synth-lead"
        case .keys: "instrument-synth-keys"
        case .pad: "instrument-synth-pad"
        }
    }
}

/// The Jam screen's way into the beat machine: a graphite strip with the machine's art and the
/// count of ready beats.
struct BeatMachineEntry: View {
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                machineArt
                VStack(alignment: .leading, spacing: 2) {
                    Text("Beat machine").font(.headline).foregroundStyle(.white)
                    Text(String(format: NSLocalizedString("%lld ready beats · %lld kits · 808", comment: "Beat machine entry"), BeatPreset.library.count, FactoryDrumKit.allCases.count))
                        .font(.caption).foregroundStyle(.white.opacity(0.8))
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 56)
            .background(ArtPlate.graphite, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card))
        .accessibilityIdentifier("jam.beat-machine")
    }

    /// `genre-machine` from the asset catalog, else a flat tile; decorative.
    private var machineArt: some View {
        Group {
            if UIImage(named: "genre-machine") != nil { Image("genre-machine").resizable().scaledToFill() } else { Color.white.opacity(0.12) }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}
