import Foundation

// MARK: - 59 · General MIDI program changes in MIDI export (architect A1)
//
// A track with a catalog `studioSound` starts with a program change from `gmProgram` (a recorded
// kit: its GM2/GS drum-kit program on the drum channel), so a DAW opens the song on the right
// instrument. Tracks without one get nothing, so classic MIDI files stay byte-identical. Group C
// owns this file.

enum MIDIProgramExport {
    /// One program change at the start of the range for every track playing a catalog instrument
    /// with a program, on the track's channel and on any MPE member channel its notes use.
    static func events(_ project: Project, notes: [CompiledNote], range: Range<Int>) -> [MIDIExtraEvent] {
        _ = range
        let programs = project.tracks.indices.compactMap { index -> (Int, Int)? in program(for: project.tracks[index]).map { (index, $0) } }
        guard !programs.isEmpty else { return [] }
        let members = MIDIExtras.noteChannels(project, notes: notes)
        var events: [MIDIExtraEvent] = []
        for (track, value) in programs {
            let own = channel(of: track, in: project)
            var channels: [Int?] = [nil]
            let used = Set(members.compactMap { index, channel in notes.indices.contains(index) && notes[index].track == track ? channel : nil })
            channels += used.filter { $0 != own }.sorted().map(Optional.some)
            // Priority 0: after the track name, before controls, lyrics and notes at the first tick.
            events += channels.map { MIDIExtraEvent(tick: 0, track: track, priority: 0, status: 0xC0, data: [UInt8(value)], channel: $0) }
        }
        return events
    }

    /// The program a track's instrument asks for: its General MIDI program (0…127), or for a
    /// recorded kit without one the GS drum kit its tags name (brushes 40, jazz 32, rock 16,
    /// orchestral 48). Nil for a classic track, an unknown id or an instrument without a program.
    static func program(for track: Track) -> Int? {
        guard let entry = InstrumentCatalog.entry(track.studioSound), entry.fits(track.role) else { return nil }
        if let program = entry.gmProgram { return (0...127).contains(program) ? program : nil }
        guard entry.family == .drumKit else { return nil }
        let words = Set(entry.tags.map { $0.lowercased() })
        if words.contains("brushes") { return 40 }
        if words.contains("jazz") { return 32 }
        if words.contains("rock") { return 16 }
        if words.contains("orchestra") || words.contains("orchestral") { return 48 }
        return nil
    }

    /// The channel `MIDIExporter.sequence` gives a track: drums 9, bass 1, chords 0, melodies 2, 3…
    static func channel(of track: Int, in project: Project) -> Int {
        switch project.tracks[track].role {
        case .drums: 9
        case .bass: 1
        case .harmony: 0
        case .melody: 2 + project.tracks[..<track].filter { $0.role == .melody }.count
        }
    }
}
