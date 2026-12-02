import Testing
import Foundation
import AudioDSP
import VoiceCorpus
@testable import MusicDomain

/// 60 · The seams between groups once they meet: harmony renders and doubles reach the kernel plan
/// (live and export the same), a dragged note renders on group T's engine, and cleaning up takes
/// keeps every recording a take group still plays.
struct Build60IntegrationTests {
    /// The demo with a vocal take at bar 1, its sung notes, and one harmony line from the chords.
    static func harmonySong() throws -> (project: Project, track: UUID, line: HarmonyLine) {
        let notes = VocalFixtures.notes([64, 67, 65, 64, 62, 60], length: 0.45, step: 0.5)
        var (project, track) = try VocalFixtures.song(notes: notes)
        try HarmonyWriter.addLine(.thirdAbove, track: track, to: &project)
        let line = try #require(project.audioTracks?[0].harmonies?.first)
        return (project, track, line)
    }

    @Test func harmonyRendersJoinTheirLaneInTheKernelPlan() throws {
        let (project, _, line) = try Self.harmonySong()
        // No render yet: exactly the dry clips, as before.
        let dry = AudioTrackKernel.plan(project)
        #expect(dry.clips == AudioTrackEditing.kernelClips(project) && dry.clips.count == 1)
        let render = VocalExtras.HarmonyRender(takeID: UUID(), startTick: 0, seconds: 2)
        let plan = AudioTrackKernel.plan(project, harmonies: [line.id: render])
        let harmony = try #require(plan.clips.first { $0.assetID == render.takeID })
        #expect(plan.clips.count == 2 && harmony.lane == 0 && harmony.startTick == 0 && harmony.offset == 0)
        #expect(harmony.endTick == Double(AudioTrackEditing.ticks(seconds: 2, bpm: project.bpm)))
        #expect(harmony.pan == (line.pan ?? 0) && harmony.gain == (line.gainDB ?? -4) && harmony.seed == 0 && harmony.adtCents == 0)
        #expect(plan.lanes[0].strip.stereo, "a track with harmonies plays on a stereo lane")
        // A range export cuts the harmony like any clip.
        let ranged = AudioTrackKernel.plan(project, range: barTicks / 2..<barTicks, harmonies: [line.id: render])
        let cut = try #require(ranged.clips.first { $0.assetID == render.takeID })
        #expect(cut.startTick == 0 && cut.offset == AudioTrackEditing.exactSeconds(ticks: Double(barTicks / 2), bpm: project.bpm))
        // A muted line plays nothing.
        var muted = project
        muted.audioTracks![0].harmonies![0].muted = true
        #expect(AudioTrackKernel.plan(muted, harmonies: [line.id: render]).clips.count == 1)
    }

    /// Exports place the harmony clips the take source carries (`TunedTakeSource`), with their takes:
    /// a source that places a render it cannot play fails rather than exporting without it.
    @Test func exportsPlaceTheHarmoniesTheirTakeSourceCarries() throws {
        let (project, _, line) = try Self.harmonySong()
        var library = AudioTakeLibrary()
        let voice = (0..<Int(8 * 48_000.0)).map { Float(0.2 * sin(Double($0) / 48_000 * 2 * .pi * 330)) }
        library.insert(VocalFixtures.takeID, samples: voice, rate: 48_000)
        let render = VocalExtras.HarmonyRender(takeID: UUID(), startTick: 0, seconds: 2)
        let sung = TunedTake(samples: [Float](repeating: 0.1, count: 96_000), rate: 48_000)
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        let plain = TunedTakeSource(base: library)
        #expect(plain.harmonyPlacements.isEmpty && library.harmonyPlacements.isEmpty)
        #expect(AudioTrackKernel.submit(project, kernel: kernel, takes: plain, live: false))
        let full = TunedTakeSource(base: library, extra: [render.takeID: sung], harmonies: [line.id: render])
        #expect(full.harmonyPlacements == [line.id: render])
        #expect(AudioTrackKernel.submit(project, kernel: kernel, takes: full, live: false))
        let missing = TunedTakeSource(base: library, harmonies: [line.id: render])
        #expect(!AudioTrackKernel.submit(project, kernel: kernel, takes: missing, live: false))
        // Live plays what it has and skips the missing harmony.
        #expect(AudioTrackKernel.submit(project, kernel: kernel, takes: missing, live: true))
    }

    /// A take analysed from the synthetic SUNG corpus, one note dragged up two semitones on the graph,
    /// rendered by group T's PSOLA: the voice moves there and nowhere else. Renders are deterministic,
    /// so the cache key (dry take, curve, engine and its version) always names the same file.
    @Test func aDraggedNoteRendersOnTheRealEngineAndOnlyThere() throws {
        let rate = 48_000.0
        var spec = LGCorpusSpec(); spec.kind = Int32(LG_CORPUS_SUNG); spec.seed = 60; spec.sampleRate = Int32(rate); spec.seconds = 5; spec.voice = 1
        let length = Int(lg_corpus_length(&spec))
        var audio = [Float](repeating: 0, count: length)
        _ = audio.withUnsafeMutableBufferPointer { lg_corpus_render(&spec, $0.baseAddress, Int32(length), nil, 0, nil, nil, 0) }
        let analysed = try #require(VoiceTakeAnalyzer.analyze(audio, rate: rate, assetID: VocalFixtures.takeID))
        let note = try #require(analysed.notes.first { !$0.isUnsure && $0.duration > 0.3 })
        var (project, trackID) = try VocalFixtures.song(notes: analysed.notes, seconds: Double(length) / rate)
        let record = try #require(project.audioAssets?.first)
        let track = project.audioTracks?.first { $0.id == trackID }
        #expect(TuneRenderPlan.job(for: project.voiceTakes![0], record: record, frames: analysed.frames, project: project, track: track) == nil, "as sung: nothing to render")
        // The graph's drag (no glide, so the edit stays on its note).
        project.voiceTakes![0].speedMs = 0
        project.voiceTakes![0].setEdit(PitchEdit(note: note.id, center: note.pitch + 2))
        try project.validate()
        let job = try #require(TuneRenderPlan.job(for: project.voiceTakes![0], record: record, frames: analysed.frames, project: project, track: track))
        #expect(job.engine == .psola && TuneEngine.psola.isAvailable && !TuneEngine.world.isAvailable)
        let edited = job.targetHz.indices.filter { job.targetHz[$0] > 0 }
        let first = try #require(edited.first), last = try #require(edited.last)
        #expect(Double(first) / 100 >= note.onset - 0.1 && Double(last) / 100 <= note.end + 0.1, "only the dragged note's frames move")
        let rendered = try #require(KernelTuneRenderer().render(job, source: audio))
        #expect(rendered.count == audio.count)
        #expect(KernelTuneRenderer().render(job, source: audio) == rendered, "deterministic: one key, one file")
        // Outside the edited frames (and the engine's crossfades) the take passes sample for sample.
        let from = max(0, (first - 3) * 480), to = min(audio.count, (last + 4) * 480)
        var changedOutside = 0
        for index in audio.indices where (index < from || index >= to) && rendered[index] != audio[index] { changedOutside += 1 }
        #expect(changedOutside == 0, "\(changedOutside) samples changed outside the dragged note")
        // Inside, the voice sits two semitones higher.
        let heard = try #require(VoiceTakeAnalyzer.analyze(rendered, rate: rate, assetID: VocalFixtures.takeID))
        let middle = VoiceTakeFrames.frame(note.onset + 0.1)..<VoiceTakeFrames.frame(note.end - 0.1)
        let moved = middle.compactMap { k -> Double? in
            guard let before = analysed.frames.midi(k), let after = heard.frames.midi(k) else { return nil }
            return after - before
        }.sorted()
        #expect(moved.count >= 5)
        let median = moved.isEmpty ? 0 : moved[moved.count / 2]
        #expect(abs(median - 2) < 0.3, "moved by \(median) semitones")
    }

    /// Deleting the clips around a punch-in keeps the recording its take group still plays (take 1 is
    /// the old clip's recording), so the song stays valid; a recording nothing plays leaves.
    @Test func removingUnusedTakesKeepsRecordingsOnlyTakeGroupsPlay() throws {
        var project = try AudioTrack2Tests.song()
        try AudioTrackEditing.addTrack(named: "Voice", kind: .vocal, to: &project)
        let old = AudioTrack2Tests.record60(seconds: 20), punch = AudioTrack2Tests.record60(seconds: 6), spare = AudioTrack2Tests.record60(seconds: 3)
        project.audioAssets = [old, punch, spare]
        let bpm = project.bpm
        let left = AudioClip(assetID: old.id, start: 0, offset: 0, duration: AudioTrackEditing.seconds(ticks: 2 * barTicks, bpm: bpm))
        let right = AudioClip(assetID: old.id, start: 4 * barTicks, offset: AudioTrackEditing.seconds(ticks: 4 * barTicks, bpm: bpm), duration: 2)
        let other = AudioClip(assetID: spare.id, start: 6 * barTicks, offset: 0, duration: 2)
        let first = TakeRef(assetID: old.id, offset: AudioTrackEditing.seconds(ticks: 2 * barTicks, bpm: bpm), number: 1)
        let second = TakeRef(assetID: punch.id, offset: 1, number: 2)
        project.audioTracks![0].clips = [left, right, other]
        project.audioTracks![0].takeGroups = [TakeGroup(start: 2 * barTicks, length: 2 * barTicks, takes: [first, second],
                                                        comp: [CompSegment(start: 2 * barTicks, end: 4 * barTicks, take: second.id)])]
        project.voiceTakes = [VoiceTakeData(assetID: old.id, analysisVersion: 1, notes: [SungNote(onset: 1, duration: 1, pitch: 60, confidence: 0.9)])]
        AudioTrackEditing.normalize(&project)
        try project.validate()
        AudioTrackEditing.delete(left.id, from: &project)
        AudioTrackEditing.delete(right.id, from: &project)
        #expect(project.audioAssets?.map(\.id) == [old.id, punch.id, spare.id], "take 1 of the group still plays the old recording")
        #expect(project.voiceTakes?.map(\.assetID) == [old.id])
        try project.validate()
        AudioTrackEditing.delete(other.id, from: &project)
        #expect(project.audioAssets?.map(\.id) == [old.id, punch.id], "a recording nothing plays leaves")
        try project.validate()
    }
}
