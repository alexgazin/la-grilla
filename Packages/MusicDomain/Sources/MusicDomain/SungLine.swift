import Foundation

// MARK: - 60 · The sung line of a vocal track in song time (architect A3 rule 1, A6; group H)
//
// A take's notes live in take seconds (`VoiceTakeData`). The song hears them where a clip places the
// take (54) and where a take group's comp plays it (60, group V's comp): clip start plus the offset
// into the take. Harmonies, the lyric aligner, MIDI and MusicXML all read the lead through here.

public enum SungLine {
    /// A stretch of the song that plays a take: song ticks [start, end) from `offset` seconds into it.
    public struct Span: Equatable, Sendable {
        public var assetID: UUID
        public var offset: Double
        public var start: Int
        public var end: Int
        public init(assetID: UUID, offset: Double, start: Int, end: Int) { self.assetID = assetID; self.offset = offset; self.start = start; self.end = end }
    }

    /// A sung note placed in the song.
    public struct Placed: Equatable, Sendable {
        public var note: SungNote
        public var assetID: UUID
        /// Song ticks.
        public var tick: Int
        public var duration: Int
        public init(note: SungNote, assetID: UUID, tick: Int, duration: Int) { self.note = note; self.assetID = assetID; self.tick = tick; self.duration = duration }
        public var end: Int { tick + duration }
        public var pitch: Int { Int(note.pitch.rounded()) }
    }

    /// What plays on `track`: its clips (54) and the comp of each take group (60), in song order.
    /// Comp segments that play silence are left out.
    public static func spans(_ project: Project, track: AudioTrack) -> [Span] {
        var result = track.clips.map { Span(assetID: $0.assetID, offset: $0.offset, start: $0.start, end: $0.end(bpm: project.bpm)) }
        for group in track.takeGroups ?? [] {
            let takes = Dictionary(group.takes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for segment in group.comp {
                guard let id = segment.take, let take = takes[id], take.muted != true else { continue }
                let skipped = AudioTrackEditing.seconds(ticks: segment.start - group.start, bpm: project.bpm)
                result.append(Span(assetID: take.assetID, offset: take.offset + skipped, start: segment.start, end: segment.end))
            }
        }
        return result.filter { $0.end > $0.start }.sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
    }

    /// The track's sung notes in song order (a note sits in the span where its onset is heard), within
    /// `range` when given. A note heard twice (a looped clip) appears twice.
    public static func notes(_ project: Project, track: AudioTrack, range: Range<Int>? = nil) -> [Placed] {
        var result: [Placed] = []
        var seen = Set<String>()
        for span in spans(project, track: track) {
            guard let take = project.voiceTake(span.assetID) else { continue }
            let spanSeconds = AudioTrackEditing.seconds(ticks: span.end - span.start, bpm: project.bpm)
            for note in take.notes where note.onset >= span.offset && note.onset < span.offset + spanSeconds {
                let tick = span.start + AudioTrackEditing.ticks(seconds: note.onset - span.offset, bpm: project.bpm)
                let length = min(span.end - tick, AudioTrackEditing.ticks(seconds: note.duration, bpm: project.bpm))
                guard length > 0, tick < span.end, seen.insert("\(note.id.uuidString)|\(tick)").inserted else { continue }
                if let range, tick >= range.upperBound || tick + length <= range.lowerBound { continue }
                result.append(Placed(note: note, assetID: span.assetID, tick: tick, duration: length))
            }
        }
        return result.sorted { $0.tick == $1.tick ? $0.note.pitch > $1.note.pitch : $0.tick < $1.tick }
    }

    /// Audio tracks that carry a sung line: vocal tracks, and any track whose takes were analysed.
    public static func vocalTracks(_ project: Project) -> [AudioTrack] {
        guard let takes = project.voiceTakes, !takes.isEmpty else { return [] }
        let analysed = Set(takes.map(\.assetID))
        return (project.audioTracks ?? []).filter { track in
            spans(project, track: track).contains { analysed.contains($0.assetID) }
        }
    }

    /// A monophonic line: where notes overlap the later one cuts the earlier (as a singer would).
    public static func monophonic(_ notes: [Placed]) -> [Placed] {
        var line: [Placed] = []
        for note in notes {
            if let last = line.last, note.tick < last.end {
                if note.tick == last.tick { continue }
                line[line.count - 1].duration = note.tick - last.tick
            }
            line.append(note)
        }
        return line
    }

    /// "Make a melody from the voice" (design §2.3): a new melody track with the sung line's notes,
    /// rounded, with their syllables, in each part's pattern (as "Add melody" of voice → MIDI).
    /// Returns the new track's id.
    @discardableResult
    public static func makeMelody(from trackID: UUID, in project: inout Project) throws -> UUID {
        guard let track = project.audioTracks?.first(where: { $0.id == trackID }) else { throw MusicError.invalidProject }
        let line = monophonic(notes(project, track: track))
        guard !line.isEmpty else { throw MusicError.invalidProject }
        try project.addMelody(name: String(track.name.prefix(40)))
        guard let melody = project.tracks.last else { throw MusicError.invalidProject }
        for clip in melody.clips {
            guard let index = project.patterns.firstIndex(where: { $0.id == clip.patternID }) else { continue }
            project.patterns[index].notes = line.compactMap { placed -> NoteEvent? in
                guard placed.tick >= clip.start, placed.tick < clip.start + clip.length, (0...127).contains(placed.pitch) else { return nil }
                var note = NoteEvent(tick: placed.tick - clip.start, duration: max(1, min(placed.duration, clip.start + clip.length - placed.tick)), pitch: placed.pitch,
                                     velocity: max(1, min(127, Int(60 + 50 * placed.note.confidence))), confidence: placed.note.confidence)
                note.syllable = placed.note.syllable.flatMap { text in text == LyricAligner.melisma ? nil : text }
                return note
            }
        }
        return melody.id
    }

    /// The take-time position of a song tick on `track`, through the span that plays there.
    public static func takeTime(at tick: Int, project: Project, track: AudioTrack) -> (assetID: UUID, seconds: Double)? {
        guard let span = spans(project, track: track).last(where: { $0.start <= tick && tick < $0.end }) else { return nil }
        return (span.assetID, span.offset + AudioTrackEditing.seconds(ticks: tick - span.start, bpm: project.bpm))
    }
}
