import SwiftUI
import MusicDomain

// 84 · Small views that read the running engine themselves.
//
// `AudioController` takes the engine's state thirty times a second, and a view is drawn again whenever something its body read has changed. A
// screen that reads the playhead or a level in its own body is therefore drawn thirty times a second with everything in it: menus, knobs,
// text fields, hundreds of notes. A menu that is open is then built again and again under the finger, and when there is enough to build the
// app stops answering. So a fast value is read here, in the smallest view that shows it. `scripts/audit_presentation.py` holds screens with
// menus to it.

/// Draws `content` from a value of the running engine: only this view is drawn again when the value changes.
struct LiveReading<Value, Content: View>: View {
    private let read: @MainActor () -> Value
    private let content: (Value) -> Content

    init(_ read: @escaping @MainActor () -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.read = read
        self.content = content
    }

    var body: some View { content(read()) }
}

extension View {
    /// Runs `perform` when a value worked out from the running engine changes: the bar under the playhead, a page, a pad that was hit. The
    /// screen itself does not read the engine for it, so it is drawn again only when `perform` changes something that it shows.
    func onEngineChange<Value: Equatable>(of read: @escaping @MainActor () -> Value, initial: Bool = false,
                                          perform: @escaping (_ old: Value, _ new: Value) -> Void) -> some View {
        background { EngineWatch(read: read, initial: initial, perform: perform) }
    }

    /// The engine trace for UI tests started with `--runtime-trace`, as the element's value. Without that argument the value is empty.
    func runtimeTraceValue(_ session: Session) -> some View { modifier(RuntimeTraceValue(session: session)) }
}

private struct EngineWatch<Value: Equatable>: View {
    let read: @MainActor () -> Value
    let initial: Bool
    let perform: (Value, Value) -> Void

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: read(), initial: initial) { old, new in perform(old, new) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct RuntimeTraceValue: ViewModifier {
    let session: Session
    func body(content: Content) -> some View { content.accessibilityValue(Text(verbatim: session.runtimeTraceReport)) }
}

/// Where a level meter reads its level.
enum EngineMeter: Equatable {
    /// A note track, or the master (`masterBus`).
    case bus(Int)
    /// A recorded track or a stem.
    case recording(Int)

    @MainActor func level(_ audio: AudioController) -> Float {
        switch self {
        case .bus(let index): return audio.meters.indices.contains(index) ? audio.meters[index] : 0
        case .recording(let lane):
            // The engine's own number is not observed; reading the buses' levels with it has the view drawn after every read of the engine.
            _ = audio.meters
            return audio.audioMeter(lane)
        }
    }

    @MainActor func peak(_ audio: AudioController) -> Float {
        switch self {
        case .bus(let index): return audio.peakHolds.indices.contains(index) ? audio.peakHolds[index] : 0
        case .recording: return level(audio)
        }
    }
}
