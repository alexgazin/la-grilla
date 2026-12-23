import Foundation

/// 84 · Pause and Play of the lock screen and the headphones, for the tapes of the deck and the song under them together.
///
/// Pause is silence and stays silence, also for a song or a track that is still being prepared. Play brings back exactly what the last Pause
/// silenced: the tapes that sounded, and the song if its switch was on. The Tape's screen holds one of these and gives it the deck's tapes;
/// the engine plays the song while `songSounds`.
public struct TapeRemote: Equatable, Sendable {
    /// The switch of the song underneath.
    public private(set) var song = false
    /// The song is being prepared.
    public private(set) var songWorking = false
    private var songReady = false
    /// What was heard at the last Pause: the tapes by their place in the deck, and the song if its switch was on.
    private var heard: Set<Int> = []
    private var songWaits = false
    /// What was asked last (true is Play), until the sound card has taken it: a quick second press goes by that.
    private var asked: Bool?
    /// How many times it was paused: what was asked for before a Pause and comes after it stays silent like the rest (`put`).
    public private(set) var pauses = 0

    public init() {}

    // MARK: The lock screen

    /// What its card shows. A tape that waits to record counts too: Pause calls it off.
    public func playing(_ deck: [TapeLooper]) -> Bool {
        asked ?? (songSounds || deck.contains { $0.currentMode != .empty && $0.currentMode != .stopped })
    }

    /// Its one button: Pause while something plays, else Play.
    public mutating func toggle(_ deck: [TapeLooper]) {
        if playing(deck) { pause(deck) } else { play(deck) }
    }

    /// Every tape and the song stop together; a first pass that is being recorded ends and is kept. A Pause that finds nothing to remember
    /// keeps what the one before remembers.
    private mutating func pause(_ deck: [TapeLooper]) {
        let now = sounding(deck)
        if !now.isEmpty || song { heard = now; songWaits = song }
        for tape in deck { tape.stop() }
        song = false
        asked = false
        pauses += 1
    }

    private mutating func play(_ deck: [TapeLooper]) {
        let loops = Set(deck.indices.filter { deck[$0].currentLoopFrames > 0 || !deck[$0].settled })
        heard.formIntersection(loops)
        // Nothing is remembered, or nothing of it is left: every tape that holds a loop.
        if heard.isEmpty && !songWaits { heard = loops }
        for place in heard { deck[place].play() }
        if songWaits { song = true }
        asked = heard.isEmpty ? nil : true
    }

    /// The sound card has taken what was asked last. From now on the tapes say themselves what they do, and `answered` forgets the asking.
    public func isAnswered(by deck: [TapeLooper]) -> Bool { asked != nil && deck.allSatisfy(\.settled) }
    public mutating func answered() { asked = nil }

    /// The places of the tapes that play, or take a layer or their first pass.
    private func sounding(_ deck: [TapeLooper]) -> Set<Int> {
        if let asked { return asked ? heard : [] }
        return Set(deck.indices.filter { [.playing, .overdubbing, .recording].contains(deck[$0].currentMode) })
    }

    // MARK: The tapes, used in the app

    /// The big button of a tape was used: a song that was paused before stays away.
    public mutating func usedInApp() { songWaits = false }

    /// The app's own Stop and Play of one tape.
    public mutating func playStop(_ place: Int, of deck: [TapeLooper]) {
        guard deck.indices.contains(place) else { return }
        usedInApp()
        if [.playing, .overdubbing].contains(deck[place].currentMode) { deck[place].stop() } else { deck[place].play() }
    }

    /// An erased tape is not remembered, whatever is recorded there next.
    public mutating func erase(_ place: Int, of deck: [TapeLooper]) {
        guard deck.indices.contains(place) else { return }
        deck[place].clear()
        heard.remove(place)
    }

    /// A tape leaves the deck. The ones after it move down with their audio, and one that stood still stands still there as well.
    public mutating func remove(_ place: Int, of deck: [TapeLooper]) {
        guard deck.indices.contains(place) else { return }
        let now = sounding(deck)
        deck[place].clear()
        for next in deck.indices.dropFirst(place + 1) {
            let audio = deck[next].loopStereo()
            if audio.left.isEmpty { deck[next - 1].clear() } else { Self.lay(audio, on: deck[next - 1], playing: now.contains(next)) }
        }
        deck[deck.count - 1].clear()
        heard = Set(heard.filter { $0 != place }.map { $0 > place ? $0 - 1 : $0 })
    }

    /// The loops get `ratio` times as long, and their pitch moves with it, like a tape machine at another speed: the song has another tempo
    /// now. One that stood still stays still.
    public func stretch(_ deck: [TapeLooper], by ratio: Double) {
        guard ratio.isFinite, ratio > 0 else { return }
        let now = sounding(deck)
        for (place, tape) in deck.enumerated() {
            let audio = tape.loopStereo()
            guard !audio.left.isEmpty else { continue }
            let length = max(64, Int((Double(audio.left.count) * ratio).rounded()))
            func resampled(_ x: [Float]) -> [Float] {
                (0..<length).map { i in
                    let at = Double(i) / ratio
                    let i0 = min(x.count - 1, Int(at)), i1 = min(x.count - 1, i0 + 1)
                    let f = Float(at - Double(i0))
                    return x[i0] + (x[i1] - x[i0]) * f
                }
            }
            Self.lay((resampled(audio.left), resampled(audio.right)), on: tape, playing: now.contains(place))
        }
    }

    /// What was read or rendered comes onto a tape and plays at once. When it was paused since it was asked for (`pauses` was `before` then),
    /// it waits for Play with the other tapes.
    public mutating func put(_ audio: (left: [Float], right: [Float]), on place: Int, of deck: [TapeLooper], since before: Int) {
        guard deck.indices.contains(place) else { return }
        let waits = pauses != before && !playing(deck)
        Self.lay(audio, on: deck[place], playing: !waits)
        if waits { heard.insert(place) }
    }

    /// New audio starts a tape. One that has to stand still is stopped in the same buffer, before a sound of it.
    private static func lay(_ audio: (left: [Float], right: [Float]), on tape: TapeLooper, playing: Bool) {
        tape.load(left: audio.left, right: audio.right)
        if !playing { tape.stop() }
    }

    // MARK: The song underneath

    /// Whether it is to be heard now.
    public var songSounds: Bool { song && songReady }

    /// Its switch was moved in the app. True: it has to be prepared, and `songPrepared` says how that went. One that is being prepared
    /// already starts by itself.
    public mutating func switchSong(_ on: Bool) -> Bool {
        songWaits = false
        song = on
        guard on, !songReady, !songWorking else { return false }
        songWorking = true
        return true
    }

    /// It sounds from here on if its switch is still on: a Pause meanwhile turned that off, and it stays silent until Play. One that could
    /// not be prepared leaves nothing behind.
    public mutating func songPrepared(_ ready: Bool) {
        songWorking = false
        songReady = ready
        if !ready { song = false; songWaits = false }
    }
}
