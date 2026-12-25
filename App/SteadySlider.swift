import SwiftUI
import UIKit
import MusicDomain

/// 85 · A slider that stays where the finger left it. It looks like the system's and is one for VoiceOver; the finger is read by a layer of our
/// own over it (`SliderTouch`). Since iOS 26 the system's slider goes on by itself after the finger has gone, tells that the finger has left
/// before it tells the last value, and in a busy app ends anywhere. Use this one wherever a value is chosen by dragging.
///
/// `starts` runs before a drag; what closes an Undo step belongs there, so a drag never joins the change made before it. `moves` runs while the
/// finger moves, at most once every `pace` seconds (0: every movement). `settles` runs once per drag with the value the finger left, and for
/// every step of VoiceOver; a drag that moved nothing (a knob pushed against its end) does not run it. Pass `hold` when something beside the slider shows the value under the finger, and `leaves` when
/// the value does something else if the slider goes away under it (a preview that was put away must not start again). `step`: the knob and
/// every value stand on multiples of it, counted from the lower end.
struct SteadySlider<Caption: View>: View {
    private let value: Double
    private let range: ClosedRange<Double>
    private let outside: Binding<SliderHold>?
    private let step: Double?
    private let pace: TimeInterval
    private let starts: (() -> Void)?
    private let moves: ((Double) -> Void)?
    private let settles: (Double) -> Void
    private let leaves: ((Double) -> Void)?
    private let caption: Caption
    @State private var own = SliderHold()
    @State private var written = -Double.infinity
    @State private var changed = false

    init(value: Double, in range: ClosedRange<Double>, step: Double? = nil, hold: Binding<SliderHold>? = nil, pace: TimeInterval = 0,
         starts: (() -> Void)? = nil, moves: ((Double) -> Void)? = nil, leaves: ((Double) -> Void)? = nil, settles: @escaping (Double) -> Void,
         @ViewBuilder caption: () -> Caption) {
        self.value = value; self.range = range; self.step = step; outside = hold; self.pace = pace
        self.starts = starts; self.moves = moves; self.leaves = leaves; self.settles = settles
        self.caption = caption()
    }

    private var hold: SliderHold {
        get { outside?.wrappedValue ?? own }
        nonmutating set { if let outside { outside.wrappedValue = newValue } else { own = newValue } }
    }

    private var shown: Double { min(range.upperBound, max(range.lowerBound, hold.value.map(fit) ?? value)) }

    private func fit(_ place: Double) -> Double {
        guard let step, step > 0 else { return place }
        return min(range.upperBound, range.lowerBound + ((place - range.lowerBound) / step).rounded() * step)
    }

    var body: some View {
        // The system's slider hears only of steps without a finger: VoiceOver, Switch Control, Voice Control.
        system(Binding(get: { shown }, set: { next in if hold.value == nil, next != value { settles(next) } }))
            .frame(minHeight: 44)
            .overlay {
                SliderTouch(share: (shown - range.lowerBound) / max(1e-9, range.upperBound - range.lowerBound),
                            begins: { begin() }, drags: { way in drag(by: way) }, ends: { end() })
                    .accessibilityHidden(true)
            }
            .onDisappear {
                var last = hold
                guard let chosen = last.end() else { return }
                hold = last
                if changed { (leaves ?? settles)(fit(chosen)) }
            }
    }

    @ViewBuilder private func system(_ place: Binding<Double>) -> some View {
        if let step { Slider(value: place, in: range, step: step) { caption } } else { Slider(value: place, in: range) { caption } }
    }

    private func begin() {
        var next = hold
        next.begin(at: shown)
        hold = next
        written = -.infinity
        changed = false
        starts?()
    }

    private func drag(by way: Double) {
        var next = hold
        next.drag(by: way, in: range)
        guard next != hold, let chosen = next.value.map(fit) else { return }
        let before = hold.value.map(fit)
        hold = next
        guard chosen != before else { return }
        changed = true
        let now = ProcessInfo.processInfo.systemUptime
        guard let moves, now - written >= pace else { return }
        written = now
        moves(chosen)
    }

    /// The value first and the hold after it: the knob does not show the old value in between.
    private func end() {
        var next = hold
        guard let chosen = next.end() else { return }
        if changed { settles(fit(chosen)) }
        hold = next
    }
}

extension SteadySlider where Caption == EmptyView {
    init(value: Double, in range: ClosedRange<Double>, step: Double? = nil, hold: Binding<SliderHold>? = nil, pace: TimeInterval = 0,
         starts: (() -> Void)? = nil, moves: ((Double) -> Void)? = nil, leaves: ((Double) -> Void)? = nil, settles: @escaping (Double) -> Void) {
        self.init(value: value, in: range, step: step, hold: hold, pace: pace, starts: starts, moves: moves, leaves: leaves, settles: settles,
                  caption: { EmptyView() })
    }

    /// For a value that is written while the finger moves. `ends` closes the Undo step: before the drag, after it and after a step of VoiceOver.
    init(_ place: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, ends: (() -> Void)? = nil) {
        self.init(value: place.wrappedValue, in: range, step: step, starts: ends, moves: { next in place.wrappedValue = next }, settles: { last in
            if place.wrappedValue != last { place.wrappedValue = last }
            ends?()
        })
    }
}

/// 85 · The finger on a `SteadySlider`. It takes the knob where it stands and along the slider only: a tap does nothing, a finger that goes up or
/// down first scrolls the list under it, and from its first movement along the slider nothing takes the knob from it.
private struct SliderTouch: UIViewRepresentable {
    /// Where the knob stands, as a share of the slider's length.
    let share: Double
    let begins: () -> Void
    let drags: (Double) -> Void
    let ends: () -> Void

    func makeUIView(context: Context) -> SliderTouchView { SliderTouchView() }

    func updateUIView(_ view: SliderTouchView, context: Context) {
        view.share = share; view.begins = begins; view.drags = drags; view.ends = ends
        view.allowed = context.environment.isEnabled
        view.mirrored = context.environment.layoutDirection == .rightToLeft
    }

    /// The slider's own `onDisappear` has counted the value by now.
    static func dismantleUIView(_ view: SliderTouchView, coordinator: ()) { view.forget() }
}

@MainActor private final class SliderTouchView: UIView {
    var share = 0.0, allowed = true, mirrored = false
    var begins: () -> Void = {}, drags: (Double) -> Void = { _ in }, ends: () -> Void = {}
    /// `origin` is a place in the window and `length` the knob's way when the drag began: a label that grows beside the slider moves nothing.
    private var finger: UITouch?, origin = CGPoint.zero, length: CGFloat = 1, dragging = false

    /// How much shorter the knob's way is than the slider, as the system draws it.
    private static let knob: CGFloat = {
        let slider = UISlider(frame: CGRect(x: 0, y: 0, width: 300, height: 44)), track = slider.trackRect(forBounds: slider.bounds)
        return 300 - slider.thumbRect(forBounds: slider.bounds, trackRect: track, value: 1).midX
            + slider.thumbRect(forBounds: slider.bounds, trackRect: track, value: 0).midX
    }()
    private var way: CGFloat { max(1, bounds.width - Self.knob) }

    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isAccessibilityElement = false }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func forget() { finger = nil; dragging = false; begins = {}; drags = { _ in }; ends = {} }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard finger == nil, let touch = touches.first else { return }
        let place = touch.location(in: self)
        guard onKnob(place.x) else { return }
        #if DEBUG
        SliderStall.begin()
        #endif
        finger = touch; origin = touch.location(in: nil)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { if let finger, touches.contains(finger) { follow(finger) } }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let finger, touches.contains(finger) else { return }
        // In a busy app the whole drag may arrive with its end.
        follow(finger)
        finish()
    }

    /// Something of the system's came over it (a call): what the finger had chosen stays.
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { if let finger, touches.contains(finger) { finish() } }

    /// A finger's width around the knob; the rest of the slider scrolls the list.
    private func onKnob(_ x: CGFloat) -> Bool { allowed && abs(x - Self.knob / 2 - way * CGFloat(mirrored ? 1 - share : share)) <= 36 }

    private func follow(_ touch: UITouch) {
        let place = touch.location(in: nil), across = place.x - origin.x
        if !dragging {
            // The second tap of a double tap (back to the middle, on the Tape) may roll a little.
            guard abs(across) > (touch.tapCount > 1 ? 10 : 3), abs(across) >= abs(place.y - origin.y) else { return }
            dragging = true
            length = way
            begins()
        }
        drags(Double(across / length) * (mirrored ? -1 : 1))
    }

    private func finish() {
        finger = nil
        guard dragging else { return }
        dragging = false
        ends()
    }

    /// Asked by the lists, sheets and back swipes around the slider: along it the finger is the slider's, up and down theirs. A list holds
    /// a touch back for a moment, so the slider may not know of the finger yet.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if dragging { return false }
        guard let pan = recognizer as? UIPanGestureRecognizer else { return super.gestureRecognizerShouldBegin(recognizer) }
        let went = pan.translation(in: self)
        return abs(went.y) > abs(went.x) || !onKnob(pan.location(in: self).x - went.x)
    }
}

#if DEBUG
/// 85 · Interface tests (`--busy-sliders`): from the moment a finger lands on a slider, every turn of the main thread takes a quarter of a second more,
/// for three seconds. A slow machine did the same by itself, and the slider jumped back from the place the finger had chosen.
@MainActor private enum SliderStall {
    private static let on = Luz.uiTesting && ProcessInfo.processInfo.arguments.contains("--busy-sliders")
    private static var busy = false

    static func begin() {
        guard on, !busy else { return }
        busy = true
        let stall = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
            Thread.sleep(forTimeInterval: 0.25)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), stall, .commonModes)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            CFRunLoopObserverInvalidate(stall)
            busy = false
        }
    }
}
#endif
