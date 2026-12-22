import Foundation

/// 80 · Indian music stands on a drone. When the words ask for a tabla, a raga or a sitar, a recorded tanpura (one recording per
/// key, so its strings are never stretched) hums the song's tonic quietly under every part that was written. It counts as a
/// bed: a "chords and beat only" song keeps it, and no generator takes it for a melody.
enum TanpuraDrone {
    static let sound = "tanpura"
    static let trackName = "Tanpura"

    /// Adds the drone when the words ask for it and a track is free. `sections`: the parts that were written.
    @discardableResult
    static func perform(_ project: inout Project, words: String, sections: Set<UUID>) -> Bool {
        guard BeatPreset.asksForTabla(words), InstrumentCatalog.entry(sound) != nil, project.tracks.count < 8,
              !project.tracks.contains(where: { $0.studioSound == sound }),
              !InstrumentRequest.namesOnly(words) || words.lowercased().contains("tanpura") || words.lowercased().contains("танпур") else { return false }
        var track = Track(role: .melody)
        track.name = trackName
        track.studioSound = sound
        track.gain = -14
        project.tracks.append(track)
        let index = project.tracks.count - 1
        // The recording in the app is seven and a half seconds long: it is plucked again on a bar line before it ends.
        let bars = max(1, Int((7 * project.bpm / 240).rounded(.down)))
        for section in project.sections where sections.contains(section.id) && project.patterns.count < 126 {
            let step = bars * barTicks
            let notes = stride(from: 0, to: section.length, by: step).map { tick in
                NoteEvent(tick: tick, duration: min(step, section.length - tick), pitch: 48 + project.keyRoot, velocity: 70)
            }
            BeatMachine.place(Pattern(length: section.length, notes: notes), on: index, section: section, in: &project)
        }
        if project.tracks[index].clips.isEmpty { project.tracks.remove(at: index); return false }
        return true
    }
}
