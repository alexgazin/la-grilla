import SwiftUI
import MusicDomain

/// 61 · The room strip under the studio header (BUILD61_DESIGN §2.5; group J owns this file): participant badges,
/// the room's name and status, one button that opens the room panel. Its own glass capsule inside the top bar's
/// container, never interactive glass; solid over Jam.
///
/// Step 0: empty (no room), so the top bar is exactly as before.
struct RoomStrip: View {
    let session: Session

    var body: some View { EmptyView() }
}

/// 61 · The room's banners in the studio (design §2.11, §2.15): offline and retrying, the host away, the room closed
/// while you were away. Group J fills it; empty without a room.
struct RoomNotices: View {
    let session: Session

    var body: some View { EmptyView() }
}
