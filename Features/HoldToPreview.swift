import SwiftUI
import UIKit

/// U67 · Holding a card plays a short preview; letting go stops it. A tap keeps doing what it did.
/// The accessibility value reports how many previews were heard and whether one is playing.
struct HoldToPreview: ViewModifier {
    /// Starts the preview; false when it could not start.
    let start: () -> Bool
    let stop: () -> Void
    /// Set while a hold is under way and just after it, so the card's tap action can ignore the
    /// release that ends a hold.
    var suppressTap: Binding<Bool>?
    @State private var held = false
    @State private var playing = false
    @State private var heard = 0

    func body(content: Content) -> some View {
        content
            .gesture(HoldRecognizer { held = $0 })
            .onChange(of: held) { _, now in
                if now {
                    suppressTap?.wrappedValue = true
                    guard start() else { return }
                    playing = true; heard += 1
                    Luz.Haptics.selection()
                } else {
                    if playing { playing = false; stop() }
                    if let suppressTap { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { suppressTap.wrappedValue = false } }
                }
            }
            .onDisappear { if held { held = false; suppressTap?.wrappedValue = false }; if playing { playing = false; stop() } }
            .accessibilityValue(Text(String(format: NSLocalizedString("%lld previews, %@", comment: "Hold to preview"), Int64(heard),
                                            NSLocalizedString(playing ? "playing" : "not playing", comment: "Hold to preview"))))
            .accessibilityHint(Text("Touch and hold to hear four bars"))
    }
}

/// 83 · UIKit's long press. The SwiftUI one (a long press sequenced before a drag of zero distance) claimed the touch, so a
/// list did not scroll when the finger started on a card. This one fails as soon as the finger moves and never blocks others.
private struct HoldRecognizer: UIGestureRecognizerRepresentable {
    let changed: (Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.35
        press.allowableMovement = 14
        press.cancelsTouchesInView = false
        press.delegate = context.coordinator
        return press
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: changed(true)
        case .ended, .cancelled, .failed: changed(false)
        default: break
        }
    }
}

extension View {
    func holdToPreview(suppressTap: Binding<Bool>? = nil, start: @escaping () -> Bool, stop: @escaping () -> Void) -> some View {
        modifier(HoldToPreview(start: start, stop: stop, suppressTap: suppressTap))
    }
}
