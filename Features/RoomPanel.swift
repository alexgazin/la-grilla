import SwiftUI
import MusicDomain

/// 61 · The room panel (BUILD61_DESIGN §2.14; group J owns this file): status, participants, invite, host settings,
/// "Undo undoes only your own changes", leave or close, privacy. `Session.Sheet.roomPanel`, glass on a partial detent;
/// a side panel on iPad.
///
/// Step 0: the frame with Done.
struct RoomPanel: View {
    let session: Session

    var body: some View {
        NavigationStack {
            LuzEmptyState(symbol: "person.2.wave.2", title: RoomCopy.key("Undo undoes only your own changes."))
                .padding(16)
                .navigationTitle(RoomCopy.text("Room panel"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(RoomCopy.text("Done")) { session.sheet = nil }.accessibilityIdentifier("room-panel.done")
                    }
                }
        }
    }
}
