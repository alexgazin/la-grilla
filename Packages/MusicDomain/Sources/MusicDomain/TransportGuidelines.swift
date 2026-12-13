import Foundation

// 66 · The December 2026 guidelines for the transport, the loop, the playhead, the mixer and haptics (report
// «Гайдлайны музыкальных приложений декабрь 2026», «Транспорт, луп и плейхед», «Микшер и браузер звуков»,
// «Жесты и хаптика»). The rules live here, where they are tested; the app only draws them.

// MARK: - Loop on the ruler

/// 66 · A loop drawn by hand on the Grid's ruler, as Logic for iPad sets its cycle: a drag along the bar numbers
/// draws the loop and turns it on, an edge moves its start or its end, the middle moves it whole. Bars are song
/// bars from 0; a region is `lower..<upper` in whole bars, at least one bar long and inside the song.
public enum LoopRulerDrag {
    public enum Grip: Equatable, Sendable {
        /// A new loop from the bar the finger went down on.
        case create(anchor: Int)
        /// The loop's first bar.
        case start
        /// The loop's end (the bar after its last).
        case end
        /// The whole loop, taken `offset` bars from its start.
        case move(offset: Double)
    }

    /// How close to an edge (points) a finger takes the edge rather than the middle.
    public static let edgePoints = 16.0

    /// Where a finger that starts a drag at `x` (bars from the song's start) takes hold. `region` is the loop the
    /// ruler shows (nil: none); a loop over the whole song is no region to adjust, so a drag draws a new one. Around
    /// each edge the grip is `edgePoints` wide, never more than a third of the loop, so a short loop keeps a middle.
    public static func grip(at x: Double, region: Range<Int>?, barWidth: Double, songBars: Int) -> Grip {
        let anchor = bar(at: x, songBars: songBars)
        guard let region, !region.isEmpty, barWidth > 0, x.isFinite,
              region.lowerBound > 0 || region.upperBound < songBars else { return .create(anchor: anchor) }
        let zone = min(edgePoints, Double(region.count) * barWidth / 3) / barWidth
        let lower = Double(region.lowerBound), upper = Double(region.upperBound)
        let toStart = abs(x - lower), toEnd = abs(x - upper)
        if toStart <= zone || toEnd <= zone { return toStart <= toEnd ? .start : .end }
        if x > lower, x < upper { return .move(offset: x - lower) }
        return .create(anchor: anchor)
    }

    /// The loop while the finger that took `grip` is at `x`. `region` is the loop as it was when the drag began.
    public static func region(for grip: Grip, from region: Range<Int>?, to x: Double, songBars: Int) -> Range<Int> {
        let bars = max(1, songBars)
        let position = x.isFinite ? x : 0
        switch grip {
        case .create(let anchor):
            let first = min(max(0, anchor), bars - 1), current = bar(at: position, songBars: bars)
            return min(first, current)..<max(first, current) + 1
        case .start:
            guard let region else { return self.region(for: .create(anchor: bar(at: position, songBars: bars)), from: nil, to: position, songBars: bars) }
            let upper = min(bars, max(1, region.upperBound))
            let lower = min(upper - 1, max(0, Int(position.rounded())))
            return lower..<upper
        case .end:
            guard let region else { return self.region(for: .create(anchor: bar(at: position, songBars: bars)), from: nil, to: position, songBars: bars) }
            let lower = min(bars - 1, max(0, region.lowerBound))
            let upper = max(lower + 1, min(bars, Int(position.rounded())))
            return lower..<upper
        case .move(let offset):
            guard let region, !region.isEmpty else { return self.region(for: .create(anchor: bar(at: position, songBars: bars)), from: nil, to: position, songBars: bars) }
            let length = min(bars, region.count)
            let lower = min(bars - length, max(0, Int((position - offset).rounded())))
            return lower..<lower + length
        }
    }

    /// The bar under a point (bars from the song's start), inside the song.
    public static func bar(at x: Double, songBars: Int) -> Int {
        guard x.isFinite else { return 0 }
        return min(max(0, songBars - 1), max(0, Int(x.rounded(.down))))
    }
}

extension SongLoop {
    /// 66 · The bars a loop plays from `start` (a tick: a ruler loop's first bar or the selected part's start) for
    /// `bars` bars, inside the song; a start past the song's end comes back to its last bar.
    public static func range(start: Int, bars: Int, songLength: Int) -> Range<Int> {
        guard songLength > 0 else { return 0..<0 }
        let lastBar = max(0, (songLength - 1) / barTicks) * barTicks
        let lower = min(lastBar, max(0, start / barTicks * barTicks))
        return lower..<min(songLength, lower + max(1, bars) * barTicks)
    }

    /// 66 · "Skip loop": the song plays on from the bar after the loop; nil when the loop runs to the song's end
    /// (there is nothing after it to skip to).
    public static func skipTarget(range: Range<Int>, songLength: Int) -> Int? {
        range.upperBound < songLength ? range.upperBound : nil
    }

    /// 66 · A ruler loop kept for a song (start and length in bars), inside the song now; nil when the song has
    /// no bars left where it started.
    public static func keptRegion(startBar: Int, bars: Int, songBars: Int) -> Range<Int>? {
        guard songBars > 0, startBar >= 0, startBar < songBars, bars > 0 else { return nil }
        return startBar..<min(songBars, startBar + bars)
    }
}

// MARK: - Catch playhead

/// 66 · «К плейхеду»: while the song plays and the playhead is out of view (the follow is off, or a hand scrolled
/// the bars away), a capsule brings the bars back to it. It shows only after the playhead has been away for
/// `delay`, so a loop wrap or a seek that the follow brings back at once never flashes it, and leaves as soon as
/// the playhead is in view again.
public struct CatchPlayhead: Sendable {
    public static let delay = 0.3
    public private(set) var shown = false
    private var awaySince: Double?

    public init() {}

    /// One drawn frame while the song plays; returns whether the capsule shows.
    public mutating func update(visible: Bool, time: Double) -> Bool {
        if visible { awaySince = nil; shown = false; return shown }
        let since = awaySince ?? time
        awaySince = since
        if time - since >= Self.delay - 1e-9 { shown = true }
        return shown
    }

    /// The song stopped, or the bars came back to the playhead.
    public mutating func reset() { awaySince = nil; shown = false }
}

extension PlayheadFollow {
    /// 66 · Logic's Catch Playhead, two states: the bars follow the playhead while the song plays (`automatic`), or
    /// stay where the musician put them (`off`); either way «К плейхеду» brings them to it once.
    public enum Mode: String, CaseIterable, Sendable {
        case automatic, off
    }

    /// 66 · The playhead (content points) lies in the visible bars, give or take `margin` points.
    public static func isVisible(playheadX x: Double, offset: Double, viewportWidth width: Double, margin: Double = 2) -> Bool {
        guard x.isFinite, offset.isFinite, width > 0 else { return true }
        return x >= offset - margin && x <= offset + width + margin
    }

    /// 66 · Where «К плейхеду» scrolls the bars: the playhead at its resting third, inside the song.
    public static func catchOffset(playheadX x: Double, viewportWidth width: Double, contentWidth: Double) -> Double {
        guard x.isFinite, width > 0 else { return 0 }
        return min(max(0, contentWidth - width), max(0, x - restingAnchor * width))
    }

    /// 66 · The side the playhead is on while out of view (for the capsule's arrow): true when it is to the right.
    public static func isAhead(playheadX x: Double, offset: Double, viewportWidth width: Double) -> Bool {
        x > offset + width / 2
    }
}

// MARK: - Haptics

/// 66 · HIG Playing haptics: haptics are optional (a switch in Settings), short and consistent, and vibration must
/// not disturb the microphone. While the built-in microphone records, the Taptic Engine is heard in the take, so
/// haptics wait; through a headset, an audio interface or a Bluetooth microphone, and whenever nothing records,
/// they stay.
public enum HapticsPolicy {
    /// `AVAudioSession.Port.builtInMic.rawValue`.
    public static let builtInMicrophone = "MicrophoneBuiltIn"

    /// The route's inputs (raw port types) while the session can record: true when one is the built-in microphone.
    public static func builtInMicrophoneOpen(inputPorts: [String], builtIn: String = builtInMicrophone) -> Bool {
        inputPorts.contains(builtIn)
    }

    /// The value for `setAllowHapticsAndSystemSoundsDuringRecording`: allowed unless the built-in microphone records.
    public static func allowsDuringRecording(inputPorts: [String], builtIn: String = builtInMicrophone) -> Bool {
        !builtInMicrophoneOpen(inputPorts: inputPorts, builtIn: builtIn)
    }

    /// Whether a haptic plays now.
    public static func plays(enabled: Bool, builtInMicrophoneOpen: Bool) -> Bool { enabled && !builtInMicrophoneOpen }
}

// MARK: - Mixer

/// 66 · FL Studio Mobile 5's «Unsolo all»: one tap clears every solo, MIDI and audio tracks alike.
public enum MixSolo {
    /// How many tracks (MIDI and audio) are soloed.
    public static func count(_ project: Project) -> Int {
        project.tracks.filter(\.solo).count + (project.audioTracks ?? []).filter(\.solo).count
    }

    public static func any(_ project: Project) -> Bool { count(project) > 0 }

    /// Clears every solo; mutes, levels and pans stay.
    public static func unsoloAll(in project: inout Project) {
        for index in project.tracks.indices where project.tracks[index].solo { project.tracks[index].solo = false }
        guard let audio = project.audioTracks else { return }
        for index in audio.indices where audio[index].solo { project.audioTracks![index].solo = false }
    }
}

// MARK: - System undo

/// 66 · Where the song's history stands, for the system's Undo (the three-finger swipe and shake): commits so far,
/// and how many steps Undo and Redo can take.
public struct UndoMarker: Equatable, Sendable {
    public var commits: Int
    public var undoDepth: Int
    public var redoDepth: Int
    public init(commits: Int = 0, undoDepth: Int = 0, redoDepth: Int = 0) {
        self.commits = commits; self.undoDepth = undoDepth; self.redoDepth = redoDepth
    }
}

extension History {
    /// 66 · Where this history stands, for the system's Undo.
    public var marker: UndoMarker { UndoMarker(commits: commits, undoDepth: earlierStates.count, redoDepth: laterStates.count) }
}

/// 66 · HIG Gestures: a three-finger swipe left undoes and right redoes. iOS sends them to the window's undo
/// manager, so each step of the song's history is mirrored there as one undo action whose inverse is registered
/// when it runs. This says what the mirror does when the history moves from one marker to the next.
public enum SystemUndoMirror {
    public enum Step: Equatable, Sendable {
        /// A new edit: one more undo action (the system clears its redo steps, as the history did).
        case register
        /// An undo or redo made in the app (a button, a two-finger tap, the history sheet): the system's
        /// stacks take the same step without touching the song again.
        case undo, redo
        /// A new history (another song opened): the old actions go.
        case reset
    }

    public static func steps(from old: UndoMarker, to new: UndoMarker) -> [Step] {
        if new.commits < old.commits { return [.reset] + (new.undoDepth > 0 ? [.register] : []) }
        if new.commits > old.commits { return Array(repeating: .register, count: max(1, min(new.commits - old.commits, new.undoDepth))) }
        let undone = old.undoDepth - new.undoDepth, redone = new.undoDepth - old.undoDepth
        if undone > 0, new.redoDepth - old.redoDepth == undone { return Array(repeating: .undo, count: undone) }
        if redone > 0, old.redoDepth - new.redoDepth == redone { return Array(repeating: .redo, count: redone) }
        return []
    }
}
