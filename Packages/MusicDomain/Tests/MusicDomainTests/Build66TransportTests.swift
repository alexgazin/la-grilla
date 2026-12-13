import Foundation
import Testing
@testable import MusicDomain

/// 66 · The December 2026 guidelines for the transport, the loop, the playhead, the mixer and haptics.
@Suite("66 loop on the ruler")
struct LoopRulerDragTests {
    @Test func aDragAlongTheRulerDrawsALoopEitherWay() {
        // No loop yet: the finger goes down in bar 3 (index 2) and slides to bar 6.
        let grip = LoopRulerDrag.grip(at: 2.4, region: nil, barWidth: 96, songBars: 48)
        #expect(grip == .create(anchor: 2))
        #expect(LoopRulerDrag.region(for: grip, from: nil, to: 5.7, songBars: 48) == 2..<6)
        // Back past where it started: the loop runs the other way, and never shorter than one bar.
        #expect(LoopRulerDrag.region(for: grip, from: nil, to: 0.2, songBars: 48) == 0..<3)
        #expect(LoopRulerDrag.region(for: grip, from: nil, to: 2.9, songBars: 48) == 2..<3)
        // Past the song's ends it stops at them.
        #expect(LoopRulerDrag.region(for: grip, from: nil, to: 80, songBars: 48) == 2..<48)
        #expect(LoopRulerDrag.region(for: grip, from: nil, to: -9, songBars: 48) == 0..<3)
    }

    @Test func edgesMoveTheStartOrTheEndAndTheMiddleMovesTheLoop() {
        let loop = 4..<12
        // 96 pt bars: an edge grip is 16 pt (a sixth of a bar) either side of it.
        #expect(LoopRulerDrag.grip(at: 4.1, region: loop, barWidth: 96, songBars: 48) == .start)
        #expect(LoopRulerDrag.grip(at: 3.9, region: loop, barWidth: 96, songBars: 48) == .start)
        #expect(LoopRulerDrag.grip(at: 11.9, region: loop, barWidth: 96, songBars: 48) == .end)
        #expect(LoopRulerDrag.grip(at: 7.5, region: loop, barWidth: 96, songBars: 48) == .move(offset: 3.5))
        #expect(LoopRulerDrag.grip(at: 20, region: loop, barWidth: 96, songBars: 48) == .create(anchor: 20))

        #expect(LoopRulerDrag.region(for: .start, from: loop, to: 2.4, songBars: 48) == 2..<12)
        // The start never passes the end: one bar is left.
        #expect(LoopRulerDrag.region(for: .start, from: loop, to: 30, songBars: 48) == 11..<12)
        #expect(LoopRulerDrag.region(for: .end, from: loop, to: 15.6, songBars: 48) == 4..<16)
        #expect(LoopRulerDrag.region(for: .end, from: loop, to: 1, songBars: 48) == 4..<5)
        #expect(LoopRulerDrag.region(for: .end, from: loop, to: 99, songBars: 48) == 4..<48)
        // Moving keeps the length, inside the song.
        #expect(LoopRulerDrag.region(for: .move(offset: 3.5), from: loop, to: 10.5, songBars: 48) == 7..<15)
        #expect(LoopRulerDrag.region(for: .move(offset: 3.5), from: loop, to: 1, songBars: 48) == 0..<8)
        #expect(LoopRulerDrag.region(for: .move(offset: 3.5), from: loop, to: 60, songBars: 48) == 40..<48)
    }

    @Test func aShortLoopOnTheMapKeepsAMiddleAndTheWholeSongIsNoRegion() {
        // On the map a bar is 7 pt wide: a 2-bar loop is 14 pt, so each edge grip is a third of it.
        let short = 10..<12
        #expect(LoopRulerDrag.grip(at: 10.2, region: short, barWidth: 7, songBars: 48) == .start)
        #expect(LoopRulerDrag.grip(at: 11.0, region: short, barWidth: 7, songBars: 48) == .move(offset: 1))
        #expect(LoopRulerDrag.grip(at: 11.8, region: short, barWidth: 7, songBars: 48) == .end)
        // A loop over the whole song (a sketch looping) is no region: a drag draws a new loop.
        #expect(LoopRulerDrag.grip(at: 3.5, region: 0..<8, barWidth: 96, songBars: 8) == .create(anchor: 3))
    }

    @Test func theLoopsBarsStayInsideTheSong() {
        let song = 24 * barTicks
        #expect(SongLoop.range(start: 4 * barTicks, bars: 8, songLength: song) == 4 * barTicks..<12 * barTicks)
        #expect(SongLoop.range(start: 20 * barTicks, bars: 8, songLength: song) == 20 * barTicks..<song)
        // A start past the end (the song got shorter) comes back to its last bar; a start off a bar line snaps.
        #expect(SongLoop.range(start: 40 * barTicks, bars: 4, songLength: song) == 23 * barTicks..<song)
        #expect(SongLoop.range(start: 4 * barTicks + 100, bars: 1, songLength: song) == 4 * barTicks..<5 * barTicks)
        #expect(SongLoop.range(start: 0, bars: 4, songLength: 0) == 0..<0)
        #expect(SongLoop.keptRegion(startBar: 4, bars: 8, songBars: 24) == 4..<12)
        #expect(SongLoop.keptRegion(startBar: 20, bars: 8, songBars: 24) == 20..<24)
        #expect(SongLoop.keptRegion(startBar: 30, bars: 8, songBars: 24) == nil)
    }

    @Test func skipLoopPlaysOnFromTheBarAfterIt() {
        let song = 24 * barTicks
        #expect(SongLoop.skipTarget(range: 4 * barTicks..<12 * barTicks, songLength: song) == 12 * barTicks)
        #expect(SongLoop.skipTarget(range: 20 * barTicks..<song, songLength: song) == nil)
    }
}

@Suite("66 catch playhead")
struct CatchPlayheadTests {
    @Test func theCapsuleWaitsOutALoopWrapAndLeavesWithThePlayheadInView() {
        var capsule = CatchPlayhead()
        func shows(_ visible: Bool, _ time: Double) -> Bool { capsule.update(visible: visible, time: time) }
        #expect(!shows(true, 0))
        // A loop wrap: the playhead is out of view for a frame or two, then the follow has it again.
        #expect(!shows(false, 1.00))
        #expect(!shows(false, 1.05))
        #expect(!shows(true, 1.10))
        // Scrolled away by hand: after the delay it shows, and stays while the playhead is away.
        #expect(!shows(false, 2.0))
        #expect(shows(false, 2.0 + CatchPlayhead.delay))
        #expect(shows(false, 4.0))
        #expect(!shows(true, 4.1))
        #expect(!capsule.shown)
        _ = shows(false, 5); _ = shows(false, 6)
        capsule.reset()
        let shownAfterReset = capsule.shown, showsAtOnce = shows(false, 6.1)
        #expect(!shownAfterReset && !showsAtOnce)
    }

    @Test func visibilityAndWhereTheCatchTakesTheBars() {
        #expect(PlayheadFollow.isVisible(playheadX: 500, offset: 400, viewportWidth: 300))
        #expect(!PlayheadFollow.isVisible(playheadX: 800, offset: 400, viewportWidth: 300))
        #expect(!PlayheadFollow.isVisible(playheadX: 100, offset: 400, viewportWidth: 300))
        #expect(PlayheadFollow.isVisible(playheadX: 701, offset: 400, viewportWidth: 300), "On the right edge counts as in view")
        // The playhead at its resting third, never past the song's ends.
        #expect(PlayheadFollow.catchOffset(playheadX: 1300, viewportWidth: 300, contentWidth: 4000) == 1200)
        #expect(PlayheadFollow.catchOffset(playheadX: 50, viewportWidth: 300, contentWidth: 4000) == 0)
        #expect(PlayheadFollow.catchOffset(playheadX: 3990, viewportWidth: 300, contentWidth: 4000) == 3700)
        #expect(PlayheadFollow.isAhead(playheadX: 1300, offset: 400, viewportWidth: 300))
        #expect(!PlayheadFollow.isAhead(playheadX: 100, offset: 400, viewportWidth: 300))
    }

    @Test func followOffLeavesTheBarsAndAutomaticFollowsAgain() {
        var follow = PlayheadFollow()
        follow.mode = .off
        #expect(!follow.following)
        let held = follow.step(playheadX: 900, offset: 0, viewportWidth: 300, contentWidth: 4000, time: 0)
        let stillHeld = follow.step(playheadX: 1900, offset: 0, viewportWidth: 300, contentWidth: 4000, time: 0.1)
        #expect(held == nil && stillHeld == nil)
        follow.mode = .automatic
        #expect(follow.following)
        // The playhead is off the screen: straight to it, at the third.
        let caught = follow.step(playheadX: 1900, offset: 0, viewportWidth: 300, contentWidth: 4000, time: 0.2)
        #expect(caught == 1800)
        // A hand holds the bars: automatic, but not following until playback starts again.
        follow.hold()
        #expect(!follow.following)
        follow.resume()
        #expect(follow.following)
    }
}

@Suite("66 haptics")
struct HapticsPolicyTests {
    @Test func theBuiltInMicrophoneSilencesHapticsAndAHeadsetDoesNot() {
        #expect(HapticsPolicy.builtInMicrophoneOpen(inputPorts: ["MicrophoneBuiltIn"]))
        #expect(!HapticsPolicy.allowsDuringRecording(inputPorts: ["MicrophoneBuiltIn"]))
        // A wired headset, a Bluetooth headset or an interface records: the Taptic Engine is not in the take.
        for port in ["MicrophoneWired", "BluetoothHFP", "USBAudio", "LineIn"] {
            #expect(!HapticsPolicy.builtInMicrophoneOpen(inputPorts: [port]))
            #expect(HapticsPolicy.allowsDuringRecording(inputPorts: [port]))
        }
        // Nothing records (playback only: no inputs).
        #expect(HapticsPolicy.allowsDuringRecording(inputPorts: []))
        #expect(HapticsPolicy.builtInMicrophoneOpen(inputPorts: ["Mic"], builtIn: "Mic"))
    }

    @Test func aHapticPlaysOnlyWhenSwitchedOnAndTheMicrophoneIsNotOpen() {
        #expect(HapticsPolicy.plays(enabled: true, builtInMicrophoneOpen: false))
        #expect(!HapticsPolicy.plays(enabled: false, builtInMicrophoneOpen: false))
        #expect(!HapticsPolicy.plays(enabled: true, builtInMicrophoneOpen: true))
        #expect(!HapticsPolicy.plays(enabled: false, builtInMicrophoneOpen: true))
    }
}

@Suite("66 mixer")
struct MixSoloTests {
    @Test func unsoloAllClearsEverySoloAndNothingElse() throws {
        var project = Project.demo()
        project.tracks[0].solo = true
        project.tracks[1].solo = true
        project.tracks[1].mute = true
        project.tracks[1].gain = -6
        var take = AudioTrack(name: "Vocal")
        take.solo = true
        project.audioTracks = [take]
        project.normalizeSchema()
        #expect(MixSolo.count(project) == 3)
        #expect(MixSolo.any(project))
        MixSolo.unsoloAll(in: &project)
        #expect(MixSolo.count(project) == 0)
        #expect(!MixSolo.any(project))
        #expect(project.tracks[1].mute && project.tracks[1].gain == -6, "Mutes and levels stay")
        try project.validate()
    }
}

@Suite("66 system undo")
struct SystemUndoMirrorTests {
    private func step(_ history: inout History, _ project: inout Project, _ change: (inout Project) -> Void) throws {
        try history.apply(&project) { change(&$0) }
    }

    @Test func eachEditAddsOneUndoAndAppUndosTakeTheSameStep() throws {
        var history = History(), project = Project.demo()
        var marker = history.marker
        #expect(marker == UndoMarker())
        try step(&history, &project) { $0.bpm = 100 }
        #expect(SystemUndoMirror.steps(from: marker, to: history.marker) == [.register]); marker = history.marker
        try step(&history, &project) { $0.bpm = 101 }
        #expect(SystemUndoMirror.steps(from: marker, to: history.marker) == [.register]); marker = history.marker
        history.undo(&project)
        #expect(SystemUndoMirror.steps(from: marker, to: history.marker) == [.undo]); marker = history.marker
        history.redo(&project)
        #expect(SystemUndoMirror.steps(from: marker, to: history.marker) == [.redo]); marker = history.marker
        // The history sheet jumps two steps back: the system takes two.
        let jumped = history.undo(&project, steps: 2)
        #expect(jumped)
        #expect(SystemUndoMirror.steps(from: marker, to: history.marker) == [.undo, .undo]); marker = history.marker
        // A new edit after undoing: one undo action (the redo steps go, in the history and the system).
        try step(&history, &project) { $0.bpm = 90 }
        #expect(history.marker.redoDepth == 0)
        #expect(SystemUndoMirror.steps(from: marker, to: history.marker) == [.register]); marker = history.marker
        // Another song: a new history.
        #expect(SystemUndoMirror.steps(from: marker, to: History().marker) == [.reset])
        // Nothing moved: nothing to do.
        #expect(SystemUndoMirror.steps(from: marker, to: marker).isEmpty)
    }

    @Test func aMixerMoveIsOneUndoHoweverManyFramesItTakes() throws {
        var history = History(), project = Project.demo()
        let marker = history.marker
        try history.applyMix(&project, coalescing: false) { $0.tracks[0].gain = -3 }
        try history.applyMix(&project, coalescing: true) { $0.tracks[0].gain = -4 }
        try history.applyMix(&project, coalescing: true) { $0.tracks[0].gain = -5 }
        #expect(history.commits == 1)
        #expect(SystemUndoMirror.steps(from: marker, to: history.marker) == [.register])
    }
}
