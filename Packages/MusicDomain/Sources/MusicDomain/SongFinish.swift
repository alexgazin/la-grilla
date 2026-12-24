import Foundation

// MARK: - 84 · What a whole generated song gets once its parts are written

/// The figure variants of its parts, one swing for the whole band, and an end.
enum SongFinish {
    /// Every part says which variant of its figures it plays (`BackingVariety`) and with which hand (`BackingManner`).
    static func mark(_ project: inout Project, words: String, variation: Int, sections: [UUID]) throws {
        guard !sections.isEmpty else { return }
        let genre = RulesBackingComposer.genre(for: words) ?? StyleBand.fallbackGenre(for: words)
        let manner = BackingManner.of(words, family: StyleForms.family(words, project: project, genre: genre), genre: genre)
        let names = Dictionary(project.sections.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for id in sections {
            try BackingEditor.update([id], in: &project) {
                $0.variety = BackingVariety.value(words: words, variation: variation, part: names[id] ?? "")
                $0.manner = manner
            }
        }
    }

    // MARK: Swing

    /// Where the drums put the middle of the beat when they play in triplets, nil when they play straight or too little to tell.
    static func swing(of project: Project) -> Double? {
        guard let drums = project.tracks.first(where: { $0.role == .drums && !$0.mute }) else { return nil }
        let used = Set(drums.clips.filter { $0.muted != true }.map(\.patternID))
        let places = project.patterns.filter { used.contains($0.id) }.flatMap(\.drums).filter { [1, 2, 3, 10, 11, 14].contains($0.pad) }
            .map { Double($0.tick % ppq) / Double(ppq) }.filter { $0 > 0.42 && $0 < 0.72 }
        let late = places.filter { $0 > 0.58 }.sorted()
        guard places.count >= 8, Double(late.count) > 0.5 * Double(places.count) else { return nil }
        return min(0.67, max(0.6, late[late.count / 2]))
    }

    /// A band whose drummer plays triplets plays them with him: its chords and bass (`SectionBacking.swing`) and the lines written for it. A
    /// style that swings does so without drums as well. Recorded guitar phrases keep their own time.
    static func swing(_ project: inout Project, words: String, sections: Set<UUID>, before: Project) {
        let wish = PhraseDemand.swings(words, styles: SoftBeats.isJazz(words) || RulesBackingComposer.genre(for: words) == .jazz ? ["jazz"] : [])
        let hasDrums = project.tracks.contains { track in track.role == .drums && track.clips.contains { clip in project.patterns.first { $0.id == clip.patternID }?.drums.isEmpty == false } }
        guard wish != false, let ratio = swing(of: project) ?? (wish == true && !hasDrums ? 0.64 : nil) else { return }
        for index in project.sections.indices where sections.contains(project.sections[index].id) {
            var backing = project.sections[index].backing ?? SectionBacking()
            backing.swing = ratio
            project.sections[index].backing = backing
        }
        let old = Set(before.patterns.map(\.id)), whole = project.sections.allSatisfy { sections.contains($0.id) }
        guard whole else { return }
        let lines = Set(project.tracks.filter { $0.role == .melody && $0.locked != true && $0.name != GuitarPhrases.trackName }.flatMap(\.clips).map(\.patternID)).subtracting(old)
        for index in project.patterns.indices where lines.contains(project.patterns[index].id) {
            project.patterns[index].notes = project.patterns[index].notes?.map { note in
                var moved = note
                moved.tick = BackingRender.swung(note.tick, ratio: ratio)
                moved.duration = max(1, BackingRender.swung(note.tick + note.duration, ratio: ratio) - moved.tick)
                return moved
            }
        }
    }

    /// Two strokes of one drum in the same instant are one: a fill over a beat, or two pads that a kit plays with one sound.
    static func mergeStrokes(_ project: inout Project, before: Project) {
        let old = Set(before.patterns.map(\.id)), near = Int(0.016 * project.bpm / 60 * Double(ppq))
        for index in project.patterns.indices where !project.patterns[index].drums.isEmpty && !old.contains(project.patterns[index].id) {
            var result: [DrumEvent] = [], last: [Int: Int] = [:]
            for hit in project.patterns[index].drums.sorted(by: { $0.tick == $1.tick ? $0.pad < $1.pad : $0.tick < $1.tick }) {
                if let place = last[hit.pad], hit.tick - result[place].tick < near {
                    if hit.velocity > result[place].velocity { result[place] = hit }
                    continue
                }
                last[hit.pad] = result.count
                result.append(hit)
            }
            project.patterns[index].drums = result
        }
    }

    // MARK: The end

    /// The song ends: in its last bar the chords and the bass hold (`SectionBacking.closes`), the lines hold their first note, and the drums
    /// play one stroke. It ended on a fill, a pickup and a walking bass into nothing. `kept`: lines somebody wrote note for note.
    static func close(_ project: inout Project, before: Project, kept: Set<UUID>) {
        guard let last = project.sections.last, last.length >= 2 * barTicks, last.transition == nil else { return }
        var backing = last.backing ?? SectionBacking()
        backing.closes = true
        project.sections[project.sections.count - 1].backing = backing
        let old = Set(before.patterns.map(\.id)), bar = last.length - barTicks
        for index in project.tracks.indices where project.tracks[index].locked != true && [.drums, .melody].contains(project.tracks[index].role) && !Texture.isBed(project.tracks[index]) {
            guard let clip = project.tracks[index].clips.first(where: { $0.start == last.start && $0.length == last.length && $0.muted != true }),
                  !old.contains(clip.patternID), !kept.contains(clip.patternID) else { continue }
            var pattern = Arrangement.materialize(project, track: project.tracks[index], section: last)
            let template = project.patterns.first { $0.id == clip.patternID }?.template
            if project.tracks[index].role == .drums {
                let ending = pattern.drums.filter { $0.tick >= bar - 60 }
                guard !ending.isEmpty, !BackingEditor.hasHandMadeDrums(project, sectionID: last.id) else { continue }
                pattern.drums.removeAll { $0.tick >= bar - 60 }
                pattern.drums += stroke(ending, all: pattern.drums, kit: project.tracks[index].studioSound).map { var hit = $0; hit.tick = max(bar, hit.tick); return hit }
            } else if project.tracks[index].name == GuitarPhrases.trackName {
                // The guitar that plays the chords strums each one of the bar once, on its beat.
                let notes = (pattern.notes ?? []).filter { $0.tick >= bar - 60 }.sorted { $0.tick < $1.tick }
                var held: [NoteEvent] = []
                for event in Arrangement.harmony(project, section: last) where event.tick + event.duration > bar {
                    let start = max(bar, event.tick), end = event.tick + event.duration, own = notes.filter { $0.tick >= start - 60 && $0.tick < end - 60 }
                    guard let first = own.first else { continue }
                    held += own.filter { $0.tick - first.tick < 120 }.map { note in
                        var long = note
                        long.tick = start + min(119, note.tick - first.tick); long.duration = max(1, end - long.tick)
                        return long
                    }
                }
                guard !held.isEmpty else { continue }
                pattern.notes = (pattern.notes ?? []).filter { $0.tick < bar - 60 } + held
            } else {
                let notes = (pattern.notes ?? []).filter { $0.tick >= bar }.sorted { $0.tick < $1.tick }
                guard let first = notes.first else { continue }
                // What starts with the bar rings to its end; a line that comes in later leaves the bar to the others.
                let held = first.tick < bar + ppq / 2 ? notes.filter { $0.tick - first.tick < 120 }.map { note -> NoteEvent in
                    var long = note; long.duration = max(1, last.length - note.tick); return long
                } : []
                pattern.notes = (pattern.notes ?? []).filter { $0.tick < bar } + held
            }
            pattern.template = template
            BeatMachine.place(pattern, on: index, section: last, in: &project)
        }
        project.removeUnusedPatterns()
    }

    /// The last stroke: what the drums play on the one, their low drum with it, and on a drum kit that has used its crash the crash.
    private static func stroke(_ ending: [DrumEvent], all: [DrumEvent], kit: String?) -> [DrumEvent] {
        let bar = (ending.map(\.tick).max() ?? 0) / barTicks * barTicks
        var hits = ending.filter { $0.tick < bar + 100 && $0.pad != 2 && $0.pad != 14 && $0.velocity >= 40 }
        func add(_ pad: Int) {
            let played = all.filter { $0.pad == pad }.map(\.velocity).sorted()
            guard !played.isEmpty, !hits.contains(where: { $0.pad == pad }) else { return }
            hits.append(DrumEvent(tick: bar, pad: pad, velocity: played[played.count * 3 / 4]))
        }
        add(0)
        let wish = kit.map(RecordedKits.Wish.kit)
        if RecordedKits.isMachine(wish) || RecordedKits.isPlayedWithSticks(wish) { add(9) }
        if hits.isEmpty, let loudest = ending.max(by: { $0.velocity < $1.velocity }) { hits = [DrumEvent(tick: bar, pad: loudest.pad, velocity: loudest.velocity)] }
        return hits
    }
}
