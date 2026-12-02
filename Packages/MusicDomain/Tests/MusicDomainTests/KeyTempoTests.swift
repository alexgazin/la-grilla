import Testing
import Foundation
@testable import MusicDomain

/// 59 · Key and tempo of a take: profile correlation with candidates, the song's own key or scale
/// (the nine handpan scales included) when it has one, and tempo with beat phase for free takes.
struct KeyTempoTests {
    static func notes(_ pitches: [Int], beat: Double = 0.5) -> [TranscribedNote] {
        pitches.enumerated().map { TranscribedNote(onset: Double($0.offset) * beat, duration: beat * 0.9, pitch: $0.element, velocity: 90, confidence: 0.9) }
    }

    @Test func majorAndMinorMelodies() throws {
        let cMajor = Self.notes([60, 62, 64, 65, 67, 69, 71, 72, 67, 64, 60, 67, 60])
        let best = try #require(KeyTempoEstimator.keys(notes: cMajor).first)
        #expect(best.root == 0 && best.scale == "major" && best.name == "C major")
        let dMinor = Self.notes([62, 64, 65, 67, 69, 70, 72, 74, 69, 65, 62, 69, 62, 61, 62])
        let keys = KeyTempoEstimator.keys(notes: dMinor)
        #expect(keys.count == 3 && keys[0].root == 2 && keys[0].scale == "minor" && keys[0].isMinor)
        #expect(keys[0].score > keys[1].score)
        #expect(KeyTempoEstimator.keys(notes: []).isEmpty)
    }

    @Test func aSongWithChordsOrAScaleKeepsItsOwn() throws {
        var project = Project.demo()
        let candidate = KeyCandidate(root: 2, scale: "minor", score: 0.9)
        // The demo has chords: its own key wins.
        #expect(KeyTempoEstimator.snapKey(project: project, chosen: candidate).root == 0)
        // Without chords the chosen candidate is used.
        for index in project.patterns.indices { project.patterns[index].chords = [] }
        let chosen = KeyTempoEstimator.snapKey(project: project, chosen: candidate)
        #expect(chosen.root == 2 && chosen.intervals == [0, 2, 3, 5, 7, 8, 10] && chosen.handpan == nil)
        // A handpan song keeps its scale and its instrument's notes.
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &project)
        let kurd = KeyTempoEstimator.snapKey(project: project, chosen: candidate)
        #expect(kurd.root == 2 && kurd.handpan == project.instrumentPitches && kurd.handpan?.first == 50)
    }

    @Test func everyHandpanScaleIsASnapTarget() throws {
        #expect(ScaleCatalog.handpans.count == 9)
        for kind in ScaleCatalog.handpans {
            var project = Project.demo()
            for index in project.patterns.indices { project.patterns[index].chords = [] }
            try ScaleEditing.setScale(kind, root: kind.usualRoot, in: &project)
            let target = KeyTempoEstimator.snapKey(project: project, chosen: nil)
            let context = VoiceNoteContext(bpm: 100, length: barTicks, keyRoot: target.root, scaleIntervals: target.intervals, instrumentPitches: target.handpan)
            let layout = try #require(project.instrumentPitches)
            for pitch in 40...90 {
                let snapped = VoiceNotes.scaleSnap(pitch, context: context)
                #expect(abs(snapped - pitch) <= 6)
                #expect(project.pitchClasses.contains(((snapped % 12) + 12) % 12), "\(kind.id) \(pitch) → \(snapped)")
            }
            // Notes made from the scale fit it completely.
            let fromScale = Self.notes(layout)
            #expect(KeyTempoEstimator.fit(fromScale, root: project.keyRoot, intervals: project.scaleIntervals) == 1)
            #expect(KeyCandidate(root: kind.usualRoot, scale: kind.id, score: 1).intervals == kind.intervals)
        }
    }

    @Test func tempoAndBeatsOfAFreeTake() throws {
        for bpm in [72.0, 96, 120, 150] {
            let beat = 60 / bpm
            let onsets = (0..<24).map { VoiceOnset(time: 0.7 + Double($0) * beat, strength: $0 % 4 == 0 ? 1 : 0.6) }
            let tempo = try #require(KeyTempoEstimator.tempo(onsets: onsets, duration: 0.7 + 24 * beat + 0.5))
            #expect(abs(tempo.bpm - bpm) <= 2, "\(bpm) → \(tempo.bpm)")
            #expect(abs(tempo.firstBeat - 0.7) <= 0.05 || abs((tempo.firstBeat - 0.7).truncatingRemainder(dividingBy: beat)) <= 0.05)
            #expect(tempo.songBPM == Int(bpm.rounded()) || abs(tempo.songBPM - Int(bpm)) <= 2)
        }
        // Eighth notes at 70 BPM read as 140 or 70, never something else.
        let eighths = (0..<40).map { VoiceOnset(time: 0.5 + Double($0) * 60 / 140, strength: 1) }
        let tempo = try #require(KeyTempoEstimator.tempo(onsets: eighths, duration: 19))
        #expect(abs(tempo.bpm - 140) <= 3 || abs(tempo.bpm - 70) <= 2)
        #expect(KeyTempoEstimator.tempo(onsets: [VoiceOnset(time: 1, strength: 1)], duration: 3) == nil)
    }
}
