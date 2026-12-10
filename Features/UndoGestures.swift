import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Views where several fingers are music, not commands (pads, keys).
protocol MusicalTouchSurface: UIView {}

/// 65 · A tap of fingers that stay where they landed. A quick pinch also puts two fingers down and lifts them
/// within a tap's time, and the system tap let it through: on the Grid (whose pinch is SwiftUI's, not a
/// UIKit pinch the installer can see) a fast pinch out to the whole-song map undid the song (build-65 CI,
/// the "Undo" toast and the song gone). A finger that slides, or fingers that move apart or together, are
/// no tap.
@MainActor final class StillTapGestureRecognizer: UITapGestureRecognizer {
    /// How far one finger may slide, or the fingers' spread change, in a tap (points).
    private let slop: CGFloat = 10
    private var starts: [ObjectIdentifier: CGPoint] = [:]

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { starts[ObjectIdentifier(touch)] = touch.location(in: nil) }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard state == .possible else { return }
        let current = Array(event.touches(for: self) ?? touches).compactMap { touch in
            starts[ObjectIdentifier(touch)].map { (start: $0, now: touch.location(in: nil)) }
        }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
        let slides = current.contains { distance($0.start, $0.now) > slop }
        let spreads = current.indices.contains { i in
            current.indices.contains { j in j > i && abs(distance(current[i].now, current[j].now) - distance(current[i].start, current[j].start)) > slop }
        }
        if slides || spreads { state = .failed }
    }

    override func reset() {
        super.reset()
        starts = [:]
    }
}

/// I90: tap with two fingers to undo and three fingers to redo, anywhere
/// except the pads and keyboards. A short toast confirms the change.
/// 66: it also hands the window's undo manager to the song (`systemUndo`), so the system's three-finger swipe,
/// shake and ⌘Z undo and redo the song as well (`SystemUndoBridge`).
struct UndoGestureInstaller: UIViewRepresentable {
    let undo: () -> Bool
    let redo: () -> Bool
    /// 66 · The window's undo manager when the studio is in a window, nil when it leaves it.
    var systemUndo: (@MainActor (UndoManager?) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> InstallerView {
        let view = InstallerView()
        context.coordinator.systemUndo = systemUndo
        view.coordinator = context.coordinator
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: InstallerView, context: Context) {
        context.coordinator.undo = undo; context.coordinator.redo = redo; context.coordinator.systemUndo = systemUndo
    }
    static func dismantleUIView(_ view: InstallerView, coordinator: Coordinator) { coordinator.detach(); coordinator.systemUndo?(nil) }

    final class InstallerView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { coordinator?.attach(to: window) } else { coordinator?.detach(); coordinator?.systemUndo?(nil) }
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var undo: () -> Bool = { false }
        var redo: () -> Bool = { false }
        var systemUndo: (@MainActor (UndoManager?) -> Void)?
        private var recognizers: [UITapGestureRecognizer] = []

        func attach(to window: UIWindow) {
            detach()
            for touches in [2, 3] {
                // 65: fingers that slide or pinch are no tap (a quick pinch on the Grid undid the song).
                let tap = StillTapGestureRecognizer(target: self, action: #selector(tapped(_:)))
                tap.numberOfTouchesRequired = touches
                tap.cancelsTouchesInView = false
                tap.delaysTouchesBegan = false
                tap.delaysTouchesEnded = false
                tap.delegate = self
                window.addGestureRecognizer(tap)
                recognizers.append(tap)
            }
            // Three fingers must not also count as two.
            if recognizers.count == 2 { recognizers[0].require(toFail: recognizers[1]) }
            systemUndo?(window.undoManager)
        }

        func detach() {
            for recognizer in recognizers { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizers = []
        }

        @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            let done = recognizer.numberOfTouchesRequired == 2 ? undo() : redo()
            // 66: through Luz, so Settings › Haptics and a take on the built-in microphone silence it.
            if done { Luz.Haptics.tap() }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is MusicalTouchSurface || current is UITextField || current is UITextView { return false }
                // Views that zoom with two fingers (piano roll): a short pinch must never read as undo.
                if current.gestureRecognizers?.contains(where: { $0 is UIPinchGestureRecognizer }) == true { return false }
                view = current.superview
            }
            return true
        }

        /// Any pinch in progress wins over a two- or three-finger tap.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            other is UIPinchGestureRecognizer
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
