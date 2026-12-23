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

    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sources = false
    @State private var pedals = false

    var body: some View {
        ZStack {
            if model.stage {
                TapeStageView(model: model)
                    .transition(.opacity)
            } else {
                scroll
            }
        }
        // 72: Bluetooth page-turner pedals type keys; the screen listens for them all the time.
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: [.down, .up]) { press in
            guard press.phase != .repeat, let name = TapeKeys.name(press) else { return .ignored }
            return model.keyPress(name, down: press.phase == .down) ? .handled : .ignored
        }
        .onAppear { focused = true }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: model.stage)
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
        .sheet(isPresented: $sources) { TapeSourcesSheet(model: model) }
        .sheet(isPresented: $pedals) { TapePedalSheet(model: model) }
        // 84: a downward swipe must not stop the tapes on stage, nor lose a take, as in the backing mode. Close stays.
        .interactiveDismissDisabled(model.stage || model.running)
    }

    private var scroll: some View {
        ScrollView {
            VStack(spacing: 18) {
                TapeHeader(model: model, close: close, sources: $sources, pedals: $pedals)
                TapeDeckStrip(model: model)
                TapeRingView(model: model)
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 8)
                TapeTransport(model: model)
                if let notice = model.notice { TapeNotice(text: notice) { model.notice = nil } }
                if model.tempoChanged { TapeTempoCard(model: model) }
                TapeClaudePanel(model: model)
                TapePresetStrip(model: model)
                TapeHeadsPanel(model: model)
                TapeScenesPanel(model: model)
                TapeAutoPanel(model: model)
                TapeGlobalPanel(model: model)
                TapeTimingPanel(model: model)
                TapeKeepPanel(model: model)
                Text(verbatim: TapeCopy.text("Everything happens on this phone: the sound never leaves it."))
                    .font(.caption).foregroundStyle(TapePalette.dim).multilineTextAlignment(.center).padding(.bottom, 24)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: Header

private struct TapeHeader: View {
    @Bindable var model: TapeLooperModel
    let close: () -> Void
    @Binding var sources: Bool
    @Binding var pedals: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: close) {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glass).accessibilityLabel(TapeCopy.text("Close")).accessibilityIdentifier("tape.close")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: TapeCopy.text("Tape")).font(.title2.weight(.bold)).foregroundStyle(TapePalette.ink)
                Text(verbatim: subtitle).font(.caption.monospacedDigit()).foregroundStyle(TapePalette.dim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            LiveReading({ model.inputLevel }) { level in
                TapeMeter(level: level, color: model.microphone ? TapePalette.heads[2] : TapePalette.dim, symbol: model.microphone ? "mic.fill" : "mic.slash")
            }
                .accessibilityLabel(TapeCopy.text("Microphone level"))
            Menu {
                Button(TapeCopy.text("Load the demo phrase"), systemImage: "sparkles") { model.loadDemo() }
                Button(TapeCopy.text("Load a phrase from Files"), systemImage: "folder") { model.importing = true }
                Button(TapeCopy.text("A track of this song"), systemImage: "square.stack.3d.down.right") { sources = true }
                Divider()
                Button(TapeCopy.text("Stage screen"), systemImage: "theatermasks") { model.stage = true }
                Button(TapeCopy.text("Pedals and keys"), systemImage: "pedal.accelerator") { pedals = true }
                Button(TapeCopy.text("Two reels (record all the time)"), systemImage: "infinity") { model.startEcho() }
                Divider()
                Button(TapeCopy.text("Save as preset"), systemImage: "square.and.arrow.down") { model.naming = true }
                ShareLink(item: model.shareLink, subject: Text(verbatim: TapeCopy.text("A tape preset for La Grilla")),
                          message: Text(verbatim: TapeCopy.text("Open this link on an iPhone with La Grilla to hear this tape."))) {
                    Label(TapeCopy.text("Share the preset as a link"), systemImage: "link")
                }
                Button(TapeCopy.text("Heads back to the start"), systemImage: "backward.end") { model.restart() }
                Button(TapeCopy.text("Erase the tape"), systemImage: "trash", role: .destructive) { model.clear() }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glass).accessibilityLabel(TapeCopy.text("More")).accessibilityIdentifier("tape.more")
        }
        .padding(.top, 8)
    }

    private var subtitle: String {
        let length = TapeLength.text(model.settings)
        let tapes = model.deck.tapes.count > 1 ? TapeCopy.format("%d tapes", model.deck.tapes.count) + " · " : ""
        return tapes + TapeCopy.format("4 heads · %@ · %d BPM", length, Int(model.bpm.rounded()))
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
///
/// 84: the tape is a picture of its own, drawn again only when the phrase or a window changes. The heads alone are drawn
/// with the display, and only while something turns and the ring is in sight: the Tape stays open for a whole concert.
struct TapeRingView: View {
    @Bindable var model: TapeLooperModel
    @State private var inSight = true

    var body: some View {
        ZStack {
            TapeRingTape(bins: model.waveform, heads: model.settings.heads, recording: model.mode == .recording || model.mode == .armed)
            TapeRingHeads(model: model, inSight: inSight)
            TapeMainButton(model: model)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .onScrollVisibilityChange(threshold: 0.01) { inSight = $0 }
    }
}

/// The measures the two pictures of the ring share.
private struct TapeRingMeasures {
    let side: CGFloat
    let center: CGPoint

    init(_ size: CGSize) {
        side = min(size.width, size.height)
        center = CGPoint(x: size.width / 2, y: size.height / 2)
    }

    var outer: CGFloat { side * 0.47 }
    var wave: CGFloat { side * 0.36 }
    func lane(_ index: Int) -> CGFloat { outer - CGFloat(index) * side * 0.022 }
    func point(_ r: CGFloat, _ angle: Double) -> CGPoint { CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle)) }
    func circle(_ r: CGFloat) -> Path { disc(center, r) }
    func disc(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
    func arc(_ r: CGFloat, from: Double, to: Double) -> Path {
        var path = Path()
        path.addArc(center: center, radius: r, startAngle: .radians(from * 2 * .pi - .pi / 2), endAngle: .radians(to * 2 * .pi - .pi / 2), clockwise: false)
        return path
    }
}

/// What does not move: the reel's glow, the tape with the phrase round it, each head's window.
private struct TapeRingTape: View {
    let bins: [Float]
    let heads: [TapeHead]
    let recording: Bool

    var body: some View {
        Canvas { context, size in draw(&context, TapeRingMeasures(size)) }
            .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ ring: TapeRingMeasures) {
        let side = ring.side, wave = ring.wave
        // The reel's glow.
        let glow = Gradient(colors: [TapePalette.tape.opacity(0.13), .clear])
        context.fill(ring.circle(ring.outer), with: .radialGradient(glow, center: ring.center, startRadius: wave * 0.6, endRadius: ring.outer))
        // The tape itself: a thin ring and the waveform round it.
        context.stroke(ring.circle(wave), with: .color(TapePalette.tape.opacity(0.18)), lineWidth: 1)
        // The band the tape runs in, so the heads read as crossing a strip of tape.
        context.stroke(ring.circle(wave + side * 0.02), with: .color(TapePalette.tape.opacity(0.05)), lineWidth: side * 0.14)
        let hue = recording ? TapePalette.record : TapePalette.tape
        for (index, bin) in bins.enumerated() {
            let value = CGFloat(bin)
            guard value > 0.002 else { continue }
            let angle = Double(index) / Double(bins.count) * 2 * .pi - .pi / 2
            let length = max(1.5, min(side * 0.1, value.squareRoot() * side * 0.1))
            var bar = Path()
            bar.move(to: ring.point(wave - length * 0.45, angle))
            bar.addLine(to: ring.point(wave + length, angle))
            context.stroke(bar, with: .color(hue.opacity(0.55 + Double(value) * 0.45)), style: StrokeStyle(lineWidth: max(1.2, side * 0.006), lineCap: .round))
        }
        // Four lanes: each head's window as an arc.
        for (index, head) in heads.enumerated() {
            context.stroke(ring.arc(ring.lane(index), from: head.start, to: head.start + head.length),
                           with: .color(TapePalette.heads[index % TapePalette.heads.count].opacity(head.on ? 0.28 : 0.08)),
                           style: StrokeStyle(lineWidth: side * 0.012, lineCap: .round))
        }
    }
}

/// What moves: the heads with their trails, the record head, the breathing ring of an armed tape.
private struct TapeRingHeads: View {
    let model: TapeLooperModel
    let inSight: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let mode = model.mode, heads = model.settings.heads, hasLoop = model.hasLoop
        let turning = mode != .empty && mode != .stopped
        // A tape at rest is drawn from what the model read last: its heads move only when they are sent back to the start.
        let resting = turning ? nil : model.positions
        TimelineView(.animation(minimumInterval: interval, paused: !turning || !inSight)) { timeline in
            Canvas { context, size in
                draw(&context, TapeRingMeasures(size), mode: mode, heads: hasLoop ? heads : [], positions: resting ?? model.headsNow,
                     time: turning && !reduceMotion ? timeline.date.timeIntervalSinceReferenceDate : nil)
            }
        }
        .accessibilityHidden(true)
    }

    /// Reduce Motion: the heads step four times a second, as the mixer's meters do. Low Power Mode: as often as levels are read there.
    private var interval: Double { reduceMotion ? 0.25 : Luz.ecoMode ? 1 / EcoMode.meterRate(lowPower: true) : 1 / 60 }

    /// `time` is nil when nothing should pulse or breathe.
    private func draw(_ context: inout GraphicsContext, _ ring: TapeRingMeasures, mode: TapeLooper.Mode, heads: [TapeHead], positions: [Double], time: Double?) {
        let side = ring.side, wave = ring.wave
        for (index, head) in heads.enumerated() where head.on && index < positions.count {
            let color = TapePalette.heads[index % TapePalette.heads.count]
            let lane = ring.lane(index)
            let angle = positions[index] * 2 * .pi - .pi / 2
            // The head as a glowing dot with a comet tail.
            let direction: Double = head.reverse ? 1 : -1
            let tail = min(0.12, 0.035 * head.speed)
            for step in 1...6 {
                let back = angle + direction * tail * Double(step) / 6 * 2 * .pi / 4
                context.fill(ring.disc(ring.point(lane, back), side * (0.014 - 0.0016 * CGFloat(step))), with: .color(color.opacity(0.5 - Double(step) * 0.07)))
            }
            // The head as a slit across the tape, with ghosts of where it just was.
            for ghost in 0...3 {
                let back = angle + direction * tail * Double(ghost) / 3 * 2 * .pi / 4
                var slit = Path()
                slit.move(to: ring.point(wave - side * 0.075, back))
                slit.addLine(to: ring.point(lane + side * 0.012, back))
                let strength = ghost == 0 ? 1.0 : 0.38 - 0.1 * Double(ghost)
                context.stroke(slit, with: .color(color.opacity(strength)),
                               style: StrokeStyle(lineWidth: ghost == 0 ? max(2, side * 0.007) : max(1.2, side * 0.004), lineCap: .round))
            }
            let p = ring.point(lane, angle)
            let pulse = 1 + 0.12 * (time.map { sin($0 * 6 + Double(index)) } ?? 0)
            let halo = side * 0.04 * pulse * CGFloat(0.5 + head.level)
            context.fill(ring.disc(p, halo), with: .radialGradient(Gradient(colors: [color.opacity(0.7), .clear]), center: p, startRadius: 0, endRadius: halo))
            let dot = side * 0.016
            context.fill(ring.disc(p, dot), with: .color(color))
            context.fill(ring.disc(p, dot * 0.4), with: .color(.white.opacity(0.9)))
        }
        // The record head.
        if mode == .recording || mode == .overdubbing || mode == .playing {
            let angle = model.recordHeadNow * 2 * .pi - .pi / 2
            var line = Path()
            line.move(to: ring.point(wave - side * 0.06, angle))
            line.addLine(to: ring.point(ring.outer + side * 0.01, angle))
            let live = mode != .playing
            context.stroke(line, with: .color(live ? TapePalette.record : TapePalette.ink.opacity(0.35)), style: StrokeStyle(lineWidth: live ? 2.5 : 1.2, lineCap: .round))
        }
        // Waiting for the first note: a breathing ring.
        if mode == .armed {
            let breath = 0.5 + 0.5 * (time.map { sin($0 * 3) } ?? 1)
            context.stroke(ring.circle(wave * (0.92 + 0.04 * breath)), with: .color(TapePalette.record.opacity(0.25 + 0.35 * breath)), lineWidth: 3)
        }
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
        case .counting: "metronome"
        }
    }
    private var fill: Color {
        switch model.mode {
        case .empty, .armed, .recording, .overdubbing, .counting: TapePalette.record
        case .playing, .stopped: Color(red: 0.25, green: 0.23, blue: 0.27)
        }
    }
    private var glow: Color { model.mode == .playing || model.mode == .stopped ? .clear : TapePalette.record }
    private var title: String {
        switch model.mode {
        case .empty: TapeCopy.text(model.settings.autoStart && model.settings.countIn == 0 && !model.settings.sync ? "Arm" : "Record")
        case .counting: TapeCopy.text(model.settings.countIn > 0 ? "Count-in…" : "On the next bar…")
        case .armed: TapeCopy.text("Play the first note")
        case .recording: TapeCopy.text("Close the loop")
        case .playing: TapeCopy.text(model.microphone ? "Add a layer" : "Stop")
        case .stopped: TapeCopy.text(model.microphone ? "Add a layer" : "Play")
        case .overdubbing: TapeCopy.text("Keep the layer")
        }
    }
    private var detail: String {
        switch model.mode {
        case .empty: TapeLength.text(model.settings)
        case .counting: String(format: "%.1f s", model.secondsToStart)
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
            TapeRoundButton(symbol: model.recording ? "stop.circle.fill" : "record.circle",
                            title: model.recording ? TapeTime.text(model.recordingSeconds) : TapeCopy.text("Record it"),
                            enabled: model.anyLoop || model.microphone, tint: TapePalette.record, id: "tape.capture") {
                if model.recording { Task { await model.stopRecording() } } else { model.startRecording() }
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
                    ForEach(TapeArtistPresets.handpan) { preset in
                        chip(title: TapeCopy.text(preset.name), symbol: "circle.hexagongrid", selected: model.presetName == preset.name) { model.apply(preset) }
                            .accessibilityIdentifier("tape.artist.\(preset.name)")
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
        .accessibilityAddTraits(selected ? .isSelected : [])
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
                            ForEach(model.snapToKey ? steps.filter { model.safeIntervals.contains($0) } : steps, id: \.self) { step in
                                let selected = model.settings.heads[index].semitones == step
                                Button { model.settings.heads[index].semitones = step; model.presetName = nil } label: {
                                    Text(verbatim: step > 0 ? "+\(step)" : "\(step)")
                                        .font(.footnote.monospacedDigit().weight(selected ? .bold : .regular))
                                        .frame(minWidth: 44, minHeight: 44)
                                        .background(Capsule().fill(selected ? color.opacity(0.3) : TapePalette.well))
                                        .overlay(Capsule().stroke(selected ? color : .clear, lineWidth: 1))
                                        .foregroundStyle(selected ? TapePalette.ink : TapePalette.dim)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(TapeCopy.text(TapeHead(semitones: step).intervalName))
                                .accessibilityAddTraits(selected ? .isSelected : [])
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
                TapeHeadExtras(model: model, index: index, color: color)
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
        .accessibilityAddTraits(selected ? .isSelected : [])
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
        guard let frames = model.loopFrames(model.settings) else { return TapeCopy.text("The loop is as long as you play: tap again to close it.") }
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
                Toggle(isOn: $model.printStems) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: TapeCopy.text("One track per head")).foregroundStyle(TapePalette.ink)
                        Text(verbatim: TapeCopy.text("Stems: each head that is on gets its own track, so you can mix them later.")).font(.caption).foregroundStyle(TapePalette.dim)
                    }
                }
                .tint(TapePalette.tape)
                .accessibilityIdentifier("tape.stems")
                Divider().overlay(Color.white.opacity(0.08))
                HStack(spacing: 10) {
                    Image(systemName: "record.circle").font(.title2).foregroundStyle(TapePalette.record)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: TapeCopy.text("Record the performance")).font(.headline).foregroundStyle(TapePalette.ink)
                        Text(verbatim: TapeCopy.text("Tap «Record it» above and play: everything you hear goes to a file, up to 30 minutes. Then keep it in the song or make a video.")).font(.caption).foregroundStyle(TapePalette.dim)
                    }
                }
                if let take = model.performance {
                    TapePerformanceCard(model: model, take: take)
                }
                if model.working { ProgressView().tint(TapePalette.tape).frame(maxWidth: .infinity) }
            }
            .padding(16)
            .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}
