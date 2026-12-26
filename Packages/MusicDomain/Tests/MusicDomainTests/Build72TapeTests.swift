import Foundation
import Testing
@testable import MusicDomain

/// 72 · «Лента» grows: stereo, latency-compensated layers, the song's grid (sync, count-in, click), head characters,
/// feedback onto the tape, step phasing, a loop that forgets, the shimmer, two reels and several tapes at once.
@Suite struct Build72TapeTests {
    static let rate = 48_000.0
    typealias T = Build71TapeTests

    static func runStereo(_ looper: TapeLooper, left inputL: [Float], right inputR: [Float], frames: Int, block: Int = 256,
                          clock: TapeClock? = nil) -> (left: [Float], right: [Float]) {
        var left = [Float](repeating: 0, count: frames), right = [Float](repeating: 0, count: frames)
        var at = 0
        while at < frames {
            let count = min(block, frames - at)
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    inputL.withUnsafeBufferPointer { il in
                        inputR.withUnsafeBufferPointer { ir in
                            looper.process(input: il.baseAddress! + at, inputRight: ir.baseAddress! + at,
                                           left: l.baseAddress! + at, right: r.baseAddress! + at, frames: count)
                        }
                    }
                    clock?.advance(left: l.baseAddress! + at, right: r.baseAddress! + at, frames: count, active: false)
                }
            }
            at += count
        }
        return (left, right)
    }

    static func energy(_ samples: ArraySlice<Float>) -> Double { samples.reduce(0) { $0 + Double($1 * $1) } / Double(max(1, samples.count)) }

    @Test func oldSettingsAndHeadsDecodeWithNewDefaults() throws {
        let json = #"{"heads":[{"on":true,"start":0,"length":1,"semitones":7,"cents":0,"reverse":false,"pan":0,"level":0.5,"filter":0,"space":0.3}],"bars":2}"#
        let settings = try JSONDecoder().decode(TapeSettings.self, from: Data(json.utf8))
        #expect(settings.heads[0].semitones == 7 && settings.heads[0].character == .clean && settings.heads[0].feed == 0)
        #expect(settings.decay == 0 && settings.beats == 0 && settings.closeOn == .free && settings.heads.count == 4)
        let round = try JSONDecoder().decode(TapeSettings.self, from: JSONEncoder().encode(TapePreset.tapeEcho.settings))
        #expect(round == TapePreset.tapeEcho.settings.clamped())
    }

    @Test func beatsOverrideBarsAndTheDeckFindsTheCycle() {
        var settings = TapeSettings(bars: 2)
        #expect(settings.loopBeats == 8)
        settings.beats = 3
        #expect(settings.loopFrames(bpm: 120, rate: Self.rate) == 72_000)
        var deck = TapeDeck(tapes: [TapeSettings(bars: 1)])
        deck.addTape(); deck.addTape(); deck.addTape()
        #expect(deck.tapes.count == 3 && deck.selected == 2)
        #expect(deck.tapes.map(\.loopBeats) == [4, 3, 5])
        #expect(deck.cycleBeats == 60)
        deck.removeTape(0)
        #expect(deck.tapes.count == 2 && deck.clamped() == deck)
    }

    @Test func closeOnRoundsToTheBeat() {
        #expect(TapeClose.free.round(30_123, beatFrames: 24_000) == 30_123)
        #expect(TapeClose.beat.round(30_123, beatFrames: 24_000) == 24_000)
        #expect(TapeClose.beat.round(40_000, beatFrames: 24_000) == 48_000)
        #expect(TapeClose.bar.round(40_000, beatFrames: 24_000) == 96_000)
        #expect(TapeClose.bar.round(10, beatFrames: 24_000) == 96_000)
    }

    @Test func soloKeepsOneHead() {
        let solo = TapePreset.eno.settings.solo(head: 2)
        #expect(solo.heads.enumerated().allSatisfy { $0.offset == 2 ? $0.element.on : !$0.element.on })
    }

    @Test func overdubIsWrittenEarlierByTheLatency() {
        // A loop of silence; a click played into the microphone 1000 frames into the pass with 300 frames of latency
        // must land at frame 700 of the tape.
        let loop = 9_600
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        looper.apply(T.plain())
        looper.load([Float](repeating: 0, count: loop))
        looper.setLatency(frames: 300)
        _ = T.run(looper, frames: 256)   // the load lands; the loop is at frame 256
        looper.overdub()
        var input = [Float](repeating: 0, count: loop)
        input[1_000 - 256] = 0.5          // 1000 frames into the pass
        _ = T.run(looper, input: input, frames: loop)
        let tape = looper.loopSamples()
        let peak = tape.indices.max { abs(tape[$0]) < abs(tape[$1]) }!
        #expect(peak == 700)
    }

    @Test func undoTakesBackALatencyShiftedLayer() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        looper.apply(T.plain())
        looper.load([Float](repeating: 0, count: 4_800))
        looper.setLatency(frames: 1_000)
        _ = T.run(looper, frames: 256)
        looper.overdub()
        _ = T.run(looper, input: T.sine(4_800), frames: 4_800)
        looper.play()
        _ = T.run(looper, frames: 256)
        #expect(looper.loopSamples().contains { abs($0) > 0.1 })
        looper.undoLayer()
        _ = T.run(looper, frames: 256)
        #expect(looper.loopSamples().allSatisfy { abs($0) < 0.0001 })
    }

    @Test func syncWaitsForTheNextBarOfTheClock() {
        let clock = TapeClock(rate: Self.rate, bpm: 120)   // a bar = 96 000 frames
        let leader = TapeLooper(rate: Self.rate, maximumSeconds: 4, clock: clock, leadsClock: true)
        var settings = T.plain(); settings.bars = 1
        leader.apply(settings)
        leader.setLength(frames: 96_000)
        leader.record()
        let silence = [Float](repeating: 0, count: 120_000)
        _ = Self.runStereo(leader, left: silence, right: silence, frames: 100_000, clock: clock)
        #expect(leader.currentMode == .playing)
        clock.setLocked(true)
        // 100 000 frames after bar 1: the second tape waits until bar 3 (192 000).
        let follower = TapeLooper(rate: Self.rate, maximumSeconds: 4, clock: clock)
        var second = T.plain(); second.sync = true; second.beats = 3
        follower.apply(second)
        follower.setLength(frames: 72_000)
        follower.record()
        _ = Self.runStereo(follower, left: silence, right: silence, frames: 256, clock: nil)
        #expect(follower.currentMode == .counting)
        #expect(abs(follower.secondsToStart - (96_000.0 - 4_000 - 256) / Self.rate) < 0.01)
    }

    @Test func countInAlignsBarOneAndAddsTheLatency() {
        let clock = TapeClock(rate: Self.rate, bpm: 120)
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 4, clock: clock, leadsClock: true)
        var settings = T.plain(); settings.countIn = 1
        looper.apply(settings)
        looper.setLatency(frames: 500)
        looper.record()
        let silence = [Float](repeating: 0, count: 200_000)
        _ = Self.runStereo(looper, left: silence, right: silence, frames: 256, clock: clock)
        #expect(looper.currentMode == .counting)
        // A bar of clicks and the 500 frames the microphone is late by.
        _ = Self.runStereo(looper, left: silence, right: silence, frames: 96_000, clock: clock)
        #expect(looper.currentMode == .counting)
        _ = Self.runStereo(looper, left: silence, right: silence, frames: 512, clock: clock)
        #expect(looper.currentMode == .recording)
        #expect(looper.recordedSeconds > 0 && looper.recordedSeconds < 0.01)
        #expect(clock.framesFromStart == 96_768)
    }

    @Test func clickSoundsOnTheBeatOnlyWhenAsked() {
        let clock = TapeClock(rate: Self.rate, bpm: 120)
        clock.setClick(1)
        var left = [Float](repeating: 0, count: 48_000), right = left
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in
            clock.advance(left: l.baseAddress!, right: r.baseAddress!, frames: 48_000, active: true)
        } }
        #expect(Self.energy(left[0..<600]) > 1e-3 && Self.energy(left[24_000..<24_600]) > 1e-4)
        #expect(Self.energy(left[5_000..<20_000]) < 1e-9)
        var quiet = [Float](repeating: 0, count: 4_800), quietR = quiet
        quiet.withUnsafeMutableBufferPointer { l in quietR.withUnsafeMutableBufferPointer { r in
            clock.advance(left: l.baseAddress!, right: r.baseAddress!, frames: 4_800, active: false)
        } }
        #expect(quiet.allSatisfy { $0 == 0 })
    }

    @Test func freeLoopEndsOnABeatWhenAsked() {
        let clock = TapeClock(rate: Self.rate, bpm: 120)
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 4, clock: clock)
        var settings = T.plain(); settings.bars = 0; settings.closeOn = .beat
        looper.apply(settings)
        looper.record()
        let input = T.sine(40_000)
        _ = Self.runStereo(looper, left: input, right: input, frames: 30_000)
        looper.play()
        _ = Self.runStereo(looper, left: input, right: input, frames: 256)
        #expect(looper.currentLoopFrames == 24_000)
    }

    @Test func decayForgetsTheLoopPassByPass() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        var settings = T.plain(); settings.decay = 1
        looper.apply(settings)
        looper.load(T.sine(4_800))
        _ = T.run(looper, frames: 4_800 * 6)
        let left = looper.loopSamples().map(abs).max() ?? 0
        #expect(left < 0.5 * pow(0.6, 4) && left > 0.5 * pow(0.6, 8))
        settings.decay = 0
        let keeper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        keeper.apply(settings); keeper.load(T.sine(4_800))
        _ = T.run(keeper, frames: 4_800 * 6)
        #expect(abs((keeper.loopSamples().map(abs).max() ?? 0) - 0.5) < 0.01)
    }

    @Test func walkMovesTheHeadOneSixteenthEveryFewPasses() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        var settings = T.plain { $0.walk = 2 }
        settings.beats = 4
        looper.apply(settings)
        looper.load(T.sine(16_000))
        _ = T.run(looper, frames: 16_000 * 2 + 3_000)    // two passes: one step
        let sixteenth = 1_000.0 / 16_000
        let position = looper.headPositions()[0]
        // Two passes played and 3000 frames into the third: the head is a sixteenth behind the record head.
        #expect(abs(position - (3_000.0 / 16_000 - sixteenth)) < 0.02)
        #expect(looper.passCount == 2)
    }

    @Test func nudgeStartsTheHeadLate() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        var settings = T.plain { $0.nudge = 4 }
        settings.beats = 4
        looper.apply(settings)
        var tape = [Float](repeating: 0, count: 16_000)
        for i in 0..<200 { tape[i] = 0.5 }
        looper.load(tape)
        let out = T.run(looper, frames: 16_000)
        // A quarter of the loop late (4 sixteenths of 16): the burst comes back at frame 4000.
        let loud = out.left.indices.first { abs(out.left[$0]) > 0.1 }
        #expect(loud.map { abs($0 - 4_000) < 300 } == true)
    }

    @Test func feedWritesTheHeadBackOntoTheTape() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        var settings = T.plain { $0.feed = 0.5; $0.nudge = 4 }
        settings.beats = 4
        looper.apply(settings)
        var tape = [Float](repeating: 0, count: 16_000)
        for i in 0..<400 { tape[i] = 0.4 }
        looper.load(tape)
        _ = T.run(looper, frames: 16_000)
        let after = looper.loopSamples()
        // The burst read at 4000 was written back there: an echo a quarter later.
        #expect(Self.energy(after[4_100..<4_300]) > 1e-3)
        #expect(Self.energy(after[10_000..<12_000]) < 1e-8)
    }

    @Test func charactersChangeTheSoundButNotTheLevelMuch() {
        func play(_ character: TapeCharacter) -> [Float] {
            let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
            looper.apply(T.plain { $0.character = character; $0.amount = 0.7 })
            looper.load(T.sine(24_000, hz: 330, amplitude: 0.4))
            return T.run(looper, frames: 24_000).left
        }
        let clean = play(.clean)
        for character in [TapeCharacter.warm, .crush, .grains] {
            let out = play(character)
            let difference = zip(clean[6_000...], out[6_000...]).reduce(0.0) { $0 + Double(($1.0 - $1.1) * ($1.0 - $1.1)) }
            #expect(difference > 1, "\(character) should sound different")
            let ratio = Self.energy(out[6_000...]) / Self.energy(clean[6_000...])
            #expect(ratio > 0.2 && ratio < 3, "\(character) level ratio \(ratio)")
            #expect(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
        }
    }

    @Test func stereoInputKeepsItsSides() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        looper.apply(T.plain())
        looper.load(left: T.sine(24_000, amplitude: 0.5), right: [Float](repeating: 0, count: 24_000))
        let out = T.run(looper, frames: 24_000)
        #expect(Self.energy(out.left[6_000...]) > 50 * Self.energy(out.right[6_000...]))
        let stereo = looper.loopStereo()
        #expect(stereo.left.count == 24_000 && stereo.right.allSatisfy { $0 == 0 })
    }

    @Test func monoMaterialPansAsBefore() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        looper.apply(T.plain { $0.pan = -1 })
        looper.load(T.sine(24_000))
        let out = T.run(looper, frames: 24_000)
        #expect(Self.energy(out.right[6_000...]) < 1e-6 && Self.energy(out.left[6_000...]) > 0.05)
    }

    @Test func twoReelsRecordAllTheTimeAndFade() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
        var settings = TapePreset.fripp.settings
        settings.space = 0
        looper.apply(settings)
        looper.setLength(frames: 9_600)
        looper.echo()
        let input = T.sine(9_600)
        _ = T.run(looper, input: input, frames: 9_600)
        #expect(looper.currentMode == .overdubbing && looper.currentLoopFrames == 9_600)
        let silence = [Float](repeating: 0, count: 9_600 * 10)
        _ = T.run(looper, input: silence, frames: 9_600 * 10)
        let peak = looper.loopSamples().map(abs).max() ?? 0
        #expect(looper.currentMode == .overdubbing)
        #expect(peak > 0.001 && peak < 0.2)
    }

    @Test func onePassStopsSoundOnSoundByItself() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        var settings = T.plain(); settings.onePass = true
        looper.apply(settings)
        looper.load(T.sine(4_800))
        _ = T.run(looper, frames: 256)
        looper.overdub()
        _ = T.run(looper, input: T.sine(4_800 + 512), frames: 4_800 + 512)
        #expect(looper.currentMode == .playing)
    }

    @Test func shimmerAddsHighOctavesToTheSpace() {
        func space(_ shimmer: Double) -> [Float] {
            let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
            var settings = T.plain { $0.space = 1; $0.level = 0.001 }
            settings.space = 1; settings.shimmer = shimmer
            looper.apply(settings)
            looper.load(T.sine(24_000, hz: 220))
            return T.run(looper, frames: 48_000).left
        }
        let plain = space(0), shimmering = space(1)
        func high(_ x: [Float]) -> Double {
            // Energy of the first difference: weights the high end.
            var total = 0.0
            for i in 24_001..<x.count { let d = Double(x[i] - x[i - 1]); total += d * d }
            return total
        }
        #expect(high(shimmering) > high(plain) * 1.3)
        #expect(shimmering.allSatisfy { $0.isFinite })
    }

    @Test func newPresetsArePlayable() {
        for preset in [TapePreset.fripp, .disintegration, .clapping, .grainCloud, .tapeEcho] {
            let out = TapeLooper.render(TapeDemo.phrase(bars: 1), settings: preset.settings, rate: Self.rate, frames: 96_000)
            #expect(out.left.allSatisfy { $0.isFinite && abs($0) <= 1 }, "\(preset)")
            #expect(Self.energy(out.left[24_000...]) > 1e-5, "\(preset) is silent")
        }
    }
}
