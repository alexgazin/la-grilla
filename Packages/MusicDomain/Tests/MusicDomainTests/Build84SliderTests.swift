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
    func press() { hold.press() }
    @discardableResult func lift(from start: Double, to place: Double?, at time: Double) -> Double? { hold.lift(from: start, to: place, tolerance: 0.04, at: time) }
}

/// The view around it (`SteadySlider`) by a clock of its own: every word of the system starts the wait anew, and what is taken after it is an
/// end of the drag: an Undo step, a jump of the song.
private final class Told {
    private var hold = SliderHold(), due = Double.infinity
    private(set) var ends: [Double] = []
    /// A drag up to `time` that has been told, and a finger, or the system's echo, `back` seconds after it.
    init(dragUntil time: Double, back: Double) {
        touch(true, at: time - 1); move(to: 0.2, at: time - 0.5); touch(false, at: time); touch(true, at: time + back); pass(to: time + max(back, 0.1))
        ends = []
    }
    func pass(to time: Double) { if due <= time { due = .infinity; if let value = hold.take() { ends.append(value) } } }
    func touch(_ on: Bool, at time: Double) { pass(to: time); if let wait = hold.touch(on, at: time) { due = time + wait } }
    func move(to value: Double, at time: Double) { pass(to: time); if let wait = hold.move(to: value, at: time) { due = time + wait } }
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

    /// It may also rest for longer than the doubt lasts, to listen, before its first movement or after it: every stop it made from then on was
    /// told as the end of a drag.
    @Test(arguments: [0, 20], [2.5, 6]) func aCorrectedDragWithALongRestStaysOneDrag(moved: Int, rest: Double) {
        let slider = Told(dragUntil: 10, back: 0.3)
        var time = 10.32, value = 0.2
        func push(_ steps: Int, every pace: Double) { for _ in 0..<steps { value += 0.002; slider.move(to: value, at: time); time += pace } }
        push(moved, every: 0.016)
        time += rest
        // Seen before the rest, it may go on so slowly that each value comes alone.
        if moved > 0 { push(6, every: 0.3) }
        for stop in [0.1, 0.2, 0.5, 0.1, 0.2, 0.5] { push(8, every: 0.016); time += stop }
        slider.touch(false, at: time); slider.pass(to: time + 5)
        #expect(slider.ends.last == value)
        #expect(slider.ends.count == (moved > 0 ? 2 : 1), "Once while it rested, and when it left: \(slider.ends)")
    }

    /// Steps without a finger each count at once after an echo, also when the system hands every one of them over twice.
    @Test(arguments: [1, 2]) func stepsAfterAnEchoStayStepsOfTheirOwn(times: Int) {
        let slider = Told(dragUntil: 10, back: 0.004)
        for step in 0..<5 {
            let time = 20 + Double(step) * 0.4, value = 0.3 + Double(step) / 10
            for turn in 0..<times { slider.move(to: value, at: time + Double(turn) / 1000) }
            slider.pass(to: time + 0.1)
            #expect(slider.ends.last == value && slider.ends.count == step + 1, "Step \(step + 1): \(slider.ends)")
        }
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

    // MARK: 85 · The finger's own place

    /// A busy app, word for word from a slow machine: the drag to 0.9 ended at 0.331 and 0.314 while the finger was still on the slider.
    @Test func theFingerIsRightWhenTheSystemGoesBack() {
        let hold = Held()
        hold.press()
        hold.touch(true, at: 10); hold.move(to: 0.126, at: 10); hold.move(to: 0.815, at: 10.4); hold.move(to: 0.331, at: 10.7); hold.move(to: 0.314, at: 11.6)
        #expect(hold.touch(false, at: 11.9) == SliderHold.rest)
        #expect(hold.take() == nil && hold.value == 0.314, "The finger has not been seen to leave yet")
        #expect(hold.lift(from: 0, to: 0.9, at: 11.9) == SliderHold.rest)
        #expect(hold.take() == 0.9)
        #expect(hold.value == nil && hold.take() == nil, "Once")
    }

    /// The whole drag was one turn of the main thread: the system says "it has left", without a value.
    @Test func aDragWithoutAnyValueCounts() {
        let hold = Held()
        hold.press()
        #expect(hold.lift(from: 0, to: 0.9, at: 10) == nil, "Nothing said the slider took it")
        #expect(hold.touch(false, at: 10.2) == SliderHold.rest)
        #expect(hold.take() == 0.9 && hold.take() == nil)
    }

    /// A last value, or a last word, that comes after everything else neither brings the old place back nor starts the song there once more.
    @Test func aLateWrongValueDoesNotCountEither() {
        let hold = Held()
        hold.press(); hold.touch(true, at: 10); hold.move(to: 0.8, at: 10.2)
        hold.touch(false, at: 10.5); hold.lift(from: 0, to: 0.9, at: 10.5)
        #expect(hold.take() == 0.9)
        #expect(hold.move(to: 0.3, at: 10.7) == SliderHold.rest)
        #expect(hold.take() == nil && hold.value == nil)
        #expect(hold.touch(false, at: 10.9) == SliderHold.rest && hold.take() == nil)
        #expect(hold.move(to: 0.3, at: 20) != nil && hold.take() == 0.3, "Much later it is a step of VoiceOver")
    }

    @Test func theSystemsOwnValueStandsWhereTheyAgree() {
        let hold = Held()
        hold.press(); hold.touch(true, at: 10); hold.move(to: 0.88, at: 10.2)
        hold.touch(false, at: 10.5); hold.lift(from: 0, to: 0.9, at: 10.5)
        #expect(hold.take() == 0.88, "No jump of a hair's breadth when the finger leaves")
    }

    /// A tap, a touch the slider did not take, and one that scrolled the list under it move nothing.
    @Test func aTouchThatIsNoDragMovesNothing() {
        let hold = Held()
        hold.press(); hold.touch(true, at: 10); hold.touch(false, at: 10.1); hold.lift(from: 0.5, to: 0.51, at: 10.1)
        #expect(hold.take() == nil)
        hold.press(); hold.lift(from: 0.5, to: 0.9, at: 20)
        #expect(hold.take() == nil)
        #expect(hold.move(to: 0.6, at: 30) == SliderHold.rest && hold.take() == 0.6, "The step after it is itself")
        hold.press(); hold.touch(true, at: 40); hold.touch(false, at: 40.2); hold.lift(from: 0.5, to: nil, at: 40.2)
        #expect(hold.take() == nil)
        #expect(hold.lift(from: 0, to: 1, at: 41) == nil && hold.take() == nil, "Nobody pressed")
    }

    /// The next finger comes before the first one's value was taken: its place is kept, not the system's.
    @Test func aNextTouchKeepsThePlaceOfTheFirst() {
        let hold = Held()
        hold.press(); hold.touch(true, at: 10); hold.move(to: 0.3, at: 10.2); hold.touch(false, at: 10.4); hold.lift(from: 0, to: 0.9, at: 10.4)
        hold.press()
        #expect(hold.value == 0.9 && hold.take() == nil)
        hold.touch(true, at: 10.5); hold.touch(false, at: 10.6)
        #expect(hold.lift(from: 0.9, to: 0.9, at: 10.6) == SliderHold.rest)
        #expect(hold.take() == 0.9)
    }

    @Test func aViewThatGoesAwayTakesTheFingersPlace() {
        let hold = Held()
        hold.press(); hold.touch(true, at: 10); hold.move(to: 0.3, at: 10.2); hold.touch(false, at: 10.4); hold.lift(from: 0, to: 0.9, at: 10.4)
        #expect(hold.leave() == 0.9 && hold.leave() == nil)
    }
}
