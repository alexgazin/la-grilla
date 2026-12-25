import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import MusicDomain

/// 84 · A slider whose last value always counts and which never stops following the song, in whatever order iOS 26 reports the touch
/// (`SliderHold`). Use it wherever something happens when the finger lets go: a jump in the song, the end of an Undo step, a new preview.
///
/// 85: in a busy app the system's slider loses its place too, so the finger itself is watched (`SliderFinger`) and has the last word.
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
            .gesture(SliderFinger(pressed: { press() }, lifted: { start, place in lift(from: start, to: place) }))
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

    /// Shares of the slider's length.
    private func lift(from start: Double, to place: Double?) {
        #if DEBUG
        SliderTrace.note(String(format: "finger %.3f to ", start) + (place.map { String(format: "%.3f", $0) } ?? "-"))
        #endif
        let span = range.upperBound - range.lowerBound
        var next = hold
        // A twenty-fifth of the way: less than that is the system's own way of following the finger.
        let resting = next.lift(from: range.lowerBound + start * span, to: place.map { range.lowerBound + $0 * span }, tolerance: span / 25,
                                at: ProcessInfo.processInfo.systemUptime)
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
        SliderTrace.note("move \(Self.short(new, range)) held \(hold.value.map { Self.short($0, range) } ?? "-") down \(hold.down)")
        #endif
        let now = ProcessInfo.processInfo.systemUptime
        var next = hold
        let resting = next.move(to: new, at: now)
        hold = next
        if let resting { rest(for: resting) }
        guard let moves, now - written >= pace else { return }
        written = now
        moves(new)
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

/// 85 · Watches the finger over a system slider and takes nothing from it: where it came down, where it left. In shares of the slider's length,
/// counted from the value the slider had when the finger came; nil when a list took the touch to scroll, or the finger went rather up or down.
private struct SliderFinger: UIGestureRecognizerRepresentable {
    let pressed: () -> Void
    let lifted: (Double, Double?) -> Void

    func makeUIGestureRecognizer(context: Context) -> SliderFingerRecognizer { SliderFingerRecognizer(target: nil, action: nil) }
    func updateUIGestureRecognizer(_ recognizer: SliderFingerRecognizer, context: Context) { recognizer.pressed = pressed; recognizer.lifted = lifted }
}

@MainActor final class SliderFingerRecognizer: UIGestureRecognizer {
    fileprivate var pressed: () -> Void = {}, lifted: (Double, Double?) -> Void = { _, _ in }
    private var finger: UITouch?, start = 0.0, origin = CGPoint.zero, length = 1.0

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
        origin = touch.location(in: nil)
        finger = touch
        pressed()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        let end = finger.location(in: nil), across = Double(end.x - origin.x), up = Double(end.y - origin.y)
        finish(abs(up) > abs(across) ? nil : min(1, max(0, start + across / length)))
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        finish(nil)
        state = .failed
    }

    override func reset() { super.reset(); if finger != nil { finish(nil) } }

    private func finish(_ place: Double?) { finger = nil; lifted(start, place) }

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
