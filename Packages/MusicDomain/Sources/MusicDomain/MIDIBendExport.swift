import Foundation

// MARK: - 59 · Pitch bends in MIDI export (architect B2)
//
// Monophonic tracks with expression get channel pitch bend (RPN 0 range ±12 semitones);
// polyphonic tracks with expression get MPE: each note on its own member channel
// (`noteChannels`). Notes without expression produce nothing, so classic MIDI files stay
// byte-identical. Group F owns this file.

enum MIDIBendExport {
    /// Step 0: none.
    static func events(_ project: Project, notes: [CompiledNote], range: Range<Int>) -> [MIDIExtraEvent] {
        _ = (project, notes, range)
        return []
    }

    /// MPE member channels by note index (into `notes`). Step 0: every note on its track's channel.
    static func noteChannels(_ project: Project, notes: [CompiledNote]) -> [Int: Int] {
        _ = (project, notes)
        return [:]
    }
}
