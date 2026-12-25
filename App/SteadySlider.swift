import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import MusicDomain

/// 84 · A slider whose last value always counts and which never stops following the song, in whatever order iOS 26 reports the touch
/// (`SliderHold`). Use it wherever something happens when the finger lets go: a jump in the song, the end of an Undo step, a new preview.
///
/// 85: the slider of iOS 26 goes on by itself after the finger has left, and in a busy app it goes anywhere. The finger is watched (`SliderFinger`):
/// what counts is decided when it leaves.
///
/// `moves` runs while the finger is on it, at most once every `pace` seconds (0: every movement). `settles` runs once per drag with the value
/// the finger left, a moment after it did. Pass `hold` when something beside the slider shows the value under the finger, and `leaves` when the
/// value does something else if the slider goes away under it (a preview that was put away must not start again).
struct SteadySlider<Caption: View, End: View>: View {
    private let value: Double
    private let range: ClosedRange<Double>
    private let outside: Binding<SliderHold>?
    private let pace: TimeInterval
    private let moves: ((Double) -> Void)?
    private let settles: (Double) -> Void
    private let leaves: ((Double) -> Void)?
    private let caption: Caption
    private let low: End
    private let high: End
    @State private var own = SliderHold()
    @State private var waiting: Task<Void, Never>?
    @State private var written = -Double.infinity

    init(value: Double, in range: ClosedRange<Double>, hold: Binding<SliderHold>? = nil, pace: TimeInterval = 0,
         moves: ((Double) -> Void)? = nil, leaves: ((Double) -> Void)? = nil, settles: @escaping (Double) -> Void,
         @ViewBuilder caption: () -> Caption, @ViewBuilder low: () -> End, @ViewBuilder high: () -> End) {
        self.value = value; self.range = range; outside = hold; self.pace = pace; self.moves = moves; self.leaves = leaves; self.settles = settles
        self.caption = caption(); self.low = low(); self.high = high()
    }

    private var hold: SliderHold {
        get { outside?.wrappedValue ?? own }
        nonmutating set { if let outside { outside.wrappedValue = newValue } else { own = newValue } }
    }

    var body: some View {
        Slider(value: Binding(get: { hold.value ?? value }, set: { new in move(to: new) }), in: range,
               label: { caption }, minimumValueLabel: { low }, maximumValueLabel: { high }, onEditingChanged: { on in touch(on) })
            .gesture(SliderFinger(pressed: { press() }, lifted: { drag in lift(drag) }))
            .onDisappear {
                waiting?.cancel()
                var last = hold
                if let chosen = last.leave() { hold = last; (leaves ?? settles)(chosen) }
            }
    }

    private func press() {
        var next = hold
        next.press()
        hold = next
    }

    private func lift(_ drag: SliderDrag) {
        #if DEBUG
        SliderTrace.note(String(format: "finger %.3f to ", drag.start) + (drag.place.map { String(format: "%.3f", $0) } ?? "-") + (drag.still ? " still" : ""))
        #endif
        let span = range.upperBound - range.lowerBound
        var next = hold
        // A twenty-fifth of the way: less than that is the system's own way of following the finger.
        let resting = next.lift(from: range.lowerBound + drag.start * span, to: drag.place.map { range.lowerBound + $0 * span }, still: drag.still,
                                tolerance: span / 25, at: ProcessInfo.processInfo.systemUptime)
        hold = next
        if let resting { rest(for: resting) }
    }

    private func touch(_ on: Bool) {
        var next = hold
        #if DEBUG
        SliderStall.begin()
        SliderTrace.note("\(on ? "on" : "off") held \(next.value.map { Self.short($0, range) } ?? "-") shown \(Self.short(value, range))")
        #endif
        let resting = next.touch(on, at: ProcessInfo.processInfo.systemUptime)
        hold = next
        if let resting { rest(for: resting) }
    }

    private func move(to new: Double) {
        #if DEBUG
        SliderStall.begin()
        SliderTrace.note("move \(Self.short(new, range)) held \(hold.value.map { Self.short($0, range) } ?? "-") finger " + String(format: "%.3f", SliderTrace.finger))
        #endif
        let now = ProcessInfo.processInfo.systemUptime
        var next = hold
        let resting = next.move(to: new, at: now)
        hold = next
        if let resting { rest(for: resting) }
        // 85: nil: the system goes on with a drag that has counted.
        guard let moves, let shown = next.value, now - written >= pace else { return }
        written = now
        moves(shown)
    }

    #if DEBUG
    private static func short(_ value: Double, _ range: ClosedRange<Double>) -> String {
        String(format: "%.3f", (value - range.lowerBound) / max(1e-9, range.upperBound - range.lowerBound))
    }
    #endif

    private func rest(for seconds: TimeInterval) {
        waiting?.cancel()
        waiting = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            var next = hold
            guard let chosen = next.take() else { return }
            #if DEBUG
            SliderTrace.note("take \(Self.short(chosen, range))")
            #endif
            settles(chosen)
            hold = next
        }
    }
}

extension SteadySlider where Caption == EmptyView, End == EmptyView {
    init(value: Double, in range: ClosedRange<Double>, hold: Binding<SliderHold>? = nil, pace: TimeInterval = 0,
         moves: ((Double) -> Void)? = nil, leaves: ((Double) -> Void)? = nil, settles: @escaping (Double) -> Void) {
        self.init(value: value, in: range, hold: hold, pace: pace, moves: moves, leaves: leaves, settles: settles,
                  caption: { EmptyView() }, low: { EmptyView() }, high: { EmptyView() })
    }
}

/// 85 · A finger's way over a slider, in shares of the slider's length, counted from the value the slider had when it came. `place` is nil when a
/// list took the touch to scroll, or the finger went rather up or down. `still`: it had come to rest before it left.
private struct SliderDrag { var start = 0.0, place: Double?, still = false }

/// 85 · Watches the finger over a system slider and takes nothing from it.
private struct SliderFinger: UIGestureRecognizerRepresentable {
    let pressed: () -> Void
    let lifted: (SliderDrag) -> Void

    func makeUIGestureRecognizer(context: Context) -> SliderFingerRecognizer { SliderFingerRecognizer(target: nil, action: nil) }
    func updateUIGestureRecognizer(_ recognizer: SliderFingerRecognizer, context: Context) { recognizer.pressed = pressed; recognizer.lifted = lifted }
}

@MainActor private final class SliderFingerRecognizer: UIGestureRecognizer {
    var pressed: () -> Void = {}, lifted: (SliderDrag) -> Void = { _ in }
    private var finger: UITouch?, start = 0.0, length = 1.0
    private var origin = CGPoint.zero, resting = CGPoint.zero, moved = 0.0

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
    }

    // It never recognizes anything. Only a list that scrolls may end it.
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { other.view is UIScrollView }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard finger == nil else { return }
        guard let touch = touches.first, let slider = slider(under: touch) else { state = .failed; return }
        let bounds = slider.bounds, track = slider.trackRect(forBounds: bounds)
        length = Double(slider.thumbRect(forBounds: bounds, trackRect: track, value: slider.maximumValue).midX
                        - slider.thumbRect(forBounds: bounds, trackRect: track, value: slider.minimumValue).midX)
        guard abs(length) > 20, slider.maximumValue > slider.minimumValue else { state = .failed; return }
        start = Double((slider.value - slider.minimumValue) / (slider.maximumValue - slider.minimumValue))
        origin = touch.location(in: nil); resting = origin; moved = ProcessInfo.processInfo.systemUptime
        finger = touch
        pressed()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        let here = finger.location(in: nil)
        #if DEBUG
        SliderTrace.finger = start + Double(here.x - origin.x) / length
        #endif
        guard abs(here.x - resting.x) > 2 else { return }
        resting = here; moved = ProcessInfo.processInfo.systemUptime
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        let end = finger.location(in: nil), across = Double(end.x - origin.x), up = Double(end.y - origin.y)
        let still = abs(end.x - resting.x) <= 2 && ProcessInfo.processInfo.systemUptime - moved > 0.25
        finish(abs(up) > abs(across) ? nil : min(1, max(0, start + across / length)), still: still)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        finish(nil)
        state = .failed
    }

    override func reset() { super.reset(); if finger != nil { finish(nil) } }

    private func finish(_ place: Double?, still: Bool = false) { finger = nil; lifted(SliderDrag(start: start, place: place, still: still)) }

    private func slider(under touch: UITouch) -> UISlider? {
        var above = touch.view
        while let here = above { if let slider = here as? UISlider { return slider }; above = here.superview }
        return view.flatMap { inside($0, touch) }
    }

    private func inside(_ view: UIView, _ touch: UITouch) -> UISlider? {
        if let slider = view as? UISlider { return slider.bounds.insetBy(dx: -12, dy: -12).contains(touch.location(in: slider)) ? slider : nil }
        for part in view.subviews { if let found = inside(part, touch) { return found } }
        return nil
    }
}

#if DEBUG
/// 85 · Interface tests with `--runtime-trace`: what the system said of a slider and where the finger was, a second after both fell silent.
/// Places are shares of the slider's length, times are milliseconds.
@MainActor enum SliderTrace {
    static var tell: ((String) -> Void)?
    /// Where the finger was when the system last said a value.
    static var finger = 0.0
    private static var said: [String] = [], started = 0.0, telling: Task<Void, Never>?

    static func note(_ word: String) {
        guard tell != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if said.isEmpty { started = now }
        said.append("\(Int((now - started) * 1000)) \(word)")
        telling?.cancel()
        telling = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            tell?("slider " + said.joined(separator: "; "))
            said = []
        }
    }
}

/// 85 · Interface tests (`--busy-sliders`): from the first word of a slider on, every turn of the main thread takes a quarter of a second more,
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
