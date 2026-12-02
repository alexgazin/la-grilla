import SwiftUI
import MusicDomain

/// 59 · Sound packs (BUILD59_DESIGN §3): storage, cellular policy and every pack with its state.
/// Step 0 placeholder so `Session.Sheet.soundPacks` presents something; group P owns this file and
/// replaces it with the real screen (pushed from the browser and Settings › Storage, or presented as
/// the `.soundPacks` sheet from the song's tier notice).
struct SoundPacksView: View {
    @Bindable var session: Session

    var body: some View {
        NavigationStack {
            ScrollView {
                LuzEmptyState(symbol: "shippingbox", title: "Light and full versions",
                              detail: "Light versions are built in: they play right away, offline.")
                    .padding(.horizontal, 16).padding(.top, 24)
            }
            .navigationTitle("Sound packs").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { session.sheet = nil } } }
        }
        .tint(.mint)
    }
}
