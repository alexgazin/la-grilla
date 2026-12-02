import Foundation

// MARK: - 59 · General MIDI program changes in MIDI export (architect A1)
//
// A track with a catalog `studioSound` starts with a program change from `gmProgram` (a recorded
// kit: GM bank 128 + its program), so a DAW opens the song on the right instrument. Tracks without
// one get nothing, so classic MIDI files stay byte-identical. Group C owns this file.

enum MIDIProgramExport {
    /// Step 0: none.
    static func events(_ project: Project, notes: [CompiledNote], range: Range<Int>) -> [MIDIExtraEvent] {
        _ = (project, notes, range)
        return []
    }
}
