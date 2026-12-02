import SwiftUI
import MusicDomain

/// 61 · Importing a song for stems (BUILD61_DESIGN §1.1, §1.3; group T owns this file).
extension Session {
    /// An audio or video file from Files, "Open in…" or the Share sheet (`LaGrillaApp.onOpenURL`): it waits in
    /// `pendingSongFile` and "Any song" opens on the "What should La Grilla do with “song.mp3”?" dialog. The open song
    /// is never touched. Step 0: it opens "Any song"; group T reads the file.
    func openSongFile(_ url: URL) async {
        pendingSongFile = url
        sheet = .stems
    }
}
