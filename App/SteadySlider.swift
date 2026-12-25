import SwiftUI
import MusicDomain

/// 84 · A slider whose last value always counts and which never stops following the song, in whatever order iOS 26 reports the touch
/// (`SliderHold`). Use it wherever something happens when the finger lets go: a jump in the song, the end of an Undo step, a new preview.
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
            .onDisappear {
                waiting?.cancel()
                var last = hold
                if let chosen = last.leave() { hold = last; (leaves ?? settles)(chosen) }
            }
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
            // 85: a pause of the app uses up one look, not the whole wait, so what the slider still has to say can come first. A value that
            // comes meanwhile starts the wait anew.
            #if DEBUG
            let looks = SliderTrace.looks ?? SliderHold.looks
            #else
            let looks = SliderHold.looks
            #endif
            for _ in 0..<looks {
                try? await Task.sleep(for: .seconds(seconds / Double(looks)))
                guard !Task.isCancelled else { return }
            }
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

#if DEBUG
/// 85 · Interface tests with `--runtime-trace`: what the system said of a slider, word for word, a second after it fell silent. Places are
/// shares of the slider's length, times are milliseconds. `--slider-looks=1` waits as build 84 did.
@MainActor enum SliderTrace {
    static var tell: ((String) -> Void)?
    static let looks = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--slider-looks=") }.flatMap { Int($0.dropFirst(15)) }.map { max(1, $0) }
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
