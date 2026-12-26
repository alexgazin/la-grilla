import SwiftUI
import UIKit
import MusicDomain

/// 61 · The menu bar and ⌘ overlay on iPad (BUILD61_DESIGN §4.7; group I owns `App/Tablet/**`): File, Edit, Song,
/// Track, Transport, View, Room and Help, from `TabletShortcuts` (one key per command, titles in `Tablet.strings`).
/// On iPad the hidden `StudioKeyCommands` buttons are off, so tests and Full Keyboard Access never see two "Undo";
/// on iPhone they stay as they are and these menus stay empty.
///
/// Like the hidden buttons, the studio's commands rest while a sheet is open (text fields keep their own keys), and
/// the letters musical typing plays (S, F) are off while "Play from the keyboard" is on. Commands that only the
/// tablet shell carries out (inspector, keyboard dock, zoom, delete clip) are off in a narrow window.
///
/// 66 (December 2026 guidelines report, HIG The menu bar): the menus never change their items, they disable them;
/// every item is also on screen (`TabletStudioView`'s bars, sidebar and the Grid's quick entry). New here: the Chords
/// menu (1–7 write the key's chords in the Grid), View › Songs and parts (⌃⌘S) and File › Open in a new window (⌥⌘N).
/// The system's Format menu is gone: La Grilla has no styled text, and its Bold, Italic (⌘I), Bigger (⌘+) and
/// Smaller (⌘−) sat before View with the same keys as Inspector and Zoom. In a window that shows a song's card (the
/// studio is in another window, `TabletWindows`) the studio's commands rest.
struct TabletCommands: Commands {
    let session: Session
    @ObservedObject private var state = TabletState.shared
    /// The key window holds the studio; nil until a window says (then the commands act, as before build 66).
    @FocusedValue(\.tabletHoldsStudio) private var holdsStudio

    var body: some Commands {
        CommandGroup(replacing: .textFormatting) {}
        TabletSystemMenuCommands(context: context)
        TabletStudioMenuCommands(context: context)
    }

    private var context: TabletMenuContext { TabletMenuContext(session: session, state: state, away: holdsStudio == false) }
}

/// What every item needs: the session, the shell's state and whether the key window shows a song's card. Each item
/// observes `TabletState.shared` itself, as before.
private struct TabletMenuContext {
    let session: Session
    let state: TabletState
    let away: Bool
}

/// File, Edit and Help: our items in the system's menus.
private struct TabletSystemMenuCommands: Commands {
    let context: TabletMenuContext

    var body: some Commands {
        CommandGroup(replacing: .newItem) { TabletMenuItems(actions: [.newSong, .newWindow, .projects, .anySong], context: context) }
        CommandGroup(replacing: .saveItem) { TabletMenuItems(actions: [.savesOnItsOwn], context: context) }
        CommandGroup(replacing: .importExport) { TabletMenuItems(actions: [.export], context: context) }
        CommandGroup(replacing: .undoRedo) { TabletMenuItems(actions: [.undo, .redo, .repeatLast], context: context) }
        CommandGroup(after: .pasteboard) { TabletMenuItems(actions: [.copyBars, .pasteBars, .duplicate, .deleteClip], context: context) }
        CommandGroup(replacing: .help) { TabletMenuItems(actions: [.help], context: context) }
    }
}

/// Song, Chords, Track, Transport and Room, and our items in the system's View menu.
private struct TabletStudioMenuCommands: Commands {
    let context: TabletMenuContext

    var body: some Commands {
        CommandMenu(TabletCopy.text("Song")) { menu(.song) }
        CommandMenu(TabletCopy.text("Chords")) { menu(.chords) }
        CommandMenu(TabletCopy.text("Track")) { menu(.track) }
        CommandMenu(TabletCopy.text("Transport")) { menu(.transport) }
        // Our View items take the place of the system's sidebar group: its Show Sidebar has the same ⌃⌘S as Songs and
        // parts, and UIKit ends the app at launch on two items with one key in one menu ("Replacement elements contain
        // duplicates"). Songs and parts shows and hides the same sidebar.
        CommandGroup(replacing: .sidebar) { menu(.view) }
        CommandMenu(TabletCopy.text("Room")) { menu(.room) }
    }

    private func menu(_ menu: TabletShortcut.Menu) -> TabletMenuItems {
        TabletMenuItems(actions: TabletShortcuts.menu(menu).map(\.action), context: context)
    }
}

/// The items of one group, on iPad only (every iPhone keeps its hidden key commands and gets none of these).
private struct TabletMenuItems: View {
    let actions: [TabletShortcut.Action]
    let context: TabletMenuContext

    var body: some View {
        if TabletDevice.isPad {
            ForEach(actions, id: \.self) { action in
                if action == .newWindow {
                    TabletNewWindowItem(shortcut: TabletShortcuts.shortcut(action), context: context)
                } else {
                    TabletMenuItem(shortcut: TabletShortcuts.shortcut(action), context: context)
                }
            }
        }
    }
}

/// One menu item: its title, its key, when it rests and what it does.
private struct TabletMenuItem: View {
    let shortcut: TabletShortcut
    let context: TabletMenuContext
    @ObservedObject private var state = TabletState.shared

    var body: some View {
        Button(TabletCopy.text(shortcut.title)) { TabletCommandActions.perform(shortcut.action, session: context.session, state: context.state) }
            .keyboardShortcut(TabletKeys.shortcut(shortcut, layout: context.state.layout))
            .buttonRepeatBehavior(TabletKeys.repeating(shortcut))
            .disabled(TabletKeys.resting(shortcut, context: context))
    }
}

/// 66 · File › Open in a new window (⌥⌘N): the song on screen in a window of its own, which takes the studio
/// (`TabletWindows`). Off where the system shows one window (`supportsMultipleScenes`).
private struct TabletNewWindowItem: View {
    let shortcut: TabletShortcut
    let context: TabletMenuContext
    @ObservedObject private var state = TabletState.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(TabletCopy.text(shortcut.title)) { TabletWindows.shared.open(context.session.project.id, with: openWindow) }
            .keyboardShortcut(TabletKeys.shortcut(shortcut, layout: context.state.layout))
            .buttonRepeatBehavior(TabletKeys.repeating(shortcut))
            .disabled(TabletKeys.resting(shortcut, context: context) || !UIApplication.shared.supportsMultipleScenes)
    }
}

enum TabletKeys {
    /// The item's key. In a narrow window the iPhone tree's header keeps its own ⌘K (Search actions), so
    /// Commands… shows there without a key instead of a second ⌘K.
    @MainActor static func shortcut(_ shortcut: TabletShortcut, layout: TabletLayout) -> KeyboardShortcut? {
        if shortcut.action == .commands && !layout.isTablet { return nil }
        return KeyboardShortcut(equivalent(shortcut.key), modifiers: modifiers(shortcut.modifiers))
    }

    /// 84: a held key goes on only where that makes sense (`repeatsWhileHeld`); the system's default is to repeat.
    static func repeating(_ shortcut: TabletShortcut) -> ButtonRepeatBehavior {
        // For one UI test: the menu bar is not told, and `TabletPress` alone keeps one press to one command.
        if Luz.uiTesting, ProcessInfo.processInfo.arguments.contains("--system-key-repeat") { return .automatic }
        return shortcut.action.repeatsWhileHeld ? .enabled : .disabled
    }

    /// When an item is disabled (never hidden): Help and "Saves on its own" always answer; the rest wait while a sheet
    /// is open or the key window shows a song's card, S and F are notes while the keyboard plays, the tablet
    /// shell's own commands are off in a narrow window, and the number keys write chords in the Grid only.
    @MainActor fileprivate static func resting(_ shortcut: TabletShortcut, context: TabletMenuContext) -> Bool {
        let state = context.state
        if shortcut.action == .help || shortcut.action == .savesOnItsOwn { return false }
        if context.away || state.sheetOpen { return true }
        if state.musicalTyping && shortcut.yieldsToMusicalTyping { return true }
        if shortcut.action.degree != nil && state.workspace != 0 { return true }
        return TabletCommandActions.tabletOnly.contains(shortcut.action) && !state.layout.isTablet
    }

    static func equivalent(_ key: TabletShortcut.Key) -> KeyEquivalent {
        switch key {
        case .character(let character): KeyEquivalent(character)
        case .space: .space
        case .returnKey: .return
        case .delete: .delete
        case .leftArrow: .leftArrow
        case .rightArrow: .rightArrow
        }
    }

    static func modifiers(_ modifiers: Set<TabletShortcut.Modifier>) -> EventModifiers {
        var result: EventModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.control) { result.insert(.control) }
        return result
    }
}

/// 84 · One press of a panel's key, one command. iPadOS repeats the command of a held key, and a key let go while the
/// studio is still opening the panel counts as held: one ⌘I opened the inspector and closed it again.
/// `buttonRepeatBehavior` asks the menu bar not to; this holds whether or not the menu bar listens, and for any other
/// second run of the same press.
@MainActor enum TabletPress {
    /// What a second run takes back, and nobody presses twice in half a second. Space, M, S, the number keys, ⌘D and
    /// paste are not here: two quick presses of those are two commands.
    private static let once: Set<TabletShortcut.Action> = [.inspector, .sidebar, .keyboard, .drumTake, .loop, .focusSection]
    private static var held: TabletShortcut.Action?
    private static var release: Task<Void, Never>?

    /// Whether `action` has already run for this press. Any other command ends the hold.
    static func repeats(_ action: TabletShortcut.Action) -> Bool {
        release?.cancel()
        let again = held == action
        held = once.contains(action) ? action : nil
        guard held != nil else { return false }
        // Four short waits, not one long one: a main thread busy with the panel uses up only one of them, and the
        // repeat that waited behind it is the next thing to run.
        release = Task {
            for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)) }
            if !Task.isCancelled { held = nil }
        }
        return again
    }
}

/// 84 · For UI tests only: what the menu bar did with the keys, in the shell's readouts. `carriedOut` counts the
/// commands, `heldBack` the runs that belonged to a press already carried out (`TabletPress`), `recent` names the last
/// eight with their time in milliseconds ("-" in front: held back). With `--busy-after-command` each command also holds
/// the main thread for 1.5 s before it sleeps, as a screen that is slow to open does; the key then counts as held
/// although it was let go.
@MainActor final class TabletCommandProbe: ObservableObject {
    static let shared = TabletCommandProbe()
    @Published private(set) var carriedOut = 0
    @Published private(set) var heldBack = 0
    @Published private(set) var recent: [String] = []
    private let start = ContinuousClock.now
    private let busy = ProcessInfo.processInfo.arguments.contains("--busy-after-command")

    func note(_ action: TabletShortcut.Action, heldBack again: Bool) {
        guard Luz.uiTesting else { return }
        let time = Int((ContinuousClock.now - start) / .milliseconds(1))
        recent = Array((recent + ["\(again ? "-" : "")\(action.rawValue) \(time)"]).suffix(8))
        if again { heldBack += 1; return }
        carriedOut += 1
        guard busy else { return }
        let stall = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 0) { _, _ in
            Thread.sleep(forTimeInterval: 1.5)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), stall, .commonModes)
    }
}

/// What each command does: the same calls as the studio's buttons and the iPhone's hidden key commands.
@MainActor enum TabletCommandActions {
    /// Carried out by the tablet shell's workspaces only.
    static let tabletOnly: Set<TabletShortcut.Action> = [.inspector, .keyboard, .zoomIn, .zoomOut, .deleteClip, .trackSound, .sidebar,
                                                         .degree1, .degree2, .degree3, .degree4, .degree5, .degree6, .degree7]

    /// The shell's requests (`TabletRequestCenter`, which the menu bar does not observe).
    private static func request(_ change: (inout TabletRequests) -> Void) { TabletRequestCenter.shared.request(change) }

    static func perform(_ action: TabletShortcut.Action, session: Session, state: TabletState) {
        let again = TabletPress.repeats(action)
        TabletCommandProbe.shared.note(action, heldBack: again)
        if again { return }
        if let degree = action.degree {
            request { requests in requests.chordDegree = degree; requests.chord += 1 }
            return
        }
        switch action {
        case .newSong: session.sheet = .newProject
        case .projects: session.sheet = .projects
        case .anySong: session.presentEditor(.stems)
        case .export: session.finishTake(); session.exportTake = nil; session.sheet = .export
        case .savesOnItsOwn: session.showToast(TabletCopy.text("Saves on its own"))
        case .undo: session.undo()
        case .redo: session.redo()
        case .repeatLast: session.run(.repeatLast)
        case .copyBars: copyBars(session)
        case .pasteBars: pasteBars(session)
        case .duplicate: duplicateSection(session)
        case .deleteClip: request { requests in requests.deleteClip += 1 }
        case .commands: session.sheet = .commands
        case .tempo: session.openProjectSettings()
        case .mastering: session.presentEditor(.master)
        case .muteSelected: toggle(session, solo: false)
        case .soloSelected: toggle(session, solo: true)
        case .trackSound: request { requests in requests.trackSound += 1 }
        default: performStudio(action, session: session, state: state)
        }
    }

    private static func performStudio(_ action: TabletShortcut.Action, session: Session, state: TabletState) {
        switch action {
        case .playStop: session.togglePlay()
        case .drumTake: session.tab = 1; session.record()
        case .loop: session.toggleLoop()
        case .backToStart: session.rewind()
        case .barBack: moveBar(session, by: -1)
        case .barForward: moveBar(session, by: 1)
        case .grid: session.tab = 0
        case .jam: session.tab = 1
        case .mixer: session.tab = 2
        case .inspector: request { requests in requests.inspector += 1 }
        case .sidebar: request { requests in requests.sidebar += 1 }
        case .keyboard: state.keyboardDock.toggle()
        case .zoomIn: request { requests in requests.zoomIn += 1 }
        case .zoomOut: request { requests in requests.zoomOut += 1 }
        case .focusSection: session.toggleFocus()
        case .roomPanel: session.presentEditor(session.roomObserver == nil ? .room : .roomPanel)
        case .karaoke: session.presentEditor(.karaoke)
        case .practice: session.presentEditor(.practicePlayer)
        case .help: session.presentEditor(.help)
        default: break
        }
    }

    /// ← and →: the playhead a bar back or forward, inside the song.
    private static func moveBar(_ session: Session, by bars: Int) {
        guard !session.recording, !session.armed, !session.performance.contextActive else { return }
        let current = max(0, Int(session.audio.tick)) / barTicks
        let last = max(0, session.project.length / barTicks - 1)
        session.audio.seek(min(last, max(0, current + bars)) * barTicks)
    }

    /// Mute or solo the selected track (the drums in Jam), one edit like the mixer's switches.
    private static func toggle(_ session: Session, solo: Bool) {
        guard !session.recording, !session.armed, let track = session.tabletSelectedTrack,
              let index = session.project.tracks.firstIndex(where: { $0.id == track.id }) else { return }
        session.mixerImmediate { project in
            if solo { project.tracks[index].solo.toggle() } else { project.tracks[index].mute.toggle() }
        }
    }

    /// The part's bars, as the section menu's Copy: its chords, else its beat, else its melody.
    private static func copyBars(_ session: Session) {
        let section = session.section
        let kinds: [MusicClipboard.Kind] = [.chords, .beat, .melody]
        guard let value = kinds.lazy.compactMap({ kind in MusicClipboard.copy(kind, section: section, from: session.project) }).first,
              let data = try? JSONEncoder().encode(value) else {
            session.message = "There is no music of that kind in this section."
            return
        }
        UIPasteboard.general.setData(data, forPasteboardType: MusicClipboard.pasteboardType)
        session.showToast("Copied")
    }

    private static func pasteBars(_ session: Session) {
        guard let data = UIPasteboard.general.data(forPasteboardType: MusicClipboard.pasteboardType),
              let value = try? JSONDecoder().decode(MusicClipboard.self, from: data) else { return }
        let id = session.section.id
        session.edit { project in
            guard let target = project.sections.first(where: { $0.id == id }) else { return }
            try value.paste(into: target, project: &project)
        }
        session.showToast("Pasted")
    }

    /// ⌘D: the selected part again, after itself (the command field's "Duplicate section").
    private static func duplicateSection(_ session: Session) {
        guard !session.recording, !session.armed else { return }
        let current = session.section
        session.edit { project in try project.duplicateSection(current.id, name: String((current.name + " 2").prefix(120))) }
    }
}
