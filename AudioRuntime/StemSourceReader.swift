import Foundation
import UniformTypeIdentifiers

/// 61 · What "Any song" can open (BUILD61_ARCHITECT §A1.1; group T owns this file, which grows into the source reader:
/// AVAudioFile and AudioExtraction to 44.1 kHz float chunks).
enum SongImport {
    /// An audio or video file (Info.plist declares `public.audio` and `public.movie` as Alternate, so La Grilla appears
    /// in Share and "Open in…"). A La Grilla project (`.grillapack`) is not a song file, and a Standard MIDI File stays
    /// the 54 import (it conforms to `public.audio` but holds notes, not sound).
    static func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, !url.pathExtension.isEmpty, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        if type.conforms(to: .midi) || ["mid", "midi", "smf"].contains(url.pathExtension.lowercased()) { return false }
        return type.conforms(to: .audio) || type.conforms(to: .movie)
    }
}
