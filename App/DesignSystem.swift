import SwiftUI
import UIKit
import MusicDomain

/// Luz design system: motion, haptics, radii and the shared instrument and
/// empty-state components. Rules and sources: docs/DESIGN_SYSTEM_RU.md.
enum Luz {
    /// Springs in Apple's duration/bounce model.
    enum Motion {
        static let tap = Animation.spring(duration: 0.18, bounce: 0)
        static let release = Animation.spring(duration: 0.32, bounce: 0.25)
        static let snap = Animation.spring(duration: 0.30, bounce: 0.15)
        static let morph = Animation.spring(duration: 0.45, bounce: 0.12)
        static let gentle = Animation.spring(duration: 0.6, bounce: 0)
        /// Light on an instrument fades after release; contact itself is never animated.
        static let glowDecay = Animation.easeOut(duration: 0.22)

        // 58-LG §3а · Glass springs. bilalgursen/liquid-glass (MIT) gives them as ω and ζ;
        // in SwiftUI that is response 2π/ω and dampingFraction ζ. Only the numbers are taken.
        /// Glass that follows a finger: about 0.18 s behind it (ω 40, ζ 0.999).
        static let drag = Animation.interactiveSpring(response: 0.16, dampingFraction: 1.0)
        /// Our own glass press, only where `.interactive()` is not doing it (ω 16, ζ 0.6).
        static let glassPress = Animation.spring(response: 0.39, dampingFraction: 0.6)
        /// A puck or chip sliding to its new place (ω 14, ζ 0.75), the tempo of `morph`.
        static let glassSlide = Animation.spring(response: 0.45, dampingFraction: 0.75)
        /// A drop of glass appearing: a hint, the toast, the selection bar (ω 13, ζ 0.7).
        static let glassIn = Animation.spring(response: 0.48, dampingFraction: 0.7)
        /// A drop of glass leaving (ω 5, ζ 0.72).
        static let glassOut = Animation.spring(response: 1.26, dampingFraction: 0.72)
        /// Settling after a stretch or a slide that was let go early.
        static let glassSettle = Animation.spring(duration: 0.5, bounce: 0.42)

        /// Reduce Motion snaps a glass spring to its end: no animation at all.
        static func glass(_ animation: Animation, reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : animation
        }
    }

    enum Radius {
        static let key: CGFloat = 6
        static let cell: CGFloat = 10
        static let pad: CGFloat = 14
        static let card: CGFloat = 14
        static let surface: CGFloat = 18
        static let sheet: CGFloat = 22
    }

    /// One haptic vocabulary for the whole app (generators are kept prepared).
    /// 66 · Short, consistent and optional (guidelines report, «Жесты и хаптика»): each haptic matches something
    /// seen, Settings › Haptics turns them all off, and none plays while the built-in microphone records.
    @MainActor enum Haptics {
        private static let selector = UISelectionFeedbackGenerator()
        private static let light = UIImpactFeedbackGenerator(style: .light)
        private static let medium = UIImpactFeedbackGenerator(style: .medium)
        private static let soft = UIImpactFeedbackGenerator(style: .soft)
        private static let notifier = UINotificationFeedbackGenerator()

        /// 66 · Settings › Haptics (on by default).
        static let preferenceKey = "studio.haptics"
        static var enabled: Bool { UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true }
        /// 66 · Switched on, and the built-in microphone is not recording (it would hear the Taptic Engine).
        static var plays: Bool { HapticsPolicy.plays(enabled: enabled, builtInMicrophoneOpen: MicrophoneHaptics.builtInMicrophoneOpen) }

        /// Detents, snapping, segment changes, 0 dB on a fader.
        static func selection() { guard plays else { return }; selector.selectionChanged(); selector.prepare() }
        /// A played instrument; intensity follows velocity (1...127).
        static func hit(velocity: Int) { guard plays else { return }; light.impactOccurred(intensity: CGFloat(min(127, max(1, velocity))) / 127); light.prepare() }
        static func transportStart() { guard plays else { return }; medium.impactOccurred(); medium.prepare() }
        static func transportStop() { guard plays else { return }; soft.impactOccurred(); soft.prepare() }
        /// 66 · A command done by a gesture (the two-finger Undo): one light tap.
        static func tap() { guard plays else { return }; light.impactOccurred(); light.prepare() }
        /// 66 · A loop drawn on the ruler lands: one firm tap as the loop colour fills it.
        static func loopSet() { guard plays else { return }; medium.impactOccurred(intensity: 0.6); medium.prepare() }
        static func success() { guard plays else { return }; notifier.notificationOccurred(.success) }
        static func warning() { guard plays else { return }; notifier.notificationOccurred(.warning) }
        static func error() { guard plays else { return }; notifier.notificationOccurred(.error) }
    }
}

/// An instrument face: opaque, slightly raised; when played it sinks 3% and
/// lights from inside in its track colour. Contact is drawn in the same frame;
/// only the light's decay animates, and only after release.
struct LitInstrument: ViewModifier {
    let color: Color
    let isDown: Bool
    var radius: CGFloat = Luz.Radius.pad
    /// 0...1, e.g. the hit velocity; scales the light.
    var intensity: Double = 1
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let high = contrast == .increased
        content
            .background {
                // Halo outside the face: a precomputed gradient, never a blur (real-time rule).
                if !high {
                    RoundedRectangle(cornerRadius: radius + 8, style: .continuous)
                        .fill(RadialGradient(colors: [color.opacity(0.45 * intensity), color.opacity(0)], center: .center, startRadius: 0, endRadius: 90))
                        .padding(-8)
                        .opacity(isDown ? 1 : 0)
                        .animation(isDown || reduceMotion ? nil : Luz.Motion.glowDecay, value: isDown)
                        .allowsHitTesting(false)
                }
            }
            .background {
                ZStack {
                    shape.fill(LinearGradient(colors: [Color.raised, Color.panel], startPoint: .top, endPoint: .bottom))
                    // The lit layer: solid track colour plus a centred bloom.
                    shape.fill(color).opacity(isDown ? (high ? 1 : 0.55 + 0.45 * intensity) : 0)
                    shape.fill(RadialGradient(colors: [Color.white.opacity(high ? 0 : 0.35 * intensity), .clear], center: .center, startRadius: 0, endRadius: 80))
                        .opacity(isDown ? 1 : 0)
                }
                .animation(isDown || reduceMotion ? nil : Luz.Motion.glowDecay, value: isDown)
            }
            .overlay {
                shape.strokeBorder(isDown ? color : Color.outline.opacity(high ? 1 : 0.8), lineWidth: isDown || high ? 1.5 : 0.75)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                // The light edge that makes a surface read as raised.
                if !high {
                    Capsule().fill(Color.studioText.opacity(isDown ? 0.28 : 0.10)).frame(height: 1)
                        .padding(.horizontal, radius * 0.8).padding(.top, 1).allowsHitTesting(false)
                }
            }
            .scaleEffect(isDown && !reduceMotion ? 0.97 : 1)
            .transaction { if isDown { $0.animation = nil } }
    }
}

extension View {
    func litInstrument(_ color: Color, isDown: Bool, radius: CGFloat = Luz.Radius.pad, intensity: Double = 1) -> some View {
        modifier(LitInstrument(color: color, isDown: isDown, radius: radius, intensity: intensity))
    }
}

/// One symbol, one line, one action, on a flat matte surface. With `art`, an illustration from
/// the asset catalog (an ArtPlate) sits above the symbol; nothing is drawn in code.
struct LuzEmptyState: View {
    let symbol: String
    let title: LocalizedStringKey
    var detail: LocalizedStringKey? = nil
    var action: (title: LocalizedStringKey, run: () -> Void)? = nil
    var secondary: (title: LocalizedStringKey, run: () -> Void)? = nil
    /// An asset catalog image name, e.g. "empty-trainer"; skipped while the catalog lacks it.
    var art: String? = nil
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 40
    @State private var greeted = false

    var body: some View {
        VStack(spacing: 12) {
            if let art, UIImage(named: art) != nil { ArtPlate(asset: art, height: 120) }
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(Color.mint)
                .symbolRenderingMode(.hierarchical)
                // Luz: the empty state greets once with a bounce (system symbol effects honour Reduce Motion).
                .symbolEffect(.bounce.up, options: .nonRepeating, value: greeted)
                .onAppear { greeted = true }
                .accessibilityHidden(true)
            Text(title).font(StudioTypography.title.width(.expanded)).multilineTextAlignment(.center)
            if let detail { Text(detail).font(.callout).foregroundStyle(Color.muted).multilineTextAlignment(.center) }
            if let action { Button(action.title, action: action.run).buttonStyle(StudioActionStyle()).frame(maxWidth: 280) }
            if let secondary { Button(secondary.title, action: secondary.run).buttonStyle(StudioActionStyle(prominent: false)).frame(maxWidth: 280) }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.surface, style: .continuous))
    }
}

/// 58 · Artwork from the asset catalog clipped to a tile's shape (genre covers and the like),
/// decorative and hidden from VoiceOver because the tile's text names it. Without the image the
/// tile is a flat fill with the SF Symbol; nothing is drawn in code.
struct LuzArtTile<S: Shape>: View {
    let asset: String
    let symbol: String
    let shape: S
    var side: CGFloat = 56

    var body: some View {
        // 84 · The plate takes the touches and the picture none: a wide picture reached past the tile unseen.
        Color.raised
            .overlay {
                if UIImage(named: asset) != nil {
                    Image(asset).resizable().scaledToFill().allowsHitTesting(false)
                } else {
                    Image(systemName: symbol).font(.title3.weight(.bold)).foregroundStyle(Color.muted)
                }
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .accessibilityHidden(true)
    }
}

/// Circular transport key: sinks on press, glows (gradient, no blur) while on.
struct TransportKeyStyle: ButtonStyle {
    var color: Color = .mint
    var isOn = false
    var diameter: CGFloat = 58
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .foregroundStyle(Color.ink)
            .frame(width: diameter, height: diameter)
            .background(color, in: Circle())
            .overlay { Circle().strokeBorder(Color.studioText.opacity(contrast == .increased ? 0.6 : 0.15), lineWidth: 1) }
            // The glow is a shadow, not an oversized background: it must never widen the
            // key's frame (a 1.6× halo pushed the landscape Play key off the screen edge).
            .shadow(color: contrast != .increased && isOn ? color.opacity(0.55) : .clear, radius: diameter * 0.22)
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : pressed ? Luz.Motion.tap : Luz.Motion.release, value: pressed)
            .animation(reduceMotion ? nil : Luz.Motion.snap, value: isOn)
    }
}

/// System forms on the Luz ink background with mint tint and 52 pt rows.
struct LuzForm: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(Color.ink)
            .tint(.mint)
            .environment(\.defaultMinListRowHeight, 52)
    }
}

extension View {
    func luzForm() -> some View { modifier(LuzForm()) }
}

/// Highlights a song range while the playhead is inside it. Only this small view
/// observes the 30 Hz transport tick, so large screens do not re-render with it.
struct PlayingHighlight: View {
    let audio: AudioController
    let range: Range<Int>
    let color: Color
    var radius: CGFloat = Luz.Radius.cell
    var fill = true
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let on = audio.playing && range.contains(Int(audio.tick))
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if fill && contrast != .increased { shape.fill(color.opacity(0.14)) }
            shape.strokeBorder(color, lineWidth: 1.5)
        }
        .opacity(on ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The grid playhead line and marker, isolated from the grid body.
/// 65 · Andrey: the line "seems to jump" when you follow it. It moved only when the transport was read
/// (30 times a second, 15 in eco mode, through a main-actor hop that jitters), so on a 120 Hz screen it
/// stood still for several frames and then leapt. Now it is drawn every display frame (30 a second in eco
/// mode) from the audio clock: between reads it runs on at the clock's speed and eases out any error.
struct GridPlayhead: View {
    let audio: AudioController
    let barWidth: CGFloat
    let height: CGFloat
    /// 56 · Extra space above the ruler (the parts band in the chords view).
    var top: CGFloat = 0
    /// 65 · Where playback wraps or stops (ticks): the line is never guessed past it.
    var end: Double? = nil
    /// 65 · A sheet lies over the Grid: the line is drawn at the read rate, not every display frame.
    var covered = false
    /// 65 · Every drawn frame: the tick drawn and the frame's time (seconds), for the follow-scroll.
    var onFrame: ((Double, Double) -> Void)? = nil
    @State private var motion = PlayheadMotionBox()
    var body: some View {
        TimelineView(.animation(minimumInterval: EcoMode.playheadFrameInterval(lowPower: Luz.ecoMode, covered: covered), paused: !audio.playing)) { context in
            let x = CGFloat(motion.tick(at: context.date.timeIntervalSinceReferenceDate, audio: audio, end: end)) / CGFloat(barTicks) * barWidth
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.mint).frame(width: 2, height: height).offset(x: x, y: 28 + top)
                Image(systemName: "triangle.fill").font(StudioTypography.index).rotationEffect(.degrees(180)).foregroundStyle(Color.mint).offset(x: x - 4, y: 18 + top)
            }
            .onChange(of: context.date) { _, date in onFrame?(motion.drawn, date.timeIntervalSinceReferenceDate) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 65 · The playhead's state from frame to frame, outside observation: it changes every frame and only
/// the playhead draws from it.
@MainActor final class PlayheadMotionBox {
    private var interpolator = PlayheadInterpolator()
    var drawn: Double { interpolator.drawn }
    func tick(at time: Double, audio: AudioController, end: Double?) -> Double {
        // 65: the clock runs on while the transport is stopped (the engine keeps rendering); it is read only
        // while playing, so a stopped playhead is not redrawn at every poll.
        let playing = audio.playing
        return interpolator.tick(at: time, read: audio.tick, clock: playing ? audio.clock : 0, sampleRate: playing ? audio.sampleRate : 0,
                                 playing: playing, end: end, maximumLead: EcoMode.playheadLead(lowPower: Luz.ecoMode))
    }
}

// MARK: - Shared Luz components

/// A rotary control: vertical drag (100 pt = full range), detents with a tick,
/// double-tap to reset, adjustable with VoiceOver. Bipolar knobs fill from the centre.
struct LuzKnob: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var defaultValue: Double
    var detents: [Double] = []
    var bipolar = false
    var tint: Color = .mint
    var step: Double? = nil
    let format: (Double) -> String
    var onEditingChanged: (Bool) -> Void = { _ in }
    var identifier: String = ""
    var size: CGFloat = 56
    var showsTitle = true
    /// 66 · J: what VoiceOver says for the value when the label is a code ("L25" → "25 left"); nil = `format`.
    var spokenValue: ((Double) -> String)? = nil
    @State private var origin: Double?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    private var unit: Double { (value - range.lowerBound) / max(1e-9, range.upperBound - range.lowerBound) }

    var body: some View {
        VStack(spacing: showsTitle ? 6 : 2) {
            Canvas { context, canvas in
                let side = min(canvas.width, canvas.height)
                let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                let radius = side * 0.42
                func arc(_ from: Double, _ to: Double) -> Path {
                    var path = Path()
                    path.addArc(center: center, radius: radius, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
                    return path
                }
                // 270° sweep from 135° to 405°.
                context.stroke(arc(135, 405), with: .color(.lifted), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                let start = bipolar ? 270.0 : 135.0, end = 135 + 270 * unit
                if abs(end - start) > 0.5 { context.stroke(arc(min(start, end), max(start, end)), with: .color(tint), style: StrokeStyle(lineWidth: 4, lineCap: .round)) }
                let disc = CGRect(x: center.x - radius * 0.72, y: center.y - radius * 0.72, width: radius * 1.44, height: radius * 1.44)
                context.fill(Path(ellipseIn: disc), with: .linearGradient(Gradient(colors: [.lifted, .raised]), startPoint: CGPoint(x: disc.midX, y: disc.minY), endPoint: CGPoint(x: disc.midX, y: disc.maxY)))
                context.stroke(Path(ellipseIn: disc), with: .color(.outline.opacity(contrast == .increased ? 1 : 0.8)), lineWidth: contrast == .increased ? 1.5 : 0.75)
                let angle = (135 + 270 * unit) * Double.pi / 180
                let dx = CGFloat(cos(angle)), dy = CGFloat(sin(angle))
                var pointer = Path()
                pointer.move(to: CGPoint(x: center.x + dx * radius * 0.35, y: center.y + dy * radius * 0.35))
                pointer.addLine(to: CGPoint(x: center.x + dx * radius * 0.65, y: center.y + dy * radius * 0.65))
                context.stroke(pointer, with: .color(tint), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle().inset(by: min(0, (size - 44) / 2)))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard enabled else { return }
                    if origin == nil { origin = value; onEditingChanged(true) }
                    let span = range.upperBound - range.lowerBound
                    var next = min(range.upperBound, max(range.lowerBound, (origin ?? value) - Double(drag.translation.height) / 100 * span))
                    if let step { next = (next / step).rounded() * step }
                    if let detent = detents.first(where: { abs($0 - next) < span * 0.02 }) {
                        if value != detent { Luz.Haptics.selection() }
                        next = detent
                    }
                    if next != value { value = next }
                }
                .onEnded { _ in origin = nil; onEditingChanged(false) })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                guard enabled else { return }
                value = defaultValue; Luz.Haptics.selection(); onEditingChanged(false)
            })
            if showsTitle { Text(title).font(StudioTypography.detail).foregroundStyle(Color.muted).lineLimit(1) }
            Text(verbatim: format(value)).font(StudioTypography.index).foregroundStyle(Color.studioText).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(minWidth: 64)
        .opacity(enabled ? 1 : 0.42)
        // Assistive technologies and UI tests see a standard slider.
        .accessibilityRepresentation {
            Slider(value: $value, in: range) { Text(title) } onEditingChanged: { onEditingChanged($0) }
                .accessibilityValue(Text(verbatim: spokenValue?(value) ?? format(value)))
                .accessibilityIdentifier(identifier)
                // 66 · J: the double-tap reset has a path for VoiceOver and Switch Control.
                .accessibilityAction(named: Text(verbatim: AccessCopy.text("Reset to default"))) {
                    guard enabled else { return }
                    value = defaultValue; onEditingChanged(false)
                }
        }
    }
}

/// A selectable card: panel fill, a mint stroke that fades in, a checkmark that
/// morphs, and a tick on selection.
struct SelectableTile<Accessory: View>: View {
    let isSelected: Bool
    var tint: Color = .mint
    var symbol: String? = nil
    let title: LocalizedStringKey
    var detail: LocalizedStringKey? = nil
    var busy = false
    let action: () -> Void
    @ViewBuilder var accessory: () -> Accessory
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { if !isSelected { Luz.Haptics.selection() }; action() } label: {
            HStack(alignment: .top, spacing: 12) {
                if let symbol {
                    Image(systemName: symbol).font(StudioTypography.icon).foregroundStyle(tint).frame(width: 28).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(StudioTypography.action).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Color.muted).multilineTextAlignment(.leading) }
                    accessory()
                }
                Spacer(minLength: 0)
                if busy { ProgressView().controlSize(.small) }
                else {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? tint : Color.outline)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous)
                    .strokeBorder(isSelected ? tint : Color.outline.opacity(contrast == .increased ? 1 : 0.7), lineWidth: isSelected || contrast == .increased ? 1.5 : 0.75)
            }
            .animation(reduceMotion ? nil : Luz.Motion.snap, value: isSelected)
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension SelectableTile where Accessory == EmptyView {
    init(isSelected: Bool, tint: Color = .mint, symbol: String? = nil, title: LocalizedStringKey, detail: LocalizedStringKey? = nil, busy: Bool = false, action: @escaping () -> Void) {
        self.init(isSelected: isSelected, tint: tint, symbol: symbol, title: title, detail: detail, busy: busy, action: action, accessory: { EmptyView() })
    }
}

/// Banners, statuses and cautions. Only danger and recording use coral; a caution
/// is studio text with a triangle, so amber keeps meaning harmony.
struct LuzNotice: View {
    enum Kind { case info, caution, danger, recording }
    let kind: Kind
    var symbol: String? = nil
    let text: LocalizedStringKey
    var actions: [(title: LocalizedStringKey, run: () -> Void)] = []

    private var accent: Color { kind == .danger || kind == .recording ? .record : kind == .info ? .mint : .studioText }
    private var defaultSymbol: String {
        switch kind { case .info: "info.circle"; case .caution: "exclamationmark.triangle"; case .danger: "xmark.octagon"; case .recording: "record.circle.fill" }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol ?? defaultSymbol).foregroundStyle(accent).accessibilityHidden(true)
            Text(text).font(.callout).foregroundStyle(Color.studioText).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button(action.title, action: action.run).font(StudioTypography.action).foregroundStyle(Color.mint)
                    .frame(minHeight: 44).buttonStyle(StudioQuietButtonStyle())
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay(alignment: .leading) { Capsule().fill(accent).frame(width: 3).padding(.vertical, 8) }
        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.7), lineWidth: 0.75) }
        .accessibilityElement(children: .combine)
    }
}

/// A/B audition: two sides, the playing side shows a live speaker, a stop button.
struct ABCompare: View {
    enum Side { case a, b }
    let playing: Side?
    var a: LocalizedStringKey = "A · Current"
    let b: LocalizedStringKey
    let audition: (Side) -> Void
    let stop: () -> Void
    var identifiers: (a: String, b: String, stop: String) = ("ab.a", "ab.b", "ab.stop")

    var body: some View {
        HStack(spacing: 8) {
            side(.a, a, identifiers.a)
            side(.b, b, identifiers.b)
            if playing != nil {
                Button { stop(); Luz.Haptics.selection() } label: { Image(systemName: "stop.fill").frame(width: 48, height: 48) }
                    .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.cell))
                    .accessibilityLabel("Stop preview").accessibilityIdentifier(identifiers.stop)
            }
        }
    }

    private func side(_ which: Side, _ title: LocalizedStringKey, _ id: String) -> some View {
        let on = playing == which
        return Button { audition(which); Luz.Haptics.selection() } label: {
            HStack(spacing: 6) {
                if on { Image(systemName: "speaker.wave.2.fill").symbolEffect(.variableColor.iterative, isActive: on).accessibilityHidden(true) }
                Text(title)
            }
            .font(StudioTypography.action)
            .foregroundStyle(on ? Color.ink : Color.studioText)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(on ? Color.mint : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.cell))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}
