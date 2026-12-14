import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import MusicDomain

// MARK: - 71 · «Лента»: the tape loop with four heads
//
// A stage-dark screen: a ring of tape with the phrase drawn round it, four glowing heads running over their windows,
// one big button that does what a loop pedal does (record, close the loop, layer, play), presets, "surprise me",
// two scenes to morph between, per-head knobs, the tape's own knobs, and two ways to keep the result in the song:
// print some bars of the loop, or capture the performance with every knob moved live.

/// Strings of the tape (the Tape table, RU and EN).
enum TapeCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Tape", comment: "Tape loop") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), arguments: arguments) }
}

/// The four head colours, kept the same everywhere (ring, tabs, cards).
enum TapePalette {
    static let heads: [Color] = [Color(red: 1, green: 0.47, blue: 0.36), Color(red: 1, green: 0.78, blue: 0.32),
                                 Color(red: 0.32, green: 0.86, blue: 0.8), Color(red: 0.66, green: 0.56, blue: 1)]
    static let record = Color(red: 1, green: 0.25, blue: 0.3)
    static let tape = Color(red: 0.93, green: 0.84, blue: 0.7)
    static let ink = Color(red: 0.95, green: 0.93, blue: 0.9)
    static let dim = Color(red: 0.62, green: 0.6, blue: 0.62)
    static let card = Color(red: 0.12, green: 0.11, blue: 0.13)
    static let well = Color(red: 0.08, green: 0.075, blue: 0.09)
    static let background = LinearGradient(colors: [Color(red: 0.1, green: 0.07, blue: 0.09), Color(red: 0.04, green: 0.04, blue: 0.06)],
                                           startPoint: .top, endPoint: .bottom)
}

/// A preset the musician saved.
struct TapeUserPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var settings: TapeSettings
}

@MainActor @Observable final class TapeLooperModel {
    unowned let session: Session
    let engine = TapeEngine()
    var settings: TapeSettings { didSet { if settings != oldValue { push() } } }
    var selectedHead = 0
    var presetName: String?
    // Scenes and the morph between them.
    var sceneA: TapeSettings?
    var sceneB: TapeSettings?
    var morph = 0.0 { didSet { if let a = sceneA, let b = sceneB { settings = TapeSettings.blend(a, b, morph) } } }
    // Readouts (30 times a second).
    private(set) var mode: TapeLooper.Mode = .empty
    private(set) var loopSeconds = 0.0
    private(set) var recordFraction = 0.0
    private(set) var recordedSeconds = 0.0
    private(set) var positions: [Double] = [0, 0, 0, 0]
    private(set) var waveform: [Float] = Array(repeating: 0, count: 180)
    private(set) var inputLevel: Float = 0
    private(set) var outputLevel: Float = 0
    private(set) var canUndo = false
    private(set) var braking = false
    // Recording the performance.
    private(set) var capturing = false
    private(set) var captureSeconds = 0.0
    var pendingCapture: (left: [Float], right: [Float])?
    // Keeping in the song.
    var printBars = 8
    private(set) var working = false
    var error: String?
    var notice: String?
    var microphone = false
    var inputGain = 1.0 { didSet { engine.looper.setInputGain(inputGain) } }
    var userPresets: [TapeUserPreset] = []
    var importing = false
    var naming = false
    var newPresetName = ""
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var surpriseSeed = UInt64(Date().timeIntervalSince1970)
    private static let lastKey = "tape.settings.v1", presetsKey = "tape.presets.v1"

    init(session: Session) {
        self.session = session
        let saved = UserDefaults.standard.data(forKey: Self.lastKey).flatMap { try? JSONDecoder().decode(TapeSettings.self, from: $0) }
        settings = saved ?? TapePreset.phasing.settings
        presetName = saved == nil ? TapePreset.phasing.title : nil
        userPresets = (UserDefaults.standard.data(forKey: Self.presetsKey).flatMap { try? JSONDecoder().decode([TapeUserPreset].self, from: $0) }) ?? []
    }

    var bpm: Double { session.project.bpm }
    var loopFrames: Int? { settings.loopFrames(bpm: bpm, rate: TapeEngine.rate) }
    var hasLoop: Bool { loopSeconds > 0 }

    // MARK: Lifecycle

    func begin() async {
        push()
        let arguments = ProcessInfo.processInfo.arguments
        let demo = arguments.contains("--tape-demo")
        var allowed = false
        if !demo { allowed = await MicrophoneAccess.request() }
        do { try engine.start(microphone: allowed) } catch { self.error = error.localizedDescription }
        microphone = engine.microphone
        if demo { loadDemo() }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    func end() {
        timer?.cancel(); timer = nil
        if engine.looper.isCapturing { engine.looper.stopCapture() }
        engine.shutdown(restoring: session.audio)
        save()
    }

    private func push() {
        engine.looper.apply(settings)
        engine.looper.setLength(frames: loopFrames)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.lastKey) }
    }

    private func refresh() {
        let looper = engine.looper
        mode = looper.currentMode
        loopSeconds = looper.loopSeconds
        recordFraction = looper.recordFraction
        recordedSeconds = looper.recordedSeconds
        positions = looper.headPositions()
        canUndo = looper.canUndo
        braking = looper.braking
        let peaks = looper.takePeaks()
        inputLevel = max(peaks.input, inputLevel * 0.82)
        outputLevel = max(peaks.output, outputLevel * 0.85)
        if mode == .recording || mode == .overdubbing || waveformStale { waveform = looper.waveform(bins: 180); waveformStale = false }
        if capturing {
            captureSeconds = looper.capturedSeconds
            if looper.captureFull { stopCapture() }
        }
    }
    @ObservationIgnored private var waveformStale = true

    // MARK: The big button (as a loop pedal)

    func mainAction() {
        let looper = engine.looper
        Luz.Haptics.selection()
        switch mode {
        case .empty:
            guard microphone else { error = TapeCopy.text("Allow the microphone in Settings to record, or load the demo phrase."); return }
            settings.autoStart ? looper.arm() : looper.record()
        case .armed: looper.stop()
        case .recording: looper.play(); waveformStale = true
        case .playing, .stopped:
            guard microphone else { playStop(); return }
            looper.overdub()
        case .overdubbing: looper.play(); waveformStale = true
        }
    }

    func playStop() { mode == .playing || mode == .overdubbing ? engine.looper.stop() : engine.looper.play() }
    func undoLayer() { engine.looper.undoLayer(); waveformStale = true }
    func restart() { engine.looper.restart() }
    func clear() { engine.looper.clear(); waveformStale = true; pendingCapture = nil }
    func brake(_ on: Bool) { engine.looper.setBrake(on); if on { Luz.Haptics.selection() } }

    func loadDemo() {
        engine.looper.load(TapeDemo.phrase(rate: TapeEngine.rate, bpm: bpm, bars: max(1, min(4, settings.bars == 0 ? 2 : settings.bars))))
        waveformStale = true
        notice = TapeCopy.text("Demo phrase: a handpan in D Kurd.")
    }

    func load(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let samples = try Self.decode(url, seconds: 44)
            engine.looper.load(samples)
            waveformStale = true
            notice = TapeCopy.format("%@ is on the tape.", url.deletingPathExtension().lastPathComponent)
        } catch { self.error = TapeCopy.text("This file could not be read as audio.") }
    }

    /// Any audio file as mono 48 kHz, up to `seconds`.
    nonisolated static func decode(_ url: URL, seconds: Double) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TapeEngine.rate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: mono) else { throw TapeEngineError.input }
        var out: [Float] = []
        let limit = Int(seconds * TapeEngine.rate)
        var finished = false
        while !finished && out.count < limit {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 8_192) else { break }
            var failure: NSError?
            let status = converter.convert(to: buffer, error: &failure) { count, state in
                guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count),
                      (try? file.read(into: input, frameCount: count)) != nil, input.frameLength > 0 else { state.pointee = .endOfStream; return nil }
                state.pointee = .haveData
                return input
            }
            if status == .error || failure != nil { throw TapeEngineError.input }
            if let data = buffer.floatChannelData, buffer.frameLength > 0 { out.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))) }
            finished = status == .endOfStream || buffer.frameLength == 0
        }
        guard out.count > Int(TapeEngine.rate * 0.1) else { throw TapeEngineError.input }
        // Peaks to about −3 dB, so a quiet file still drives the heads.
        let peak = out.map(abs).max() ?? 1
        if peak > 0.001 { let gain = min(8, 0.7 / peak); out = out.map { $0 * gain } }
        return Array(out.prefix(limit))
    }

    // MARK: Presets, scenes, surprise

    func apply(_ preset: TapePreset) {
        var next = preset.settings
        next.bars = settings.bars; next.autoStart = settings.autoStart; next.threshold = settings.threshold; next.monitor = settings.monitor
        sceneA = nil; sceneB = nil
        withAnimation(.snappy) { settings = next }
        presetName = preset.title
        Luz.Haptics.selection()
    }

    func apply(_ preset: TapeUserPreset) {
        sceneA = nil; sceneB = nil
        withAnimation(.snappy) { settings = preset.settings }
        presetName = preset.name
    }

    func surprise() {
        surpriseSeed &+= 0x9E37
        sceneA = nil; sceneB = nil
        withAnimation(.snappy) { settings = settings.surprise(seed: surpriseSeed) }
        presetName = TapeCopy.text("Surprise")
        Luz.Haptics.selection()
    }

    func savePreset() {
        let name = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        userPresets.insert(TapeUserPreset(name: String(name.prefix(40)), settings: settings), at: 0)
        userPresets = Array(userPresets.prefix(24))
        persistPresets()
        presetName = name; newPresetName = ""
        notice = TapeCopy.text("Preset saved.")
    }

    func delete(_ preset: TapeUserPreset) { userPresets.removeAll { $0.id == preset.id }; persistPresets() }
    private func persistPresets() { if let data = try? JSONEncoder().encode(userPresets) { UserDefaults.standard.set(data, forKey: Self.presetsKey) } }

    func storeScene(_ b: Bool) {
        if b { sceneB = settings } else { sceneA = settings }
        Luz.Haptics.selection()
        if sceneA != nil, sceneB != nil { morph = b ? 1 : 0 }
    }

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

    // MARK: Keeping it in the song

    func startCapture() {
        guard hasLoop else { return }
        engine.looper.beginCapture(seconds: TapeTake.maximumSeconds)
        capturing = true; captureSeconds = 0; pendingCapture = nil
        Luz.Haptics.selection()
    }

    func stopCapture() {
        guard capturing else { return }
        engine.looper.stopCapture()
        capturing = false
        Task {
            // The audio thread finishes the buffer it was writing.
            try? await Task.sleep(for: .milliseconds(80))
            let take = engine.looper.captured()
            engine.looper.releaseCapture()
            pendingCapture = take.left.count > Int(TapeEngine.rate * 0.5) ? take : nil
        }
    }

    func keepCapture() async {
        guard let take = pendingCapture else { return }
        if await keep(left: take.left, right: take.right) { pendingCapture = nil }
    }

    func printLoop() async {
        let samples = engine.looper.loopSamples()
        guard !samples.isEmpty else { return }
        working = true
        let settings = self.settings
        let frames = TapeTake.frames(bars: printBars, bpm: bpm, rate: TapeEngine.rate)
        let printed = await Task.detached(priority: .userInitiated) {
            TapeLooper.render(samples, settings: settings, rate: TapeEngine.rate, frames: frames)
        }.value
        working = false
        _ = await keep(left: printed.left, right: printed.right)
    }

    private func keep(left: [Float], right: [Float]) async -> Bool {
        working = true
        defer { working = false }
        let projectID = session.project.id
        do {
            let file = try await Task.detached(priority: .userInitiated) { try Self.write(left: left, right: right) }.value
            let name = presetName.map { TapeCopy.format("Tape · %@", TapeCopy.text($0)) } ?? TapeCopy.text(TapeTake.trackName)
            let kept = await session.keepTapeTake(file, projectID: projectID, name: name)
            if kept { notice = TapeCopy.text("On its own track in the song. It plays in backing mode too.") }
            return kept
        } catch { self.error = error.localizedDescription; return false }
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

// MARK: - The screen

struct TapeLooperView: View {
    let session: Session
    @State private var model: TapeLooperModel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            TapePalette.background.ignoresSafeArea()
            if let model {
                TapeLooperContent(model: model, close: close)
            } else {
                ProgressView().tint(TapePalette.tape)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if model == nil {
                let created = TapeLooperModel(session: session)
                model = created
                await created.begin()
            }
        }
        .onDisappear { model?.end() }
        .accessibilityIdentifier("tape.screen")
    }

    private func close() { session.sheet = nil }
}

private struct TapeLooperContent: View {
    @Bindable var model: TapeLooperModel
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                TapeHeader(model: model, close: close)
                TapeRingView(model: model)
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 8)
                TapeTransport(model: model)
                if let notice = model.notice { TapeNotice(text: notice) { model.notice = nil } }
                TapePresetStrip(model: model)
                TapeHeadsPanel(model: model)
                TapeScenesPanel(model: model)
                TapeGlobalPanel(model: model)
                TapeKeepPanel(model: model)
                Text(verbatim: TapeCopy.text("Everything happens on this phone: the sound never leaves it."))
                    .font(.caption).foregroundStyle(TapePalette.dim).multilineTextAlignment(.center).padding(.bottom, 24)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .alert(TapeCopy.text("Tape"), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: { Text(verbatim: model.error ?? "") }
        .alert(TapeCopy.text("Save preset"), isPresented: $model.naming) {
            TextField(TapeCopy.text("Name"), text: $model.newPresetName)
            Button(TapeCopy.text("Save")) { model.savePreset() }
            Button(TapeCopy.text("Cancel"), role: .cancel) {}
        }
        .fileImporter(isPresented: $model.importing, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result { model.load(url) }
        }
    }
}

// MARK: Header

private struct TapeHeader: View {
    @Bindable var model: TapeLooperModel
    let close: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: close) {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 40, height: 40)
            }
            .buttonStyle(.glass).accessibilityLabel(TapeCopy.text("Close")).accessibilityIdentifier("tape.close")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: TapeCopy.text("Tape")).font(.title2.weight(.bold)).foregroundStyle(TapePalette.ink)
                Text(verbatim: subtitle).font(.caption.monospacedDigit()).foregroundStyle(TapePalette.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            TapeMeter(level: model.inputLevel, color: model.microphone ? TapePalette.heads[2] : TapePalette.dim, symbol: model.microphone ? "mic.fill" : "mic.slash")
                .accessibilityLabel(TapeCopy.text("Microphone level"))
            Menu {
                Button(TapeCopy.text("Load the demo phrase"), systemImage: "sparkles") { model.loadDemo() }
                Button(TapeCopy.text("Load a phrase from Files"), systemImage: "folder") { model.importing = true }
                Divider()
                Button(TapeCopy.text("Save as preset"), systemImage: "square.and.arrow.down") { model.naming = true }
                Button(TapeCopy.text("Heads back to the start"), systemImage: "backward.end") { model.restart() }
                Button(TapeCopy.text("Erase the tape"), systemImage: "trash", role: .destructive) { model.clear() }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 40, height: 40)
            }
            .buttonStyle(.glass).accessibilityLabel(TapeCopy.text("More")).accessibilityIdentifier("tape.more")
        }
        .padding(.top, 8)
    }

    private var subtitle: String {
        let length = model.settings.bars == 0 ? TapeCopy.text("free length") : TapeCopy.format("%d bars", model.settings.bars)
        return TapeCopy.format("4 heads · %@ · %d BPM", length, Int(model.bpm.rounded()))
    }
}

private struct TapeMeter: View {
    let level: Float
    let color: Color
    let symbol: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.caption).foregroundStyle(color)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(TapePalette.well)
                    Capsule().fill(LinearGradient(colors: [color, level > 0.8 ? TapePalette.record : color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geometry.size.width * CGFloat(min(1, sqrt(level))))
                }
            }
            .frame(width: 44, height: 6)
        }
    }
}

private struct TapeNotice: View {
    let text: String
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(TapePalette.heads[2])
            Text(verbatim: text).font(.subheadline).foregroundStyle(TapePalette.ink)
            Spacer(minLength: 0)
            Button(action: dismiss) { Image(systemName: "xmark").font(.caption.weight(.bold)) }.foregroundStyle(TapePalette.dim)
                .accessibilityLabel(TapeCopy.text("Close"))
        }
        .padding(12)
        .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

// MARK: The ring

/// The tape as a ring: the phrase drawn round it, each head's window as an arc on its own lane, the heads as glowing
/// dots with a short trail, the record head as a bright line. The big button sits in the middle.
struct TapeRingView: View {
    @Bindable var model: TapeLooperModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
                Canvas { context, size in
                    draw(&context, size: size, time: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
            .accessibilityHidden(true)
            TapeMainButton(model: model)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .contain)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize, time: Double) {
        let side = min(size.width, size.height)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = side * 0.47
        let wave = side * 0.36
        let recording = model.mode == .recording || model.mode == .armed
        // The reel's glow.
        let glow = Gradient(colors: [TapePalette.tape.opacity(0.13), .clear])
        context.fill(Path(ellipseIn: CGRect(x: center.x - outer, y: center.y - outer, width: outer * 2, height: outer * 2)),
                     with: .radialGradient(glow, center: center, startRadius: wave * 0.6, endRadius: outer))
        // The tape itself: a thin ring and the waveform round it.
        context.stroke(circle(center, wave), with: .color(TapePalette.tape.opacity(0.18)), lineWidth: 1)
        let bins = model.waveform
        let count = bins.count
        if count > 0 {
            for index in 0..<count {
                let value = CGFloat(bins[index])
                guard value > 0.002 else { continue }
                let angle = Double(index) / Double(count) * 2 * .pi - .pi / 2
                let length = max(1.5, min(side * 0.1, value.squareRoot() * side * 0.1))
                var bar = Path()
                bar.move(to: point(center, wave - length * 0.45, angle))
                bar.addLine(to: point(center, wave + length, angle))
                let hue = recording ? TapePalette.record : TapePalette.tape
                context.stroke(bar, with: .color(hue.opacity(0.55 + Double(value) * 0.45)), style: StrokeStyle(lineWidth: max(1.2, side * 0.006), lineCap: .round))
            }
        }
        // Four lanes: each head's window as an arc, the head as a glowing dot with a comet tail.
        for index in 0..<TapeLooper.headCount {
            let head = model.settings.heads[index]
            let color = TapePalette.heads[index]
            let lane = outer - CGFloat(index) * side * 0.022
            let start = head.start, end = head.start + head.length
            context.stroke(arc(center, lane, from: start, to: end), with: .color(color.opacity(head.on ? 0.28 : 0.08)),
                           style: StrokeStyle(lineWidth: side * 0.012, lineCap: .round))
            guard head.on, model.hasLoop else { continue }
            let position = model.positions[index]
            let angle = position * 2 * .pi - .pi / 2
            let direction: Double = head.reverse ? 1 : -1
            let tail = min(0.12, 0.035 * head.speed)
            for step in 1...6 {
                let back = angle + direction * tail * Double(step) / 6 * 2 * .pi / 4
                let radius = side * (0.014 - 0.0016 * CGFloat(step))
                let p = point(center, lane, back)
                context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                             with: .color(color.opacity(0.5 - Double(step) * 0.07)))
            }
            let p = point(center, lane, angle)
            let pulse = 1 + 0.12 * sin(time * 6 + Double(index))
            let halo = side * 0.04 * pulse * CGFloat(0.5 + head.level)
            context.fill(Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2)),
                         with: .radialGradient(Gradient(colors: [color.opacity(0.7), .clear]), center: p, startRadius: 0, endRadius: halo))
            let dot = side * 0.016
            context.fill(Path(ellipseIn: CGRect(x: p.x - dot, y: p.y - dot, width: dot * 2, height: dot * 2)), with: .color(color))
            context.fill(Path(ellipseIn: CGRect(x: p.x - dot * 0.4, y: p.y - dot * 0.4, width: dot * 0.8, height: dot * 0.8)), with: .color(.white.opacity(0.9)))
        }
        // The record head.
        if model.mode == .recording || model.mode == .overdubbing || model.mode == .playing {
            let fraction = model.mode == .recording ? model.recordFraction : model.recordFraction
            let angle = fraction * 2 * .pi - .pi / 2
            var line = Path()
            line.move(to: point(center, wave - side * 0.06, angle))
            line.addLine(to: point(center, outer + side * 0.01, angle))
            let live = model.mode != .playing
            context.stroke(line, with: .color(live ? TapePalette.record : TapePalette.ink.opacity(0.35)), style: StrokeStyle(lineWidth: live ? 2.5 : 1.2, lineCap: .round))
        }
        // Waiting for the first note: a breathing ring.
        if model.mode == .armed {
            let breath = 0.5 + 0.5 * sin(time * 3)
            context.stroke(circle(center, wave * (0.92 + 0.04 * breath)), with: .color(TapePalette.record.opacity(0.25 + 0.35 * breath)), lineWidth: 3)
        }
    }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
    private func point(_ c: CGPoint, _ r: CGFloat, _ angle: Double) -> CGPoint { CGPoint(x: c.x + r * cos(angle), y: c.y + r * sin(angle)) }
    private func arc(_ c: CGPoint, _ r: CGFloat, from: Double, to: Double) -> Path {
        var path = Path()
        path.addArc(center: c, radius: r, startAngle: .radians(from * 2 * .pi - .pi / 2), endAngle: .radians(to * 2 * .pi - .pi / 2), clockwise: false)
        return path
    }
}

private struct TapeMainButton: View {
    @Bindable var model: TapeLooperModel

    var body: some View {
        Button(action: model.mainAction) {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(fill).frame(width: 92, height: 92)
                        .shadow(color: glow.opacity(0.6), radius: 18)
                    Image(systemName: symbol).font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
                Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(TapePalette.ink)
                Text(verbatim: detail).font(.caption.monospacedDigit()).foregroundStyle(TapePalette.dim)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .accessibilityIdentifier("tape.main")
    }

    private var symbol: String {
        switch model.mode {
        case .empty: "record.circle"
        case .armed: "ear"
        case .recording: "repeat"
        case .playing: model.microphone ? "plus.circle" : "stop.fill"
        case .stopped: model.microphone ? "plus.circle" : "play.fill"
        case .overdubbing: "checkmark"
        }
    }
    private var fill: Color {
        switch model.mode {
        case .empty, .armed, .recording, .overdubbing: TapePalette.record
        case .playing, .stopped: Color(red: 0.25, green: 0.23, blue: 0.27)
        }
    }
    private var glow: Color { model.mode == .playing || model.mode == .stopped ? .clear : TapePalette.record }
    private var title: String {
        switch model.mode {
        case .empty: TapeCopy.text(model.settings.autoStart ? "Arm" : "Record")
        case .armed: TapeCopy.text("Play the first note")
        case .recording: TapeCopy.text("Close the loop")
        case .playing: TapeCopy.text(model.microphone ? "Add a layer" : "Stop")
        case .stopped: TapeCopy.text(model.microphone ? "Add a layer" : "Play")
        case .overdubbing: TapeCopy.text("Keep the layer")
        }
    }
    private var detail: String {
        switch model.mode {
        case .empty: model.settings.bars == 0 ? TapeCopy.text("free length") : TapeCopy.format("%d bars", model.settings.bars)
        case .armed: TapeCopy.text("listening…")
        case .recording: String(format: "%.1f s", model.recordedSeconds)
        case .playing, .overdubbing, .stopped: String(format: "%.1f s", model.loopSeconds)
        }
    }
}

// MARK: Transport

private struct TapeTransport: View {
    @Bindable var model: TapeLooperModel
    @GestureState private var braking = false

    var body: some View {
        HStack(spacing: 10) {
            TapeRoundButton(symbol: model.mode == .playing || model.mode == .overdubbing ? "stop.fill" : "play.fill",
                            title: TapeCopy.text(model.mode == .playing || model.mode == .overdubbing ? "Stop" : "Play"),
                            enabled: model.hasLoop, id: "tape.play") { model.playStop() }
            TapeRoundButton(symbol: "arrow.uturn.backward", title: TapeCopy.text("Undo layer"), enabled: model.canUndo, id: "tape.undo") { model.undoLayer() }
            // Hold: the reel brakes to a stop; let go and it spins up again.
            VStack(spacing: 4) {
                Image(systemName: "tortoise.fill").font(.title3)
                    .frame(width: 54, height: 54)
                    .background(Circle().fill(braking || model.braking ? TapePalette.heads[1].opacity(0.45) : TapePalette.card))
                    .overlay(Circle().stroke(TapePalette.heads[1].opacity(0.5), lineWidth: 1))
                    .foregroundStyle(TapePalette.heads[1])
                Text(verbatim: TapeCopy.text("Hold: tape stop")).font(.caption2).foregroundStyle(TapePalette.dim).lineLimit(1).minimumScaleFactor(0.7)
            }
            .opacity(model.hasLoop ? 1 : 0.4)
            .gesture(DragGesture(minimumDistance: 0).updating($braking) { _, state, _ in state = true })
            .onChange(of: braking) { _, on in model.brake(on) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(TapeCopy.text("Tape stop"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.brake(!model.braking) }
            .accessibilityIdentifier("tape.brake")
            TapeRoundButton(symbol: model.capturing ? "stop.circle.fill" : "record.circle", title: model.capturing ? String(format: "%.0f s", model.captureSeconds) : TapeCopy.text("Record it"),
                            enabled: model.hasLoop, tint: TapePalette.record, id: "tape.capture") {
                model.capturing ? model.stopCapture() : model.startCapture()
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TapeRoundButton: View {
    let symbol: String
    let title: String
    var enabled = true
    var tint: Color = TapePalette.ink
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                    .frame(width: 54, height: 54)
                    .background(Circle().fill(TapePalette.card))
                    .overlay(Circle().stroke(tint.opacity(0.35), lineWidth: 1))
                    .foregroundStyle(tint)
                Text(verbatim: title).font(.caption2).foregroundStyle(TapePalette.dim).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}

// MARK: Presets

private struct TapePresetStrip: View {
    @Bindable var model: TapeLooperModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TapeSectionTitle(text: TapeCopy.text("Presets"), detail: model.presetName.map { TapeCopy.text($0) })
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    Button(action: model.surprise) {
                        Label { Text(verbatim: TapeCopy.text("Surprise me")) } icon: { Image(systemName: "dice.fill") }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(Capsule().fill(LinearGradient(colors: [TapePalette.heads[3], TapePalette.heads[0]], startPoint: .leading, endPoint: .trailing)))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("tape.surprise")
                    ForEach(TapePreset.allCases) { preset in
                        chip(title: TapeCopy.text(preset.title), symbol: preset.symbol, selected: model.presetName == preset.title) { model.apply(preset) }
                            .accessibilityIdentifier("tape.preset.\(preset.rawValue)")
                            .accessibilityHint(TapeCopy.text(preset.detail))
                    }
                    ForEach(model.userPresets) { preset in
                        chip(title: preset.name, symbol: "person.crop.circle", selected: model.presetName == preset.name) { model.apply(preset) }
                            .contextMenu { Button(TapeCopy.text("Delete"), systemImage: "trash", role: .destructive) { model.delete(preset) } }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            if let preset = TapePreset.allCases.first(where: { $0.title == model.presetName }) {
                Text(verbatim: TapeCopy.text(preset.detail)).font(.footnote).foregroundStyle(TapePalette.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chip(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Capsule().fill(selected ? TapePalette.tape.opacity(0.22) : TapePalette.card))
                .overlay(Capsule().stroke(selected ? TapePalette.tape : Color.white.opacity(0.08), lineWidth: 1))
                .foregroundStyle(selected ? TapePalette.ink : TapePalette.dim)
        }
        .buttonStyle(.plain)
    }
}

private struct TapeSectionTitle: View {
    let text: String
    var detail: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: text.uppercased()).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(TapePalette.dim)
            Spacer()
            if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(TapePalette.tape) }
        }
    }
}

// MARK: Heads

private struct TapeHeadsPanel: View {
    @Bindable var model: TapeLooperModel
    private let steps = [-24, -12, -7, -5, 0, 5, 7, 12, 19, 24]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TapeSectionTitle(text: TapeCopy.text("Heads"))
            HStack(spacing: 8) {
                ForEach(0..<TapeLooper.headCount, id: \.self) { index in headTab(index) }
            }
            let index = model.selectedHead
            let color = TapePalette.heads[index]
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(verbatim: TapeCopy.format("Head %d", index + 1)).font(.headline).foregroundStyle(color)
                    Spacer()
                    Toggle(isOn: model.binding(\.on)) { Text(verbatim: TapeCopy.text("On")) }
                        .labelsHidden().tint(color).accessibilityLabel(TapeCopy.format("Head %d", index + 1))
                }
                TapeWindowEditor(start: model.binding(\.start), length: model.binding(\.length), color: color, waveform: model.waveform)
                    .frame(height: 54)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(verbatim: TapeCopy.text("Speed")).font(.subheadline).foregroundStyle(TapePalette.ink)
                        Spacer()
                        Text(verbatim: speedText).font(.subheadline.monospacedDigit()).foregroundStyle(color)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(steps, id: \.self) { step in
                                let selected = model.settings.heads[index].semitones == step
                                Button { model.settings.heads[index].semitones = step; model.presetName = nil } label: {
                                    Text(verbatim: step > 0 ? "+\(step)" : "\(step)")
                                        .font(.footnote.monospacedDigit().weight(selected ? .bold : .regular))
                                        .frame(minWidth: 38).padding(.vertical, 8)
                                        .background(Capsule().fill(selected ? color.opacity(0.3) : TapePalette.well))
                                        .overlay(Capsule().stroke(selected ? color : .clear, lineWidth: 1))
                                        .foregroundStyle(selected ? TapePalette.ink : TapePalette.dim)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(TapeCopy.text(TapeHead(semitones: step).intervalName))
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                TapeSlider(title: TapeCopy.text("Phase (cents)"), value: model.binding(\.cents), range: -50...50, color: color, center: true) { String(format: "%+.0f", $0) }
                Toggle(isOn: model.binding(\.reverse)) {
                    Label { Text(verbatim: TapeCopy.text("Backwards")) } icon: { Image(systemName: "arrow.uturn.left") }
                        .foregroundStyle(TapePalette.ink)
                }
                .tint(color)
                TapeSlider(title: TapeCopy.text("Level"), value: model.binding(\.level), range: 0...1, color: color) { String(format: "%.0f%%", $0 * 100) }
                TapeSlider(title: TapeCopy.text("Pan"), value: model.binding(\.pan), range: -1...1, color: color, center: true) { panText($0) }
                TapeSlider(title: TapeCopy.text("Filter"), value: model.binding(\.filter), range: -1...1, color: color, center: true) { filterText($0) }
                TapeSlider(title: TapeCopy.text("Space send"), value: model.binding(\.space), range: 0...1, color: color) { String(format: "%.0f%%", $0 * 100) }
            }
            .padding(16)
            .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(color.opacity(0.35), lineWidth: 1))
            .animation(.snappy, value: model.selectedHead)
        }
    }

    private var speedText: String {
        let head = model.settings.heads[model.selectedHead]
        return TapeCopy.text(head.intervalName) + String(format: " · ×%.3f", head.speed)
    }
    private func panText(_ value: Double) -> String {
        abs(value) < 0.02 ? TapeCopy.text("centre") : value < 0 ? TapeCopy.format("L %.0f", -value * 100) : TapeCopy.format("R %.0f", value * 100)
    }
    private func filterText(_ value: Double) -> String {
        abs(value) < 0.02 ? TapeCopy.text("open") : value < 0 ? TapeCopy.format("dark %.0f", -value * 100) : TapeCopy.format("thin %.0f", value * 100)
    }

    private func headTab(_ index: Int) -> some View {
        let head = model.settings.heads[index]
        let selected = model.selectedHead == index
        let color = TapePalette.heads[index]
        return Button { model.selectedHead = index; Luz.Haptics.selection() } label: {
            VStack(spacing: 4) {
                Circle().fill(head.on ? color : color.opacity(0.2)).frame(width: 12, height: 12)
                    .shadow(color: head.on ? color : .clear, radius: 6)
                Text(verbatim: "\(index + 1)").font(.headline.monospacedDigit())
                Text(verbatim: head.on ? TapeCopy.text(head.intervalName) : TapeCopy.text("off")).font(.caption2).lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? color.opacity(0.2) : TapePalette.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(selected ? color : .clear, lineWidth: 1.5))
            .foregroundStyle(selected ? TapePalette.ink : TapePalette.dim)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(LongPressGesture().onEnded { _ in model.toggle(head: index) })
        .accessibilityLabel(TapeCopy.format("Head %d", index + 1))
        .accessibilityValue(head.on ? TapeCopy.text(head.intervalName) : TapeCopy.text("off"))
        .accessibilityIdentifier("tape.head.\(index)")
    }
}

/// The head's window on the tape: drag the window to move it, drag its right edge to change its length.
private struct TapeWindowEditor: View {
    @Binding var start: Double
    @Binding var length: Double
    let color: Color
    let waveform: [Float]
    @State private var origin: (start: Double, length: Double)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, height = geometry.size.height
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(TapePalette.well)
                Canvas { context, size in
                    let count = waveform.count
                    guard count > 0 else { return }
                    for index in 0..<count {
                        let x = size.width * CGFloat(index) / CGFloat(count)
                        let h = max(1, CGFloat(waveform[index]).squareRoot() * size.height * 0.8)
                        context.fill(Path(CGRect(x: x, y: (size.height - h) / 2, width: max(1, size.width / CGFloat(count) - 0.5), height: h)),
                                     with: .color(TapePalette.tape.opacity(0.35)))
                    }
                }
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.28))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(color, lineWidth: 1.5))
                    .overlay(alignment: .trailing) {
                        Capsule().fill(color).frame(width: 5, height: height * 0.5).padding(.trailing, 4)
                    }
                    .frame(width: max(14, width * min(1 - start, length)))
                    .offset(x: width * start)
                    .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                        let base = origin ?? (start, length)
                        if origin == nil { origin = base }
                        let edge = value.startLocation.x > width * min(1 - base.start, base.length) - 28
                        let delta = Double(value.translation.width / max(1, width))
                        if edge {
                            length = min(1 - base.start, max(0.02, base.length + delta))
                        } else {
                            start = min(1 - max(0.02, min(base.length, 1 - base.start)), max(0, base.start + delta))
                            length = min(length, 1 - start)
                        }
                    }.onEnded { _ in origin = nil })
            }
        }
        .accessibilityElement()
        .accessibilityLabel(TapeCopy.text("Window on the tape"))
        .accessibilityValue(TapeCopy.format("from %.0f%%, %.0f%% long", start * 100, length * 100))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: length = min(1 - start, length + 0.05)
            case .decrement: length = max(0.02, length - 0.05)
            @unknown default: break
            }
        }
    }
}

/// A slim slider with its value written next to the title.
private struct TapeSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color
    var center = false
    let text: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: title).font(.subheadline).foregroundStyle(TapePalette.ink)
                Spacer()
                Text(verbatim: text(value)).font(.subheadline.monospacedDigit()).foregroundStyle(color)
            }
            Slider(value: $value, in: range)
                .tint(color)
                .simultaneousGesture(TapGesture(count: 2).onEnded { if center { value = 0 } })
                .accessibilityLabel(title)
                .accessibilityValue(text(value))
        }
    }
}

// MARK: Scenes

private struct TapeScenesPanel: View {
    @Bindable var model: TapeLooperModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TapeSectionTitle(text: TapeCopy.text("Scenes"), detail: TapeCopy.text("store two, then glide between them"))
            HStack(spacing: 12) {
                sceneCell("A", stored: model.sceneA != nil, color: TapePalette.heads[2]) { model.storeScene(false) }
                VStack(spacing: 4) {
                    Slider(value: $model.morph, in: 0...1)
                        .tint(LinearGradient(colors: [TapePalette.heads[2], TapePalette.heads[3]], startPoint: .leading, endPoint: .trailing))
                        .disabled(model.sceneA == nil || model.sceneB == nil)
                        .accessibilityLabel(TapeCopy.text("Morph"))
                        .accessibilityIdentifier("tape.morph")
                    Text(verbatim: model.sceneA == nil || model.sceneB == nil ? TapeCopy.text("Set a sound, store it as A; change it, store B.") : TapeCopy.format("%.0f%% to B", model.morph * 100))
                        .font(.caption2).foregroundStyle(TapePalette.dim).lineLimit(2).multilineTextAlignment(.center)
                }
                sceneCell("B", stored: model.sceneB != nil, color: TapePalette.heads[3]) { model.storeScene(true) }
            }
            .padding(14)
            .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func sceneCell(_ name: String, stored: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(verbatim: name).font(.title3.weight(.bold))
                Image(systemName: stored ? "checkmark.circle.fill" : "plus.circle").font(.caption)
            }
            .frame(width: 58, height: 58)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(stored ? color.opacity(0.3) : TapePalette.well))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(color.opacity(stored ? 1 : 0.4), lineWidth: 1.2))
            .foregroundStyle(stored ? TapePalette.ink : color)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TapeCopy.format("Scene %@", name))
        .accessibilityValue(TapeCopy.text(stored ? "stored" : "store"))
        .accessibilityIdentifier("tape.scene.\(name)")
    }
}

// MARK: The tape's own knobs

private struct TapeGlobalPanel: View {
    @Bindable var model: TapeLooperModel
    private let barChoices = [0, 1, 2, 4, 8, 16]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TapeSectionTitle(text: TapeCopy.text("The tape"))
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: TapeCopy.text("Loop length")).font(.subheadline).foregroundStyle(TapePalette.ink)
                    Picker(TapeCopy.text("Loop length"), selection: model.global(\.bars)) {
                        ForEach(barChoices, id: \.self) { bars in
                            Text(verbatim: bars == 0 ? "∞" : "\(bars)").tag(bars)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.hasLoop)
                    Text(verbatim: lengthNote).font(.caption).foregroundStyle(TapePalette.dim)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12)], spacing: 16) {
                    TapeKnob(title: TapeCopy.text("Inertia"), value: model.global(\.inertia), range: 0...4, color: TapePalette.heads[1]) { String(format: "%.1f s", $0) }
                    TapeKnob(title: TapeCopy.text("Layers"), value: model.global(\.feedback), range: 0...0.98, color: TapePalette.heads[0]) { String(format: "%.0f%%", $0 * 100) }
                    TapeKnob(title: TapeCopy.text("Space"), value: model.global(\.space), range: 0...1, color: TapePalette.heads[3]) { String(format: "%.0f%%", $0 * 100) }
                    TapeKnob(title: TapeCopy.text("Drift"), value: model.global(\.drift), range: 0...1, color: TapePalette.heads[2]) { String(format: "%.0f%%", $0 * 100) }
                    TapeKnob(title: TapeCopy.text("Wobble"), value: model.global(\.wow), range: 0...1, color: TapePalette.tape) { String(format: "%.0f%%", $0 * 100) }
                    TapeKnob(title: TapeCopy.text("Age"), value: model.global(\.age), range: 0...1, color: Color(red: 0.85, green: 0.6, blue: 0.4)) { String(format: "%.0f%%", $0 * 100) }
                    TapeKnob(title: TapeCopy.text("Tape speed"), value: model.global(\.varispeed), range: -12...12, color: TapePalette.heads[1], bipolar: true) { String(format: "%+.1f st", $0) }
                    TapeKnob(title: TapeCopy.text("Monitor"), value: model.global(\.monitor), range: 0...1, color: TapePalette.dim) { String(format: "%.0f%%", $0 * 100) }
                    TapeKnob(title: TapeCopy.text("Input"), value: $model.inputGain, range: 0...4, color: TapePalette.heads[2]) { String(format: "×%.1f", $0) }
                }
                Toggle(isOn: model.global(\.autoStart)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: TapeCopy.text("Start on the first note")).foregroundStyle(TapePalette.ink)
                        Text(verbatim: TapeCopy.text("Both hands stay on the instrument: the tape waits and starts with your first hit.")).font(.caption).foregroundStyle(TapePalette.dim)
                    }
                }
                .tint(TapePalette.record)
                if model.settings.autoStart {
                    TapeSlider(title: TapeCopy.text("Sensitivity"), value: Binding(get: { 1 - model.settings.threshold / 0.5 }, set: { model.settings.threshold = max(0.005, (1 - $0) * 0.5) }),
                               range: 0...0.99, color: TapePalette.record) { String(format: "%.0f%%", $0 * 100) }
                }
                Text(verbatim: TapeCopy.text("For layers over the speaker, keep Monitor at zero; with headphones you can hear yourself through the tape."))
                    .font(.caption).foregroundStyle(TapePalette.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var lengthNote: String {
        if model.hasLoop { return TapeCopy.format("The loop is %.1f s. Erase the tape to change its length.", model.loopSeconds) }
        guard let frames = model.loopFrames else { return TapeCopy.text("The loop is as long as you play: tap again to close it.") }
        return TapeCopy.format("%.1f s at the song's %d BPM.", min(45, Double(frames) / TapeEngine.rate), Int(model.bpm.rounded()))
    }
}

/// A knob: drag up or down, double-tap for its default.
private struct TapeKnob: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color
    var bipolar = false
    let text: (Double) -> String
    @State private var origin: Double?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Canvas { context, size in
                    let side = min(size.width, size.height)
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = side * 0.42
                    let span = range.upperBound - range.lowerBound
                    let fraction = span > 0 ? (value - range.lowerBound) / span : 0
                    let from = -225.0, to = 45.0
                    context.stroke(arc(center, radius, from, to), with: .color(.white.opacity(0.1)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    let angle = from + (to - from) * fraction
                    let zero = bipolar ? -90.0 : from
                    if abs(angle - zero) > 0.5 {
                        context.stroke(arc(center, radius, min(zero, angle), max(zero, angle)), with: .color(color), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    }
                    let disc = side * 0.3
                    context.fill(Path(ellipseIn: CGRect(x: center.x - disc, y: center.y - disc, width: disc * 2, height: disc * 2)),
                                 with: .radialGradient(Gradient(colors: [Color(white: 0.24), Color(white: 0.12)]), center: CGPoint(x: center.x, y: center.y - disc * 0.4), startRadius: 0, endRadius: disc * 1.4))
                    var pointer = Path()
                    let r = angle * .pi / 180
                    pointer.move(to: CGPoint(x: center.x + cos(r) * disc * 0.35, y: center.y + sin(r) * disc * 0.35))
                    pointer.addLine(to: CGPoint(x: center.x + cos(r) * disc * 0.85, y: center.y + sin(r) * disc * 0.85))
                    context.stroke(pointer, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }
            .frame(width: 64, height: 64)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
                let base = origin ?? value
                if origin == nil { origin = base }
                let span = range.upperBound - range.lowerBound
                value = min(range.upperBound, max(range.lowerBound, base - Double(drag.translation.height) / 160 * span))
            }.onEnded { _ in origin = nil; Luz.Haptics.selection() })
            .simultaneousGesture(TapGesture(count: 2).onEnded { value = bipolar ? 0 : range.lowerBound })
            Text(verbatim: title).font(.caption.weight(.semibold)).foregroundStyle(TapePalette.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(verbatim: text(value)).font(.caption2.monospacedDigit()).foregroundStyle(color)
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(text(value))
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }

    private func arc(_ c: CGPoint, _ r: CGFloat, _ from: Double, _ to: Double) -> Path {
        var path = Path()
        path.addArc(center: c, radius: r, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        return path
    }
}

// MARK: Keeping it

private struct TapeKeepPanel: View {
    @Bindable var model: TapeLooperModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TapeSectionTitle(text: TapeCopy.text("Into the song"))
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.down.forward.fill").font(.title2).foregroundStyle(TapePalette.tape)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: TapeCopy.text("Print the loop")).font(.headline).foregroundStyle(TapePalette.ink)
                        Text(verbatim: TapeCopy.text("The four heads as they are now, for as many bars as you choose, on a new track.")).font(.caption).foregroundStyle(TapePalette.dim)
                    }
                }
                HStack(spacing: 10) {
                    Text(verbatim: TapeCopy.text("Bars")).font(.subheadline).foregroundStyle(TapePalette.dim)
                    Picker(TapeCopy.text("Bars"), selection: $model.printBars) {
                        ForEach(TapeTake.printBars, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Button {
                    Task { await model.printLoop() }
                } label: {
                    Label { Text(verbatim: TapeCopy.text("Print to the song")) } icon: { Image(systemName: "arrow.down.to.line") }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent).tint(TapePalette.tape.opacity(0.8))
                .disabled(!model.hasLoop || model.working)
                .accessibilityIdentifier("tape.print")
                Divider().overlay(Color.white.opacity(0.08))
                HStack(spacing: 10) {
                    Image(systemName: "record.circle").font(.title2).foregroundStyle(TapePalette.record)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: TapeCopy.text("Record the performance")).font(.headline).foregroundStyle(TapePalette.ink)
                        Text(verbatim: TapeCopy.text("Tap «Record it» above, play with the knobs, the brake and the scenes, tap again. Up to three minutes.")).font(.caption).foregroundStyle(TapePalette.dim)
                    }
                }
                if model.pendingCapture != nil {
                    HStack(spacing: 10) {
                        Button(role: .destructive) { model.pendingCapture = nil } label: {
                            Label { Text(verbatim: TapeCopy.text("Discard")) } icon: { Image(systemName: "trash") }.frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        Button { Task { await model.keepCapture() } } label: {
                            Label { Text(verbatim: TapeCopy.text("Add to the song")) } icon: { Image(systemName: "plus") }.frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent).tint(TapePalette.record)
                        .disabled(model.working)
                        .accessibilityIdentifier("tape.keep-capture")
                    }
                }
                if model.working { ProgressView().tint(TapePalette.tape).frame(maxWidth: .infinity) }
            }
            .padding(16)
            .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}
