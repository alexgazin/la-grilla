import Testing
@testable import MusicDomain

/// The slider's state in a box: `#expect` cannot call what changes a value.
private final class Held {
    private var hold = SliderHold()
    var value: Double? { hold.value }
    var down: Bool { hold.down }
    @discardableResult func touch(_ on: Bool, at time: Double) -> Double? { hold.touch(on, at: time) }
    @discardableResult func move(to value: Double, at time: Double = 0) -> Double? { hold.move(to: value, at: time) }
    func take() -> Double? { hold.take() }
    func leave() -> Double? { hold.leave() }
}

/// 84 · The place a finger chose on a slider counts, in every order in which iOS 26 reports the touch.
@Suite struct Build84SliderTests {
    @Test func aDragCountsOnceWhenTheFingerHasLeft() {
        let hold = Held()
        #expect(hold.touch(true, at: 10) == nil)
        #expect(hold.value == nil, "A finger that only rests on the knob holds nothing: the song goes on under it")
        #expect(hold.move(to: 0.2, at: 10.2) == nil && hold.move(to: 0.5, at: 10.9) == nil)
        #expect(hold.value == 0.5)
        #expect(hold.take() == nil && hold.value == 0.5, "Not while the finger is on it")
        #expect(hold.touch(false, at: 11) == SliderHold.rest)
        #expect(hold.value == 0.5, "Shown until it is taken over")
        #expect(hold.take() == 0.5)
        #expect(hold.value == nil && hold.take() == nil, "Once")
    }

    /// The order seen on iOS 26: left, value, on it again.
    @Test func theValueCountsWhenItComesAfterTheFingerHasLeft() {
        let hold = Held()
        #expect(hold.touch(false, at: 10) == SliderHold.rest)
        #expect(hold.move(to: 0.5, at: 10.002) == SliderHold.rest)
        #expect(hold.touch(true, at: 10.004) == nil)
        #expect(!hold.down, "An echo, not a finger")
        #expect(hold.take() == 0.5)
        #expect(hold.value == nil, "And the slider follows the song again")
    }

    @Test func anEchoAfterAWholeDragDoesNotFreezeTheSlider() {
        let hold = Held()
        hold.touch(true, at: 10); hold.move(to: 0.3, at: 10.5)
        #expect(hold.touch(false, at: 11) == SliderHold.rest)
        #expect(hold.touch(true, at: 11.3) == nil)
        #expect(hold.take() == 0.3)
        #expect(!hold.down)
        // The next drag, long after it, is a drag again.
        hold.touch(true, at: 12)
        #expect(hold.down)
        #expect(hold.move(to: 0.9, at: 12.5) == nil)
        #expect(hold.take() == nil)
        #expect(hold.touch(false, at: 13) == SliderHold.rest)
        #expect(hold.take() == 0.9)
    }

    /// A finger that corrects its drag comes back within half a second, moves and stops here and there: one value counts, when it leaves.
    /// Each of its stops used to count: an Undo step of its own for a fader, a jump of the song under the finger for its position.
    @Test func aSecondTouchRightAfterTheFirstIsOneDrag() throws {
        let hold = Held()
        hold.touch(true, at: 9); hold.move(to: 0.2, at: 9.5); hold.touch(false, at: 10)
        #expect(hold.take() == 0.2)
        #expect(hold.touch(true, at: 10.2) == nil)
        // It rests for a fifth of a second between two movements: nothing is taken in that time.
        #expect(try #require(hold.move(to: 0.3, at: 10.3)) > 0.2)
        #expect(try #require(hold.move(to: 0.5, at: 10.5)) > 0.2)
        #expect(hold.value == 0.5)
        #expect(hold.touch(false, at: 10.7) == SliderHold.rest)
        #expect(hold.take() == 0.5)
        #expect(hold.take() == nil, "Once")
        // The next touch, long after it, is an ordinary one.
        hold.touch(true, at: 20)
        #expect(hold.down && hold.move(to: 0.9, at: 20.1) == nil)
    }

    /// An echo with the last value behind it: the value still counts, and the slider does not freeze.
    @Test func aLateValueAfterAnEchoStillCounts() {
        let hold = Held()
        hold.touch(true, at: 9); hold.move(to: 0.2, at: 9.5); hold.touch(false, at: 10)
        hold.touch(true, at: 10.01)
        #expect(hold.move(to: 0.25, at: 10.05) == SliderHold.rest, "Right after the finger has left it is the drag's own last value")
        #expect(hold.take() == 0.25)
        #expect(hold.move(to: 0.3, at: 10.4) == SliderHold.doubt)
        #expect(hold.take() == 0.3 && hold.value == nil, "Even without another word of the system")
    }

    /// The doubt after an echo is over after two quiet seconds: every step of VoiceOver waited a whole second from then on, and the steps
    /// made within it became one.
    @Test func anEchoIsForgottenAfterTwoQuietSeconds() {
        let hold = Held()
        hold.touch(true, at: 10); hold.move(to: 0.2, at: 10.5); hold.touch(false, at: 11)
        hold.touch(true, at: 11.004)
        #expect(hold.take() == 0.2)
        #expect(hold.move(to: 0.3, at: 21) == SliderHold.rest, "Ten seconds later it is a step without a finger")
        #expect(hold.take() == 0.3)
        #expect(hold.move(to: 0.4, at: 21.3) == SliderHold.rest && hold.take() == 0.4, "And the one right after it as well")
    }

    /// A finger that corrects its drag may stand still for a while: its stops still belong to one drag.
    @Test func aCorrectedDragWithLongStopsStaysOneDrag() {
        let hold = Held()
        hold.touch(true, at: 9); hold.move(to: 0.2, at: 9.5); hold.touch(false, at: 10)
        #expect(hold.take() == 0.2)
        hold.touch(true, at: 10.2)
        for time in [10.3, 11.9, 12.4, 14.3, 15.5] {
            #expect(hold.move(to: time / 20, at: time) == SliderHold.doubt, "At \(time) s")
        }
        #expect(hold.touch(false, at: 15.8) == SliderHold.rest)
        #expect(hold.take() == 15.5 / 20 && hold.take() == nil, "One value, once")
    }

    /// The word "on it" may come after the first movement: the value is held on, not taken in the middle of the drag.
    @Test func aLateBeginningKeepsTheValueUnderTheFinger() {
        let hold = Held()
        #expect(hold.move(to: 0.4, at: 9.99) == SliderHold.rest)
        #expect(hold.touch(true, at: 10) == nil)
        #expect(hold.take() == nil && hold.value == 0.4)
        hold.touch(false, at: 10.2)
        #expect(hold.take() == 0.4)
    }

    /// VoiceOver steps the slider without a finger; a sheet can close under one.
    @Test func aStepWithoutAFingerAndAViewThatGoesAwayCountToo() {
        let hold = Held()
        #expect(hold.move(to: 0.6, at: 10) == SliderHold.rest)
        #expect(hold.take() == 0.6)
        hold.touch(true, at: 20); hold.move(to: 0.7, at: 20.1)
        #expect(hold.leave() == 0.7)
        #expect(!hold.down && hold.leave() == nil)
    }
}
