import SwiftUI
import UIKit
import MusicDomain

/// 61 · The studio on an iPad window from 700 pt (BUILD61_ARCHITECT §A4.2, design §4.2). The same `Session`, the same
/// workspaces (Grid, Jam, Mixer) and the same parts as the iPhone (header actions, transport, tabs, notices), laid out
/// for the width:
/// - the top bar runs the full width (mark, title, tempo and key, the room strip, Undo/Redo, Search/Export);
/// - the canvas between the bars is the workspace; an open inspector (`luzPanel`) narrows it, nothing lies on it;
/// - the keyboard dock (⇧⌘K) and the console capsule (≤ 720 pt, one row when wide) sit in the bottom bar.
/// Every floating bar has its own `GlassEffectContainer`; over Jam the chrome is solid. The session's sheets are
/// still presented by `StudioView`, around this view.
///
/// 66 (December 2026 guidelines report, HIG Windows): a `NavigationSplitView`. The sidebar holds the song's parts and
/// the songs (`TabletSidebar`, ⌃⌘S or the top bar's sidebar button; hidden at first and remembered per window); the
/// detail is the studio, whose class follows the canvas's own width (`TabletLayout.canvas`), so the sidebar, the
/// inspector column, a resized window or a folding screen narrow the canvas and never swap the tree or need a minimum
/// width. The inspector column stands inside the detail (`luzPanel`).
struct TabletStudioView: View {
    @Bindable var session: Session
    /// The window's class and width (the shell); the canvas's own come from the detail column.
    let layout: TabletLayout
    let width: Double
    @ObservedObject private var state = TabletState.shared
    @ObservedObject private var center = TabletRequestCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// ⌥⌘S: the selected track's sound, as its sound button opens it.
    @State private var soundTrack: TabletSoundTarget?
    /// The sidebar of songs and parts, per window (restored with it).
    @SceneStorage("tablet.sidebar") private var sidebarShown = false
    @State private var compactColumn = NavigationSplitViewColumn.detail
    /// 84 · A toast hangs under the top bar and leaves its Undo in sight, as on the iPhone.
    @State private var topBarHeight: CGFloat = 0

    /// 58-LG: Jam's chrome is solid (real-time rule).
    private var solidChrome: Bool { session.tab == 1 }

    var body: some View {
        NavigationSplitView(columnVisibility: columns, preferredCompactColumn: $compactColumn) {
            TabletSidebar(session: session)
                .navigationSplitViewColumnWidth(CGFloat(TabletLayout.sidebarWidth))
        } detail: {
            GeometryReader { proxy in
                let canvasWidth = Double(proxy.size.width)
                studio(TabletLayout.canvas(window: layout, width: canvasWidth), width: canvasWidth)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .navigationSplitViewStyle(.balanced)
        // UI tests start each launch with the sidebar hidden (the system may restore a window from the last run).
        .onAppear { if Luz.uiTesting, sidebarShown { sidebarShown = false } }
        .onChange(of: center.requests.sidebar) { _, _ in sidebarShown.toggle() }
        .onChange(of: center.requests.trackSound) { _, _ in openTrackSound() }
        .sheet(item: $soundTrack) { target in TrackSoundPicker(session: session, trackID: target.id) }
    }

    private var columns: Binding<NavigationSplitViewVisibility> {
        Binding(get: { sidebarShown ? .all : .detailOnly }, set: { visibility in sidebarShown = visibility != .detailOnly })
    }

    private func studio(_ canvas: TabletLayout, width: Double) -> some View {
        VStack(spacing: 0) {
            TabletNotices(session: session)
            self.canvas(canvas)
                .overlay(alignment: .top) { TabletToast(session: session, solid: solidChrome).padding(.top, topBarHeight) }
                .overlay(alignment: .top) { RoomHint(session: session, solid: solidChrome).padding(.top, topBarHeight + 8) }
        }
        .animation(toastMotion, value: session.toast)
        .animation(reduceMotion ? nil : Luz.Motion.morph, value: session.saveError)
        .animation(reduceMotion ? nil : Luz.Motion.morph, value: session.audio.error)
        .background(Color.ink).foregroundStyle(Color.studioText)
        .modifier(TabletStudioCompanions(session: session))
        .environment(\.tablet, TabletContext(layout: canvas, width: width, requests: center.requests))
    }

    /// The workspace between the bars; the bars are safe-area bars, so the content scrolls clear of them.
    private func canvas(_ canvas: TabletLayout) -> some View {
        TabletWorkspace(session: session)
            .safeAreaBar(edge: .top, spacing: 0) {
                TabletTopBar(session: session, solid: solidChrome, sidebar: $sidebarShown)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topBarHeight = $0 }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) { bottomBar(canvas) }
    }

    private func bottomBar(_ canvas: TabletLayout) -> some View {
        VStack(spacing: 0) {
            if state.keyboardDock { TabletKeyboardDock(session: session, layout: canvas) }
            TabletConsole(session: session, layout: canvas, solid: solidChrome)
        }
    }

    private var toastMotion: Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        return session.toast == nil ? Luz.Motion.glassOut : Luz.Motion.glassIn
    }

    private func openTrackSound() {
        guard session.sheet == nil, let track = session.tabletSelectedTrack else { return }
        soundTrack = TabletSoundTarget(id: track.id)
    }
}

struct TabletSoundTarget: Identifiable, Equatable { let id: UUID }

/// Grid, Jam and the Mixer replace each other with the iPhone's short cross-fade.
private struct TabletWorkspace: View {
    @Bindable var session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            workspace.id(session.tab)
                .transition(Luz.uiTesting ? .identity : reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var workspace: some View {
        switch session.tab {
        case 1: JamView(session: session)
        case 2: MixerView(session: session)
        default: GridView(session: session)
        }
    }
}

/// The studio's notices, as on the iPhone: audio and save errors, unsaved changes to restore, the library, hands-free,
/// and build 61's separation, plug-ins and room.
private struct TabletNotices: View {
    @Bindable var session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            errors
            LibraryNotices(session: session)
            HandsFreeNotices(session: session).padding(.horizontal, 8)
            StemsProgressNotice(session: session)
            PluginNotices(session: session)
            RoomNotices(session: session)
        }
    }

    @ViewBuilder private var errors: some View {
        if let error = session.audio.error {
            LuzNotice(kind: .danger, symbol: "speaker.slash", text: LocalizedStringKey(error), actions: [("Retry", { _ = session.ensureAudio() })])
                .padding(.horizontal, 8).padding(.top, 6).transition(Luz.Transition.drop(reduceMotion))
        }
        if let journal = session.recoverable {
            LuzNotice(kind: .caution, symbol: "clock.arrow.circlepath",
                      text: LocalizedStringKey(String(format: NSLocalizedString("Restore unsaved changes? %@", comment: "Recovery"), HistoryText.line(journal.changes(over: session.project)))),
                      actions: [("Restore", { session.restoreRecoverable() }), ("Discard", { session.discardRecoverable() })])
                .padding(.horizontal, 8).padding(.top, 6).accessibilityIdentifier("studio.recovery").transition(Luz.Transition.drop(reduceMotion))
        }
        if let error = session.saveError {
            LuzNotice(kind: .danger, text: LocalizedStringKey(error), actions: [("Retry", { Task { await session.save() } }), ("Save copy", { Task { await session.saveCopy() } })])
                .padding(.horizontal, 8).padding(.top, 6).transition(Luz.Transition.drop(reduceMotion))
        }
    }
}

/// A drop of glass under the top bar; solid over Jam.
private struct TabletToast: View {
    let session: Session
    let solid: Bool

    var body: some View {
        if let toast = session.toast {
            Label(LocalizedStringKey(toast), systemImage: toast == "Undo" ? "arrow.uturn.backward" : toast == "Redo" ? "arrow.uturn.forward" : "checkmark.circle")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.primary).padding(.horizontal, 16).padding(.vertical, 10)
                .luzGlass()
                .glassEffectTransition(Luz.uiTesting ? .identity : .materialize)
                .environment(\.luzSolidChrome, solid)
                .padding(.top, 8).transition(Luz.uiTesting ? .identity : .opacity)
                .accessibilityAddTraits(.updatesFrequently).allowsHitTesting(false)
        }
    }
}

/// The studio's quiet companions, as on the iPhone: the runtime QA readout, the UI tests' launch time, the
/// three-finger undo, the visual metronome, bar announcements for VoiceOver and the comfort companions.
private struct TabletStudioCompanions: ViewModifier {
    let session: Session
    @AppStorage("studio.visualMetronome") private var visualMetronome = false

    func body(content: Content) -> some View {
        content
            .overlay { if AudioRuntimeQA.enabled { AudioRuntimeQAView(session: session) } }
            .overlay(alignment: .topLeading) { if Luz.uiTesting { TabletTestReadouts(session: session) } }
            .background { UndoGestureInstaller(undo: { session.gestureUndo(false) }, redo: { session.gestureUndo(true) }, systemUndo: { session.attachSystemUndo($0) }).frame(width: 0, height: 0).accessibilityHidden(true) }
            .overlay(alignment: .top) { if visualMetronome && session.audio.playing { TabletBeatLight(audio: session.audio).allowsHitTesting(false) } }
            .background { TabletBarAnnouncer(audio: session.audio) }
            .overlay(alignment: .bottom) { ComfortCompanions(session: session) }
    }
}

/// UI tests read the launch time and the held-preview state here (the iPhone has the same two readouts), and what the menu
/// bar did with the keys: the commands carried out, the repeats held back, and a line for the tests' messages.
private struct TabletTestReadouts: View {
    let session: Session
    @ObservedObject private var probe = TabletCommandProbe.shared
    @ObservedObject private var center = TabletRequestCenter.shared
    @ObservedObject private var state = TabletState.shared

    var body: some View {
        readout("\(session.launchMilliseconds)", "studio.launch-ms")
        readout("\(session.holdPreviews) \(session.holdSounding ? "on" : "off")", "studio.hold")
        readout("\(probe.carriedOut)", "ipad.commands")
        readout("\(probe.heldBack)", "ipad.commands.held")
        readout(commands, "ipad.commands.log")
    }

    /// The requests the panels got, the workspace, what makes the menus rest, then the last commands with their times.
    private var commands: String {
        "inspector \(center.requests.inspector), sidebar \(center.requests.sidebar), tab \(session.tab), \(state.layout.rawValue), "
            + "sheet \(state.sheetOpen), typing \(state.musicalTyping) | \(probe.recent.joined(separator: ", "))"
    }

    private func readout(_ text: String, _ identifier: String) -> some View {
        Text(verbatim: text).font(.caption2).foregroundStyle(Color.clear).frame(width: 2, height: 2).clipped()
            .allowsHitTesting(false).accessibilityIdentifier(identifier)
    }
}

/// U56 · A beat you can see: a bar at the top lights on every beat, brighter on the first.
private struct TabletBeatLight: View {
    let audio: AudioController

    var body: some View {
        let position = Int(audio.tick)
        let beat = (position % barTicks) / ppq
        let phase = Double(position % ppq) / Double(ppq)
        Rectangle()
            .fill(beat == 0 ? Color.mint : Color.harmony)
            .opacity(max(0, 1 - phase * 2.5))
            .frame(height: beat == 0 ? 8 : 5)
            .ignoresSafeArea(edges: .top)
            .transaction { transaction in transaction.animation = nil }
            .accessibilityHidden(true)
    }
}

/// U58 · With VoiceOver on, each new bar is announced while playing (at most once per bar).
private struct TabletBarAnnouncer: View {
    let audio: AudioController
    @State private var announced = -1

    var body: some View {
        let bar = audio.playing ? Int(audio.tick) / barTicks + 1 : -1
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: bar) { _, value in
                guard value > 0, value != announced, UIAccessibility.isVoiceOverRunning else { return }
                announced = value
                UIAccessibility.post(notification: .announcement, argument: String(format: NSLocalizedString("Bar %lld", comment: "VoiceOver position"), value))
            }
    }
}

/// 58-LG · The floating bars: hierarchical text over glass; over Jam an ink backdrop, so the pads never show through.
struct TabletChrome: ViewModifier {
    let solid: Bool
    let edge: Edge.Set

    func body(content: Content) -> some View {
        content
            .foregroundStyle(.primary)
            .environment(\.luzSolidChrome, solid)
            .background { if solid { Color.ink.ignoresSafeArea(edges: edge) } }
    }
}
