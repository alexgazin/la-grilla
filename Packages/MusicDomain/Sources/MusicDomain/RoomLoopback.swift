import Foundation

// MARK: - 61 · The room's transport seam (BUILD61_ARCHITECT §A2.2, §B3; group J owns this file)
//
// The host and client state machines talk to a `RoomTransport`. The app's `NetworkRoomTransport` wraps
// Network.framework; tests and `--room-transport=loopback` use `RoomLoopback`, an in-memory pair. Group J grows the
// loopback into the convergence harness (a virtual clock with latency, jitter, bandwidth and disconnects).

/// One end of a connection: frames out, frames in, closed.
public protocol RoomTransport: AnyObject {
    /// Sends one frame on a stream (control frames pre-empt bulk chunks).
    func send(_ frame: Data, on stream: RoomStream)
    /// Called with every frame that arrives, in order per stream.
    var onReceive: ((Data, RoomStream) -> Void)? { get set }
    /// Called once when the other side or the network closes the connection.
    var onClose: (() -> Void)? { get set }
    func close()
}

/// An in-memory connection: what one end sends, the other receives at once, in order. Closing either end closes both.
public final class RoomLoopback: RoomTransport {
    public var onReceive: ((Data, RoomStream) -> Void)?
    public var onClose: (() -> Void)?
    private weak var peer: RoomLoopback?
    public private(set) var isClosed = false
    /// Frames sent per stream (tests read them).
    public private(set) var sent: [RoomStream: Int] = [:]

    private init() {}

    /// Two connected ends (host side, guest side).
    public static func pair() -> (RoomLoopback, RoomLoopback) {
        let a = RoomLoopback(), b = RoomLoopback()
        a.peer = b; b.peer = a
        return (a, b)
    }

    public func send(_ frame: Data, on stream: RoomStream) {
        guard !isClosed, let peer, !peer.isClosed, frame.count <= RoomProtocol.maximumFrameBytes else { return }
        sent[stream, default: 0] += 1
        peer.onReceive?(frame, stream)
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        onClose?()
        peer?.close()
    }
}
