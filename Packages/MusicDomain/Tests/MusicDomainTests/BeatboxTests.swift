import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Beatbox → drums: the default rules on group E's synthetic sounds, per-user calibration
/// (three examples each, nearest centroid on z-scored features, kept in `UserDefaults`), the
/// "sounds like" check while teaching, and the honesty notices.
struct BeatboxTests {
    static func pattern(bars: Int, beat: Double = 0.5) -> [VoiceSynth.Hit] {
        let steps: [BeatboxClass] = [.kick, .closedHat, .snare, .closedHat, .kick, .kick, .snare, .openHat]
        return (0..<(bars * steps.count)).map { VoiceSynth.Hit(time: 0.1 + Double($0) * beat / 2, kind: steps[$0 % steps.count], loudness: -14 - Double($0 % 3) * 4) }
    }

    @Test func rulesTellTheSyntheticSoundsApart() {
        for kind in [BeatboxClass.kick, .snare, .closedHat, .openHat] {
            for variation in [-0.08, 0, 0.08] {
                #expect(BeatboxTranscriber.classify(VoiceSynth.features(kind, variation: variation)).kind == kind, "\(kind) \(variation)")
            }
        }
    }

    @Test func aSyntheticTakeIsTranscribedAccurately() {
        let truth = Self.pattern(bars: 4)
        let signal = VoiceSynth.beatbox(truth, duration: truth.last!.time + 0.6, seed: 5)
        let hits = BeatboxTranscriber.hits(signal)
        #expect(hits.count == truth.count)
        let correct = zip(hits, truth).filter { abs($0.0.onset - $0.1.time) < 0.03 && $0.0.kind == $0.1.kind }.count
        #expect(Double(correct) / Double(truth.count) >= 0.95)
        // Louder hits get more velocity.
        let loud = hits.indices.filter { $0 % 3 == 0 }.map { hits[$0].velocity }, soft = hits.indices.filter { $0 % 3 == 2 }.map { hits[$0].velocity }
        #expect(loud.reduce(0, +) > soft.reduce(0, +))
        #expect(!BeatboxTranscriber.confused(hits))
        let counts = BeatboxTranscriber.counts(hits)
        #expect(counts.total == 32 && counts.kick == 12 && counts.snare == 8 && counts.hat == 12)
    }

    @Test func calibrationLearnsUnusualSounds() throws {
        // This musician's "kick" is a mid, breathy "puh" the rules call a snare, and the "snare" a
        // bright click: three examples each teach the difference.
        let kick = BeatboxFeatures(centroid: 1_400, lowRatio: 0.15, highRatio: 0.05, flatness: 0.35, decay: 0.09, level: -16)
        let snare = BeatboxFeatures(centroid: 3_800, lowRatio: 0.03, highRatio: 0.25, flatness: 0.3, decay: 0.05, level: -16)
        let hat = VoiceSynth.features(.closedHat)
        #expect(BeatboxTranscriber.classify(kick).kind != .kick, "The rules alone get it wrong")
        var calibration = BeatboxCalibration()
        for step in [-0.05, 0, 0.05] {
            func vary(_ value: BeatboxFeatures) -> BeatboxFeatures {
                BeatboxFeatures(centroid: value.centroid * (1 + step), lowRatio: value.lowRatio, highRatio: value.highRatio, flatness: value.flatness * (1 + step), decay: value.decay, level: value.level)
            }
            #expect(calibration.add(vary(kick), as: .kick) == .accepted)
            #expect(calibration.add(vary(snare), as: .snare) == .accepted)
            #expect(calibration.add(vary(hat), as: .closedHat) == .accepted)
        }
        #expect(calibration.isComplete && calibration.add(kick, as: .kick) == .full)
        #expect(calibration.classify(kick)?.kind == .kick && calibration.classify(snare)?.kind == .snare && calibration.classify(hat)?.kind == .closedHat)
        // An untaught open hat: a closed hat that rings.
        var ringing = hat; ringing.decay = 0.3
        #expect(calibration.classify(ringing)?.kind == .openHat)
    }

    @Test func teachingRefusesASoundLikeAnotherOne() {
        var calibration = BeatboxCalibration()
        for example in VoiceFixtures.calibrationExamples(.kick) { #expect(calibration.add(example, as: .kick) == .accepted) }
        // The "snare" offered sounds just like the kick: "That sounds like the kick."
        #expect(calibration.add(VoiceSynth.features(.kick, variation: 0.02), as: .snare) == .soundsLike(.kick))
        #expect(calibration.count(.snare) == 0)
        #expect(calibration.add(VoiceSynth.features(.snare), as: .snare) == .accepted)
    }

    @Test func calibrationStaysOnThisPhone() throws {
        let defaults = try #require(UserDefaults(suiteName: "beatbox-tests-\(UUID().uuidString)"))
        #expect(BeatboxCalibration.load(defaults) == nil)
        var calibration = BeatboxCalibration()
        for kind in BeatboxCalibration.required { for example in VoiceFixtures.calibrationExamples(kind) { _ = calibration.add(example, as: kind) } }
        #expect(calibration.isComplete)
        calibration.save(defaults)
        #expect(BeatboxCalibration.load(defaults) == calibration)
        BeatboxCalibration.reset(defaults)
        #expect(BeatboxCalibration.load(defaults) == nil)
        // The calibrated take reads the same synthetic sounds.
        let truth = Self.pattern(bars: 2)
        let hits = BeatboxTranscriber.hits(VoiceSynth.beatbox(truth, duration: truth.last!.time + 0.6), calibration: calibration)
        #expect(zip(hits, truth).filter { $0.0.kind == $0.1.kind }.count >= truth.count - 1)
    }

    @Test func kickAndSnareThatSoundAlikeAreFlagged() {
        let blur = BeatboxFeatures(centroid: 1_000, lowRatio: 0.24, highRatio: 0.04, flatness: 0.22, decay: 0.1, level: -15)
        let decision = BeatboxTranscriber.classify(blur)
        #expect(decision.confidence < TranscribedHit.uncertainBelow)
        var hits: [TranscribedHit] = []
        for index in 0..<6 {
            let even = index % 2 == 0
            let kind: BeatboxClass = even ? .kick : .snare, other: BeatboxClass = even ? .snare : .kick
            hits.append(TranscribedHit(onset: Double(index) * 0.25, kind: kind, velocity: 90, confidence: 0.1, runnerUp: other))
        }
        #expect(BeatboxTranscriber.confused(hits))
        let take = VoiceTranscription(mode: .beatbox, duration: 2, hits: hits)
        #expect(VoiceTranscriber.issues(VoiceSynth.beatbox([], duration: 2), transcription: take).contains(.confused))
    }

    @Test func silenceHasNoHits() {
        let signal = VoiceSynth.beatbox([], duration: 3)
        let result = VoiceTranscriber.transcribe(signal, mode: .beatbox, bpm: 100, freeTake: false)
        #expect(result.hits.isEmpty && result.issues.contains(.nothing))
        #expect(BeatboxClass(pad: 5) == .rim && BeatboxClass(pad: 7) == nil && BeatboxClass.openHat.pad == 3)
    }
}
