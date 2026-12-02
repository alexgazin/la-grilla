import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Chords from an instrument take: beat-synchronous chroma, templates and a sticky HMM, slash
/// chords from the bass, confidence with two runners-up, "one note at a time", and the chord events
/// that replace a part's chords.
struct ChordTranscriptionTests {
    static func spans(_ chords: [Chord], beat: Double = 0.5, beatsEach: Int = 4) -> [(onset: Double, duration: Double, chord: Chord)] {
        chords.enumerated().map { (onset: Double($0.offset * beatsEach) * beat, duration: Double(beatsEach) * beat, chord: $0.element) }
    }

    @Test func aProgressionIsReadBeatByBeat() throws {
        let progression = [Chord(root: 9, quality: .minor), Chord(root: 5), Chord(root: 0), Chord(root: 7, quality: .seventh)]
        let signal = VoiceSynth.chords(Self.spans(progression), duration: 8)
        let beats = ChordTranscriber.beats(duration: 8, bpm: 120)
        #expect(beats.count == 16)
        let found = ChordTranscriber.chords(signal, beats: beats)
        #expect(!found.monophonic)
        #expect(found.chords.map(\.chord.symbol) == ["Am", "F", "C", "G7"])
        #expect(found.chords.map(\.onset) == [0, 2, 4, 6])
        #expect(found.chords.allSatisfy { $0.confidence >= 0.5 && $0.alternatives.count == 2 && $0.dots >= 2 })
        let majmin = found.chords.filter { chord in progression.contains { $0.root == chord.chord.root } }.count
        #expect(Double(majmin) / Double(progression.count) >= 0.85)
    }

    @Test func theBassMakesASlashChord() {
        var c = Chord(root: 0); c.slashBass = 4
        let signal = VoiceSynth.chords(Self.spans([Chord(root: 9, quality: .minor), c]), duration: 4)
        let found = ChordTranscriber.chords(signal, beats: ChordTranscriber.beats(duration: 4, bpm: 120))
        #expect(found.chords.map(\.chord.symbol) == ["Am", "C/E"])
    }

    @Test func oneNoiseBeatDoesNotFlipTheChord() {
        var signal = VoiceSynth.chords(Self.spans([Chord(root: 2, quality: .minor)], beatsEach: 8), duration: 4)
        // Beat 5 hears a G major blip.
        for frame in 250..<300 {
            for pc in 0..<12 { signal.chroma[frame * 12 + pc] = [7, 11, 2].contains(pc) ? 1 : 0.1 }
        }
        let found = ChordTranscriber.chords(signal, beats: ChordTranscriber.beats(duration: 4, bpm: 120))
        #expect(found.chords.map(\.chord.symbol) == ["Dm"])
    }

    @Test func oneNoteAtATimeIsNotChords() {
        let melody = VoiceSynth.chords(Self.spans([Chord(root: 0, customIntervals: [0])], beatsEach: 8), duration: 4)
        let found = ChordTranscriber.chords(melody, beats: ChordTranscriber.beats(duration: 4, bpm: 120))
        #expect(found.monophonic && found.chords.isEmpty)
        let result = VoiceTranscriber.transcribe(melody, mode: .chords, bpm: 120, freeTake: false)
        #expect(result.issues.contains(.monophonic) && result.issues.contains(.nothing))
    }

    @Test func chordEventsSnapToBeatsWithoutOverlaps() {
        let found = [
            TranscribedChord(onset: 0.04, duration: 1.98, chord: Chord(root: 9, quality: .minor), confidence: 0.8),
            TranscribedChord(onset: 2.02, duration: 1.0, chord: Chord(root: 5), confidence: 0.6),
            TranscribedChord(onset: 3.02, duration: 1.0, chord: Chord(root: 5), confidence: 0.4),
            TranscribedChord(onset: 4.0, duration: 4.0, chord: Chord(root: 0), confidence: 0.9),
        ]
        let events = ChordTranscriber.events(found, bpm: 120, length: 2 * barTicks)
        #expect(events.map(\.tick) == [0, barTicks, 2 * barTicks].filter { $0 < 2 * barTicks })
        #expect(events.map(\.chord.symbol) == ["Am", "F"], "Equal neighbours merge; nothing past the part")
        #expect(events.allSatisfy { $0.tick % ppq == 0 })
        #expect(found[2].isUnsure && found[2].dots == 1 && found[0].dots == 3)
    }

    @Test func theChordsFixtureAndTheKeyFromChroma() throws {
        let fixture = try #require(VoiceFixtures.make("chords", bpm: 96))
        let result = VoiceTranscriber.transcribe(fixture.signal, mode: .chords, bpm: 96, freeTake: false)
        #expect(result.chords.map(\.chord.symbol) == ["Am", "F", "C", "G"])
        #expect(result.keys.prefix(2).contains { ($0.root == 0 && $0.scale == "major") || ($0.root == 9 && $0.scale == "minor") })
        let events = ChordTranscriber.events(result.chords, bpm: 96, length: 4 * barTicks)
        #expect(events.count == 4 && events.first?.tick == 0)
    }
}
