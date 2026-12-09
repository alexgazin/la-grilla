import SwiftUI
import UIKit
import MusicDomain

/// 61 · The root of the studio (BUILD61_ARCHITECT §A4.1; group I owns `App/Tablet/**`). `StudioView.body` wraps its
/// view tree in this once: on an iPad window from 700 pt (`TabletLayout.decide`) it shows `TabletStudioView`; every
/// iPhone (Pro Max in landscape included) renders `phone`, today's tree, without even a geometry reader around it,
/// and so does every narrower iPad window.
struct TabletRoot<Phone: View>: View {
    let session: Session
    @ViewBuilder let phone: () -> Phone

    var body: some View {
        if TabletDevice.isPad { TabletPadRoot(session: session, phone: phone) } else { phone() }
    }
}

/// The iPad: the window's width picks the shell. Changing class (a resized window, rotation) swaps the tree; nothing
/// animates it (design §4.10).
private struct TabletPadRoot<Phone: View>: View {
    let session: Session
    let phone: () -> Phone

    var body: some View {
        GeometryReader { proxy in
            let width = Double(proxy.size.width)
            let layout = TabletLayout.decide(idiom: .pad, width: width, height: Double(proxy.size.height))
            shell(layout, width: width)
                .onChange(of: layout, initial: true) { _, value in TabletState.shared.layout = value }
        }
        .onChange(of: session.sheet != nil, initial: true) { _, open in TabletState.shared.sheetOpen = open }
    }

    @ViewBuilder private func shell(_ layout: TabletLayout, width: Double) -> some View {
        if layout.isTablet { TabletStudioView(session: session, layout: layout, width: width) } else { phone() }
    }
}

enum TabletDevice {
    /// iPad (and "Designed for iPad" on a Mac, which stays off in 61). Every iPhone answers false.
    @MainActor static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
}

/// What the tablet shell tells the workspaces: the class, the window width and the menu bar's requests. The default
/// is the iPhone's, so Grid, Jam and the Mixer read `.phone` everywhere outside the tablet shell.
struct TabletContext: Equatable, Sendable {
    var layout: TabletLayout = .phone
    var width: Double = 0
    var requests = TabletRequests()

    /// The inspector stands beside the canvas (window ≥ 1,000 pt) instead of opening as a sheet.
    var inspectorIsColumn: Bool { TabletLayout.inspectorIsColumn(layout: layout, width: width) }
    var grid: GridMetrics { GridMetrics.metrics(for: layout) }
}

/// Menu-bar commands that a workspace carries out (each a counter: a change is one request).
struct TabletRequests: Equatable, Sendable {
    var inspector = 0
    var zoomIn = 0
    var zoomOut = 0
    var deleteClip = 0
    var trackSound = 0
}

extension EnvironmentValues {
    /// 61 · I: the tablet shell's class and requests; `.phone` outside it.
    @Entry var tablet = TabletContext()
}

/// The state the menu bar shares with the shell. An `ObservableObject`, so the scene's `Commands` refresh with it.
@MainActor final class TabletState: ObservableObject {
    static let shared = TabletState()
    private static let dockKey = "tablet.keyboardDock"

    /// The tree on screen: `.phone` while a narrow iPad window shows the iPhone tree.
    @Published var layout: TabletLayout = .phone
    /// A sheet is open: the studio's commands rest, as the iPhone's hidden key commands do.
    @Published var sheetOpen = false
    /// "Play from the keyboard" (`jam.qwerty`): the letter keys play the dock, so S and F are notes, not commands.
    @Published var musicalTyping = false
    /// The keyboard dock under the canvas (⇧⌘K), remembered on this iPad.
    @Published var keyboardDock = UserDefaults.standard.bool(forKey: TabletState.dockKey) {
        didSet {
            UserDefaults.standard.set(keyboardDock, forKey: Self.dockKey)
            if !keyboardDock { musicalTyping = false }
        }
    }
    @Published private(set) var requests = TabletRequests()

    func request(_ change: (inout TabletRequests) -> Void) { change(&requests) }
}

extension Session {
    /// 61 · I: the track the keyboard dock plays and "Mute/Solo selected" act on: the drums in Jam, otherwise the
    /// selected melody, else the first melody, else the chords (the full-screen keyboard's choice).
    var tabletSelectedTrack: Track? {
        if tab == 1, let drums = project.tracks.first(where: { $0.role == .drums }) { return drums }
        return project.tracks.first { $0.id == noteTrackID && $0.role != .drums }
            ?? project.tracks.first { $0.role == .melody }
            ?? project.tracks.first { $0.role == .harmony }
    }

    /// The melodic track the keyboard dock plays (never the drums).
    var tabletKeyboardTrack: Track? {
        project.tracks.first { $0.id == noteTrackID && $0.role != .drums }
            ?? project.tracks.first { $0.role == .melody }
            ?? project.tracks.first { $0.role == .harmony }
    }
}
