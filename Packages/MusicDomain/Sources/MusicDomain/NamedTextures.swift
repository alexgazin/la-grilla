import Foundation

/// 84 · The library's sounds that carry neither chords nor a tune: a tanpura is a whole drone in one key; a gong, a bell tree, an ocean drum and sleigh
/// bells are struck. A request that named one had its melody or its chords on it, or nothing at all. They sound on a quiet track of their own under the
/// band and take nobody's place.
enum NamedTextures {
    /// How often each is struck, in bars, from the first bar of a part on.
    private static let struck: [String: Double] = [
        "tex-gong": 8, "tex-bell-tree": 8, "tex-glock-gliss": 8, "tex-flexatone": 8, "tex-bowed-cymbal": 4, "tex-nepalese-bells": 4, "tex-ocean-drum": 2, "tex-sleigh-bells": 0.25,
    ]

    static func isStruck(_ id: String) -> Bool { struck[id] != nil }
    /// Whether it has a track of its own, whatever else the words name.
    static func isBeside(_ id: String) -> Bool { id == TanpuraDrone.sound || isStruck(id) }

    // MARK: Nature

    static let natureNotes = ["No recordings of nature in the library — the ocean drum plays", "No recordings of birds, wind or fire in the library — the song plays without them",
                              "No vinyl crackle or tape noise in the library — the song plays without it"]
    /// 84 · "Handpan and rain sounds", «пианино и шум моря», "the sound of ocean waves": the library has no recordings of nature. The ocean drum is struck for the
    /// sea, the rain and the rivers; birds, wind and fire have nothing near them. How many words name them; nil for a theme ("about the sound of rain") and a likeness.
    static func nature(_ words: [String], at index: Int) -> (length: Int, isWater: Bool)? {
        func word(_ at: Int) -> String { words.indices.contains(at) ? words[at] : "" }
        func isSound(_ word: String) -> Bool { ["sound", "sounds", "noise", "noises", "recordings", "шум", "шума", "шумом", "шумы", "звук", "звуки", "звуков", "звуками", "звуком", "пение", "пением", "треск", "треском"].contains(word) }
        func water(_ word: String) -> Bool? {
            if ["ocean", "sea", "waves", "rain", "river", "stream", "nature", "волн", "волны"].contains(word) || ["природ", "океан", "моря", "морск", "прибой", "прибоя", "дожд", "реки", "ручь"].contains(where: { word.hasPrefix($0) }) { return true }
            return ["bird", "birds", "forest", "wind", "campfire", "fireplace", "cricket", "crickets", "thunder"].contains(word) || ["птиц", "леса", "ветр", "костр", "огня", "грозы", "сверчк"].contains { word.hasPrefix($0) } ? false : nil
        }
        // "About the sound of rain", "calm as ocean waves"; "I'd like rain sounds" asks for them.
        func isOther(_ at: Int) -> Bool {
            NamedMusic.aboutWords.contains(word(at)) || ["как", "словно", "будто"].contains(word(at)) || word(at).hasPrefix("похож") || (word(at) == "as" && word(at - 1) != "well") || (word(at) == "like" && !["i", "i'd", "we", "we'd", "would"].contains(word(at - 1)))
        }
        guard !isOther(index - 1), !isOther(index - 2) else { return nil }
        if ["birdsong", "birdsongs"].contains(words[index]) { return (1, false) }
        // "Rain sounds", "ocean waves sounds"; "with ocean waves".
        if let isWater = water(words[index]) {
            let last = water(word(index + 1)) == nil ? index + 1 : index + 2
            return isSound(word(last)) ? (last + 1 - index, isWater) : last == index + 2 && isWater && ["with", "plus", "с", "со"].contains(word(index - 1)) ? (2, true) : nil
        }
        guard isSound(words[index]) else { return nil }
        // "The sound of the rain", «звуки природы»; "the sound of an ocean drum" is a drum.
        var at = index + 1
        while at < index + 4, ["of", "the", "a", "an"].contains(word(at)) { at += 1 }
        guard let isWater = water(word(at)), at > index + 1 || word(at).unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }), InstrumentWords.match(word(at), next: word(at + 1)) == nil else { return nil }
        while water(word(at + 1)) != nil { at += 1 }
        return (at + 1 - index, isWater)
    }

    /// 84 · "Vinyl crackle", "tape hiss", «треск винила», «виниловый шум»: how many words name what the library has not.
    static func crackle(_ words: [String], at index: Int) -> Int? {
        func starts(_ at: Int, _ stems: [String]) -> Bool { words.indices.contains(at) && stems.contains { words[at].hasPrefix($0) } }
        let media = ["vinyl", "tape", "винил", "пластин", "пленк", "пленочн", "кассет"], noise = ["crackl", "hiss", "noise", "треск", "потреск", "шипен", "шум"]
        if starts(index, media) { return [1, 2].first { starts(index + $0, noise) }.map { $0 + 1 } }
        return starts(index, noise) ? [1, 2, 3].first { starts(index + $0, media) }.map { $0 + 1 } : nil
    }

    // MARK: Playing

    /// What it plays in `length` ticks from a part's first bar; nil for an instrument that plays notes.
    static func notes(_ id: String?, length: Int, in project: Project) -> [NoteEvent]? {
        guard let id, isBeside(id), let range = InstrumentCatalog.entry(id)?.range else { return nil }
        // The tanpura's recording in the app is seven and a half seconds long: it is plucked again on a bar line before it ends. The takes of the others lie
        // two semitones apart.
        let isDrone = id == TanpuraDrone.sound, step = isDrone ? max(1, Int((7 * project.bpm / 240).rounded(.down))) * barTicks : Int((struck[id] ?? 8) * Double(barTicks))
        let pitches = isDrone ? [48 + project.keyRoot] : Array(stride(from: range.lowerBound + 2, through: range.upperBound - 2, by: 2))
        return stride(from: 0, to: length, by: step).enumerated().map { place, tick in
            NoteEvent(tick: tick, duration: min(step, length - tick), pitch: pitches[place % pitches.count], velocity: isDrone ? 70 : place.isMultiple(of: 2) ? 84 : 68)
        }
    }

    /// The struck ones the words want play in the parts that were written, on a track of their own; a tune an answer wrote on one gives way. A band's
    /// tanpura is `TanpuraDrone`'s.
    static func perform(_ project: inout Project, words: String, sections: Set<UUID>) {
        var played: Set<String> = []
        for reading in InstrumentRequest.readings(InstrumentRequest.words(words)) where !reading.negated && !reading.own && isBeside(reading.entry.id) && played.insert(reading.entry.id).inserted {
            let sound = reading.entry.id
            // "Only a tanpura", "solo tabla with a tanpura": it had the chords, three whole drones at once and half of them outside its recording.
            if let chords = project.tracks.firstIndex(where: { $0.studioSound == sound && $0.role == .harmony && $0.locked != true }), project.tracks.count < 8 {
                project.tracks[chords].studioSound = "piano-v2"
                project.tracks[chords].mute = true
                add(reading.entry, to: &project)
            } else if isStruck(sound), project.tracks.count < 8, !project.tracks.contains(where: { $0.studioSound == sound }) { add(reading.entry, to: &project) }
            guard let index = project.tracks.firstIndex(where: { $0.studioSound == sound && $0.role == .melody && $0.locked != true }) else { continue }
            for section in project.sections where sections.contains(section.id) && project.patterns.count < 126 {
                guard let notes = notes(sound, length: section.length, in: project) else { continue }
                BeatMachine.place(Pattern(length: section.length, notes: notes), on: index, section: section, in: &project)
            }
        }
    }
    private static func add(_ entry: InstrumentEntry, to project: inout Project) {
        var track = Track(role: .melody)
        track.name = entry.localizedTitle
        track.studioSound = entry.id
        track.gain = -10
        project.tracks.append(track)
    }

    /// The track an edit added for one of them, in these bars of the song (all of them: nil). False for an instrument that plays a tune.
    static func play(_ track: Int, only: ClosedRange<Int>?, in project: inout Project) -> Bool {
        let first = max(0, only?.lowerBound ?? 0), last = min(project.length / barTicks - 1, only?.upperBound ?? .max)
        guard first <= last, project.tracks.indices.contains(track), let notes = notes(project.tracks[track].studioSound, length: (last - first + 1) * barTicks, in: project) else { return false }
        MelodyWriting.write(notes, track: track, bars: first...last, in: &project)
        return true
    }
}
