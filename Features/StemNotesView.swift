import SwiftUI
import MusicDomain

/// 61 · Chords and notes from a stem (BUILD61_DESIGN §1.10; group T owns this file): the stem, what to find, where,
/// then the 59 voice-to-MIDI review. `Session.Sheet.stemNotes`, `.large`.
///
/// Step 0: the sheet's frame with the title and Done.
struct StemNotesView: View {
    let session: Session

    var body: some View {
        NavigationStack {
            LuzEmptyState(symbol: "music.note.list", title: StemsCopy.key("Chords and notes from a stem…"), art: "stem-other")
                .padding(16)
                .navigationTitle(StemsCopy.text("Chords and notes"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(StemsCopy.text("Done")) { session.sheet = nil }
                    }
                }
        }
    }
}
