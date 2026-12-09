import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 60 · Audio track 2.0 in the domain (architect A1.1, A1.2, A1.5, B2 `AudioTrack2Tests`): the raised
/// limits, stereo and long Int24 takes, budgets, loop takes, punch as a comp, the comp flatten, one
/// undo per gesture, doubles, vocal spans, the kernel submit, stems, the trash, merge and DAWproject.
struct AudioTrack2Tests {
    static func song(bpm: Double = 120, bars: Int = 8) throws -> Project {
        try ProjectTemplates.make(name: "Sixty", bpm: bpm, root: 2, minor: true, bars: bars, template: .empty)
    }

    /// A 54 take (mono Float32 CAF) of `seconds`, its record and its samples.
    static func take(seconds: Double = 4, rate: Double = 48_000, frequency: Double = 220) throws -> (record: AudioAssetRecord, samples: [Float]) {
        let samples = (0..<Int(seconds * rate)).map { Float(sin(Double($0) / rate * 2 * .pi * frequency) * 0.3) }
        let data = AudioTakeReader.caf(samples, rate: rate)
        return (AudioAssetRecord(sha256: try AssetIntegrity.sha256(data), byteCount: data.count, sampleRate: rate, duration: Double(samples.count) / rate), samples)
    }

    /// A build-60 take record (not backed by a file): Int24, `channels`, `seconds` long.
    static func record60(seconds: Double, channels: Int = 1, id: UUID = UUID()) -> AudioAssetRecord {
        var record = AudioAssetRecord(id: id, sha256: String(repeating: "a", count: 64), byteCount: Int(TakeSpace.bytes(seconds: seconds, channels: channels, sampleRate: 48_000)),
                                      sampleRate: 48_000, duration: seconds)
        record.channels = channels; record.encoding = .pcm24
        return record
    }

    /// A CAF LPCM Int24 little-endian file (1 or 2 interleaved channels).
    static func int24CAF(_ frames: [[Float]], rate: Double) -> Data {
        let channels = frames.count, count = frames.first?.count ?? 0
        var data = Data("caff".utf8); data += [0, 1, 0, 0]
        func be64(_ v: UInt64) -> [UInt8] { (0..<8).map { UInt8((v >> (56 - 8 * UInt64($0))) & 0xFF) } }
        func be32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (24 - 8 * UInt32($0))) & 0xFF) } }
        data += Array("desc".utf8) + be64(32) + be64(rate.bitPattern) + Array("lpcm".utf8) + be32(2) + be32(UInt32(3 * channels)) + be32(1) + be32(UInt32(channels)) + be32(24)
        data += Array("data".utf8) + be64(UInt64(4 + count * channels * 3)) + [0, 0, 0, 0]
        for frame in 0..<count {
            for channel in 0..<channels {
                let value = Int32((max(-1, min(1, Double(frames[channel][frame]))) * 8_388_607).rounded())
                let raw = UInt32(bitPattern: value)
                data += [UInt8(raw & 0xFF), UInt8(raw >> 8 & 0xFF), UInt8(raw >> 16 & 0xFF)]
            }
        }
        return data
    }

    // MARK: Limits, takes, budgets

    @Test func eightTracksNinetySixRecordingsAndTheClipLimitOfSchema17() throws {
        var project = try Self.song()
        var tracks: [UUID] = []
        for index in 0..<8 {
            tracks.append(try AudioTrackEditing.addTrack(named: "T\(index)", to: &project))
            #expect(project.schemaVersion == (index < 4 ? 16 : 17), "a fifth track makes the song schema 17")
            try project.validate()
        }
        #expect(throws: AudioTrackError.tooManyTracks) { try AudioTrackEditing.addTrack(named: "Ninth", to: &project) }
        #expect(try ProjectDocument.decode(JSONEncoder().encode(project)) == project)
        // Down to four: 16 again.
        for id in tracks.suffix(4) { AudioTrackEditing.removeTrack(id, from: &project) }
        #expect(project.schemaVersion == 16)
        // 96 recordings: the 25th makes the song 17; the 97th is refused.
        let (record, _) = try Self.take(seconds: 1)
        for index in 0..<96 {
            var copy = record; copy.id = UUID()
            _ = try AudioTrackEditing.place(copy, on: tracks[index % 4], at: (index % 8) * barTicks, latency: 0, in: &project)
            if index == 23 { #expect(project.schemaVersion == 16) }
            if index == 24 { #expect(project.schemaVersion == 17) }
        }
        try project.validate()
        var extra = record; extra.id = UUID()
        #expect(throws: AudioTrackError.tooManyTakes) { try AudioTrackEditing.place(extra, on: tracks[0], at: 0, latency: 0, in: &project) }
        // 128 clips on a track: past 64 the song is 17; the 129th is refused.
        var clips = try Self.song()
        let track = try AudioTrackEditing.addTrack(named: "Clips", to: &clips)
        let first = try AudioTrackEditing.place(record, on: track, at: 0, latency: 0, in: &clips)
        for index in 1..<128 {
            _ = try AudioTrackEditing.duplicate(first, by: index * 60, in: &clips)
            #expect(clips.schemaVersion == (index < 64 ? 16 : 17))
        }
        try clips.validate()
        #expect(throws: AudioTrackError.tooManyClips) { try AudioTrackEditing.duplicate(first, by: 1, in: &clips) }
        AudioTrackEditing.delete(clips.audioTracks![0].clips.last!.id, from: &clips)
        #expect(clips.audioTracks![0].clips.count == 127 && clips.schemaVersion == 17)
        // The limits the messages name.
        #expect(AudioTrackEditing.maximumTracks == 8 && AudioTrackEditing.maximumTakes == 96 && AudioTrackEditing.maximumClips == 128)
        #expect(AudioTrackError.tooManyTracks.errorDescription?.contains("8") == true && AudioTrackError.tooManyTakes.errorDescription?.contains("96") == true)
    }

    @Test func stereoTenMinuteInt24TakesValidateAndStreamTheirDigest() async throws {
        // The record: 600 s stereo Int24 is ≈ 173 MB, under 180 MB.
        let long = Self.record60(seconds: 600, channels: 2)
        try long.validate()
        #expect(long.byteCount < AudioAssetRecord.audio2MaximumBytes && long.isAudio2)
        var mono = long; mono.channels = 1
        try mono.validate()
        // A real file: header and streamed digest, never read whole.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("take60-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let frames = 96_000
        let left = (0..<frames).map { Float(sin(Double($0) / 48_000 * 2 * .pi * 330) * 0.4) }, right = left.map { -$0 * 0.5 }
        let data = Self.int24CAF([left, right], rate: 48_000)
        let url = folder.appendingPathComponent("take.caf")
        try data.write(to: url)
        var record = AudioAssetRecord(sha256: try AssetIntegrity.sha256(fileAt: url), byteCount: data.count, sampleRate: 48_000, duration: 2)
        record.channels = 2; record.encoding = .pcm24
        #expect(record.sha256 == (try AssetIntegrity.sha256(data)), "the streamed digest equals the one-shot digest")
        try AssetIntegrity.validateFile(url, record: record)
        // Wrong channels, rate, format, length or a flipped byte: refused.
        var wrong = record; wrong.channels = 1
        #expect(throws: (any Error).self) { try AssetIntegrity.validateFile(url, record: wrong) }
        wrong = record; wrong.encoding = .float32
        #expect(throws: (any Error).self) { try AssetIntegrity.validateFile(url, record: wrong) }
        wrong = record; wrong.duration = 3
        #expect(throws: (any Error).self) { try AssetIntegrity.validateFile(url, record: wrong) }
        var damaged = data; damaged[damaged.count - 10] ^= 0xFF
        try damaged.write(to: url)
        #expect(throws: (any Error).self) { try AssetIntegrity.validateFile(url, record: record) }
        // A 54 take keeps its exact in-memory check through the same entry point.
        let (old, samples) = try Self.take(seconds: 1)
        let oldURL = folder.appendingPathComponent("old.caf")
        try AudioTakeReader.caf(samples, rate: 48_000).write(to: oldURL)
        try AssetIntegrity.validateFile(oldURL, record: old)
        // The store: a v2 take is written from a file, checked by streaming, copied with the song.
        try data.write(to: url)
        var project = try Self.song()
        let trackID = try AudioTrackEditing.addTrack(named: "Stereo", kind: .instrument, input: .stereo, to: &project)
        _ = try AudioTrackEditing.place(record, on: trackID, at: 0, latency: 0, in: &project)
        try project.validate()
        let store = ProjectStore(root: folder.appendingPathComponent("Projects"))
        try await store.writeAsset(from: url, record: record, projectID: project.id)
        let stored = try await store.assetURL(record, projectID: project.id)
        try await store.save(project)
        let copy = try await store.duplicate(project)
        let copied = try await store.assetURL(record, projectID: copy.id)
        #expect(stored.lastPathComponent == record.id.uuidString + ".caf" && FileManager.default.fileExists(atPath: copied.path))
        // Files nothing refers to go; the song's stay.
        let orphan = folder.appendingPathComponent("Projects/\(project.id.uuidString).grilla/Assets/\(UUID().uuidString).caf")
        try data.write(to: orphan)
        let unused = await store.unusedAssetFiles(project)
        #expect(unused.map(\.lastPathComponent) == [orphan.lastPathComponent])
        #expect(await store.removeUnusedAssetFiles(project) == Int64(data.count))
        #expect(FileManager.default.fileExists(atPath: stored.path) && !FileManager.default.fileExists(atPath: orphan.path))
    }

    @Test func budgetsOfASchema17Song() throws {
        var project = try Self.song()
        let track = try AudioTrackEditing.addTrack(named: "Long", kind: .vocal, to: &project)
        // Twenty 10-minute stereo takes: about 3.46 GB, under the 3.5 GB ceiling.
        for _ in 0..<20 { _ = try AudioTrackEditing.place(Self.record60(seconds: 600, channels: 2), on: track, at: 0, latency: 0, in: &project) }
        try project.validate()
        var over = project
        _ = try AudioTrackEditing.place(Self.record60(seconds: 600, channels: 2), on: track, at: 0, latency: 0, in: &over)
        #expect(throws: MusicError.self) { try over.validate() }
        // A take is at most 600.25 s and 180 MB.
        var tooLong = Self.record60(seconds: 600, channels: 2); tooLong.duration = 601
        #expect(throws: MusicError.self) { try tooLong.validate() }
        var tooBig = Self.record60(seconds: 600, channels: 2); tooBig.byteCount = 180_000_001
        #expect(throws: MusicError.self) { try tooBig.validate() }
        // Samples keep their own 48 MB in a schema-17 song; a 15/16 song shares 116 MB with its takes.
        let sample = try SampleAsset(kind: .instrument, name: "Pad", bytes: Data(repeating: 1, count: 2_000_000))
        func withSample(_ project: Project) -> Project {
            var copy = project
            let melody = copy.tracks.firstIndex { $0.role != .drums && $0.role != .bass } ?? 0
            copy.tracks[melody].instrumentSample = sample
            return copy
        }
        try withSample(project).validate()
        var classic = try Self.song()
        let old = try AudioTrackEditing.addTrack(named: "Old", to: &classic)
        for _ in 0..<4 {
            var take = AudioAssetRecord(sha256: String(repeating: "b", count: 64), byteCount: 29_000_000, sampleRate: 48_000, duration: 100)
            take.id = UUID()
            _ = try AudioTrackEditing.place(take, on: old, at: 0, latency: 0, in: &classic)
        }
        #expect(classic.schemaVersion == 16)
        try classic.validate()
        #expect(throws: (any Error).self) { try withSample(classic).validate() }
    }

    @Test func freeSpaceBeforeArming() {
        // Ten minutes of stereo at 48 kHz ≈ 173 MB; recording needs it plus 500 MB.
        let bytes = TakeSpace.bytes(seconds: 600, channels: 2, sampleRate: 48_000)
        #expect(abs(Double(bytes) - 172_800_000) < 10_000)
        #expect(TakeSpace.canRecord(seconds: 600, channels: 2, sampleRate: 48_000, freeBytes: 700_000_000))
        #expect(!TakeSpace.canRecord(seconds: 600, channels: 2, sampleRate: 48_000, freeBytes: 650_000_000))
        #expect(TakeSpace.canRecord(seconds: 600, channels: 1, sampleRate: 48_000, freeBytes: 650_000_000))
        let seconds = TakeSpace.recordableSeconds(freeBytes: 1_000_000_000, channels: 2, sampleRate: 48_000)
        #expect(abs(seconds - 1_736) < 2)
        #expect(TakeSpace.recordableSeconds(freeBytes: 100_000_000, channels: 1, sampleRate: 48_000) == 0)
        #expect(TakeSpace.freeBytes(at: FileManager.default.temporaryDirectory) > 0)
    }

    // MARK: Loop takes and punch

    @Test func loopTakesSplitAtCyclesPlusLatency() throws {
        // Bars 3–4 loop at 120 BPM (2 bars = 4 s); the recording began a bar early (2 s) with 12 ms
        // of input latency and ran 3.4 cycles: three full passes, the last 0.4 dropped (< half).
        let loop = 2 * barTicks..<4 * barTicks
        let passes = TakeSplitter.passes(duration: 0.012 + 2 + 4 * 3.4, loop: loop, recordStart: barTicks, latency: 0.012, bpm: 120)
        #expect(passes.count == 3)
        for (k, pass) in passes.enumerated() { #expect(abs(pass.offset - (0.012 + 2 + 4 * Double(k))) < 1e-9 && abs(pass.covered - 4) < 1e-9) }
        // 3.6 cycles keeps the fourth pass (more than half).
        #expect(TakeSplitter.passes(duration: 0.012 + 2 + 4 * 3.6, loop: loop, recordStart: barTicks, latency: 0.012, bpm: 120).count == 4)
        // Started inside the loop, a quarter through: the partial first pass covers 3 s (kept) with a
        // negative offset (it begins after the loop's start).
        let inside = TakeSplitter.passes(duration: 0.01 + 3 + 4, loop: loop, recordStart: 2 * barTicks + ppq * 2, latency: 0.01, bpm: 120)
        #expect(inside.count == 2 && abs(inside[0].offset - (0.01 - 1)) < 1e-9 && abs(inside[0].covered - 3) < 1e-9)
        // Into the song: one group, takes 1–3, the newest pass chosen everywhere; a second loop
        // recording adds takes 4–6 to the same group.
        var project = try Self.song()
        let track = try AudioTrackEditing.addTrack(named: "Loop", kind: .vocal, to: &project)
        let file = Self.record60(seconds: 0.012 + 2 + 4 * 3.4)
        let groupID = try AudioComp.addLoopRecording(file, on: track, loop: loop, recordStart: barTicks, latency: 0.012, in: &project)
        var group = try #require(project.audioTracks?[0].takeGroups?.first)
        #expect(group.id == groupID && group.start == loop.lowerBound && group.length == loop.count && group.takes.map(\.number) == [1, 2, 3])
        #expect(group.comp == [CompSegment(start: loop.lowerBound, end: loop.upperBound, take: group.takes[2].id)] && project.schemaVersion == 17)
        let again = Self.record60(seconds: 0.012 + 2 + 4 * 3.2)
        #expect(try AudioComp.addLoopRecording(again, on: track, loop: loop, recordStart: barTicks, latency: 0.012, in: &project) == groupID)
        group = try #require(project.audioTracks?[0].takeGroups?.first)
        #expect(group.takes.map(\.number) == [1, 2, 3, 4, 5, 6] && project.audioAssets?.count == 2)
        try project.validate()
    }

    @Test func punchInIsACompOfTheOldClipAndThePass() throws {
        var project = try Self.song()
        let track = try AudioTrackEditing.addTrack(named: "Voice", to: &project)
        let (old, _) = try Self.take(seconds: 8)
        let clip = try AudioTrackEditing.place(old, on: track, at: 0, latency: 0.02, in: &project)
        try AudioTrackEditing.setGain(clip, to: -2, in: &project)
        // Punch bars 2–3 (2 s … 4 s), the pass recorded from bar 1 with 15 ms latency.
        let punch = barTicks..<2 * barTicks
        let pass = Self.record60(seconds: 6)
        let groupID = try AudioComp.punchIn(pass, on: track, punch: punch, recordStart: 0, latency: 0.015, in: &project)
        let audio = try #require(project.audioTracks?.first)
        let group = try #require(audio.takeGroups?.first)
        #expect(audio.clips.isEmpty && group.id == groupID && group.start == 0 && group.length == AudioTrackEditing.ticks(seconds: 8 - 0.02, bpm: 120))
        #expect(group.takes.count == 2 && group.takes[0].assetID == old.id && abs(group.takes[0].offset - 0.02) < 1e-12 && group.takes[0].gain == -2)
        #expect(group.takes[1].assetID == pass.id && abs(group.takes[1].offset - 0.015) < 1e-12)
        #expect(group.comp == [CompSegment(start: 0, end: barTicks, take: group.takes[0].id), CompSegment(start: barTicks, end: 2 * barTicks, take: group.takes[1].id),
                               CompSegment(start: 2 * barTicks, end: group.end, take: group.takes[0].id)])
        #expect(project.schemaVersion == 17 && project.audioAssets?.count == 2)
        try project.validate()
        // Three clips: seams 10 ms equal-power, each side 5 ms past the boundary.
        let clips = AudioTrackEditing.kernelClips(project)
        let half = 0.005 * 120 / 60 * Double(ppq)
        #expect(clips.count == 3)
        #expect(clips[0].startTick == 0 && abs(clips[0].endTick - (Double(barTicks) + half)) < 1e-9 && clips[0].fadeIn == 0 && abs(clips[0].fadeOut - 0.01) < 1e-12)
        #expect(abs(clips[1].startTick - (Double(barTicks) - half)) < 1e-9 && abs(clips[1].endTick - (Double(2 * barTicks) + half)) < 1e-9)
        #expect(abs(clips[1].fadeIn - 0.01) < 1e-12 && abs(clips[1].fadeOut - 0.01) < 1e-12 && clips.allSatisfy(\.equalPower))
        // The pass is read where it was heard: 2 s − 5 ms into the song, plus the latency.
        #expect(abs(clips[1].offset - (0.015 + 2 - 0.005)) < 1e-9 && abs(clips[2].offset - (0.02 + 4 - 0.005)) < 1e-9 && clips[0].gain == -2)
        // A second punch over the comp joins the group as take 3.
        _ = try AudioComp.punchIn(Self.record60(seconds: 6), on: track, punch: 3 * barTicks..<4 * barTicks, recordStart: 2 * barTicks, latency: 0.015, in: &project)
        let grown = try #require(project.audioTracks?.first?.takeGroups?.first)
        #expect(grown.takes.map(\.number) == [1, 2, 3] && grown.comp.contains { $0.start == 3 * barTicks && $0.take == grown.takes[2].id })
        #expect(abs(grown.takes[2].offset - (0.015 - 4)) < 1e-9, "the pass began after the group's start")
        // Punching into an empty track makes a group of the punch alone.
        var empty = try Self.song()
        let blank = try AudioTrackEditing.addTrack(named: "Blank", to: &empty)
        _ = try AudioComp.punchIn(Self.record60(seconds: 4), on: blank, punch: punch, recordStart: 0, latency: 0, in: &empty)
        #expect(empty.audioTracks?[0].takeGroups?.first?.range == punch)
    }

    // MARK: The flatten

    /// A song with one group of two takes (A at 0.5 s into its file, B at 1 s) over bars 1–4.
    static func compSong() throws -> (project: Project, group: UUID, a: UUID, b: UUID, track: UUID) {
        var project = try Self.song()
        let track = try AudioTrackEditing.addTrack(named: "Comp", kind: .vocal, to: &project)
        let fileA = Self.record60(seconds: 12), fileB = Self.record60(seconds: 12)
        project.audioAssets = [fileA, fileB]
        let a = TakeRef(assetID: fileA.id, offset: 0.5, number: 1), b = TakeRef(assetID: fileB.id, offset: 1, number: 2)
        let group = TakeGroup(start: 0, length: 4 * barTicks, takes: [a, b], comp: [CompSegment(start: 0, end: 4 * barTicks, take: a.id)])
        project.audioTracks![0].takeGroups = [group]
        AudioTrackEditing.normalize(&project)
        try project.validate()
        return (project, group.id, a.id, b.id, track)
    }

    @Test func theCompFlattensWithEqualPowerSeamsAndTheRightOffsets() throws {
        var (project, groupID, a, b, _) = try Self.compSong()
        try AudioComp.choose(take: b, in: barTicks..<2 * barTicks + 480, group: groupID, in: &project)
        let group = try #require(project.audioTracks?[0].takeGroups?.first)
        #expect(group.comp.map(\.range) == [0..<barTicks, barTicks..<2 * barTicks + 480, 2 * barTicks + 480..<4 * barTicks])
        #expect(group.comp.map(\.take) == [a, b, a])
        let clips = AudioTrackEditing.kernelClips(project)
        let half = 0.005 * 120 / 60 * Double(ppq)
        let seconds = { (ticks: Double) in ticks / Double(ppq) * 60 / 120 }
        #expect(clips.count == 3)
        // Take B starts 5 ms before bar 2 and is read 1 s + (2 s − 5 ms) into its file.
        #expect(abs(clips[1].startTick - (Double(barTicks) - half)) < 1e-9 && abs(clips[1].offset - (1 + seconds(Double(barTicks) - half))) < 1e-12)
        #expect(abs(clips[2].offset - (0.5 + seconds(Double(2 * barTicks + 480) - half))) < 1e-12)
        // Equal power: the two fades add up to constant power over the seam.
        for step in 0...10 {
            let t = Double(step) / 10
            let fadeOut = cos(t * .pi / 2), fadeIn = sin(t * .pi / 2)
            #expect(abs(fadeOut * fadeOut + fadeIn * fadeIn - 1) < 1e-12)
        }
        // A range export hears the same clips, cut to the range (the 54 rule for fades at a cut).
        let range = barTicks + 960..<3 * barTicks
        let ranged = AudioTrackEditing.kernelClips(project, range: range)
        let whole = AudioTrackEditing.kernelClips(project)
        #expect(ranged.count == 2)
        #expect(ranged[0].startTick == 0 && ranged[0].fadeIn == 0 && ranged[0].fadeOut == whole[1].fadeOut)
        #expect(abs(ranged[0].offset - (whole[1].offset + seconds(Double(range.lowerBound) - whole[1].startTick))) < 1e-12)
        #expect(abs(ranged[1].startTick - (whole[2].startTick - Double(range.lowerBound))) < 1e-9 && ranged[1].offset == whole[2].offset)
        // Live and export plan the same lanes and clips: the plan is the flatten, deterministic.
        #expect(AudioTrackKernel.plan(project) == AudioTrackKernel.plan(project) && AudioTrackKernel.plan(project).clips == whole)
        #expect(AudioComp.kernelClips(group, lane: 0, project: project) == whole)
        // A 25 ms crossfade, a muted take (silence where chosen) and a gap.
        try AudioComp.setCrossfade(25, group: groupID, in: &project)
        #expect(abs(AudioTrackEditing.kernelClips(project)[0].fadeOut - 0.025) < 1e-12)
        try AudioComp.setMuted(true, take: b, group: groupID, in: &project)
        let muted = AudioTrackEditing.kernelClips(project)
        #expect(muted.count == 2 && muted.allSatisfy { $0.assetID == project.audioAssets![0].id } && muted[0].fadeOut == 0.025)
        // A take that starts after the group (negative offset) is trimmed to its file.
        var late = project
        late.audioTracks![0].takeGroups![0].takes[0].offset = -1
        late.audioTracks![0].takeGroups![0].takes[1].muted = nil
        try late.validate()
        let trimmed = AudioTrackEditing.kernelClips(late)
        #expect(abs(trimmed[0].startTick - 1 * 120 / 60 * Double(ppq)) < 1e-9 && trimmed[0].offset == 0)
    }

    @Test func eachGestureIsOneUndo() throws {
        var (project, groupID, a, b, track) = try Self.compSong()
        var history = History()
        let gestures: [(String, (inout Project) throws -> Void)] = [
            ("choose", { try AudioComp.choose(take: b, in: barTicks..<2 * barTicks, group: groupID, in: &$0) }),
            ("split", { try AudioComp.split(at: 3 * barTicks, group: groupID, in: &$0) }),
            ("heal", { try AudioComp.heal(at: 3 * barTicks, group: groupID, in: &$0) }),
            ("silence", { try AudioComp.choose(take: nil, in: 0..<480, group: groupID, in: &$0) }),
            ("steadiest", { try AudioComp.chooseSteadiest(group: groupID, in: &$0) }),
            ("choose again", { try AudioComp.choose(take: b, in: barTicks..<2 * barTicks, group: groupID, in: &$0) }),
            ("promote", { try AudioComp.promote(take: a, group: groupID, in: &$0) }),
            ("punch", { _ = try AudioComp.punchIn(Self.record60(seconds: 4), on: track, punch: 2 * barTicks..<3 * barTicks, recordStart: barTicks, latency: 0, in: &$0) }),
            ("preset", { try AudioTrackEditing.setPreset(.warm, track: track, in: &$0) }),
            ("double", { try AudioTrackEditing.setDouble(DoubleSettings(mode: .artificial, width: 0.6), track: track, in: &$0) }),
            ("delete unused", { _ = try AudioComp.deleteUnusedTakes(group: groupID, in: &$0) }),
        ]
        // Undo and redo stamp a new revision and time; the music is what must come back.
        func music(_ value: Project) -> Project { var copy = value; copy.revision = 0; copy.modified = Date(timeIntervalSinceReferenceDate: 0); return copy }
        for (name, gesture) in gestures {
            let before = project
            try history.apply(&project) { try gesture(&$0) }
            #expect(music(project) != music(before), "\(name) changes the song")
            var undone = project
            history.undo(&undone)
            #expect(music(undone) == music(before), "\(name) is one undo")
            history.redo(&undone)
            #expect(music(undone) == music(project))
            project = undone
        }
        // Splits and heals keep the takes; a failing gesture changes nothing.
        let before = project
        #expect(throws: (any Error).self) { try history.apply(&project) { try AudioComp.choose(take: UUID(), in: 0..<480, group: groupID, in: &$0) } }
        #expect(project == before)
        #expect(throws: (any Error).self) { try AudioComp.split(at: 99 * barTicks, group: groupID, in: &project) }
    }

    @Test func theSteadiestPhrasesAndDeletingUnusedTakes() throws {
        var (project, groupID, a, b, _) = try Self.compSong()
        let fileA = project.audioAssets![0].id, fileB = project.audioAssets![1].id
        // Two phrases (bars 1–2 and 3–4, a rest between); A sings the first in tune, B the second.
        func notes(_ offset: Double, firstCents: Double, secondCents: Double) -> [SungNote] {
            [SungNote(onset: offset + 0.1, duration: 1.85, pitch: 62 + firstCents / 100, confidence: 0.9),
             SungNote(onset: offset + 2.0, duration: 1.6, pitch: 64 + firstCents / 100, confidence: 0.9),
             SungNote(onset: offset + 4.3, duration: 1.65, pitch: 65 + secondCents / 100, confidence: 0.9),
             SungNote(onset: offset + 6.0, duration: 1.8, pitch: 67 + secondCents / 100, confidence: 0.9)]
        }
        project.voiceTakes = [VoiceTakeData(assetID: fileA, analysisVersion: 1, notes: notes(0.5, firstCents: 3, secondCents: 30)),
                              VoiceTakeData(assetID: fileB, analysisVersion: 1, notes: notes(1, firstCents: 25, secondCents: -4))]
        try project.validate()
        let group = try #require(project.audioTracks?[0].takeGroups?.first)
        let phrases = AudioComp.phrases(group, in: project)
        #expect(phrases.count == 2 && phrases[0].lowerBound == 0 && phrases[1].upperBound == group.end)
        #expect(phrases[0].upperBound > AudioTrackEditing.ticks(seconds: 3.6, bpm: 120) && phrases[0].upperBound < AudioTrackEditing.ticks(seconds: 4.3, bpm: 120))
        let steadiest = AudioComp.steadiestComp(group, in: project)
        #expect(steadiest.map(\.take) == [a, b])
        try AudioComp.chooseSteadiest(group: groupID, in: &project)
        #expect(project.audioTracks![0].takeGroups![0].comp == steadiest)
        // Promote A: B is unused and its file (with its sung notes) can go.
        try AudioComp.promote(take: a, group: groupID, in: &project)
        let cleanup = try AudioComp.unusedTakeCleanup(group: groupID, in: project)
        #expect(cleanup.takes == 1 && cleanup.bytes == project.audioAssets![1].byteCount)
        #expect(try AudioComp.deleteUnusedTakes(group: groupID, in: &project) == 1)
        #expect(project.audioAssets?.map(\.id) == [fileA] && project.voiceTakes?.map(\.assetID) == [fileA])
        try project.validate()
    }

    // MARK: Doubles and vocal spans

    @Test func doublesPlayCopiesThroughTheADTOrTheSecondTake() throws {
        var (project, groupID, a, b, track) = try Self.compSong()
        try AudioComp.choose(take: b, in: 2 * barTicks..<4 * barTicks, group: groupID, in: &project)
        try AudioTrackEditing.setDouble(DoubleSettings(mode: .artificial, cents: 12, delayMs: 20, width: 0.6, gainDB: -4), track: track, in: &project)
        // Integration: the copies are group H's `VocalExtras.clips` (design §3.4 "copies left and
        // right"): the lead stays in the centre, each sung span plays twice through the ADT at ±width.
        var clips = AudioTrackEditing.kernelClips(project)
        #expect(clips.count == 6)
        let dry = clips.filter { $0.adtCents == 0 }, wet = clips.filter { $0.adtCents != 0 }
        #expect(dry.count == 2 && wet.count == 4 && dry.allSatisfy { $0.pan == 0 })
        #expect(Set(wet.map(\.pan)) == [-0.6, 0.6] && wet.allSatisfy { $0.adtCents == 12 && $0.gain == -4 && $0.seed != 0 } && Set(wet.map(\.seed)).count == 4)
        #expect(wet.filter { $0.pan < 0 }.allSatisfy { $0.adtDelayMs == 20 } && wet.filter { $0.pan > 0 }.allSatisfy { $0.adtDelayMs == 16 })
        let firstPhrase = wet.filter { $0.startTick == 0 }
        #expect(firstPhrase.count == 2 && firstPhrase.allSatisfy { $0.offset == 0.5 && $0.assetID == project.audioAssets![0].id })
        // The seed is the copy's identity: a range export hears the same wander.
        let ranged = AudioTrackEditing.kernelClips(project, range: barTicks..<4 * barTicks).filter { $0.adtCents != 0 }
        #expect(Set(ranged.map(\.seed)) == Set(wet.map(\.seed)))
        #expect(AudioTrackKernel.plan(project).lanes[0].strip.stereo, "a double makes the lane stereo")
        // Real: take A plays on the right where the comp plays another take (bars 3–4, take B).
        try AudioTrackEditing.setDouble(DoubleSettings(mode: .real, take: a, width: 0.5), track: track, in: &project)
        try project.validate()
        clips = AudioTrackEditing.kernelClips(project)
        let copies = clips.filter { $0.pan == 0.5 }
        #expect(copies.count == 1 && copies[0].assetID == project.audioAssets![0].id && copies[0].startTick == Double(2 * barTicks) && copies[0].endTick == Double(4 * barTicks))
        #expect(clips.filter { $0.pan == 0 }.count == 2, "the lead stays in the centre")
        // A real double must name one of the track's takes.
        project.audioTracks![0].double = DoubleSettings(mode: .real, take: UUID())
        #expect(throws: MusicError.self) { try project.validate() }
    }

    @Test func vocalSpansFromSungNotesClipsAndVocalMelodies() throws {
        var (project, _, _, _, _) = try Self.compSong()
        let fileA = project.audioAssets![0].id
        // Analysed: the sung notes (in take time, 0.5 s into the file at bar 1).
        project.voiceTakes = [VoiceTakeData(assetID: fileA, analysisVersion: 1, notes: [SungNote(onset: 1.5, duration: 1, pitch: 62, confidence: 0.9),
                                                                                       SungNote(onset: 2.4, duration: 0.6, pitch: 64, confidence: 0.9)])]
        var spans = AudioTrackEditing.vocalSpans(project)
        #expect(spans == [1_920..<4_800], "1 s … 2.5 s of the song, the two notes joined")
        // Not analysed: the whole comp.
        project.voiceTakes = nil
        spans = AudioTrackEditing.vocalSpans(project)
        #expect(spans == [0..<4 * barTicks])
        // An instrument track or a muted vocal sings nothing; a melody named "Vocal" does.
        project.audioTracks![0].mute = true
        #expect(AudioTrackEditing.vocalSpans(project).isEmpty)
        try project.addMelody(name: "Lead vocal")
        let melody = project.tracks.count - 1
        let pattern = try #require(project.patterns.firstIndex { $0.id == project.tracks[melody].clips[0].patternID })
        project.patterns[pattern].notes = [NoteEvent(tick: 480, duration: 480, pitch: 62, velocity: 90), NoteEvent(tick: 960, duration: 240, pitch: 64, velocity: 90)]
        let clipStart = project.tracks[melody].clips[0].start
        #expect(AudioTrackEditing.vocalSpans(project) == [clipStart + 480..<clipStart + 1_200])
        project.tracks[melody].name = "Pads"
        #expect(AudioTrackEditing.vocalSpans(project).isEmpty)
        // Classic songs have none.
        #expect(AudioTrackEditing.vocalSpans(try GoldenSongs.handpan()).isEmpty)
    }

    // MARK: The kernel submit

    @Test func anAllZeroLayoutThroughSubmit2RendersThe54Bytes() throws {
        let project = try Golden59.audio()
        let takes = try Golden59.takes()
        func render(_ submit: (OpaquePointer) -> Bool) throws -> [Float] {
            let kernel = try #require(lg_create(48_000))
            defer { lg_destroy(kernel) }
            #expect(submit(kernel))
            let notes: [LGNote] = []
            _ = lg_submit_samples_eq(kernel, notes, 0, project.bpm, 0, Int32(4 * barTicks), 0, 1, nil, nil, nil)
            lg_master(kernel, 0); lg_metronome(kernel, 0); lg_seek(kernel, 0); lg_play(kernel, 1)
            var output: [Float] = []
            var left = [Float](repeating: 0, count: 4_096), right = left
            for _ in 0..<30 {
                left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress, r.baseAddress, 4_096) } }
                output += left + right
            }
            return output
        }
        let plan = AudioTrackKernel.plan(project)
        #expect(!plan.usesAudio2 && plan.lanes.allSatisfy { $0.strip.isDry } && plan.clips.allSatisfy { !$0.usesAudio2 })
        let viaSubmit2 = try render { kernel in AudioTrackKernel.submit(project, kernel: kernel, takes: takes, live: false) }
        let via54 = try render { kernel in
            takes.withKernelTakes(Set(plan.clips.map(\.assetID))) { available in
                let clips = plan.clips.map { LGAudioClip(lane: Int32($0.lane), startTick: $0.startTick, endTick: $0.endTick, offsetSeconds: $0.offset,
                                                         gainDB: Float($0.gain), fadeInSeconds: Float($0.fadeIn), fadeOutSeconds: Float($0.fadeOut)) }
                let buffers: [OpaquePointer?] = plan.clips.map { clip in if case .buffer(let b)? = available[clip.assetID] { return b } else { return nil } }
                let lanes = plan.lanes.map { LGTrackMix(gainDB: $0.gainDB, pan: $0.pan, audible: $0.audible ? 1 : 0) }
                return lg_audio_submit(kernel, clips, buffers, Int32(clips.count), lanes, Int32(lanes.count)) == 1
            }
        }
        #expect(viaSubmit2 == via54 && viaSubmit2.contains { $0 != 0 })
        // An export with nothing to play sends the empty layout.
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        #expect(AudioTrackKernel.submit(Project.demo(), kernel: kernel, takes: AudioTakeLibrary(), live: false))
        // Every clip needs its take; the streamed kind is a file handle.
        let missing = AudioTrackKernel.Plan(clips: plan.clips, lanes: plan.lanes)
        #expect(!AudioTrackKernel.submit(missing, kernel: kernel, takes: [:]))
    }

    @Test func filesStreamForBuild60Takes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("files60-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let samples = (0..<48_000).map { Float(sin(Double($0) / 48_000 * 2 * .pi * 440) * 0.25) }
        let url = folder.appendingPathComponent("take.caf")
        try Self.int24CAF([samples], rate: 48_000).write(to: url)
        let id = UUID(), memoryID = UUID()
        var memory = AudioTakeLibrary()
        memory.insert(memoryID, samples: samples, rate: 48_000)
        let source = AudioTakeFiles(files: [id: url, UUID(): folder.appendingPathComponent("missing.caf")], memory: memory)
        source.withKernelTakes([id, memoryID, UUID()]) { takes in
            #expect(takes.count == 2)
            if case .file? = takes[id] {} else { Issue.record("a build-60 take opens as a file") }
            if case .buffer? = takes[memoryID] {} else { Issue.record("a 54 take stays in memory") }
        }
    }

    // MARK: Stems, trash, merge, DAWproject

    @Test func stemsCarryTheirChainAndOldManifestsDoNot() throws {
        var project = try Golden59.audio()
        #expect(StemExporter.chainInfo(project.audioTracks![0], index: 0, in: project).isEmpty, "a 54 track adds no manifest key")
        try AudioTrackEditing.setPreset(.radio, track: project.audioTracks![0].id, in: &project)
        try AudioTrackEditing.setKind(.vocal, track: project.audioTracks![0].id, in: &project)
        try AudioTrackEditing.setTune(LiveTuneSettings(enabled: true, scale: .chordTones), track: project.audioTracks![0].id, in: &project)
        let info = StemExporter.chainInfo(project.audioTracks![0], index: 0, in: project)
        #expect(info["chain"] as? String == "radio" && info["roomSend"] as? Double == 0.05 && info["delaySend"] as? Double == 0)
        #expect(info["liveTune"] as? String == "chordTones" && info["kind"] as? String == "vocal" && info["chainEdited"] == nil)
        // A stem is the lane alone with its strip: the plan isolates it and keeps the chain.
        let plan = AudioTrackKernel.plan(project, isolated: project.audioTracks![0].id)
        #expect(plan.lanes[0].audible && !plan.lanes[1].audible && plan.lanes[0].strip.compRatio == 8)
    }

    @Test func theTrashKeepsAnAudioTrackWithEverythingItPlays() throws {
        var (project, _, _, b, track) = try Self.compSong()
        try AudioTrackEditing.setPreset(.pop, track: track, in: &project)
        try AudioTrackEditing.setDouble(DoubleSettings(mode: .real, take: b), track: track, in: &project)
        project.voiceTakes = [VoiceTakeData(assetID: project.audioAssets![0].id, analysisVersion: 1, notes: [SungNote(onset: 1, duration: 1, pitch: 60, confidence: 1)])]
        try project.validate()
        let before = project
        let deleted = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try ProjectTrash.deleteAudioTrack(track, in: &project, now: deleted)
        #expect(project.audioTracks == nil && project.audioAssets == nil && project.voiceTakes == nil)
        #expect(project.schemaVersion == 17, "a trashed audio track keeps the song 17 (an older app cannot read it)")
        try project.validate()
        let item = try #require(ProjectTrash.items(in: project, now: deleted).first)
        #expect(item.kind == .audioTrack && item.audioTrack == before.audioTracks![0] && item.audioAssets?.count == 2 && item.voiceTakes?.count == 1)
        #expect(ProjectTrash.referencedAssets(in: project) == Set(before.audioAssets!.map(\.id)))
        #expect(try ProjectDocument.decode(JSONEncoder().encode(project)) == project)
        try ProjectTrash.restore(item.id, in: &project)
        #expect(project.audioTracks == before.audioTracks && project.audioAssets == before.audioAssets && project.voiceTakes == before.voiceTakes)
        #expect(project.recentlyDeleted == nil && project.schemaVersion == 17)
        try project.validate()
        // When it expires, the song can go back below 17.
        var plain = try Golden59.audio()
        try ProjectTrash.deleteAudioTrack(plain.audioTracks![2].id, in: &plain, now: deleted)
        #expect(plain.schemaVersion == 17)
        #expect(ProjectTrash.purge(&plain, now: deleted.addingTimeInterval(31 * 86_400)) == 1)
        #expect(plain.schemaVersion == 16 && plain.recentlyDeleted == nil)
        try plain.validate()
    }

    @Test func mergeAndDAWprojectPassEveryField() throws {
        let (base, _, _, _, track) = try Self.compSong()
        var mine = base, theirs = base
        try AudioTrackEditing.setTune(LiveTuneSettings(enabled: true), track: track, in: &mine)
        try AudioTrackEditing.setPreset(.warm, track: track, in: &theirs)
        AudioTrackEditing.setMix(track, gain: -9, in: &theirs)
        let merged = try ProjectMerge.merge(base: base, mine: mine, theirs: theirs)
        let audio = try #require(merged.project.audioTracks?.first)
        #expect(audio.tune == mine.audioTracks![0].tune && audio.inserts == VocalChainPreset.warm.chain && audio.gain == -9)
        #expect(audio.takeGroups == base.audioTracks![0].takeGroups && merged.project.schemaVersion == 17)
        // Their comp edits stay theirs (recordings and comps belong to the device that made them).
        var comped = base
        try AudioComp.choose(take: nil, in: 0..<480, group: base.audioTracks![0].takeGroups![0].id, in: &comped)
        let kept = try ProjectMerge.merge(base: base, mine: base, theirs: comped)
        #expect(kept.project.audioTracks == base.audioTracks && kept.report.keptSounds == 1)
        // DAWproject: eight audio tracks each get their stem.
        var eight = try Self.song()
        for index in 0..<8 { _ = try AudioTrackEditing.addTrack(named: "A\(index)", to: &eight) }
        let stems = DAWProject.audioStems(eight)
        #expect(stems.count == 8 && stems.last?.file == String(format: "%02d-audio.wav", eight.tracks.count + 8))
        let xml = DAWProject.projectXML(eight, stems: DAWProject.stems(eight), settings: WAVSettings(), version: "60")
        #expect(xml.components(separatedBy: "-audio.wav\"/>").count - 1 == 8)
    }
}
