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
struct TabletCommands: Commands {
    let session: Session
    @ObservedObject private var state = TabletState.shared

    var body: some Commands {
        TabletSystemMenuCommands(session: session, state: state)
        TabletStudioMenuCommands(session: session, state: state)
    }
}

/// File, Edit and Help: our items in the system's menus.
private struct TabletSystemMenuCommands: Commands {
    let session: Session
    @ObservedObject var state: TabletState

    var body: some Commands {
        CommandGroup(replacing: .newItem) { TabletMenuItems(actions: [.newSong, .projects, .anySong], session: session, state: state) }
        CommandGroup(replacing: .saveItem) { TabletMenuItems(actions: [.savesOnItsOwn], session: session, state: state) }
        CommandGroup(replacing: .importExport) { TabletMenuItems(actions: [.export], session: session, state: state) }
        CommandGroup(replacing: .undoRedo) { TabletMenuItems(actions: [.undo, .redo, .repeatLast], session: session, state: state) }
        CommandGroup(after: .pasteboard) { TabletMenuItems(actions: [.copyBars, .pasteBars, .duplicate, .deleteClip], session: session, state: state) }
        CommandGroup(replacing: .help) { TabletMenuItems(actions: [.help], session: session, state: state) }
    }
}

/// Song, Track, Transport and Room, and our items in the system's View menu.
private struct TabletStudioMenuCommands: Commands {
    let session: Session
    @ObservedObject var state: TabletState

    var body: some Commands {
        CommandMenu(TabletCopy.text("Song")) { menu(.song) }
        CommandMenu(TabletCopy.text("Track")) { menu(.track) }
        CommandMenu(TabletCopy.text("Transport")) { menu(.transport) }
        CommandGroup(before: .sidebar) { menu(.view) }
        CommandMenu(TabletCopy.text("Room")) { menu(.room) }
    }

    private func menu(_ menu: TabletShortcut.Menu) -> TabletMenuItems {
        TabletMenuItems(actions: TabletShortcuts.menu(menu).map(\.action), session: session, state: state)
    }
}

/// The items of one group, on iPad only (every iPhone keeps its hidden key commands and gets none of these).
private struct TabletMenuItems: View {
    let actions: [TabletShortcut.Action]
    let session: Session
    @ObservedObject var state: TabletState

    var body: some View {
        if TabletDevice.isPad {
            ForEach(actions, id: \.self) { action in TabletMenuItem(shortcut: TabletShortcuts.shortcut(action), session: session, state: state) }
        }
    }
}

/// One menu item: its title, its key, when it rests and what it does.
private struct TabletMenuItem: View {
    let shortcut: TabletShortcut
    let session: Session
    @ObservedObject var state: TabletState

    var body: some View {
        Button(TabletCopy.text(shortcut.title)) { TabletCommandActions.perform(shortcut.action, session: session, state: state) }
            .keyboardShortcut(key)
            .disabled(resting)
    }

    /// The item's key. In a narrow window the iPhone tree's header keeps its own ⌘K (Search actions), so
    /// Commands… shows there without a key instead of a second ⌘K.
    private var key: KeyboardShortcut? {
        if shortcut.action == .commands && !state.layout.isTablet { return nil }
        return KeyboardShortcut(TabletKeys.equivalent(shortcut.key), modifiers: TabletKeys.modifiers(shortcut.modifiers))
    }

    private var resting: Bool {
        if shortcut.action == .help || shortcut.action == .savesOnItsOwn { return false }
        if state.sheetOpen { return true }
        if state.musicalTyping && shortcut.yieldsToMusicalTyping { return true }
        return TabletCommandActions.tabletOnly.contains(shortcut.action) && !state.layout.isTablet
    }
}

enum TabletKeys {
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

/// What each command does: the same calls as the studio's buttons and the iPhone's hidden key commands.
@MainActor enum TabletCommandActions {
    /// Carried out by the tablet shell's workspaces only.
    static let tabletOnly: Set<TabletShortcut.Action> = [.inspector, .keyboard, .zoomIn, .zoomOut, .deleteClip, .trackSound]

    static func perform(_ action: TabletShortcut.Action, session: Session, state: TabletState) {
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
        case .deleteClip: state.request { requests in requests.deleteClip += 1 }
        case .commands: session.sheet = .commands
        case .tempo: session.openProjectSettings()
        case .mastering: session.presentEditor(.master)
        case .muteSelected: toggle(session, solo: false)
        case .soloSelected: toggle(session, solo: true)
        case .trackSound: state.request { requests in requests.trackSound += 1 }
        default: performStudio(action, session: session, state: state)
        }
    }

    private static func performStudio(_ action: TabletShortcut.Action, session: Session, state: TabletState) {
        switch action {
        case .playStop: session.togglePlay()
        case .drumTake: session.tab = 1; session.record()
        case .loop: session.setLoop(enabled: !session.loop)
        case .backToStart: session.rewind()
        case .barBack: moveBar(session, by: -1)
        case .barForward: moveBar(session, by: 1)
        case .grid: session.tab = 0
        case .jam: session.tab = 1
        case .mixer: session.tab = 2
        case .inspector: state.request { requests in requests.inspector += 1 }
        case .keyboard: state.keyboardDock.toggle()
        case .zoomIn: state.request { requests in requests.zoomIn += 1 }
        case .zoomOut: state.request { requests in requests.zoomOut += 1 }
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
