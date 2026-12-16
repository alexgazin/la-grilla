import Foundation

// MARK: - 68 · A guitar on the chords comps like a studio guitarist

/// Andrey on Claude's songs: the guitar sounded like block chords on a grid. Its comping now comes from
/// real players: GuitarSet (NYU MARL, CC BY 4.0; `Resources/Phrases/LICENSE-GuitarSet.txt`), six
/// guitarists comping Rock, Singer-Songwriter, Bossa Nova, Jazz and Funk, annotated string by string.
/// `scripts/phrases/guitarset.py` cuts their comping into one-chord cells (`guitar.json`): the notes
/// with their exact timing (ticks at 960 per beat, through the annotated beats), the real voicing
/// relative to the chord's root, the string, and a derived velocity (GuitarSet has none).
///
/// `perform` gives the parts of a Claude song whose chord track plays a guitar with a comping texture
/// (strum, broken, arpeggio, offbeat stabs, pulse) one player's cells, retargeted to the part's chords:
/// the closest chord quality first, the next cell of the same phrase when it fits, transposed into the
/// instrument's comfortable range, and any tone the target chord does not have moved to the nearest one
/// it has (the third and the seventh follow the chord). The cells play on a melody track ("Rhythm
/// guitar", the chord track's sound) while the chord track rests there, so the chords, the derived bass
/// and every editor keep working on the chords as written. A style GuitarSet does not play (metal power
/// chords, trap, electronic) keeps its strum.
public enum GuitarPhrases {
    /// The melody track the comping plays on.
    public static let trackName = "Rhythm guitar"
    /// 74: the template of a comping pattern: "gs:" + style + ":" + player (the memory of the last songs reads it).
    public static let templatePrefix = "gs:"

    /// One chord of a player's comping (`guitar.json`).
    public struct Cell: Codable, Equatable, Sendable {
        public var excerpt: String
        /// Rock | SS | BN | Jazz | Funk
        public var style: String
        public var player: Int
        public var tempo: Int
        public var root: Int
        /// A `Quality` raw value, or "5" for a power chord.
        public var quality: String
        public var beats: Int
        /// The beat of the bar it starts on (0-based) and whether that is beat 1 or 3.
        public var beat: Int
        public var strong: Bool
        /// [tick from the cell's start, duration, pitch − (36 + root), string 0–5, velocity].
        public var notes: [[Int]]

        public var length: Int { beats * ppq }
        func tick(_ n: Int) -> Int { notes[n][0] }
        /// The quality as the app's, nil for a power chord.
        var appQuality: Quality? { Quality(rawValue: quality) }
        var intervals: [Int] { quality == "5" ? Chord.powerChord : (appQuality?.intervals ?? [0, 4, 7]) }
    }

    /// A player's continuous comping: consecutive cells (indices into `cells`) over 2–4 bars.
    public struct Phrase: Codable, Equatable, Sendable {
        public var style: String
        public var player: Int
        public var tempo: Int
        public var bars: Int
        public var cells: [Int]
    }

    public struct Library: Codable, Equatable, Sendable {
        public var version: Int
        public var license: String
        public var source: String
        public var ppq: Int
        public var velocity: String
        public var cells: [Cell]
        public var phrases: [Phrase]

        public static let empty = Library(version: 1, license: "CC-BY-4.0", source: "", ppq: MusicDomain.ppq, velocity: "", cells: [], phrases: [])

        /// The cell that follows each cell in its phrase.
        var next: [Int: Int] {
            var result: [Int: Int] = [:]
            for phrase in phrases { for (a, b) in zip(phrase.cells, phrase.cells.dropFirst()) { result[a] = b } }
            return result
        }
    }

    public static let fileName = "guitar.json"

    /// Reads `guitar.json`; a newer format or a damaged file throws.
    public static func decode(_ data: Data) throws -> Library {
        let library = try JSONDecoder().decode(Library.self, from: data)
        guard library.version == 1, library.ppq == ppq,
              library.phrases.allSatisfy({ $0.cells.allSatisfy(library.cells.indices.contains) }) else { throw MusicError.invalidProject }
        return library
    }

    /// The shipped library in `bundle`'s `Phrases` folder; empty when the file is missing.
    public static func load(from bundle: Bundle = .main) throws -> Library {
        guard let url = bundle.url(forResource: "guitar", withExtension: "json", subdirectory: "Phrases") else { return .empty }
        return try decode(Data(contentsOf: url))
    }

    public static let shipped: Library = (try? load()) ?? .empty
    /// The library `perform` reads (tests bind the repository's file).
    @TaskLocal public static var current: Library = shipped

    // MARK: Style

    /// The GuitarSet style that plays the words' style; nil for a style its players do not comp
    /// (metal, trap, electronic…).
    public static func style(words: String) -> String? {
        let text = words.lowercased()
        func has(_ list: [String]) -> Bool { list.contains { text.contains($0) } }
        if has(["metal", "метал", "djent", "trap", "трэп", "drill", "dubstep", "дабстеп", "techno", "техно", "house", "хаус",
                "edm", "drum'n'bass", "drum and bass", "dnb", "hardcore", "хардкор", "рэпкор", "rapcore", "grindcore"]) { return nil }
        if has(["bossa", "босса", "босса-нова", "samba", "самба", "latin", "латин", "mpb", "tropical"]) { return "BN" }
        if has(["jazz", "джаз", "neo-soul", "neo soul", "нео-соул", "неосоул", "swing", "свинг", "lounge", "лаунж"]) { return "Jazz" }
        if has(["funk", "фанк", "soul", "соул", "r&b", "rnb", "ритм-н-блюз", "disco", "диско"]) { return "Funk" }
        if has(["rock", "рок", "blues", "блюз", "grunge", "гранж", "indie", "инди", "punk", "панк", "britpop", "garage"]) { return "Rock" }
        if has(["pop", "поп", "singer", "songwriter", "folk", "фолк", "country", "кантри", "acoustic", "акустич", "ballad", "баллад",
                "бард", "americana", "campfire", "у костра"]) { return "SS" }
        return nil
    }

    /// The textures a guitarist comps (not held chords, a pad or a handpan ripple).
    static let comping: Set<ChordTexture> = [.strum, .broken, .arpeggio, .offbeat, .pulse]

    // MARK: Performing

    /// What `perform` played in a part: its player and the library cells, in order.
    public struct Played: Equatable, Sendable {
        public var sectionID: UUID
        public var player: Int
        public var style: String
        public var cells: [Int]
    }

    /// Comps the parts `only` names (every part when nil) whose chord track plays a guitar with a comping
    /// texture, with one GuitarSet player per part. Locked tracks, parts where the chords rest and
    /// styles GuitarSet does not play are left as they are; the same seed plays the same take.
    @discardableResult
    public static func perform(_ project: inout Project, style words: String, seed: UInt64, only: Set<UUID>? = nil, recentPlayers: [String] = []) -> [Played] {
        let library = current
        guard !library.cells.isEmpty, let style = style(words: words),
              let harmony = project.tracks.firstIndex(where: { $0.role == .harmony }), project.tracks[harmony].locked != true,
              project.tracks[harmony].instrumentPlugin == nil,
              let entry = InstrumentCatalog.entry(project.tracks[harmony].studioSound), entry.family == .guitar,
              // 73: a distorted guitar plays power chords and chugs (`DistortedGuitar`), not a clean comping.
              !DistortedGuitar.sounds.contains(entry.id) else { return [] }
        let pool = library.cells.indices.filter { library.cells[$0].style == style }
        guard !pool.isEmpty else { return [] }
        let harmonyID = project.tracks[harmony].id
        let sections = project.sections.filter { section in
            only?.contains(section.id) != false && comping.contains(section.backing?.texture ?? .sustain)
                && !(section.backing?.restingTracks ?? []).contains(harmonyID)
        }
        guard !sections.isEmpty else { return [] }
        // The comping track: the one an earlier answer added, else a copy of the chord track's sound.
        var target = project.tracks.firstIndex { $0.role == .melody && $0.name == trackName }
        if let index = target, project.tracks[index].locked == true { return [] }
        if target == nil {
            guard project.tracks.count < 8 else { return [] }
            var line = project.tracks[harmony]
            line.id = UUID(); line.role = .melody; line.name = trackName; line.clips = []
            line.locked = nil; line.solo = false; line.mutedPads = nil; line.studioKitOwnPads = nil; line.guideVoice = nil
            line.pluginFreeze = nil; line.instrumentPlugin = nil; line.glide = nil
            project.tracks.append(line)
            target = project.tracks.count - 1
        }
        guard let track = target else { return [] }
        let range = entry.comfortable ?? entry.range
        let next = library.next
        var played: [Played] = []
        // 74 · The players the last songs' guitar had ("gs:rock:3" → 3, of this style) sit this one out where another fits.
        let avoidPlayers = Set(recentPlayers.suffix(2).compactMap { entry -> Int? in
            let parts = entry.split(separator: ":")
            return parts.count == 3 && parts[1] == Substring(style) ? Int(parts[2]) : nil
        })
        project.removeUnusedPatterns()
        for (number, section) in sections.enumerated() {
            guard project.patterns.count < 128 else { break }
            let chords = Arrangement.harmony(project, section: section).filter { $0.duration > 0 }
            guard !chords.isEmpty else { continue }
            let picked = (section.backing?.texture).map { $0 == .arpeggio || $0 == .broken } ?? false
            let dice = FeelDice(base: seed ^ (UInt64(number + 1) &* 0x9e37_79b9_7f4a_7c15))
            let player = choosePlayer(chords, pool: pool, library: library, bpm: project.bpm, dice: dice, avoid: avoidPlayers)
            let cells = pool.filter { library.cells[$0].player == player }
            var notes: [(note: NoteEvent, string: Int)] = []
            var used: [Int] = []
            var previous: Int?
            for event in chords {
                // One cell per bar of the chord (a chord over the bar line starts a new cell there).
                var start = event.tick
                let end = event.tick + event.duration
                while start < end {
                    let barEnd = (start / barTicks + 1) * barTicks
                    let chunk = min(end, barEnd) - start
                    let cell = choose(for: event.chord, length: chunk, cells: cells, library: library, after: previous, next: next,
                                      picked: picked, bpm: project.bpm, dice: dice, salt: start)
                    notes += place(library.cells[cell], chord: event.chord, at: start, length: chunk, range: range, bpm: project.bpm,
                                   energy: section.backing?.energy)
                    used.append(cell)
                    previous = cell
                    start += chunk
                }
            }
            let events = finish(notes, length: section.length)
            guard !events.isEmpty else { continue }
            var comping = Pattern(length: section.length, notes: events)
            comping.template = "\(templatePrefix)\(style):\(player)"  // 74: which player played, for the next song's memory
            BeatMachine.place(comping, on: track, section: section, in: &project)
            try? BackingEditor.update([section.id], in: &project) { backing in
                if !(backing.restingTracks ?? []).contains(harmonyID) { backing.restingTracks = (backing.restingTracks ?? []) + [harmonyID] }
            }
            played.append(Played(sectionID: section.id, player: player, style: style, cells: used))
        }
        if played.isEmpty, project.tracks[track].clips.isEmpty { project.tracks.remove(at: track) }
        project.removeUnusedPatterns()
        return played
    }

    // MARK: Choosing

    /// The third (3, 4 or none) and the seventh (9, 10, 11 or none) a chord's intervals have.
    static func shape(_ intervals: [Int]) -> (third: Int?, seventh: Int?) {
        let classes = Set(intervals.map { $0 % 12 })
        let third = classes.contains(4) ? 4 : classes.contains(3) ? 3 : nil
        let seventh = classes.contains(10) ? 10 : classes.contains(11) ? 11 : classes.contains(9) && !classes.contains(6) ? 9 : nil
        return (third, seventh)
    }

    /// How well a cell's chord matches: 3 the same quality, 2 the same third and seventh, 1 the same third.
    static func match(_ cell: Cell, _ chord: Chord) -> Double {
        if chord.customIntervals == Chord.powerChord { return cell.quality == "5" ? 3 : shape(cell.intervals).third == nil ? 2 : 0.5 }
        if chord.customIntervals == nil, cell.quality == chord.quality.rawValue { return 3 }
        let a = shape(cell.intervals), b = shape(chord.effectiveIntervals)
        if a.third == b.third && a.seventh == b.seventh { return 2 }
        if a.third == b.third { return 1 }
        // A power-chord cell fits any chord with a perfect fifth without clashing.
        if cell.quality == "5", chord.effectiveIntervals.contains(7) { return 0.8 }
        return 0
    }

    /// The player of the style whose cells fit the part's chords best (tempo near the song's), with the
    /// seed choosing among close ones.
    static func choosePlayer(_ chords: [ChordEvent], pool: [Int], library: Library, bpm: Double, dice: FeelDice, avoid: Set<Int> = []) -> Int {
        let players = Set(pool.map { library.cells[$0].player }).sorted()
        var scores: [(player: Int, score: Double)] = []
        for player in players {
            let cells = pool.filter { library.cells[$0].player == player }
            var score = 0.0
            for event in chords {
                score += cells.map { match(library.cells[$0], event.chord) }.max() ?? 0
            }
            let tempo = cells.map { abs(log(Double(library.cells[$0].tempo) / max(40, bpm))) }.min() ?? 1
            scores.append((player, score / Double(chords.count) - tempo + dice.unit(tick: player, pitch: 0, salt: 11) * 0.6 - (avoid.contains(player) ? 1.5 : 0)))
        }
        return scores.max { $0.score < $1.score || ($0.score == $1.score && $0.player > $1.player) }?.player ?? players[0]
    }

    /// The cell for a chord: the closest quality, the next cell of the phrase played before when it
    /// fits as well (a player's continuous comping), the tempo nearest the song's, picked patterns for
    /// an arpeggio or a broken chord; the seed breaks ties.
    static func choose(for chord: Chord, length: Int, cells: [Int], library: Library, after previous: Int?, next: [Int: Int],
                       picked: Bool, bpm: Double, dice: FeelDice, salt: Int) -> Int {
        let follow = previous.flatMap { next[$0] }
        var best = cells[0], bestScore = -Double.infinity
        for index in cells {
            let cell = library.cells[index]
            var score = match(cell, chord) * 2
            if index == follow { score += 2.5 }
            if index == previous { score -= 1 }
            score -= abs(log(Double(cell.tempo) / max(40, bpm)))
            if cell.length < length { score -= 0.5 }
            let strums = strumShare(cell)
            score += picked ? (1 - strums) : strums * 0.5
            score += dice.unit(tick: salt, pitch: index, salt: 21) * 0.4
            if score > bestScore { best = index; bestScore = score }
        }
        return best
    }

    /// The share of a cell's notes struck together with another (a strum), 0…1.
    static func strumShare(_ cell: Cell) -> Double {
        guard cell.notes.count > 1 else { return 0 }
        let window = Int(0.045 * Double(cell.tempo) / 60 * Double(ppq))
        var together = 0
        for n in cell.notes.indices {
            let before = n > 0 && cell.tick(n) - cell.tick(n - 1) <= window
            let after = n + 1 < cell.notes.count && cell.tick(n + 1) - cell.tick(n) <= window
            if before || after { together += 1 }
        }
        return Double(together) / Double(cell.notes.count)
    }

    // MARK: Retargeting

    /// The pitch classes a chord allows, as intervals from its root (its slash bass included).
    static func allowed(_ chord: Chord) -> Set<Int> {
        var set = Set(chord.effectiveIntervals.map { $0 % 12 })
        if let bass = chord.slashBass { set.insert(((bass - chord.root) % 12 + 12) % 12) }
        return set
    }

    /// An interval the chord does not have, moved to one it has: a third to its third (or its
    /// suspension), a seventh or sixth to its seventh, else the nearest tone (down on a tie).
    static func fitted(_ interval: Int, in allowed: Set<Int>) -> Int {
        if allowed.contains(interval) { return interval }
        if [3, 4].contains(interval), let third = [4, 3, 5, 2].first(where: allowed.contains) { return third }
        if [9, 10, 11].contains(interval), let seventh = [10, 11, 9].first(where: allowed.contains) { return seventh }
        for step in 1...6 {
            if allowed.contains((interval - step + 12) % 12) { return interval - step }
            if allowed.contains((interval + step) % 12) { return interval + step }
        }
        return 0
    }

    /// A cell's notes on a chord from `start` (part ticks) for `length` ticks: transposed by the
    /// smallest move that keeps the shape in `range` (else folded into it by octaves), each tone fitted
    /// to the chord, the strum's spread kept in milliseconds at the song's tempo, repeated when the
    /// chord is longer than the cell and cut where it ends.
    static func place(_ cell: Cell, chord: Chord, at start: Int, length: Int, range: ClosedRange<Int>, bpm: Double,
                      energy: SectionEnergy?) -> [(note: NoteEvent, string: Int)] {
        let source = cell.notes.map { 36 + cell.root + $0[2] }
        let up = ((chord.root - cell.root) % 12 + 12) % 12
        let moves = [up, up - 12, up + 12, up - 24].sorted { abs($0) < abs($1) }
        func outside(_ move: Int) -> Int { source.filter { !range.contains($0 + move) }.count }
        let move = moves.min { outside($0) < outside($1) || (outside($0) == outside($1) && abs($0) < abs($1)) } ?? up
        let classes = allowed(chord)
        // The strum's spread in milliseconds, as played: onsets within a strum scale with the tempo.
        let window = Int(0.045 * Double(cell.tempo) / 60 * Double(ppq))
        let scale = min(1.6, max(0.6, bpm / Double(max(40, cell.tempo))))
        var ticks = cell.notes.map { $0[0] }
        var head = 0
        for n in ticks.indices {
            if n == 0 || cell.notes[n][0] - cell.notes[n - 1][0] > window { head = n; continue }
            ticks[n] = ticks[head] + Int((Double(cell.notes[n][0] - cell.notes[head][0]) * scale).rounded())
        }
        let lift = energy == .calm ? -8 : energy == .dense ? 6 : 0
        var result: [(note: NoteEvent, string: Int)] = []
        let cellLength = max(ppq, cell.length)
        for repeatStart in stride(from: 0, to: length, by: cellLength) {
            let span = min(cellLength, length - repeatStart)
            for n in cell.notes.indices {
                let offset = ticks[n]
                guard offset < span - ppq / 16, repeatStart + offset > -ppq / 8 else { continue }
                var pitch = source[n] + move
                let interval = ((pitch - chord.root) % 12 + 12) % 12
                pitch += fitted(interval, in: classes) - interval
                while pitch < range.lowerBound { pitch += 12 }
                while pitch > range.upperBound { pitch -= 12 }
                let tick = start + repeatStart + offset
                let duration = min(cell.notes[n][1], span - offset)
                guard duration > 0 else { continue }
                let note = NoteEvent(tick: tick, duration: duration, pitch: min(127, max(0, pitch)),
                                     velocity: max(1, min(127, cell.notes[n][4] + lift)))
                result.append((note, cell.notes[n][3]))
            }
        }
        return result
    }

    /// The part's notes: inside it, one at a time on each string (a string's note stops where its next
    /// one starts), no pitch struck twice at once.
    static func finish(_ notes: [(note: NoteEvent, string: Int)], length: Int) -> [NoteEvent] {
        var sorted = notes.filter { $0.note.tick >= 0 && $0.note.tick < length }
            .sorted { $0.note.tick != $1.note.tick ? $0.note.tick < $1.note.tick : $0.string < $1.string }
        var last: [Int: Int] = [:]
        for n in sorted.indices {
            let string = sorted[n].string
            if let before = last[string] {
                sorted[before].note.duration = min(sorted[before].note.duration, sorted[n].note.tick - sorted[before].note.tick)
            }
            last[string] = n
            sorted[n].note.duration = min(sorted[n].note.duration, length - sorted[n].note.tick)
        }
        var result: [NoteEvent] = []
        for item in sorted where item.note.duration > 0 {
            // The same pitch on two strings at once (a fitted tone landing on another): one plays.
            if result.contains(where: { $0.pitch == item.note.pitch && $0.tick <= item.note.tick && item.note.tick < $0.tick + $0.duration }) { continue }
            result.append(item.note)
        }
        return result
    }
}
