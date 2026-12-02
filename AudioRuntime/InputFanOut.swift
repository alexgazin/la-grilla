import Foundation
import Synchronization

/// 60 · Voice 2.0 (group G, architect A11.4): one input graph, shared. The vocal studio's sink node (group A's
/// `MonitorInput`) calls `push` from its real-time block; listeners (hands-free speech) register a slot and drain
/// it on their own worker. Four fixed slots, each a single-producer single-consumer float ring of mono samples at
/// the device rate: the push does only atomics and bounded copies (no allocation, lock, I/O or logging).
final class InputFanOut: @unchecked Sendable {
    static let shared = InputFanOut()
    static let slots = 4
    /// 4 s at 48 kHz per slot.
    static let ringFrames = 1 << 18

    private final class Slot: @unchecked Sendable {
        let buffer: UnsafeMutablePointer<Float>
        let active = Atomic<Bool>(false)
        let writeIndex = Atomic<Int>(0)
        let readIndex = Atomic<Int>(0)
        let rate = Atomic<Int>(48_000)
        let dropped = Atomic<Int>(0)
        init() {
            buffer = .allocate(capacity: InputFanOut.ringFrames)
            buffer.initialize(repeating: 0, count: InputFanOut.ringFrames)
        }
        deinit { buffer.deallocate() }
    }

    private let slots: [Slot] = (0..<InputFanOut.slots).map { _ in Slot() }
    /// Bumped whenever a slot opens or closes, so the producer can skip the loop when nobody listens.
    private let listeners = Atomic<Int>(0)

    /// Real-time safe: copies a mono block into every active slot. Interleaved stereo is folded to mono.
    func push(_ samples: UnsafePointer<Float>, frames: Int, channels: Int = 1, rate: Double) {
        guard listeners.load(ordering: .relaxed) > 0, frames > 0 else { return }
        let size = InputFanOut.ringFrames
        for slot in slots where slot.active.load(ordering: .acquiring) {
            slot.rate.store(Int(rate), ordering: .relaxed)
            let write = slot.writeIndex.load(ordering: .relaxed), read = slot.readIndex.load(ordering: .acquiring)
            let free = size - (write - read)
            let count = min(frames, free)
            if count < frames { slot.dropped.add(frames - count, ordering: .relaxed) }
            for i in 0..<count {
                var value: Float = 0
                if channels <= 1 { value = samples[i] } else {
                    for c in 0..<channels { value += samples[i * channels + c] }
                    value /= Float(channels)
                }
                slot.buffer[(write + i) & (size - 1)] = value
            }
            slot.writeIndex.store(write + count, ordering: .releasing)
        }
    }

    /// Opens a slot for a listener (main or worker thread); nil when all four are taken.
    func open() -> Int? {
        for (index, slot) in slots.enumerated() {
            let (exchanged, _) = slot.active.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing)
            if exchanged {
                slot.readIndex.store(slot.writeIndex.load(ordering: .acquiring), ordering: .releasing)
                listeners.add(1, ordering: .relaxed)
                return index
            }
        }
        return nil
    }

    func close(_ index: Int) {
        guard slots.indices.contains(index), slots[index].active.exchange(false, ordering: .acquiringAndReleasing) else { return }
        listeners.subtract(1, ordering: .relaxed)
    }

    /// The consumer side: copies up to `capacity` samples out; returns the count and the input rate.
    func drain(_ index: Int, into out: UnsafeMutablePointer<Float>, capacity: Int) -> (count: Int, rate: Double) {
        guard slots.indices.contains(index) else { return (0, 48_000) }
        let slot = slots[index], size = InputFanOut.ringFrames
        let read = slot.readIndex.load(ordering: .relaxed), write = slot.writeIndex.load(ordering: .acquiring)
        let count = min(capacity, write - read)
        for i in 0..<count { out[i] = slot.buffer[(read + i) & (size - 1)] }
        slot.readIndex.store(read + count, ordering: .releasing)
        return (count, Double(slot.rate.load(ordering: .relaxed)))
    }

    /// True when some producer pushed into this slot recently enough to read it (the studio input is live).
    func hasProducer(_ index: Int) -> Bool {
        guard slots.indices.contains(index) else { return false }
        return slots[index].writeIndex.load(ordering: .relaxed) > 0
    }
}
