import SwiftUI
import MusicDomain
import UIKit
import UIKit.UIGestureRecognizerSubclass

// Luz: light on graphite. Matte content, glass chrome, instruments that light up
// in their track colour. Rules: docs/DESIGN_SYSTEM_RU.md.
extension Color {
    private static func adaptive(
        _ dark: UInt32,
        _ light: UInt32,
        contrastDark: UInt32? = nil,
        contrastLight: UInt32? = nil
    ) -> Color {
        Color(uiColor: UIColor { trait in
            let high = trait.accessibilityContrast == .high
            let hex = trait.userInterfaceStyle == .dark
                ? (high ? contrastDark ?? dark : dark)
                : (high ? contrastLight ?? light : light)
            return UIColor(
                red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255,
                alpha: 1
            )
        })
    }

    static let ink = adaptive(0x0E0F12, 0xF5F4F0, contrastDark: 0x050609, contrastLight: 0xFFFFFF)
    static let panel = adaptive(0x16181D, 0xFFFFFF, contrastDark: 0x10141A, contrastLight: 0xFFFFFF)
    static let raised = adaptive(0x1E2127, 0xECEAE4, contrastDark: 0x1D2631, contrastLight: 0xE4EBF2)
    /// Third elevation: pressed controls and the selected segment.
    static let lifted = adaptive(0x272B33, 0xE2DFD7, contrastDark: 0x2A3442, contrastLight: 0xD5DCE4)
    static let studioText = adaptive(0xF3F5F0, 0x19232E, contrastDark: 0xFFFFFF, contrastLight: 0x09111C)
    static let muted = adaptive(0xA8B2BE, 0x536171, contrastDark: 0xCFD8E3, contrastLight: 0x354455)
    static let outline = adaptive(0x343E4C, 0xCDD6E1, contrastDark: 0x8797AB, contrastLight: 0x66788C)

    static let mint = adaptive(0xD8F780, 0x405900, contrastDark: 0xE0FF86, contrastLight: 0x304800)
    static let drums = adaptive(0xB7BCEF, 0x4B4E99, contrastDark: 0xCCD1FF, contrastLight: 0x343878)
    static let harmony = adaptive(0xE5BE69, 0x795000, contrastDark: 0xF7D58B, contrastLight: 0x624000)
    static let bass = adaptive(0x85D6C3, 0x00675A, contrastDark: 0x9FE8D7, contrastLight: 0x005044)
    static let record = adaptive(0xFF858D, 0xAA2D3D, contrastDark: 0xFFA9AF, contrastLight: 0x8F1C2C)
    /// 66 · The loop's own reserved accent (guidelines report, December 2026): azure by night, navy by day. Amber
    /// stays harmony's, lime is Play and the playhead, coral is recording. Chosen for the largest colour distance
    /// from every Luz accent and from text under protan, deutan and tritan simulation (CIEDE2000 ≥ 10); the nearest
    /// is lavender (drums), which it also differs from in lightness. Use it for the loop region, the loop chip and
    /// the loop switch when on, never for a track.
    static let loop = adaptive(0x4F9BFF, 0x143666, contrastDark: 0x63A6FF, contrastLight: 0x0A2448)
    // Physical piano keys retain their familiar polarity in either app appearance.
    static let keyboardIvory = adaptive(0xF2F0E7, 0xF2F0E7, contrastDark: 0xFFFFFF, contrastLight: 0xFFFFFF)
    static let keyboardGraphite = adaptive(0x171C23, 0x171C23, contrastDark: 0x050609, contrastLight: 0x050609)

    static func track(_ role: TrackRole) -> Color {
        role == .harmony ? .harmony : role == .drums ? .drums : role == .bass ? .bass : .mint
    }
    /// U47: the five track colours a person can choose (all meet the Luz contrast tokens).
    static let trackPalette: [Color] = [.harmony, .drums, .bass, .mint, .record]
    /// U31: clip colours (ClipEditing.clipColorCount of them).
    static let clipPalette: [Color] = [.harmony, .drums, .bass, .mint, .record, .yellow]
    static func track(_ track: Track) -> Color {
        track.color.flatMap { trackPalette.indices.contains($0) ? trackPalette[$0] : nil } ?? Color.track(track.role)
    }
}

enum StudioMetrics {
    static let micro: CGFloat = 4
    static let tight: CGFloat = 8
    static let compact: CGFloat = 12
    static let standard: CGFloat = 16
    static let section: CGFloat = 24
    static let generous: CGFloat = 32
    static let hitTarget: CGFloat = 44
    static let actionHeight: CGFloat = 48
    static let controlRadius: CGFloat = 12
    static let surfaceRadius: CGFloat = 18
    static let navigationRadius: CGFloat = 22
}

enum StudioTypography {
    /// Screen titles and empty states: wide SF Pro.
    static let display = Font.system(.largeTitle, design: .default, weight: .semibold).width(.expanded)
    static let title = Font.system(.title2, design: .default, weight: .semibold)
    static let action = Font.system(.subheadline, design: .default, weight: .semibold)
    static let label = Font.system(.caption, design: .default, weight: .semibold)
    static let detail = Font.system(.caption2, design: .default, weight: .medium)
    static let icon = Font.system(.body, design: .default, weight: .medium)
    static let value = Font.system(.body, design: .monospaced, weight: .medium)
    /// Pad names and big friendly numbers.
    static let pad = Font.system(.caption, design: .rounded, weight: .semibold)
    /// Transport position, gain and other large numeric readouts.
    static let readout = Font.system(.title2, design: .monospaced, weight: .medium)
    static let index = Font.system(.caption2, design: .monospaced, weight: .medium)
}

enum StudioMotion {
    // Contact is immediate. Only release settles; repeated musical input never waits.
    static let release = Luz.Motion.release
    static let selection = Luz.Motion.snap
    static let panel = Luz.Motion.morph
}

struct IconButton: View {
    let symbol: String
    let label: LocalizedStringKey
    var color: Color = .primary
    /// Luz toggle: when set, on = `onColor` glyph on a 12 % circle of it, plus an accessibility value.
    var isOn: Bool? = nil
    /// 66 · The colour of a switch that is on: lime by default, `Color.loop` for the loop.
    var onColor: Color = .mint
    /// 58-LG: inside a glass group the grey press plate is left out. The group's glass is not
    /// interactive: interactive glass takes the touch and the buttons inside never fire.
    var onGlass = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(StudioTypography.icon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isOn == true ? onColor : color)
                .contentTransition(.symbolEffect(.replace))
                .frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
                .background { if isOn == true { Circle().fill(onColor.opacity(0.12)) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioQuietButtonStyle(radius: StudioMetrics.hitTarget / 2, plate: !onGlass))
        .accessibilityLabel(label)
        // 66 · J: at the largest text sizes a long press shows the icon and its name enlarged.
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: symbol) }
        .modifier(ToggleAccessibilityValue(isOn: isOn))
    }
}

/// Adds On/Off only to toggles, so callers' own accessibility values stay untouched.
private struct ToggleAccessibilityValue: ViewModifier {
    let isOn: Bool?
    @ViewBuilder func body(content: Content) -> some View {
        if let isOn { content.accessibilityValue(Text(LocalizedStringKey(isOn ? "On" : "Off"))) } else { content }
    }
}

struct CapsuleLabel: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let text: String
    var color: Color = .muted

    var body: some View {
        Text(LocalizedStringKey(text))
            .font(StudioTypography.detail)
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(color.opacity(contrast == .increased ? 0.15 : 0.08), in: Capsule())
            .overlay {
                Capsule().strokeBorder(color.opacity(contrast == .increased ? 0.75 : 0.22), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
    }
}

/// Section label in sentence case ("Recent edits"), semibold footnote in muted ink that grows with Dynamic Type,
/// read by VoiceOver as a heading. 66: no capitals (iOS 26 section headers and the December 2026 guidelines report);
/// the text is shown as written. Keys from before build 66 are spelled in capitals ("RECENT EDITS"); both catalogs
/// give them sentence-case values, so new keys are simply written in sentence case.
struct SmallHeading: View {
    private let label: Text

    init(text: LocalizedStringKey) { label = Text(text) }
    /// A heading that already holds its value in the right language ("Rhymes for “light”").
    init(verbatim: String) { label = Text(verbatim: verbatim) }

    var body: some View {
        label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ScrollableForLargeType: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    @ViewBuilder func body(content: Content) -> some View {
        if size.isAccessibilitySize {
            ScrollView(.vertical) { content }
        } else {
            content
        }
    }
}

struct StudioQATypeSize: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if ProcessInfo.processInfo.arguments.contains("--large-type") {
            content.dynamicTypeSize(.accessibility3)
        } else {
            content
        }
    }
}

// Solid editing surfaces: a fine seam and a restrained light edge, never glass on glass.
struct StudioSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var color: Color = .panel

    init(color: Color = .panel) { self.color = color }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: StudioMetrics.surfaceRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content
            .background(color, in: shape)
            .overlay {
                shape.strokeBorder(Color.outline, lineWidth: contrast == .increased ? 1.25 : 0.75)
                    .allowsHitTesting(false)
            }
            .overlay {
                if contrast != .increased && !reduceTransparency {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.studioText.opacity(0.055), .clear, .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
                }
            }
            .shadow(
                color: .black.opacity(contrast == .increased ? 0 : scheme == .dark ? 0.12 : 0.035),
                radius: 6,
                x: 0,
                y: 3
            )
    }
}

struct StudioActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var color: Color = .mint
    var prominent = true

    init(color: Color = .mint, prominent: Bool = true) {
        self.color = color
        self.prominent = prominent
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        let shape = Capsule(style: .continuous)
        return configuration.label
            .font(StudioTypography.action)
            .foregroundStyle(prominent ? Color.ink : color)
            .frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
            .padding(.horizontal, StudioMetrics.compact)
            .background {
                shape.fill(prominent ? color : Color.raised)
                    .overlay { shape.fill(Color.black.opacity(pressed ? 0.08 : 0)) }
            }
            .overlay {
                shape.strokeBorder(
                    focused ? Color.studioText : prominent ? Color.ink.opacity(0.12) : Color.outline,
                    lineWidth: focused || contrast == .increased ? 1.5 : 0.75
                )
                .allowsHitTesting(false)
            }
            .opacity(enabled ? 1 : contrast == .increased ? 0.6 : 0.42)
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : pressed ? Luz.Motion.tap : Luz.Motion.release, value: pressed)
    }
}

/// The header logo: the BrandMark artwork (light and dark appearances in the asset catalog).
/// Nothing is drawn in code; the button around it carries the "Projects" label.
struct StudioMark: View {
    var body: some View {
        Image("BrandMark")
            .resizable()
            .scaledToFit()
            .frame(width: 30, height: 30)
            .accessibilityHidden(true)
    }
}

struct StudioSegments<Value: Equatable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let options: [(Value, LocalizedStringKey)]
    /// Optional UI-test prefix: segment N gets "<identifier>.<N>".
    var identifier: String? = nil
    /// 58: holding a segment for 0.35 s previews its value without choosing it (false when the
    /// preview could not start); letting go calls `onRelease`. Nil keeps segments tap-only.
    var onHold: ((Value) -> Bool)? = nil
    var onRelease: (() -> Void)? = nil
    /// 58-LG: `.content` on matte surfaces, `.onGlass` in glass sheets and panels, `.floating`
    /// for segments that float over content on their own glass.
    var surface: Surface = .content
    @Namespace private var puck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    /// True during a hold and just after, so the release does not also select.
    @State private var holding = false
    /// 58-LG §3а: a finger sliding along the segments (sideways; up or down is the scroll view's, see `SegmentSlide`).
    @State private var sliding = false
    /// True during a slide and just after, so the release does not also tap a segment.
    @State private var slid = false
    @State private var stretch = LuzStretch.rest
    @State private var trackWidth: CGFloat = 0

    typealias Surface = StudioSegmentsSurface

    var body: some View {
        HStack(spacing: StudioMetrics.micro) {
            ForEach(options.indices, id: \.self) { index in
                segment(at: index)
            }
        }
        .padding(StudioMetrics.micro)
        .modifier(SegmentPlate(surface: surface))
        .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { width in trackWidth = width }
        // 65: a UIKit pan that begins only sideways, instead of a SwiftUI drag that held every swipe (A: a flick
        // up over Claude | Commands never scrolled the Claude screen).
        .background {
            SegmentSlide(enabled: isEnabled, changed: { x, velocity in slideChanged(x: x, velocity: velocity) }, ended: { slideEnded() })
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(at index: Int) -> some View {
        let selected = selection == options[index].0
        return Button {
            guard !holding, !slid, selection != options[index].0 else { return }
            withAnimation(Luz.Motion.glass(Luz.Motion.glassSlide, reduceMotion: reduceMotion)) { selection = options[index].0 }
            Luz.Haptics.selection()
        } label: {
            Text(options[index].1)
                .font(StudioTypography.label)
                .lineLimit(2)
                .minimumScaleFactor(1)
                .frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget)
                .foregroundStyle(labelStyle(selected))
                .background { if selected { puckView } }
        }
        .buttonStyle(StudioQuietButtonStyle(plate: !selected && surface != .floating, swell: selected))
        .modifier(SegmentHold(value: options[index].0, onHold: onHold, onRelease: onRelease, suppress: $holding))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier.map { prefix in "\(prefix).\(index)" } ?? "")
    }

    /// The selected puck: a lime fill (never glass) that slides between segments and stretches
    /// toward a sliding finger.
    private var puckView: some View {
        RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous).fill(Color.mint)
            .luzStretch(stretch)
            .matchedGeometryEffect(id: "puck", in: puck)
    }

    private func labelStyle(_ selected: Bool) -> AnyShapeStyle {
        if selected { return AnyShapeStyle(Color.ink) }
        return surface == .content ? AnyShapeStyle(Color.muted) : AnyShapeStyle(.secondary)
    }

    /// The finger at `x` (points across the segments) moving at `velocity` (points a second, sideways).
    private func slideChanged(x: CGFloat, velocity: CGFloat) {
        guard isEnabled, !holding, !options.isEmpty, trackWidth > 0 else { return }
        sliding = true
        slid = true
        let segment = trackWidth / CGFloat(options.count)
        let index = min(options.count - 1, max(0, Int(x / segment)))
        if selection != options[index].0 {
            withAnimation(Luz.Motion.glass(Luz.Motion.glassSlide, reduceMotion: reduceMotion)) { selection = options[index].0 }
            Luz.Haptics.selection()
        }
        guard !reduceMotion else { return }
        withAnimation(Luz.Motion.drag) { stretch = LuzStretch(lag: LuzStretch.lag(velocity: velocity), size: segment) }
    }

    private func slideEnded() {
        guard sliding else { return }
        sliding = false
        withAnimation(Luz.Motion.glass(Luz.Motion.glassSettle, reduceMotion: reduceMotion)) { stretch = .rest }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { slid = false }
    }
}

/// 65 · A pan that begins only sideways: a finger that goes up or down first fails it at once, so the scroll
/// view around takes the swipe. The SwiftUI drag of 58-LG §3а picked its axis only after its first move,
/// and by then it held the touch: a flick up that started on a picker in a sheet never scrolled the sheet.
@MainActor final class SidewaysPanGestureRecognizer: UIPanGestureRecognizer {
    /// Up or down by this much (points) before sideways is no slide.
    private let verticalSlop: CGFloat = 4
    private var start: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if start == nil { start = touches.first?.location(in: nil) }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let start, let point = touches.first?.location(in: nil) {
            let across = abs(point.x - start.x), down = abs(point.y - start.y)
            if down > across, down > verticalSlop { state = .failed; return }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        start = nil
    }
}

/// 65 · The segments' slide-to-select. Like `UndoGestureInstaller`, it puts its recognizer on the window,
/// outside SwiftUI's gestures, and takes only touches that start on the segments in the screen they are on (not
/// on a sheet above them). Taps, holds and the segment buttons go on beside it; the scroll view around the
/// segments (and a back swipe) waits just the few points it takes to see a swipe go up or down.
private struct SegmentSlide: UIViewRepresentable {
    let enabled: Bool
    let changed: @MainActor (_ x: CGFloat, _ velocity: CGFloat) -> Void
    let ended: @MainActor () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        context.coordinator.marker = view
        return view
    }
    func updateUIView(_ view: Marker, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.changed = changed
        context.coordinator.ended = ended
    }
    static func dismantleUIView(_ view: Marker, coordinator: Coordinator) { coordinator.detach() }

    /// Covers the segments, so a touch can be placed on them.
    final class Marker: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { coordinator?.attach(to: window) } else { coordinator?.detach() }
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = true
        var changed: @MainActor (CGFloat, CGFloat) -> Void = { _, _ in }
        var ended: @MainActor () -> Void = {}
        weak var marker: UIView?
        private var pan: SidewaysPanGestureRecognizer?

        func attach(to window: UIWindow) {
            detach()
            let pan = SidewaysPanGestureRecognizer(target: self, action: #selector(panned(_:)))
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = self
            window.addGestureRecognizer(pan)
            self.pan = pan
        }

        func detach() {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            pan = nil
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            guard let marker else { return }
            switch pan.state {
            case .began, .changed: changed(pan.location(in: marker).x, pan.velocity(in: marker).x)
            case .ended, .cancelled, .failed: ended()
            default: break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard enabled, let marker, marker.window != nil, marker.bounds.contains(touch.location(in: marker)),
                  let view = touch.view else { return false }
            // The screen the segments are on: a sheet over them is another controller's view.
            guard let root = Self.controller(of: marker)?.view else { return true }
            return view.isDescendant(of: root)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !carries(other)
        }

        /// Up or down first: the slide fails and the scroll goes on. Sideways first: the slide wins.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            carries(other)
        }

        /// A pan that would move the segments away: the scroll view they sit in, or a back swipe of their
        /// navigation stack (both on a view that holds them). SwiftUI's own gestures are left out, so a hold runs on.
        private func carries(_ other: UIGestureRecognizer) -> Bool {
            guard let marker, let view = other.view, marker.isDescendant(of: view) else { return false }
            if let scroll = view as? UIScrollView { return other === scroll.panGestureRecognizer }
            return view === Self.controller(of: marker)?.navigationController?.view
        }

        private static func controller(of view: UIView) -> UIViewController? {
            var responder: UIResponder? = view
            while let next = responder?.next {
                if let controller = next as? UIViewController { return controller }
                responder = next
            }
            return nil
        }
    }
}

/// Where `StudioSegments` sit (58-LG §3): matte content, inside glass, or floating on glass.
enum StudioSegmentsSurface { case content, onGlass, floating }

/// The track under the segments for each surface: ink with a seam on matte content, a light
/// fill inside glass, its own glass when the segments float over content.
private struct SegmentPlate: ViewModifier {
    let surface: StudioSegmentsSurface
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous) }

    @ViewBuilder func body(content: Content) -> some View {
        switch surface {
        case .content:
            content.background(Color.ink, in: shape)
                .overlay { shape.strokeBorder(Color.outline, lineWidth: 0.75).allowsHitTesting(false) }
        case .onGlass:
            content.background(Color.studioText.opacity(0.08), in: shape)
        case .floating:
            content.luzGlass(in: shape)
        }
    }
}

/// 58 · A segment that previews its value while held (only when the segments offer `onHold`).
private struct SegmentHold<Value>: ViewModifier {
    let value: Value
    let onHold: ((Value) -> Bool)?
    let onRelease: (() -> Void)?
    @Binding var suppress: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if let onHold {
            content.holdToPreview(suppressTap: $suppress, start: { onHold(value) }, stop: { onRelease?() })
        } else {
            content
        }
    }
}

struct StudioQuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The press plate follows the control's own corner radius; `plate: false`
    /// leaves press feedback to the control (lit faces, transport keys, glass).
    var radius: CGFloat
    var plate: Bool
    /// 58-LG §3а: a lime puck swells by 3 % while pressed (`Luz.Motion.glassPress`).
    var swell: Bool

    init(radius: CGFloat = Luz.Radius.cell, plate: Bool = true, swell: Bool = false) {
        self.radius = radius; self.plate = plate; self.swell = swell
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed && plate
        let swelling = enabled && configuration.isPressed && swell && !reduceMotion
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return configuration.label
            .contentShape(Rectangle())
            .background {
                shape.fill(pressed ? Color.lifted.opacity(contrast == .increased ? 1 : 0.85) : Color.clear)
            }
            .overlay {
                shape.strokeBorder(
                    focused ? Color.mint : pressed ? Color.outline : .clear,
                    lineWidth: focused ? 1.5 : 0.75
                )
                    .allowsHitTesting(false)
            }
            .scaleEffect(swelling ? 1.03 : 1)
            .animation(swell && !reduceMotion ? Luz.Motion.glassPress : nil, value: swelling)
            .opacity(enabled ? 1 : contrast == .increased ? 0.6 : 0.42)
    }
}

// MARK: Liquid Glass

// 58-LG (docs/plan/BUILD58_LIQUID_GLASS.md §2–§3а). Glass is the floating control layer only:
// the studio header and console, the Grid's bottom panels, the toast, sheet action bars.
// Content stays matte graphite and instruments stay opaque. Only `.regular` glass is used;
// lime tints the one primary action of a screen, with an ink label. Increase Contrast adapts every
// glass effect on its own; Reduce Motion snaps the glass springs to their end (`Luz.Motion.glass`).
// Jam and Perform set `luzSolidChrome`. 66: with Reduce Transparency on, the app's own glass shapes
// (`luzGlass`) take their solid twin too, so custom content on them reads at any Clear/Tinted setting
// (system glass buttons and bars keep adapting on their own). Text on glass uses hierarchical styles.

extension EnvironmentValues {
    /// Jam and Perform: the chrome is solid, without glass or blur (real-time rule).
    @Entry var luzSolidChrome = false
}

enum LuzGlass {
    /// Below the gap between shapes: shapes stay apart at rest and morph when they appear.
    static let spacing: CGFloat = 8
    static let gap: CGFloat = 10
    /// The tab capsule: concentric with the display corners, never tighter than the old dock.
    static var dock: ConcentricRectangle {
        ConcentricRectangle(corners: .concentric(minimum: .fixed(StudioMetrics.navigationRadius)), isUniform: true)
    }
}

/// One glass shape, or its solid twin under `luzSolidChrome` or Reduce Transparency. Call it after the
/// appearance modifiers of the view it backs.
struct LuzGlassSurface<S: Shape>: ViewModifier {
    @Environment(\.luzSolidChrome) private var solidChrome
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var interactive = false
    var prominent = false

    private var solid: Bool { solidChrome || reduceTransparency }

    @ViewBuilder func body(content: Content) -> some View {
        if solid {
            content.background(prominent ? Color.mint : Color.panel, in: shape).overlay {
                shape.stroke(Color.outline, lineWidth: contrast == .increased ? 1.5 : 0.75).allowsHitTesting(false)
            }
        } else {
            content.glassEffect((prominent ? Glass.regular.tint(Color.mint) : Glass.regular).interactive(interactive), in: shape)
        }
    }
}

extension View {
    /// The only way the app draws its own glass (§1): `.regular`, lime only when `prominent`,
    /// `interactive` only for a glass shape that is itself the control and holds no buttons or menus
    /// (interactive glass takes the touch). At most six of these a file (audit).
    func luzGlass(in shape: some Shape = Capsule(), interactive: Bool = false, prominent: Bool = false) -> some View {
        modifier(LuzGlassSurface(shape: shape, interactive: interactive, prominent: prominent))
    }
}

/// Floating-layer buttons on the system glass styles. Content-layer buttons keep
/// `StudioActionStyle` and `StudioQuietButtonStyle`.
struct LuzFloatingAction: ViewModifier {
    @Environment(\.luzSolidChrome) private var solid
    var prominent: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if solid { content.buttonStyle(StudioActionStyle(prominent: prominent)) }
        else if prominent { content.buttonStyle(.glassProminent).tint(Color.mint) }
        else { content.buttonStyle(.glass) }
    }
}

extension View {
    /// A floating button: `.glass`, or the one lime `.glassProminent` action of the screen. Give a
    /// prominent label `.foregroundStyle(Color.ink)` and `minHeight: StudioMetrics.actionHeight`;
    /// an icon `.frame(width: 44, height: 44)` and `.buttonBorderShape(.circle)`.
    func luzFloatingAction(prominent: Bool = false) -> some View { modifier(LuzFloatingAction(prominent: prominent)) }
}

/// Sheet backgrounds: a partial-detent sheet shows the system glass, a full-height editor stays
/// graphite. No `presentationCornerRadius`: the system keeps sheets concentric with the display.
enum LuzSheetStyle { case glass, content }

extension View {
    @ViewBuilder func luzSheet(_ style: LuzSheetStyle) -> some View {
        switch style {
        case .glass: scrollContentBackground(.hidden)
        case .content: presentationBackground(Color.panel)
        }
    }
}

extension Session.Sheet {
    /// The sheets that open on a partial detent show glass; the rest are graphite editors.
    var luzSheetStyle: LuzSheetStyle {
        switch self {
        case .backing, .studioMix, .bass, .commands, .continueIdea, .partVariants, .phraseBacking, .melodyWriter: .glass
        // 61: the stems panel and the room panel open on a partial detent (design §0).
        case .stemMix, .roomPanel: .glass
        // 85: the groove over the playing song.
        case .drumTouch: .glass
        // 66: the Claude sheet opens on a medium detent over the grid (report #47).
        case .assistant: .glass
        default: .content
        }
    }
}

/// Floating controls grouped on one interactive glass capsule: header actions, the transport,
/// the quick bar. The controls inside are fills (`Color.studioText.opacity(0.10)`, a lime puck),
/// never glass: glass does not sit on glass. Use `IconButton(onGlass: true)` inside.
struct LuzGlassGroup<Content: View>: View {
    var spacing: CGFloat
    var padding: CGFloat
    let content: Content

    init(spacing: CGFloat = 0, padding: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        HStack(spacing: spacing) { content }
            .padding(padding)
            .luzGlass(in: Capsule())
    }
}

/// Play and Stop: the screen's one lime action on prominent glass with an ink glyph. Under
/// `luzSolidChrome` it is the opaque transport key, without glass or glow over Jam.
struct LuzPlayKey: View {
    let playing: Bool
    var diameter: CGFloat = 58
    let action: () -> Void
    @Environment(\.luzSolidChrome) private var solid

    var body: some View {
        if solid {
            key.buttonStyle(TransportKeyStyle(isOn: playing, diameter: diameter))
        } else {
            key.buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(Color.mint)
        }
    }

    private var key: some View {
        Button(action: action) {
            Image(systemName: playing ? "stop.fill" : "play.fill")
                .font(.title2.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(Color.ink)
                .offset(x: playing ? 0 : 2)
                .frame(width: diameter, height: diameter)
        }
        .accessibilityLabel(LocalizedStringKey(playing ? "Stop" : "Play"))
    }
}

/// 58-LG §3а · Drag stretch (numbers from bilalgursen/liquid-glass, MIT; no code taken). Glass
/// dragged by a finger trails it under `Luz.Motion.drag` and stretches along the drag by
/// 1 + min(cap, 0.5 · |lag| / size), cap 0.12 (0.20 up to 72 pt), and across by 1 / √along.
struct LuzStretch: Equatable {
    var along: CGFloat = 1
    var across: CGFloat = 1
    static let rest = LuzStretch()

    init() {}

    init(lag: CGFloat, size: CGFloat) {
        guard size > 0 else { return }
        let cap: CGFloat = size <= 72 ? 0.20 : 0.12
        along = 1 + min(cap, 0.5 * abs(lag) / size)
        across = 1 / along.squareRoot()
    }

    /// How far a critically damped `drag` spring (response 0.16 s) trails a moving finger.
    static func lag(velocity: CGFloat) -> CGFloat { velocity * 0.16 / .pi }
}

extension View {
    /// A drag stretch along `axis`; `.rest` leaves the view as it is. Pucks and dragged glass only:
    /// tracks, pads, the piano roll and faders never stretch.
    func luzStretch(_ stretch: LuzStretch, axis: Axis = .horizontal) -> some View {
        scaleEffect(x: axis == .horizontal ? stretch.along : stretch.across,
                    y: axis == .horizontal ? stretch.across : stretch.along)
    }
}

/// 58-LG §3а · Slide to confirm, for actions that replace the whole song's form or delete. A glass
/// track and a lime knob: past 85 % of the travel it confirms, earlier the knob settles back.
/// VoiceOver and UI tests get one button with the same identifier (a single touch confirms).
struct LuzSlideToConfirm: View {
    let title: LocalizedStringKey
    let identifier: String
    var symbol = "chevron.right.2"
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var offset: CGFloat = 0
    @State private var stretch = LuzStretch.rest
    @State private var travel: CGFloat = 0
    private let knob = StudioMetrics.actionHeight

    var body: some View {
        ZStack(alignment: .leading) {
            // The control's only words: primary, so they keep 4.5:1 on any glass (§2.4).
            Text(title).font(StudioTypography.action).foregroundStyle(.primary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).padding(.leading, knob)
            thumb
        }
        .padding(4)
        .frame(maxWidth: .infinity, minHeight: knob + 8)
        .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { width in travel = max(0, width - knob - 8) }
        .luzGlass(in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { tapped() }
        .opacity(enabled ? 1 : 0.42)
        .accessibilityRepresentation {
            Button(action: action) { Text(title) }.accessibilityIdentifier(identifier)
        }
    }

    private var thumb: some View {
        Image(systemName: symbol).font(.headline.weight(.semibold)).foregroundStyle(Color.ink)
            .frame(width: knob, height: knob)
            .background(Color.mint, in: Circle())
            .luzStretch(stretch)
            .offset(x: offset)
            .gesture(DragGesture(minimumDistance: 4).onChanged { value in moved(value) }.onEnded { _ in released() })
    }

    private func spring(_ animation: Animation) -> Animation? { Luz.Motion.glass(animation, reduceMotion: reduceMotion) }

    private func moved(_ value: DragGesture.Value) {
        guard enabled else { return }
        let next = min(travel, max(0, value.translation.width))
        let lag = reduceMotion ? 0 : LuzStretch.lag(velocity: value.velocity.width)
        withAnimation(spring(Luz.Motion.drag)) { offset = next; stretch = LuzStretch(lag: lag, size: knob) }
    }

    private func released() {
        guard enabled, travel > 0, offset >= travel * 0.85 else {
            withAnimation(spring(Luz.Motion.glassSettle)) { offset = 0; stretch = .rest }
            return
        }
        confirm()
    }

    private func confirm() {
        withAnimation(spring(Luz.Motion.glassSettle)) { offset = travel; stretch = .rest }
        Luz.Haptics.success()
        action()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            withAnimation(spring(Luz.Motion.glassOut)) { offset = 0 }
        }
    }

    /// A tap shows that the knob slides; UI tests (like VoiceOver) confirm with one touch.
    private func tapped() {
        guard enabled else { return }
        if Luz.uiTesting { confirm(); return }
        Luz.Haptics.selection()
        guard !reduceMotion else { return }
        withAnimation(Luz.Motion.glassPress) { offset = min(24, travel) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            withAnimation(Luz.Motion.glassSettle) { offset = 0 }
        }
    }
}
