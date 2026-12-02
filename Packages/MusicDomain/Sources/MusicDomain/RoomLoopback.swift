import Foundation

// MARK: - 61 · The room's transport seam (BUILD61_ARCHITECT §A2.2, §B3; group J owns this file)
//
// The host and client state machines talk to a `RoomTransport`. The app's `NetworkRoomTransport` wraps
// Network.framework; tests and `--room-transport=loopback` use `RoomLoopback`, an in-memory pair, or
// `RoomVirtualNetwork`, the convergence harness: a virtual clock with latency, jitter, bandwidth and disconnects.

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

/// A seeded random generator (SplitMix64), so every simulated run repeats.
public struct RoomRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A virtual network: one clock, links with one-way latency, jitter, bandwidth and disconnects. Events run in time
/// order; frames on one link arrive in the order they were sent (TCP).
public final class RoomVirtualNetwork {
    public private(set) var now = 0.0
    private var queue: [(time: Double, order: Int, action: () -> Void)] = []
    private var order = 0
    public var random: RoomRandom
    /// Frames delivered, for tests.
    public private(set) var delivered = 0

    public init(seed: UInt64 = 61) { random = RoomRandom(seed: seed) }

    public func schedule(after delay: Double, _ action: @escaping () -> Void) {
        let time = now + max(0, delay)
        order += 1
        let entry = (time: time, order: order, action: action)
        // Binary search for the insertion point (stable for equal times).
        var low = 0, high = queue.count
        while low < high {
            let mid = (low + high) / 2
            if queue[mid].time < time || (queue[mid].time == time && queue[mid].order < entry.order) { low = mid + 1 } else { high = mid }
        }
        queue.insert(entry, at: low)
    }

    /// Runs every event up to `time` and leaves the clock there.
    public func run(until time: Double) {
        while let first = queue.first, first.time <= time {
            queue.removeFirst()
            now = max(now, first.time)
            first.action()
        }
        now = max(now, time)
    }

    /// Runs `step` every `interval` seconds (host and client ticks) until `time`.
    public func run(until time: Double, every interval: Double, _ step: () -> Void) {
        while now < time {
            run(until: min(time, now + interval))
            step()
        }
    }

    public var isQuiet: Bool { queue.isEmpty }

    public func uniform(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &random) }

    /// A connection whose frames take `latency` (± `jitter`) one way plus their size over `bandwidth` (bytes/s).
    public func connect(latency: Double = 0.002, jitter: Double = 0.001, bandwidth: Double? = 12_500_000) -> (RoomSimulatedEnd, RoomSimulatedEnd) {
        let a = RoomSimulatedEnd(network: self, latency: latency, jitter: jitter, bandwidth: bandwidth)
        let b = RoomSimulatedEnd(network: self, latency: latency, jitter: jitter, bandwidth: bandwidth)
        a.peer = b; b.peer = a
        return (a, b)
    }

    fileprivate func count() { delivered += 1 }
}

/// One end of a simulated connection.
public final class RoomSimulatedEnd: RoomTransport {
    public var onReceive: ((Data, RoomStream) -> Void)?
    public var onClose: (() -> Void)?
    fileprivate weak var peer: RoomSimulatedEnd?
    private weak var network: RoomVirtualNetwork?
    public var latency: Double, jitter: Double, bandwidth: Double?
    private var lastArrival = 0.0
    public private(set) var isClosed = false
    /// Bytes sent, for tests.
    public private(set) var bytesSent = 0

    init(network: RoomVirtualNetwork, latency: Double, jitter: Double, bandwidth: Double?) {
        self.network = network; self.latency = latency; self.jitter = jitter; self.bandwidth = bandwidth
    }

    public func send(_ frame: Data, on stream: RoomStream) {
        guard !isClosed, let network, let peer, !peer.isClosed, frame.count <= RoomProtocol.maximumFrameBytes else { return }
        bytesSent += frame.count
        let wire = bandwidth.map { Double(frame.count + 6) / $0 } ?? 0
        let arrival = max(lastArrival, network.now + max(0, latency + network.uniform(-jitter...jitter)) + wire)
        lastArrival = arrival
        network.schedule(after: arrival - network.now) { [weak peer, weak network] in
            guard let peer, !peer.isClosed else { return }
            network?.count()
            peer.onReceive?(frame, stream)
        }
    }

    /// An orderly close: the other end hears it after the frames already on their way (TCP's FIN follows the data).
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        let peer = self.peer
        if let network { network.schedule(after: max(lastArrival, network.now + latency) - network.now) { peer?.closeLocally() } }
        onClose?()
    }

    /// The network drops: both ends notice at once (Wi-Fi gone, app suspended).
    public func drop() {
        guard !isClosed else { return }
        closeLocally()
        peer?.closeLocally()
    }

    fileprivate func closeLocally() {
        guard !isClosed else { return }
        isClosed = true
        onClose?()
    }
}
