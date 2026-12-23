import Foundation

/// 84 · What a slider shows, and which value counts, in whatever order the system reports the touch.
///
/// On iOS 26 SwiftUI's `Slider` says "the finger has left" before it hands over the last value, and sometimes "a finger is on it" once more after
/// that (Apple Developer Forums, thread 800935). A view that takes its value on "left" loses the place the finger chose, and one that holds its
/// value from "on it" stops following the song. So the value counts a moment after the last word of the system, and only a movement holds it.
public struct SliderHold: Equatable, Sendable {
    /// The value the finger chose, until it has been taken over; nil: the slider shows the song's own.
    public private(set) var value: Double?
    /// A finger is on the slider, as far as the system says.
    public private(set) var down = false
    private var left = -Double.infinity

    /// "A finger is on it" this soon after "it has left" is the system's echo. A real second touch in that time still moves the slider.
    public static let echo: TimeInterval = 0.5
    /// How long nothing may come before the value counts.
    public static let rest: TimeInterval = 0.08

    public init() {}

    /// The slider's `onEditingChanged`. True: take the value after `rest`, if nothing else comes.
    public mutating func touch(_ on: Bool, at now: TimeInterval) -> Bool {
        if on {
            if now - left >= Self.echo { down = true }
            return false
        }
        left = now
        down = false
        return true
    }

    /// The slider's new value (a finger's, or one step of VoiceOver). True: as in `touch`.
    public mutating func move(to new: Double) -> Bool {
        value = new
        return !down
    }

    /// The value that counts, once. Nil while a finger is on the slider or when nothing was moved.
    public mutating func take() -> Double? {
        down ? nil : leave()
    }

    /// The view goes away: what was chosen counts, finger or not.
    public mutating func leave() -> Double? {
        defer { value = nil; down = false }
        return value
    }
}
