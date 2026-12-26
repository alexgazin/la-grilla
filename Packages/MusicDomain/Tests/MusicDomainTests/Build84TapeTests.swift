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

/// The Tape's screen in small: the tapes of its deck, the song under them and the card on the lock screen. Each tape holds a tone of its
/// own, so what is heard has a name.
private final class Deck {
    static let rate = 8_000.0
    static let tones = [("a", 300.0), ("b", 500), ("c", 700), ("new", 1_000)]
    private(set) var tapes: [TapeLooper] = []
    private(set) var remote = TapeRemote()
    /// 1.25 after a stretch by that much: every tone lies that much lower.
    private var stretched = 1.0

    /// Tapes a, b and c, playing, and the song under them.
    init(_ count: Int, song: Bool = false) {
        for place in 0..<count {
            let tape = TapeLooper(rate: Self.rate, maximumSeconds: 2)
            tape.apply(Build71TapeTests.plain())
            tape.load(Self.tone(Self.tones[place].0))
            tapes.append(tape)
        }
        if song { _ = remote.switchSong(true); remote.songPrepared(true) }
        _ = heard()
    }
    static func tone(_ name: String, seconds: Double = 0.5) -> [Float] {
        let hz = tones.first { $0.0 == name }!.1
        return (0..<Int(seconds * rate)).map { Float(0.5 * sin(2 * .pi * hz * Double($0) / rate)) }
    }

    /// The button of the headphones, or whichever of Pause and Play the lock screen shows.
    func press() { remote.toggle(tapes) }
    /// Stop and Play in the app.
    func playStop(_ place: Int) { remote.playStop(place, of: tapes) }
    func usedInApp() { remote.usedInApp() }
    func erase(_ place: Int) { remote.erase(place, of: tapes) }
    func remove(_ place: Int) {
        remote.remove(place, of: tapes)
        let free = tapes.removeLast()
        _ = Build71TapeTests.run(free, frames: 256)
        #expect(free.currentMode == .empty, "Its place is free for a new tape")
    }
    func stretch(by ratio: Double) { remote.stretch(tapes, by: ratio); stretched *= ratio }
    func put(_ name: String, on place: Int, since pauses: Int) { let tone = Self.tone(name); remote.put((tone, tone), on: place, of: tapes, since: pauses) }
    func switchSong(_ on: Bool) -> Bool { remote.switchSong(on) }
    func songPrepared(_ ready: Bool) { remote.songPrepared(ready) }

    /// The screen reads the tapes, thirty times a second, also while a call keeps the sound card.
    func read() { if remote.isAnswered(by: tapes) { remote.answered() } }
    var card: String { remote.playing(tapes) ? "Pause" : "Play" }

    /// A moment goes by, with what the microphone hears, and the screen reads the tapes. What is heard then; the card has to say so.
    func heard(microphone: String? = nil, at place: SourceLocation = #_sourceLocation) -> String {
        let input = microphone.map { Self.tone($0) }, frames = 1_200
        var names: Set<String> = remote.songSounds ? ["song"] : []
        for tape in tapes {
            // Its first moment is the fade in.
            let sound = Build71TapeTests.run(tape, input: input, frames: frames).left[400...]
            for (name, hz) in Self.tones {
                let step = 2 * Double.pi * hz / stretched / Self.rate
                var x = 0.0, y = 0.0
                for (i, value) in sound.enumerated() { x += Double(value) * cos(step * Double(i)); y += Double(value) * sin(step * Double(i)) }
                if 2 * (x * x + y * y).squareRoot() / Double(sound.count) > 0.05 { names.insert(name) }
            }
        }
        read()
        let busy = !names.isEmpty || tapes.contains { $0.currentMode == .recording }
        #expect(card == (busy ? "Pause" : "Play"), "What the lock screen shows", sourceLocation: place)
        return names.isEmpty ? "silence" : names.sorted().joined(separator: "+")
    }
}

/// 84 · Pause and Play of the lock screen and the headphones: Pause is silence until Play, and Play brings back exactly what was heard.
@Suite struct Build84TapeRemoteTests {
    @Test func playBringsBackWhatPauseSilencedAndNoTapeStoppedByHand() {
        let deck = Deck(3, song: true)
        deck.playStop(1)
        for _ in 0..<3 {
            #expect(deck.heard() == "a+c+song" && deck.remote.song)
            deck.press()
            #expect(deck.heard() == "silence" && !deck.remote.song)
            deck.press()
        }
        #expect(deck.heard() == "a+c+song")
        // The song alone, and nothing at all: then Play starts every tape that holds a loop.
        deck.playStop(0); deck.playStop(2); #expect(deck.heard() == "song")
        deck.press(); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "song")
        #expect(!deck.switchSong(false) && deck.heard() == "silence")
        deck.press()
        #expect(deck.heard() == "a+b+c")
    }

    @Test func aPauseWhileTheSongIsPreparedHolds() {
        let deck = Deck(1)
        #expect(deck.switchSong(true) && deck.remote.songWorking)
        #expect(deck.heard() == "a" && deck.remote.song)
        deck.press()
        #expect(deck.heard() == "silence" && !deck.remote.song)
        deck.songPrepared(true)
        #expect(deck.heard() == "silence" && !deck.remote.songWorking, "Ready, and nobody touched anything")
        deck.press()
        #expect(deck.heard() == "a+song" && deck.remote.song)
    }

    @Test func playWhileTheSongIsPreparedBringsItWhenItIsReady() {
        let deck = Deck(1)
        #expect(deck.switchSong(true))
        deck.press(); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "a" && deck.remote.song)
        // Off and on by hand meanwhile: it is not prepared twice.
        #expect(!deck.switchSong(false) && !deck.switchSong(true))
        deck.songPrepared(true)
        #expect(deck.heard() == "a+song")
        // Paused once more before it is ready, or switched off by hand: it stays away.
        for byHand in [false, true] {
            let other = Deck(1)
            #expect(other.switchSong(true))
            other.press(); _ = other.heard(); other.press(); _ = other.heard()
            if byHand { #expect(!other.switchSong(false)) } else { other.press() }
            let now = other.heard()
            other.songPrepared(true)
            #expect(other.heard() == now && now == (byHand ? "a" : "silence"))
        }
    }

    @Test func aSongThatCannotBePreparedLeavesNothingBehind() {
        let deck = Deck(1)
        #expect(deck.switchSong(true) && deck.heard() == "a")
        deck.press(); #expect(deck.heard() == "silence")
        deck.songPrepared(false)
        #expect(deck.heard() == "silence" && !deck.remote.songWorking)
        deck.press()
        #expect(deck.heard() == "a" && !deck.remote.song)
        // It can be tried again.
        #expect(deck.switchSong(true))
        deck.songPrepared(false); #expect(deck.heard() == "a" && !deck.remote.song)
        #expect(deck.switchSong(true))
        deck.songPrepared(true); #expect(deck.heard() == "a+song")
    }

    /// The song is the one heard at the last Pause, not at one before: the tapes were used in the app since, or its switch was.
    @Test func aSongPausedEarlierStaysAway() {
        var deck = Deck(1, song: true)
        deck.press(); #expect(deck.heard() == "silence")
        deck.playStop(0); #expect(deck.heard() == "a")
        deck.press(); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "a" && !deck.remote.song)
        // The same without a second Pause: started and stopped by hand.
        #expect(!deck.switchSong(true) && deck.heard() == "a+song")
        deck.press(); #expect(deck.heard() == "silence")
        deck.playStop(0); #expect(deck.heard() == "a")
        deck.playStop(0); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "a")

        // A new first pass with the big button, stopped by hand.
        deck = Deck(2, song: true)
        deck.erase(1); #expect(deck.heard() == "a+song")
        deck.press(); #expect(deck.heard() == "silence")
        deck.usedInApp(); deck.tapes[1].record(); #expect(deck.heard(microphone: "new") == "silence")
        deck.playStop(1); #expect(deck.heard() == "new")
        deck.playStop(1); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "a")

        // The song by hand after a Pause: that is what the next one silences.
        deck = Deck(1, song: true)
        deck.press(); #expect(deck.heard() == "silence")
        #expect(!deck.switchSong(true) && deck.heard() == "song")
        deck.press(); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "song")
    }

    @Test func whatIsLoadedDuringAPauseWaitsForPlayWhenItWasAskedForBefore() {
        let deck = Deck(2, song: true)
        deck.erase(1); #expect(deck.heard() == "a+song")
        var asked = deck.remote.pauses
        deck.press(); #expect(deck.heard() == "silence")
        deck.put("new", on: 1, since: asked)
        #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "a+new+song")
        // Asked for during a Pause it plays at once, and it alone is what the next Pause silences.
        deck.press(); #expect(deck.heard() == "silence")
        deck.put("c", on: 1, since: deck.remote.pauses)
        #expect(deck.heard() == "c")
        deck.press(); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "c")
        // Paused and started again before it is there: at once. Never paused: at once.
        asked = deck.remote.pauses
        deck.press(); #expect(deck.heard() == "silence"); deck.press(); #expect(deck.heard() == "c")
        deck.put("b", on: 1, since: asked); #expect(deck.heard() == "b")
        deck.put("new", on: 0, since: deck.remote.pauses); #expect(deck.heard() == "b+new")
        // It comes in the very moment of the Pause.
        asked = deck.remote.pauses
        deck.press(); deck.put("a", on: 0, since: asked); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "a+b")
    }

    /// The tapes after a deleted one move down, each as it was: b was stopped by hand.
    @Test func aDeletedTapeLeavesTheOthersAsTheyWere() {
        var deck = Deck(3, song: true)
        deck.playStop(1); #expect(deck.heard() == "a+c+song")
        deck.remove(0); #expect(deck.heard() == "c+song" && deck.tapes.map(\.currentMode) == [.stopped, .playing])
        deck.press(); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "c+song")

        deck = Deck(3, song: true)
        deck.playStop(1); _ = deck.heard()
        deck.press(); #expect(deck.heard() == "silence")
        deck.remove(0); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "c+song")

        // Nothing of what was heard is left: every tape that holds a loop.
        deck = Deck(3)
        deck.playStop(0); deck.playStop(1); #expect(deck.heard() == "c")
        deck.press(); #expect(deck.heard() == "silence")
        deck.remove(2); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "a+b")
        // An empty one moves down empty.
        deck = Deck(3)
        deck.erase(2); #expect(deck.heard() == "a+b")
        deck.remove(0); #expect(deck.heard() == "b" && deck.tapes.map(\.currentLoopFrames) == [4_000, 0])
    }

    @Test func anErasedTapeIsNotRemembered() {
        let deck = Deck(2)
        deck.press(); #expect(deck.heard() == "silence")
        deck.erase(0); #expect(deck.heard() == "silence")
        deck.put("new", on: 0, since: deck.remote.pauses); #expect(deck.heard() == "new")
        deck.playStop(0); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "b")
    }

    /// A quick double press, or a car that sends Pause and Stop, comes before the sound card asks for the next buffer. During a call it asks
    /// for none, and the screen goes on reading.
    @Test func twoCommandsAtOnceAreTwoCommands() {
        let deck = Deck(3, song: true)
        deck.playStop(1); #expect(deck.heard() == "a+c+song")
        deck.press(); #expect(deck.card == "Play", "At once, so a Stop right after the Pause is none")
        deck.read(); #expect(deck.card == "Play")
        deck.press(); deck.read(); #expect(deck.card == "Pause")
        #expect(deck.heard() == "a+c+song")
        for _ in 0..<3 { deck.press(); deck.read() }
        #expect(deck.heard() == "silence")
        for _ in 0..<2 { deck.press(); deck.read() }
        #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.heard() == "a+c+song")
    }

    /// Pause ends a first pass and keeps it, also when Play comes before the next buffer; it calls off a tape that waits for the first sound.
    @Test func aPauseKeepsAFirstPassAndCallsOffAWaitingTape() {
        for quick in [false, true] {
            let deck = Deck(2)
            deck.playStop(0); deck.erase(1); #expect(deck.heard() == "silence")
            deck.tapes[1].record()
            _ = Build71TapeTests.run(deck.tapes[1], input: Deck.tone("new"), frames: 4_000)
            #expect(deck.tapes[1].currentMode == .recording && deck.card == "Pause")
            deck.press(); if !quick { #expect(deck.heard() == "silence") }
            deck.press(); #expect(deck.heard() == "new")
        }
        // b was stopped by hand. The Pause that calls the waiting tape off silences nothing, so Play brings what the one before silenced.
        var deck = Deck(3)
        deck.playStop(1); deck.erase(2); #expect(deck.heard() == "a")
        deck.press(); #expect(deck.heard() == "silence")
        deck.tapes[2].arm(); _ = Build71TapeTests.run(deck.tapes[2], frames: 256)
        #expect(deck.tapes[2].currentMode == .armed && deck.card == "Pause")
        deck.press(); #expect(deck.heard() == "silence" && deck.tapes[2].currentMode == .empty)
        deck.press(); #expect(deck.heard() == "a")
        // No tape holds anything.
        deck = Deck(1)
        deck.erase(0); #expect(deck.heard() == "silence")
        deck.press(); #expect(deck.card == "Play" && deck.heard() == "silence")
    }

    /// Loops made at another tempo: they get as long as the song's bars and lower with it, and one that stood still stays still.
    @Test func aStretchStartsNoTape() {
        let deck = Deck(3)
        deck.playStop(1); deck.erase(2); #expect(deck.heard() == "a")
        deck.stretch(by: 1.25)
        #expect(deck.heard() == "a" && deck.tapes.map(\.currentLoopFrames) == [5_000, 5_000, 0])
        deck.press(); #expect(deck.heard() == "silence")
        deck.stretch(by: 0.8)
        #expect(deck.heard() == "silence" && deck.tapes.map(\.currentLoopFrames) == [4_000, 4_000, 0])
        deck.press(); #expect(deck.heard() == "a")
        deck.remote.stretch(deck.tapes, by: .infinity); #expect(deck.heard() == "a", "A tempo that cannot be leaves them alone")
    }
}
