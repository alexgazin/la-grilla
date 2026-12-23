import Foundation
import AVFoundation
import Darwin
import Observation
import MusicDomain

/// 54 · A recorded take for an audio track: the CAF, its record and the samples to play. Build 60
/// records `RecordedTake`s (Int24 on disk); this stays for the synthetic fixtures and older callers.
struct AudioTakeResult: Sendable {
    let data: Data
    let record: AudioAssetRecord
    let samples: [Float]
}

// MARK: - 60 · Record modes and where a take lands (design §1.5; architect A1.4, A1.5)

/// One take, loop takes (each pass a take), punch-in (only the chosen bars again).
enum AudioRecordMode: Int, CaseIterable, Sendable { case single, loop, punch }

/// The audio tracks screen's recording choices (the session keeps them while the song is open).
struct AudioRecordSettings: Equatable, Sendable {
    var mode: AudioRecordMode = .single
    /// Bars of loop takes and punch-in, 1-based and inclusive ("Bars 5–6").
    var fromBar = 1
    var toBar = 4
    var countIn = true
    /// Hear yourself through the track's chain (wired headphones only).
    var monitor = true
    /// The "How to record" card is open.
    var expanded = false
    /// The track the next take records on (the armed track).
    var armed: UUID?

    func bars(in project: Project) -> Range<Int> {
        let bars = max(1, project.length / barTicks)
        let first = min(max(1, fromBar), bars), last = min(max(first, toBar), bars)
        return (first - 1) * barTicks ..< last * barTicks
    }
}

/// Where a recording sits in the song: file time 0 is `startTick`.
struct TakePlan: Equatable, Sendable {
    var mode: AudioRecordMode
    var startTick: Int
    /// Loop takes: the bars that cycle (each pass is a take).
    var loop: Range<Int>?
    /// Punch-in: the bars that are replaced.
    var punch: Range<Int>?
    var delay: Double
    var duration: Double

    /// The take starts at the next bar (one take), the next loop cycle (loop takes) or the pre-roll
    /// bar before the punch (punch-in), at least `lead` seconds from `tick`. One take runs to the
    /// part's end when the song loops, else to the song's end; loop takes until Stop; a punch one
    /// beat past its last bar. Every take stops at `maximum` seconds.
    static func make(_ project: Project, mode: AudioRecordMode, section: MusicDomain.Section, bars: Range<Int>, tick: Double, loopOn: Bool,
                     loopRange: Range<Int>, lead: Double, maximum: Double) -> TakePlan? {
        let speed = project.bpm / 60 * Double(ppq)
        guard speed > 0, tick.isFinite, lead.isFinite, maximum > 0 else { return nil }
        let earliest = tick + lead * speed
        switch mode {
        case .loop:
            let length = Double(bars.count), raw = (tick - Double(bars.lowerBound)).truncatingRemainder(dividingBy: length)
            let position = raw < 0 ? raw + length : raw, first = length - position
            let cycles = max(0, ceil((lead * speed - first) / length))
            return TakePlan(mode: .loop, startTick: bars.lowerBound, loop: bars, punch: nil, delay: max(lead, (first + cycles * length) / speed), duration: maximum)
        case .punch:
            // The pre-roll bar is in the file; at the song's start (no room for it) the take starts on
            // the first beat it can, and the punch begins there.
            var start = max(0, bars.lowerBound - barTicks)
            if Double(start) < earliest - 1 { start = Int(ceil(earliest / Double(ppq))) * ppq }
            guard start < bars.upperBound - ppq / 2 else { return nil }
            let punch = max(start, bars.lowerBound) ..< bars.upperBound
            let end = min(project.length, bars.upperBound + ppq)
            return TakePlan(mode: .punch, startTick: start, loop: nil, punch: punch, delay: max(lead, (Double(start) - tick) / speed),
                            duration: min(maximum, Double(end - start) / speed))
        case .single:
            var start = section.start
            if Double(start) < earliest - 1 { start = Int(ceil(earliest / Double(barTicks))) * barTicks }
            let edge = loopOn ? min(section.start + section.length, loopRange.upperBound) : project.length
            guard start < edge else { return nil }
            return TakePlan(mode: .single, startTick: start, loop: nil, punch: nil, delay: max(lead, (Double(start) - tick) / speed),
                            duration: min(maximum, Double(edge - start) / speed))
        }
    }

    /// Where a stopped transport starts so the take has its run-up before it: a bar with the count-in,
    /// else the beats of at least 0.6 s (the microphone's start-up lead).
    static func transportStart(_ mode: AudioRecordMode, section: MusicDomain.Section, bars: Range<Int>, countIn: Bool, bpm: Double) -> Int {
        let beat = 60 / max(40, bpm)
        let runUp = countIn ? barTicks : ppq * max(1, Int(ceil(0.6 / beat)))
        let anchor = switch mode {
        case .single: section.start
        case .loop: bars.lowerBound
        case .punch: bars.lowerBound - barTicks
        }
        return max(0, anchor - runUp)
    }
}

/// A finished build-60 take: the file in its staging folder, its record and where it goes.
struct RecordedTake: Sendable {
    let file: TakeFileInfo
    let record: AudioAssetRecord
    let plan: TakePlan
    /// Seconds kept from the file's start (a spoken "stop" trims itself, Voice 2.0); nil = all.
    let keep: Double?
}

enum TakePlacementError: Error, LocalizedError {
    case tooManyRecordings, tooManyClips, nothingKept
    var errorDescription: String? {
        let key: String
        switch self {
        case .tooManyRecordings: key = "The song has as many recordings as it can keep. Delete takes you do not use."
        // The raised clip limit, worded with its number in the `Vocal` table (group V's message).
        case .tooManyClips: return AudioTrackError.tooManyClips.errorDescription
        case .nothingKept: key = "The microphone returned invalid audio. Check the input and retry."
        }
        return NSLocalizedString(key, comment: "Audio track")
    }
}

/// 60 · Puts a finished take on its track as one edit: a clip (one take), passes of a take group with
/// the newest pass in the comp (loop takes), or a punched pass comped over the old material
/// (punch-in: the old clip becomes take 1 of the group, the punch take 2). Group V's comp flatten
/// (`AudioTrackKernel`) turns take groups into kernel clips with 10 ms equal-power seams.
enum TakePlacement {
    /// The number shown for the take ("Take 3"), or the passes added (loop takes).
    @discardableResult
    static func place(_ take: RecordedTake, on trackID: UUID, latency: Double, in project: inout Project) throws -> Int {
        guard let index = project.audioTracks?.firstIndex(where: { $0.id == trackID }) else { throw AudioTrackError.missingTake }
        var assets = project.audioAssets ?? []
        guard assets.count < AudioTrackEditing.audio2MaximumTakes else { throw TakePlacementError.tooManyRecordings }
        let record = take.record
        let usable = min(record.duration, take.keep ?? record.duration)
        let skip = min(max(0, latency.isFinite ? latency : 0), max(0, usable - 0.05))
        assets.append(record)
        project.audioAssets = assets
        var track = project.audioTracks![index]
        let bpm = project.bpm
        let number: Int
        switch take.plan.mode {
        case .single:
            guard track.clips.count < AudioTrackEditing.audio2MaximumClips else { throw TakePlacementError.tooManyClips }
            let start = take.plan.startTick
            guard start >= 0, start < project.length, usable - skip >= 0.05 else { throw TakePlacementError.nothingKept }
            track.clips.append(AudioClip(assetID: record.id, start: start, offset: skip, duration: usable - skip))
            track.clips.sort { $0.start < $1.start }
            number = track.clips.count
        case .loop:
            guard let bars = take.plan.loop, !bars.isEmpty else { throw TakePlacementError.nothingKept }
            let cycle = AudioTrackEditing.seconds(ticks: bars.count, bpm: bpm)
            guard cycle > 0.05 else { throw TakePlacementError.nothingKept }
            var groups = track.takeGroups ?? []
            let at = groups.firstIndex { $0.start == bars.lowerBound && $0.length == bars.count }
            var group = at.map { groups[$0] } ?? TakeGroup(start: bars.lowerBound, length: bars.count)
            var added: [TakeRef] = []
            var offset = skip
            while offset + cycle / 2 <= usable, offset.isFinite {
                added.append(TakeRef(assetID: record.id, offset: offset, number: (group.takes.map(\.number).max() ?? 0) + added.count + 1))
                offset += cycle
            }
            guard let newest = added.last else { throw TakePlacementError.nothingKept }
            group.takes = Array((group.takes + added).suffix(TakeGroup.maximumTakes))
            group.comp = [CompSegment(start: group.start, end: group.start + group.length, take: newest.id)]
            if let at { groups[at] = group } else { guard groups.count < 256 else { throw TakePlacementError.tooManyClips }; groups.append(group) }
            track.takeGroups = groups
            number = added.count
        case .punch:
            guard let range = take.plan.punch else { throw TakePlacementError.nothingKept }
            number = try punch(record, range: range, startTick: take.plan.startTick, skip: skip, usable: usable, track: &track, bpm: bpm)
        }
        project.audioTracks![index] = track
        AudioTrackEditing.normalize(&project)
        return number
    }

    /// Punch-in over `range`: into the take group that already covers it, else a new group whose take
    /// 1 is the old clip under the range (when one clip covers it all) and take 2 the punch.
    private static func punch(_ record: AudioAssetRecord, range: Range<Int>, startTick: Int, skip: Double, usable: Double, track: inout AudioTrack, bpm: Double) throws -> Int {
        func fileTime(_ tick: Int) -> Double { skip + AudioTrackEditing.seconds(ticks: tick - startTick, bpm: bpm) }
        guard fileTime(range.lowerBound) >= 0, fileTime(range.lowerBound) < usable else { throw TakePlacementError.nothingKept }
        var groups = track.takeGroups ?? []
        if let at = groups.firstIndex(where: { $0.start <= range.lowerBound && range.upperBound <= $0.start + $0.length && fileTime($0.start) >= 0 }) {
            var group = groups[at]
            let pass = TakeRef(assetID: record.id, offset: fileTime(group.start), number: (group.takes.map(\.number).max() ?? 0) + 1)
            group.takes = Array((group.takes + [pass]).suffix(TakeGroup.maximumTakes))
            group.comp = CompEditing.choose(pass.id, in: range, comp: group.comp, group: group)
            groups[at] = group
            track.takeGroups = groups
            return pass.number
        }
        var group = TakeGroup(start: range.lowerBound, length: range.count)
        if let old = track.clips.first(where: { $0.start <= range.lowerBound && $0.end(bpm: bpm) >= range.upperBound }) {
            group.takes.append(TakeRef(assetID: old.assetID, offset: old.offset + AudioTrackEditing.seconds(ticks: range.lowerBound - old.start, bpm: bpm), number: 1))
        }
        let pass = TakeRef(assetID: record.id, offset: fileTime(range.lowerBound), number: group.takes.count + 1)
        group.takes.append(pass)
        group.comp = [CompSegment(start: range.lowerBound, end: range.upperBound, take: pass.id)]
        track.clips = carve(range, from: track.clips, bpm: bpm)
        guard track.clips.count <= AudioTrackEditing.audio2MaximumClips, groups.count < 256 else { throw TakePlacementError.tooManyClips }
        groups.append(group)
        track.takeGroups = groups
        return pass.number
    }

    /// The clips with `range` cut out: what lies before and after it stays where it was heard.
    static func carve(_ range: Range<Int>, from clips: [AudioClip], bpm: Double) -> [AudioClip] {
        var result: [AudioClip] = []
        for clip in clips {
            let end = clip.end(bpm: bpm)
            guard clip.start < range.upperBound, end > range.lowerBound else { result.append(clip); continue }
            if clip.start < range.lowerBound {
                var left = clip
                left.duration = AudioTrackEditing.seconds(ticks: range.lowerBound - clip.start, bpm: bpm)
                left.fadeOut = 0; left.fadeIn = min(left.fadeIn, left.duration / 2)
                if left.duration >= 0.05 { result.append(left) }
            }
            if end > range.upperBound {
                var right = clip
                let cut = AudioTrackEditing.seconds(ticks: range.upperBound - clip.start, bpm: bpm)
                right.id = UUID(); right.start = range.upperBound; right.offset = clip.offset + cut; right.duration = clip.duration - cut
                right.fadeIn = 0; right.fadeOut = min(right.fadeOut, right.duration / 2)
                if right.duration >= 0.05 { result.append(right) }
            }
        }
        return result.sorted { $0.start < $1.start }
    }
}

// MARK: - Inputs: the microphone, or a synthetic voice under UI tests

/// What the take controller reads while recording (the microphone or `--mic-fixture`).
@MainActor protocol TakeInput: AnyObject {
    var elapsed: Double { get }
    /// Linear peak of the latest input (0…1).
    var level: Double { get }
    var complete: Bool { get }
    var secondsUntilStart: Double { get }
    var secondsSinceStart: Double { get }
    var duration: Double { get }
    var channels: Int { get }
    var startHostTime: UInt64 { get }
    /// 84 · Why the input ended by itself, or nil. What came before is in the file.
    var cutShort: String? { get }
    func stop() throws
}

extension TakeInput { var cutShort: String? { nil } }

extension LiveMicrophone: TakeInput {}

/// 60 · `--mic-fixture=<corpus id>` (UI tests): a synthetic voice is "recorded" in real time into the
/// same take file the microphone would write, while the song plays. No microphone, no permission.
@MainActor final class FixtureMicrophone: TakeInput {
    private let worker: FixtureFeed
    let duration: Double
    let channels: Int
    let startHostTime: UInt64
    private let ticksPerSecond: Double

    init(samples: [Float], channels: Int, delay: Double, maximum: Double, schedule: @MainActor (Double) -> Double?, scheduleDuration: @MainActor () -> Double?,
         receiver: (AVAudioFormat) throws -> LiveInputReceiver) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: AVAudioChannelCount(channels), interleaved: false),
              !samples.isEmpty, let chosenDelay = schedule(delay), chosenDelay.isFinite, chosenDelay >= 0 else { throw LiveInputError.invalidSamples }
        let planned = min(maximum, scheduleDuration() ?? maximum)
        guard planned > 0 else { throw LiveInputError.invalidSamples }
        var info = mach_timebase_info_data_t(); mach_timebase_info(&info)
        ticksPerSecond = 1_000_000_000 * Double(info.denom) / Double(info.numer)
        startHostTime = mach_absolute_time() + UInt64(max(0.05, chosenDelay) * ticksPerSecond)
        duration = planned; self.channels = channels
        worker = FixtureFeed(samples: samples, format: format, receiver: try receiver(format), startHostTime: startHostTime, ticksPerSecond: ticksPerSecond,
                             limit: Int64(planned * 48_000))
        worker.start()
    }
    var elapsed: Double { Double(worker.written) / 48_000 }
    var level: Double { worker.peak }
    var complete: Bool { worker.finishedWriting }
    var secondsUntilStart: Double { max(0, (Double(startHostTime) - Double(mach_absolute_time())) / ticksPerSecond) }
    var secondsSinceStart: Double { max(0, (Double(mach_absolute_time()) - Double(startHostTime)) / ticksPerSecond) }
    func stop() throws { try worker.finish() }

    /// The fixture's voice: a named 59 voice fixture, "silence", or a sung line ("sung-a", "sung-b"…).
    static func samples(_ id: String, bpm: Double) -> [Float] {
        if let fixture = VoiceFixtures.make(id, bpm: bpm) { return VoiceFixtures.render(fixture.signal) }
        if id == "silence" { return [Float](repeating: 0, count: 48_000 * 4) }
        let beat = 60 / max(40, min(240, bpm))
        let seed = id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let scale: [Double] = [0, 2, 4, 5, 7, 9, 7, 4]
        let notes = (0..<16).map { step in
            VoiceSynth.Note(onset: Double(step) * beat * 0.5 + 0.02, duration: beat * 0.42, pitch: 57 + scale[(step + seed) % scale.count])
        }
        return VoiceFixtures.render(VoiceSynth.melody(notes, duration: 8 * beat, seed: UInt64(seed)))
    }
}

/// Writes due frames of the fixture every 20 ms on its own queue, looping the voice.
private final class FixtureFeed: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.alexgazin.LaGrilla.mic-fixture", qos: .userInitiated)
    private let samples: [Float]
    private let format: AVAudioFormat
    private let receiver: LiveInputReceiver
    private let startHostTime: UInt64
    private let ticksPerSecond: Double
    private let limit: Int64
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var position: Int64 = 0
    private var latestPeak = 0.0
    private var done = false
    private var failure: Error?

    init(samples: [Float], format: AVAudioFormat, receiver: LiveInputReceiver, startHostTime: UInt64, ticksPerSecond: Double, limit: Int64) {
        self.samples = samples; self.format = format; self.receiver = receiver; self.startHostTime = startHostTime
        self.ticksPerSecond = ticksPerSecond; self.limit = limit
    }
    var written: Int64 { lock.lock(); defer { lock.unlock() }; return position }
    var peak: Double { lock.lock(); defer { lock.unlock() }; return latestPeak }
    var finishedWriting: Bool { lock.lock(); defer { lock.unlock() }; return position >= limit }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(4))
        timer.setEventHandler { [weak self] in self?.feed() }
        queue.sync { self.timer = timer; timer.resume() }
    }

    private func feed() {
        guard failure == nil, !done else { return }
        let now = mach_absolute_time()
        guard now > startHostTime else { return }
        let due = min(limit, Int64(Double(now - startHostTime) / ticksPerSecond * 48_000))
        while written < due {
            let count = Int(min(4_096, due - written))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let data = buffer.floatChannelData else { return }
            buffer.frameLength = AVAudioFrameCount(count)
            var peak = 0.0
            let base = Int(written)
            for frame in 0..<count {
                let value = samples[(base + frame) % samples.count]
                peak = max(peak, Double(abs(value)))
                for channel in 0..<Int(format.channelCount) { data[channel][frame] = channel == 0 ? value : value * 0.9 }
            }
            do { try receiver.receive(buffer) } catch { failure = error; return }
            lock.lock(); position += Int64(count); latestPeak = peak; lock.unlock()
        }
    }

    func finish() throws {
        try queue.sync {
            timer?.cancel(); timer = nil
            guard !done else { if let failure { throw failure }; return }
            done = true
            if let failure { throw failure }
            try receiver.finish()
        }
    }
}

// MARK: - The take controller

/// 54 · Records a take from the microphone while the song plays, timed like voice-to-MIDI (the
/// capture starts at a planned song position). 60: build-60 takes — Int24 on disk, mono or stereo,
/// up to ten minutes — in three modes (one take, loop takes, punch-in), heard through the track's
/// chain on wired headphones (`MonitorInput`), or a synthetic voice under `--mic-fixture`.
@MainActor @Observable final class AudioTakeController {
    enum State: Equatable { case idle, waiting, recording, finishing }
    var state: State = .idle
    var error: String?
    var elapsed = 0.0
    var waitingSeconds = 0.0
    var plannedDuration = 0.0
    /// The take's limit ("0:42 / 10:00"): ten minutes, or less when the free space or the ring allows less.
    var limitSeconds = 0.0
    /// Linear input peak (0…1).
    var level = 0.0
    /// The channels being recorded (2 only on a 2-channel input).
    var channels = 1
    /// What the take does and where it lands, once planned.
    private(set) var plan: TakePlan?
    /// The take stopped at its limit (ten minutes or the free space).
    var limitReached = false
    var isCapturing: Bool { state == .waiting || state == .recording }
    /// Loop takes: the pass being recorded (1, 2, 3…).
    var pass: Int {
        guard let plan, let loop = plan.loop, let bpm = bpm else { return 1 }
        let cycle = AudioTrackEditing.seconds(ticks: loop.count, bpm: bpm)
        return cycle > 0 ? Int(elapsed / cycle) + 1 : 1
    }
    private var bpm: Double?
    private var input: (any TakeInput)?
    private var sink: TakeSink?
    private var timer: Timer?
    private var generation = 0
    private var folder: URL?
    private var keep: Double?
    private var finish: ((RecordedTake) -> Void)?
    private var dropped: (@MainActor () -> Void)?
    private var origin: AudioAssetRecord.Origin = .microphone
    private var latency = 0.0
    @ObservationIgnored private var lowLatencyHeld = false

    /// 60 · Takes hold the latency lab's low-latency mode (group L) while the microphone runs, and
    /// release it when the take ends, fails or is cancelled.
    private func holdLowLatency(_ on: Bool) {
        guard on != lowLatencyHeld else { return }
        lowLatencyHeld = on
        if on { LowLatencyController.shared.beginRecording() } else { LowLatencyController.shared.endRecording() }
    }

    @ObservationIgnored private var handsFreeObserver: NSObjectProtocol?

    /// 60 · Voice 2.0 (group G): while a take runs, hands-free hears only "stop" and "again"
    /// (`VocalRecording`), and a spoken "stop" ends the take where the word began.
    private func noteCapturing() {
        VocalRecording.active = isCapturing
        if isCapturing, handsFreeObserver == nil {
            handsFreeObserver = NotificationCenter.default.addObserver(forName: .handsFreeStopTake, object: nil, queue: nil) { [weak self] note in
                let onset = note.userInfo?["onset"] as? Date
                // Posted on the main actor by hands-free; handled before the transport stops.
                MainActor.assumeIsolated { self?.stopHeard(onset: onset) }
            }
        } else if !isCapturing, let observer = handsFreeObserver {
            NotificationCenter.default.removeObserver(observer)
            handsFreeObserver = nil
        }
    }

    /// "stop" heard: the take ends 0.1 s before the word began (`HandsFreePolicy.trimmedTakeEnd`).
    private func stopHeard(onset: Date?) {
        guard state == .recording, let input, let onset else { stop(); return }
        var info = mach_timebase_info_data_t(); mach_timebase_info(&info)
        let ticks = 1_000_000_000 * Double(info.denom) / Double(info.numer)
        let recorded = input.secondsSinceStart
        let end = HandsFreePolicy.trimmedTakeEnd(takeStart: 0, commandOnset: recorded + onset.timeIntervalSinceNow, recordedEnd: recorded)
        stop(atHostTime: input.startHostTime + UInt64(max(0, end) * ticks))
    }

    /// `schedule(lead)` starts the song if needed and plans the take at least `lead` seconds ahead;
    /// `channels` 2 asks for stereo; `monitor` is the kernel to hear the input through, or nil.
    /// `dropped` (84): the take ended without a recording (stopped in its count-in, or failed).
    func start(audio: AudioController, bpm: Double, maximum: Double, channels requested: Int, monitor: KernelHandle?, latency: Double,
               schedule: @escaping @MainActor (Double) -> TakePlan?, finished: @escaping (RecordedTake) -> Void, dropped: @escaping @MainActor () -> Void = {}) async {
        guard state == .idle else { return }
        error = nil; elapsed = 0; level = 0; limitReached = false; keep = nil; plan = nil; generation += 1
        self.bpm = bpm; self.latency = latency
        let attempt = generation
        let launch = Build60Launch.current
        let fixture = launch.uiTesting ? launch.micFixture : nil
        if fixture == nil {
            // 66 · K: asked at the first recording, after the one-button primer (MicrophonePrimer.swift).
            let permission = await MicrophoneAccess.request()
            guard attempt == generation else { return }
            guard permission else { error = NSLocalizedString("Microphone access was denied. Turn it on in Settings › Privacy › Microphone to record.", comment: "Audio take"); return }
        }
        holdLowLatency(true)
        do {
            if !audio.isPrepared { try audio.prepare() }
            let made = FileManager.default.temporaryDirectory.appendingPathComponent("AudioTake-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
            folder = made
            let url = made.appendingPathComponent("take.caf")
            var madeSink: TakeSink?
            let receiver: (AVAudioFormat) throws -> LiveInputReceiver = { format in
                let (value, sink) = try TakeSink.receiver(url: url, input: format, maximumSeconds: maximum)
                madeSink = sink
                return value
            }
            let scheduled: @MainActor (Double) -> Double? = { [weak self] lead in
                guard let self, let planned = schedule(lead) else { return nil }
                self.plan = planned
                return planned.delay
            }
            let duration: @MainActor () -> Double? = { [weak self] in self?.plan.map { min(maximum, $0.duration) } }
            let stream: any TakeInput
            if let fixture {
                origin = .syntheticFixture
                stream = try FixtureMicrophone(samples: FixtureMicrophone.samples(fixture, bpm: bpm), channels: requested == 2 && MonitorInput.stereoInputAvailable(audio) ? 2 : 1,
                                               delay: 0.3, maximum: maximum, schedule: scheduled, scheduleDuration: duration, receiver: receiver)
            } else {
                origin = .microphone
                stream = try LiveMicrophone(audio: audio, delay: 0.3, duration: maximum, maximum: maximum, channels: requested, monitor: monitor,
                                            shareWithListeners: true, schedule: scheduled, scheduleDuration: duration, receiver: receiver,
                                            onFailure: { [weak self] message in
                                                guard let self, self.generation == attempt, self.isCapturing else { return }
                                                // 84: ten minutes of singing are not dropped for the moment that could not be saved.
                                                if self.state == .recording { self.complete() } else { self.fail(message) }
                                            })
            }
            input = stream; sink = madeSink; finish = finished; self.dropped = dropped; channels = stream.channels
            limitSeconds = min(maximum, (stream as? LiveMicrophone)?.maximumSeconds ?? maximum)
            plannedDuration = stream.duration; waitingSeconds = stream.secondsUntilStart; state = .waiting
            noteCapturing()
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
        } catch { guard generation == attempt else { return }; fail(error.localizedDescription) }
    }

    private func poll() {
        guard let input else { return }
        waitingSeconds = input.secondsUntilStart
        if state == .waiting, waitingSeconds <= 0 { state = .recording; noteCapturing() }
        elapsed = input.elapsed; level = input.level
        if elapsed == 0, input.secondsSinceStart > 2 { fail(LiveInputError.unavailable.localizedDescription); return }
        if input.complete { complete(atLimit: true) }
    }

    /// Stop early: what was recorded so far becomes the take; before the start nothing is kept.
    func stop() {
        if state == .waiting { cancel(); return }
        if state == .recording { complete() }
    }

    /// 60 · Voice 2.0's spoken "stop": the take ends where the word began, so it trims itself.
    func stop(atHostTime host: UInt64) {
        guard state == .recording, let input else { stop(); return }
        var info = mach_timebase_info_data_t(); mach_timebase_info(&info)
        let ticks = 1_000_000_000 * Double(info.denom) / Double(info.numer)
        if host > input.startHostTime { keep = Double(host - input.startHostTime) / ticks }
        complete()
    }

    func cancel() {
        generation += 1
        holdLowLatency(false)
        try? input?.stop(); input = nil
        sink?.cancel(); sink = nil
        timer?.invalidate(); timer = nil
        clear(); state = .idle; finish = nil; plan = nil
        noteCapturing()
        letGo()
    }

    private func letGo() { let told = dropped; dropped = nil; told?() }

    private func complete(atLimit: Bool = false) {
        guard state != .finishing, let plan else { return }
        // 84: the file is closed before the output comes back. During a call iOS refuses the output, and that must not cost the take.
        do { try input?.stop() } catch { if sink?.file == nil { fail(error.localizedDescription); return } }
        let cut = input?.cutShort != nil
        // Loop takes only end at the limit; a take planned past the limit was cut by it.
        if atLimit, !cut { limitReached = plan.mode == .loop || plan.duration > plannedDuration + 0.05 }
        holdLowLatency(false)
        input = nil; timer?.invalidate(); timer = nil; state = .finishing
        noteCapturing()
        guard let file = sink?.file else { fail(TakeSinkError.empty.localizedDescription); return }
        sink = nil
        let attempt = generation, origin = origin, latency = latency, bpm = bpm ?? 120, keep = keep
        Task { @MainActor in
            do {
                let record = try await Task.detached(priority: .userInitiated) { try TakeStore.record(file, origin: origin, latency: latency, bpm: bpm) }.value
                guard generation == attempt else { return }
                let done = finish
                state = .idle; finish = nil; dropped = nil
                if cut { error = cutNotice }
                done?(RecordedTake(file: file, record: record, plan: plan, keep: keep))
            } catch {
                guard generation == attempt else { return }
                fail(error.localizedDescription)
            }
        }
    }

    /// 84: a take that ended by itself. The cause may be a slow or full disk or broken sound from the microphone; only a full disk can be
    /// told for certain, and the musician can do something about it.
    private var cutNotice: String {
        let kept = NSLocalizedString("Recording stopped early. Everything up to that moment was kept.", comment: "Audio take"), missing = TakeStore.missingBytes(channels: channels)
        guard missing > 0 else { return kept }
        return kept + " " + String(format: NSLocalizedString("Not enough space: free up %@ more", comment: "Audio take"), ByteCountFormatter.string(fromByteCount: missing, countStyle: .file)) + "."
    }

    private func fail(_ message: String) {
        error = message
        holdLowLatency(false)
        try? input?.stop(); input = nil
        sink?.cancel(); sink = nil
        timer?.invalidate(); timer = nil
        clear(); state = .idle; finish = nil
        noteCapturing()
        letGo()
    }

    /// Removes the staging folder (after the take moved into the song, or when it was dropped).
    func clear() { if let folder { try? FileManager.default.removeItem(at: folder) }; folder = nil }
}
