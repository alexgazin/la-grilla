import SwiftUI
import MusicDomain

/// 61 · Karaoke (BUILD61_DESIGN §1.8; group P owns this file): solid like Perform (no glass, no blur), the current
/// line large, "Vocals: Off · Quiet · As is" through `Session.practiceOverlay`, the transport, lyrics fitted to the
/// vocal stem. `Session.Sheet.karaoke` (solid chrome in `StudioView.sheetView`).
///
/// Step 0: the empty-lyrics state and Done.
struct KaraokeView: View {
    let session: Session

    var body: some View {
        NavigationStack {
            LuzEmptyState(symbol: "text.quote", title: StemsCopy.key("No lyrics yet"),
                          detail: StemsCopy.key("Paste or type them: La Grilla doesn't look lyrics up online."), art: "empty-lyrics")
                .padding(16)
                .navigationTitle(StemsCopy.text("Karaoke"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(StemsCopy.text("Done")) { session.sheet = nil }.accessibilityIdentifier("karaoke.done")
                    }
                }
        }
        .background(Color.ink)
    }
}
