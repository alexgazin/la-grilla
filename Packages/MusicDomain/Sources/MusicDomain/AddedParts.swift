import Foundation

/// 84 · "Add parts after mine": the musician's parts sound as they did, whatever is asked for in the new ones.
///
/// A track has one sound, one fader and one set of switches for the whole song, so "a chorus with a Rhodes", "only bass and drums" or "no hi-hats"
/// for the new parts changed the parts that were there as well. Their tracks stay what they were now: another instrument plays the new parts on a
/// track of its own, and what the words leave out rests there.
enum AddedParts {
    /// `before`: the song the parts were added to. `refused`: the tracks whose instrument the words leave out of the new ones. `instruments` and
    /// `upgrades` follow an instrument to its new track.
    static func restore(_ before: Project, in result: inout Project, without refused: Set<UUID>, instruments: inout [ClaudeBacking.InstrumentChange],
                        upgrades: inout [PackUpgrade], repairs: inout [String]) {
        // What every track plays, with the sounds the new parts were written for.
        let played = Compiler.written(result), heard = Set(Compiler.written(before).map(\.track))
        leaveAlone(before, in: &result)
        let old = Set(before.sections.map(\.id)), parts = result.sections.filter { !old.contains($0.id) }
        for (place, track) in before.tracks.enumerated() where track.locked != true && heard.contains(place) {
            guard let index = result.tracks.firstIndex(where: { $0.id == track.id }) else { continue }
            let asked = result.tracks[index], notes = played.filter { $0.track == index && $0.tick >= before.length }
            var mine = track
            mine.clips = asked.clips
            // A band muted under drums alone plays again, in the new parts (`AppMusic.wake`).
            if track.mute, !asked.mute { mine.mute = false }
            result.tracks[index] = mine
            let changed = AppMusic.sound(asked) != AppMusic.sound(mine)
            var line: UUID?
            if track.role == .drums {
                let beats = Set(mine.clips.map(\.patternID)).subtracting(before.patterns.map(\.id))
                let silent = Set(asked.mutedPads ?? []).subtracting(track.mutedPads ?? [])
                for beat in result.patterns.indices where beats.contains(result.patterns[beat].id) { result.patterns[beat].drums.removeAll { silent.contains($0.pad) } }
                guard changed else { continue }
                RecordedKits.fit(&result, patterns: beats)
                if !notes.isEmpty { repairs.append(NSLocalizedString("A song has one drum kit: yours stays, and the new parts play on it too.", comment: "AI repair")) }
            } else if (asked.mute && !track.mute) || (!changed && refused.contains(track.id)) {
                rest([track.id], in: parts, of: &result)
                repairs.removeAll { $0 == NSLocalizedString("The chords are written but muted, as you asked; turn them on in the mixer.", comment: "AI repair") }
            } else if changed, track.role == .melody || !notes.isEmpty {
                line = move(notes, of: index, to: asked, parts: parts, in: &result)
                if line == nil { repairs.append(String(format: NSLocalizedString("The song has no room for another track, so %@ is not played.", comment: "AI repair"), title(asked))) }
            }
            guard changed else { continue }
            for row in instruments.indices where instruments[row].trackID == track.id { instruments[row].trackID = line ?? track.id }
            for row in upgrades.indices where upgrades[row].trackID == track.id { upgrades[row].trackID = line ?? track.id }
            if line == nil { instruments.removeAll { $0.trackID == track.id }; upgrades.removeAll { $0.trackID == track.id } }
        }
        HeldTracks.keepVoicing(of: before, in: &result) { $0.locked != true }
        result.removeUnusedPatterns()
    }

    /// The parts that were there with their own settings, and none of the tracks that came with the new ones in them.
    private static func leaveAlone(_ before: Project, in result: inout Project) {
        let known = Set(before.tracks.map(\.id)), added = result.tracks.filter { !known.contains($0.id) }
        // A bass plays from the chords and has no clips to empty.
        let basses = added.filter { $0.role == .bass }.map(\.id)
        // Nor does a band play there that was muted under drums alone (`AppMusic.wake`).
        let woken = result.tracks.filter { track in !track.mute && before.tracks.contains { $0.id == track.id && $0.mute } }.map(\.id)
        for index in result.sections.indices {
            guard let old = before.sections.first(where: { $0.id == result.sections[index].id }) else { continue }
            result.sections[index] = old
            if !(basses + woken).isEmpty { rest(basses + woken, in: [old], of: &result) }
        }
        for index in result.tracks.indices where !known.contains(result.tracks[index].id) {
            for place in result.tracks[index].clips.indices where result.tracks[index].clips[place].start < before.length { empty(place, of: index, in: &result) }
        }
    }

    /// Another instrument (the sound of `asked`) for the new parts, on a track of its own: the clips of a lead, else the notes the chords or the
    /// bass play there. A lead nobody wrote notes for gets a calm line. Nil when the song has no room for a track.
    private static func move(_ notes: [CompiledNote], of index: Int, to asked: Track, parts: [Section], in result: inout Project) -> UUID? {
        guard result.tracks.count < masterBus, let start = parts.map(\.start).min() else { return nil }
        let mine = result.tracks[index], number = result.tracks.count
        var line = asked
        line.id = UUID(); line.role = .melody; line.clips = []; line.solo = false; line.mute = false; line.automation = nil
        line.instrumentPlugin = nil; line.pluginFreeze = nil; line.guideVoice = nil; line.glide = nil
        switch mine.role {
        case .harmony: line.name = String(format: NSLocalizedString("Chords · %@", comment: "Track name"), title(asked))
        case .bass: line.name = String(format: NSLocalizedString("Bass · %@", comment: "Track name"), title(asked))
        default: line.name = String(format: NSLocalizedString("Melody %d", comment: "New track"), result.tracks.filter { $0.role == .melody }.count + 1)
        }
        result.tracks.append(line)
        guard mine.role == .melody else {
            for part in parts {
                let events = PartInstruments.events(notes, in: part)
                if !events.isEmpty { BeatMachine.place(Pattern(length: part.length, notes: events), on: number, section: part, in: &result) }
            }
            rest([mine.id], in: parts, of: &result)
            return line.id
        }
        for place in mine.clips.indices where mine.clips[place].start >= start {
            var clip = mine.clips[place]
            clip.id = UUID()
            result.tracks[number].clips.append(clip)
            empty(place, of: index, in: &result)
        }
        rest([line.id], in: parts.filter { ($0.backing?.restingTracks ?? []).contains(mine.id) }, of: &result)
        MelodyWriting.fillSilent(number, only: (start / barTicks)...(result.length / barTicks - 1), in: &result)
        return line.id
    }

    private static func title(_ track: Track) -> String {
        if let entry = InstrumentCatalog.entry(track.studioSound) { return entry.localizedTitle }
        return SynthPatch.presets.first { $0.patch == track.synth }.map { NSLocalizedString($0.name, comment: "Synth") } ?? track.displayName
    }

    private static func rest(_ tracks: [UUID], in parts: [Section], of project: inout Project) {
        for index in project.sections.indices where parts.contains(where: { $0.id == project.sections[index].id }) {
            var backing = project.sections[index].backing ?? SectionBacking()
            let resting = backing.restingTracks ?? []
            backing.restingTracks = resting + tracks.filter { !resting.contains($0) }
            project.sections[index].backing = backing.stored
        }
    }

    private static func empty(_ place: Int, of track: Int, in project: inout Project) {
        let pattern = Pattern(length: project.tracks[track].clips[place].length)
        project.patterns.append(pattern)
        project.tracks[track].clips[place].patternID = pattern.id
        project.tracks[track].clips[place].offset = 0
        project.tracks[track].clips[place].variants = nil
    }
}
