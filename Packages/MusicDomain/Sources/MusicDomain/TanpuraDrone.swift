import Foundation

/// 80 · Indian music stands on a drone. When the words ask for a tabla, a raga or a sitar, a recorded tanpura (one recording per
/// key, so its strings are never stretched) hums the song's tonic quietly under every part that was written. It counts as a
/// bed: a "chords and beat only" song keeps it, and no generator takes it for a melody.
enum TanpuraDrone {
    static let sound = "tanpura"
    static let trackName = "Tanpura"

    /// Whether the words name the drone itself ("with a tanpura", «на дроне»), or (`refused`) leave it out.
    static func isNamed(_ words: String, by stems: [String] = names + ["drone", "дрон"], refused: Bool = false) -> Bool {
        let list = InstrumentRequest.words(words)
        return list.indices.contains { index in
            stems.contains { list[index].hasPrefix($0) } && InstrumentRequest.negated(list, at: index) == refused && !OwnInstrument.plays(list, at: index, length: 1)
        }
    }
    /// 84: «танпура и флейта» is no Indian music by its other words, and played without a tanpura.
    private static let names = ["tanpur", "танпур", "тампур"]

    /// Adds the drone when the words ask for it and a track is free. `sections`: the parts that were written.
    @discardableResult
    static func perform(_ project: inout Project, words: String, sections: Set<UUID>) -> Bool {
        NamedTextures.perform(&project, words: words, sections: sections)
        guard BeatPreset.asksForTabla(words) || isNamed(words, by: names), InstrumentCatalog.entry(sound) != nil, project.tracks.count < 8,
              !project.tracks.contains(where: { $0.studioSound == sound }),
              isNamed(words) || (!isNamed(words, refused: true) && BackgroundWish(words).refused != BackgroundWish.all) else { return false }
        var track = Track(role: .melody)
        track.name = trackName
        track.studioSound = sound
        track.gain = -14
        project.tracks.append(track)
        let index = project.tracks.count - 1
        hum(on: index, sections: sections, in: &project)
        if project.tracks[index].clips.isEmpty { project.tracks.remove(at: index); return false }
        return true
    }

    /// 84: a part added to a solo that has a drone has it too (`AppMusic.soloGoesOn`).
    static func goOn(_ project: inout Project, sections: Set<UUID>) {
        guard let index = project.tracks.firstIndex(where: { $0.studioSound == sound }), !project.tracks[index].mute, project.tracks[index].locked != true else { return }
        hum(on: index, sections: sections, in: &project)
    }

    private static func hum(on index: Int, sections: Set<UUID>, in project: inout Project) {
        // The recording in the app is seven and a half seconds long: it is plucked again on a bar line before it ends.
        let bars = max(1, Int((7 * project.bpm / 240).rounded(.down)))
        for section in project.sections where sections.contains(section.id) && project.patterns.count < 126 {
            let step = bars * barTicks
            let notes = stride(from: 0, to: section.length, by: step).map { tick in
                NoteEvent(tick: tick, duration: min(step, section.length - tick), pitch: 48 + project.keyRoot, velocity: 70)
            }
            BeatMachine.place(Pattern(length: section.length, notes: notes), on: index, section: section, in: &project)
        }
    }
}
