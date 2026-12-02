import Testing
import Foundation
import AudioDSP
import VoiceCorpus
@testable import MusicDomain

/// 60 · Group H: sung notes, the pitch graph's edits and the target curve (architect A2.3, A2.4, B2).
enum VocalFixtures {
    static let takeID = UUID(uuidString: "60000000-0000-4000-8000-0000000000a1")!

    /// A synthetic take record of `seconds` at 48 kHz.
    static func record(seconds: Double = 8, id: UUID = takeID) -> AudioAssetRecord {
        AudioAssetRecord(id: id, sha256: String(repeating: "a", count: 64), byteCount: Int(seconds * 48_000 * 4) + 64, sampleRate: 48_000, duration: seconds,
                         origin: .syntheticFixture)
    }

    /// The demo (C, Am, F, G at 120 BPM) with a vocal track whose take starts at bar 1 and carries `notes`.
    static func song(notes: [SungNote], seconds: Double = 8) throws -> (Project, UUID) {
        var project = Project.demo()
        let track = try AudioTrackEditing.addTrack(named: "Voice", to: &project)
        _ = try AudioTrackEditing.place(record(seconds: seconds), on: track, at: 0, latency: 0, in: &project)
        project.audioTracks![0].kind = .vocal
        project.voiceTakes = [VoiceTakeData(assetID: takeID, analysisVersion: 1, notes: notes)]
        AudioTrackEditing.normalize(&project)
        return (project, track)
    }

    /// Frames for notes sung at `pitch(t)` (fractional MIDI) inside each note, silence between.
    static func frames(_ notes: [SungNote], seconds: Double, pitch: (SungNote, Double) -> Double) -> VoiceTakeFrames {
        let count = Int(seconds * 100)
        var f0 = [Float](repeating: 0, count: count), voiced = f0, rms = [Float](repeating: 0.0005, count: count)
        for note in notes {
            for k in VoiceTakeFrames.frame(note.onset)..<min(count, VoiceTakeFrames.frame(note.end)) {
                let t = Double(k) / 100 - note.onset
                f0[k] = Float(440 * pow(2, (pitch(note, t) - 69) / 12)); voiced[k] = 0.95; rms[k] = 0.2
            }
        }
        return VoiceTakeFrames(f0: f0, voiced: voiced, rms: rms)
    }

    /// Notes of `length` seconds every `step` seconds at the given pitches.
    static func notes(_ pitches: [Double], length: Double = 0.4, step: Double = 0.5, start: Double = 0.1, confidence: Double = 0.9) -> [SungNote] {
        pitches.enumerated().map { index, pitch in
            SungNote(id: StableID.uuid("fixture-note|\(index)"), onset: start + Double(index) * step, duration: length, pitch: pitch, confidence: confidence)
        }
    }
}

struct PitchEditTests {
    func cents(_ a: Double, _ b: Double) -> Double { (a - b) * 100 }

    @Test func decompositionSplitsCentreDriftAndVibrato() {
        let note = SungNote(onset: 0.2, duration: 1.6, pitch: 60.3, confidence: 0.9)
        let frames = VocalFixtures.frames([note], seconds: 2.2) { _, t in 60.3 + 0.25 * (t / 1.6 - 0.5) + 0.3 * sin(2 * Double.pi * 6 * t) }
        let parts = PitchCurve.decompose(note, frames: frames)
        #expect(parts.center == 60.3 && parts.count == 160)
        let middle = 30..<130
        let vibratoRMS = (middle.map { parts.vibrato[$0] * parts.vibrato[$0] }.reduce(0, +) / Double(middle.count)).squareRoot()
        #expect(abs(vibratoRMS - 0.3 / 2.squareRoot()) < 0.06, "vibrato depth kept: \(vibratoRMS)")
        // The drift is the slow ramp: −0.125 → +0.125 semitones across the note.
        #expect(abs(parts.drift[40] - (0.25 * (0.4 / 1.6 - 0.5))) < 0.05 && abs(parts.drift[120] - (0.25 * (1.2 / 1.6 - 0.5))) < 0.05)
        for k in middle { #expect(abs(parts.source[k] - (parts.center + parts.drift[k] + parts.vibrato[k] + parts.residual[k])) < 1e-9) }
    }

    @Test func snapGoesToTheNearestScaleNoteWithTiesDown() {
        let major = Set([0, 2, 4, 5, 7, 9, 11])
        #expect(PitchCurve.snapped(61.4, to: major) == 62 && PitchCurve.snapped(60.4, to: major) == 60 && PitchCurve.snapped(63, to: major) == 62)
        #expect(PitchCurve.snapped(61.4, to: Set(0..<12)) == 61 && PitchCurve.snapped(66.6, to: []) == 67)
    }

    /// Every snapped note lands in the layout for all 9 handpan scales, as the song's scale and as the
    /// take's own chip, on several tonics.
    @Test func snapStaysInsideAllNineHandpanScales() throws {
        let handpans = ScaleCatalog.handpans
        #expect(handpans.count == 9)
        let pitches = stride(from: 45.0, through: 84.0, by: 0.37).map { $0 }
        let notes = VocalFixtures.notes(pitches, length: 0.3, step: 0.35)
        let seconds = 0.5 + Double(notes.count) * 0.35
        let frames = VocalFixtures.frames(notes, seconds: seconds) { note, _ in note.pitch }
        for kind in handpans {
            for root in [2, 4, 9] {
                let mask = Set(kind.intervals.map { ($0 + root) % 12 })
                var (project, track) = try VocalFixtures.song(notes: notes, seconds: seconds)
                project.keyRoot = root; project.scale = kind.pitchSet()
                var take = try #require(project.voiceTakes?.first)
                take.amount = 1
                take.speedMs = 0
                let viaSong = PitchCurve.curve(take: take, frames: frames, snap: PitchCurve.snap(for: take, project: project, track: project.audioTracks?.first { $0.id == track }))
                take.snapScale = VocalSnapScale(kind: kind.id, root: root)
                project.keyRoot = 0; project.scale = nil
                let viaChip = PitchCurve.curve(take: take, frames: frames, snap: PitchCurve.snap(for: take, project: project, track: nil))
                for curve in [viaSong, viaChip] {
                    for note in notes {
                        let k = VoiceTakeFrames.frame(note.onset + note.duration / 2)
                        let target = curve.midi(k) ?? note.pitch
                        let landed = Int(target.rounded())
                        #expect(mask.contains(((landed % 12) + 12) % 12), "\(kind.id) on \(root): \(note.pitch) → \(target)")
                        #expect(abs(target - target.rounded()) < 0.01, "a core lands on the note, not between")
                    }
                }
            }
        }
    }

    @Test func amountScalesTheSnapAndDraggedNotesAreExact() throws {
        let notes = VocalFixtures.notes([64.32, 67.0, 61.4])
        let frames = VocalFixtures.frames(notes, seconds: 2) { note, _ in note.pitch }
        var take = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: 1, notes: notes)
        let snap = PitchCurve.Snap(classes: Set([0, 2, 4, 5, 7, 9, 11]))
        #expect(PitchCurve.curve(take: take, frames: frames, snap: snap).isIdentity, "No amount, no edits: plays as sung")
        #expect(take.playsAsSung)
        take.amount = 0.5
        #expect(abs(PitchCurve.targetCenter(of: notes[0], take: take, snap: snap) - 64.16) < 1e-9)
        #expect(PitchCurve.targetCenter(of: notes[1], take: take, snap: snap) == 67)
        take.amount = 1
        let full = PitchCurve.curve(take: take, frames: frames, snap: snap)
        let core = try #require(full.midi(VoiceTakeFrames.frame(notes[0].onset + 0.3)))
        #expect(abs(cents(core, 64)) < 1, "+32 cents snaps to E4: \(cents(core, 64))")
        #expect(full.midi(VoiceTakeFrames.frame(notes[1].onset + 0.2)) == nil, "a note already in key stays as sung")
        take.setEdit(PitchEdit(note: notes[2].id, center: 63))
        take.amount = 0.2
        #expect(PitchCurve.targetCenter(of: notes[2], take: take, snap: snap) == 63, "a dragged note is exact whatever the amount")
        take.setEdit(PitchEdit(note: notes[2].id))
        #expect(take.edits == nil, "an empty edit removes itself")
    }

    @Test func unsureNotesWaitUntilTouched() {
        let notes = VocalFixtures.notes([64.32], confidence: 0.3)
        var take = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: 1, notes: notes, amount: 1)
        let snap = PitchCurve.Snap(classes: Set([0, 2, 4, 5, 7, 9, 11]))
        #expect(notes[0].isUnsure && PitchCurve.targetCenter(of: notes[0], take: take, snap: snap) == 64.32)
        take.setEdit(PitchEdit(note: notes[0].id, center: 64))
        #expect(PitchCurve.targetCenter(of: notes[0], take: take, snap: snap) == 64)
    }

    @Test func flattenAndVibratoScaleChangeOnlyThoseParts() throws {
        let note = SungNote(id: UUID(), onset: 0.1, duration: 1.5, pitch: 62, confidence: 0.9)
        let frames = VocalFixtures.frames([note], seconds: 1.8) { _, t in 62 + 0.3 * (t / 1.5 - 0.5) + 0.4 * sin(2 * Double.pi * 5.5 * t) }
        var take = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: 1, notes: [note])
        take.setEdit(PitchEdit(note: note.id, vibratoScale: 0))
        let calm = PitchCurve.curve(take: take, frames: frames, snap: .chromatic)
        let core = 30..<130
        let deviation = core.compactMap { k -> Double? in
            guard let midi = calm.midi(10 + k) else { return nil }
            let t = Double(k) / 100
            return abs(midi - (62 + 0.3 * (t / 1.5 - 0.5)))
        }.max() ?? 1
        #expect(deviation < 0.12, "vibrato gone, drift kept: \(deviation)")
        take.setEdit(PitchEdit(note: note.id, flatten: 1))
        let steady = PitchCurve.curve(take: take, frames: frames, snap: .chromatic)
        let drift = core.compactMap { k -> Double? in
            guard let midi = steady.midi(10 + k) else { return nil }
            let t = Double(k) / 100
            return abs(midi - (62 + 0.4 * sin(2 * Double.pi * 5.5 * t)))
        }.max() ?? 1
        #expect(drift < 0.12, "drift gone, vibrato kept: \(drift)")
        // "Leave vibrato alone" off does the same as a vibrato scale of 0 for every untouched note.
        let calmed = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: 1, notes: [note], keepVibrato: false)
        #expect(!calmed.playsAsSung)
        #expect(PitchCurve.curve(take: calmed, frames: frames, snap: .chromatic) == calm)
    }

    @Test func speedPullsTheCorrectionIn() throws {
        let notes = VocalFixtures.notes([64.4], length: 0.8)
        let frames = VocalFixtures.frames(notes, seconds: 1.2) { note, _ in note.pitch }
        let snap = PitchCurve.Snap(classes: Set([0, 2, 4, 5, 7, 9, 11]))
        func correction(speed: Double, after: Double) throws -> Double {
            let take = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: 1, notes: notes, amount: 1, speedMs: speed)
            let curve = PitchCurve.curve(take: take, frames: frames, snap: snap)
            return try #require(curve.midi(VoiceTakeFrames.frame(notes[0].onset + after))) - 64.4
        }
        #expect(abs(try correction(speed: 0, after: 0.02) + 0.4) < 0.001, "robot: there at once")
        #expect(abs(try correction(speed: 400, after: 0.1)) < 0.4 * 0.3, "natural: a slow pull")
        #expect(abs(try correction(speed: 80, after: 0.5) + 0.4) < 0.01, "80 ms: settled within half a second")
    }

    @Test func notesBlendTheirCorrectionsNotTheirPitches() throws {
        // Legato step: corrections −0.3 then +0.2 st; between them a 30–60 ms cosine.
        let notes = [SungNote(id: UUID(), onset: 0.1, duration: 0.5, pitch: 64.3, confidence: 0.9),
                     SungNote(id: UUID(), onset: 0.6, duration: 0.5, pitch: 66.8, confidence: 0.9)]
        let frames = VocalFixtures.frames(notes, seconds: 1.3) { note, _ in note.pitch }
        let take = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: 1, notes: notes, amount: 1, speedMs: 0)
        let curve = PitchCurve.curve(take: take, frames: frames, snap: PitchCurve.Snap(classes: Set([0, 2, 4, 5, 7, 9, 11])))
        let corrections = (50..<70).compactMap { k in curve.midi(k).flatMap { midi in frames.midi(k).map { midi - $0 } } }
        #expect(corrections.first.map { abs($0 + 0.3) < 0.001 } == true && corrections.last.map { abs($0 - 0.2) < 0.001 } == true)
        let steps = zip(corrections, corrections.dropFirst()).map { abs($1 - $0) }
        #expect((steps.max() ?? 1) < 0.4, "no jump between notes")
    }

    @Test func timeMapsStayMonotonic() {
        let notes = VocalFixtures.notes([60, 62, 64])
        var take = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: 1, notes: notes)
        #expect(PitchCurve.timeMap(take: take, notes: notes, duration: 2).isEmpty)
        // Note 2 starts 50 ms early; its end and note 3's start would cross: the map clamps them.
        take.setEdit(PitchEdit(note: notes[1].id, startShift: -0.05, endShift: 0.6))
        take.setEdit(PitchEdit(note: notes[2].id, startShift: -0.9))
        let map = PitchCurve.timeMap(take: take, notes: notes, duration: 2)
        #expect(map.first == PitchCurve.TimePoint(source: 0, target: 0) && map.count >= 4)
        for (a, b) in zip(map, map.dropFirst()) { #expect(b.source > a.source && b.target > a.target) }
        #expect(map.contains { abs($0.source - notes[1].onset) < 1e-9 && abs($0.target - (notes[1].onset - 0.05)) < 1e-9 })
    }

    @Test func reanalysisKeepsEditsByOverlap() {
        let old = [SungNote(id: UUID(), onset: 0, duration: 1, pitch: 60, confidence: 0.9, syllable: "ла"),
                   SungNote(id: UUID(), onset: 1.2, duration: 0.5, pitch: 62, confidence: 0.9)]
        var take = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: 1, notes: old)
        take.setEdit(PitchEdit(note: old[0].id, center: 60.5))
        take.setEdit(PitchEdit(note: old[1].id, flatten: 1))
        let fresh = [SungNote(id: UUID(), onset: 0.05, duration: 0.9, pitch: 60.1, confidence: 0.9), SungNote(id: UUID(), onset: 1.5, duration: 0.5, pitch: 62, confidence: 0.9)]
        let (next, unmatched) = take.reanalyzed(with: fresh, version: 2)
        #expect(next.analysisVersion == 2 && next.edits?.count == 1 && next.edits?.first?.note == fresh[0].id && next.edits?.first?.center == 60.5)
        #expect(next.notes[0].syllable == "ла")
        #expect(unmatched.map(\.note) == [old[1].id], "the note that moved by more than 40 % is reported")
    }

    @Test func newTakeFieldsAreValidatedAndRoundTrip() throws {
        let notes = VocalFixtures.notes([60, 62])
        var (project, _) = try VocalFixtures.song(notes: notes)
        project.voiceTakes![0].amount = 0.6
        project.voiceTakes![0].speedMs = 120
        project.voiceTakes![0].keepVibrato = false
        project.voiceTakes![0].snapScale = VocalSnapScale(kind: "kurd", root: 2)
        project.voiceTakes![0].scale = .chordTones
        try project.validate()
        #expect(project.requiredSchemaVersion == 17)
        #expect(try ProjectDocument.decode(JSONEncoder().encode(project)) == project)
        for bad in [{ (p: inout Project) in p.voiceTakes![0].speedMs = 900 }, { $0.voiceTakes![0].snapScale = VocalSnapScale(kind: "nope", root: 0) },
                    { $0.voiceTakes![0].amount = 2 }] {
            var copy = project
            bad(&copy)
            #expect(throws: (any Error).self) { try copy.validate() }
        }
        // No voice data: the key is gone and the song is 16 again.
        project.setVoiceTake(nil, for: VocalFixtures.takeID)
        AudioTrackEditing.normalize(&project)
        #expect(project.voiceTakes == nil)
    }

    @Test func renderJobsAreKeyedByTheCurve() throws {
        let notes = VocalFixtures.notes([64.32, 67])
        let frames = VocalFixtures.frames(notes, seconds: 1.5) { note, _ in note.pitch }
        var (project, trackID) = try VocalFixtures.song(notes: notes)
        let record = try #require(project.audioAssets?.first)
        let track = project.audioTracks?.first { $0.id == trackID }
        #expect(TuneRenderPlan.job(for: project.voiceTakes![0], record: record, frames: frames, project: project, track: track) == nil, "as sung: nothing to render")
        project.voiceTakes![0].amount = 1
        let job = try #require(TuneRenderPlan.job(for: project.voiceTakes![0], record: record, frames: frames, project: project, track: track))
        let again = try #require(TuneRenderPlan.job(for: project.voiceTakes![0], record: record, frames: frames, project: project, track: track))
        #expect(job.key == again.key && job.renderID == again.renderID && job.key.count == 64 && job.engine == .psola)
        project.voiceTakes![0].amount = 0.5
        let other = try #require(TuneRenderPlan.job(for: project.voiceTakes![0], record: record, frames: frames, project: project, track: track))
        #expect(other.key != job.key)
        // The song's key changes what "in key" means, and so the key.
        project.keyRoot = 1
        let moved = try #require(TuneRenderPlan.job(for: project.voiceTakes![0], record: record, frames: frames, project: project, track: track))
        #expect(moved.key != other.key)
        // Group T's engine is built in: the job renders, as long as its source (no time map here).
        #expect(KernelTuneRenderer().render(job, source: [Float](repeating: 0.1, count: 48_000))?.count == 48_000)
    }

    @Test func tunedTakesReplaceTheDryOnesInTheKernel() throws {
        var library = AudioTakeLibrary()
        library.insert(VocalFixtures.takeID, samples: [Float](repeating: 0.25, count: 4800), rate: 48_000)
        let render = TunedTake(samples: [Float](repeating: -0.5, count: 4800), rate: 48_000)
        let harmony = UUID()
        let source = TunedTakeSource(base: library, renders: [VocalFixtures.takeID: render], extra: [harmony: render])
        let seen = source.withKernelTakes([VocalFixtures.takeID, harmony, UUID()]) { takes in takes.count }
        #expect(seen == 2)
        let plain = TunedTakeSource(base: library).withKernelTakes([VocalFixtures.takeID]) { $0.count }
        #expect(plain == 1)
    }

    @Test func renderFilesRoundTripThroughTheKernelWriter() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tune-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("render.caf")
        let samples = (0..<9_600).map { Float(sin(Double($0) * 0.05) * 0.5) }
        let sha = try #require(TakeFileReader.write(samples, channels: 2, rate: 48_000, to: url))
        #expect(sha.count == 64)
        let back = try TakeFileReader.read(url)
        #expect(back.channels == 2 && back.rate == 48_000 && back.samples == samples && back.mono.count == 4_800)
    }

    @Test func framesCacheRoundTrips() throws {
        let notes = VocalFixtures.notes([60, 61])
        var frames = VocalFixtures.frames(notes, seconds: 1.2) { note, _ in note.pitch }
        frames.onsets = [VoiceTakeOnset(time: 0.1, strength: 2, peakDB: -12, highRatio: 0.3, zcr: 2000, decay: 0.05)]
        #expect(try VoiceTakeFrames.decode(frames.encoded()) == frames)
        #expect(throws: (any Error).self) { try VoiceTakeFrames.decode(Data("LGVF".utf8)) }
        #expect(StableID.uuid("x") == StableID.uuid("x") && StableID.uuid("x") != StableID.uuid("y"))
    }

    /// A real analysed take (the synthetic SUNG corpus): with "Snap to scale" at 100 %, every
    /// confident note's target core sits on the song's scale.
    @Test func analysedCorpusTakeSnapsIntoTheSongKey() throws {
        var spec = LGCorpusSpec(); spec.kind = Int32(LG_CORPUS_SUNG); spec.seed = 60; spec.sampleRate = 48_000; spec.seconds = 12; spec.voice = 1
        let length = Int(lg_corpus_length(&spec))
        var audio = [Float](repeating: 0, count: length)
        _ = audio.withUnsafeMutableBufferPointer { lg_corpus_render(&spec, $0.baseAddress, Int32(length), nil, 0, nil, nil, 0) }
        let result = try #require(VoiceTakeAnalyzer.analyze(audio, rate: 48_000, assetID: VocalFixtures.takeID))
        #expect(result.notes.count >= 8 && !result.quality.silent && !result.quality.polyphonic)
        #expect(VoiceTakeAnalyzer.analyze(audio, rate: 48_000, assetID: VocalFixtures.takeID)?.notes == result.notes, "deterministic ids and notes")
        let take = VoiceTakeData(assetID: VocalFixtures.takeID, analysisVersion: VoiceTakeAnalyzer.version, notes: result.notes, amount: 1, speedMs: 0)
        let snap = PitchCurve.Snap(classes: ChordTones.scale(keyRoot: 0, minor: false))
        let curve = PitchCurve.curve(take: take, frames: result.frames, snap: snap)
        var checked = 0
        for note in result.notes where !note.isUnsure && note.duration > 0.2 {
            let k = VoiceTakeFrames.frame(note.onset + note.duration / 2)
            guard let source = result.frames.midi(k) else { continue }
            let target = curve.midi(k) ?? source
            let centre = target - (source - note.pitch)
            #expect(abs(centre - PitchCurve.snapped(note.pitch, to: snap.classes)) < 0.02, "note \(note.pitch) → \(centre)")
            checked += 1
        }
        #expect(checked >= 5)
    }
}
