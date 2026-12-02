import Testing
import Foundation
import AudioDSP
import VoiceCorpus
@testable import MusicDomain

/// 59 · Voice → notes on synthetic analyzer frames (group E's `LGVoiceFrame`): segmentation with
/// onsets, gaps, dips and plateaus; bends; velocity; issues; placement and snapping; free takes
/// that lengthen the song; the Swift fallback path (v1 YIN + FFT) on PCM, and group E's analyzer
/// on the same PCM once it lands.
struct VoiceTranscriptionTests {
    typealias Note = VoiceSynth.Note

    /// mir_eval-style note F1: onset ±50 ms and pitch ±50 cents, one-to-one greedy matching.
    static func f1(_ found: [TranscribedNote], truth: [(onset: Double, pitch: Int)]) -> Double {
        guard !found.isEmpty || !truth.isEmpty else { return 1 }
        var used = Set<Int>(), matched = 0
        for reference in truth {
            if let index = found.indices.filter({ !used.contains($0) && abs(found[$0].onset - reference.onset) <= 0.05 && found[$0].pitch == reference.pitch })
                .min(by: { abs(found[$0].onset - reference.onset) < abs(found[$1].onset - reference.onset) }) {
                used.insert(index); matched += 1
            }
        }
        let precision = Double(matched) / Double(max(1, found.count)), recall = Double(matched) / Double(max(1, truth.count))
        return precision + recall > 0 ? 2 * precision * recall / (precision + recall) : 0
    }

    @Test func cleanMelodySplitsRepeatedNotesAndKeepsPitches() {
        let pitches = [60, 62, 64, 64, 64, 67, 65, 64, 62, 60]
        let notes = pitches.enumerated().map { Note(onset: 0.2 + Double($0.offset) * 0.4, duration: 0.33, pitch: Double($0.element)) }
        let signal = VoiceSynth.melody(notes, duration: 4.5)
        let found = VoiceTranscriber.melody(signal)
        #expect(found.map(\.pitch) == pitches, "Repeated E4s are three notes, not one")
        #expect(Self.f1(found, truth: notes.map { ($0.onset, Int($0.pitch)) }) >= 0.95)
        #expect(found.allSatisfy { !$0.isUnsure })
    }

    @Test func repeatedNotesSplitOnAnEnergyDipWithoutOnsets() {
        // One held pitch, the level dropping 12 dB for 60 ms twice: three notes ("ta-ta-ta").
        var signal = VoiceSynth.melody([Note(onset: 0.1, duration: 1.5, pitch: 57)], duration: 1.8)
        signal.onsets = []
        for dip in [0.6, 1.1] {
            for index in signal.frames.indices where abs(Double(signal.frames[index].time) - dip) < 0.03 { signal.frames[index].rms *= 0.2 }
        }
        let found = VoiceTranscriber.melody(signal)
        #expect(found.map(\.pitch) == [57, 57, 57])
    }

    @Test func vibratoIsFoundAndStoredAsParameters() throws {
        let vibrato = SungVibrato(rateHz: 5.5, depthCents: 50, delaySeconds: 0.3)
        let signal = VoiceSynth.melody([Note(onset: 0.2, duration: 1.6, pitch: 69, vibrato: vibrato)], duration: 2)
        let found = VoiceTranscriber.melody(signal)
        try #require(found.count == 1)
        #expect(found[0].pitch == 69)
        let measured = try #require(found[0].expression?.vibrato)
        #expect(abs(measured.rateHz - 5.5) <= 0.5)
        #expect(abs(measured.depthCents - 50) <= 15)
        #expect(abs(measured.delaySeconds - 0.3) <= 0.15)
        // The vibrato is subtracted before the bends: what is left is (nearly) flat.
        #expect((found[0].expression?.bend ?? []).allSatisfy { abs($0.cents) <= 25 })
        // A deep, slow vibrato is still one note.
        let deep = VoiceSynth.melody([Note(onset: 0.2, duration: 1.6, pitch: 64, vibrato: SungVibrato(rateHz: 4.5, depthCents: 100, delaySeconds: 0))], duration: 2)
        let one = VoiceTranscriber.melody(deep)
        #expect(one.count == 1 && one.first?.pitch == 64 && one.first?.expression?.vibrato != nil)
        // No vibrato in a steady note.
        let steady = VoiceTranscriber.melody(VoiceSynth.melody([Note(onset: 0.2, duration: 1.2, pitch: 64)], duration: 1.6))
        #expect(steady.first?.expression?.vibrato == nil)
    }

    @Test func aScoopBecomesABendThatReturnsToThePitch() throws {
        let signal = VoiceSynth.melody([Note(onset: 0.2, duration: 0.8, pitch: 67, scoopCents: -120, scoopSeconds: 0.1)], duration: 1.2)
        let found = VoiceTranscriber.melody(signal)
        try #require(found.count == 1)
        #expect(found[0].pitch == 67)
        let bend = try #require(found[0].expression?.bend)
        #expect(bend.count <= NoteExpression.maximumBendPoints && bend.first?.seconds == 0)
        #expect((bend.first?.cents ?? 0) < -60, "The note starts low")
        #expect(abs(bend.last?.cents ?? 99) <= 12, "and settles on the pitch")
    }

    @Test func aSlideIsTwoNotesNotAStaircase() throws {
        let notes = [Note(onset: 0.2, duration: 0.6, pitch: 60), Note(onset: 0.8, duration: 0.7, pitch: 65, slide: 0.25)]
        let found = VoiceTranscriber.melody(VoiceSynth.melody(notes, duration: 1.8))
        #expect(found.map(\.pitch) == [60, 65])
        try #require(found.count == 2)
        #expect(found[1].slurred, "Slid into, not attacked")
        // Placed, the slurred note overlaps the previous one slightly (legato on a mono instrument).
        let events = VoiceNotes.events(found, options: TranscriptionOptions(), context: VoiceNoteContext(bpm: 120, length: 4 * barTicks))
        #expect(events.count == 2 && events[0].tick + events[0].duration == events[1].tick + VoiceNotes.legatoTicks)
    }

    @Test func velocityFollowsLoudness() {
        let notes = [-30.0, -24, -18, -12, -6].enumerated().map { Note(onset: 0.2 + Double($0.offset) * 0.4, duration: 0.3, pitch: 62, loudness: $0.element) }
        let found = VoiceTranscriber.melody(VoiceSynth.melody(notes, duration: 2.4))
        #expect(found.count == 5)
        #expect(zip(found, found.dropFirst()).allSatisfy { $0.velocity < $1.velocity })
        #expect(found.allSatisfy { (36...118).contains($0.velocity) })
    }

    @Test func issuesAreReportedHonestly() throws {
        let silence = try #require(VoiceFixtures.make("silence", bpm: 120))
        let quiet = VoiceTranscriber.transcribe(silence.signal, mode: .melody, bpm: 120, freeTake: false)
        #expect(quiet.issues.contains(.nothing) && quiet.issues.contains(.quiet) && quiet.notes.isEmpty)
        let noisy = try #require(VoiceFixtures.make("noisy", bpm: 120))
        let rough = VoiceTranscriber.transcribe(noisy.signal, mode: .melody, bpm: 120, freeTake: false)
        #expect(rough.issues.contains(.noisy))
        let short = VoiceSynth.melody([Note(onset: 0.1, duration: 0.4, pitch: 60)], duration: 0.6)
        #expect(VoiceTranscriber.transcribe(short, mode: .melody, bpm: 120, freeTake: false).issues.contains(.short))
        var clipped = VoiceSynth.melody([Note(onset: 0.1, duration: 1.2, pitch: 60)], duration: 1.5)
        clipped.clippedSamples = 40; clipped.peak = 1
        #expect(VoiceTranscriber.transcribe(clipped, mode: .melody, bpm: 120, freeTake: false).issues == [.clipped])
    }

    @Test func placementSnapsRhythmPitchAndExpression() throws {
        let vibrato = SungVibrato(rateHz: 5.5, depthCents: 40, delaySeconds: 0.2)
        let sung = [
            TranscribedNote(onset: 0.03, duration: 0.45, pitch: 61, velocity: 90, confidence: 0.9,
                            expression: SungExpression(bend: [SungBendPoint(seconds: 0, cents: -80), SungBendPoint(seconds: 0.08, cents: 0)], vibrato: vibrato)),
            TranscribedNote(onset: 0.52, duration: 0.2, pitch: 66, velocity: 80, confidence: 0.9),
        ]
        let context = VoiceNoteContext(bpm: 120, length: 2 * barTicks, keyRoot: 0, scaleIntervals: [0, 2, 4, 5, 7, 9, 11])
        let asSung = VoiceNotes.events(sung, options: TranscriptionOptions(), context: context)
        #expect(asSung.map(\.pitch) == [61, 66] && asSung[0].tick == 58)
        #expect(asSung[0].expression?.bend?.first == BendPoint(tick: 0, cents: -80) && asSung[0].expression?.vibrato?.delayTicks == 384)
        let snapped = VoiceNotes.events(sung, options: TranscriptionOptions(rhythm: .eighth, pitch: .scale, expression: .vibratoOnly), context: context)
        #expect(snapped.map(\.tick) == [0, 960] && snapped.map(\.pitch) == [60, 65])
        #expect(snapped[0].expression?.bend == nil && snapped[0].expression?.vibrato != nil)
        let flat = VoiceNotes.events(sung, options: TranscriptionOptions(expression: .flat), context: context)
        #expect(flat.allSatisfy { $0.expression == nil })
        let soft = VoiceNotes.events(sung, options: TranscriptionOptions(rhythm: .soft), context: context)
        #expect(soft[0].tick == 29, "Soft: halfway to the sixteenth")
        // Chord tones: a long note moves onto the chord sounding under it.
        var chords = context
        chords.chords = [ChordEvent(tick: 0, duration: 2 * barTicks, chord: Chord(root: 9, quality: .minor))]
        let long = [TranscribedNote(onset: 0, duration: 1, pitch: 62, velocity: 90, confidence: 0.9)]
        #expect(VoiceNotes.events(long, options: TranscriptionOptions(pitch: .chordTones), context: chords).first?.pitch == 60)
        // A handpan song snaps to the instrument's own notes.
        var handpan = context
        handpan.keyRoot = 2; handpan.scaleIntervals = [0, 2, 3, 5, 7, 8, 10]; handpan.instrumentPitches = [50, 57, 58, 60, 62, 64, 65, 67, 69]
        #expect(VoiceNotes.scaleSnap(56, context: handpan) == 55 && VoiceNotes.scaleSnap(61, context: handpan) == 60 && VoiceNotes.scaleSnap(68, context: handpan) == 67)
    }

    @Test func freeTakeEstimatesTempoAndLengthensTheSongInOneEdit() throws {
        let fixture = try #require(VoiceFixtures.make("long-118s", bpm: 120))
        let started = Date()
        let result = VoiceTranscriber.transcribe(fixture.signal, mode: .melody, bpm: 120, freeTake: true)
        #expect(Date().timeIntervalSince(started) < 20, "120 s analysed quickly")
        #expect(result.notes.count >= 170 && result.notes.count <= 182)
        let tempo = try #require(result.tempo)
        #expect(abs(tempo.bpm - 92) <= 2)
        // Placed at the take's own tempo (made the song's), starting on its first beat.
        var project = Project.demo(); project.bpm = Double(tempo.songBPM)
        let section = project.sections[0]
        let plan = try VoiceCapturePlan.free(project: project, sectionID: section.id, minimumLead: 0)
        #expect(plan.freeTake && plan.duration <= VoiceTake.maximumSeconds + 0.01)
        let context = VoiceNoteContext.make(project: project, sectionID: section.id, offsetTicks: 0, length: songTickLimit, startSeconds: tempo.firstBeat)
        let events = VoiceNotes.events(result.notes, options: TranscriptionOptions(rhythm: .sixteenth, freeTake: true), context: context)
        let placed = try plan.placeAny(events, sectionLength: section.length)
        let record = AudioAssetRecord(sha256: String(repeating: "a", count: 64), byteCount: 22_656_000, sampleRate: 48_000, duration: 118)
        try record.validate()
        let candidate = try Arrangement.voiceCandidate(project, sectionID: section.id, target: nil, notes: placed, source: record, extending: true)
        let grown = try #require(candidate.project.sections.first { $0.id == section.id })
        #expect(grown.length > section.length && grown.length % barTicks == 0)
        try candidate.project.validate()
        // The voice notes are all there.
        let melody = try #require(candidate.project.tracks.first { $0.id == candidate.trackID })
        let notes = melody.clips.compactMap { clip in candidate.project.patterns.first { $0.id == clip.patternID }?.notes }.flatMap { $0 }
        #expect(notes.count == placed.count)
    }

    @Test func takesRunToTwoMinutes() throws {
        #expect(VoiceTake.maximumSeconds == 120 && AudioAssetRecord.maximumDuration == 120.25)
        let project = Project.demo()
        let plan = try VoiceCapturePlan.make(project: project, selectedSectionID: project.sections[0].id, tick: 0, playing: false, loop: false,
                                             range: 0..<project.length, minimumLead: 0.5)
        #expect(plan.duration <= 120 && !plan.freeTake)
        #expect(VoiceCapturePlan.partSeconds(project: project, sectionID: project.sections[0].id) == 8)
        // The build-58 analyzer accepts a take of 100 s.
        let long = [Float](repeating: 0, count: 8_000 * 100)
        #expect(try VoiceAnalyzer.frames(long, sampleRate: 8_000).count > 9_000)
    }

    @Test func interruptedTakesKeepWhatWasRecorded() {
        // A session finished early (a call) still returns the seconds pushed so far.
        let session = VoiceAnalysisSession(inputRate: 16_000, mode: .melody, allowAnalyzer: false)
        let tone = (0..<32_000).map { Float(0.4 * sin(2 * Double.pi * 220 * Double($0) / 16_000)) }
        session.push(tone)
        #expect(abs(session.seconds - 2) < 0.001)
        let signal = session.finish()
        #expect(abs(signal.duration - 2) < 0.001 && signal.source == .fallback)
        #expect(VoiceTranscriber.melody(signal).map(\.pitch) == [57])
        tone.withUnsafeBufferPointer { #expect(!session.push($0), "Nothing more after finish") }
    }

    /// The Swift fallback (build-58 YIN at 8 kHz + FFT features) on real PCM: the existing
    /// three-note fixture of the voice sheet still gives exactly three notes.
    @Test func fallbackOnPCMKeepsTheVoiceDraftFixture() throws {
        let rate = 44_100, voiceFrames = 35_280
        var samples = [Float](repeating: 0, count: rate * 3)
        for (index, pitch) in [60, 64, 67].enumerated() {
            let hz = 440 * pow(2, Double(pitch - 69) / 12)
            for frame in 0..<voiceFrames {
                let t = Double(frame) / Double(rate)
                let gain = min(1, t / 0.01, Double(voiceFrames - 1 - frame) / Double(rate) / 0.01)
                samples[index * rate + frame] = Float(sin(2 * Double.pi * hz * t) * gain * 0.6)
            }
        }
        let session = VoiceAnalysisSession(inputRate: Double(rate), mode: .melody, allowAnalyzer: false)
        session.push(samples)
        let signal = session.finish()
        let notes = VoiceTranscriber.melody(signal)
        #expect(notes.map(\.pitch) == [60, 64, 67])
        #expect(Self.f1(notes, truth: [(0, 60), (1, 64), (2, 67)]) == 1)
    }

    /// Corpus check on PCM. With group E's analyzer missing (stubs: `lg_voice_create` is NULL) it
    /// runs the Swift fallback; once E lands the same clip also runs through `GrillaVoice`.
    @Test func renderedMelodyThroughTheAnalyzers() throws {
        let fixture = try #require(VoiceFixtures.make("melody-vibrato", bpm: 100))
        let pcm = VoiceFixtures.render(fixture.signal)
        let truth = VoiceTranscriber.melody(fixture.signal).map { (onset: $0.onset, pitch: $0.pitch) }
        #expect(truth.count == 10)
        for analyzer in [false, true] {
            let session = VoiceAnalysisSession(inputRate: 48_000, mode: .melody, allowAnalyzer: analyzer)
            guard session.usesAnalyzer == analyzer else { continue }
            session.push(pcm)
            let found = VoiceTranscriber.melody(session.finish())
            #expect(Self.f1(found, truth: truth) >= (analyzer ? 0.95 : 0.8), "analyzer: \(analyzer)")
        }
        if lg_corpus_version() == 0 { print("VOICE CORPUS: group E's corpus is not in this build; the synthetic fixtures and the fallback were checked.") }
    }

    @Test func theLiveTraceFollowsTheInput() {
        let trace = VoiceLiveTrace(inputRate: 48_000, mode: .melody, bpm: 120)
        let tone = (0..<48_000).map { Float(0.3 * sin(2 * Double.pi * 220 * Double($0) / 48_000)) }
        tone.withUnsafeBufferPointer { trace.push($0) }
        let sung = trace.snapshot()
        #expect(abs(sung.seconds - 1) < 0.01 && sung.level > -15 && sung.hint == .good)
        let pitches = sung.points.compactMap(\.midi)
        #expect(pitches.count >= 25 && pitches.allSatisfy { abs($0 - 57) < 0.5 })
        let silence = [Float](repeating: 0, count: 96_000)
        silence.withUnsafeBufferPointer { trace.push($0) }
        #expect(trace.snapshot().hint == .quiet)
        let loud = [Float](repeating: 1, count: 4_800)
        loud.withUnsafeBufferPointer { trace.push($0) }
        #expect(trace.snapshot().hint == .loud)
        // Beatbox: a burst after silence is a hit on a lane.
        let beats = VoiceLiveTrace(inputRate: 16_000, mode: .beatbox, bpm: 120)
        var burst = [Float](repeating: 0, count: 8_000)
        var seed: UInt32 = 7
        for index in 4_000..<4_800 { seed = seed &* 1_664_525 &+ 1_013_904_223; burst[index] = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.5 }
        burst.withUnsafeBufferPointer { beats.push($0) }
        #expect(beats.snapshot().hits.count == 1)
    }

    @Test func everyFixtureTranscribes() throws {
        for name in VoiceFixtures.names {
            let fixture = try #require(VoiceFixtures.make(name, bpm: 100))
            let result = VoiceTranscriber.transcribe(fixture.signal, mode: fixture.mode, bpm: 100, freeTake: fixture.freeTake, calibration: nil)
            switch name {
            case "silence": #expect(result.isEmpty)
            case "chords": #expect(result.chords.first?.chord.symbol == "Am")
            case "beatbox", "beatbox-calibration": #expect(result.hits.count == 16)
            case "melody-free": #expect(abs((result.tempo?.bpm ?? 0) - 96) <= 2)
            case "melody-vibrato":
                #expect(result.notes.count == 10 && result.notes.filter { $0.expression?.vibrato != nil }.count == 2)
                #expect(result.keys.prefix(3).contains { $0.root == 2 && $0.scale == "minor" })
            case "out-of-range": #expect(result.notes.allSatisfy { $0.pitch < 48 } && !result.notes.isEmpty)
            default: #expect(!result.isEmpty)
            }
        }
    }

    @Test func beatboxAndChordsBecomeTakesAndChordEvents() throws {
        var project = Project.demo()
        let section = project.sections[0]
        let hits: [(tick: Int, pad: Int, velocity: Int)] = [(10, 0, 100), (970, 1, 90), (1_930, 0, 100), (2_890, 1, 90), (2_900, 2, 60)]
        func takePattern(_ candidate: (project: Project, take: UUID)) throws -> Pattern {
            let drums = try #require(candidate.project.tracks.first { $0.role == .drums })
            return try #require(drums.clips.compactMap { clip in candidate.project.patterns.first { $0.id == clip.patternID } }
                .first { $0.drumTakes?.contains { $0.id == candidate.take } == true })
        }
        // Over an empty part: the take is the beat, on the 1/16 grid, remembering where it was sung.
        var empty = project
        empty.patterns[1].drums = []
        let beat = try Arrangement.beatboxCandidate(empty, sectionID: section.id, hits: hits, timing: TakeTiming(.sixteenth))
        let pattern = try takePattern(beat)
        #expect(pattern.drumTakes?.last?.label == "Beatbox")
        #expect(pattern.drums.filter { $0.take == beat.take }.map(\.tick).sorted() == [0, 960, 1_920, 2_880, 2_880])
        #expect(pattern.drums.filter { $0.take == beat.take }.compactMap(\.played).sorted() == [10, 970, 1_930, 2_890, 2_900])
        // Over the programmed beat: an overdub like any recorded take (55); hits on a step that
        // already sounds wait in the take until its timing changes; the programmed beat stays.
        let over = try Arrangement.beatboxCandidate(project, sectionID: section.id, hits: hits, timing: TakeTiming(.sixteenth))
        let layered = try takePattern(over)
        #expect(layered.drums.filter { $0.take == nil }.count == Project.demo().patterns[1].drums.count)
        #expect(layered.drums.filter { $0.take == over.take }.count + (layered.drumTakes?.last?.held?.count ?? 0) == hits.count)
        let chords = [ChordEvent(tick: 0, duration: barTicks, chord: Chord(root: 9, quality: .minor)), ChordEvent(tick: barTicks, duration: 3 * barTicks, chord: Chord(root: 5))]
        project = try Arrangement.chordsCandidate(project, sectionID: section.id, chords: chords)
        let harmony = project.tracks[0].clips.compactMap { clip in project.patterns.first { $0.id == clip.patternID } }
        #expect(harmony.flatMap(\.chords).map(\.chord.symbol) == ["Am", "F"])
    }
}
