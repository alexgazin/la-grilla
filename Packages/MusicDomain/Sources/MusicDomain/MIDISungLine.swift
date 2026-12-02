import Foundation

// MARK: - 60 · The sung line and harmony lines in MIDI and MusicXML (architect A6 "Export"; group H)
//
// A song with analysed vocal takes exports each vocal track's sung line as its own MIDI track
// (rounded pitches, lyric meta events from the syllables under the notes, none for a melisma) and
// its harmony lines after it, through `MIDIExtras.extraTracks`. A song without sung-note data adds
// nothing, so its MIDI file stays byte-identical. MusicXML writes `syllabic` as begin, middle, end
// or single, with `<extend/>` on a syllable held over a melisma; without a melody track the sung
// line becomes the lead sheet's line.

public enum MIDISungLine {
    /// Tracks a MIDI file may carry after the song's own (`MIDIExporter.sequence`).
    static let maximumTracks = 8

    /// The sung lines (and harmony lines) of the song over `range`, ticks from its start.
    public static func tracks(_ project: Project, range: Range<Int>) -> [MIDIExtraTrack] {
        var result: [MIDIExtraTrack] = []
        var channel = 15
        func clipped(_ tick: Int, _ duration: Int) -> (Int, Int)? {
            let start = max(tick, range.lowerBound), end = min(tick + duration, range.upperBound)
            return end > start && tick >= range.lowerBound ? (start - range.lowerBound, end - start) : nil
        }
        for track in SungLine.vocalTracks(project) {
            guard result.count < maximumTracks else { break }
            let line = SungLine.monophonic(SungLine.notes(project, track: track))
            let notes = line.compactMap { placed -> CompiledNote? in
                guard let (tick, duration) = clipped(placed.tick, placed.duration), (0...127).contains(placed.pitch) else { return nil }
                var note = CompiledNote(tick: tick, duration: duration, pitch: placed.pitch, velocity: max(1, min(127, Int(60 + 50 * placed.note.confidence))), track: 0)
                if let syllable = placed.note.syllable, syllable != LyricAligner.melisma, !syllable.isEmpty { note.lyric = syllable }
                return note
            }
            if !notes.isEmpty {
                result.append(MIDIExtraTrack(name: String((track.name + " — sung line").prefix(120)), channel: channel, notes: notes))
                channel -= 1
            }
            for (index, harmony) in (track.harmonies ?? []).enumerated() where harmony.muted != true {
                guard result.count < maximumTracks else { break }
                let notes = harmony.notes.sorted { $0.tick < $1.tick }.compactMap { note -> CompiledNote? in
                    guard let (tick, duration) = clipped(note.tick, note.duration) else { return nil }
                    return CompiledNote(tick: tick, duration: duration, pitch: note.pitch, velocity: 80, track: 0)
                }
                guard !notes.isEmpty else { continue }
                result.append(MIDIExtraTrack(name: String((track.name + " — harmony \(index + 1)").prefix(120)), channel: max(0, channel), notes: notes))
                channel -= 1
            }
        }
        return result
    }

    /// The first vocal track's sung line as notes with their syllables: the lead sheet's line when the
    /// song has no melody track.
    public static func leadSheetNotes(_ project: Project) -> [NoteEvent] {
        guard let track = SungLine.vocalTracks(project).first else { return [] }
        return SungLine.monophonic(SungLine.notes(project, track: track)).compactMap { placed in
            guard (0...127).contains(placed.pitch) else { return nil }
            var note = NoteEvent(tick: placed.tick, duration: placed.duration, pitch: placed.pitch, velocity: 90)
            note.syllable = placed.note.syllable
            return note
        }
    }
}

/// 60 · MusicXML lyric marks for a line of syllables in 51's hyphen convention ("лю-", "бо-", "вь")
/// with "_" for a melisma: begin, middle, end or single, and `extend` on a syllable that is held.
public enum LyricSyllabic {
    public struct Mark: Equatable, Sendable {
        public var syllabic: String
        public var text: String
        public var extend: Bool
    }
    public static func marks(_ texts: [String?]) -> [Mark?] {
        var result = [Mark?](repeating: nil, count: texts.count)
        var inWord = false
        var last: Int?
        for (index, raw) in texts.enumerated() {
            guard let raw, !raw.isEmpty else { continue }
            if raw == LyricAligner.melisma {
                if let last { result[last]?.extend = true }
                continue
            }
            let hyphen = raw.hasSuffix("-") && raw.count > 1
            let text = hyphen ? String(raw.dropLast()) : raw
            let syllabic = inWord ? (hyphen ? "middle" : "end") : (hyphen ? "begin" : "single")
            result[index] = Mark(syllabic: syllabic, text: text, extend: false)
            inWord = hyphen
            last = index
        }
        return result
    }
}
