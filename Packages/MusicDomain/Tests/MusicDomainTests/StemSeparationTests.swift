import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 61 · Group T (architect B3 `StemSeparationTests`): the segment plan, the budgets by class, the honest time, the
/// space formula, the job state machine, levels and the input normalisation.
struct StemSeparationTests {
    @Test func theSegmentPlan() {
        #expect(StemSeparation.segments(seconds: 180) == 31)
        #expect(StemSeparation.segments(seconds: 7.8) == 1 && StemSeparation.segments(frames: 0) == 0)
        #expect(StemSeparation.segments(frames: Int64(StemSeparation.segmentFrames) + 1) == 2)
        #expect(StemSeparation.outputFrames(frames44k: 441_000) == 480_000 && StemSeparation.outputFrames(frames44k: 0) == 0)
        #expect(StemSeparation.check(seconds: 9.9) == .tooShort && StemSeparation.check(seconds: 10) == .ok)
        #expect(StemSeparation.check(seconds: 600) == .ok && StemSeparation.check(seconds: 600.1) == .tooLong && StemSeparation.check(seconds: .nan) == .tooShort)
    }

    @Test func deviceClassesAndTheirTimes() {
        let gb: UInt64 = 1_073_741_824
        for (identifier, expected) in [("iPhone12,1", StemDeviceClass.slow), ("iPhone12,8", .slow), ("iPhone13,2", .slow), ("iPhone14,5", .standard),
                                       ("iPhone14,7", .standard), ("iPhone15,4", .standard), ("iPhone16,1", .fast), ("iPhone17,3", .fast), ("iPhone18,1", .fast)] {
            #expect(StemDeviceClass.from(identifier: identifier, physicalMemory: 4 * gb) == expected, "\(identifier)")
        }
        #expect(StemDeviceClass.from(identifier: "iPad16,3", physicalMemory: 8 * gb) == .fast)
        #expect(StemDeviceClass.from(identifier: "arm64", physicalMemory: 6 * gb) == .standard)
        #expect(StemDeviceClass.from(identifier: "x86_64", physicalMemory: 3 * gb) == .slow)
        // The design's three ranges for a 3-minute song, scaled by length.
        #expect(StemDeviceClass.slow.estimateMinutes(seconds: 180) == 3...6)
        #expect(StemDeviceClass.standard.estimateMinutes(seconds: 180) == 2...3)
        #expect(StemDeviceClass.fast.estimateMinutes(seconds: 180) == 1...2)
        #expect(StemDeviceClass.slow.estimateMinutes(seconds: 360) == 6...12)
        #expect(StemDeviceClass.fast.estimateMinutes(seconds: 30) == 1...2)
        // Budgets (architect A1.4) and the slow-device notice.
        #expect(StemDeviceClass.slow.footprintBudgetBytes == 350_000_000 && StemDeviceClass.fast.footprintBudgetBytes == 600_000_000)
        #expect(StemBudget.memoryFits(availableBytes: 700_000_000, deviceClass: .slow) && !StemBudget.memoryFits(availableBytes: 699_999_999, deviceClass: .slow))
        #expect(StemBudget.memoryFits(availableBytes: 650_000_000, deviceClass: .slow, smallChunks: true))
        #expect(StemBudget.slowNotice(.slow, physicalMemory: 4 * gb) && StemBudget.slowNotice(.standard, physicalMemory: 3 * gb))
        #expect(!StemBudget.slowNotice(.standard, physicalMemory: 6 * gb))
        #expect(StemDeviceClass.standard.threads(lowPower: false, thermalSerious: false) == 2 && StemDeviceClass.fast.threads(lowPower: true, thermalSerious: false) == 1)
    }

    @Test func theTimeLeftIsMeasuredThenRounded() {
        #expect(StemETA.remainingSeconds(done: 2, total: 31, segmentSeconds: [5, 5]) == nil, "the class range until three are measured")
        #expect(StemETA.remainingSeconds(done: 3, total: 31, segmentSeconds: [10, 10, 10]) == 280)
        #expect(StemETA.remainingSeconds(done: 31, total: 31, segmentSeconds: Array(repeating: 10, count: 31)) == 0)
        #expect(StemETA.rounded(280) == 270 && StemETA.rounded(100) == 90 && StemETA.rounded(61) == 60)
        #expect(StemETA.rounded(45) == 50 && StemETA.rounded(44) == 40 && StemETA.rounded(3) == 10 && StemETA.rounded(0) == 0)
    }

    @Test func theSpaceFormula() {
        let stems = StemSpace.stemsBytes(seconds: 222, layout: .four)
        #expect(stems == 4 * StemSeparation.stemBytes(seconds: 222) && StemSpace.stemsBytes(seconds: 222, layout: .vocalsAndBacking) * 2 == stems)
        #expect(stems > 170_000_000 && stems < 171_000_000, "the design's 170 MB for 3:42")
        let needed = StemSpace.requiredBytes(seconds: 222, layout: .four, modelBytes: 81_000_000)
        #expect(needed == stems + 81_000_000 + 500_000_000 && StemSpace.requiredBytes(seconds: 222, layout: .four, modelBytes: nil) == stems + 500_000_000)
        #expect(StemSpace.fits(seconds: 222, layout: .four, modelBytes: nil, freeBytes: stems + 500_000_000))
        #expect(!StemSpace.fits(seconds: 222, layout: .four, modelBytes: 81_000_000, freeBytes: 400_000_000))
    }

    @Test func theJobStateMachine() throws {
        var machine = StemJobMachine()
        /// Sends `event` and returns whether it applied and the state after it.
        func send(_ event: StemJobMachine.Event) -> (Bool, StemJobState) { let applied = machine.send(event); return (applied, machine.state) }
        #expect(send(.progress(done: 1)) == (false, .queued))
        #expect(send(.start(modelReady: false, total: 31)) == (true, .waitingForModel))
        #expect(send(.modelReady) == (true, .separating(done: 0, total: 31)))
        #expect(send(.progress(done: 12)) == (true, .separating(done: 12, total: 31)) && machine.state.percent == 38)
        #expect(send(.progress(done: 11)).0 == false, "never backwards")
        #expect(send(.finish).0 == false, "not before the last segment")
        #expect(send(.stop) == (true, .stopped(at: 12, total: 31)) && !machine.state.isActive)
        #expect(send(.resume(done: 12, modelReady: true)) == (true, .separating(done: 12, total: 31)) && machine.state.isActive)
        #expect(send(.progress(done: 31)).0 && send(.finish) == (true, .ready) && machine.state.percent == 100)
        #expect(send(.removeStems) == (true, .removed))
        #expect(send(.start(modelReady: true, total: 20)) == (true, .separating(done: 0, total: 20)))
        #expect(send(.fail("memory")) == (true, .failed(reason: "memory")))
        #expect(send(.resume(done: 4, modelReady: true)) == (true, .separating(done: 4, total: 20)))
        #expect(StemJobState.stopped(at: 20, total: 31).percent == 64)
        machine = StemJobMachine(state: .stopped(at: 5, total: 9))
        #expect(send(.resume(done: 10, modelReady: true)).0 == false)
        #expect(send(.resume(done: 5, modelReady: false)) == (true, .waitingForModel))
        #expect(send(.modelReady) == (true, .separating(done: 5, total: 9)))
        for state in [StemJobState.queued, .waitingForModel, .separating(done: 1, total: 2), .ready, .stopped(at: 1, total: 2), .failed(reason: "x"), .removed] {
            let decoded = try JSONDecoder().decode(StemJobState.self, from: JSONEncoder().encode(state))
            #expect(decoded == state)
        }
    }

    @Test func levelsAndTheNormalisation() {
        let sine = (0..<48_000).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / 48_000)) }
        var levels = StemLevels()
        sine.withUnsafeBufferPointer { levels.add($0) }
        #expect(abs(levels.peakDB - -6.02) < 0.05 && abs(levels.rmsDB - -9.03) < 0.05)
        #expect(StemLevels().rmsDB == -120 && StemLevels.decibels(0) == -120)
        var normalizer = StemNormalizer()
        let stereo: [Float] = [1, 3, 2, 2, 3, 1, 0, 4]   // mono 2, 2, 2, 2
        stereo.withUnsafeBufferPointer { normalizer.add(stereo: $0) }
        #expect(normalizer.count == 4 && abs(normalizer.mean - 2) < 1e-12 && normalizer.std == 1e-5, "silence never divides by zero")
        var ramp = StemNormalizer()
        let values: [Float] = [0, 0, 2, 2, 4, 4]          // mono 0, 2, 4: mean 2, unbiased std 2
        values.withUnsafeBufferPointer { ramp.add(stereo: $0) }
        #expect(abs(ramp.mean - 2) < 1e-12 && abs(ramp.std - 2) < 1e-12)
    }

    @Test func failuresNameTheirCards() {
        #expect(StemSeparationFailure.protected.identifier == "stems.error.protected" && StemSeparationFailure.short.identifier == "stems.error.short")
        #expect(StemSeparationFailure.space.identifier == "stems.error.space" && StemSeparationFailure.memory.identifier == "stems.error.memory")
        #expect(StemSeparationFailure.noAudio.identifier == "stems.error.no-audio")
    }
}

/// 61 · Group T: the runner with the fixture engine (the C++ port is group S's): files, layouts, levels, a stop and
/// a resume that write the same bytes, a failure kept as a checkpoint, and an engine that is not there.
struct StemRunnerTests {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lg-stems-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// A 2 s stereo source: a 440 Hz sine on the left, 660 Hz on the right.
    static func source(seconds: Double = 2) -> MemoryStemSource {
        let frames = Int(seconds * 44_100)
        var samples = [Float](repeating: 0, count: frames * 2)
        for index in 0..<frames {
            let time = Double(index) / 44_100
            samples[index * 2] = Float(0.5 * sin(2 * Double.pi * 440 * time))
            samples[index * 2 + 1] = Float(0.5 * sin(2 * Double.pi * 660 * time))
        }
        return MemoryStemSource(interleaved: samples)
    }
    static func record(layout: StemLayout = .four, seconds: Double = 2) -> StemSetRecord {
        StemSetRecord(sourceSha256: String(repeating: "cd", count: 32), title: "Fixture", sourceExtension: "wav", sourceBytes: 1_000,
                      sourceDuration: seconds, range: StemRange(start: 0, end: seconds), layout: layout)
    }
    static func run(_ runner: StemRunner, stopAfter: Int? = nil) throws -> StemRunOutcome {
        var seen = 0
        return try runner.run(progress: { update in if update.phase == .separating { seen = update.done } },
                              shouldStop: { stopAfter.map { seen >= $0 } ?? false })
    }
    static let factory = FixtureStemEngineFactory(segmentFrames: 8_000)

    @Test func aRunWritesEveryStemOfTheLayout() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let record = Self.record()
        let runner = StemRunner(record: record, folder: folder, source: Self.source(), factory: Self.factory)
        var phases: [StemRunProgress.Phase] = []
        var last = StemRunProgress(phase: .reading, done: 0, total: 0, segmentSeconds: [])
        let outcome = try runner.run(progress: { update in phases.append(update.phase); last = update }, shouldStop: { false })
        guard case .finished(let files) = outcome else { Issue.record("not finished"); return }
        #expect(files.map(\.kind) == StemKind.laneOrder && phases.first == .reading && phases.last == .saving)
        #expect(last.done == last.total && last.total == FixtureStemEngine(frames44k: 88_200, segmentFrames: 8_000).segmentCount)
        for file in files {
            #expect(file.frames == StemSeparation.outputFrames(frames44k: 88_200) && file.frames == 96_000)
            #expect(file.bytes == Int64(StemCAFWriter.headerBytes) + file.frames * 4 && file.sha256.count == 64)
            let url = folder.appendingPathComponent(file.file)
            var info = LGTakeInfo()
            #expect(lg_take_check(url.path, &info) == 1 && info.rate == 48_000 && info.channels == 2 && info.bits == 16 && info.frames == file.frames)
        }
        // Weights 0.1, 0.2, 0.3, 0.4 (drums, bass, other, vocals): vocals are 12 dB above drums, and the stems add up
        // to the source resampled.
        let drums = try #require(files.first { $0.kind == .drums }), vocals = try #require(files.first { $0.kind == .vocals })
        #expect(abs((vocals.rmsDB - drums.rmsDB) - 12.04) < 0.1)
        let readers = try files.map { try StemCAFReader(url: folder.appendingPathComponent($0.file)) }
        let sum = try readers.map { try $0.read(from: 24_000, count: 4_800) }.reduce([Float](repeating: 0, count: 9_600)) { total, next in zip(total, next).map(+) }
        let expected = (24_000..<28_800).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / 48_000)) }
        let left = stride(from: 0, to: sum.count, by: 2).map { sum[$0] }
        let error = zip(left, expected).map { abs($0 - $1) }.max() ?? 1
        #expect(error < 0.002, "the sum of the stems is the song (\(error))")
        #expect(runner.savedCheckpoint() == nil && !FileManager.default.fileExists(atPath: runner.checkpointURL.path), "no checkpoint after a finished job")
        // The stem plays as a .stem recording: header, size and sha check, on disk and in memory.
        var done = record; done.stems = files; done.state = .ready
        let asset = try #require(StemLibrary.assetRecord(for: done, kind: .vocals))
        try AssetIntegrity.validateFile(folder.appendingPathComponent("vocals.caf"), record: asset)
        try AssetIntegrity.validate(Data(contentsOf: folder.appendingPathComponent("vocals.caf")), record: asset)
    }

    @Test func vocalsAndBackingWriteTwoStems() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let runner = StemRunner(record: Self.record(layout: .vocalsAndBacking), folder: folder, source: Self.source(), factory: Self.factory, quality: .draft)
        guard case .finished(let files) = try Self.run(runner) else { Issue.record("not finished"); return }
        #expect(files.map(\.kind) == [.vocals, .backing] && files.map(\.file) == ["vocals.caf", "backing.caf"])
        let vocals = try #require(files.first), backing = try #require(files.last)
        #expect(abs((backing.rmsDB - vocals.rmsDB) - 20 * log10(0.6 / 0.4)) < 0.1, "backing = drums + bass + other")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("drums.caf").path))
    }

    @Test func aStoppedJobContinuesWithTheSameBytes() throws {
        let whole = try Self.folder(), parts = try Self.folder()
        defer { try? FileManager.default.removeItem(at: whole); try? FileManager.default.removeItem(at: parts) }
        let record = Self.record(seconds: 3)
        guard case .finished(let reference) = try Self.run(StemRunner(record: record, folder: whole, source: Self.source(seconds: 3), factory: Self.factory, quality: .draft)) else {
            Issue.record("not finished"); return
        }
        let first = StemRunner(record: record, folder: parts, source: Self.source(seconds: 3), factory: Self.factory, quality: .draft)
        let stopped = try Self.run(first, stopAfter: 5)
        #expect(!reference.isEmpty && stopped == .stopped(done: 5, total: FixtureStemEngine(frames44k: 132_300, segmentFrames: 8_000).segmentCount))
        let checkpoint = try #require(first.savedCheckpoint())
        #expect(checkpoint.done == 5 && checkpoint.written["vocals"].map { $0 > 0 } == true)
        // A new runner (the app was killed) continues from segment 5.
        var resumedFrom = -1
        let second = StemRunner(record: record, folder: parts, source: Self.source(seconds: 3), factory: Self.factory, quality: .draft)
        let outcome = try second.run(progress: { update in if resumedFrom < 0, update.phase == .separating { resumedFrom = update.done } }, shouldStop: { false })
        guard case .finished(let resumed) = outcome else { Issue.record("not finished"); return }
        #expect(resumedFrom == 5, "continues from the last finished segment, not from the start")
        #expect(resumed == reference, "byte-identical stems (sha256, sizes, levels)")
    }

    @Test func aFailureKeepsTheFinishedSegments() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let record = Self.record()
        let failing = FixtureStemEngineFactory(segmentFrames: 8_000, failAt: 3, failure: .memory)
        #expect(throws: StemSeparationFailure.memory) { try Self.run(StemRunner(record: record, folder: folder, source: Self.source(), factory: failing, quality: .draft)) }
        let runner = StemRunner(record: record, folder: folder, source: Self.source(), factory: Self.factory, quality: .draft)
        #expect(runner.savedCheckpoint()?.done == 3)
        guard case .finished = try Self.run(runner) else { Issue.record("retry did not finish"); return }
    }

    @Test func anEngineThatIsNotThereIsSaidHonestly() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let missing = folder.appendingPathComponent("htdemucs-4s.lgdm")
        #expect(!LGStemEngine.canOpen(missing))
        let factory = LGStemEngineFactory(modelURL: missing, threads: 2, attentionRows: 256)
        #expect(throws: StemSeparationFailure.engine) { try Self.run(StemRunner(record: Self.record(), folder: folder, source: Self.source(), factory: factory)) }
        #expect(throws: StemSeparationFailure.unreadable) {
            try Self.run(StemRunner(record: Self.record(), folder: folder, source: MemoryStemSource(interleaved: []), factory: Self.factory))
        }
    }

    @Test func theResamplerIsExactInLengthAndChunkSize() {
        let input = (0..<44_100).flatMap { index -> [Float] in
            let value = Float(0.5 * sin(2 * Double.pi * 1_000 * Double(index) / 44_100)); return [value, -value]
        }
        func resample(chunk: Int) -> [Float] {
            var resampler = StemResampler()
            var output: [Float] = []
            var position = 0
            while position < input.count {
                let end = min(input.count, position + chunk * 2)
                input[position..<end].withUnsafeBufferPointer { output += resampler.process($0) }
                position = end
            }
            output += resampler.finish(totalOutput: 48_000)
            return output
        }
        let whole = resample(chunk: 44_100), small = resample(chunk: 333)
        #expect(whole.count == 96_000 && whole == small, "the same samples whatever the chunk size")
        // Passband: a 1 kHz tone keeps its level and pitch.
        let left = stride(from: 0, to: whole.count, by: 2).map { whole[$0] }
        let middle = left[4_800..<43_200]
        let rms = (middle.reduce(0) { $0 + Double($1) * Double($1) } / Double(middle.count)).squareRoot()
        #expect(abs(20 * log10(rms / (0.5 / 2.0.squareRoot()))) < 0.05)
        let crossings = zip(middle.dropLast(), middle.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        #expect(abs(crossings - 800) <= 1, "1 kHz over 0.8 s")
        // A saved state continues identically.
        var first = StemResampler(), copy = StemResampler()
        let head = Array(input[0..<20_000]), tail = Array(input[20_000...])
        var a = head.withUnsafeBufferPointer { first.process($0) }
        _ = head.withUnsafeBufferPointer { copy.process($0) }
        var restored = StemResampler(state: copy.state)
        a += tail.withUnsafeBufferPointer { first.process($0) }
        let b = tail.withUnsafeBufferPointer { restored.process($0) }
        #expect(Array(a.suffix(b.count)) == b)
    }

    @Test func theCAFWriterReopensAndDithersTheSameWay() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let samples = (0..<20_000).map { Float(0.25 * sin(Double($0) * 0.01)) }
        let one = folder.appendingPathComponent("one.caf"), two = folder.appendingPathComponent("two.caf")
        let whole = try StemCAFWriter(url: one, seed: 7)
        try whole.append(samples)
        let a = try whole.finish()
        let part = try StemCAFWriter(url: two, seed: 7)
        try part.append(Array(samples[0..<8_000])); try part.append(Array(samples[8_000..<12_000]))
        part.close()
        let reopened = try StemCAFWriter(url: two, seed: 7, resumeFrames: 4_000)   // cuts the last 2,000 frames
        #expect(reopened.frames == 4_000)
        try reopened.append(Array(samples[8_000...]))
        let b = try reopened.finish()
        #expect(a == b && a.bytes == 68 + 40_000)
        let back = try StemCAFReader(url: one).read(from: 0, count: 10_000)
        #expect(zip(back, samples).allSatisfy { abs($0 - $1) < 3.0 / 32_768 })
    }
}
