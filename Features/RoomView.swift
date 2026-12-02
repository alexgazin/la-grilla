import SwiftUI
import MusicDomain

/// 61 · The room nearby (BUILD61_DESIGN §2.2–§2.4; group J owns this file): the intro before the local network prompt,
/// create or join, the code and admission. `Session.Sheet.room`, `.large`, `.content`.
///
/// Step 0: the empty "nearby" state and Done; nothing browses, so no system prompt can appear.
struct RoomView: View {
    let session: Session

    var body: some View {
        NavigationStack {
            ScrollView {
                LuzEmptyState(symbol: "dot.radiowaves.left.and.right", title: RoomCopy.key("No one nearby yet"),
                              detail: RoomCopy.key("Only this room: devices connect directly, with no internet or accounts. Only participants get the notes, edits and sounds. The connection is encrypted with a key from the code."),
                              art: "empty-room")
                    .padding(16)
            }
            .navigationTitle(RoomCopy.text("Room nearby"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(RoomCopy.text("Done")) { session.sheet = nil }
                }
            }
        }
    }
}
