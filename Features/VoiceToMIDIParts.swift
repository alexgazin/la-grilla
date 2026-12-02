import SwiftUI
import MusicDomain

// 59 · The pieces of "Voice to MIDI" (design 5): the LED level meter, the live trace, the mini roll
// with bends and vibrato, beatbox lanes, the chord strip, teaching beatbox sounds, the "Hear as…"
// list and the guide. Functional drawing only (meters, curves, roll); decorative art comes from
// the asset catalog.

/// 59 · `LuzLevelMeter`: twelve LED segments across the width, 12 pt tall; the top two are coral.
/// The peak holds for a second. It reads a snapshot 30 times a second, never the audio stream.
struct LuzLevelMeter: View {
    /// dBFS (−60 … 0).
    let level: Double
    var segments = 12
    var height: CGFloat = 12
    var hint: VoiceLiveTrace.Hint = .good
    @State private var peak = -120.0
    @State private var peakAt = Date.distantPast

    private func lit(_ decibels: Double) -> Int { Int(((min(0, max(-60, decibels)) + 60) / 60 * Double(segments)).rounded()) }

    var body: some View {
        let count = lit(level), held = lit(peak)
        HStack(spacing: 3) {
            ForEach(0..<segments, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color(index, on: index < count || index == held - 1))
                    .frame(height: height)
            }
        }
        .onChange(of: level) { _, value in
            let now = Date()
            if value >= peak || now.timeIntervalSince(peakAt) > 1 { peak = value; peakAt = now }
        }
        .accessibilityElement()
        .accessibilityLabel("Level")
        .accessibilityValue(Text(LocalizedStringKey(Self.hintKey(hint))))
    }

    private func color(_ index: Int, on: Bool) -> Color {
        guard on else { return Color.raised }
        return index >= segments - 2 ? Color.record : Color.mint
    }

    /// The hint under the meter (design 5.4).
    static func hintKey(_ hint: VoiceLiveTrace.Hint) -> String {
        switch hint {
        case .good: "Sounds good"
        case .quiet: "Too quiet: move closer"
        case .loud: "Too loud: back off a little"
        case .noisy: "Noisy around you; notes may be off"
        }
    }
}

/// 59 · The live trace while recording (96 pt, matte): the pitch line with notes appearing
/// (melody), hits on three lanes (beatbox) or chord names by beat (chords). With Reduce Motion it
/// fills in pages of eight seconds instead of scrolling.
struct VoiceLiveTraceView: View {
    let mode: VoiceMode
    let snapshot: VoiceLiveTrace.Snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var window: ClosedRange<Double> {
        let now = snapshot.seconds, span = VoiceLiveTrace.window
        if reduceMotion { let page = floor(now / span) * span; return page...(page + span) }
        return max(0, now - span)...max(span, now)
    }

    var body: some View {
        Canvas { context, size in
            let range = window
            func x(_ time: Double) -> CGFloat { CGFloat((time - range.lowerBound) / (range.upperBound - range.lowerBound)) * size.width }
            switch mode {
            case .melody: drawMelody(context, size: size, x: x)
            case .beatbox: drawHits(context, size: size, x: x)
            case .chords: drawChords(context, size: size, x: x)
            }
        }
        .frame(height: 96)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Live trace")
    }

    private func drawMelody(_ context: GraphicsContext, size: CGSize, x: (Double) -> CGFloat) {
        let pitched = snapshot.points.compactMap { point in point.midi.map { (point.time, $0) } }
        guard let low = pitched.map(\.1).min(), let high = pitched.map(\.1).max() else { return }
        let bottom = floor(low) - 2, top = ceil(high) + 2
        func y(_ midi: Double) -> CGFloat { size.height * CGFloat(1 - (midi - bottom) / max(1, top - bottom)) }
        // Notes appear where the pitch holds steady (80 ms or more within half a semitone).
        var start = 0
        while start < pitched.count {
            var end = start + 1
            while end < pitched.count, abs(pitched[end].1 - pitched[start].1) < 0.5, pitched[end].0 - pitched[end - 1].0 < 0.05 { end += 1 }
            if pitched[end - 1].0 - pitched[start].0 >= 0.08 {
                let pitch = pitched[start].1.rounded()
                let rect = CGRect(x: x(pitched[start].0), y: y(pitch) - 3, width: max(3, x(pitched[end - 1].0) - x(pitched[start].0)), height: 6)
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(.mint.opacity(0.55)))
            }
            start = end
        }
        var line = Path()
        var previous: Double?
        for (time, midi) in pitched {
            let point = CGPoint(x: x(time), y: y(midi))
            if let previous, time - previous < 0.05 { line.addLine(to: point) } else { line.move(to: point) }
            previous = time
        }
        context.stroke(line, with: .color(.studioText), lineWidth: 1)
    }

    private func drawHits(_ context: GraphicsContext, size: CGSize, x: (Double) -> CGFloat) {
        let lanes: [[BeatboxClass]] = [[.kick], [.snare, .rim], [.closedHat, .openHat]]
        for (row, kinds) in lanes.enumerated() {
            let y = size.height * (CGFloat(row) + 0.5) / 3
            var guide = Path(); guide.move(to: CGPoint(x: 0, y: y)); guide.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(guide, with: .color(.raised), lineWidth: 1)
            for hit in snapshot.hits where kinds.contains(hit.kind) {
                context.fill(Path(ellipseIn: CGRect(x: x(hit.time) - 5, y: y - 5, width: 10, height: 10)), with: .color(.drums))
            }
        }
    }

    private func drawChords(_ context: GraphicsContext, size: CGSize, x: (Double) -> CGFloat) {
        for mark in snapshot.chords {
            let text = Text(verbatim: mark.symbol).font(.system(.callout, design: .rounded, weight: .semibold)).foregroundStyle(Color.harmony)
            context.draw(text, at: CGPoint(x: x(mark.time), y: size.height / 2), anchor: .leading)
        }
    }
}

/// 59 · The mini roll of a melody result (168 pt) with its 24 pt overview: lime note bars, the
/// bend as a 1 pt ivory line and the vibrato as an ivory sine starting after its delay, unsure
/// notes as dashed outlines, the selected note outlined with its name above it. Each note is an
/// accessible button `voice.roll.note.N`.
struct VoiceMiniRoll: View {
    let notes: [NoteEvent]
    let length: Int
    let bpm: Double
    @Binding var selected: UUID?
    let name: (Int) -> String
    var enabled = true
    @State private var start = 0
    private var visibleTicks: Int { 4 * barTicks }

    private var span: Int { min(max(barTicks, length), visibleTicks) }
    private var pitchRange: ClosedRange<Int> {
        let low = max(0, (notes.map(\.pitch).min() ?? 60) - 2), high = min(127, (notes.map(\.pitch).max() ?? 72) + 2)
        return low...max(low + 6, high)
    }

    var body: some View {
        VStack(spacing: 6) {
            if length > visibleTicks { overview }
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    grid(geo.size)
                    ForEach(visibleNotes) { entry in noteButton(entry.note, index: entry.index, size: geo.size) }
                }
            }
            .frame(height: 168)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("voice.roll")
        }
    }

    private struct Visible: Identifiable {
        let index: Int
        let note: NoteEvent
        var id: UUID { note.id }
    }

    private var visibleNotes: [Visible] {
        notes.enumerated().filter { $0.element.tick + $0.element.duration > start && $0.element.tick < start + span }.map { Visible(index: $0.offset, note: $0.element) }
    }

    private func frame(_ note: NoteEvent, _ size: CGSize) -> CGRect {
        let keys: CGFloat = 28, width = size.width - keys
        let rows = CGFloat(pitchRange.count), rowHeight = size.height / rows
        let x = keys + CGFloat(note.tick - start) / CGFloat(span) * width
        let y = CGFloat(pitchRange.upperBound - note.pitch) * rowHeight
        return CGRect(x: x, y: y + 1, width: max(6, CGFloat(note.duration) / CGFloat(span) * width - 1), height: max(6, rowHeight - 2))
    }

    private func grid(_ size: CGSize) -> some View {
        Canvas { context, size in
            let rows = pitchRange.count, rowHeight = size.height / CGFloat(rows)
            for (row, pitch) in pitchRange.reversed().enumerated() {
                let y = CGFloat(row) * rowHeight
                let black = [1, 3, 6, 8, 10].contains(pitch % 12)
                context.fill(Path(CGRect(x: 0, y: y, width: 28, height: rowHeight)), with: .color(black ? .ink : .raised))
                if pitch % 12 == 0 {
                    context.draw(Text(verbatim: name(pitch)).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Color.muted),
                                 at: CGPoint(x: 2, y: y + rowHeight / 2), anchor: .leading)
                }
                var line = Path(); line.move(to: CGPoint(x: 28, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(.raised), lineWidth: 0.5)
            }
            for beat in stride(from: (start + ppq - 1) / ppq * ppq, through: start + span, by: ppq) {
                let x = 28 + CGFloat(beat - start) / CGFloat(span) * (size.width - 28)
                var line = Path(); line.move(to: CGPoint(x: x, y: 0)); line.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(line, with: .color(beat % barTicks == 0 ? .outline : .raised), lineWidth: beat % barTicks == 0 ? 1 : 0.5)
            }
            for note in visibleNotes.map(\.note) { drawNote(note, context: context, size: size) }
        }
        .allowsHitTesting(false)
    }

    private func drawNote(_ note: NoteEvent, context: GraphicsContext, size: CGSize) {
        let rect = frame(note, size)
        let shape = Path(roundedRect: rect, cornerRadius: 3)
        let unsure = (note.confidence ?? 1) < TranscribedNote.uncertainBelow
        if unsure {
            context.stroke(shape, with: .color(.studioText.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        } else {
            context.fill(shape, with: .color(.mint.opacity(0.85)))
        }
        if note.id == selected {
            context.stroke(shape, with: .color(.studioText), lineWidth: 1.5)
            context.draw(Text(verbatim: name(note.pitch)).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.studioText),
                         at: CGPoint(x: rect.minX, y: max(6, rect.minY - 7)), anchor: .leading)
        }
        guard let expression = note.expression, !expression.isEmpty else { return }
        let rowHeight = size.height / CGFloat(pitchRange.count)
        let ticksPerSecond = max(1, bpm) / 60 * Double(ppq)
        var curve = Path()
        var x = rect.minX
        while x <= rect.maxX {
            let tick = Double(x - rect.minX) / Double(max(1, rect.width)) * Double(note.duration)
            let cents = expression.curve(atSeconds: tick / ticksPerSecond, bpm: bpm)
            let point = CGPoint(x: x, y: rect.midY - CGFloat(cents / 100) * rowHeight)
            if x == rect.minX { curve.move(to: point) } else { curve.addLine(to: point) }
            x += 2
        }
        context.stroke(curve, with: .color(.keyboardIvory), lineWidth: 1)
    }

    private func noteButton(_ note: NoteEvent, index: Int, size: CGSize) -> some View {
        let rect = frame(note, size)
        let words = VoiceNotes.descriptionKeys(note).map { NSLocalizedString($0, comment: "Note expression") }
        return Button { selected = note.id; Luz.Haptics.selection() } label: {
            Color.clear.frame(width: max(44, rect.width), height: max(44, rect.height)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityLabel(Text(verbatim: name(note.pitch)))
        .accessibilityValue(Text(verbatim: words.joined(separator: ", ")))
        .accessibilityAddTraits(note.id == selected ? .isSelected : [])
        .accessibilityIdentifier("voice.roll.note.\(index)")
    }

    /// The whole take with a frame around the visible part; drag the frame to scroll the roll.
    private var overview: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let range = pitchRange
                for note in notes {
                    let x = CGFloat(note.tick) / CGFloat(max(1, length)) * size.width
                    let y = CGFloat(range.upperBound - note.pitch) / CGFloat(range.count) * size.height
                    context.fill(Path(CGRect(x: x, y: y, width: max(1, CGFloat(note.duration) / CGFloat(max(1, length)) * size.width), height: 2)), with: .color(.mint))
                }
                let frame = CGRect(x: CGFloat(start) / CGFloat(max(1, length)) * size.width, y: 0.5, width: CGFloat(span) / CGFloat(max(1, length)) * size.width, height: size.height - 1)
                context.stroke(Path(roundedRect: frame, cornerRadius: 3), with: .color(.studioText), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let tick = Int(value.location.x / max(1, geo.size.width) * CGFloat(length)) - span / 2
                start = max(0, min(max(0, length - span), tick / ppq * ppq))
            })
        }
        .frame(height: 24)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Overview")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? barTicks : -barTicks
            start = max(0, min(max(0, length - span), start + step))
        }
        .accessibilityIdentifier("voice.roll.overview")
    }
}

/// 59 · Beatbox lanes: kick, snare, closed and open hat (rim when used); hits as dots in the drum
/// colour, brightness by velocity, unsure hits as dashed rings. Each hit opens a menu to change or
/// delete it (`voice.beatbox.hit.N`).
struct VoiceBeatboxLanes: View {
    let hits: [TranscribedHit]
    let duration: Double
    let change: (Int, BeatboxClass?) -> Void
    var enabled = true

    private var lanes: [BeatboxClass] {
        var kinds: [BeatboxClass] = [.kick, .snare, .closedHat, .openHat]
        if hits.contains(where: { $0.kind == .rim }) { kinds.append(.rim) }
        return kinds
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let rowHeight = size.height / CGFloat(lanes.count)
                    for index in lanes.indices {
                        let y = rowHeight * (CGFloat(index) + 0.5)
                        var line = Path(); line.move(to: CGPoint(x: 84, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(line, with: .color(.raised), lineWidth: 1)
                    }
                }
                ForEach(lanes.indices, id: \.self) { index in
                    Text(LocalizedStringKey(lanes[index].title)).font(.caption).foregroundStyle(Color.muted)
                        .frame(width: 80, alignment: .leading)
                        .position(x: 44, y: geo.size.height / CGFloat(lanes.count) * (CGFloat(index) + 0.5))
                }
                ForEach(hits.indices, id: \.self) { index in hitMenu(index, size: geo.size) }
            }
        }
        .frame(height: CGFloat(lanes.count) * 44)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice.beatbox.lanes")
    }

    private func hitMenu(_ index: Int, size: CGSize) -> some View {
        let hit = hits[index]
        let row = lanes.firstIndex(of: hit.kind) ?? 0
        let x = 88 + CGFloat(hit.onset / max(0.1, duration)) * (size.width - 96)
        let y = size.height / CGFloat(lanes.count) * (CGFloat(row) + 0.5)
        return Menu {
            ForEach(BeatboxClass.allCases, id: \.self) { kind in
                Button(LocalizedStringKey(kind.title)) { change(index, kind) }
            }
            Button("Delete", role: .destructive) { change(index, nil) }
        } label: {
            ZStack {
                if hit.isUnsure {
                    Circle().strokeBorder(Color.drums, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).frame(width: 14, height: 14)
                } else {
                    Circle().fill(Color.drums.opacity(0.35 + 0.65 * Double(hit.velocity) / 127)).frame(width: 12, height: 12)
                }
            }
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(!enabled)
        .position(x: x, y: y)
        .accessibilityLabel(Text(LocalizedStringKey(hit.kind.title)))
        .accessibilityValue(Text(LocalizedStringKey(hit.isUnsure ? "unsure" : "")))
        .accessibilityIdentifier("voice.beatbox.hit.\(index)")
    }
}

/// 59 · The chord strip: chips by length (never narrower than 44 pt) with the bass after a slash
/// and three confidence dots; below 50 % a dashed outline and "?". Each chip opens its three
/// candidates with percentages and "Remove" (`voice.chord.N`, `voice.chord.N.alt.0…2`).
struct VoiceChordStrip: View {
    let chords: [TranscribedChord]
    let choose: (Int, Chord) -> Void
    let remove: (Int) -> Void
    var enabled = true

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(chords.indices, id: \.self) { index in chip(index) }
            }
            .padding(6)
        }
        .scrollIndicators(.hidden)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice.chords.strip")
    }

    private func percent(_ value: Double) -> Int { Int((value * 100).rounded()) }

    private func chip(_ index: Int) -> some View {
        let chord = chords[index]
        let options = [(chord: chord.chord, confidence: chord.confidence)] + chord.alternatives
        let level = chord.dots == 3 ? "confidence.high" : chord.dots == 2 ? "confidence.medium" : "confidence.low"
        let value = String(format: NSLocalizedString("confidence %@, %lld%%", comment: "Chord confidence"), NSLocalizedString(level, comment: "Chord confidence"), percent(chord.confidence))
        return Menu {
            ForEach(options.indices, id: \.self) { option in
                Button(String(format: NSLocalizedString("%@ · %lld%%", comment: "Chord candidate"), options[option].chord.symbol, percent(options[option].confidence))) {
                    choose(index, options[option].chord)
                }
                .accessibilityIdentifier("voice.chord.\(index).alt.\(option)")
            }
            Button("Remove", role: .destructive) { remove(index) }
        } label: {
            VStack(spacing: 4) {
                Text(verbatim: chord.chord.symbol + (chord.isUnsure ? "?" : "")).font(.system(.callout, design: .rounded, weight: .semibold))
                    .foregroundStyle(Color.studioText)
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { dot in
                        Circle().fill(dot < chord.dots ? Color.harmony : Color.raised).frame(width: 5, height: 5)
                    }
                }
                .accessibilityHidden(true)
            }
            .frame(minWidth: max(44, CGFloat(chord.duration) * 28), minHeight: 52)
            .background(Color.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            .overlay {
                if chord.isUnsure {
                    RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)
                        .strokeBorder(Color.studioText.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
            }
        }
        .disabled(!enabled)
        .accessibilityLabel(Text(verbatim: chord.chord.symbol))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityIdentifier("voice.chord.\(index)")
    }
}

/// 59 · "Teach me your sounds" (`voice.beatbox.calibration`): three hits of kick, snare and hat
/// (and optionally the open hat), refused when a sound is too close to one already taught; then a
/// check that lights the pad heard. Stored only on this iPhone.
struct VoiceCalibrationView: View {
    @Bindable var session: Session
    let capture: VoiceCaptureController
    let done: (BeatboxCalibration?) -> Void
    @State private var calibration = BeatboxCalibration()
    @State private var step = 0
    @State private var openHat = false
    @State private var consumed = Set<Double>()
    @State private var refused: BeatboxClass?
    @State private var heard: BeatboxClass?
    @State private var lease: UUID?
    @State private var fixtureTask: Task<Void, Never>?

    private var steps: [BeatboxClass] { openHat ? [.kick, .snare, .closedHat, .openHat] : [.kick, .snare, .closedHat] }
    private var finished: Bool { step >= steps.count }
    private var fixture: Bool { Build59Launch.current.voiceFixture == "beatbox-calibration" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                Text("Teach me your sounds").font(StudioTypography.title)
                Text("Each sound 3 times, about 30 seconds. It's stored only on this iPhone.").font(.callout).foregroundStyle(Color.muted)
                ForEach(steps.indices, id: \.self) { index in stepField(index) }
                if !openHat && !finished {
                    Button("Add open hat") { openHat = true }.frame(minHeight: 44).accessibilityIdentifier("voice.beatbox.step.3")
                }
                if let refused { LuzNotice(kind: .caution, text: LocalizedStringKey(Self.refusalKey(refused))) }
                if finished { check }
                LuzLevelMeter(level: capture.trace.level, height: 8, hint: capture.trace.hint)
            }
            .padding(StudioMetrics.standard)
        }
        .background(Color.ink)
        .navigationTitle("Teach me your sounds").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Skip") { finish(save: false) }.accessibilityIdentifier("voice.beatbox.skip") } }
        .safeAreaBar(edge: .bottom) {
            Button { finish(save: true) } label: { Text("Done").foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight) }
                .luzFloatingAction(prominent: true)
                .disabled(!calibration.isComplete)
                .padding(.horizontal, StudioMetrics.standard)
                .accessibilityIdentifier("voice.beatbox.done")
        }
        .accessibilityIdentifier("voice.beatbox.calibration")
        .onChange(of: capture.trace) { _, trace in take(trace) }
        .task { start() }
        .onDisappear { stopListening() }
    }

    static func refusalKey(_ kind: BeatboxClass) -> String {
        switch kind {
        case .kick: "That sounds like the kick. Try something sharper."
        case .snare: "That sounds like the snare. Try something sharper."
        default: "That sounds like the hat. Try something sharper."
        }
    }

    static func titleKey(_ kind: BeatboxClass) -> String { kind == .closedHat ? "Hat" : kind.title }

    static func hintKey(_ kind: BeatboxClass) -> String {
        switch kind {
        case .kick: "Say “boom” or “p”"
        case .snare: "Say “ka” or “psh”"
        case .openHat: "Say “tsss”, long"
        default: "Say “ts” or “tss”"
        }
    }

    private func stepField(_ index: Int) -> some View {
        let kind = steps[index], count = calibration.count(kind), current = index == step
        return VStack(spacing: 10) {
            Text(LocalizedStringKey(Self.titleKey(kind))).font(StudioTypography.title)
            Text(LocalizedStringKey(Self.hintKey(kind))).font(.callout).foregroundStyle(Color.muted)
            HStack(spacing: 8) {
                ForEach(0..<BeatboxCalibration.examplesPerClass, id: \.self) { dot in
                    Circle().fill(dot < count ? Color.drums : Color.raised).frame(width: 12, height: 12)
                }
            }
            .animation(Luz.Motion.snap, value: count)
        }
        .frame(maxWidth: .infinity, minHeight: current ? 200 : 88)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.surface, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.surface, style: .continuous).strokeBorder(current ? Color.drums : Color.outline, lineWidth: current ? 1.5 : 0.75) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(Self.titleKey(kind))))
        .accessibilityValue(Text(verbatim: String(format: NSLocalizedString("%@, %lld of 3", comment: "Beatbox step"), NSLocalizedString(Self.titleKey(kind), comment: "Beatbox step"), count)))
        .accessibilityIdentifier("voice.beatbox.step.\(index)")
    }

    /// The check after teaching: the pad heard lights up.
    private var check: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Done. Make any sound and I'll show what I heard.").font(.callout)
            HStack(spacing: 8) {
                ForEach([BeatboxClass.kick, .snare, .closedHat], id: \.self) { kind in
                    Text(LocalizedStringKey(Self.titleKey(kind))).font(StudioTypography.pad)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(heard == kind ? Color.drums : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.pad, style: .continuous))
                        .foregroundStyle(heard == kind ? Color.ink : Color.studioText)
                }
            }
        }
    }

    private func start() {
        if fixture { feedFixture(); return }
        guard session.ensureAudio(), let lease = session.beginMicrophone(stop: { capture.stop() }) else { return }
        self.lease = lease
        Task { await capture.listen(audio: session.audio) }
    }

    /// UI tests: three synthetic examples per step, never the microphone.
    private func feedFixture() {
        fixtureTask = Task { @MainActor in
            for kind in [BeatboxClass.kick, .snare, .closedHat] {
                for example in VoiceFixtures.calibrationExamples(kind) {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    offer(example)
                }
            }
        }
    }

    private func take(_ trace: VoiceLiveTrace.Snapshot) {
        for hit in trace.hits where hit.final && !consumed.contains(hit.time) {
            consumed.insert(hit.time)
            offer(hit.features)
        }
    }

    private func offer(_ features: BeatboxFeatures) {
        guard !finished else {
            heard = calibration.classify(features)?.kind
            return
        }
        let kind = steps[step]
        switch calibration.add(features, as: kind) {
        case .accepted:
            refused = nil
            Luz.Haptics.hit(velocity: 70)
            if calibration.count(kind) >= BeatboxCalibration.examplesPerClass { step += 1 }
        case .soundsLike(let other): refused = other
        case .full: step += 1
        }
    }

    private func finish(save: Bool) {
        stopListening()
        if save, calibration.isComplete { calibration.save() }
        done(save && calibration.isComplete ? calibration : nil)
    }

    private func stopListening() {
        fixtureTask?.cancel(); fixtureTask = nil
        if capture.isCapturing { capture.stop() }
        if let lease { session.endMicrophone(lease); self.lease = nil }
    }
}

/// 59 · "More…" of "Hear as…": every melodic instrument of the catalog, pick one and "Hear it
/// this way". (Group D's browser in pick mode replaces this list when it is there.)
struct VoiceHearAsList: View {
    let selected: String?
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choice: String?

    private var entries: [InstrumentEntry] { InstrumentCatalog.all.filter { $0.roles.contains(.melody) && !$0.isKit } }

    var body: some View {
        List(entries) { entry in
            Button { choice = entry.id } label: {
                HStack {
                    Text(verbatim: VoiceInstrumentName.of(entry)).foregroundStyle(Color.studioText)
                    Spacer()
                    if (choice ?? selected) == entry.id { Image(systemName: "checkmark").foregroundStyle(Color.mint).accessibilityHidden(true) }
                }
                .frame(minHeight: 44)
            }
            .accessibilityAddTraits((choice ?? selected) == entry.id ? .isSelected : [])
            .accessibilityIdentifier("voice.hear-as.row.\(entry.id)")
        }
        .navigationTitle("Hear as…").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Hear it this way") { if let id = choice ?? selected { pick(id) }; dismiss() }.disabled((choice ?? selected) == nil)
            }
        }
    }
}

/// Instrument names from the generated `Instruments.strings` (group B), else the catalog's English.
enum VoiceInstrumentName {
    static func of(_ entry: InstrumentEntry) -> String {
        NSLocalizedString(entry.titleKey, tableName: "Instruments", value: entry.title, comment: "Instrument name")
    }
}

/// 59 · The guide (`voice.guide`, a medium sheet): how to get good results, and resetting the
/// taught beatbox sounds.
struct VoiceGuideSheet: View {
    let resetSounds: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(["A quiet room works best.", "Headphones keep the beat out of the mic.", "One melody at a time.", "Whistling works too.",
                         "Takes are up to 120 seconds.", "The voice recording stays in the project and in portable exports."], id: \.self) { line in
                    Text(LocalizedStringKey(line)).font(.callout)
                }
                Button("Reset my sounds", role: .destructive) { resetSounds(); dismiss() }.frame(minHeight: 44)
            }
            .navigationTitle("Recording guide").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}
