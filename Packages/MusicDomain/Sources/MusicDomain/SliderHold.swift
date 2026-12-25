import Foundation

/// 84 · What a slider shows, and which value counts, in whatever order the system reports the touch.
///
/// On iOS 26 SwiftUI's `Slider` says "the finger has left" before it hands over the last value, and sometimes "a finger is on it" once more after
/// that (Apple Developer Forums, thread 800935). A view that takes its value on "left" loses the place the finger chose, and one that holds its
/// value from "on it" stops following the song. So the value counts a moment after the last word of the system, and only a movement holds it.
///
/// 85 · The slider of iOS 26 also keeps its momentum: it goes on after the finger has left, for up to two seconds, and in a busy app it goes back to
/// places the finger has long passed. So the finger is watched too (`press`, `lift`): what counts is decided when it leaves, and what the system
/// says of the same drag after that is not heard. Without `press` everything is as above.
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
    /// 85: the finger that has left: where, and whether that has been taken over.
    private struct Finger: Equatable { var place: Double, lifted: TimeInterval, counted = false
        /// The system has said "on it" and not yet "it has left".
        var owed: Bool
    }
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
    /// 85: the system's words belong to the drag that is over while they follow each other this closely.
    public static let coasts: TimeInterval = 2
    /// 85: or until it has said "it has left", but no longer than this: the slowest machine took 23 seconds.
    public static let owes: TimeInterval = 30

    public init() {}

    /// The slider's `onEditingChanged`. A time: take the value after it, if nothing else comes.
    public mutating func touch(_ on: Bool, at now: TimeInterval) -> TimeInterval? {
        if coasting(at: now) {
            if !on { finger?.owed = false }
            return settle()
        }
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
        if coasting(at: now) { return settle() }
        let quiet = now - heard, other = value != nil && value != new
        value = new
        heard = now
        taken = true
        guard !down, !pressed else { return nil }
        // The last value of the drag before comes right after "it has left"; a later one is moved by a finger.
        guard second != nil, now - left > Self.rest else { return Self.rest }
        if other, quiet < Self.moving { second = .finger } else if second == .unknown, quiet > Self.forgets { second = .echo }
        return second == .echo ? Self.rest : Self.doubt
    }

    /// 85: a finger is on the glass over the slider.
    public mutating func press() {
        pressed = true
        taken = down
        finger = nil
    }

    /// 85: it has left. `start` and `place`: the slider's values under it at both ends; nil when something else took the touch (a list that
    /// scrolls). `still`: it had come to rest before, so the system's value is the one it was looking at; else that one stands only within
    /// `tolerance`. A time: as in `touch`.
    public mutating func lift(from start: Double, to place: Double?, still: Bool, tolerance: Double, at now: TimeInterval) -> TimeInterval? {
        guard pressed else { return nil }
        pressed = false
        // A tap, or a hair's breadth: the system is asked as before.
        guard let place, abs(place - start) > tolerance else { return taken && !down ? Self.rest : nil }
        finger = Finger(place: value.map { still || abs($0 - place) <= tolerance ? $0 : place } ?? place, lifted: now, owed: down)
        heard = now
        down = false
        second = nil
        return taken ? settle() : nil
    }

    /// The system still speaks of the drag that is over.
    private mutating func coasting(at now: TimeInterval) -> Bool {
        guard let finger, !pressed else { return false }
        guard now - finger.lifted < Self.owes, finger.owed || now - heard < Self.coasts else { self.finger = nil; return false }
        heard = now
        return true
    }

    /// Its value is the finger's, once.
    private mutating func settle() -> TimeInterval? {
        guard let finger, !finger.counted else { return nil }
        self.finger?.counted = true
        value = finger.place
        return Self.rest
    }

    /// The value that counts, once. Nil while a finger is on the slider or when nothing was moved.
    public mutating func take() -> Double? {
        down || pressed ? nil : leave()
    }

    /// The view goes away: what was chosen counts, finger or not.
    public mutating func leave() -> Double? {
        defer { value = nil; down = false }
        return value
    }
}
