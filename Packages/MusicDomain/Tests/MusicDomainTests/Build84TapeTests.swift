import Foundation
import Testing
@testable import MusicDomain

/// 84 · What Pause and Play of the lock screen ask of the tapes, before and after the sound card has taken it.
@Suite struct Build84TapeTests {
    typealias T = Build71TapeTests

    private func made(_ hz: Double = 220) -> TapeLooper {
        let looper = TapeLooper(rate: T.rate, maximumSeconds: 2)
        looper.apply(T.plain())
        looper.load(T.sine(24_000, hz: hz))
        _ = T.run(looper, frames: 4_800)
        return looper
    }
    private func loud(_ sound: (left: [Float], right: [Float])) -> Bool { (sound.left.map(abs).max() ?? 0) > 0.1 }

    @Test func aTapeIsSettledOnceTheNextBufferHasTakenWhatWasAsked() {
        let looper = made()
        #expect(looper.settled && looper.currentMode == .playing)
        looper.stop()
        #expect(!looper.settled && looper.currentMode == .playing, "Asked, not taken")
        _ = T.run(looper, frames: 256)
        #expect(looper.settled && looper.currentMode == .stopped)
        looper.stop(); looper.play()
        #expect(!looper.settled)
        #expect(loud(T.run(looper, frames: 9_600)))
        #expect(looper.settled && looper.currentMode == .playing)
    }

    /// Pause stops every tape of the deck, whatever each of them does.
    @Test func aStopHurtsNoTapeThatStoodStillOrIsEmpty() {
        let still = made(), empty = TapeLooper(rate: T.rate, maximumSeconds: 2)
        still.stop(); _ = T.run(still, frames: 256)
        still.stop(); empty.stop()
        #expect(!loud(T.run(still, frames: 4_800)) && !loud(T.run(empty, frames: 4_800)))
        #expect(still.currentMode == .stopped && still.currentLoopFrames == 24_000)
        #expect(empty.currentMode == .empty && empty.currentLoopFrames == 0)
        still.play()
        #expect(loud(T.run(still, frames: 9_600)))
    }

    /// A phrase that comes onto a tape during a Pause, or moves to another place in the deck, waits there without a sound.
    @Test func aPhraseLoadedAndStoppedAtOnceStandsStill() {
        let looper = made()
        looper.stop(); _ = T.run(looper, frames: 256)
        looper.load(T.sine(36_000, hz: 330)); looper.stop()
        #expect((T.run(looper, frames: 9_600).left.map(abs).max() ?? 1) < 0.001)
        #expect(looper.currentMode == .stopped && looper.currentLoopFrames == 36_000)
        looper.play()
        #expect(loud(T.run(looper, frames: 9_600)))
    }
}
