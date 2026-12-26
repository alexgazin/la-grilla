import SwiftUI
import MusicDomain

// MARK: - 60 · The vocal studio's tools (group H): strings, the pitch graph's data and the graph itself
//
// Group A's `VocalStudioView` owns the screen, its title and the `vocal.mode` segments, and shows
// `VocalToolsPanel` under them: Pitch (`PitchGraphView`), Harmony (`HarmonyView`) and Words
// (`LyricsWordsView`). The graph is functional drawing (rows, curves, note blobs), never glass.

/// Strings of the vocal tools: `VocalTools.strings` (group H) first, then group A's `Vocal.strings`,
/// so each key lives in one table and `Localizable.strings` stays frozen.
enum VocalText {
    private static let missing = "\u{1}"
    static func t(_ key: String) -> String {
        let own = NSLocalizedString(key, tableName: "VocalTools", value: missing, comment: "")
        return own == missing ? NSLocalizedString(key, tableName: "Vocal", comment: "") : own
    }
    static func f(_ key: String, _ arguments: CVarArg...) -> String { String(format: t(key), arguments: arguments) }
    /// For components that take a `LocalizedStringKey`: the already localized text as its own key.
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(t(key)) }
    /// A formatted text as a key (numbers and names already filled in).
    static func keyed(_ key: String, _ arguments: CVarArg...) -> LocalizedStringKey { LocalizedStringKey(String(format: t(key), arguments: arguments)) }
    /// A counted phrase from `VocalTools.stringsdict`.
    static func count(_ key: String, _ value: Int) -> String {
        String.localizedStringWithFormat(NSLocalizedString(key, tableName: "VocalTools", comment: ""), value)
    }
    static func countKey(_ key: String, _ value: Int) -> LocalizedStringKey { LocalizedStringKey(count(key, value)) }
    static func number(_ value: Int) -> String { NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal) }
    static func percent(_ unit: Double) -> String {
        let formatter = NumberFormatter(); formatter.numberStyle = .percent; formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: unit)) ?? "\(Int((unit * 100).rounded()))%"
    }
    /// "+32 c" / "+32 ц".
    static func cents(_ semitones: Double) -> String {
        let value = Int((semitones * 100).rounded())
        return f("%@ c", (value > 0 ? "+" : value < 0 ? "−" : "±") + number(abs(value)))
    }
    static func milliseconds(_ value: Double) -> String { f("%@ ms", number(Int(value.rounded()))) }
}

/// The three modes of the vocal studio under group A's segments (0 Pitch, 1 Harmony, 2 Words).
struct VocalToolsPanel: View {
    @Bindable var session: Session
    let trackID: UUID
    let mode: Int

    var body: some View {
        switch mode {
        case 1: HarmonyView(session: session, trackID: trackID)
        case 2: LyricsWordsView(session: session, trackID: trackID)
        default: PitchGraphView(session: session, trackID: trackID)
        }
    }
}

/// A note on the graph: a sung note of the lead (lime) or a harmony note (amber).
struct VocalBlob: Identifiable, Equatable {
    let id: UUID
    let index: Int
    /// The take of a sung note (nil for harmony notes).
    let assetID: UUID?
    /// Song seconds.
    let start: Double
    let end: Double
    /// As sung (fractional MIDI); for a harmony note, its pitch.
    let sung: Double
    /// Where the note heads to.
    let target: Double
    let inKey: Bool
    let unsure: Bool
    let edited: Bool
    let syllable: String?
    let harmony: Bool
    /// A harmony voice other than the chosen one (amber at 60 %).
    var dimmed = false
}

/// One point of a pitch curve in song seconds; NaN pitch breaks the line.
struct VocalCurvePoint: Equatable {
    let t: Double
    let midi: Double
}

/// What the graph draws for a vocal track, computed once per project revision (never per transport
/// tick): the lead's notes with their targets, the source and corrected curves, the scale's rows.
@MainActor @Observable final class VocalGraphData {
    private(set) var lead: [VocalBlob] = []
    private(set) var source: [VocalCurvePoint] = []
    private(set) var corrected: [VocalCurvePoint] = []
    private(set) var low = 55
    private(set) var high = 76
    /// Song seconds from 0 to the end of the track's last take.
    private(set) var length: Double = 8
    private(set) var scale: Set<Int> = Set(0..<12)
    /// A handpan song lights only the instrument's notes.
    private(set) var instrument: Set<Int>?
    @ObservationIgnored private var key = ""

    func refresh(_ project: Project, trackID: UUID, framesVersion: Int, frames: (AudioAssetRecord) -> VoiceTakeFrames?) {
        let next = "\(project.id)|\(project.revision)|\(trackID)|\(framesVersion)"
        guard next != key, let track = project.audioTracks?.first(where: { $0.id == trackID }) else { return }
        key = next
        let bpm = project.bpm
        let spans = SungLine.spans(project, track: track)
        length = max(8, spans.map { AudioTrackEditing.seconds(ticks: $0.end, bpm: bpm) }.max() ?? 8)
        let records = Dictionary((project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var snaps: [UUID: PitchCurve.Snap] = [:]
        for take in project.voiceTakes ?? [] { snaps[take.assetID] = PitchCurve.snap(for: take, project: project, track: track) }
        lead = SungLine.notes(project, track: track).enumerated().map { index, placed in
            let take = project.voiceTake(placed.assetID)
            let snap = snaps[placed.assetID] ?? .chromatic
            let target = take.map { data in PitchCurve.targetCenter(of: placed.note, take: data, snap: snap) } ?? placed.note.pitch
            let start = AudioTrackEditing.seconds(ticks: placed.tick, bpm: bpm)
            return VocalBlob(id: placed.note.id, index: index, assetID: placed.assetID, start: start,
                             end: start + AudioTrackEditing.seconds(ticks: placed.duration, bpm: bpm), sung: placed.note.pitch, target: target,
                             inKey: PitchCurve.inKey(target, snap: snap, at: placed.note.onset), unsure: placed.note.isUnsure,
                             edited: take?.edit(for: placed.note.id) != nil, syllable: placed.note.syllable, harmony: false)
        }
        let pitches = lead.flatMap { [$0.sung, $0.target] }
        let lowest = Int((pitches.min() ?? 60).rounded(.down)) - 3, highest = Int((pitches.max() ?? 72).rounded(.up)) + 3
        low = min(lowest, (lowest + highest) / 2 - 6); high = max(highest, low + 12)
        let first = project.voiceTakes?.first { take in spans.contains { span in span.assetID == take.assetID } }
        scale = first.map { take in take.scale == .chromatic ? Set(0..<12) : (take.snapScale?.pitchClasses ?? project.pitchClasses) } ?? project.pitchClasses
        instrument = first?.snapScale == nil ? project.instrumentPitches.map { pitches in Set(pitches) } : nil
        var sourcePoints: [VocalCurvePoint] = [], correctedPoints: [VocalCurvePoint] = []
        var curves: [UUID: PitchCurve.Curve] = [:]
        for span in spans {
            guard let record = records[span.assetID], let take = project.voiceTake(span.assetID), let takeFrames = frames(record) else { continue }
            let curve = curves[span.assetID] ?? PitchCurve.curve(take: take, frames: takeFrames, snap: snaps[span.assetID] ?? .chromatic)
            curves[span.assetID] = curve
            let songStart = AudioTrackEditing.seconds(ticks: span.start, bpm: bpm)
            let spanSeconds = AudioTrackEditing.seconds(ticks: span.end - span.start, bpm: bpm)
            let from = max(0, VoiceTakeFrames.frame(span.offset)), to = min(takeFrames.count, VoiceTakeFrames.frame(span.offset + spanSeconds))
            guard to > from else { continue }
            for k in from..<to {
                let t = songStart + Double(k) / VoiceTakeFrames.framesPerSecond - span.offset
                let midi = takeFrames.midi(k)
                sourcePoints.append(VocalCurvePoint(t: t, midi: midi ?? .nan))
                correctedPoints.append(VocalCurvePoint(t: t, midi: midi.map { curve.midi(k) ?? $0 } ?? .nan))
            }
            sourcePoints.append(VocalCurvePoint(t: songStart + spanSeconds, midi: .nan))
            correctedPoints.append(VocalCurvePoint(t: songStart + spanSeconds, midi: .nan))
        }
        source = sourcePoints
        corrected = correctedPoints
    }
}

/// The graph: overview, bar ruler and the field with rows, curves and note blobs (design §2.2).
struct VocalGraph: View {
    let data: VocalGraphData
    var harmonies: [VocalBlob] = []
    @Binding var start: Double
    @Binding var bars: Double
    let secondsPerBar: Double
    /// Where the song plays, in seconds of the take. 84: asked for by the line itself (`VocalPlayhead`), so the notes are not drawn anew
    /// thirty times a second. Nil: no line.
    let playhead: (@MainActor () -> Double?)?
    let selected: UUID?
    let height: CGFloat
    let name: (Int) -> String
    var leadInteractive = true
    /// Words mode: the syllable under each blob (caption, ivory).
    var showsSyllables = false
    var onSelect: (VocalBlob) -> Void = { _ in }
    var onPitch: (VocalBlob, Double) -> Void = { _, _ in }
    var onToggle: (VocalBlob) -> Void = { _ in }
    var onShift: (VocalBlob, Double, Double) -> Void = { _, _, _ in }
    var onTapEmpty: ((Double, Int) -> Void)? = nil
    @State private var scrollOrigin: Double?
    @State private var zoomOrigin: Double?

    static let keys: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            overview.frame(height: 24)
            ruler.frame(height: 20)
            GeometryReader { proxy in field(size: proxy.size) }
                .frame(height: max(160, height - 44))
        }
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private var visibleSeconds: Double { bars * secondsPerBar }

    // MARK: Overview and ruler

    private var overview: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, total = max(data.length, visibleSeconds)
            Canvas { context, size in
                for blob in data.lead {
                    let x = CGFloat(blob.start / total) * size.width, w = max(1, CGFloat((blob.end - blob.start) / total) * size.width)
                    context.fill(Path(CGRect(x: x, y: size.height * 0.35, width: w, height: size.height * 0.3)), with: .color(Color.mint.opacity(0.6)))
                }
                let frame = CGRect(x: CGFloat(start / total) * size.width, y: 1, width: max(8, CGFloat(visibleSeconds / total) * size.width), height: size.height - 2)
                context.stroke(Path(roundedRect: frame, cornerRadius: 4), with: .color(Color.studioText.opacity(0.8)), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let at = Double(drag.location.x / max(1, width)) * total - visibleSeconds / 2
                start = max(0, min(max(0, total - visibleSeconds), at))
            })
        }
        .accessibilityElement()
        .accessibilityLabel(VocalText.key("The whole take"))
        .accessibilityValue(Text(verbatim: VocalText.f("bars %@–%@", VocalText.number(Int(start / secondsPerBar) + 1), VocalText.number(Int((start + visibleSeconds) / secondsPerBar)))))
        .accessibilityAdjustableAction { direction in
            let step = visibleSeconds * (direction == .increment ? 1 : -1)
            start = max(0, min(max(0, data.length - visibleSeconds), start + step))
        }
        .accessibilityIdentifier("vocal.overview")
    }

    private var ruler: some View {
        Canvas { context, size in
            let pps = (size.width - Self.keys) / CGFloat(visibleSeconds)
            var bar = Int(start / secondsPerBar)
            while Double(bar) * secondsPerBar < start + visibleSeconds {
                let x = Self.keys + CGFloat(Double(bar) * secondsPerBar - start) * pps
                if x >= Self.keys {
                    context.draw(Text(verbatim: "\(bar + 1)").font(StudioTypography.index).foregroundStyle(Color.muted), at: CGPoint(x: x + 3, y: size.height / 2), anchor: .leading)
                    context.fill(Path(CGRect(x: x, y: size.height - 6, width: 1, height: 6)), with: .color(Color.outline))
                }
                bar += 1
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Field

    private func field(size: CGSize) -> some View {
        let geometry = GraphGeometry(size: size, start: start, seconds: visibleSeconds, low: data.low, high: data.high, keys: Self.keys)
        return ZStack(alignment: .topLeading) {
            Canvas { context, _ in draw(&context, geometry) }
                .contentShape(Rectangle())
                .gesture(scroll(geometry))
                .simultaneousGesture(zoom)
                .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                    guard let onTapEmpty, tap.location.x > Self.keys else { return }
                    onTapEmpty(geometry.time(tap.location.x), geometry.pitch(tap.location.y))
                })
                .accessibilityHidden(true)
            if let playhead { VocalPlayhead(read: playhead, geometry: geometry) }
            ForEach(visible(data.lead)) { blob in blobView(blob, geometry: geometry, interactive: leadInteractive) }
            ForEach(visible(harmonies)) { blob in blobView(blob, geometry: geometry, interactive: true) }
        }
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(VocalText.key("Pitch graph"))
        .accessibilityIdentifier("vocal.graph")
    }

    private func visible(_ blobs: [VocalBlob]) -> [VocalBlob] {
        blobs.filter { $0.end > start && $0.start < start + visibleSeconds }
    }

    private func blobView(_ blob: VocalBlob, geometry: GraphGeometry, interactive: Bool) -> some View {
        VocalBlobView(blob: blob, geometry: geometry, selected: selected == blob.id, name: name(Int(blob.target.rounded())), interactive: interactive,
                      showsSyllable: showsSyllables, onSelect: onSelect, onPitch: onPitch, onToggle: onToggle, onShift: onShift)
    }

    private func scroll(_ geometry: GraphGeometry) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag in
                if scrollOrigin == nil { scrollOrigin = start }
                let moved = Double(drag.translation.width / geometry.pixelsPerSecond)
                start = max(0, min(max(0, data.length - visibleSeconds), (scrollOrigin ?? start) - moved))
            }
            .onEnded { _ in scrollOrigin = nil }
    }

    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged { pinch in
                if zoomOrigin == nil { zoomOrigin = bars }
                bars = max(2, min(16, (zoomOrigin ?? bars) / Double(pinch.magnification)))
            }
            .onEnded { _ in zoomOrigin = nil }
    }

    private func draw(_ context: inout GraphicsContext, _ geometry: GraphGeometry) {
        // Rows: the scale's notes lightly lit, the rest darker; a handpan lights only its notes.
        for pitch in data.low...data.high {
            let y = geometry.y(Double(pitch)), rowHeight = geometry.rowHeight
            let lit = data.instrument.map { $0.contains(pitch) } ?? data.scale.contains(((pitch % 12) + 12) % 12)
            let rect = CGRect(x: geometry.keys, y: y - rowHeight / 2, width: geometry.size.width - geometry.keys, height: rowHeight)
            context.fill(Path(rect), with: .color(lit ? Color.keyboardIvory.opacity(0.04) : Color.black.opacity(0.12)))
            if pitch % 12 == 0 {
                context.draw(Text(verbatim: name(pitch)).font(StudioTypography.index).foregroundStyle(Color.muted), at: CGPoint(x: 2, y: y), anchor: .leading)
            }
        }
        context.fill(Path(CGRect(x: geometry.keys - 1, y: 0, width: 1, height: geometry.size.height)), with: .color(Color.outline))
        stroke(&context, data.source, geometry: geometry, color: Color.keyboardIvory.opacity(0.5), width: 1)
        stroke(&context, data.corrected, geometry: geometry, color: Color.keyboardIvory, width: 1.5)
    }

    private func stroke(_ context: inout GraphicsContext, _ points: [VocalCurvePoint], geometry: GraphGeometry, color: Color, width: CGFloat) {
        guard !points.isEmpty else { return }
        let from = points.partitioningIndex { $0.t >= start - 0.05 }
        var path = Path(), open = false
        var index = from
        while index < points.count, points[index].t <= start + visibleSeconds + 0.05 {
            let point = points[index]
            if point.midi.isNaN { open = false }
            else {
                let location = CGPoint(x: geometry.x(point.t), y: geometry.y(point.midi))
                if open { path.addLine(to: location) } else { path.move(to: location); open = true }
            }
            index += 1
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

/// Seconds and pitches to points in the field.
struct GraphGeometry {
    let size: CGSize
    let start: Double
    let seconds: Double
    let low: Int
    let high: Int
    let keys: CGFloat
    var pixelsPerSecond: CGFloat { (size.width - keys) / CGFloat(max(0.5, seconds)) }
    var rowHeight: CGFloat { size.height / CGFloat(max(1, high - low + 1)) }
    func x(_ t: Double) -> CGFloat { keys + CGFloat(t - start) * pixelsPerSecond }
    func y(_ midi: Double) -> CGFloat { size.height - (CGFloat(midi - Double(low)) + 0.5) * rowHeight }
    func time(_ x: CGFloat) -> Double { start + Double((x - keys) / pixelsPerSecond) }
    func pitch(_ y: CGFloat) -> Int { Int((Double((size.height - y) / rowHeight) - 0.5 + Double(low)).rounded()) }
}

/// The line where the song plays, asked for by itself: only it is drawn with every read of the engine.
private struct VocalPlayhead: View {
    let read: @MainActor () -> Double?
    let geometry: GraphGeometry
    var body: some View {
        if let second = read(), second >= geometry.start, second <= geometry.start + geometry.seconds {
            Rectangle().fill(Color.keyboardIvory).frame(width: 1.5, height: geometry.size.height)
                .offset(x: geometry.x(second) - 0.75)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// A note blob: drag up or down by semitones (hold half a second first for cents), double-tap for
/// "in key" ↔ "as sung", the selected one shows handles that move its start and end.
struct VocalBlobView: View {
    let blob: VocalBlob
    let geometry: GraphGeometry
    let selected: Bool
    let name: String
    let interactive: Bool
    var showsSyllable = false
    let onSelect: (VocalBlob) -> Void
    let onPitch: (VocalBlob, Double) -> Void
    let onToggle: (VocalBlob) -> Void
    let onShift: (VocalBlob, Double, Double) -> Void
    @State private var lift: CGFloat = 0
    @State private var fine = false
    @State private var began: Date?
    @State private var startMove: CGFloat = 0
    @State private var endMove: CGFloat = 0

    private var tint: Color { blob.harmony ? Color.harmony : Color.mint }
    private var width: CGFloat { max(10, CGFloat(blob.end - blob.start) * geometry.pixelsPerSecond + endMove - startMove) }
    private var shownLift: CGFloat {
        guard !fine else { return lift }
        return (lift / geometry.rowHeight).rounded() * geometry.rowHeight
    }

    var body: some View {
        capsule
            .frame(width: width, height: 14)
            .frame(minWidth: 24, minHeight: 44)
            .contentShape(Rectangle())
            .overlay { if selected && interactive { handles } }
            .position(x: geometry.x(blob.start) + startMove + width / 2, y: geometry.y(blob.target) + shownLift)
            // 84 · The taps are the inner gestures and the drag runs beside them. The other way round the drag, which begins
            // with the touch, kept every tap: a note could not be chosen, nor switched between "in key" and "as sung".
            .onTapGesture(count: 2) { if interactive { onToggle(blob) } }
            .onTapGesture { if interactive { onSelect(blob) } }
            .simultaneousGesture(drag, including: interactive ? .all : .subviews)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(Text(verbatim: value))
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            .accessibilityAction { if interactive { onSelect(blob) } }
            .accessibilityAdjustableAction { direction in
                guard interactive else { return }
                onPitch(blob, blob.target.rounded() + (direction == .increment ? 1 : -1))
            }
            .accessibilityAction(named: Text(verbatim: VocalText.t("As sung"))) { if interactive && blob.edited { onToggle(blob) } }
            .accessibilityIdentifier(blob.harmony ? "vocal.harmony.note.\(blob.index)" : "vocal.note.\(blob.index)")
    }

    private var capsule: some View {
        let dashed = !blob.harmony && (blob.unsure || !blob.inKey)
        return Capsule()
            .fill(blob.unsure ? Color.clear : tint.opacity(blob.dimmed && !selected ? 0.13 : 0.22))
            .overlay {
                Capsule().strokeBorder(dashed && !blob.inKey ? Color.keyboardIvory.opacity(0.8) : tint.opacity(blob.dimmed && !selected ? 0.6 : 1),
                                       style: StrokeStyle(lineWidth: selected ? 2.5 : 1.5, dash: dashed ? [4, 3] : []))
            }
            .overlay(alignment: .bottom) {
                if showsSyllable, let syllable = blob.syllable {
                    Text(verbatim: syllable == LyricAligner.melisma ? "—" : syllable)
                        .font(.caption).foregroundStyle(Color.keyboardIvory).fixedSize().offset(y: 16)
                }
            }
            .overlay(alignment: .top) {
                if selected {
                    Text(verbatim: name + " · " + VocalText.cents(blob.sung - blob.target.rounded()))
                        .font(StudioTypography.index).foregroundStyle(Color.studioText).fixedSize().offset(y: -18)
                }
            }
    }

    private var handles: some View {
        HStack {
            handle(isStart: true)
            Spacer(minLength: 0)
            handle(isStart: false)
        }
        .frame(width: width + 44)
    }

    private func handle(isStart: Bool) -> some View {
        Capsule().fill(tint).frame(width: 8, height: 24)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { drag in if isStart { startMove = drag.translation.width } else { endMove = drag.translation.width } }
                .onEnded { drag in
                    let seconds = Double(drag.translation.width / geometry.pixelsPerSecond)
                    startMove = 0; endMove = 0
                    onShift(blob, isStart ? seconds : 0, isStart ? 0 : seconds)
                })
            .accessibilityHidden(true)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if began == nil { began = value.time }
                if abs(value.translation.height) < 6 {
                    if let began, value.time.timeIntervalSince(began) >= 0.5, !fine { fine = true; Luz.Haptics.selection() }
                    return
                }
                lift = value.translation.height
            }
            .onEnded { value in
                defer { lift = 0; fine = false; began = nil }
                guard abs(value.translation.height) >= 6 else { return }
                let semitones = Double(-value.translation.height / geometry.rowHeight)
                onPitch(blob, fine ? blob.target + semitones : (blob.target + semitones).rounded())
            }
    }

    private var label: String {
        let kind = blob.harmony ? VocalText.t("harmony") : ""
        let base = VocalText.f("Note %@, %@", VocalText.number(blob.index + 1), name)
        let words = blob.syllable.map { ", " + VocalText.f("syllable %@", $0) } ?? ""
        return [base, kind].filter { !$0.isEmpty }.joined(separator: ", ") + words
    }

    private var value: String {
        if blob.harmony { return name }
        if blob.unsure && !blob.edited { return VocalText.t("unsure") }
        return blob.inKey ? VocalText.t("in key") : VocalText.cents(blob.sung - blob.target.rounded())
    }
}

private extension Array {
    /// The first index whose element satisfies `belongs` (the array is partitioned by it).
    func partitioningIndex(where belongs: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if belongs(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
