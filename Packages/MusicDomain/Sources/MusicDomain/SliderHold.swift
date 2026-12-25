import Foundation

/// 84 · What a slider shows, and which value counts, in whatever order the system reports the touch.
///
/// On iOS 26 SwiftUI's `Slider` says "the finger has left" before it hands over the last value, and sometimes "a finger is on it" once more after
/// that (Apple Developer Forums, thread 800935). A view that takes its value on "left" loses the place the finger chose, and one that holds its
/// value from "on it" stops following the song. So the value counts a moment after the last word of the system, and only a movement holds it.
///
/// 85 · In a busy app the system's slider also ends a drag with a place the finger has long passed, or with none at all; UIKit's own slider does
/// the same. So the finger is watched too (`press`, `lift`), and where the two disagree the finger is right.
public struct SliderHold: Equatable, Sendable {
    /// The value the finger chose, until it has been taken over; nil: the slider shows the song's own.
    public private(set) var value: Double?
    /// A finger is on the slider, as far as the system says.
    public private(set) var down = false
    private var left = -Double.infinity
    /// What "a finger is on it" means when it comes this soon after "it has left". Nobody knows at first. Values close together say a finger
    /// that corrects what it has just done, until it leaves; two quiet seconds before any of them say the system's echo.
    private enum Second { case unknown, finger, echo }
    private var second: Second?
    /// The last word of the system, or the last movement.
    private var heard = -Double.infinity
    /// 85: a finger is on the glass over the slider, whatever the system says of it.
    private var pressed = false
    /// The system has said something of the slider since then: it took the touch.
    private var taken = false
    private struct Finger: Equatable { var place: Double, moved: Bool, tolerance: Double, lifted: TimeInterval, counted = false }
    private var finger: Finger?

    /// "A finger is on it" this soon after "it has left" can be the system's echo.
    public static let echo: TimeInterval = 0.5
    /// How long nothing may come before the value counts.
    public static let rest: TimeInterval = 0.08
    /// The same while a second finger may be on the slider: it stops here and there on its way, and each stop was taken for the end of a
    /// drag, with an Undo step of its own or a jump of the song.
    public static let doubt: TimeInterval = 1
    /// 84: nothing for this long and no sign of a second finger: a step of VoiceOver minutes after an echo counts at once again.
    public static let forgets: TimeInterval = 2
    /// 84: two values this close together are the movement of a finger. A step without one comes alone.
    public static let moving: TimeInterval = 0.1
    /// 85: the system's words this long after the finger has left still belong to its drag.
    public static let late: TimeInterval = 1

    public init() {}

    /// The slider's `onEditingChanged`. A time: take the value after it, if nothing else comes.
    public mutating func touch(_ on: Bool, at now: TimeInterval) -> TimeInterval? {
        heard = now
        taken = true
        if on {
            second = now - left < Self.echo ? .unknown : nil
            if second == nil { down = true }
            return nil
        }
        left = now
        down = false
        second = nil
        return Self.rest
    }

    /// The slider's new value (a finger's, or one step of VoiceOver). A time: as in `touch`.
    public mutating func move(to new: Double, at now: TimeInterval) -> TimeInterval? {
        let quiet = now - heard, other = value != nil && value != new
        value = new
        heard = now
        taken = true
        guard !down else { return nil }
        // The last value of the drag before comes right after "it has left"; a later one is moved by a finger.
        guard second != nil, now - left > Self.rest else { return Self.rest }
        if other, quiet < Self.moving { second = .finger } else if second == .unknown, quiet > Self.forgets { second = .echo }
        return second == .echo ? Self.rest : Self.doubt
    }

    /// 85: a finger is on the glass over the slider.
    public mutating func press() {
        if value != nil { value = chosen }
        pressed = true
        taken = down
        finger = nil
    }

    /// 85: it has left. `start` and `place`: the slider's values under it at both ends; nil when something else took the touch (a list that
    /// scrolls). Within `tolerance` the system's value stands. A time: as in `touch`.
    public mutating func lift(from start: Double, to place: Double?, tolerance: Double, at now: TimeInterval) -> TimeInterval? {
        guard pressed else { return nil }
        pressed = false
        if let place { finger = Finger(place: place, moved: abs(place - start) > tolerance, tolerance: tolerance, lifted: now) }
        return taken && !down ? Self.rest : nil
    }

    /// The system's value, or the finger's where they disagree. A touch of which the system says nothing moves nothing, and a drag that has
    /// counted does not count again when a wrong value follows it.
    private var chosen: Double? {
        guard let finger, taken, heard - finger.lifted < Self.late else { return value }
        guard let value else { return finger.moved && !finger.counted ? finger.place : nil }
        return abs(value - finger.place) <= finger.tolerance ? value : finger.counted ? nil : finger.place
    }

    /// The value that counts, once. Nil while a finger is on the slider or when nothing was moved.
    public mutating func take() -> Double? {
        down || pressed ? nil : leave()
    }

    /// The view goes away: what was chosen counts, finger or not.
    public mutating func leave() -> Double? {
        defer { value = nil; down = false; taken = false; finger?.counted = true }
        return chosen
    }
}
