import SwiftUI
import MusicDomain

/// 61 · Plug-in banners in the studio (BUILD61_DESIGN §3.6, §3.8; group U owns this file, which grows into the
/// plug-in screen 2.0): "“Model D” (Moog) isn't installed…", "stopped responding" [Restart], "can't keep up".
///
/// Step 0: empty (no song has a plug-in instrument yet).
struct PluginNotices: View {
    let session: Session

    var body: some View { EmptyView() }
}
