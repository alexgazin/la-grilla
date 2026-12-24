import Foundation

// MARK: - 60 · "Make notes": a session player's part frozen into ordinary notes (architect A7; group R)
//
// The drummer's part is written into the drum track's own patterns over the chosen parts, and the
// drummer goes back to as before there. The bassist's and the accompanist's parts are played from the
// chords, so they become a new note track with the same sound; the part keeps its chords (the bass
// and analysis still read them) and marks the role `frozen`, so the player no longer plays it from the
// chords. One edit for the caller. The frozen notes are the players' output before the drums are
// shaped, the transitions and a part's key shift, so the song sounds the same afterwards (a "stop the
// band" transition no longer silences a note track, as for any melody).

public enum PlayerFreezeError: Error, LocalizedError, Equatable {
    case nothingToPlay, trackLimit
    public var errorDescription: String? {
        let key = switch self {
        case .nothingToPlay: "Nothing for the player yet: add chords or a beat."
        case .trackLimit: "The song already has eight tracks. Delete a track to make notes of this player."
        }
        return NSLocalizedString(key, tableName: "Players", comment: "Make notes")
    }
}

extension SessionPlayers {
    /// The notes the players play, before the drums are shaped, transitions and key shifts: what
    /// `Compiler.notes` hands on after the players' pass, in absolute song ticks.
    public static func playedNotes(_ project: Project, vocalSpans: [Range<Int>]? = nil) -> [CompiledNote] {
        var plain = project
        plain.drumTouch = nil   // 85: played over the frozen notes as well
        for index in plain.sections.indices {
            plain.sections[index].transition = nil
            plain.sections[index].transpose = nil
            if var backing = plain.sections[index].backing { backing.players = nil; plain.sections[index].backing = backing.stored }
        }
        // The chord track and the bass from each part's version; the drums as programmed (the
        // version only shapes drums after the players).
        var flat = plain
        for index in flat.sections.indices {
            if var backing = flat.sections[index].backing { backing.energy = nil; flat.sections[index].backing = backing.stored }
        }
        let roles = project.tracks.map(\.role)
        func isDrum(_ note: CompiledNote) -> Bool { roles.indices.contains(note.track) && roles[note.track] == .drums && note.pad >= 0 }
        let raw = Compiler.notes(plain).filter { !isDrum($0) } + Compiler.notes(flat).filter(isDrum)
        return SessionPlayersEngine.apply(raw, project: project, vocalSpans: vocalSpans ?? AudioTrackEditing.vocalSpans(project))
    }

    /// Freezes one player over some parts. Returns the new note track for the bassist and the
    /// accompanist (nil for the drummer, whose notes go into the drum track).
    @discardableResult
    public static func freeze(_ role: PlayerRole, sectionIDs: [UUID], in project: inout Project, trackName: String? = nil) throws -> UUID? {
        let sections = project.sections.filter { sectionIDs.contains($0.id) }.sorted { $0.start < $1.start }
        guard !sections.isEmpty, let source = project.tracks.firstIndex(where: { $0.role == role.trackRole }) else { throw PlayerFreezeError.nothingToPlay }
        let played = playedNotes(project).filter { $0.track == source && (role == .drums ? $0.pad >= 0 : $0.pad < 0) }
        let ranges = sections.map { $0.start..<($0.start + $0.length) }
        guard played.contains(where: { note in ranges.contains { $0.contains(note.tick) } }) else { throw PlayerFreezeError.nothingToPlay }
        var made: UUID?
        if role == .drums {
            for range in ranges {
                let hits = played.filter { range.contains($0.tick) }
                let index = try SongEditor.isolate(&project, track: source, range: range)
                project.patterns[index].drums = hits.map { DrumEvent(tick: $0.tick - range.lowerBound, pad: $0.pad, velocity: $0.velocity) }
                project.patterns[index].drumTakes = nil
                guard project.patterns[index].drums.count <= 8192 else { throw MusicError.tooDense }
            }
        } else {
            guard project.tracks.count < 8 else { throw PlayerFreezeError.trackLimit }
            let original = project.tracks[source]
            let name = trackName ?? (role == .bass ? "Bass · notes" : "Keys · notes")
            try project.addMelody(name: String(name.prefix(60)))
            var track = project.tracks[project.tracks.count - 1]
            track.studioSound = original.studioSound
            track.instrumentSample = original.instrumentSample
            track.synth = original.synth ?? (original.studioSound == nil && original.instrumentSample == nil
                ? SynthPatch.presets.first { $0.name == (role == .bass ? "Synth bass" : "Warm pad") }?.patch : nil)
            track.gain = original.gain; track.pan = original.pan; track.glide = original.glide; track.equalizer = original.equalizer
            for clip in track.clips {
                guard let patternIndex = project.patterns.firstIndex(where: { $0.id == clip.patternID }) else { continue }
                let local = played.filter { note in note.tick >= clip.start && note.tick < clip.start + clip.length && ranges.contains { range in range.contains(note.tick) } }
                    .map { note in NoteEvent(tick: note.tick - clip.start, duration: max(1, min(note.duration, clip.start + clip.length - note.tick)), pitch: note.pitch, velocity: note.velocity) }
                guard local.count <= 4096 else { throw MusicError.tooDense }
                project.patterns[patternIndex].notes = local.sorted { ($0.tick, $0.pitch) < ($1.tick, $1.pitch) }
            }
            project.tracks[project.tracks.count - 1] = track
            made = track.id
        }
        try update(sections.map(\.id), in: &project) { players in
            switch role {
            case .drums:
                players.drums = players.roomStrength(.drums) == nil ? nil : PlayerAxes(room: false)
                if players.fills?.amount != FillAmount.none { players.fills = nil }
                players.kitPieces = nil; players.ghostNotes = nil
            case .bass:
                players.bass = nil; players.bassLocksKick = nil
                players.frozen = Array(Set((players.frozen ?? []) + [.bass])).sorted { $0.rawValue < $1.rawValue }
            case .harmony:
                players.keys = nil
                players.frozen = Array(Set((players.frozen ?? []) + [.harmony])).sorted { $0.rawValue < $1.rawValue }
            }
        }
        return made
    }
}
