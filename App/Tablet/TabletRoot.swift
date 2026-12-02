import SwiftUI
import MusicDomain

/// 61 · The root of the studio (BUILD61_ARCHITECT §A4.1; group I owns `App/Tablet/**`). `StudioView.body` wraps its
/// view tree in this once: on an iPad window from 700 pt (`TabletLayout.decide`) group I shows `TabletStudioView`;
/// every iPhone (Pro Max in landscape included) and every narrower iPad window renders `phone`, today's tree,
/// unchanged.
///
/// Step 0: always `phone`.
struct TabletRoot<Phone: View>: View {
    let session: Session
    @ViewBuilder let phone: () -> Phone

    var body: some View { phone() }
}
