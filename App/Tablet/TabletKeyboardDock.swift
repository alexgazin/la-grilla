import SwiftUI
import MusicDomain

/// 61 · The keyboard dock (BUILD61_ARCHITECT §A4.2 `TabletKeyboardDock`, design §4.4): `InstrumentKeyboard`'s keybed
/// across the window, above the console, playing the selected track; 3 octaves in a regular window, 4 in a wide one.
/// ⇧⌘K (View › Keyboard) shows and hides it. It is an instrument: opaque, never glass, no hover. "Play from the
/// keyboard" (`jam.qwerty`) turns the letter row into keys (A–K white, W E T Y U black, Z/X octave).
struct TabletKeyboardDock: View {
    let session: Session
    let layout: TabletLayout
    @ObservedObject private var state = TabletState.shared

    var body: some View {
        InstrumentKeyboardDock(session: session, octaves: layout.keyboardOctaves, musicalTyping: musicalTyping)
            .frame(height: layout == .wide ? 196 : 176)
            .background(Color.ink)
            .overlay(alignment: .top) { Rectangle().fill(Color.outline.opacity(0.6)).frame(height: 0.5).accessibilityHidden(true) }
            .onDisappear { state.set(\.musicalTyping, false) }
    }

    private var musicalTyping: Binding<Bool> {
        Binding(get: { state.musicalTyping }, set: { on in state.set(\.musicalTyping, on) })
    }
}
