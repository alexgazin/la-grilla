import SwiftUI
import MusicDomain

/// 61 · The stems panel (BUILD61_DESIGN §1.7; group T owns this file): quick chips, a `StemRow` per stem (mute, solo,
/// volume, meter), chords and notes, karaoke and practice. `Session.Sheet.stemMix`, glass on a partial detent; a side
/// panel on iPad.
///
/// Step 0: the sheet's frame with the title and Done.
struct StemMixSheet: View {
    let session: Session

    var body: some View {
        NavigationStack {
            LuzEmptyState(symbol: "slider.vertical.3", title: StemsCopy.key("Stems panel"))
                .padding(16)
                .navigationTitle(StemsCopy.text("Stems"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(StemsCopy.text("Done")) { session.sheet = nil }.accessibilityIdentifier("stem-mix.done")
                    }
                }
        }
    }
}
