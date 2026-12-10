import Foundation
import Testing
@testable import MusicDomain
import AudioDSP

/// 65 · Andrey's build-64 notes on the Grid: the loop that held a 44-bar song in its Intro, no zooming
/// out far enough to see the song as a map, and a playhead that seemed to jump.
@Suite("65 song loop")
struct SongLoopTests {
    private func parts(_ bars: [(String, Int)]) -> [Section] {
        var start = 0
        return bars.map { name, length in defer { start += length * barTicks }; return Section(name: name, start: start, length: length * barTicks) }
    }

    @Test func aSongWithPartsPlaysThroughAndASketchLoops() {
        #expect(SongLoop.loopsByDefault(sectionCount: 1))
        #expect(!SongLoop.loopsByDefault(sectionCount: 2))
        #expect(!SongLoop.loopsByDefault(sectionCount: 11))
    }

    @Test func wholeSongFromAFourBarSketchNoLongerLoopsItsFirstFourBars() throws {
        // Whole song starts from an empty 4-bar song (loop on, 4 bars), then becomes 44 bars in 9 parts.
        let next = try #require(SongLoop.afterEdit(loopBars: 4, oldBars: 4, newBars: 44, oldSections: 1, newSections: 9))
        #expect(next.bars == 44)
        #expect(next.loop == false)
        // Undo brings the sketch back as it was: four bars, looping.
        let back = try #require(SongLoop.afterEdit(loopBars: 44, oldBars: 44, newBars: 4, oldSections: 9, newSections: 1))
        #expect(back.bars == 4 && back.loop == true)
    }

    @Test func aWholeSongLoopFollowsTheSongAndAPartLoopStaysAsSet() throws {
        // A song with parts that loops whole (an imported song, the workout) gains a part: still the whole song.
        let grown = try #require(SongLoop.afterEdit(loopBars: 32, oldBars: 32, newBars: 40, oldSections: 3, newSections: 4))
        #expect(grown.bars == 40 && grown.loop == nil)
        // The musician looped 4 bars of a 32-bar song: an edit elsewhere leaves that loop alone.
        #expect(SongLoop.afterEdit(loopBars: 4, oldBars: 32, newBars: 40, oldSections: 3, newSections: 4) == nil)
        // Splitting a one-part sketch keeps its length and its loop.
        let split = try #require(SongLoop.afterEdit(loopBars: 4, oldBars: 4, newBars: 4, oldSections: 1, newSections: 2))
        #expect(split.bars == 4 && split.loop == nil)
        // A note edit changes neither the length nor the parts.
        #expect(SongLoop.afterEdit(loopBars: 4, oldBars: 4, newBars: 4, oldSections: 1, newSections: 1) == nil)
    }

    @Test func theChipNamesThePartAndBarsOnlyWhilePlaybackIsHeld() throws {
        let song = parts([("Intro", 4), ("Verse", 8), ("Chorus", 8), ("Outro", 4)])
        let length = 24 * barTicks
        let intro = try #require(SongLoop.span(range: 0..<4 * barTicks, songLength: length, sections: song))
        #expect(intro.title == "Intro" && intro.bars == "1–4")
        let across = try #require(SongLoop.span(range: 4 * barTicks..<20 * barTicks, songLength: length, sections: song))
        #expect(across.title == "Verse – Chorus" && across.bars == "5–20")
        let inside = try #require(SongLoop.span(range: 4 * barTicks..<5 * barTicks, songLength: length, sections: song))
        #expect(inside.title == "Verse" && inside.bars == "5")
        // From a part to the song's end still holds playback (it wraps to bar 5, not bar 1).
        let toEnd = try #require(SongLoop.span(range: 4 * barTicks..<length, songLength: length, sections: song))
        #expect(toEnd.title == "Verse – Outro" && toEnd.bars == "5–24")
        // The whole song looping holds nothing.
        #expect(SongLoop.span(range: 0..<length, songLength: length, sections: song) == nil)
        #expect(SongLoop.span(range: 0..<0, songLength: length, sections: song) == nil)
    }
}

@Suite("65 zoom out to the whole song")
struct WholeSongZoomTests {
    @Test func aLongSongFitsTheWidthOnEveryLayout() throws {
        // iPhone portrait and landscape timelines, a regular and a wide iPad, for 44 and 64 bars.
        for viewport in [303.0, 321.0, 660.0, 756.0, 1000.0, 1200.0] {
            for bars in [24, 44, 64] {
                let fit = TimelineZoom.fitWidth(viewportWidth: viewport, barCount: bars)
                #expect(Double(bars) * fit <= viewport, "never wider than the view: \(bars) bars in \(viewport)")
                #expect(Double(bars) * fit > viewport - Double(bars) * 0.25 - 0.001, "and no narrower than it needs")
                #expect(TimelineZoom.minimumWidth(viewportWidth: viewport, barCount: bars) <= fit)
            }
        }
    }

    @Test func pinchingOutStopsWithTheWholeSongInView() throws {
        let pinch = try #require(TimelineZoom(barWidth: 80, offset: 1200, viewportWidth: 321, anchorX: 160, barCount: 44))
        let out = try #require(pinch.position(magnification: 0.01))
        #expect(out.barWidth == TimelineZoom.fitWidth(viewportWidth: 321, barCount: 44))
        #expect(out.offset == 0)
        #expect(44 * out.barWidth <= 321)
    }

    @Test func shortSongsKeepTheClassicLimits() {
        // Four bars on an iPhone: 68 pt is still the narrowest, as before.
        #expect(TimelineZoom.minimumWidth(viewportWidth: 321, barCount: 4) == TimelineZoom.minimumBarWidth)
        #expect(TimelineZoom.clampedWidth(10, viewportWidth: 321, barCount: 4) == 68)
        #expect(TimelineZoom.clampedWidth(2, viewportWidth: 321, barCount: 44) == TimelineZoom.fitWidth(viewportWidth: 321, barCount: 44))
        #expect(TimelineZoom.clampedWidth(900, viewportWidth: 321, barCount: 44) == TimelineZoom.maximumBarWidth)
        #expect(TimelineZoom.fitWidth(viewportWidth: 0, barCount: 44) == TimelineZoom.minimumBarWidth)
    }
}

@Suite("65 smooth playhead")
struct PlayheadInterpolatorTests {
    /// 120 BPM at 48 kHz: 1920 ticks a second, 0.04 ticks a frame.
    let rate = 48_000.0, speed = 1920.0

    /// Reads 30 times a second with a little timer jitter, drawn 120 times a second.
    @Test func betweenReadsTheLineMovesEvenlyAndNeverBack() {
        var playhead = PlayheadInterpolator()
        var drawn: [Double] = []
        let jitter = [0.0, 0.004, -0.003, 0.006, -0.005, 0.002]
        var nextRead = 0.0, readIndex = 0, tick = 0.0, clock: UInt64 = 0
        _ = playhead.tick(at: 0, read: 0, clock: 0, sampleRate: rate, playing: false)
        for frame in 0..<240 {
            let time = Double(frame) / 120
            if time >= nextRead {
                // The read is as old as the timer that made it (up to a frame before it is drawn).
                tick = nextRead * speed; clock = UInt64(nextRead * rate)
                readIndex += 1; nextRead = Double(readIndex) / 30 + jitter[readIndex % jitter.count]
            }
            drawn.append(playhead.tick(at: time, read: tick, clock: clock, sampleRate: rate, playing: true))
        }
        let steps = zip(drawn.dropFirst(), drawn).map { $0 - $1 }
        #expect(steps.allSatisfy { $0 >= 0 }, "forward only")
        // After the first reads, every frame moves (a 30 Hz picture would stand still for 3 frames of 4)…
        let settled = steps.dropFirst(24)
        #expect(settled.filter { $0 == 0 }.count <= 2)
        // …and by about one frame's worth (16 ticks at 120 Hz), never a read's worth at once (64).
        #expect(settled.allSatisfy { $0 < 40 })
        // The line stays with the music: within a few ms of the true position.
        #expect(abs(drawn.last! - 239.0 / 120 * speed) < speed * 0.03)
    }

    @Test func aCountInHoldsTheLineAndPlayStartsItWithoutAJump() {
        var playhead = PlayheadInterpolator()
        _ = playhead.tick(at: 0, read: 7680, clock: 1000, sampleRate: rate, playing: false)
        // Counting in: the clock runs, the tick does not.
        for read in 1...6 {
            let time = Double(read) / 30
            let drawn = playhead.tick(at: time, read: 7680, clock: 1000 + UInt64(time * rate), sampleRate: rate, playing: true)
            #expect(drawn == 7680)
            let r1 = playhead.tick(at: time + 0.016, read: 7680, clock: 1000 + UInt64(time * rate), sampleRate: rate, playing: true)
            #expect(r1 == 7680)
        }
        #expect(playhead.ticksPerSecond == 0)
    }

    @Test func aLoopWrapOrASeekIsDrawnAtOnce() {
        var playhead = PlayheadInterpolator()
        let end = 4.0 * Double(barTicks)
        _ = playhead.tick(at: 0, read: end - 200, clock: 0, sampleRate: rate, playing: true)
        _ = playhead.tick(at: 1.0 / 30, read: end - 136, clock: 1600, sampleRate: rate, playing: true)
        // Guessing never runs the line past the loop's end, before the read says it wrapped.
        let guessed = playhead.tick(at: 0.2, read: end - 136, clock: 1600, sampleRate: rate, playing: true, end: end, maximumLead: 1)
        #expect(guessed <= end)
        let wrapped = playhead.tick(at: 0.21, read: 40, clock: 10_080, sampleRate: rate, playing: true, end: end)
        #expect(wrapped == 40)
        // A read already past `end` (an audition beyond the loop) is not held back.
        let beyond = playhead.tick(at: 0.25, read: end + 900, clock: 12_000, sampleRate: rate, playing: true, end: end)
        #expect(beyond == end + 900)
    }

    @Test func stalledReadsStopTheGuessAndStopShowsTheRead() {
        var playhead = PlayheadInterpolator()
        _ = playhead.tick(at: 0, read: 0, clock: 0, sampleRate: rate, playing: true)
        _ = playhead.tick(at: 1.0 / 30, read: 64, clock: 1600, sampleRate: rate, playing: true)
        #expect(abs(playhead.ticksPerSecond - speed) < 0.001)
        let late = playhead.tick(at: 2, read: 64, clock: 1600, sampleRate: rate, playing: true, maximumLead: 0.1)
        #expect(late <= 64 + speed * 0.1 + 0.001, "no more than the lead past the last read")
        let r2 = playhead.tick(at: 2.1, read: 3000, clock: 99_000, sampleRate: rate, playing: false)
        #expect(r2 == 3000)
    }

    @Test func ecoModeDrawsAtThirtyAndGuessesThreeReadsAhead() {
        #expect(EcoMode.playheadFrameInterval(lowPower: false) == nil)
        #expect(EcoMode.playheadFrameInterval(lowPower: true) == 1.0 / 30)
        #expect(abs(EcoMode.playheadLead(lowPower: false) - 0.1) < 1e-9)
        #expect(abs(EcoMode.playheadLead(lowPower: true) - 0.2) < 1e-9)
        // Under a sheet: at the read rate, as before 65.
        #expect(EcoMode.playheadFrameInterval(lowPower: false, covered: true) == 1.0 / 30)
        #expect(EcoMode.playheadFrameInterval(lowPower: true, covered: true) == 1.0 / 15)
    }
}

@Suite("65 follow the playhead")
struct PlayheadFollowTests {
    let width = 320.0, content = 44.0 * 80

    @Test func theBarsWaitForTheThirdThenScrollWithThePlayhead() throws {
        var follow = PlayheadFollow()
        let r3 = follow.step(playheadX: 50, offset: 0, viewportWidth: width, contentWidth: content, time: 0)
        #expect(r3 == nil)
        let firstStep = follow.step(playheadX: 140, offset: 0, viewportWidth: width, contentWidth: content, time: 0.01)
        let first = try #require(firstStep)
        #expect(abs(first - (140 - width / 3)) < 1e-9)
        // Continuous: a frame later, a fraction of a point further (no page jump).
        let nextStep = follow.step(playheadX: 140.4, offset: first, viewportWidth: width, contentWidth: content, time: 0.018)
        let next = try #require(nextStep)
        #expect(next - first > 0 && next - first < 1)
        // At the song's end the bars stop and the playhead walks on.
        let r4 = follow.step(playheadX: content - 10, offset: content - width, viewportWidth: width, contentWidth: content, time: 1)
        #expect(r4 == nil)
    }

    @Test func aSongThatFitsNeverScrollsAndAWrapGoesStraightBack() throws {
        var follow = PlayheadFollow()
        let r5 = follow.step(playheadX: 300, offset: 0, viewportWidth: width, contentWidth: width, time: 0)
        #expect(r5 == nil)
        // A loop wrap from bar 30 to bar 1: the playhead left the view; straight to it.
        let backStep = follow.step(playheadX: 4, offset: 29 * 80 - width / 3, viewportWidth: width, contentWidth: content, time: 0.1)
        let back = try #require(backStep)
        #expect(back == 0)
    }

    @Test func aScrollByHandHoldsTheBarsUntilPlaybackStartsAgain() throws {
        var follow = PlayheadFollow()
        _ = follow.step(playheadX: 400, offset: 400 - width / 3, viewportWidth: width, contentWidth: content, time: 0)
        follow.hold()
        // Looking ahead, back, or with the playhead walking past the third and up to the edge: nothing moves.
        var x = 410.0, time = 0.0
        for offset in [600.0, 0, 300] {
            for _ in 0..<120 {
                x += 2; time += 1.0 / 120
                let stepped = follow.step(playheadX: x, offset: offset, viewportWidth: width, contentWidth: content, time: time)
                #expect(stepped == nil)
            }
        }
        #expect(follow.held)
    }

    @Test func takingOverPastTheThirdGlidesBackInsteadOfJumping() throws {
        var follow = PlayheadFollow()
        follow.hold()
        follow.resume()
        #expect(!follow.held)
        // Play starts with the playhead at 60 % of the view: taken where it is (nothing moves this frame)…
        let r9 = follow.step(playheadX: 192, offset: 0, viewportWidth: width, contentWidth: content, time: 0)
        #expect(r9 == nil)
        #expect(abs(follow.anchor - 0.6) < 1e-9)
        // …and glided back to the third over the next seconds, a little faster than the music.
        var offset = 0.0, x = 192.0, time = 0.0
        for _ in 0..<360 {
            x += 0.4; time += 1.0 / 120
            let stepped = follow.step(playheadX: x, offset: offset, viewportWidth: width, contentWidth: content, time: time)
            if let next = stepped {
                #expect(next - offset < 3, "a glide, not a jump")
                #expect(next >= offset, "never back")
                offset = next
            }
        }
        #expect(abs((x - offset) / width - PlayheadFollow.restingAnchor) < 0.02)
    }

    @Test func reduceMotionTurnsPagesAndPlayResumes() throws {
        var follow = PlayheadFollow()
        let r11 = follow.step(playheadX: 200, offset: 0, viewportWidth: width, contentWidth: content, time: 0, pages: true)
        #expect(r11 == nil)
        let pageStep = follow.step(playheadX: 300, offset: 0, viewportWidth: width, contentWidth: content, time: 0.1, pages: true)
        let page = try #require(pageStep)
        #expect(abs(page - (300 - width * 0.1)) < 1e-9)
        follow.hold()
        follow.resume()
        #expect(!follow.held && follow.anchor == PlayheadFollow.restingAnchor)
    }

    /// Build-65 CI (the pinch test in clip mode): a 4-bar loop on screen in an 8-bar timeline scrolled away
    /// under the musician's hand, and jumped back at every wrap.
    @Test func aLoopInViewNeverScrollsTheBarsAndComesRoundWithoutAJump() throws {
        let clips = 8.0 * 80, loopEnd = 4.0 * 80
        var follow = PlayheadFollow()
        var time = 0.0
        for _ in 0..<2 {
            // Up to the loop's end itself (the drawn playhead stops there until the wrap is read).
            for frame in 0...800 {
                let stepped = follow.step(playheadX: min(loopEnd, Double(frame) * 0.4), offset: 0, viewportWidth: width, contentWidth: clips,
                                          time: time, end: loopEnd)
                #expect(stepped == nil)
                time += 1.0 / 120
            }
        }
        // Without the loop's end, the same playhead past the third scrolls the bars.
        var free = PlayheadFollow()
        _ = free.step(playheadX: 0, offset: 0, viewportWidth: width, contentWidth: clips, time: 0)
        let scrolled = free.step(playheadX: 200, offset: 0, viewportWidth: width, contentWidth: clips, time: 0.01)
        #expect(scrolled != nil)
    }

    @Test func aPartLoopFurtherOnIsBroughtIntoViewThenStays() throws {
        let start = 8.0 * 80, loopEnd = 12.0 * 80
        var follow = PlayheadFollow()
        // Bars 9–12 loop while bars 1–4 are on screen: straight to the playhead.
        let toStep = follow.step(playheadX: start, offset: 0, viewportWidth: width, contentWidth: content, time: 0, end: loopEnd)
        var offset = try #require(toStep)
        #expect(abs(offset - (start - width / 3)) < 1e-9)
        // It follows until the loop's last bar is in view; then the bars stay.
        var x = start, time = 0.0
        while x < loopEnd {
            x = min(loopEnd, x + 0.4); time += 1.0 / 120
            let stepped = follow.step(playheadX: x, offset: offset, viewportWidth: width, contentWidth: content, time: time, end: loopEnd)
            if let next = stepped { offset = next }
        }
        #expect(offset + width >= loopEnd - 0.5 && offset + width <= loopEnd + 1)
        // Round again: bar 9 is in view and nothing moves.
        let wrapped = follow.step(playheadX: start, offset: offset, viewportWidth: width, contentWidth: content, time: time + 1.0 / 120, end: loopEnd)
        #expect(wrapped == nil)
    }

    @Test func afterASheetTheFollowTakesThePlayheadWhereItIsAndAHoldStays() throws {
        var follow = PlayheadFollow()
        let offset = 200 - width / 3
        _ = follow.step(playheadX: 200, offset: offset, viewportWidth: width, contentWidth: content, time: 0)
        // A sheet lay over the bars (the follow waited) and the playhead walked on to 70 % of the view:
        // taken where it is, nothing moves this frame…
        follow.reacquire()
        let taken = follow.step(playheadX: offset + 0.7 * width, offset: offset, viewportWidth: width, contentWidth: content, time: 5)
        #expect(taken == nil)
        #expect(abs(follow.anchor - 0.7) < 1e-9)
        // …and the next frame glides on.
        let glideStep = follow.step(playheadX: offset + 0.7 * width + 0.4, offset: offset, viewportWidth: width, contentWidth: content, time: 5 + 1.0 / 120)
        let glide = try #require(glideStep)
        #expect(glide > offset && glide - offset < 3, "a glide, not a jump")
        // Played out of view meanwhile: straight to it.
        follow.reacquire()
        let farStep = follow.step(playheadX: 2000, offset: offset, viewportWidth: width, contentWidth: content, time: 9)
        let far = try #require(farStep)
        #expect(abs(far - (2000 - width / 3)) < 1e-9)
        // A hold by hand outlasts a sheet.
        follow.hold()
        follow.reacquire()
        #expect(follow.held)
        let held = follow.step(playheadX: 2400, offset: far, viewportWidth: width, contentWidth: content, time: 10)
        #expect(held == nil)
    }
}

@Suite("65 play on from a loop")
struct LoopReleaseKernelTests {
    /// 120 BPM at 48 kHz: a bar is 3840 ticks and 96 000 frames.
    private func render(_ kernel: OpaquePointer, frames: Int) {
        var left = [Float](repeating: 0, count: 4_000), right = left
        var remaining = frames
        while remaining > 0 { let count = min(remaining, 4_000); lg_render(kernel, &left, &right, Int32(count)); remaining -= count }
    }

    /// Bars 1–2 loop inside a 4-bar song; halfway into bar 2 (the loop's last bar) a new snapshot arrives,
    /// released (no loop, the whole song) or not (the same loop). Returns the tick one bar later.
    private func tickAfterSnapshotInTheLastBar(released: Bool) throws -> Double {
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        var note = LGNote(tick: 0, duration: 960, pitch: 60, velocity: 100, track: 0, pad: -1, instrument: 0)
        #expect(lg_submit(kernel, &note, 1, 120, 0, 7_680, 1, 1) != 0)
        lg_seek(kernel, 0); render(kernel, frames: 1); lg_play(kernel, 1)
        render(kernel, frames: 120_000)
        let before = lg_tick(kernel)
        #expect(before > 3_840 && before < 7_680)
        #expect(lg_submit(kernel, &note, 1, 120, 0, released ? 15_360 : 7_680, released ? 0 : 1, 2) != 0)
        render(kernel, frames: 96_000)
        return lg_tick(kernel)
    }

    /// The musician lets the song play on in the loop's last bar: bar 3 follows, not bar 1 once more.
    @Test func releasingTheLoopInItsLastBarPlaysOnIntoTheNextBar() throws {
        let tick = try tickAfterSnapshotInTheLastBar(released: true)
        #expect(tick > 7_680 && tick < 11_520, "playing on in bar 3, not back at the start: \(tick)")
    }

    /// An edit that keeps the loop still goes round at the loop's end.
    @Test func anUnchangedLoopStillGoesRound() throws {
        let tick = try tickAfterSnapshotInTheLastBar(released: false)
        #expect(tick > 0 && tick < 3_840, "back in bar 1: \(tick)")
    }
}
