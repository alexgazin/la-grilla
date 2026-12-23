import SwiftUI
import MusicDomain

/// 84 · A slider whose last value always counts and which never stops following the song, in whatever order iOS 26 reports the touch
/// (`SliderHold`). Use it wherever something happens when the finger lets go: a jump in the song, the end of an Undo step, a new preview.
///
/// `moves` runs while the finger is on it, at most once every `pace` seconds (0: every movement). `settles` runs once per drag with the value
/// the finger left, a moment after it did. Pass `hold` when something beside the slider shows the value under the finger.
struct SteadySlider<Caption: View, End: View>: View {
    private let value: Double
    private let range: ClosedRange<Double>
    private let outside: Binding<SliderHold>?
    private let pace: TimeInterval
    private let moves: ((Double) -> Void)?
    private let settles: (Double) -> Void
    private let caption: Caption
    private let low: End
    private let high: End
    @State private var own = SliderHold()
    @State private var waiting: Task<Void, Never>?
    @State private var written = -Double.infinity

    init(value: Double, in range: ClosedRange<Double>, hold: Binding<SliderHold>? = nil, pace: TimeInterval = 0,
         moves: ((Double) -> Void)? = nil, settles: @escaping (Double) -> Void,
         @ViewBuilder caption: () -> Caption, @ViewBuilder low: () -> End, @ViewBuilder high: () -> End) {
        self.value = value; self.range = range; outside = hold; self.pace = pace; self.moves = moves; self.settles = settles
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
                if let chosen = last.leave() { hold = last; settles(chosen) }
            }
    }

    private func touch(_ on: Bool) {
        var next = hold
        let resting = next.touch(on, at: ProcessInfo.processInfo.systemUptime)
        hold = next
        if resting { rest() }
    }

    private func move(to new: Double) {
        var next = hold
        let resting = next.move(to: new)
        hold = next
        if resting { rest() }
        let now = ProcessInfo.processInfo.systemUptime
        guard let moves, now - written >= pace else { return }
        written = now
        moves(new)
    }

    private func rest() {
        waiting?.cancel()
        waiting = Task { @MainActor in
            try? await Task.sleep(for: .seconds(SliderHold.rest))
            guard !Task.isCancelled else { return }
            var next = hold
            guard let chosen = next.take() else { return }
            settles(chosen)
            hold = next
        }
    }
}

extension SteadySlider where Caption == EmptyView, End == EmptyView {
    init(value: Double, in range: ClosedRange<Double>, hold: Binding<SliderHold>? = nil, pace: TimeInterval = 0,
         moves: ((Double) -> Void)? = nil, settles: @escaping (Double) -> Void) {
        self.init(value: value, in: range, hold: hold, pace: pace, moves: moves, settles: settles,
                  caption: { EmptyView() }, low: { EmptyView() }, high: { EmptyView() })
    }
}
