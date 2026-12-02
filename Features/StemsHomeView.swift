import SwiftUI
import MusicDomain

/// 61 · "Any song" (BUILD61_DESIGN §1.2–§1.5; group T owns this file): import, recent songs, the check before
/// separating and the progress. `Session.Sheet.stems`, `.large`, `luzSheet(.content)`.
///
/// Step 0: the sheet opens on its empty state so every entry point already lands here.
struct StemsHomeView: View {
    let session: Session

    var body: some View {
        NavigationStack {
            ScrollView {
                LuzEmptyState(symbol: "waveform", title: StemsCopy.key("Take any song apart"),
                              detail: StemsCopy.key("For personal practice. Share only what you have the rights to."), art: "stems-hero")
                    .padding(16)
            }
            .navigationTitle(StemsCopy.text("Any song"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(StemsCopy.text("Done")) { session.sheet = nil }.accessibilityIdentifier("stems.done")
                }
            }
        }
    }
}

/// 61 · The minimized separation's banner in the studio (design §1.5, `studio.stems-progress`): "Separating “Song” ·
/// 42% · ~1 min" [Open]. Group T fills it; empty while nothing separates.
struct StemsProgressNotice: View {
    let session: Session

    var body: some View { EmptyView() }
}
