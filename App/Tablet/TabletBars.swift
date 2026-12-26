import SwiftUI
import MusicDomain

// 61 · The tablet shell's two floating bars (design §4.2). Each holds its own GlassEffectContainer (never one for the
// screen) and its glass groups are not interactive; the identifiers and labels are the iPhone's, so the iPhone's
// tests find the same controls on iPad (design §4.10).

/// The top bar: the project mark, the title with the save state, tempo and key, the room strip, then Undo/Redo and
/// Search/Export. 56 pt high, the full width of the window.
struct TabletTopBar: View {
    @Bindable var session: Session
    let solid: Bool
    /// 66: the split view's sidebar of songs and parts (View › Songs and parts, ⌃⌘S, does the same).
    var sidebar: Binding<Bool>? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// U42: with the recording lock on, only the instrument and Stop respond while recording.
    @AppStorage("studio.recordLock") private var recordLock = false
    private var locked: Bool { recordLock && session.recording }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                if let sidebar {
                    IconButton(symbol: "sidebar.leading", label: TabletCopy.key("Songs and parts"), color: .secondary, isOn: sidebar.wrappedValue) {
                        sidebar.wrappedValue.toggle()
                    }
                    .hoverEffect(.highlight)
                    .accessibilityIdentifier("ipad.sidebar.toggle")
                }
                TabletProjectsButton(session: session)
                TabletTitle(session: session)
                RoomStrip(session: session) // 84: comes and goes, so it stands outside the container (`StudioView.studioLayout`)
                Spacer(minLength: 8)
                GlassEffectContainer(spacing: LuzGlass.spacing) { TabletHeaderActions(session: session) }
            }
            .padding(.horizontal, 16).frame(minHeight: 56)
            .disabled(locked).opacity(locked ? 0.45 : 1)
            if let tour = session.tour { DemoTourCard(session: session, tour: tour).transition(Luz.Transition.drop(reduceMotion)) }
        }
        .modifier(TabletChrome(solid: solid, edge: .top))
    }
}

/// The project mark stays a matte tile: it is the logo, not a control surface.
private struct TabletProjectsButton: View {
    let session: Session

    var body: some View {
        Button { session.sheet = .projects } label: {
            StudioMark().frame(width: 44, height: 44)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.7), lineWidth: 0.75) }
        }
        .buttonStyle(StudioQuietButtonStyle()).accessibilityLabel("Projects")
    }
}

/// The song's name and save state above tempo and key (tempo and key open the project settings).
private struct TabletTitle: View {
    @Bindable var session: Session
    @AppStorage("studio.pitchSpelling") private var spellingValue = PitchSpelling.automatic.rawValue
    @State private var saveCard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(session.displayProject.name).font(StudioTypography.title).tracking(-0.5).lineLimit(1)
                saveStatus
            }
            tempoButton
        }
    }

    private var keyName: String {
        let project = session.displayProject
        let root = MusicalNotation.pitchClassName(project.keyRoot, keyRoot: project.keyRoot, minor: project.minor, spelling: PitchSpelling(rawValue: spellingValue) ?? .automatic)
        if let scale = project.scale, let kind = ScaleCatalog.kind(scale.kind) { return root + " " + NSLocalizedString(kind.name, comment: "Scale") }
        return root + " " + NSLocalizedString(project.minor ? "minor" : "major", comment: "Key mode")
    }

    private var saved: Bool { !session.saving && session.savedRevision == session.project.revision }

    private var saveStatus: some View {
        Button { saveCard = true } label: {
            Image(systemName: session.saveError != nil ? "exclamationmark.triangle.fill" : saved ? "checkmark.circle.fill" : "circle.dotted")
                .font(StudioTypography.index)
                .foregroundStyle(session.saveError != nil ? Color.record : saved ? Color.mint : Color.muted)
                .contentTransition(.symbolEffect(.replace))
                .frame(minWidth: 28, minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LocalizedStringKey(session.saveError != nil ? "Save failed" : session.saving ? "Saving…" : saved ? "Saved on this iPhone" : "Unsaved changes"))
        .accessibilityHint(Text("Shows when the song was saved"))
        .accessibilityIdentifier("studio.save-status")
        .popover(isPresented: $saveCard) { SaveCard(session: session) }
    }

    private var tempoButton: some View {
        Button { session.openProjectSettings() } label: {
            HStack(spacing: 5) {
                Text(verbatim: String(format: NSLocalizedString("%lld BPM", comment: "Tempo"), Int(session.displayProject.bpm)))
                    .monospacedDigit().accessibilityIdentifier("studio.tempo")
                Text(verbatim: "·").accessibilityHidden(true)
                Text(verbatim: keyName)
                Image(systemName: "chevron.down").font(.system(.caption2, weight: .semibold)).accessibilityHidden(true)
            }
            .font(StudioTypography.detail).foregroundStyle(.secondary).lineLimit(1)
            .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(StudioQuietButtonStyle())
    }
}

/// Undo/Redo and Search/Export: two glass capsules a gap apart. ⌘K lives in the menu bar (Song › Commands…).
private struct TabletHeaderActions: View {
    @Bindable var session: Session

    var body: some View {
        HStack(spacing: LuzGlass.gap) {
            LuzGlassGroup {
                HStack(spacing: 0) {
                    IconButton(symbol: "arrow.uturn.backward", label: "Undo", onGlass: true) { session.undo() }
                        .disabled(!session.history.canUndo || session.recording || session.armed).opacity(session.history.canUndo ? 1 : 0.3)
                    IconButton(symbol: "arrow.uturn.forward", label: "Redo", onGlass: true) { session.redo() }
                        .disabled(!session.history.canRedo || session.recording || session.armed).opacity(session.history.canRedo ? 1 : 0.3)
                }
                .contextMenu { historyMenu }
            }
            LuzGlassGroup {
                IconButton(symbol: "magnifyingglass", label: "Search actions", onGlass: true) { session.sheet = .commands }
                    .accessibilityIdentifier("commands.open")
                IconButton(symbol: "square.and.arrow.up", label: "Export", onGlass: true) { session.finishTake(); session.exportTake = nil; session.sheet = .export }
                    .accessibilityIdentifier("export.open")
                    .contextMenu { quickExportMenu }
            }
        }
    }

    @ViewBuilder private var historyMenu: some View {
        Button("Edit history", systemImage: "clock.arrow.circlepath") { session.sheet = .history }
        Button("Song versions", systemImage: "bookmark") { session.sheet = .versions }
        Button("Recently deleted", systemImage: "trash") { session.sheet = .trash }
    }

    /// 56 · Touch and hold (or secondary-click) Export: the common files go straight to the share sheet.
    @ViewBuilder private var quickExportMenu: some View {
        Button("Song as MIDI", systemImage: "pianokeys") { session.finishTake(); session.quickExport(.midi) }
        Button("Song as WAV", systemImage: "waveform") { session.finishTake(); session.quickExport(.wav) }
        Button("This part as WAV", systemImage: "rectangle.split.3x1") {
            session.finishTake(); session.quickExport(.wav, range: session.section.start..<session.section.start + session.section.length)
        }
        Button("For Ableton and other DAWs", systemImage: "square.stack.3d.up") { session.finishTake(); session.quickExport(.dawproject) }
        Button("More…", systemImage: "ellipsis") { session.finishTake(); session.exportTake = nil; session.sheet = .export }
    }
}

/// The console: the heard-command row and the quick bar above one capsule, centred, never wider than 720 pt. Wide
/// windows put the counter, Play, Rewind/Record/Loop and the tabs in one 64 pt row; regular keeps two rows.
struct TabletConsole: View {
    @Bindable var session: Session
    let layout: TabletLayout
    let solid: Bool
    @AppStorage("studio.recordLock") private var recordLock = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 84: the rows that come and go stand outside the container, as on the iPhone (`StudioView.dock`).
        VStack(spacing: LuzGlass.gap) {
            HeardCommandRow(session: session)
            QuickBar(session: session).disabled(recordLock && session.recording)
            TransportLoopChip(session: session) // 65: "⟲ Intro · 1–4 · Play on" while a loop holds part of the song
            // 85: outside the container, as on the iPhone: it goes for a drum take and in a performance.
            TransportScrubber(session: session) // 84: the song's slider and volume, as on the iPhone
            GlassEffectContainer(spacing: LuzGlass.spacing) {
                VStack(spacing: LuzGlass.gap) {
                    if layout.consoleRows == 1 {
                        HStack(spacing: LuzGlass.gap) { TabletTransport(session: session); TabletTabs(session: session).frame(maxWidth: 300) }
                    } else {
                        TabletTransport(session: session)
                        TabletTabs(session: session)
                    }
                }
            }
        }
        .frame(maxWidth: TabletLayout.consoleMaxWidth)
        .padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 4)
        .animation(Luz.Motion.glass(Luz.Motion.glassIn, reduceMotion: reduceMotion || Luz.uiTesting), value: session.partLoop)
        .frame(maxWidth: .infinity)
        .modifier(TabletChrome(solid: solid, edge: .bottom))
    }
}

/// The counter, Play and Rewind · Record · Loop: three glass shapes a gap apart, as on the iPhone.
private struct TabletTransport: View {
    @Bindable var session: Session

    var body: some View {
        HStack(spacing: LuzGlass.gap) {
            LuzGlassGroup {
                Button { if session.performance.contextActive { session.sheet = .perform } } label: {
                    TabletReadout(session: session).padding(.leading, 18).padding(.trailing, 4)
                }
                .buttonStyle(StudioQuietButtonStyle(plate: false)).accessibilityIdentifier("perform.transport")
                .runtimeTraceValue(session)
                .overlay(alignment: .bottomTrailing) { HandsFreeIndicator(session: session).padding(.trailing, 8).padding(.bottom, 8) }
                // 66 · Undo in the transport capsule, as on the iPhone; touch and hold for Redo and the history.
                TransportUndoButton(session: session).padding(.trailing, 4)
            }
            LuzPlayKey(playing: session.audio.playing) { session.togglePlay() }
            LuzGlassGroup {
                IconButton(symbol: "backward.end.fill", label: "Return to start", color: .secondary, onGlass: true) { session.rewind() }
                recordButton
                // 66: a tap toggles (off keeps the bars); touch and hold: loop this part, skip, play on, remove. The
                // switch is in the loop's own accent (`Color.loop`), as on the iPhone.
                TransportLoopButton(session: session)
            }
        }
    }

    private var recordButton: some View {
        IconButton(symbol: session.recording ? "stop.circle.fill" : "record.circle", label: session.recording ? "Finish drum take" : "Record drums", color: .record, onGlass: true) {
            session.tab = 1; session.record()
        }
        .luzBreathe(session.armed)
        .background(session.recording || session.armed ? Color.record.opacity(0.16) : Color.clear, in: Circle())
        .disabled(session.performance.contextActive).opacity(session.performance.contextActive ? 0.35 : 1)
    }
}

/// Only this view reads the 30 Hz transport tick, so the shell does not re-render with it.
private struct TabletReadout: View {
    @Bindable var session: Session

    private var status: LocalizedStringKey {
        if session.performance.contextActive {
            return session.performance.recording ? "REC · PERFORM" : session.performance.replaying ? "TAKE REPLAY" : "PERFORM"
        }
        return session.armed ? "COUNT IN" : session.recording ? "REC · DRUMS" : session.pending ? "PENDING · NEXT BAR" : session.audio.playing ? "PLAYING" : "STOPPED"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: "%02d : %d", Int(session.audio.tick) / barTicks + 1, Int(session.audio.tick) % barTicks / ppq + 1))
                .font(StudioTypography.readout).tracking(-1).monospacedDigit()
            Text(status).font(StudioTypography.detail)
                .foregroundStyle(session.recording || session.armed ? AnyShapeStyle(Color.record) : AnyShapeStyle(.secondary)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }
}

/// Grid, Jam and Mixer on one glass capsule, with the iPhone's labels; the chosen tab carries a light puck.
/// 66 · As the iPhone's `StudioTabBar`: tabs only navigate, every tab shows its filled symbol, and the bar is one
/// accessibility container, `studio.tabs`, of three buttons that keep their labels.
private struct TabletTabs: View {
    @Bindable var session: Session
    @Namespace private var puck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.studioDensity) private var density
    @Environment(\.colorSchemeContrast) private var contrast
    private let tabs: [(symbol: String, label: LocalizedStringKey)] = [
        ("square.grid.3x3", "Grid"), ("square.grid.2x2", "Jam"), ("slider.vertical.3", "Mixer")
    ]

    var body: some View {
        HStack(spacing: 4) { ForEach(tabs.indices, id: \.self) { index in tab(index) } }
            .padding(4)
            .luzGlass(in: LuzGlass.dock)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("studio.tabs")
    }

    private func tab(_ index: Int) -> some View {
        let selected = session.tab == index
        return Button { select(index) } label: {
            HStack(spacing: 7) {
                Image(systemName: tabs[index].symbol).font(StudioTypography.icon).accessibilityHidden(true)
                    .symbolVariant(.fill)
                Text(tabs[index].label).font(StudioTypography.label)
            }
            .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity, minHeight: density.height)
            .background { if selected { puckView } }
        }
        .buttonStyle(StudioQuietButtonStyle(plate: false, swell: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var puckView: some View {
        Capsule(style: .continuous).fill(Color.studioText.opacity(contrast == .increased ? 0.24 : 0.12))
            .overlay(alignment: .bottom) { Capsule().fill(Color.mint).frame(width: 16, height: 2).padding(.bottom, 3) }
            .matchedGeometryEffect(id: "tab", in: puck)
    }

    private func select(_ index: Int) {
        guard session.tab != index else { return }
        withAnimation(Luz.Motion.glass(Luz.Motion.glassSlide, reduceMotion: reduceMotion)) { session.tab = index }
        Luz.Haptics.selection()
    }
}
