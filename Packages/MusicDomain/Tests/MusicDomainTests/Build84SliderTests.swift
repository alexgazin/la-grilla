import Testing
@testable import MusicDomain

/// The slider's state in a box: `#expect` cannot call what changes a value.
private final class Held {
    private var hold = SliderHold()
    var value: Double? { hold.value }
    var down: Bool { hold.down }
    @discardableResult func touch(_ on: Bool, at time: Double) -> Bool { hold.touch(on, at: time) }
    @discardableResult func move(to value: Double) -> Bool { hold.move(to: value) }
    func take() -> Double? { hold.take() }
    func leave() -> Double? { hold.leave() }
}

/// 84 · The place a finger chose on a slider counts, in every order in which iOS 26 reports the touch.
@Suite struct Build84SliderTests {
    @Test func aDragCountsOnceWhenTheFingerHasLeft() {
        let hold = Held()
        #expect(!hold.touch(true, at: 10))
        #expect(hold.value == nil, "A finger that only rests on the knob holds nothing: the song goes on under it")
        #expect(!hold.move(to: 0.2) && !hold.move(to: 0.5))
        #expect(hold.value == 0.5)
        #expect(hold.take() == nil && hold.value == 0.5, "Not while the finger is on it")
        #expect(hold.touch(false, at: 11))
        #expect(hold.value == 0.5, "Shown until it is taken over")
        #expect(hold.take() == 0.5)
        #expect(hold.value == nil && hold.take() == nil, "Once")
    }

    /// The order seen on iOS 26: left, value, on it again.
    @Test func theValueCountsWhenItComesAfterTheFingerHasLeft() {
        let hold = Held()
        #expect(hold.touch(false, at: 10))
        #expect(hold.move(to: 0.5))
        #expect(!hold.touch(true, at: 10.004))
        #expect(!hold.down, "An echo, not a finger")
        #expect(hold.take() == 0.5)
        #expect(hold.value == nil, "And the slider follows the song again")
    }

    @Test func anEchoAfterAWholeDragDoesNotFreezeTheSlider() {
        let hold = Held()
        hold.touch(true, at: 10); hold.move(to: 0.3)
        #expect(hold.touch(false, at: 11))
        #expect(!hold.touch(true, at: 11.3))
        #expect(hold.take() == 0.3)
        #expect(!hold.down)
        // The next drag, long after it, is a drag again.
        hold.touch(true, at: 12)
        #expect(hold.down)
        #expect(!hold.move(to: 0.9))
        #expect(hold.take() == nil)
        #expect(hold.touch(false, at: 13))
        #expect(hold.take() == 0.9)
    }

    /// The word "on it" may come after the first movement: the value is held on, not taken in the middle of the drag.
    @Test func aLateBeginningKeepsTheValueUnderTheFinger() {
        let hold = Held()
        #expect(hold.move(to: 0.4))
        #expect(!hold.touch(true, at: 10))
        #expect(hold.take() == nil && hold.value == 0.4)
        hold.touch(false, at: 10.2)
        #expect(hold.take() == 0.4)
    }

    /// VoiceOver steps the slider without a finger; a sheet can close under one.
    @Test func aStepWithoutAFingerAndAViewThatGoesAwayCountToo() {
        let hold = Held()
        #expect(hold.move(to: 0.6))
        #expect(hold.take() == 0.6)
        hold.touch(true, at: 20); hold.move(to: 0.7)
        #expect(hold.leave() == 0.7)
        #expect(!hold.down && hold.leave() == nil)
    }
}
