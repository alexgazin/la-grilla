import SwiftUI
import UIKit
import MusicDomain

/// 57 · Rhythm trainer: handpan and frame-drum patterns on a 12- or 16-step grid, a one-bar
/// count-in, taps on a handpan-style map (the ding is dum, a field is tak), a timing strip and
/// a score with a tip. Fully on this iPhone; scores stay on the device.
struct RhythmTrainerView: View {
    @Bindable var session: Session
    @State private var trainer = RhythmTrainerController()
    @State private var exercise: RhythmExercise?
    @State private var tempo = 80
    @AppStorage("trainer.guide") private var guide = false

    var body: some View {
        NavigationStack {
            Group {
                if let exercise { RhythmExerciseScreen(session: session, trainer: trainer, exercise: exercise, tempo: $tempo, guide: $guide, next: next(after: exercise), choose: choose) }
                else { exerciseList }
            }
            .background(Color.ink)
            .navigationTitle("Rhythm trainer").navigationBarTitleDisplayMode(.inline)
            // 66 · HIG Sheets: a practice tool with nothing to confirm has one Close on the leading side; inside an
            // exercise, Back to the list takes the leading side and Close moves to the trailing side.
            .toolbar {
                if exercise != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { trainer.reset(); exercise = nil } label: { Label("Exercises", systemImage: "chevron.left") }
                            .labelStyle(.titleAndIcon).frame(minHeight: 44).accessibilityIdentifier("trainer.back")
                    }
                    ToolbarItem(placement: .topBarTrailing) { SheetCloseButton(id: "trainer.close") { trainer.stop(); session.sheet = nil } }
                }
                if exercise == nil {
                    ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "trainer.close") { trainer.stop(); session.sheet = nil } }
                }
            }
        }
        .modifier(SheetMessageAlert(session: session))
        .onDisappear { trainer.stop() }
    }

    private var exerciseList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if ArtPlate.exists("empty-trainer") { ArtPlate(asset: "empty-trainer", height: 120).padding(.bottom, 4) }
                ForEach(RhythmLibrary.exercises) { item in
                    RhythmExerciseRow(exercise: item, stars: trainer.progress.stars(item.id), tempo: trainer.progress.tempo(for: item)) { choose(item) }
                }
                Text("Scores stay on this iPhone.").font(.caption).foregroundStyle(Color.muted).padding(.top, 6)
            }.padding(16)
        }
    }

    private func choose(_ item: RhythmExercise) {
        trainer.reset()
        tempo = trainer.progress.tempo(for: item)
        exercise = item
        Luz.Haptics.selection()
    }

    private func next(after item: RhythmExercise) -> RhythmExercise? {
        guard let index = RhythmLibrary.exercises.firstIndex(where: { $0.id == item.id }), index + 1 < RhythmLibrary.exercises.count else { return nil }
        return RhythmLibrary.exercises[index + 1]
    }
}

private struct RhythmExerciseRow: View {
    let exercise: RhythmExercise
    let stars: Int
    let tempo: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(exercise.title)).font(.body.weight(.semibold)).foregroundStyle(Color.studioText)
                    // Caption is 12 pt: scaling stops at 11 pt (the house floor).
                    Text(verbatim: exercise.lane).font(.system(.caption, design: .monospaced)).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.92)
                    Text(verbatim: String(format: NSLocalizedString("Level %d · %d BPM", comment: "Rhythm trainer"), exercise.level, tempo))
                        .font(.caption2).foregroundStyle(Color.muted)
                }
                Spacer(minLength: 8)
                RhythmStars(count: stars)
            }
            .padding(StudioMetrics.compact).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .modifier(StudioSurface())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: String(format: NSLocalizedString("%d of 3 stars", comment: "Rhythm trainer"), stars)))
        .accessibilityIdentifier("trainer.exercise.\(exercise.id)")
    }
}

private struct RhythmStars: View {
    let count: Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Image(systemName: index < count ? "star.fill" : "star").font(.caption).foregroundStyle(index < count ? Color.mint : Color.outline)
            }
        }.accessibilityHidden(true)
    }
}

/// One exercise: pattern, tempo, the map, the count-in, the strip and the result.
private struct RhythmExerciseScreen: View {
    @Bindable var session: Session
    @Bindable var trainer: RhythmTrainerController
    let exercise: RhythmExercise
    @Binding var tempo: Int
    @Binding var guide: Bool
    let next: RhythmExercise?
    let choose: (RhythmExercise) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                header
                RhythmPatternLane(exercise: exercise, current: trainer.currentStep)
                tempoRow
                status
                RhythmHandpanMap(target: target, enabled: true) { kind, time in trainer.tap(kind, at: time) }
                    .frame(maxWidth: .infinity)
                // After a take the result card offers Again, so Start steps aside: one prominent action.
                if trainer.phase != .finished || trainer.score == nil { startButton }
                if trainer.phase == .playing || trainer.phase == .finished { strip }
                if let score = trainer.score, trainer.phase == .finished { result(score) }
            }.padding(StudioMetrics.standard)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(exercise.title)).font(StudioTypography.title)
            Text(verbatim: String(format: NSLocalizedString("Level %d · %d BPM", comment: "Rhythm trainer"), exercise.level, tempo))
                .font(.subheadline).foregroundStyle(Color.muted)
        }.accessibilityElement(children: .combine)
    }

    private var tempoRow: some View {
        HStack(spacing: 8) {
            Button { tempo = max(40, tempo - 4) } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                .buttonStyle(StudioQuietButtonStyle()).accessibilityLabel("Slower").accessibilityIdentifier("trainer.tempo.down")
            Text(verbatim: String(format: NSLocalizedString("%d BPM", comment: "Rhythm trainer"), tempo)).font(StudioTypography.value).frame(minWidth: 80)
                .accessibilityIdentifier("trainer.tempo")
            Button { tempo = min(200, tempo + 4) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                .buttonStyle(StudioQuietButtonStyle()).accessibilityLabel("Faster").accessibilityIdentifier("trainer.tempo.up")
            Spacer()
            Toggle("Hear the pattern", isOn: $guide).toggleStyle(.button).font(.caption.weight(.semibold)).frame(minHeight: 44)
                .accessibilityIdentifier("trainer.guide")
        }
        .disabled(trainer.isRunning)
    }

    @ViewBuilder private var status: some View {
        switch trainer.phase {
        case .countIn(let beat):
            HStack(spacing: 10) {
                Text("Get ready").font(.headline)
                Text(verbatim: "\(beat)").font(StudioTypography.readout).foregroundStyle(Color.mint).contentTransition(.numericText())
            }.frame(maxWidth: .infinity).accessibilityElement(children: .combine).accessibilityIdentifier("trainer.countin")
        case .playing:
            Text("Play along").font(.headline).frame(maxWidth: .infinity).accessibilityIdentifier("trainer.playing")
        case .idle, .finished:
            Text("Tap the ding for dum and a field for tak.").font(.caption).foregroundStyle(Color.muted).frame(maxWidth: .infinity)
        }
    }

    /// What to play next, outlined on the map while a take runs.
    private var target: RhythmStrokeKind? {
        guard trainer.phase == .playing, let step = trainer.currentStep else { return nil }
        return (exercise.strokes.first { $0.step >= step } ?? exercise.strokes.first)?.kind.surface
    }

    private var startButton: some View {
        Button {
            if trainer.isRunning { trainer.stop() } else { trainer.start(exercise, bpm: tempo, guide: guide, session: session) }
        } label: {
            Label(LocalizedStringKey(trainer.isRunning ? "Stop" : "Start the exercise"), systemImage: trainer.isRunning ? "stop.fill" : "play.fill")
        }
        .buttonStyle(StudioActionStyle(color: trainer.isRunning ? .record : .mint))
        .disabled(session.recording || session.armed)
        .accessibilityIdentifier("trainer.start")
    }

    private var strip: some View {
        RhythmTimingStrip(exercise: exercise, bpm: trainer.bpm, passes: trainer.passes, score: trainer.phase == .finished ? trainer.score : nil, live: trainer.live)
    }

    private func result(_ score: RhythmScore) -> some View {
        RhythmResultCard(score: score, tempo: tempo, hasNext: next != nil && score.stars >= 2,
                         again: { trainer.start(exercise, bpm: tempo, guide: guide, session: session) },
                         slower: { tempo = max(40, tempo - 8); trainer.start(exercise, bpm: tempo, guide: guide, session: session) },
                         faster: { tempo = min(200, tempo + 8); trainer.start(exercise, bpm: tempo, guide: guide, session: session) },
                         nextExercise: { if let next { choose(next) } })
    }
}

/// The pattern as a lane of steps: D dum, T tak, S slap, g ghost, with beats marked.
private struct RhythmPatternLane: View {
    let exercise: RhythmExercise
    let current: Int?

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<exercise.totalSteps, id: \.self) { step in cell(step) }
        }
        .frame(maxWidth: .infinity, minHeight: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Pattern"))
        .accessibilityValue(Text(verbatim: exercise.lane))
        .accessibilityIdentifier("trainer.lane")
    }

    private func cell(_ step: Int) -> some View {
        let stroke = exercise.strokes.first { $0.step == step }
        let barStart = step % exercise.grid == 0 && step > 0
        let weight: Font.Weight = stroke == nil ? .regular : .bold
        let color: Color = stroke == nil ? .muted : (stroke?.kind == .dum ? .mint : .studioText)
        let fill: Color = step % exercise.stepsPerBeat == 0 ? .raised : .panel
        let playing = current == step
        return Text(verbatim: stroke?.kind.glyph ?? "·")
            .font(.system(.caption, design: .monospaced, weight: weight))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(fill)
            .overlay(alignment: .leading) { if barStart { Rectangle().fill(Color.outline).frame(width: 1.5) } }
            .overlay { if playing { RoundedRectangle(cornerRadius: 3).strokeBorder(Color.studioText, lineWidth: 1.5) } }
    }
}

// MARK: - The map

/// A handpan seen from above: the ding in the centre (dum) and eight tone fields (tak) in the
/// usual zig-zag order. Drawn in SwiftUI; touches go to a native surface on top so a tap is
/// timed when the finger lands, not when it lifts.
struct RhythmHandpanMap: View {
    var target: RhythmStrokeKind?
    var enabled: Bool
    let onTap: (RhythmStrokeKind, TimeInterval) -> Void
    @State private var lit: Int?
    static let fields = 8

    var body: some View {
        GeometryReader { geometry in
            let side = Self.side(for: geometry.size.width)
            ZStack {
                Circle().fill(Color.panel).overlay { Circle().strokeBorder(Color.outline, lineWidth: 0.75) }
                    .frame(width: side, height: side)
                ForEach(0..<Self.fields, id: \.self) { index in field(index, side: side) }
                ding(side: side)
                HandpanTouchSurface(enabled: enabled) { kind, field, time in
                    lit = field
                    onTap(kind, time)
                    Task { @MainActor in try? await Task.sleep(for: .milliseconds(120)); if lit == field { lit = nil } }
                }
                .frame(width: side, height: side)
                .accessibilityHidden(true)
            }
            .frame(width: geometry.size.width, height: side)
        }
        .frame(height: 300)
    }

    static func side(for width: CGFloat) -> CGFloat { max(260, min(width - 32, 300)) }

    /// Clockwise from 12 o'clock: even fields at 180° + (k+1)δ, odd at 180° − kδ (δ = 180°/n).
    static func angle(_ index: Int) -> Double {
        let delta = 180.0 / Double(fields)
        return index % 2 == 0 ? 180 + Double(index + 1) * delta : 180 - Double(index) * delta
    }

    private func ding(side: CGFloat) -> some View {
        let fill: Color = Color.mint.opacity(lit == -1 ? 0.45 : 0.14)
        let aimed = target == .dum
        let stroke: Color = aimed ? .studioText : .mint
        let width: CGFloat = aimed ? 2.5 : 1.5
        return Circle()
            .fill(fill)
            .overlay { Circle().strokeBorder(stroke, lineWidth: width) }
            .overlay { Text("Dum").font(.system(.subheadline, design: .monospaced, weight: .semibold)).foregroundStyle(Color.studioText) }
            .frame(width: side * 0.34, height: side * 0.34)
            .accessibilityElement()
            .accessibilityLabel(Text("Ding: dum"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTap(.dum, CACurrentMediaTime()) }
            .accessibilityIdentifier("trainer.ding")
    }

    private func field(_ index: Int, side: CGFloat) -> some View {
        let radians = Self.angle(index) * .pi / 180
        let radius = side * 0.36
        let fill: Color = lit == index ? Color.mint.opacity(0.45) : .raised
        let aimed = target == .tak
        let stroke: Color = aimed ? .studioText : .outline
        let width: CGFloat = aimed ? 2 : 0.75
        let x = radius * CGFloat(sin(radians)), y = -radius * CGFloat(cos(radians))
        return Ellipse()
            .fill(fill)
            .overlay { Ellipse().strokeBorder(stroke, lineWidth: width) }
            .frame(width: side * 0.22, height: side * 0.17)
            .rotationEffect(.degrees(Self.angle(index)))
            .offset(x: x, y: y)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Field %d: tak", comment: "Rhythm trainer"), index + 1)))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTap(.tak, CACurrentMediaTime()) }
            .accessibilityIdentifier("trainer.field.\(index)")
    }
}

/// Native multi-touch for the map: each finger that lands is a stroke, timed by the touch.
struct HandpanTouchSurface: UIViewRepresentable {
    var enabled: Bool
    /// Kind, field (−1 = ding) and the touch's timestamp.
    let onHit: (RhythmStrokeKind, Int, TimeInterval) -> Void

    func makeUIView(context: Context) -> HandpanTouchView { HandpanTouchView() }
    func updateUIView(_ view: HandpanTouchView, context: Context) {
        view.onHit = onHit
        view.isUserInteractionEnabled = enabled
    }
}

final class HandpanTouchView: UIView {
    var onHit: ((RhythmStrokeKind, Int, TimeInterval) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let found = hit(touch.location(in: self)) else { continue }
            onHit?(found.kind, found.field, touch.timestamp)
        }
    }

    /// The ding (a little generous), else the nearest field inside the shell.
    func hit(_ point: CGPoint) -> (kind: RhythmStrokeKind, field: Int)? {
        let side = min(bounds.width, bounds.height)
        guard side > 0 else { return nil }
        let dx = point.x - bounds.midX, dy = point.y - bounds.midY
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance <= side / 2 else { return nil }
        if distance <= side * 0.17 * 1.1 { return (.dum, -1) }
        let radius = side * 0.36
        var best = 0, bestDistance = CGFloat.greatestFiniteMagnitude
        for index in 0..<RhythmHandpanMap.fields {
            let radians = RhythmHandpanMap.angle(index) * .pi / 180
            let x = radius * sin(radians), y = -radius * cos(radians)
            let d = ((dx - x) * (dx - x) + (dy - y) * (dy - y)).squareRoot()
            if d < bestDistance { bestDistance = d; best = index }
        }
        return (.tak, best)
    }
}

// MARK: - Timing strip and result

/// Hairlines for every expected stroke; dots above (late) or below (early) by the offset:
/// filled ≤ 25 ms, hollow with a caret ≤ 60 ms, hollow with an arrow beyond, × missed, ▲ extra.
private struct RhythmTimingStrip: View {
    let exercise: RhythmExercise
    let bpm: Double
    let passes: Int
    let score: RhythmScore?
    let live: [RhythmTrainerController.LiveHit]
    @State private var selected: Int?

    private struct Mark: Identifiable {
        let id: Int
        let time: Double
        let offset: Double?
        let missed: Bool
        let extra: Bool
    }

    private var duration: Double { RhythmClick.takeSeconds(exercise, bpm: bpm, passes: passes) }
    private var expected: [Double] { score?.expectedTimes ?? RhythmScorer.expected(exercise, bpm: bpm, passes: passes).map(\.time) }

    private var marks: [Mark] {
        if let score {
            let hits = score.perStep.enumerated().compactMap { index, offset -> Mark? in
                if offset == nil && score.optional[index] { return nil }
                return Mark(id: index, time: score.expectedTimes[index], offset: offset, missed: offset == nil, extra: false)
            }
            return hits + score.extraTimes.enumerated().map { Mark(id: 10_000 + $0.offset, time: $0.element, offset: nil, missed: false, extra: true) }
        }
        return live.map { Mark(id: $0.id, time: $0.time, offset: $0.offsetMs, missed: false, extra: $0.offsetMs == nil) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Color.outline).frame(height: 0.75).offset(y: 31)
                    ForEach(Array(expected.enumerated()), id: \.offset) { _, time in
                        Rectangle().fill(Color.outline).frame(width: 0.75, height: 24).position(x: x(time, geometry.size.width), y: 31)
                    }
                    ForEach(marks) { mark in markView(mark).position(x: x(mark.time, geometry.size.width), y: 31 - y(mark.offset)) }
                }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in select(near: point.x, width: geometry.size.width) }
            }
            .frame(height: 62)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Timing"))
            .accessibilityValue(Text(verbatim: summary))
            .accessibilityIdentifier("trainer.strip")
            if let selected, let mark = marks.first(where: { $0.id == selected }) {
                Text(verbatim: describe(mark)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
            }
        }
    }

    private func x(_ time: Double, _ width: CGFloat) -> CGFloat {
        let inset: CGFloat = 8
        return inset + CGFloat(max(0, min(1, time / max(0.001, duration)))) * (width - inset * 2)
    }
    /// ±60 ms → ±20 pt, late is up.
    private func y(_ offset: Double?) -> CGFloat { CGFloat(max(-60, min(60, offset ?? 0)) / 60 * 20) }

    @ViewBuilder private func markView(_ mark: Mark) -> some View {
        if mark.missed {
            Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Color.muted)
        } else if mark.extra {
            Image(systemName: "triangle.fill").font(.caption2).foregroundStyle(Color.muted)
        } else if let offset = mark.offset, abs(offset) <= 25 {
            Circle().fill(Color.mint).frame(width: 8, height: 8)
        } else {
            VStack(spacing: 0) {
                if (mark.offset ?? 0) > 0 { Image(systemName: abs(mark.offset ?? 0) > 60 ? "arrow.up" : "chevron.up").font(.caption2) }
                Circle().strokeBorder(Color.studioText, lineWidth: 1.5).frame(width: 8, height: 8)
                if (mark.offset ?? 0) < 0 { Image(systemName: abs(mark.offset ?? 0) > 60 ? "arrow.down" : "chevron.down").font(.caption2) }
            }.foregroundStyle(Color.studioText)
        }
    }

    private func select(near position: CGFloat, width: CGFloat) {
        selected = marks.min { abs(x($0.time, width) - position) < abs(x($1.time, width) - position) }?.id
    }

    private func describe(_ mark: Mark) -> String { RhythmTimingStrip.describe(number: mark.extra ? nil : mark.id + 1, offset: mark.offset, missed: mark.missed) }

    static func describe(number: Int?, offset: Double?, missed: Bool) -> String {
        guard let number else { return NSLocalizedString("Extra stroke", comment: "Rhythm trainer") }
        if missed { return String(format: NSLocalizedString("Hit %d · missed", comment: "Rhythm trainer"), number) }
        let ms = Int((offset ?? 0).rounded())
        if ms == 0 { return String(format: NSLocalizedString("Hit %d · on the beat", comment: "Rhythm trainer"), number) }
        return ms > 0 ? String(format: NSLocalizedString("Hit %d · %d ms late", comment: "Rhythm trainer"), number, ms)
                      : String(format: NSLocalizedString("Hit %d · %d ms early", comment: "Rhythm trainer"), number, -ms)
    }

    private var summary: String {
        let late = marks.filter { ($0.offset ?? 0) > 25 }.count, early = marks.filter { ($0.offset ?? 0) < -25 }.count
        return String(format: NSLocalizedString("%d strokes, %d late, %d early", comment: "Rhythm trainer"), marks.count, late, early)
    }
}

private struct RhythmResultCard: View {
    let score: RhythmScore
    let tempo: Int
    let hasNext: Bool
    let again: () -> Void
    let slower: () -> Void
    let faster: () -> Void
    let nextExercise: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "\(score.percent) %").font(StudioTypography.display)
                Spacer()
                RhythmStars(count: score.stars).scaleEffect(1.4)
            }
            Text(verbatim: counts).font(.subheadline.monospacedDigit())
            Text(verbatim: offsetLine).font(.subheadline).foregroundStyle(Color.muted)
            Text(verbatim: RhythmCoach.tip(score)).font(.callout).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("trainer.tip")
            // One prominent action (Again), then the tempo choices side by side.
            Button(action: again) { Label("Again", systemImage: "arrow.counterclockwise") }.buttonStyle(StudioActionStyle()).accessibilityIdentifier("trainer.again")
            HStack(spacing: StudioMetrics.tight) {
                Button(action: slower) { Label("Slower", systemImage: "tortoise") }.buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("trainer.slower")
                Button(action: faster) { Label("Faster", systemImage: "hare") }.buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("trainer.faster")
            }
            if hasNext {
                Button(action: nextExercise) { Label("Next exercise", systemImage: "chevron.right").frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget) }
                    .buttonStyle(StudioQuietButtonStyle()).font(StudioTypography.action).accessibilityIdentifier("trainer.next")
            }
            DisclosureGroup("Every hit") {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(score.perStep.enumerated()), id: \.offset) { index, offset in
                        if !(offset == nil && score.optional[index]) {
                            Text(verbatim: RhythmTimingStrip.describe(number: index + 1, offset: offset, missed: offset == nil))
                                .font(.caption.monospacedDigit()).frame(minHeight: 22, alignment: .leading)
                                .accessibilityIdentifier("trainer.hit.\(index)")
                        }
                    }
                }
            }.font(.caption).accessibilityIdentifier("trainer.hits")
        }
        .padding(StudioMetrics.compact)
        .modifier(StudioSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.score")
    }

    private var counts: String {
        String(format: NSLocalizedString("On time %d · Close %d · Missed %d · Extra %d", comment: "Rhythm trainer"), score.good, score.close, score.missed, score.extra)
    }

    private var offsetLine: String {
        let ms = Int(score.meanOffsetMs.rounded())
        let tendency = NSLocalizedString(score.tendency.title, comment: "Rhythm tendency")
        if ms == 0 { return String(format: NSLocalizedString("%@ · on the beat · %d BPM", comment: "Rhythm trainer"), tendency, tempo) }
        let offset = ms > 0 ? String(format: NSLocalizedString("%d ms late", comment: "Rhythm trainer"), ms) : String(format: NSLocalizedString("%d ms early", comment: "Rhythm trainer"), -ms)
        return String(format: NSLocalizedString("%@ · %@ · %d BPM", comment: "Rhythm trainer"), tendency, offset, tempo)
    }
}
