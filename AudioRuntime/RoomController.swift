import Foundation
import MusicDomain

/// 61 · The room's controller on the session (BUILD61_ARCHITECT §A2; group J owns this file): it becomes
/// `Session.roomObserver`, runs the host or client state machine over `NetworkRoomTransport` (or `RoomLoopback` under
/// `--room-transport=loopback`), and drives the render front's scheduled start for the shared transport.
extension Session {
    /// A room link (`lagrilla://room#<roomID>.<fingerprint>.<token>`, the host's QR code) from `LaGrillaApp.onOpenURL`:
    /// it waits in `pendingRoomLink` and the room screen joins with it. Step 0: it opens the room screen.
    func openRoomLink(_ url: URL) async {
        pendingRoomLink = url
        sheet = .room
    }
}
