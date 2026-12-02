import SwiftUI
import MusicDomain

/// 61 · The menu bar and ⌘ overlay on iPad (BUILD61_DESIGN §4.7; group I owns `App/Tablet/**`): File, Edit, Song,
/// Track, Transport, View and Room, titles in `Tablet.strings`. On iPad the hidden `StudioKeyCommands` buttons are
/// turned off so tests and Full Keyboard Access never see two "Undo"; on iPhone they stay as they are.
///
/// Step 0: no commands (the scene's `.commands` is wired in `LaGrillaApp`).
struct TabletCommands: Commands {
    let session: Session

    var body: some Commands { EmptyCommands() }
}
