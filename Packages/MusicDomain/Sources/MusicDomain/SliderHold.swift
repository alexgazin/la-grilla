import Foundation

/// 85 · The value a finger holds on a slider (`SteadySlider`), from its first movement until it leaves.
///
/// Up to build 84 this put the words of the system's slider in order. Since iOS 26 that slider reports the end of a touch before its last value
/// (Apple Developer Forums, thread 800935) and goes on by itself after the finger has left, in a busy app to anywhere. The finger is read
/// directly now, so there is one voice and nothing to put in order.
public struct SliderHold: Equatable, Sendable {
    /// The value under the finger; nil: the slider shows the song's own.
    public private(set) var value: Double?
    private var base = 0.0

    public init() {}

    /// The finger moves for the first time while the slider shows `shown`. One that only rests on the knob holds nothing: the song goes on under it.
    public mutating func begin(at shown: Double) {
        base = shown
        value = shown
    }

    /// It stands `way` (a share of the slider's length, from where it came down) from there.
    public mutating func drag(by way: Double, in range: ClosedRange<Double>) {
        guard value != nil, way.isFinite else { return }
        value = min(range.upperBound, max(range.lowerBound, base + way * (range.upperBound - range.lowerBound)))
    }

    /// It has left, or the view goes away under it: the value that counts, once.
    public mutating func end() -> Double? {
        defer { value = nil }
        return value
    }
}
