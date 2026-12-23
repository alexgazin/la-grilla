import Foundation

/// 84 · The tracks the musician locked, while the next song is written.
///
/// "Locked parts stay exactly as they are", in the next song too: its form used to start from nothing, so a locked chords, drums or melody
/// track kept its sound and lost every note. What a locked track plays lies on the song's parts, so the parts stay with it (their order,
/// their bars, their transitions) and the new music is written around it. Where a locked track plays pitches the chords and the key stay too.
struct HeldTracks: Equatable {
    /// The locked tracks with music in them.
    var ids: Set<UUID> = []
    /// One of them plays pitches.
    var pitched = false
    var isEmpty: Bool { ids.isEmpty }

    init() {}
    init(_ project: Project) {
        let held = project.tracks.filter { $0.locked == true && Self.holds($0, in: project) }
        ids = Set(held.map(\.id))
        pitched = held.contains { $0.role != .drums }
    }

    /// Whether the track has something to play; the bass plays from the chords.
    private static func holds(_ track: Track, in project: Project) -> Bool {
        if track.role == .bass { return project.patterns.contains { !$0.chords.isEmpty } }
        return AppMusic.patterns(of: track, in: project).contains(where: AppMusic.plays)
    }

    /// The song with its parts, its locked tracks and, under a pitched one, its chords; everything else is empty.
    func emptied(_ project: Project) -> Project {
        var song = project
        let sings = project.tracks.contains { ids.contains($0.id) && $0.role == .melody }
        for index in song.sections.indices {
            song.sections[index].backing = nil
            if !pitched { song.sections[index].transpose = nil }
            if !sings { song.sections[index].lyrics = nil }
        }
        for index in song.tracks.indices where !ids.contains(song.tracks[index].id) && !(pitched && song.tracks[index].role == .harmony) {
            song.tracks[index].clips = []
            guard song.tracks[index].role != .bass else { continue }
            for section in song.sections {
                let pattern = Pattern(length: section.length)
                song.patterns.append(pattern)
                song.tracks[index].clips.append(Clip(patternID: pattern.id, start: section.start, length: section.length))
            }
        }
        song.removeUnusedPatterns()
        return song
    }

    /// The plan's parts laid over the song's own: a verse for a verse, in order, else the one at the same place.
    func parts(_ parts: [BackingPlan.Part], in project: Project) -> [BackingPlan.Part] {
        guard !parts.isEmpty else { return parts }
        var seen: [StyleHarmony.PartKind: Int] = [:]
        return project.sections.enumerated().map { index, section in
            let kind = StyleHarmony.kind(of: section.name)
            let alike = parts.filter { StyleHarmony.kind(of: $0.name) == kind }
            var part = alike.isEmpty ? parts[index * parts.count / project.sections.count] : alike[seen[kind, default: 0] % alike.count]
            seen[kind, default: 0] += 1
            part.name = section.name; part.bars = section.length / barTicks
            return part
        }
    }

    /// What Claude is told of them, in place of the line about the form.
    func request(_ project: Project) -> String {
        let names = InstrumentTargets.roleNames(project).filter { ids.contains(project.tracks[$0.1].id) }.map(\.0)
        return "Locked, and playing on exactly as now: \(names.joined(separator: ", ")). Write new music around that. "
            + "Keep these parts in this order with these bars (answer with exactly \(project.sections.count) parts):"
    }

    /// The locked tracks as they were: their notes, their sound and faders, and what of the parts' settings and transitions shapes the way
    /// they play. `before` is the song the answer was written over.
    static func restore(_ before: Project, in result: inout Project, form: BackingBrief.Form, changes: inout [ClaudeBacking.Change]) {
        let locked = before.tracks.filter { $0.locked == true }
        guard !locked.isEmpty else { return }
        let held = HeldTracks(before)
        for track in locked {
            guard let index = result.tracks.firstIndex(where: { $0.id == track.id }) else { continue }
            let clips = result.tracks[index].clips
            result.tracks[index] = track
            // Added parts bring a clip to every track, and a track that was locked empty lies on the new form.
            if form == .append || !held.ids.contains(track.id) { result.tracks[index].clips = clips }
            guard held.ids.contains(track.id) else { continue }
            for pattern in AppMusic.patterns(of: track, in: before) {
                if let place = result.patterns.firstIndex(where: { $0.id == pattern.id }) { result.patterns[place] = pattern } else { result.patterns.append(pattern) }
            }
        }
        result.removeUnusedPatterns()
        guard !held.isEmpty else { return }
        let roles = Set(before.tracks.filter { held.ids.contains($0.id) }.map(\.role))
        for index in result.sections.indices {
            guard let old = before.sections.first(where: { $0.id == result.sections[index].id }) else { continue }
            result.sections[index].transition = old.transition
            let feel = before.resolvedFeel(for: old)
            var backing = result.sections[index].backing ?? SectionBacking()
            Self.shape(&backing, like: old.backing ?? SectionBacking(), roles: roles, held: held.ids)
            if roles != [.melody] { backing.feel = feel == (result.feel ?? FeelLevel.none) ? nil : feel }
            result.sections[index].backing = backing.stored
            guard let row = changes.firstIndex(where: { $0.sectionID == old.id }) else { continue }
            changes[row].texture = backing.resolvedTexture; changes[row].energy = backing.resolvedEnergy
            changes[row].bass = backing.bass ?? .held; changes[row].feel = result.resolvedFeel(for: result.sections[index])
            changes[row].strumHand = backing.resolvedTexture == .strum ? backing.strumHand : nil
        }
    }

    /// Where parts are added after the musician's, theirs sound as they did: what the answer brought to the band plays in the new parts only.
    static func restoreParts(of before: Project, in result: inout Project) {
        let known = Set(before.tracks.map(\.id)), added = result.tracks.filter { !known.contains($0.id) }
        for index in result.sections.indices {
            guard let old = before.sections.first(where: { $0.id == result.sections[index].id }) else { continue }
            result.sections[index] = old
            // A bass plays from the chords and has no clips to empty.
            let basses = added.filter { $0.role == .bass }.map(\.id)
            guard !basses.isEmpty else { continue }
            var backing = old.backing ?? SectionBacking()
            backing.restingTracks = (backing.restingTracks ?? []) + basses
            result.sections[index].backing = backing
        }
        for index in result.tracks.indices where !known.contains(result.tracks[index].id) {
            for place in result.tracks[index].clips.indices where result.tracks[index].clips[place].start < before.length {
                let pattern = Pattern(length: result.tracks[index].clips[place].length)
                result.patterns.append(pattern)
                result.tracks[index].clips[place].patternID = pattern.id
                result.tracks[index].clips[place].offset = 0
                result.tracks[index].clips[place].variants = nil
            }
        }
        result.removeUnusedPatterns()
    }

    /// The settings of a part that the held tracks are played by; the others are the new song's.
    private static func shape(_ backing: inout SectionBacking, like old: SectionBacking, roles: Set<TrackRole>, held: Set<UUID>) {
        let resting = (backing.restingTracks ?? []).filter { !held.contains($0) } + (old.restingTracks ?? []).filter(held.contains)
        backing.restingTracks = resting.isEmpty ? nil : resting
        guard !roles.isDisjoint(with: [.harmony, .bass, .drums]) else { return }
        backing.energy = old.energy
        if roles.contains(.harmony) { backing.texture = old.texture; backing.strumHand = old.strumHand; backing.voicing = old.voicing }
        if roles.contains(.bass) { backing.bass = old.bass }
        if roles.contains(.drums) { backing.rhythm = old.rhythm }
        if roles.contains(.harmony) || roles.contains(.bass) { backing.variety = old.variety }
        var players = backing.players ?? SessionPlayers()
        if roles.contains(.harmony) { players.keys = old.players?.keys }
        if roles.contains(.bass) { players.bass = old.players?.bass; players.bassLocksKick = old.players?.bassLocksKick }
        if roles.contains(.drums) {
            players.drums = old.players?.drums; players.fills = old.players?.fills
            players.kitPieces = old.players?.kitPieces; players.ghostNotes = old.players?.ghostNotes
        }
        players.vocalSpace = old.players?.vocalSpace
        let frozen = (old.players?.frozen ?? []).filter { role in
            switch role { case .harmony: roles.contains(.harmony); case .bass: roles.contains(.bass); case .drums: roles.contains(.drums) }
        }
        players.frozen = frozen.isEmpty ? nil : frozen
        backing.players = players == SessionPlayers() ? nil : players
    }
}
