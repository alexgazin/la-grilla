import Foundation

// MARK: - 61 · Notes and chords from a stem (BUILD61_ARCHITECT §A1.9, design §1.10; group T)
//
// A stem goes through 59's voice-to-MIDI analysis (`VoiceAnalysisSession` + `VoiceTranscriber`) and its result through
// 59's review components; this file holds what differs for stems: which modes a stem offers, the analysed range (at
// most 300 s, read in windows the 59 analyser accepts), the bass octave rule, and placing the result on the song's
// timeline across its sections as one edit. `StemAnalyzer` finds the tempo, key and chord draft right after a
// separation ("Finding tempo, key and chords"). Everything runs on the iPhone; Claude never receives audio.

public enum StemNotes {
    /// What a stem can become (design §1.10 table).
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case melody, bassLine, chords, topLine, rhythm
        /// `Stems.strings` key of the segment.
        public var titleKey: String {
            switch self {
            case .melody: "Melody"
            case .bassLine: "Bass line"
            case .chords: "Chords"
            case .topLine: "Top line"
            case .rhythm: "Rhythm · draft"
            }
        }
        /// The 59 analysis mode.
        public var mode: VoiceMode {
            switch self {
            case .melody, .bassLine, .topLine: .melody
            case .chords: .chords
            case .rhythm: .beatbox
            }
        }
        /// "Find chords" or "Find notes" (`stem-notes.run`).
        public var runKey: String { self == .chords ? "Find chords" : "Find notes" }
        /// "Use chords" or "Add melody" (`stem-notes.apply`).
        public var applyKey: String { self == .chords ? "Use chords" : "Add melody" }
        /// The accuracy line (`stem-notes.accuracy`).
        public var accuracyKey: String {
            switch self {
            case .melody, .bassLine, .topLine: "Works best on a clean voice. Backing vocals and effects give unsure notes; they're marked."
            case .chords: "Works best when guitar or keys play steadily. Each chord shows how sure I am."
            case .rhythm: "A draft: kick, snare and hats. Check the fills yourself."
            }
        }
    }

    /// The kinds a stem offers, the default first.
    public static func kinds(for stem: StemKind) -> [Kind] {
        switch stem {
        case .vocals: [.melody]
        case .bass: [.bassLine]
        case .other, .backing: [.chords, .topLine]
        case .drums: [.rhythm]
        }
    }

    /// At most this much of a stem per run (longer ranges ask for a part).
    public static let maximumSeconds = 300.0
    /// The 59 analyser's longest take; a run reads its range in windows of at most this.
    public static let windowSeconds = VoiceTake.maximumSeconds

    /// The analysed part of `range` (song seconds): at most 300 s from its start; `clipped` when it was cut.
    public static func analysisRange(_ range: Range<Double>) -> (range: Range<Double>, clipped: Bool) {
        let start = max(0, range.lowerBound.isFinite ? range.lowerBound : 0)
        let end = max(start, range.upperBound.isFinite ? range.upperBound : start)
        guard end - start > maximumSeconds else { return (start..<end, false) }
        return (start..<(start + maximumSeconds), true)
    }

    /// `range` in windows of at most `windowSeconds`.
    public static func windows(_ range: Range<Double>, length: Double = windowSeconds) -> [Range<Double>] {
        guard length > 0, range.upperBound > range.lowerBound else { return [] }
        return Swift.stride(from: range.lowerBound, to: range.upperBound, by: length).map { start in start..<min(range.upperBound, start + length) }
    }

    /// Where song second `songSeconds` falls in the stem file of `clip` (seconds of the file).
    public static func fileSeconds(songSeconds: Double, clip: AudioClip, bpm: Double) -> Double {
        songSeconds - AudioTrackEditing.seconds(ticks: clip.start, bpm: bpm) + clip.offset
    }

    /// The bass octave rule (architect A1.9): the pitch tracker's floor is 55 Hz (A1), so a lower note is found an
    /// octave up. A note is dropped an octave when the octave below stays inside the bass range (E1 = 28 and up) and
    /// its pitch class is the root of the chord sounding at its onset.
    public static func bassOctave(_ notes: [TranscribedNote], chords: [TranscribedChord]) -> [TranscribedNote] {
        notes.map { note in
            let below = note.pitch - 12
            guard below >= 28, below < 33,
                  let chord = chords.first(where: { $0.onset <= note.onset + 0.05 && note.onset < $0.onset + $0.duration }),
                  ((note.pitch - chord.chord.root) % 12 + 12) % 12 == 0 else { return note }
            var moved = note
            moved.pitch = below
            return moved
        }
    }

    /// A window's result moved to the song's timeline (`offset` seconds of the run's start).
    public static func shifted(_ transcription: VoiceTranscription, by offset: Double) -> VoiceTranscription {
        var moved = transcription
        moved.notes = transcription.notes.map { note in var copy = note; copy.onset += offset; return copy }
        moved.hits = transcription.hits.map { hit in var copy = hit; copy.onset += offset; return copy }
        moved.chords = transcription.chords.map { chord in var copy = chord; copy.onset += offset; return copy }
        return moved
    }

    /// The windows of a run joined into one result (times from the run's start).
    public static func joined(_ windows: [(offset: Double, transcription: VoiceTranscription)], mode: VoiceMode) -> VoiceTranscription {
        var result = VoiceTranscription(mode: mode, duration: 0)
        for window in windows.sorted(by: { $0.offset < $1.offset }) {
            let moved = shifted(window.transcription, by: window.offset)
            result.notes += moved.notes; result.hits += moved.hits; result.chords += moved.chords
            result.issues.formUnion(window.transcription.issues)
            result.duration = max(result.duration, window.offset + window.transcription.duration)
            if result.keys.isEmpty { result.keys = window.transcription.keys }
        }
        if !result.isEmpty { result.issues.remove(.nothing) }
        return result
    }

    // MARK: Placing a result in the song (one edit, one Undo)

    /// The chords found over `range` (song ticks), on the chord track: each part the range touches gets its share.
    public static func chordsCandidate(_ project: Project, chords: [TranscribedChord], rangeStart: Int, rangeEnd: Int) throws -> Project {
        let events = ChordTranscriber.events(chords, bpm: project.bpm, length: max(0, rangeEnd - rangeStart)).map { event in
            var moved = event; moved.tick += rangeStart; return moved
        }
        guard !events.isEmpty else { throw MusicError.invalidProject }
        var result = project
        var placed = 0
        for section in project.sections {
            let start = section.start, end = section.start + section.length
            let inside: [ChordEvent] = events.compactMap { event in
                let from = max(event.tick, start), to = min(event.tick + event.duration, end)
                guard to > from else { return nil }
                return ChordEvent(tick: from - start, duration: to - from, chord: event.chord, velocity: event.velocity)
            }
            guard !inside.isEmpty else { continue }
            result = try Arrangement.chordsCandidate(result, sectionID: section.id, chords: inside)
            placed += 1
        }
        guard placed > 0 else { throw MusicError.invalidProject }
        return result
    }

    /// The notes found over the range, on a new melody track named `name` (song ticks), each part holding its share;
    /// the stem's recording stays their source, as a 59 voice take's does.
    public static func melodyCandidate(_ project: Project, notes: [NoteEvent], name: String, source: AudioAssetRecord) throws -> VoicePlacement {
        guard !notes.isEmpty else { throw MusicError.invalidProject }
        var base = project
        try base.addMelody(name: String(name.prefix(40)))
        guard let trackID = base.tracks.last?.id else { throw MusicError.invalidProject }
        var result = base
        var placed = 0
        for section in base.sections {
            let start = section.start, end = section.start + section.length
            let inside: [NoteEvent] = notes.compactMap { note in
                guard note.tick >= start, note.tick < end else { return nil }
                var moved = note
                moved.tick -= start
                moved.duration = max(1, min(note.duration, end - note.tick))
                return moved
            }
            guard !inside.isEmpty else { continue }
            result = try Arrangement.voiceCandidate(result, sectionID: section.id, target: trackID, notes: inside, source: source).project
            placed += 1
        }
        guard placed > 0 else { throw MusicError.invalidProject }
        return VoicePlacement(project: result, trackID: trackID)
    }

    /// The hits found over the range as a "Beatbox" take on the drum track in each part they fall in (song ticks).
    public static func rhythmCandidate(_ project: Project, hits: [(tick: Int, pad: Int, velocity: Int)]) throws -> Project {
        var result = project
        var placed = 0
        for section in project.sections {
            let inside = hits.filter { $0.tick >= section.start && $0.tick < section.start + section.length }
                .map { hit in (tick: hit.tick - section.start, pad: hit.pad, velocity: hit.velocity) }
            guard !inside.isEmpty else { continue }
            result = try Arrangement.beatboxCandidate(result, sectionID: section.id, hits: inside, timing: .natural).project
            placed += 1
        }
        guard placed > 0 else { throw MusicError.invalidProject }
        return result
    }
}

// MARK: - Tempo, key and chords after a separation

/// What to find right after a separation (design §1.3 "Find right away").
public struct StemDetect: Codable, Equatable, Sendable {
    public var tempo: Bool
    public var key: Bool
    public var chords: Bool
    public init(tempo: Bool = true, key: Bool = true, chords: Bool = true) { self.tempo = tempo; self.key = key; self.chords = chords }
    public var any: Bool { tempo || key || chords }
}

/// Finds the tempo and first beat in the drums stem (59's onsets and beat tracker), the key and the chord draft in
/// other + bass (59's chroma and chord HMM), and whether the vocals are nearly silent. Reads the stems in 1 s chunks;
/// the analyser takes windows of at most 120 s.
public enum StemAnalyzer {
    /// The vocals are this far under the loudest stem (RMS) for the set to count as an instrumental.
    public static let instrumentalGapDB = 30.0
    /// The beat tracker's confidence below which there is no steady tempo.
    public static let steadyConfidence = 0.2

    /// Mono 48 kHz windows of the sum of `readers` over `range` (seconds of the files), pushed into one 59 session.
    static func signal(_ readers: [StemCAFReader], from start: Double, to end: Double, mode: VoiceMode) throws -> VoiceSignal? {
        guard let first = readers.first, end > start else { return nil }
        let rate = first.rate
        let session = VoiceAnalysisSession(inputRate: rate, mode: mode, maxSeconds: Int((end - start).rounded(.up)))
        var position = Int64((start * rate).rounded())
        let stop = min(first.frames, Int64((end * rate).rounded()))
        let chunk = Int(rate)
        while position < stop {
            let count = Int(min(Int64(chunk), stop - position))
            var mix = try first.mono(from: position, count: count)
            for reader in readers.dropFirst() {
                let other = try reader.mono(from: position, count: count)
                for index in 0..<min(mix.count, other.count) { mix[index] += other[index] }
            }
            guard !mix.isEmpty else { break }
            session.push(mix)
            position += Int64(count)
        }
        return session.finish()
    }

    /// The analysis of a finished set (`folder` is its folder in the library).
    public static func analyze(_ record: StemSetRecord, folder: URL, detect: StemDetect) throws -> StemAnalysis {
        func reader(_ kind: StemKind) -> StemCAFReader? {
            guard record.stem(kind) != nil else { return nil }
            return try? StemCAFReader(url: folder.appendingPathComponent(kind.rawValue + ".caf"))
        }
        var analysis = StemAnalysis()
        let loudest = record.stems.map(\.rmsDB).max() ?? -120
        if let vocals = record.stem(.vocals), loudest > -60, vocals.rmsDB < loudest - instrumentalGapDB { analysis.instrumental = true }
        let duration = record.stems.map(\.seconds).max() ?? 0
        guard duration > 0, detect.any else { return analysis }
        let rhythm = [reader(.drums) ?? reader(.backing)].compactMap { $0 }
        if detect.tempo, !rhythm.isEmpty, let signal = try signal(rhythm, from: 0, to: min(duration, StemNotes.windowSeconds), mode: .beatbox),
           let tempo = KeyTempoEstimator.tempo(onsets: signal.onsets, duration: signal.duration), tempo.confidence >= steadyConfidence {
            analysis.bpm = (tempo.bpm * 100).rounded() / 100
            analysis.firstBeat = tempo.firstBeat
            analysis.beats = Array(ChordTranscriber.beats(duration: duration, bpm: tempo.bpm, firstBeat: tempo.firstBeat).prefix(4_000))
        }
        let harmony = record.layout == .four ? [reader(.other), reader(.bass)].compactMap { $0 } : [reader(.backing)].compactMap { $0 }
        guard (detect.key || detect.chords), !harmony.isEmpty else { return analysis }
        var chroma = [Double](repeating: 0, count: 12)
        var chords: [StemChord] = []
        for window in StemNotes.windows(0..<duration) {
            guard let signal = try signal(harmony, from: window.lowerBound, to: window.upperBound, mode: .chords) else { continue }
            let total = ChordTranscriber.totalChroma(signal)
            for index in 0..<12 { chroma[index] += total[index] }
            guard detect.chords else { continue }
            let bpm = analysis.bpm ?? 120
            let beats = ChordTranscriber.beats(duration: signal.duration, bpm: bpm, firstBeat: (analysis.firstBeat ?? 0) - window.lowerBound)
            for chord in ChordTranscriber.chords(signal, beats: beats).chords {
                chords.append(StemChord(onset: chord.onset + window.lowerBound, duration: chord.duration, chord: chord.chord, confidence: chord.confidence))
            }
        }
        if detect.key, chroma.contains(where: { $0 > 0 }) {
            analysis.keys = KeyTempoEstimator.keys(notes: [], chroma: chroma).filter { $0.scale == "major" || $0.scale == "minor" }
                .map { StemKeyCandidate(root: $0.root, minor: $0.isMinor, confidence: $0.score) }
        }
        if detect.chords, !chords.isEmpty { analysis.chords = chords }
        return analysis
    }

    /// A quick tempo of the source mix before separating (the range decision, design §1.3): the first 120 s.
    public static func quickTempo(_ source: StemSourceReading) throws -> Double? {
        let rate = Double(StemSeparation.modelRate)
        let frames = min(source.frames, Int64(StemNotes.windowSeconds * rate))
        guard frames > Int64(rate * 4) else { return nil }
        let session = VoiceAnalysisSession(inputRate: rate, mode: .beatbox, maxSeconds: Int(StemNotes.windowSeconds))
        let chunk = Int(rate)
        var buffer = [Float](repeating: 0, count: chunk * 2)
        var position: Int64 = 0
        while position < frames {
            let count = Int(min(Int64(chunk), frames - position))
            let read = try buffer.withUnsafeMutableBufferPointer { pointer in try source.read(from: position, count: count, into: pointer.baseAddress!) }
            guard read > 0 else { break }
            var mono = [Float](repeating: 0, count: read)
            for index in 0..<read { mono[index] = (buffer[index * 2] + buffer[index * 2 + 1]) * 0.5 }
            session.push(mono)
            position += Int64(read)
        }
        let signal = session.finish()
        guard let tempo = KeyTempoEstimator.tempo(onsets: signal.onsets, duration: signal.duration), tempo.confidence >= steadyConfidence else { return nil }
        return tempo.bpm
    }
}
