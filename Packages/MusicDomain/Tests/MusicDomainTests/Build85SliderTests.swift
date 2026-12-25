import Testing
@testable import MusicDomain

/// 85 · The value under a finger on a slider.
@Suite struct Build85SliderTests {
    @Test func aDragCountsOnceWithThePlaceWhereTheFingerLeft() {
        var hold = SliderHold()
        #expect(hold.value == nil)
        hold.begin(at: 20)
        #expect(hold.value == 20)
        hold.drag(by: 0.5, in: 0...100)
        #expect(hold.value == 70)
        // There and back: the way counts from where the finger came down, not from the last step.
        hold.drag(by: 0.1, in: 0...100)
        #expect(hold.value == 30)
        let first = hold.end(), second = hold.end()
        #expect(first == 30 && second == nil)
        #expect(hold.value == nil, "And the slider follows the song again")
    }

    /// The knob stops at the ends, and a finger that comes back over them takes it along where it passes, not at once.
    @Test func theEndsHoldTheKnob() {
        var hold = SliderHold()
        hold.begin(at: -10)
        hold.drag(by: 2, in: -30...30)
        #expect(hold.value == 30)
        hold.drag(by: 1, in: -30...30)
        #expect(hold.value == 30)
        hold.drag(by: 0.5, in: -30...30)
        #expect(hold.value == 20)
        hold.drag(by: -3, in: -30...30)
        #expect(hold.value == -30)
    }

    /// A view that went away under the finger still hears of it; a slider without a length has no way to go.
    @Test func whatComesWithoutABeginningMovesNothing() {
        var hold = SliderHold()
        hold.drag(by: 0.5, in: 0...1)
        #expect(hold.value == nil)
        hold.begin(at: 0.4)
        hold.drag(by: .nan, in: 0...1)
        hold.drag(by: .infinity, in: 0...1)
        #expect(hold.value == 0.4)
    }
}
