import Foundation

// MARK: - 61 · A new song from a stem set (BUILD61_ARCHITECT §A1.7; group T owns this file)
//
// `StemProject.make` builds the song "Open the song" opens: named after the track, tempo and first downbeat from the
// drums stem, the key from other + bass, one section "Song", the chord draft on the chord track, and 4 stereo audio
// tracks (or 2 for "Vocals + backing") with clips at 0, each lane marked with its `AudioTrack.stem` and coloured by
// `StemKind.color`. No steady tempo: the grid is off and the stems play as they are. The song is schema 18.
//
// Step 0: the entry point exists and refuses (group T fills it); the range rule below is shared math.
public enum StemProjectError: Error, Equatable, Sendable {
    /// Step 0 (or a set without stems): nothing to build yet.
    case notReady
    /// The set is longer than a project holds at its tempo; take a range (design §1.3, `stems.range`).
    case tooLong(bars: Int)
}

public enum StemProject {
    /// Builds a new song from `record` in `layout`, with `analysis` (tempo, key, chords) when there is one.
    public static func make(record: StemSetRecord, layout: StemLayout, analysis: StemAnalysis?) throws -> Project {
        throw StemProjectError.notReady
    }

    /// Bars `seconds` take at `bpm` (rounded up).
    public static func bars(seconds: Double, bpm: Double) -> Int {
        guard seconds.isFinite, seconds > 0, bpm.isFinite, bpm > 0 else { return 0 }
        return Int((seconds * bpm / 240).rounded(.up))
    }

    /// True when a song of `seconds` at `bpm` needs a range: longer than 10 minutes or than `maximumSongBars`.
    public static func needsRange(seconds: Double, bpm: Double?) -> Bool {
        if seconds > StemSeparation.maximumSeconds { return true }
        guard let bpm else { return false }
        return bars(seconds: seconds, bpm: bpm) > maximumSongBars
    }
}
