import AVFoundation
import SwiftUI
import UIKit
import MusicDomain

// MARK: - 71/72 · «Лента»: the screen's model
//
// Up to three tapes on the song's grid; the selected one is what the big button, the knobs and the scenes work on.
// 72 adds: hands-free control (Bluetooth page-turners, MIDI footswitches), the stage screen, the latency test, the
// song under the tapes, sync and count-in, a slow journey from scene A to B, a tape that plays by itself, Claude as
// a sound designer, any track of the song as the source, stems of every head, the whole performance to a file (and
// a video of it), presets shared by link.

/// One frame of the performance for the video: where the heads were and how loud it was.
struct TapeVideoFrame: Sendable {
    var seconds: Double
    var positions: [Double]
    var level: Float
    var recording: Bool
}

/// A finished recording of the performance.
struct TapePerformance: Sendable {
    var file: TakeFileInfo
    var seconds: Double
    /// Where in the song it started (ticks), when the song played underneath.
    var tick: Int
    var frames: [TapeVideoFrame]
    var waveform: [Float]
    var heads: Int
}

@MainActor @Observable final class TapeLooperModel {
    unowned let session: Session
    let engine = TapeEngine()

    // MARK: The tapes
    var deck: TapeDeck { didSet { if deck != oldValue { push(old: oldValue) } } }
    /// The selected tape's knobs (everything on screen edits these).
    var settings: TapeSettings {
        get { deck.current }
        set { deck.current = newValue }
    }
    var selectedHead = 0
    var presetName: String?
    // Scenes and the morph between them (of the selected tape).
    var sceneA: TapeSettings?
    var sceneB: TapeSettings?
    var morph = 0.0 { didSet { if let a = sceneA, let b = sceneB { settings = TapeSettings.blend(a, b, morph) } } }

    // MARK: Readouts (30 times a second)
    private(set) var mode: TapeLooper.Mode = .empty
    private(set) var modes: [TapeLooper.Mode] = [.empty, .empty, .empty]
    private(set) var loopSeconds = 0.0
    private(set) var recordFraction = 0.0
    private(set) var recordedSeconds = 0.0
    private(set) var secondsToStart = 0.0
    private(set) var positions: [Double] = [0, 0, 0, 0]
    private(set) var waveform: [Float] = Array(repeating: 0, count: 180)
    private(set) var inputLevel: Float = 0
    private(set) var outputLevel: Float = 0
    private(set) var canUndo = false
    private(set) var braking = false
    private(set) var bar = 0.0
    private(set) var passes = 0

    // MARK: Performance
    private(set) var recording = false
    private(set) var recordingSeconds = 0.0
    var performance: TapePerformance?
    private(set) var videoURL: URL?
    private(set) var videoProgress: Double?
    @ObservationIgnored private var videoFrames: [TapeVideoFrame] = []
    @ObservationIgnored private var recordingStarted = Date()
    @ObservationIgnored private var recordingTick = 0
    @ObservationIgnored private var recordingWaveform: [Float] = []

    // MARK: Keeping in the song
    var printBars = 8
    var printStems = false
    private(set) var working = false
    var error: String?
    var notice: String?
    var microphone = false
    var inputGain = 1.0 { didSet { for looper in engine.loopers { looper.setInputGain(inputGain) } } }
    var userPresets: [TapeUserPreset] = []
    var importing = false
    var naming = false
    var newPresetName = ""

    // MARK: 72 · Timing
    var stereoInput = UserDefaults.standard.bool(forKey: "tape.stereo") {
        didSet { UserDefaults.standard.set(stereoInput, forKey: "tape.stereo"); engine.setStereoInput(stereoInput) }
    }
    /// Measured round trip in milliseconds (nil = what the system reports).
    var latencyMilliseconds: Double? = UserDefaults.standard.object(forKey: "tape.latency.ms") as? Double {
        didSet {
            if let latencyMilliseconds { UserDefaults.standard.set(latencyMilliseconds, forKey: "tape.latency.ms") }
            else { UserDefaults.standard.removeObject(forKey: "tape.latency.ms") }
            applyLatency()
        }
    }
    var reportedMilliseconds: Double { Double(engine.reportedLatency) / TapeEngine.rate * 1000 }
    private(set) var calibrating = false
    var clickAlways = false { didSet { applyClick() } }
    var snapToKey = UserDefaults.standard.object(forKey: "tape.snap") as? Bool ?? true {
        didSet { UserDefaults.standard.set(snapToKey, forKey: "tape.snap") }
    }

    // MARK: 72 · The song underneath
    var backing = false
    private(set) var backingReady = false
    private(set) var backingWorking = false
    var backingLevel = 0.7 { didSet { engine.setBackingLevel(backingLevel) } }

    // MARK: 72 · Hands free and the stage
    var stage = false { didSet { ScreenAwake.hold(.tape, stage || recording) } }
    var stageLocked = false
    var pedalMap: TapePedalMap
    var learning: TapePedalLearn?
    private(set) var lastPedal: String?
    @ObservationIgnored private var readers: [TapePedalInput: TapePedalGestureReader] = [:]

    // MARK: 72 · Slow changes
    var journey = TapeJourney(minutes: 3, shape: .pingPong, curve: .ease)
    private(set) var journeyRunning = false
    @ObservationIgnored private var journeyStarted = Date()
    var generator = TapeGenerator(on: false, minutes: 10, everySeconds: 12, amount: 0.5, seed: UInt64(Date().timeIntervalSince1970))
    private(set) var generatorRunning = false
    private(set) var generatorSteps = 0
    @ObservationIgnored private var generatorStarted = Date()

    // MARK: 72 · Claude
    var claudeRequest = ""
    private(set) var claudeWorking = false
    private(set) var claudeSummary: String?
    private(set) var claudeChanges: [String] = []
    private(set) var claudeSource: String?
    @ObservationIgnored private var beforeClaude: TapeSettings?
    var canUndoClaude: Bool { beforeClaude != nil }
    var needsConsent = false

    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var surpriseSeed = UInt64(Date().timeIntervalSince1970)
    @ObservationIgnored private var waveformStale = true
    private static let deckKey = "tape.deck.v2", lastKey = "tape.settings.v1", presetsKey = "tape.presets.v1", pedalsKey = "tape.pedals.v1"

    init(session: Session) {
        self.session = session
        let defaults = UserDefaults.standard
        if let saved = defaults.data(forKey: Self.deckKey).flatMap({ try? JSONDecoder().decode(TapeDeck.self, from: $0) }) {
            deck = saved.clamped()
        } else if let old = defaults.data(forKey: Self.lastKey).flatMap({ try? JSONDecoder().decode(TapeSettings.self, from: $0) }) {
            deck = TapeDeck(tapes: [old])
        } else {
            deck = TapeDeck(tapes: [TapePreset.phasing.settings])
            presetName = TapePreset.phasing.title
        }
        userPresets = (defaults.data(forKey: Self.presetsKey).flatMap { try? JSONDecoder().decode([TapeUserPreset].self, from: $0) }) ?? []
        pedalMap = (defaults.data(forKey: Self.pedalsKey).flatMap { try? JSONDecoder().decode(TapePedalMap.self, from: $0) }) ?? TapePedalMap()
    }

    var bpm: Double { session.project.bpm }
    func loopFrames(_ tape: TapeSettings) -> Int? { tape.loopFrames(bpm: bpm, rate: TapeEngine.rate) }
    var hasLoop: Bool { loopSeconds > 0 }
    /// 84: something is heard, recorded or waits to be, as `refresh` read it last.
    var running: Bool { recording || backing || modes.prefix(deck.tapes.count).contains { $0 != .empty && $0 != .stopped } }
    var anyLoop: Bool { engine.loopers.prefix(deck.tapes.count).contains { $0.currentLoopFrames > 0 } }
    var scale: [Int] { TapeHarmony.scaleIntervals(minor: session.project.minor, scale: session.project.scale) }
    var safeIntervals: [Int] { TapeHarmony.safeIntervals(scale: scale) }

    // MARK: Lifecycle

    func begin() async {
        engine.clock.setTempo(bpm)
        push(old: nil)
        let arguments = ProcessInfo.processInfo.arguments
        let demo = arguments.contains("--tape-demo")
        var allowed = false
        if !demo { allowed = await MicrophoneAccess.request() }
        do { try engine.start(microphone: allowed) } catch { self.error = error.localizedDescription }
        // 84: what sounds or is recorded goes on when the app is left, like a song; a silent tape rests until it is back.
        session.tapeAway = { [weak self] away in
            guard let self else { return }
            self.away = away; silentSince = nil
            if !away { engine.wake() } else if !sounds { engine.rest() }
        }
        session.tapeToggle = { [weak self] in
            guard let self else { return }
            silentSince = nil
            engine.wake()
            // Pause means silence: a first pass that is being recorded ends and is kept, and the tapes and the song under them stop. Play
            // starts what was heard.
            if shownPlaying { stopAll() } else { playAll() }
            showCard()
        }
        microphone = engine.microphone
        showCard()
        engine.setStereoInput(stereoInput)
        applyLatency()
        applyClick()
        if demo { loadDemo() } else { restoreTapes() }
        if let shared = session.pendingTapePreset {
            session.pendingTapePreset = nil
            importShared(name: shared.name, settings: shared.settings)
        }
        session.midi.onPedal = { [weak self] channel, controller, value in
            self?.midiPedal(channel: channel, controller: controller, value: value) ?? false
        }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    func end() {
        timer?.cancel(); timer = nil
        session.midi.onPedal = nil
        session.tapeAway = nil; session.tapeToggle = nil; session.tapeCard = nil
        ScreenAwake.hold(.tape, false)
        if recording { Task { _ = await engine.stopRecording() } }
        storeTapes()
        engine.shutdown(restoring: session.audio)
        save()
    }

    private func push(old: TapeDeck?) {
        for (index, tape) in deck.tapes.enumerated() {
            let looper = engine.loopers[index]
            if old == nil || old!.tapes.count <= index || old!.tapes[index] != tape {
                looper.apply(tape)
                looper.setLength(frames: loopFrames(tape))
            }
        }
        engine.configure(tapes: deck.tapes.count, selected: deck.selected, levels: deck.levels, muted: deck.muted)
        if old?.selected != deck.selected || old?.tapes.count != deck.tapes.count { waveformStale = true; sceneA = nil; sceneB = nil }
        applyClick()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(deck) { UserDefaults.standard.set(data, forKey: Self.deckKey) }
    }

    // MARK: 84 · Leaving the app

    @ObservationIgnored private var away = false
    @ObservationIgnored private var silentSince: Date?
    private var turning: Bool { engine.loopers.prefix(deck.tapes.count).contains { $0.currentMode != .empty && $0.currentMode != .stopped } }
    /// Something is heard or recorded: a tape that turns or waits to record, the song underneath (also while it is prepared), the open
    /// input played through the tape.
    private var sounds: Bool { recording || backing || turning || (microphone && settings.monitor > 0) }
    /// The lock screen names the Tape, and its Play and Stop are those of every tape together.
    private func showCard() {
        session.tapeCard = Session.TapeCard(title: TapeCopy.text("Tape"), playing: shownPlaying)
    }
    /// Stopped from the lock screen, the tape rests as well, once it has been silent for a moment.
    private func restWhenSilent() {
        guard away, !sounds else { silentSince = nil; return }
        guard let since = silentSince else { silentSince = Date(); return }
        if Date().timeIntervalSince(since) > 2 { engine.rest() }
    }

    private func applyLatency() {
        let frames = latencyMilliseconds.map { Int(($0 / 1000 * TapeEngine.rate).rounded()) } ?? engine.reportedLatency
        engine.setLatency(frames: frames)
    }

    private func applyClick() { engine.setClick(settings.click, always: clickAlways) }

    private func refresh() {
        let looper = engine.looper
        mode = looper.currentMode
        modes = engine.loopers.map(\.currentMode)
        loopSeconds = looper.loopSeconds
        recordFraction = looper.recordFraction
        recordedSeconds = looper.recordedSeconds
        secondsToStart = looper.secondsToStart
        positions = looper.headPositions()
        canUndo = looper.canUndo
        braking = looper.braking
        passes = looper.passCount
        bar = engine.clock.bars.rounded(.down)
        var input: Float = 0, output: Float = 0
        for tape in engine.loopers.prefix(deck.tapes.count) {
            let peaks = tape.takePeaks()
            input = max(input, peaks.input); output = max(output, peaks.output)
        }
        inputLevel = max(input, inputLevel * 0.82)
        outputLevel = max(output, outputLevel * 0.85)
        if mode == .recording || mode == .overdubbing || waveformStale || passes != lastPasses {
            waveform = looper.waveform(bins: 180); waveformStale = false; lastPasses = passes
        }
        if recording {
            engine.drainRecording()
            recordingSeconds = Double(engine.recordedFrames) / TapeEngine.rate
            videoFrames.append(TapeVideoFrame(seconds: recordingSeconds, positions: positions, level: outputLevel,
                                              recording: mode == .recording || mode == .overdubbing))
            if engine.recordingFull { Task { await stopRecording() } }
        }
        pollPedals()
        stepJourney()
        stepGenerator()
        if engine.loopers.prefix(deck.tapes.count).allSatisfy(\.settled) { asked = nil }
        showCard()
        restWhenSilent()
    }
    @ObservationIgnored private var lastPasses = 0

    /// 84: where the heads and the record head are at this moment, for a picture drawn with the display. `refresh` reads them thirty
    /// times a second, which shows as steps.
    var headsNow: [Double] { engine.looper.headPositions() }
    var recordHeadNow: Double { engine.looper.recordFraction }

    // MARK: The big button (as a loop pedal)

    func mainAction() {
        paused.song = false
        let looper = engine.looper
        Luz.Haptics.selection()
        switch mode {
        case .empty:
            guard microphone else { error = TapeCopy.text("Allow the microphone in Settings to record, or load the demo phrase."); return }
            settings.autoStart && settings.countIn == 0 && !settings.sync ? looper.arm() : looper.record()
        case .armed, .counting: looper.stop()
        case .recording: looper.play(); waveformStale = true
        case .playing, .stopped:
            guard microphone else { playStop(); return }
            looper.overdub()
        case .overdubbing: looper.play(); waveformStale = true
        }
    }

    func playStop() {
        paused.song = false
        if mode == .playing || mode == .overdubbing { engine.looper.stop() } else { engine.looper.play() }
    }

    // MARK: 84 · Pause and Play on the lock screen and the headphones

    /// What was heard at the last Pause there: the tapes by their place, and the song if its switch was on. Play brings back exactly that,
    /// without the song when the tapes were used in the app since.
    private struct Heard { var tapes: Set<Int> = []; var song = false }
    @ObservationIgnored private var paused = Heard()
    /// What was asked there last (true is Play), until the sound card has taken it: a quick second press goes by that.
    @ObservationIgnored private var asked: Bool?
    /// How many times it was paused, so that a take still being read at a Pause stays silent like the rest.
    @ObservationIgnored private var pauses = 0
    private var shownPlaying: Bool { asked ?? (turning || engine.backingPlaying) }
    /// The places of the tapes that play, or take a layer or their first pass.
    private var heardTapes: Set<Int> {
        if let asked { return asked ? paused.tapes : [] }
        return Set(deck.tapes.indices.filter { [.playing, .overdubbing, .recording].contains(engine.loopers[$0].currentMode) })
    }

    /// Every tape and the song under them stop together. A Pause that finds nothing to remember keeps what the one before remembers.
    private func stopAll() {
        let tapes = heardTapes
        if !tapes.isEmpty || backing { paused = Heard(tapes: tapes, song: backing) }
        for place in deck.tapes.indices { engine.loopers[place].stop() }
        backing = false
        engine.playBacking(false)
        asked = false
        pauses += 1
    }
    private func playAll() {
        let loops = Set(deck.tapes.indices.filter { engine.loopers[$0].currentLoopFrames > 0 || !engine.loopers[$0].settled })
        var tapes = paused.tapes.intersection(loops)
        // Nothing is remembered, or nothing of it is left: every tape that holds a loop.
        if tapes.isEmpty && !paused.song { tapes = loops }
        paused.tapes = tapes
        for place in tapes { engine.loopers[place].play() }
        if paused.song { backing = true; engine.playBacking(true) }
        asked = tapes.isEmpty ? nil : true
    }

    func undoLayer() { engine.looper.undoLayer(); waveformStale = true }
    func restart() { engine.looper.restart() }
    func clear() { engine.looper.clear(); paused.tapes.remove(deck.selected); waveformStale = true }
    func brake(_ on: Bool) { for looper in engine.loopers { looper.setBrake(on) }; if on { Luz.Haptics.selection() } }
    /// 72 · Two reels: a loop that records all the time and slowly forgets.
    func startEcho() {
        guard microphone else { error = TapeCopy.text("Allow the microphone in Settings to record, or load the demo phrase."); return }
        engine.looper.echo()
        Luz.Haptics.selection()
    }

    func loadDemo() {
        let bars = max(1, min(4, settings.loopBeats.map { max(1, $0 / 4) } ?? 2))
        engine.looper.load(TapeDemo.phrase(rate: TapeEngine.rate, bpm: bpm, bars: bars))
        waveformStale = true
        notice = TapeCopy.text("Demo phrase: a handpan in D Kurd.")
    }

    func load(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let audio = try Self.decode(url, seconds: engine.looper.loopCapacitySeconds - 1)
            engine.looper.load(left: audio.left, right: audio.right)
            waveformStale = true
            notice = TapeCopy.format("%@ is on the tape.", url.deletingPathExtension().lastPathComponent)
        } catch { self.error = TapeCopy.text("This file could not be read as audio.") }
    }

    /// Any audio file as stereo 48 kHz, up to `seconds`.
    nonisolated static func decode(_ url: URL, seconds: Double, normalize: Bool = true) throws -> (left: [Float], right: [Float]) {
        let file = try AVAudioFile(forReading: url)
        guard let stereo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TapeEngine.rate, channels: 2, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: stereo) else { throw TapeEngineError.input }
        var left: [Float] = [], right: [Float] = []
        let limit = Int(seconds * TapeEngine.rate)
        var finished = false
        while !finished && left.count < limit {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 8_192) else { break }
            var failure: NSError?
            let status = converter.convert(to: buffer, error: &failure) { count, state in
                guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count),
                      (try? file.read(into: input, frameCount: count)) != nil, input.frameLength > 0 else { state.pointee = .endOfStream; return nil }
                state.pointee = .haveData
                return input
            }
            if status == .error || failure != nil { throw TapeEngineError.input }
            if let data = buffer.floatChannelData, buffer.frameLength > 0 {
                left.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
                right.append(contentsOf: UnsafeBufferPointer(start: data[1], count: Int(buffer.frameLength)))
            }
            finished = status == .endOfStream || buffer.frameLength == 0
        }
        guard left.count > Int(TapeEngine.rate * 0.1) else { throw TapeEngineError.input }
        left = Array(left.prefix(limit)); right = Array(right.prefix(limit))
        if normalize {
            // Peaks to about −3 dB, so a quiet file still drives the heads.
            let peak = max(left.map(abs).max() ?? 1, right.map(abs).max() ?? 1)
            if peak > 0.001 { let gain = min(8, 0.7 / peak); left = left.map { $0 * gain }; right = right.map { $0 * gain } }
        }
        return (left, right)
    }

    // MARK: 72 · Any track of the song as the tape

    /// Audio takes of the song, newest first, by track name.
    var songSources: [(id: UUID, title: String)] {
        let project = session.project
        var result: [(UUID, String)] = []
        for track in project.audioTracks ?? [] {
            for clip in track.clips { result.append((clip.assetID, track.name)) }
        }
        var seen = Set<UUID>()
        return result.filter { seen.insert($0.0).inserted }.map { (id: $0.0, title: $0.1) }
    }
    /// MIDI tracks that can be rendered through their instrument.
    var instrumentSources: [(id: UUID, title: String)] {
        session.project.tracks.map { (id: $0.id, title: $0.displayName) }
    }

    func loadTake(_ assetID: UUID, title: String) async {
        guard let url = session.tapeSourceURL(assetID) else { error = TapeCopy.text("This file could not be read as audio."); return }
        working = true
        defer { working = false }
        let seconds = engine.looper.loopCapacitySeconds - 1, before = pauses
        do {
            let audio = try await Task.detached(priority: .userInitiated) { try Self.decode(url, seconds: seconds) }.value
            put(audio, since: before)
            notice = TapeCopy.format("%@ is on the tape.", title)
        } catch { self.error = TapeCopy.text("This file could not be read as audio.") }
    }

    func loadTrack(_ trackID: UUID, title: String) async {
        working = true
        defer { working = false }
        let bars = max(1, min(16, settings.loopBeats.map { max(1, $0 / 4) } ?? 4)), before = pauses
        do {
            let url = try await session.renderTapeSource(track: trackID, bars: bars)
            let seconds = engine.looper.loopCapacitySeconds - 1
            let audio = try await Task.detached(priority: .userInitiated) { try Self.decode(url, seconds: seconds) }.value
            try? FileManager.default.removeItem(at: url)
            put(audio, since: before)
            notice = TapeCopy.format("%@ is on the tape.", title)
        } catch { self.error = error.localizedDescription }
    }

    /// What was read or rendered comes onto the tape and plays at once. 84: when the lock screen has paused since it was asked for, it waits
    /// for Play with the other tapes.
    private func put(_ audio: (left: [Float], right: [Float]), since before: Int) {
        engine.looper.load(left: audio.left, right: audio.right)
        if pauses != before, !shownPlaying { engine.looper.stop(); paused.tapes.insert(deck.selected) }
        waveformStale = true
    }

    // MARK: 72 · The song underneath

    func setBacking(_ on: Bool) async {
        paused.song = false
        backing = on
        if !on { engine.playBacking(false); return }
        if !backingReady {
            // 84: it is being prepared already and starts by itself.
            guard !backingWorking else { return }
            backingWorking = true
            defer { backingWorking = false }
            do {
                let rendered = try await session.renderTapeBacking(maximumSeconds: 180)
                let audio = try await Task.detached(priority: .userInitiated) { try Self.decode(rendered.url, seconds: 180, normalize: false) }.value
                try? FileManager.default.removeItem(at: rendered.url)
                let origin = Int((Double(rendered.startTick) / Double(ppq) * 60 / bpm * TapeEngine.rate).rounded())
                await engine.setBacking(left: audio.left, right: audio.right, originFrames: origin, level: backingLevel)
                backingReady = true
            } catch {
                backing = false
                paused.song = false
                self.error = error.localizedDescription
                return
            }
            // 84: the lock screen has paused meanwhile: it stays silent until Play.
            guard backing else { return }
        }
        engine.playBacking(true)
    }

    // MARK: 72 · Latency

    func calibrate() async {
        guard microphone, !calibrating else { error = TapeCopy.text("Allow the microphone in Settings to record, or load the demo phrase."); return }
        calibrating = true
        defer { calibrating = false }
        let rate = TapeEngine.rate
        guard let heard = await engine.measureLatency(clicks: TapeLatencyProbe.click(rate: rate), times: TapeLatencyProbe.clickTimes(rate: rate)) else { return }
        let result = TapeLatencyProbe.measure(recording: heard, rate: rate)
        if let ms = result.milliseconds {
            latencyMilliseconds = ms
            notice = TapeCopy.format("Latency measured: %d ms. New layers land on the beat.", Int(ms.rounded()))
        } else {
            error = TapeCopy.text("The microphone did not hear the clicks. Turn the volume up, take the headphones off for the test and try again.")
        }
    }

    // MARK: 72 · Tapes

    func selectTape(_ index: Int) { deck.selected = index; Luz.Haptics.selection() }
    func addTape() { deck.addTape(); Luz.Haptics.selection() }
    func removeTape(_ index: Int) {
        let heard = heardTapes
        engine.loopers[index].clear()
        // The tapes after it move down: their audio moves with them. 84: one that stood still stands still there as well.
        for i in index..<(deck.tapes.count - 1) {
            let next = engine.loopers[i + 1].loopStereo()
            guard !next.left.isEmpty else { engine.loopers[i].clear(); continue }
            engine.loopers[i].load(left: next.left, right: next.right)
            if !heard.contains(i + 1) { engine.loopers[i].stop() }
        }
        engine.loopers[deck.tapes.count - 1].clear()
        paused.tapes = Set(paused.tapes.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 })
        deck.removeTape(index)
    }
    func toggleMute(_ index: Int) { deck.muted[index].toggle() }

    // MARK: 72 · Tempo

    /// The bpm the saved tapes were recorded at, when it differs from the song's now.
    private(set) var restoredBPM: Double?
    var tempoChanged: Bool { restoredBPM.map { abs($0 - bpm) > 0.01 } ?? false }

    /// Like a tape machine: the loop is sped up or slowed to the song's tempo (its pitch moves with it).
    func fitToTempo() {
        guard let old = restoredBPM, old > 0 else { return }
        let ratio = old / bpm
        for (index, looper) in engine.loopers.prefix(deck.tapes.count).enumerated() {
            let audio = looper.loopStereo()
            guard !audio.left.isEmpty else { continue }
            let length = max(64, Int((Double(audio.left.count) * ratio).rounded()))
            func resample(_ x: [Float]) -> [Float] {
                (0..<length).map { i in
                    let at = Double(i) / ratio
                    let i0 = min(x.count - 1, Int(at)), i1 = min(x.count - 1, i0 + 1)
                    let f = Float(at - Double(i0))
                    return x[i0] + (x[i1] - x[i0]) * f
                }
            }
            looper.load(left: resample(audio.left), right: resample(audio.right))
            _ = index
        }
        restoredBPM = bpm
        waveformStale = true
        notice = TapeCopy.text("The tapes play at the song's tempo now.")
    }

    private static var tapeFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tape", isDirectory: true)
    }

    /// The tapes stay for the next time the screen opens (with the tempo they were made at).
    private func storeTapes() {
        let folder = Self.tapeFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var any = false
        for index in 0..<TapeDeck.maximumTapes {
            let url = folder.appendingPathComponent("tape-\(index).caf")
            try? FileManager.default.removeItem(at: url)
            guard index < deck.tapes.count else { continue }
            let audio = engine.loopers[index].loopStereo()
            guard !audio.left.isEmpty, let file = try? Self.write(left: audio.left, right: audio.right) else { continue }
            try? FileManager.default.moveItem(at: file.url, to: url)
            any = true
        }
        let meta = folder.appendingPathComponent("tapes.json")
        if any, let data = try? JSONEncoder().encode(["bpm": restoredBPM ?? bpm]) { try? data.write(to: meta) } else { try? FileManager.default.removeItem(at: meta) }
    }

    private func restoreTapes() {
        let folder = Self.tapeFolder
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("tapes.json")),
              let meta = try? JSONDecoder().decode([String: Double].self, from: data), let saved = meta["bpm"] else { return }
        for index in 0..<deck.tapes.count {
            let url = folder.appendingPathComponent("tape-\(index).caf")
            guard FileManager.default.fileExists(atPath: url.path),
                  let audio = try? Self.decode(url, seconds: engine.loopers[index].loopCapacitySeconds, normalize: false) else { continue }
            engine.loopers[index].load(left: audio.left, right: audio.right)
        }
        restoredBPM = saved
        waveformStale = true
    }

    // MARK: Presets, scenes, surprise

    func apply(_ preset: TapePreset) {
        var next = preset.settings
        let keep = settings
        next.bars = keep.bars; next.beats = keep.beats; next.autoStart = keep.autoStart; next.threshold = keep.threshold
        next.monitor = keep.monitor; next.countIn = keep.countIn; next.click = keep.click; next.sync = keep.sync; next.closeOn = keep.closeOn
        if snapToKey { next = TapeHarmony.snapped(next, scale: scale) }
        sceneA = nil; sceneB = nil
        withAnimation(.snappy) { settings = next }
        presetName = preset.title
        Luz.Haptics.selection()
        if preset == .fripp, mode == .empty, microphone { notice = TapeCopy.text("Two reels: tap ∞ and play. Every pass layers onto the last one and slowly fades.") }
    }

    func apply(_ preset: TapeUserPreset) {
        sceneA = nil; sceneB = nil
        var next = preset.settings
        let keep = settings
        next.bars = keep.bars; next.beats = keep.beats; next.autoStart = keep.autoStart; next.threshold = keep.threshold
        next.monitor = keep.monitor; next.countIn = keep.countIn; next.click = keep.click; next.sync = keep.sync
        withAnimation(.snappy) { settings = next }
        presetName = preset.name
    }

    func surprise() {
        surpriseSeed &+= 0x9E37
        sceneA = nil; sceneB = nil
        var next = settings.surprise(seed: surpriseSeed)
        if snapToKey { next = TapeHarmony.snapped(next, scale: scale) }
        withAnimation(.snappy) { settings = next }
        presetName = TapeCopy.text("Surprise")
        Luz.Haptics.selection()
    }

    func savePreset() {
        let name = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        userPresets.insert(TapeUserPreset(id: UUID(), name: String(name.prefix(40)), settings: settings, created: Date()), at: 0)
        userPresets = Array(userPresets.prefix(24))
        persistPresets()
        presetName = name; newPresetName = ""
        notice = TapeCopy.text("Preset saved.")
    }

    func delete(_ preset: TapeUserPreset) { userPresets.removeAll { $0.id == preset.id }; persistPresets() }
    private func persistPresets() { if let data = try? JSONEncoder().encode(userPresets) { UserDefaults.standard.set(data, forKey: Self.presetsKey) } }

    /// A link that opens these knobs in anyone's La Grilla.
    var shareLink: URL { TapePresetCode.link(settings, name: presetName ?? TapeCopy.text("My tape")) }

    /// A preset from a link: it plays at once and can be kept.
    func importShared(name: String, settings shared: TapeSettings) {
        sceneA = nil; sceneB = nil
        var next = shared
        let keep = settings
        next.bars = keep.bars; next.beats = keep.beats; next.autoStart = keep.autoStart; next.threshold = keep.threshold; next.monitor = keep.monitor
        settings = next
        presetName = name
        if !userPresets.contains(where: { $0.name == name && $0.settings == shared }) {
            userPresets.insert(TapeUserPreset(id: UUID(), name: String(name.prefix(40)), settings: shared, created: Date()), at: 0)
            persistPresets()
        }
        notice = TapeCopy.format("Preset “%@” from a link is on the tape and in your presets.", name)
    }

    func storeScene(_ b: Bool) {
        if b { sceneB = settings } else { sceneA = settings }
        Luz.Haptics.selection()
        if sceneA != nil, sceneB != nil { morph = b ? 1 : 0 }
    }

    func nextScene() {
        guard sceneA != nil, sceneB != nil else { return }
        withAnimation(.easeInOut(duration: 0.6)) { morph = morph < 0.5 ? 1 : 0 }
    }

    // MARK: 72 · The journey from A to B

    func startJourney() {
        guard sceneA != nil, sceneB != nil else { notice = TapeCopy.text("Store scene A and scene B first."); return }
        journeyRunning = true
        journeyStarted = Date()
        Luz.Haptics.selection()
    }
    func stopJourney() { journeyRunning = false }

    private func stepJourney() {
        guard journeyRunning, sceneA != nil, sceneB != nil else { return }
        let step = journey.position(elapsed: Date().timeIntervalSince(journeyStarted))
        if abs(step.t - morph) > 0.002 { morph = step.t }
        if step.finished { journeyRunning = false }
    }
    var journeyProgress: Double {
        guard journeyRunning else { return 0 }
        return min(1, Date().timeIntervalSince(journeyStarted) / (journey.minutes * 60))
    }

    // MARK: 72 · The tape that plays by itself

    func startGenerator() {
        generator.on = true
        generator.seed = UInt64(Date().timeIntervalSince1970 * 1000)
        generatorRunning = true
        generatorSteps = 0
        generatorStarted = Date()
        sceneA = nil; sceneB = nil
        Luz.Haptics.selection()
    }
    func stopGenerator() { generatorRunning = false; generator.on = false }

    private func stepGenerator() {
        guard generatorRunning else { return }
        let elapsed = Date().timeIntervalSince(generatorStarted)
        if generator.finished(elapsed: elapsed) { stopGenerator(); notice = TapeCopy.text("The tape finished playing by itself."); return }
        let due = generator.step(elapsed: elapsed)
        while generatorSteps < due {
            generatorSteps += 1
            let next = settings.mutated(seed: generator.seed &+ UInt64(generatorSteps), amount: generator.amount, scale: snapToKey ? scale : nil)
            withAnimation(.easeInOut(duration: 1.2)) { settings = next }
            presetName = nil
        }
    }
    var generatorRemaining: Double {
        guard generatorRunning else { return 0 }
        return max(0, generator.minutes * 60 - Date().timeIntervalSince(generatorStarted))
    }

    // MARK: 72 · Claude as the sound designer

    func askClaude(_ text: String? = nil) async {
        let request = (text ?? claudeRequest).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !claudeWorking else { return }
        claudeWorking = true
        defer { claudeWorking = false }
        let input = TapeTask.Input(request: request, settings: settings, bpm: bpm, keyName: session.project.keyName, scale: scale,
                                   language: ClaudeRunner.language)
        do {
            let outcome: ClaudeOutcome<TapeAdvice>
            do {
                outcome = try await ClaudeRunner.run(TapeTask.self, input: input, settings: ClaudeSettings.load())
            } catch let failure as ClaudeTaskError where failure == .notConfigured {
                guard let offline = try ClaudeRunner.offline(TapeTask.self, input: input) else { throw failure }
                outcome = offline
            } catch is ClaudeConnectionError {
                guard let offline = try ClaudeRunner.offline(TapeTask.self, input: input) else { throw ClaudeConnectionError.offline }
                outcome = offline
            }
            beforeClaude = settings
            withAnimation(.snappy) { settings = outcome.result.output.settings }
            presetName = nil
            claudeSummary = outcome.result.output.summary
            claudeChanges = outcome.result.output.changes
            switch outcome.source {
            case .claude: claudeSource = TapeCopy.text("Claude")
            case .offline: claudeSource = TapeCopy.text("On this iPhone (no network)")
            case .fixture: claudeSource = TapeCopy.text("Claude")
            }
            claudeRequest = ""
        } catch let failure as ClaudeTaskError {
            if case .consent = failure { needsConsent = true } else { error = failure.localizedDescription }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func allowClaude() async {
        AIConsent.grant(TapeTask.profile.scopes)
        needsConsent = false
        await askClaude()
    }

    func undoClaude() {
        guard let before = beforeClaude else { return }
        withAnimation(.snappy) { settings = before }
        beforeClaude = nil; claudeSummary = nil; claudeChanges = []
    }

    // MARK: 72 · Hands free

    func keyPress(_ name: String, down: Bool) -> Bool {
        let input = TapePedalInput.key(name)
        if down, let learn = learning { pedalMap.learn(input, gesture: learn.gesture, action: learn.action); finishLearning(input); return true }
        guard pedalMap.binds(input) else { return false }
        press(input, down: down)
        return true
    }

    private func midiPedal(channel: Int, controller: Int, value: Int) -> Bool {
        let input = TapePedalInput.midiCC(channel: channel, controller: controller)
        let down = TapePedalMap.isPress(value: value)
        if down, let learn = learning {
            pedalMap.learn(input, gesture: learn.gesture, action: learn.action); finishLearning(input); return true
        }
        guard pedalMap.binds(input) else { return false }
        press(input, down: down)
        return true
    }

    private func press(_ input: TapePedalInput, down: Bool) {
        var reader = readers[input] ?? TapePedalGestureReader(immediateSingle: pedalMap.action(for: input, gesture: .single) == .main)
        let now = Date().timeIntervalSinceReferenceDate
        let gestures = down ? reader.press(at: now) : reader.release(at: now)
        readers[input] = reader
        for gesture in gestures { fire(input, gesture) }
    }

    private func pollPedals() {
        let now = Date().timeIntervalSinceReferenceDate
        for (input, var reader) in readers {
            let gestures = reader.poll(at: now)
            readers[input] = reader
            for gesture in gestures { fire(input, gesture) }
        }
    }

    private func fire(_ input: TapePedalInput, _ gesture: TapePedalGesture) {
        guard let action = pedalMap.action(for: input, gesture: gesture) else { return }
        lastPedal = TapeCopy.text(action.title)
        perform(action)
    }

    func perform(_ action: TapePedalAction) {
        switch action {
        case .main: mainAction()
        case .undo: undoLayer()
        case .stop: playStop()
        case .clear: clear()
        case .brake: brake(!braking)
        case .nextScene: nextScene()
        case .nextTape: if deck.tapes.count > 1 { selectTape((deck.selected + 1) % deck.tapes.count) }
        case .nextPreset:
            let all = TapePreset.allCases
            let index = all.firstIndex { $0.title == presetName }.map { ($0 + 1) % all.count } ?? 0
            apply(all[index])
        case .capture: Task { recording ? await stopRecording() : startRecording() }
        }
    }

    func startLearning(_ action: TapePedalAction, gesture: TapePedalGesture) { learning = TapePedalLearn(action: action, gesture: gesture) }
    private func finishLearning(_ input: TapePedalInput) {
        learning = nil
        persistPedals()
        notice = TapeCopy.format("Pedal set: %@.", TapeKeys.title(input))
        Luz.Haptics.selection()
    }
    func resetPedals() { pedalMap.reset(); persistPedals() }
    private func persistPedals() { if let data = try? JSONEncoder().encode(pedalMap) { UserDefaults.standard.set(data, forKey: Self.pedalsKey) } }

    // MARK: Heads

    func binding<T>(_ key: WritableKeyPath<TapeHead, T>, head: Int? = nil) -> Binding<T> {
        let index = head ?? selectedHead
        return Binding(get: { self.settings.heads[index][keyPath: key] },
                       set: { self.settings.heads[index][keyPath: key] = $0; self.presetName = nil })
    }

    func global<T>(_ key: WritableKeyPath<TapeSettings, T>) -> Binding<T> {
        Binding(get: { self.settings[keyPath: key] }, set: { self.settings[keyPath: key] = $0; self.presetName = nil })
    }

    func toggle(head index: Int) { settings.heads[index].on.toggle(); Luz.Haptics.selection() }

    // MARK: Recording the performance

    func startRecording() {
        guard anyLoop || microphone else { return }
        do {
            try engine.startRecording(minutes: 30)
            recording = true; recordingSeconds = 0; performance = nil; videoURL = nil
            videoFrames = []
            recordingStarted = Date()
            recordingWaveform = waveform
            // In the song: where the grid is, when the song plays underneath.
            recordingTick = backing && engine.backingPlaying ? max(0, Int((engine.clock.bars * Double(barTicks)).rounded())) : 0
            ScreenAwake.hold(.tape, true)
            Luz.Haptics.selection()
        } catch { self.error = error.localizedDescription }
    }

    func stopRecording() async {
        guard recording else { return }
        recording = false
        ScreenAwake.hold(.tape, stage)
        guard let file = await engine.stopRecording() else { return }
        let seconds = Double(file.frames) / TapeEngine.rate
        guard seconds > 0.5 else { try? FileManager.default.removeItem(at: file.url); return }
        performance = TapePerformance(file: file, seconds: seconds, tick: recordingTick, frames: videoFrames,
                                      waveform: recordingWaveform, heads: settings.heads.filter(\.on).count)
    }

    func keepPerformance() async {
        guard let take = performance else { return }
        working = true
        defer { working = false }
        let name = presetName.map { TapeCopy.format("Tape · %@", TapeCopy.text($0)) } ?? TapeCopy.text(TapeTake.trackName)
        if await session.keepTapeTakes([(take.file, name)], projectID: session.project.id, at: take.tick) {
            performance = nil
            notice = TapeCopy.text("On its own track in the song. It plays in backing mode too.")
        }
    }

    func discardPerformance() {
        if let take = performance { try? FileManager.default.removeItem(at: take.file.url) }
        performance = nil; videoURL = nil
    }

    /// A vertical video of the performance: the ring turning, the heads moving, the sound.
    func makeVideo() async {
        guard let take = performance else { return }
        videoProgress = 0
        defer { videoProgress = nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TapeVideo-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("La Grilla tape.mp4")
        let title = presetName.map { TapeCopy.text($0) } ?? TapeCopy.text("Tape")
        do {
            try await TapeVideoExporter.encode(audio: take.file.url, frames: take.frames, waveform: take.waveform, title: title,
                                               to: url) { [weak self] value in
                Task { @MainActor in self?.videoProgress = value }
            }
            videoURL = url
        } catch { self.error = TapeCopy.text("The video could not be made.") }
    }

    // MARK: Printing the loop

    func printLoop() async {
        let audio = engine.looper.loopStereo()
        guard !audio.left.isEmpty else { return }
        working = true
        defer { working = false }
        let settings = self.settings
        let frames = TapeTake.frames(bars: printBars, bpm: bpm, rate: TapeEngine.rate)
        let base = presetName.map { TapeCopy.format("Tape · %@", TapeCopy.text($0)) } ?? TapeCopy.text(TapeTake.trackName)
        var files: [(TakeFileInfo, String)] = []
        do {
            if printStems {
                // One track per head that sounds: each on its own, as it plays in the mix.
                for index in settings.heads.indices where settings.heads[index].on {
                    let solo = settings.solo(head: index)
                    let printed = await Task.detached(priority: .userInitiated) {
                        TapeLooper.render(left: audio.left, right: audio.right, settings: solo, rate: TapeEngine.rate, frames: frames)
                    }.value
                    let file = try await Task.detached(priority: .userInitiated) { try Self.write(left: printed.left, right: printed.right) }.value
                    files.append((file, TapeCopy.format("%@ · head %d", base, index + 1)))
                }
            } else {
                let printed = await Task.detached(priority: .userInitiated) {
                    TapeLooper.render(left: audio.left, right: audio.right, settings: settings, rate: TapeEngine.rate, frames: frames)
                }.value
                files.append((try await Task.detached(priority: .userInitiated) { try Self.write(left: printed.left, right: printed.right) }.value, base))
            }
        } catch { self.error = error.localizedDescription; return }
        if await session.keepTapeTakes(files, projectID: session.project.id, at: 0) {
            notice = files.count > 1 ? TapeCopy.format("%d tracks in the song, one per head.", files.count)
                                     : TapeCopy.text("On its own track in the song. It plays in backing mode too.")
        }
    }

    nonisolated static func write(left: [Float], right: [Float]) throws -> TakeFileInfo {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tape-\(UUID().uuidString).caf")
        let count = min(left.count, right.count)
        let writer = try CAFInt24Writer(url: url, rate: Int(TapeEngine.rate), channels: 2, maximumFrames: Int64(count) + 1)
        try left.withUnsafeBufferPointer { l in
            try right.withUnsafeBufferPointer { r in
                try writer.append(planar: [l.baseAddress!, r.baseAddress!], count: count)
            }
        }
        return try writer.finish()
    }
}

/// A pedal being taught: the next press of any pedal does `action` on `gesture`.
struct TapePedalLearn: Equatable {
    var action: TapePedalAction
    var gesture: TapePedalGesture
}

extension TapeLooper {
    /// How long this tape can be, in seconds.
    var loopCapacitySeconds: Double { Double(capacity) / rate }
}

extension TapePedalMap {
    /// True when any gesture of this pedal or key does something.
    func binds(_ input: TapePedalInput) -> Bool {
        TapePedalGesture.allCases.contains { action(for: input, gesture: $0) != nil }
    }
}
