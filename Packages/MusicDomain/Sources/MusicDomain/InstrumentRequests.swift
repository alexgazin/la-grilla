import Foundation

// MARK: - 61 · Instruments a request names

/// The instruments a free request names ("handpan and bansuri flute", «хэндпан и флейта бансури»),
/// read with the typed edits' RU/EN instrument words (`InstrumentWords`) over whole words: which
/// catalog instruments it asks for, the track each one takes in a new song, whether the request
/// wants a beat at all, and an honest note for an instrument the library plays with a stand-in
/// (no bansuri: the concert flute plays it). Shared by the offline composer, the track builder,
/// song forms, typed edits and Whole Song.
public enum InstrumentRequest {
    /// An instrument the library lacks and the catalog instrument that plays it instead.
    struct StandIn {
        /// Consecutive word stems that name it (each starts a whole word: «бамбуковая флейта»).
        var names: [[String]]
        var id: String
        /// The note's key in `WholeSong.strings` (English).
        var note: String
    }

    static let standIns: [StandIn] = [
        StandIn(names: [["бансури"], ["bansuri"], ["bamboo", "flute"], ["бамбуков", "флейт"]], id: "concert-flute",
                note: "No bansuri in the library — the concert flute plays"),
    ]

    /// Words before an instrument that leave it out ("no drums", «без барабанов», "without flute").
    static let negations: Set<String> = ["no", "without", "not", "except", "без", "не", "кроме"]
    /// Words that end what a negation covers ("no drums and a flute": the flute is wanted).
    static let breaks: Set<String> = [",", ".", ";", "!", "?", "and", "but", "plus", "with", "и", "а", "но", "плюс", "с", "со"]

    /// Words that ask for a beat: drums, percussion, a groove or a rhythm ("drum" is checked after
    /// instrument names, so a "hang drum" is no drum kit).
    static let beatStems = ["drum", "барабан", "ударн", "percuss", "перкусс", "rhythm", "ритм", "groove", "грув", "snare", "kick",
                            "бочк", "трениров", "workout"]
    static let beatWords: Set<String> = ["beat", "beats", "бит", "бита", "биту", "битом", "бите", "биты", "битов", "hat", "hats", "hihat",
                                         "hi-hat", "хэт", "хэты", "хэтов", "808", "909", "kit"]

    /// The request's whole words (lower case, ё as е) with its punctuation as words of their own.
    static func words(_ text: String) -> [String] {
        // 65: a colon ends a phrase ("no drums: handpan and bansuri").
        SongEditParser.tokens(text.replacingOccurrences(of: ":", with: ",")).map(\.text)
    }

    static func isPunctuation(_ word: String) -> Bool { word.count == 1 && ",.;!?".contains(word) }

    /// 65 · A word that names the drums or a beat.
    static func isBeatWord(_ word: String) -> Bool { beatWords.contains(word) || beatStems.contains { word.hasPrefix($0) } }

    /// Whether a negation stands before the word at `index`, within three words and before a break.
    /// 65: a negation covers the first instrument or beat it names, no further: «без ударных: живой
    /// хэндпан» leaves out the drums, not the handpan (before 65 a colon was no word, so «без» stood three words
    /// before the handpan and the hang fell back to the default keys). "Or" carries it on: "no
    /// drums or bass" leaves out both.
    static func negated(_ words: [String], at index: Int) -> Bool {
        var back = index - 1
        while back >= 0, index - back <= 3 {
            let word = words[back]
            if negations.contains(word) { return true }
            if breaks.contains(word) { return false }
            if names(words, at: back), !alternatives.contains(words[back + 1]) { return false }
            back -= 1
        }
        return false
    }

    /// 77 · Words that name a kind of drum sound the musician does not want ("no GM drums", "no MIDI drums", "no toy drums",
    /// «без игрушечных барабанов»). A negation that reaches the drums through one of them refuses that sound, not the beat.
    static let kitQualifiers: Set<String> = [
        "gm", "midi", "synth", "synthetic", "synthesized", "synthesised", "electronic", "plastic", "toy", "fake", "cheap", "robotic",
        "mechanical", "programmed", "chiptune", "sega", "nintendo", "arcade", "videogame", "stiff", "quantized", "quantised", "bit", "8",
        "синтетические", "синтетических", "синтетических", "синтезаторные", "синтезаторных", "игрушечные", "игрушечных", "миди", "приставочные",
        "приставочных", "электронные", "электронных", "механические", "механических", "пластиковые", "пластиковых", "фальшивые", "дешевые", "дешевых",
    ]

    /// 77 · The beat word at `index` follows such a qualifier (up to two words back, no break between).
    static func qualifiedBeat(_ words: [String], at index: Int) -> Bool {
        var back = index - 1
        while back >= 0, index - back <= 2 {
            let word = words[back]
            if kitQualifiers.contains(word) { return true }
            if isPunctuation(word) || negations.contains(word) || breaks.contains(word) { return false }
            back -= 1
        }
        return false
    }

    /// 77 · "No GM drums", "no synth drums", «без игрушечных барабанов»: the beat stays, played by a live drummer on a real kit,
    /// not by a programmed pattern or a drum-machine sound.
    public static func refusesSyntheticDrums(_ text: String) -> Bool {
        let list = words(text)
        return list.indices.contains { index in
            let word = list[index]
            // «миди-барабанов»: the hyphen may join the qualifier and the beat word into one token.
            let parts = word.split(separator: "-").map(String.init)
            if parts.count >= 2, kitQualifiers.contains(parts[0]), let last = parts.last, isBeatWord(last) { return negated(list, at: index) }
            return (beatWords.contains(word) || beatStems.contains { word.hasPrefix($0) }) && qualifiedBeat(list, at: index) && negated(list, at: index)
        }
    }

    /// 65 · Words that carry a negation on to the next instrument ("no drums or bass").
    static let alternatives: Set<String> = ["or", "nor", "или", "ни"]

    /// 65 · The word at `index` names a beat ("drums", «ударных») or an instrument ("flute").
    static func names(_ words: [String], at index: Int) -> Bool {
        let word = words[index]
        if isBeatWord(word) { return true }
        let next = index + 1 < words.count && !isPunctuation(words[index + 1]) ? words[index + 1] : ""
        return InstrumentWords.match(word, next: next) != nil
    }

    /// One instrument read from the words, where it starts and whether a negation leaves it out.
    struct Reading {
        var entry: InstrumentEntry
        var index: Int
        var length: Int
        var negated: Bool
    }

    /// Every instrument the words name, in order (a negated one too, marked).
    static func readings(_ words: [String]) -> [Reading] {
        var found: [Reading] = []
        var index = 0
        while index < words.count {
            let word = words[index]
            guard !isPunctuation(word) else { index += 1; continue }
            let next = index + 1 < words.count && !isPunctuation(words[index + 1]) ? words[index + 1] : ""
            guard let match = InstrumentWords.match(word, next: next) else { index += 1; continue }
            found.append(Reading(entry: match.entry, index: index, length: match.length, negated: negated(words, at: index)))
            index += match.length
        }
        return found
    }

    /// The catalog instruments the request asks for, in order and once each; an instrument after
    /// "no", "without" or «без» is left out.
    public static func instruments(in text: String) -> [InstrumentEntry] {
        var found: [InstrumentEntry] = []
        for reading in readings(words(text)) where !reading.negated && !found.contains(where: { $0.id == reading.entry.id }) {
            found.append(reading.entry)
        }
        return found
    }

    /// The tracks of a new song the instruments take: a kit the drums, a bass the bass, the first
    /// one that can play chords the chords, a melody instrument (or the next one that can) the
    /// melody. One instrument per track; `leftOver` holds the ones without a track.
    public static func roles(_ entries: [InstrumentEntry]) -> (instruments: BackingPlan.Instruments?, leftOver: [InstrumentEntry]) {
        var wanted = BackingPlan.Instruments()
        var leftOver: [InstrumentEntry] = []
        for entry in entries {
            if entry.isKit {
                if wanted.drums == nil { wanted.drums = entry.id } else { leftOver.append(entry) }
            } else if entry.roles == [.bass] || entry.family == .bass {
                if wanted.bass == nil { wanted.bass = entry.id } else { leftOver.append(entry) }
            } else if entry.roles.contains(.harmony), wanted.chords == nil {
                wanted.chords = entry.id
            } else if wanted.melody == nil {
                wanted.melody = entry.id
            } else {
                leftOver.append(entry)
            }
        }
        let none = wanted.chords == nil && wanted.bass == nil && wanted.melody == nil && wanted.drums == nil
        return (none ? nil : wanted, leftOver)
    }

    /// The instruments a request names, one per track of a new song (nil when it names none).
    public static func plan(_ text: String) -> BackingPlan.Instruments? {
        roles(instruments(in: text)).instruments
    }

    /// The same instruments with "" for the tracks they leave alone, as Claude's answers carry them.
    static func filled(_ instruments: BackingPlan.Instruments?) -> BackingPlan.Instruments {
        BackingPlan.Instruments(chords: instruments?.chords ?? "", bass: instruments?.bass ?? "", melody: instruments?.melody ?? "",
                                drums: instruments?.drums ?? "")
    }

    /// False when the request names only melodic instruments, with no genre, drums, beat or kit
    /// ("handpan and bansuri flute"), or leaves the drums out ("no drums", «без барабанов»): the song
    /// then plays without a beat. True for everything else, including a request that names nothing.
    public static func wantsRhythm(_ text: String) -> Bool {
        let list = words(text)
        let found = readings(list)
        var consumed = Set<Int>()
        for reading in found { consumed.formUnion(reading.index..<(reading.index + reading.length)) }
        var askedForBeat = false
        var rest: [String] = []
        for (index, word) in list.enumerated() where !consumed.contains(index) && !isPunctuation(word) {
            if beatWords.contains(word) || beatStems.contains(where: { word.hasPrefix($0) }) {
                if negated(list, at: index), !qualifiedBeat(list, at: index) { return false }
                askedForBeat = true
            } else {
                rest.append(word)
            }
        }
        if askedForBeat { return true }
        let wanted = found.filter { !$0.negated }
        if wanted.contains(where: { $0.entry.isKit }) { return true }
        // 65: "only piano", «только гитара»: nothing but the instruments named, so no beat.
        if namesOnly(text) { return false }
        guard wanted.contains(where: { !$0.entry.isKit }) else { return true }
        // A style word left over ("lo-fi", «джаз», "ambient") brings that style's beat; 65: so does
        // a style of the band table ("flamenco guitar", "reggae guitar"), but not classical.
        let style = rest.joined(separator: " ")
        return RulesBackingComposer.styleGenre(style) != nil || StyleBand.bringsBeat(style)
    }

    /// 78 · True when the words ask for a beat or a groove by name ("groove", «грув», "beat", «бит», "drums"), not refused and not
    /// part of an instrument's name ("hang drum"). A request that only names instruments or a style does not count.
    public static func asksForBeat(_ text: String) -> Bool {
        let list = words(text)
        var consumed = Set<Int>()
        for reading in readings(list) { consumed.formUnion(reading.index..<(reading.index + reading.length)) }
        return list.indices.contains { index in
            let word = list[index]
            guard !consumed.contains(index), isBeatWord(word) else { return false }
            return !negated(list, at: index) || qualifiedBeat(list, at: index)
        }
    }

    /// 65: true when the request leaves the drums out by name ("no drums", «без ударных»), not only
    /// names melodic instruments: a backing that keeps the song's form then takes out the beat the
    /// song had, instead of leaving it under a "no drums" request.
    public static func refusesRhythm(_ text: String) -> Bool {
        let list = words(text)
        var consumed = Set<Int>()
        for reading in readings(list) { consumed.formUnion(reading.index..<(reading.index + reading.length)) }
        return list.indices.contains { index in
            let word = list[index]
            return !consumed.contains(index) && (beatWords.contains(word) || beatStems.contains { word.hasPrefix($0) }) && negated(list, at: index)
                && !qualifiedBeat(list, at: index)
        }
    }

    /// Whether the words name this stand-in (not after "no" or «без»).
    static func isNamed(_ standIn: StandIn, in words: [String]) -> Bool {
        for index in words.indices where !isPunctuation(words[index]) {
            for name in standIn.names where index + name.count <= words.count {
                let fits = name.enumerated().allSatisfy { offset, stem in words[index + offset].hasPrefix(stem) }
                if fits && !negated(words, at: index) { return true }
            }
        }
        return false
    }

    /// The notes (English keys of `WholeSong.strings`) for the stand-ins the request names whose
    /// instrument plays on a track of `project` ("No bansuri in the library — the concert flute plays").
    public static func standInKeys(in text: String, project: Project) -> [String] {
        standInKeys(in: text, playing: Set(project.tracks.compactMap(\.studioSound)))
    }

    /// The same for a set of catalog ids the request ends up with.
    public static func standInKeys(in text: String, playing ids: Set<String>) -> [String] {
        let list = words(text)
        return standIns.filter { ids.contains($0.id) && InstrumentCatalog.entry($0.id) != nil && isNamed($0, in: list) }.map(\.note)
    }

    /// The localized notes for `standInKeys(in:project:)`.
    public static func standInNotes(in text: String, project: Project) -> [String] {
        standInKeys(in: text, project: project).map { InstrumentRequest.note($0) }
    }

    /// The note for an instrument Claude named that the library plays with a stand-in ("bansuri"
    /// played by `id`); nil for any other name.
    public static func standInNote(forAsked asked: String, id: String) -> String? {
        let list = words(asked.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " "))
        return standIns.first { $0.id == id && isNamed($0, in: list) }.map { InstrumentRequest.note($0.note) }
    }

    /// A stand-in note in the app's language (`WholeSong.strings`).
    public static func note(_ key: String) -> String {
        switch key {
        case "No bansuri in the library — the concert flute plays": WholeSongStrings.t("No bansuri in the library — the concert flute plays")
        default: WholeSongStrings.t(key)
        }
    }
}

// MARK: - 63 · A requested melody instrument is heard

extension MelodyWriting {
    /// True when the track has no notes in any clip.
    static func isSilent(_ track: Int, in project: Project) -> Bool {
        guard project.tracks.indices.contains(track) else { return false }
        let ids = Set(project.tracks[track].clips.map(\.patternID))
        return !project.patterns.contains { ids.contains($0.id) && !($0.notes ?? []).isEmpty }
    }

    /// Writes a calm, singable line over the song's chords on a melody track with no notes
    /// (the track added for a flute asked for by name), so the instrument plays in the preview. Tracks with notes, locked tracks and other roles stay as they are. Deterministic.
    /// 65 · `only` (song bars, 0-based, inclusive): the line plays in these bars alone. A bar edit adds
    /// the instrument for the selected bars, so the rest of the song sounds as before (a line over
    /// the whole song made the edit change bars outside the selection, and it was refused).
    static func fillSilent(_ track: Int, only: ClosedRange<Int>? = nil, in project: inout Project) {
        guard project.tracks.indices.contains(track), project.tracks[track].role == .melody, project.tracks[track].locked != true,
              isSilent(track, in: project) else { return }
        let count = project.length / barTicks
        let first = max(0, only?.lowerBound ?? 0), last = min(count - 1, only?.upperBound ?? count - 1)
        guard count > 0, first <= last else { return }
        let bars = first...last
        // 65: each melody track gets its own line ("handpan and bansuri" adds two tracks in a bar edit).
        let place = project.tracks[..<track].filter { $0.role == .melody }.count
        let notes = MelodySketcher.inScale(chords: chords(project, bars: bars), length: bars.count * barTicks, project: project,
                                           density: MelodyCharacter.calm.density, seed: UInt64(1 + 7 * place))
        guard !notes.isEmpty else { return }
        write(notes, track: track, bars: bars, in: &project)
    }
}
