import SwiftUI
import UIKit
import LocalAuthentication
import MusicDomain

// 66 · A window per song on iPad (December 2026 guidelines report; HIG Windows; WWDC25 session 208: "create a window
// for each document" and name it after the document). There is one audio engine and one `Session`
// (BUILD61_ARCHITECT A4.1), so one window at a time holds the studio (`TabletWindowRoster`); every other window shows
// its own song, named in its title, with "Work on it here". Windows remember their song (`WindowGroup(for:)` and
// `@SceneStorage`), so the system restores them. On iPhone, and wherever the system shows one window, the one window
// always holds the studio: the iPhone's tree and its launch work are what they were.

/// The key window holds the studio (the menu bar's studio commands rest in a window that shows a card).
struct TabletHoldsStudioKey: FocusedValueKey { typealias Value = Bool }

extension FocusedValues {
    var tabletHoldsStudio: Bool? {
        get { self[TabletHoldsStudioKey.self] }
        set { self[TabletHoldsStudioKey.self] = newValue }
    }
}

@MainActor @Observable final class TabletWindows {
    static let shared = TabletWindows()
    /// The song windows' `WindowGroup` id (`openWindow(id:value:)`).
    static let songWindow = "song"

    private(set) var roster = TabletWindowRoster()
    /// Songs just opened in a new window: that window takes the studio when it appears.
    @ObservationIgnored private var opening: Set<UUID> = []
    /// Each window's scene session, to notice a window that closed.
    @ObservationIgnored private var scenes: [String: String] = [:]
    @ObservationIgnored private var launched = false

    /// Several windows at once: iPad with the system's multiple windows. Elsewhere one window holds the studio always.
    var several: Bool { TabletDevice.isPad && UIApplication.shared.supportsMultipleScenes }

    func holdsStudio(_ token: String, main: Bool) -> Bool { !several || roster.holdsStudio(token, main: main) }

    /// The launch's one-time work (fixtures, packs, diagnostics, What's New) runs in the first window that holds the
    /// studio, not again when the studio moves to another window.
    func launchOnce() -> Bool {
        if launched { return false }
        launched = true
        return true
    }

    /// File › Open in a new window, and the sidebar's song menu.
    func open(_ song: UUID, with openWindow: OpenWindowAction) {
        guard several else { return }
        opening.insert(song)
        openWindow(id: Self.songWindow, value: song)
    }

    /// Whether this song's window was opened just now (it then takes the studio, once).
    func takeOpening(_ song: UUID?) -> Bool {
        guard let song else { return false }
        return opening.remove(song) != nil
    }

    func appear(_ token: String) { update { $0.connect(token) } }

    /// A window came to the front. If the studio's window is gone (closed, or its scene disconnected), this one takes it.
    func activate(_ token: String) {
        if let live = roster.live, live != token, !connected(live) { update { $0.disconnect(live) } }
        update { $0.activate(token) }
    }

    func claim(_ token: String) { update { $0.claim(token) } }

    /// "Work on it here": the window takes the studio and opens its song (a private song asks Face ID or the passcode
    /// first, as in Projects).
    func workHere(_ token: String, song: UUID?, session: Session) {
        guard let song, TabletPrivateSongs.contains(song) else { take(token, song: song, session: session); return }
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: NSLocalizedString("Open a private project", comment: "Face ID reason")) { ok, _ in
            guard ok else { return }
            Task { @MainActor in TabletWindows.shared.take(token, song: song, session: session) }
        }
    }

    private func take(_ token: String, song: UUID?, session: Session) {
        claim(token)
        if let song, song != session.project.id { Task { await session.openStored(song) } }
    }

    func attach(_ token: String, scene: String) { if scenes[token] != scene { scenes[token] = scene } }

    /// A scene disconnected (its window closed): when it held the studio, the window most recently in front takes it.
    func disconnected(_ scene: String) {
        guard let token = scenes.first(where: { $0.value == scene })?.key else { return }
        scenes[token] = nil
        update { $0.disconnect(token) }
    }

    private func connected(_ token: String) -> Bool {
        guard let scene = scenes[token] else { return true }
        return UIApplication.shared.connectedScenes.contains { $0.session.persistentIdentifier == scene }
    }

    /// Changes the roster only when it changes, so the windows re-render only then.
    private func update(_ change: (inout TabletWindowRoster) -> Void) {
        var next = roster
        change(&next)
        if next != roster { roster = next }
    }
}

/// Every window's root: the studio where this window holds it, otherwise this window's song.
struct TabletSceneRoot<Studio: View>: View {
    let session: Session
    /// A song window's song (`WindowGroup(id: "song", for: UUID.self)`); nil in the app's main window, which keeps
    /// its song in scene storage.
    var song: Binding<UUID?>? = nil
    @ViewBuilder let studio: () -> Studio
    @SceneStorage("tablet.window.token") private var storedToken = ""
    @SceneStorage("tablet.window.song") private var storedSong = ""
    @State private var freshToken = UUID().uuidString
    @Environment(\.scenePhase) private var phase
    private var windows: TabletWindows { TabletWindows.shared }

    private var token: String { storedToken.isEmpty ? freshToken : storedToken }
    private var holds: Bool { windows.holdsStudio(token, main: song == nil) }
    private var songID: UUID? { song?.wrappedValue ?? UUID(uuidString: storedSong) }

    var body: some View {
        content
            .background { TabletSceneBridge(title: title) { scene in windows.attach(token, scene: scene) } }
            .focusedSceneValue(\.tabletHoldsStudio, holds)
            // Links, files and Siri go to the window with the studio (its `onOpenURL`), never to a new window.
            .handlesExternalEvents(preferring: holds ? ["*"] : [], allowing: holds ? ["*"] : [])
            .onAppear(perform: appear)
            .onChange(of: phase) { _, phase in if phase == .active { activate() } }
            .onChange(of: holds ? session.project.id : nil, initial: true) { _, id in if let id { remember(id) } }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)) { notification in
                if let scene = notification.object as? UIScene { windows.disconnected(scene.session.persistentIdentifier) }
            }
    }

    @ViewBuilder private var content: some View {
        if holds { studio() } else { TabletSongCard(session: session, song: songID, work: workHere) }
    }

    /// The window's name in the app switcher and the window list: its song.
    private var title: String {
        if holds { return session.displayProject.name }
        return session.entries.first { $0.id == songID }?.summary?.name ?? "La Grilla"
    }

    private func appear() {
        if storedToken.isEmpty { storedToken = freshToken }
        guard windows.several else { return }
        windows.appear(token)
        takeOpening()
    }

    private func activate() {
        guard windows.several else { return }
        windows.activate(token)
        takeOpening()
    }

    /// A window opened for a song just now takes the studio and opens its song.
    private func takeOpening() {
        guard windows.takeOpening(songID) else { return }
        windows.claim(token)
        if let target = songID, target != session.project.id { Task { await session.openStored(target) } }
    }

    /// The window with the studio keeps the song it shows (restored with the window).
    private func remember(_ id: UUID) {
        if let song {
            if song.wrappedValue != id { song.wrappedValue = id }
        } else if storedSong != id.uuidString {
            storedSong = id.uuidString
        }
    }

    private func workHere() { windows.workHere(token, song: songID, session: session) }
}

/// Songs kept behind Face ID or the passcode (Projects' "projects.private").
enum TabletPrivateSongs {
    static func contains(_ id: UUID) -> Bool {
        (UserDefaults.standard.string(forKey: "projects.private") ?? "").split(separator: ",").contains { $0 == id.uuidString }
    }
}

/// A window without the studio: its song's name, tempo, key and length, and "Work on it here".
private struct TabletSongCard: View {
    let session: Session
    let song: UUID?
    let work: () -> Void

    private var summary: ProjectSummary? { session.entries.first { $0.id == song }?.summary }

    var body: some View {
        VStack(spacing: 18) {
            StudioMark().frame(width: 56, height: 56).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(verbatim: name).font(StudioTypography.title).multilineTextAlignment(.center).lineLimit(2)
                    .accessibilityIdentifier("window.song")
                if let details { Text(verbatim: details).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }
            Text(TabletCopy.text("The studio is open in another window.")).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: work) {
                Text(TabletCopy.text("Work on it here")).font(.headline).foregroundStyle(Color.ink)
                    .padding(.horizontal, 22).frame(minHeight: 50)
                    .background(Color.mint, in: Capsule())
                    .contentShape(.hoverEffect, Capsule())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityIdentifier("window.continue")
        }
        .padding(24)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ink)
        .foregroundStyle(Color.studioText)
        .tint(.mint)
    }

    private var name: String { summary?.name ?? (song == nil || song == session.project.id ? session.displayProject.name : "La Grilla") }

    private var details: String? {
        guard let summary else { return nil }
        let key = MusicalNotation.pitchClassName(summary.keyRoot, keyRoot: summary.keyRoot, minor: summary.minor) + " "
            + NSLocalizedString(summary.minor ? "minor" : "major", comment: "Key mode")
        let tempo = String(format: NSLocalizedString("%lld BPM", comment: "Tempo"), Int(summary.bpm))
        return [tempo, key, TabletCopy.format("%lld bars", summary.bars)].joined(separator: " · ")
    }
}

/// Reaches the window's scene: its title (the song's name) and its session id (to notice the window closing).
private struct TabletSceneBridge: UIViewRepresentable {
    let title: String
    let attach: (String) -> Void

    func makeUIView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: BridgeView, context: Context) {
        view.title = title
        view.attach = attach
        view.apply()
    }

    final class BridgeView: UIView {
        var title = ""
        var attach: ((String) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            guard let scene = window?.windowScene else { return }
            if scene.title != title { scene.title = title }
            attach?(scene.session.persistentIdentifier)
        }
    }
}
