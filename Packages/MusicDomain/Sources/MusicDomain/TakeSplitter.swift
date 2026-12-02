import Foundation

// MARK: - 60 · Loop recording into passes (architect A1.4; group V)
//
// Loop recording writes one continuous file across N cycles of the loop (capped at 600 s), so there
// are no gaps at the seams. After Stop the file is cut into passes at the cycle boundaries plus the
// recording latency; a last pass shorter than half the loop is dropped. Each pass becomes a take of
// the loop's group (`AudioComp.addLoopRecording`).

public enum TakeSplitter {
    public struct Pass: Equatable, Sendable {
        /// Seconds into the file heard at the loop's start (negative for a first pass that began
        /// inside the loop: recording started after the loop's start).
        public var offset: Double
        /// Seconds of the loop this pass really covers.
        public var covered: Double
    }

    /// The passes of a loop recording. `duration` is the file's length in seconds, `loop` the loop
    /// region in song ticks, `recordStart` the song tick where the file's first sample was heard
    /// before the input latency (the count-in or pre-roll included), `latency` the input delay in
    /// seconds. Pass k is heard from the loop's start at `latency + seconds(loop.start − recordStart)
    /// + k · loopSeconds` into the file. A pass covering less than half the loop is dropped, which
    /// drops a short last pass and a short first pass that began late in the loop.
    public static func passes(duration: Double, loop: Range<Int>, recordStart: Int, latency: Double, bpm: Double) -> [Pass] {
        guard duration.isFinite, duration > 0, !loop.isEmpty, bpm.isFinite, bpm > 0 else { return [] }
        let loopSeconds = AudioTrackEditing.seconds(ticks: loop.count, bpm: bpm)
        let skip = max(0, latency.isFinite ? latency : 0)
        // Where the loop's start is heard in the file on the first cycle (negative if the
        // recording began inside the loop: then that cycle is a partial pass).
        let lead = recordStart <= loop.lowerBound
            ? AudioTrackEditing.seconds(ticks: loop.lowerBound - recordStart, bpm: bpm)
            : -AudioTrackEditing.seconds(ticks: min(recordStart, loop.upperBound) - loop.lowerBound, bpm: bpm)
        var result: [Pass] = []
        var cycle = 0
        while cycle < 4_096 {
            let offset = skip + lead + Double(cycle) * loopSeconds
            guard offset < duration else { break }
            let from = max(offset, skip), to = min(offset + loopSeconds, duration)
            let covered = max(0, to - from)
            if covered >= loopSeconds / 2 { result.append(Pass(offset: offset, covered: covered)) }
            cycle += 1
        }
        return result
    }
}
