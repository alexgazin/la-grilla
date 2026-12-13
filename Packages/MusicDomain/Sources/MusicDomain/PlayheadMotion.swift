import Foundation

/// 65 · The Grid's playhead between reads of the audio clock (Andrey's build-64 note: the line on the
/// grid seemed to "jump" when he tried to follow it). The transport is read 30 times a second (15 in
/// eco mode) from a timer, so drawing each read moved the line in uneven steps on a 60–120 Hz display.
/// Between reads the line advances at the rate the kernel actually played (ticks per rendered frame,
/// so practice tempo and tempo trims are in it), and a read that disagrees a little is eased in, not
/// snapped to. A seek, a loop wrap or a new song (half a beat or more away) is drawn at once.
public struct PlayheadInterpolator: Sendable {
    /// How long a small disagreement with a new read takes to fade (seconds, e-folding).
    public static let easeTime = 0.08
    /// Further than this from the drawn line, a read is a jump (seek, loop wrap), drawn at once.
    public static let snapDistance = Double(ppq) / 2

    public private(set) var anchorTick = 0.0
    public private(set) var anchorTime = 0.0
    /// The measured speed of the transport (0 until two reads show it moving, and during a count-in).
    public private(set) var ticksPerSecond = 0.0
    /// The tick drawn last.
    public private(set) var drawn = 0.0
    private var correction = 0.0
    private var lastTick: Double?
    private var lastClock: UInt64?
    private var moving = false

    public init() {}

    /// Takes the latest read of the transport (the same read again changes nothing) and returns the tick
    /// to draw at `time` (seconds, the display's frame time). `clock` counts rendered frames; `end` is
    /// the tick the line must not run past before a read says so (the loop's or the song's end);
    /// `maximumLead` caps how far past the last read it guesses (reads can stall).
    public mutating func tick(at time: Double, read tick: Double, clock: UInt64, sampleRate: Double, playing: Bool,
                              end: Double? = nil, maximumLead: Double = 0.1) -> Double {
        guard playing, tick.isFinite, time.isFinite else {
            // Stopped: the read is the position; the speed is measured again when it plays.
            anchorTick = tick.isFinite ? tick : 0; anchorTime = time.isFinite ? time : 0
            correction = 0; ticksPerSecond = 0; moving = false
            lastTick = anchorTick; lastClock = clock; drawn = anchorTick
            return drawn
        }
        if tick != lastTick || clock != lastClock {
            let predicted = moving ? position(at: time, end: nil, maximumLead: maximumLead) : drawn
            // The first read after Play has no moving read before it: the speed starts with the second.
            if moving, let lastTick, let lastClock, clock > lastClock, sampleRate > 0 {
                let frames = Double(clock - lastClock)
                if tick > lastTick {
                    let measured = (tick - lastTick) / frames * sampleRate
                    if measured.isFinite { ticksPerSecond = measured }
                } else if tick == lastTick {
                    ticksPerSecond = 0   // count-in, or a transport waiting for its takes
                }
                // A tick that went back (loop wrap, seek) keeps the speed it had.
            }
            let jump = abs(predicted - tick) >= Self.snapDistance || !moving
            correction = jump ? 0 : predicted - tick
            anchorTick = tick; anchorTime = time; moving = true
            lastTick = tick; lastClock = clock
            if jump { drawn = tick }
        }
        let next = position(at: time, end: end, maximumLead: maximumLead)
        // Forward only, unless a read jumped (handled above, where `drawn` was reset).
        drawn = abs(next - drawn) < Self.snapDistance ? max(drawn, next) : next
        return drawn
    }

    private func position(at time: Double, end: Double?, maximumLead: Double) -> Double {
        let elapsed = max(0, time - anchorTime)
        var value = anchorTick + ticksPerSecond * min(elapsed, max(0, maximumLead)) + correction * exp(-elapsed / Self.easeTime)
        // The loop's end: a guess never wraps the line; the read after the wrap does.
        if let end, anchorTick < end { value = min(value, end) }
        return value
    }
}

/// 65 · Where the Grid's bars scroll while the song plays: continuously with the playhead, which rests a
/// third of the way in (the music ahead stays in view), instead of the line running off the screen. The
/// musician's hands win: a scroll or a pinch by hand holds the follow, and the bars stay where they were put
/// until playback starts again (or the bars are brought back to the playhead). Taking over, the follow takes
/// the playhead where it is: past the third, the bars glide it back there instead of jumping. Under Reduce
/// Motion the bars turn a page at the right edge instead.
public struct PlayheadFollow: Sendable {
    /// Where the playhead rests, as a share of the visible bars.
    public static let restingAnchor = 1.0 / 3
    /// Reduce Motion turns the page when the playhead reaches this share of the width.
    public static let edge = 0.9
    /// How fast a playhead taken past the third glides back to it (seconds, e-folding).
    public static let settleTime = 0.8

    /// The musician scrolled by hand: the bars stay where they put them until `resume`.
    public private(set) var held = false
    /// 66 · Follow automatically, or leave the bars where they are (Settings › Transport); «К плейхеду» works in both.
    public var mode = Mode.automatic
    /// 66 · The bars follow the playhead now: the follow is automatic and no hand holds the bars.
    public var following: Bool { mode == .automatic && !held }
    /// Where the playhead is kept (a share of the width): the third, or where it was taken.
    public private(set) var anchor = restingAnchor
    /// The next frame with the playhead in view takes it where it is.
    private var catching = true
    private var lastTime: Double?

    public init() {}

    /// The musician's fingers took the bars: the follow lets go.
    public mutating func hold() { held = true }

    /// Playback starts (or the bars come back to the playhead): the follow takes over again.
    public mutating func resume() { held = false; catching = true; anchor = Self.restingAnchor; lastTime = nil }

    /// The follow paused without the musician (a sheet lay over the bars): it takes the playhead where it is
    /// now, as at Play, but a hold by hand stays.
    public mutating func reacquire() { catching = true; lastTime = nil }

    /// One frame: the offset to scroll the bars to, or nil to leave them. `x` is the playhead in content
    /// points, `offset` the bars' current scroll, `time` the frame time in seconds, `end` where playback
    /// wraps or stops (content points).
    public mutating func step(playheadX x: Double, offset: Double, viewportWidth width: Double, contentWidth: Double,
                              time: Double, pages: Bool = false, end: Double = .infinity) -> Double? {
        let maximumOffset = max(0, contentWidth - width)
        let elapsed = lastTime.map { min(0.25, max(0, time - $0)) } ?? 0
        lastTime = time
        guard following, width > 0, x.isFinite, offset.isFinite, maximumOffset > 0.5 else { return nil }
        let screen = x - offset
        func clamped(_ value: Double) -> Double { min(maximumOffset, max(0, value)) }
        let visible = screen >= 0 && screen <= width
        var caught = false
        if catching {
            catching = false
            // Taken where it is: the glide back to the third starts from here, never with a jump.
            if visible { anchor = max(Self.restingAnchor, screen / width); caught = true }
        }
        // All that is left to play before the loop wraps or the song ends is in view: the bars stay. A loop
        // that fits the screen never scrolls it (and comes round without a jump back). The playhead may reach
        // `end` itself, a hair past the right edge.
        if screen >= 0, x <= end, end <= offset + width + 0.5 { return nil }
        let target: Double
        if pages {
            guard !visible || screen >= Self.edge * width else { return nil }
            target = clamped(x - (1 - Self.edge) * width)
        } else if !visible {
            // A loop wrap or a seek took the playhead out of view: straight to it.
            anchor = Self.restingAnchor
            target = clamped(x - anchor * width)
        } else {
            if anchor > Self.restingAnchor, !caught {
                anchor = Self.restingAnchor + (anchor - Self.restingAnchor) * exp(-elapsed / Self.settleTime)
                if anchor - Self.restingAnchor < 0.001 { anchor = Self.restingAnchor }
            }
            // Before the anchor the playhead walks in and the bars stay.
            guard screen >= anchor * width else { return nil }
            target = clamped(x - anchor * width)
        }
        return abs(target - offset) >= 0.25 ? target : nil
    }
}
