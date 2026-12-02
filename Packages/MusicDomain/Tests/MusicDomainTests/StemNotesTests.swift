import Testing
import Foundation
@testable import MusicDomain

/// 61 · Group T (architect B3 `StemNotesTests`): what each stem offers, the bass octave rule, the 300 s range and its
/// windows, placing chords, notes and hits across the song's parts as one edit, and the analysis after a separation.
struct StemNotesTests {
    @Test func whatEachStemOffers() {
        #expect(StemNotes.kinds(for: .vocals) == [.melody] && StemNotes.kinds(for: .bass) == [.bassLine] && StemNotes.kinds(for: .drums) == [.rhythm])
        #expect(StemNotes.kinds(for: .other) == [.chords, .topLine] && StemNotes.kinds(for: .backing).first == .chords)
        #expect(StemNotes.Kind.chords.mode == .chords && StemNotes.Kind.bassLine.mode == .melody && StemNotes.Kind.rhythm.mode == .beatbox)
        #expect(StemNotes.Kind.chords.runKey == "Find chords" && StemNotes.Kind.melody.applyKey == "Add melody")
    }

    @Test func theBassOctaveRule() {
        let e = TranscribedChord(onset: 0, duration: 4, chord: Chord(root: 4), confidence: 0.9)
        let notes = [TranscribedNote(onset: 0.5, duration: 0.4, pitch: 40, velocity: 90, confidence: 0.9),   // E2 under E: E1
                     TranscribedNote(onset: 1.0, duration: 0.4, pitch: 41, velocity: 90, confidence: 0.9),   // F2: not the root
                     TranscribedNote(onset: 1.5, duration: 0.4, pitch: 45, velocity: 90, confidence: 0.9),   // A2: A1 is found as is
                     TranscribedNote(onset: 5.0, duration: 0.4, pitch: 40, velocity: 90, confidence: 0.9)]   // no chord there
        #expect(StemNotes.bassOctave(notes, chords: [e]).map(\.pitch) == [28, 41, 45, 40])
    }

    @Test func theRangeAndItsWindows() {
        #expect(StemNotes.analysisRange(10..<400) == (10..<310, true) && StemNotes.analysisRange(0..<200) == (0..<200, false))
        #expect(StemNotes.windows(0..<300) == [0..<120, 120..<240, 240..<300] && StemNotes.windows(5..<5).isEmpty)
        let clip = AudioClip(assetID: UUID(), start: barTicks, offset: 0.25, duration: 100)
        #expect(abs(StemNotes.fileSeconds(songSeconds: 10, clip: clip, bpm: 120) - 8.25) < 1e-9)
        let window = VoiceTranscription(mode: .melody, duration: 120, notes: [TranscribedNote(onset: 1, duration: 1, pitch: 60, velocity: 80, confidence: 1)])
        let joined = StemNotes.joined([(120, window), (0, window)], mode: .melody)
        #expect(joined.notes.map(\.onset) == [1, 121] && joined.duration == 240)
    }

    /// A stems song split into two parts of 4 bars.
    static func song() throws -> Project {
        var song = try StemProject.make(record: StemFixtures.record(seconds: 16), layout: .four, analysis: StemAnalysis(bpm: 120, firstBeat: 0))
        try BackingEditor.split(sectionID: song.sections[0].id, atBar: 4, secondName: "Chorus", in: &song)
        return song
    }

    @Test func chordsAcrossPartsAreOneEdit() throws {
        let song = try Self.song()
        #expect(song.sections.count == 2)
        let chords = [TranscribedChord(onset: 0, duration: 9, chord: Chord(root: 9, quality: .minor), confidence: 0.8),   // runs into part 2
                      TranscribedChord(onset: 9, duration: 7, chord: Chord(root: 5), confidence: 0.6)]
        let result = try StemNotes.chordsCandidate(song, chords: chords, rangeStart: 0, rangeEnd: song.length)
        try result.validate()
        let harmony = try #require(result.tracks.first)
        let placed = harmony.clips.flatMap { clip in (result.patterns.first { $0.id == clip.patternID }?.chords ?? []).map { (clip.start + $0.tick, $0.chord) } }
        #expect(placed.contains { $0.0 == 0 && $0.1 == Chord(root: 9, quality: .minor) })
        #expect(placed.contains { $0.0 == 4 * barTicks && $0.1 == Chord(root: 9, quality: .minor) }, "the chord split at the part boundary")
        #expect(placed.contains { $0.1 == Chord(root: 5) })
        #expect(result.audioTracks == song.audioTracks, "the stems never change")
        #expect(throws: MusicError.self) { try StemNotes.chordsCandidate(song, chords: [], rangeStart: 0, rangeEnd: song.length) }
    }

    @Test func notesBecomeANewTrackFromTheStem() throws {
        let song = try Self.song()
        let source = try #require(song.audioAssets?.first { $0.stem?.kind == .vocals })
        let notes = [NoteEvent(tick: ppq, duration: ppq, pitch: 64), NoteEvent(tick: 5 * barTicks, duration: ppq, pitch: 67)]
        let placed = try StemNotes.melodyCandidate(song, notes: notes, name: "Vocals as notes", source: source)
        try placed.project.validate()
        let track = try #require(placed.project.tracks.first { $0.id == placed.trackID })
        #expect(track.role == .melody && track.name == "Vocals as notes" && placed.project.tracks.count == song.tracks.count + 1)
        let heard = track.clips.flatMap { clip in (placed.project.patterns.first { $0.id == clip.patternID }?.notes ?? []).map { clip.start + $0.tick } }
        #expect(Set(heard) == [ppq, 5 * barTicks] && track.clips.allSatisfy { $0.sourceAssetID == source.id })
        #expect(throws: MusicError.self) { try StemNotes.melodyCandidate(song, notes: [], name: "x", source: source) }
    }

    @Test func hitsBecomeADrumTake() throws {
        let song = try Self.song()
        let result = try StemNotes.rhythmCandidate(song, hits: [(0, 0, 100), (ppq, 1, 90), (5 * barTicks, 2, 70)])
        try result.validate()
        let drums = try #require(result.tracks.first { $0.role == .drums })
        let patterns = drums.clips.compactMap { clip in result.patterns.first { $0.id == clip.patternID } }
        #expect(patterns.count == 2 && patterns.allSatisfy { ($0.drumTakes ?? []).contains { $0.label == "Beatbox" } }, "a take in each part")
        #expect(patterns.reduce(0) { $0 + $1.drums.filter { $0.take != nil }.count } == 3)
    }

    @Test func theAnalysisFindsTempoAndInstrumentals() throws {
        let folder = try StemFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let seconds = 24.0, rate = 48_000.0
        func write(_ kind: StemKind, _ sample: (Double) -> Float) throws -> StemFile {
            let writer = try StemCAFWriter(url: folder.appendingPathComponent(kind.rawValue + ".caf"), seed: 1)
            var levels = StemLevels()
            let block = 48_000
            for start in Swift.stride(from: 0, to: Int(seconds * rate), by: block) {
                var chunk = [Float](repeating: 0, count: block * 2)
                for index in 0..<block { let value = sample(Double(start + index) / rate); chunk[index * 2] = value; chunk[index * 2 + 1] = value }
                chunk.withUnsafeBufferPointer { levels.add($0) }
                try writer.append(chunk)
            }
            let frames = writer.frames
            let done = try writer.finish()
            return StemFile(kind: kind, file: kind.rawValue + ".caf", frames: frames, sha256: done.sha256, peakDB: levels.peakDB, rmsDB: levels.rmsDB, bytes: done.bytes)
        }
        // Kicks at 120 BPM with a little noise, an A minor pad, a quiet bass and almost no voice.
        var noise: UInt64 = 1
        let drums = try write(.drums) { time in
            let phase = time.truncatingRemainder(dividingBy: 0.5)
            noise = noise &* 6_364_136_223_846_793_005 &+ 1
            let hiss = Float(Double(noise >> 40) / Double(1 << 24) - 0.5) * 0.01
            return (phase < 0.08 ? Float(0.8 * exp(-phase * 40) * sin(2 * Double.pi * 60 * phase)) : 0) + hiss
        }
        let other = try write(.other) { time in Float(0.1 * (sin(2 * Double.pi * 220 * time) + sin(2 * Double.pi * 261.63 * time) + sin(2 * Double.pi * 329.63 * time))) }
        let bass = try write(.bass) { time in Float(0.2 * sin(2 * Double.pi * 110 * time)) }
        let vocals = try write(.vocals) { time in Float(0.0001 * sin(2 * Double.pi * 440 * time)) }
        var record = StemFixtures.record(seconds: seconds)
        record.stems = [vocals, drums, bass, other]
        let analysis = try StemAnalyzer.analyze(record, folder: folder, detect: StemDetect(tempo: true, key: true, chords: false))
        #expect(analysis.instrumental == true)
        let bpm = try #require(analysis.bpm)
        #expect(abs(bpm - 120) < 3, "the drums' tempo (\(bpm))")
        #expect(analysis.keys?.first.map { [0, 9].contains($0.root) } == true, "A minor or its relative major")
        let none = try StemAnalyzer.analyze(record, folder: folder, detect: StemDetect(tempo: false, key: false, chords: false))
        #expect(none.bpm == nil && none.keys == nil && none.instrumental == true)
    }
}
