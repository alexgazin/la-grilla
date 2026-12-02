import Foundation

// MARK: - 61 · A new song from a stem set (BUILD61_ARCHITECT §A1.7; group T owns this file)
//
// `StemProject.make` builds the song "Open the song" opens: named after the track, tempo and first downbeat from the
// drums stem, the key from other + bass, one section "Song", the chord draft on the chord track (muted, so the stems
// play the song as it is), and 4 stereo audio tracks (or 2 for "Vocals + backing") at unity gain, each lane marked
// with its `AudioTrack.stem` and coloured by `StemKind.color`. No steady tempo: the grid is off (a nominal tempo
// that fits the song, no downbeat alignment) and the stems play as they are. The song is schema 18.
public enum StemProjectError: Error, Equatable, Sendable {
    /// A set that is not finished (or holds no stems): nothing to build yet.
    case notReady
    /// The set is longer than a project holds at its tempo; take a range (design §1.3, `stems.range`).
    case tooLong(bars: Int)
}

public enum StemProject {
    /// Builds a new song from `record` in `layout`, with `analysis` (tempo, key, chords) when there is one (else the
    /// record's own).
    public static func make(record: StemSetRecord, layout: StemLayout, analysis: StemAnalysis?) throws -> Project {
        let kinds = layout.kinds
        let assets = kinds.compactMap { StemLibrary.assetRecord(for: record, kind: $0) }
        guard record.state == .ready, !assets.isEmpty, assets.count == kinds.count else { throw StemProjectError.notReady }
        let duration = assets.map(\.duration).max() ?? 0
        let found = analysis ?? record.analysis
        let tempo = found?.steadyBPM
        // A double-time reading is halved (the grid stays on the beat) before the song is refused as too long.
        let tempos = tempo.map { value in [value, value / 2].filter { $0 >= 40 } } ?? [nominalTempo(seconds: duration)]
        for bpm in tempos {
            let place = placement(firstBeat: tempo == nil ? nil : found?.firstBeat, bpm: bpm)
            let end = Double(place.start) + AudioTrackEditing.exactTicks(seconds: duration, bpm: bpm)
            let bars = max(1, Int((end / Double(barTicks)).rounded(.up)))
            guard bars <= maximumSongBars else { continue }
            return try build(record: record, kinds: kinds, assets: assets, analysis: found, bpm: bpm, bars: bars, start: place.start)
        }
        throw StemProjectError.tooLong(bars: bars(seconds: duration, bpm: tempo ?? 120))
    }

    static func build(record: StemSetRecord, kinds: [StemKind], assets: [AudioAssetRecord], analysis: StemAnalysis?, bpm: Double, bars: Int, start: Int) throws -> Project {
        let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var project = Project(name: String((title.isEmpty ? songName : title).prefix(120)), bars: bars)
        project.bpm = (bpm * 100).rounded() / 100
        project.sections[0].name = songName
        if let key = analysis?.keys?.first, (0..<12).contains(key.root) { project.keyRoot = key.root; project.minor = key.minor }
        if let chords = analysis?.chords, !chords.isEmpty {
            project.patterns[0].chords = chordEvents(chords, bpm: project.bpm, start: start, length: project.length)
            // The draft is data to read and edit; the stems already play the song.
            if !project.patterns[0].chords.isEmpty { project.tracks[0].mute = true }
        }
        var tracks: [AudioTrack] = []
        for (kind, asset) in zip(kinds, assets) {
            var track = AudioTrack(name: kind.title)
            track.gain = 0
            track.color = kind.color
            track.stem = StemRef(set: record.id, kind: kind)
            track.clips = [AudioClip(assetID: asset.id, start: start, offset: 0, duration: asset.duration)]
            tracks.append(track)
        }
        project.audioTracks = tracks
        project.audioAssets = assets
        project.remixOf = nil
        project.license = nil
        AudioTrackEditing.normalize(&project)
        try project.validate()
        return project
    }

    /// "Song" in the app's language (the one section of a new stems song).
    static var songName: String { NSLocalizedString("Song", tableName: "Stems", bundle: .main, value: "Song", comment: "Section of a stems song") }

    /// Where the stems' clip starts so the first downbeat lands on a bar line, keeping any pickup: 0 when the downbeat
    /// is at a bar of the stem's own time (or unknown), else the rest of a bar before it.
    public static func placement(firstBeat: Double?, bpm: Double) -> (start: Int, offset: Double) {
        guard let firstBeat, firstBeat.isFinite, firstBeat > 0.01, bpm.isFinite, bpm > 0 else { return (0, 0) }
        let bar = 240 / bpm
        let residual = firstBeat.truncatingRemainder(dividingBy: bar)
        guard residual > 0.01, bar - residual > 0.01 else { return (0, 0) }
        return (barTicks - AudioTrackEditing.ticks(seconds: residual, bpm: bpm), 0)
    }

    /// The tempo of a song without a steady beat: 120 when it fits in the project, else the fastest whole tempo that does.
    public static func nominalTempo(seconds: Double) -> Double {
        guard seconds.isFinite, seconds > 0 else { return 120 }
        let fitting = (Double(maximumSongBars) * 240 / (seconds + 0.5)).rounded(.down)
        return max(40, min(120, fitting))
    }

    /// The chord draft on the song's timeline: snapped to beats, at least a beat long, never overlapping, inside it.
    static func chordEvents(_ chords: [StemChord], bpm: Double, start: Int, length: Int) -> [ChordEvent] {
        var events: [ChordEvent] = []
        for chord in chords.sorted(by: { $0.onset < $1.onset }) where chord.onset.isFinite && chord.duration.isFinite && chord.duration > 0 {
            var tick = start + AudioTrackEditing.ticks(seconds: chord.onset, bpm: bpm)
            var end = start + AudioTrackEditing.ticks(seconds: chord.onset + chord.duration, bpm: bpm)
            tick = Int((Double(tick) / Double(ppq)).rounded()) * ppq
            end = Int((Double(end) / Double(ppq)).rounded()) * ppq
            tick = max(tick, events.last.map { $0.tick + $0.duration } ?? 0, 0)
            end = min(end, length)
            guard end - tick >= ppq else { continue }
            if let last = events.last, last.chord == chord.chord, last.tick + last.duration == tick {
                events[events.count - 1].duration += end - tick
            } else {
                events.append(ChordEvent(tick: tick, duration: end - tick, chord: chord.chord))
            }
        }
        return events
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

    /// The longest range a project holds at `bpm` (10 minutes at most).
    public static func longestRange(bpm: Double?) -> Double {
        guard let bpm, bpm.isFinite, bpm > 0 else { return StemSeparation.maximumSeconds }
        return min(StemSeparation.maximumSeconds, Double(maximumSongBars) * 240 / bpm)
    }

    /// The range offered first: from the start, as long as the project allows (design §1.3 "Take 0:00–4:16 ›").
    public static func suggestedRange(seconds: Double, bpm: Double?) -> StemRange {
        StemRange(start: 0, end: min(seconds, longestRange(bpm: bpm)))
    }

    /// `range` moved to start at `start`, kept inside the song and the project's limit.
    public static func range(startingAt start: Double, seconds: Double, bpm: Double?) -> StemRange {
        let length = min(seconds, longestRange(bpm: bpm))
        let from = max(0, min(start.isFinite ? start : 0, seconds - length))
        return StemRange(start: from, end: from + length)
    }
}
