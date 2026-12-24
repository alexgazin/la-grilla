import Foundation

// MARK: - 84 · Every instrument the words name is heard
//
// A band has one track for its chords and one for its lead. The third instrument a request named ("handpan, cello, flute") found no track and was
// dropped without a word. It gets a track of its own now, in the place of the layer the app would add, and the leads take turns. An instrument the
// words call late («поздний канун», "the flute enters late") waits for the second half of the song.
enum NamedPlayers {
    /// The most tracks a song has.
    static let trackLimit = 8

    /// The melodic instruments the words want to hear, in order: none they refuse, leave to the musician (`OwnInstrument`), call a background,
    /// replace by another ("a cello instead of the double bass") or complain about (`cameOut`).
    static func wanted(_ text: String, profile: MusicStyleProfile?, refused: InstrumentRequest.Refusals? = nil) -> [InstrumentEntry] {
        let refused = refused ?? InstrumentRequest.Refusals(text), own = OwnInstrument.kin(in: text)
        let text = MusicianWords.withoutChips(text), words = InstrumentRequest.words(text)
        let asked = Set(InstrumentRequest.readings(words).filter { !cameOut(words, at: $0.index) }.map(\.entry.id))
        return InstrumentRequest.instruments(in: text).filter { entry in
            asked.contains(entry.id) && !entry.isKit && !refused.covers(entry) && !own.contains(entry.id) && profile?.replaces(entry.id) != true
        }
    }

    /// «Вместо нужного звука вылезали виолончель и арфа», "instead of it I got a harp": the words tell what came out wrong, they do not ask for it.
    private static func cameOut(_ words: [String], at index: Int) -> Bool {
        let start = (words[..<index].lastIndex { [".", ";", "!", "?"].contains($0) } ?? -1) + 1
        guard let instead = words[start..<index].firstIndex(where: { ["вместо", "instead"].contains($0) }) else { return false }
        return words[instead..<index].contains { word in
            ["got", "came", "heard"].contains(word) || ["вылез", "получил", "сыграл", "играл", "звучал", "поставил", "подставил", "появил"].contains { word.hasPrefix($0) }
        }
    }

    /// The ones that none of `sounds` stands for. A track plays one name only: first the one of its own recording, then one of the same kind.
    static func missing(_ wanted: [InstrumentEntry], among sounds: [String], words: String) -> [InstrumentEntry] {
        guard !wanted.isEmpty else { return [] }
        let kin = InstrumentRequest.wantedKin(words)
        var free = sounds
        func taken(_ fits: (String) -> Bool) -> Bool { free.firstIndex(where: fits).map { free.remove(at: $0) } != nil }
        // "Metal guitar" is the style's own, any guitar that plays there (`StyleBand.resolvingBareGuitar`).
        func isStyles(_ entry: InstrumentEntry) -> Bool {
            var line = BackingPlan.Instruments()
            line.chords = entry.id
            return entry.family == .guitar && StyleBand.resolvingBareGuitar(line, words: words).chords != entry.id
        }
        return wanted.filter { entry in !taken { $0 == entry.id } }.filter { entry in !taken { kin[entry.id]?.contains($0) == true } }
            .filter { entry in !isStyles(entry) || !taken { InstrumentCatalog.entry($0)?.family == .guitar } }
    }

    /// Whether an instrument without a track gets one of its own (`seat`): a second bass does not.
    static func sings(_ entry: InstrumentEntry) -> Bool { !InstrumentRequest.isBass(entry) }

    /// A melody track for each of them, in its own register: a calm line for winds, bowed strings and voices, a figure over the chords for what is
    /// plucked or struck (`IntroLead.arpeggio`). `room`: the tracks left free for others.
    static func seat(_ entries: [InstrumentEntry], in project: inout Project, room: Int = 0, seed: UInt64) -> [ClaudeBacking.InstrumentChange] {
        var changes: [ClaudeBacking.InstrumentChange] = []
        for entry in entries where sings(entry) && project.tracks.count < trackLimit - room {
            var grown = project
            guard (try? grown.addMelody(name: entry.localizedTitle)) != nil, (try? grown.setInstrument(entry.id, track: grown.tracks.count - 1)) != nil else { continue }
            let track = grown.tracks.count - 1
            if [.woodwinds, .brass, .strings, .voices].contains(entry.family) { MelodyWriting.fillSilent(track, in: &grown) } else {
                let style = IntroLead.style(seed: seed &+ UInt64(track), family: entry.family, bpm: grown.bpm)
                for section in grown.sections {
                    let notes = Arrangement.harmony(grown, section: section).filter { $0.duration > 0 }.flatMap { event in
                        IntroLead.arpeggio(event.chord, from: event.tick, to: min(section.length, event.tick + event.duration), range: entry.comfortable ?? entry.range, style: style)
                    }
                    if !notes.isEmpty { BeatMachine.place(Pattern(length: section.length, notes: notes), on: track, section: section, in: &grown) }
                }
            }
            project = grown
            changes.append(.init(trackID: grown.tracks[track].id, role: .melody, id: entry.id, asked: nil))
        }
        return changes
    }

    /// The lead and the lines beside it take turns: one of them to a part, up to three together in a chorus. A line an answer wrote for a part
    /// (`patterns`) plays there anyway.
    static func takeTurns(_ project: inout Project, voices: [UUID], sections: Set<UUID>, patterns: Set<UUID>) {
        guard voices.count > 1 else { return }
        let roles = Texture.partRoles(project)
        var turn = 0, last: Int?, heard = Set<UUID>()
        for index in project.sections.indices where sections.contains(project.sections[index].id) {
            let section = project.sections[index], resting = Set(section.backing?.restingTracks ?? [])
            // From the one whose turn it is.
            let playing = voices.indices.map { voices[($0 + turn) % voices.count] }.filter { !resting.contains($0) }
            guard playing.count > 1 else { heard.formUnion(playing); continue }
            let written = project.tracks.filter { track in track.clips.contains { $0.start == section.start && patterns.contains($0.patternID) } }.map(\.id)
            let chosen = Set(playing.prefix(roles[index] == .chorus ? 3 : 1) + written)
            rest(playing.filter { !chosen.contains($0) }, in: index, of: &project)
            heard.formUnion(chosen); last = index
            if roles[index] != .chorus { turn += 1 }
        }
        // A short song has fewer parts than players: whoever had no turn joins the last one.
        if let last { wake(voices.filter { !heard.contains($0) }, in: last, of: &project) }
    }

    private static func rest(_ ids: [UUID], in index: Int, of project: inout Project) {
        guard !ids.isEmpty else { return }
        var backing = project.sections[index].backing ?? SectionBacking()
        backing.restingTracks = (backing.restingTracks ?? []) + ids.filter { !(backing.restingTracks ?? []).contains($0) }
        project.sections[index].backing = backing
    }

    private static func wake(_ ids: [UUID], in index: Int, of project: inout Project) {
        guard var backing = project.sections[index].backing, let resting = backing.restingTracks, resting.contains(where: ids.contains) else { return }
        let left = resting.filter { !ids.contains($0) }
        backing.restingTracks = left.isEmpty ? nil : left
        project.sections[index].backing = backing.stored
    }

    /// A part added for players the words name ("a bridge with a flute melody") is theirs also where the song had their track already: a calm line
    /// in the new bars that have none.
    static func playAdded(_ entries: [InstrumentEntry], words: String, before: Project, in project: inout Project) {
        guard before.length < project.length, !entries.isEmpty else { return }
        let bars = (before.length / barTicks)...(project.length / barTicks - 1), kin = InstrumentRequest.wantedKin(words), own = AppMusic.ownTracks(before)
        let sounds = Set(entries.flatMap { [$0.id] + (kin[$0.id] ?? []) })
        for index in project.tracks.indices {
            let track = project.tracks[index]
            guard track.role == .melody, track.locked != true, !own.contains(track.id), track.studioSound.map(sounds.contains) == true, MelodyWriting.notes(project, track: index, bars: bars).isEmpty else { continue }
            MelodyWriting.write(MelodyWriting.line(for: index, bars: bars, in: project), track: index, bars: bars, in: &project)
        }
    }

    // MARK: Late

    private static let entering = ["enter", "come", "coming", "join", "appear", "start", "arriv", "play", "вступ", "вход", "войд", "появ", "начин", "подключ", "присоедин", "игра", "звуч"]
    private static let small: Set<String> = [
        "a", "an", "the", "in", "on", "it", "that", "which", "only", "just", "but", "very", "quite", "rather", "song", "piece", "track", "through",
        "который", "которая", "которые", "которое", "он", "она", "они", "только", "лишь", "уже", "совсем", "очень", "довольно", "в", "песни", "песне", "трека", "треке", "пьесы", "композиции",
    ]
    private static let alone: Set<String> = ["only", "just", "solo", "alone", "только", "лишь", "один", "одна", "одно", "соло"]
    private static let ends: Set<String> = ["end", "ending", "finale", "конец", "конца", "конце", "концу", "концовке", "финале", "финалу"]
    private static let towards: Set<String> = ["near", "towards", "toward", "at", "by", "in", "during", "from", "к", "ко", "под", "в", "во", "с", "со", "ближе"]
    /// "From the middle on", «с середины»; "a flute solo in the middle" is no late entrance.
    private static let middles: Set<String> = ["middle", "середины"], since: Set<String> = ["from", "с", "со"]

    /// The instruments that wait for the second half of the song: «поздний канун», "a late violin", "the flute enters late", «канун ближе к концу»,
    /// "strings in the second half". "Late night jazz" is no entrance, and "only piano at the end" sends the others away.
    static func late(_ text: String) -> Set<String> {
        let words = InstrumentRequest.words(text)
        guard words.contains(where: { ["late", "half", "halfway", "midway"].contains($0) || $0.hasPrefix("поздн") || $0.hasPrefix("половин") || ends.contains($0) || middles.contains($0) }) else { return [] }
        let readings = InstrumentRequest.readings(words).filter { !$0.negated && !$0.entry.isKit }
        guard !readings.isEmpty else { return [] }
        func word(_ index: Int) -> String { words.indices.contains(index) ? words[index] : "" }
        func enters(_ word: String) -> Bool { entering.contains { word.hasPrefix($0) } }
        func joins(_ range: Range<Int>) -> Bool { range.allSatisfy { small.contains(words[$0]) || enters(words[$0]) } }
        var found = Set<String>()
        for index in words.indices {
            let here = words[index]
            var time: Range<Int>?
            if here == "late" || here.hasPrefix("поздн") {
                if let reading = readings.first(where: { $0.index == index + 1 }) { found.insert(reading.entry.id); continue }
                let next = word(index + 1)
                if here.hasPrefix("поздно") || (here == "late" && (next.isEmpty || InstrumentRequest.isPunctuation(next) || ["in", "on", "and", "but"].contains(next) || enters(next))) { time = index..<(index + 1) }
            } else if ["halfway", "midway"].contains(here) {
                time = index..<(index + 1)
            } else if ends.contains(here) || middles.contains(here) || (here == "half" && word(index - 1) == "second") || (here.hasPrefix("половин") && word(index - 1).hasPrefix("втор")) {
                // "Near the very end", «ближе к концу», «во второй половине», «с середины».
                var start = index
                while start > 0, index - start < 4, ["the", "very", "second", "самый", "самом", "самому", "второй", "вторую"].contains(words[start - 1]) { start -= 1 }
                guard (middles.contains(here) ? since : towards).contains(word(start - 1)) else { continue }
                start -= 1
                if word(start - 1) == "ближе" { start -= 1 }
                time = start..<(index + 1)
            }
            guard let time else { continue }
            let phrase = (words[..<time.lowerBound].lastIndex(where: InstrumentRequest.isPunctuation).map { $0 + 1 } ?? 0)..<(words[time.upperBound...].firstIndex(where: InstrumentRequest.isPunctuation) ?? words.count)
            let inside = readings.filter { phrase.contains($0.index) }
            if let before = inside.last(where: { $0.index + $0.length <= time.lowerBound }) {
                if joins((before.index + before.length)..<time.lowerBound), !alone.contains(word(before.index - 1)) { found.insert(before.entry.id) }
            } else if let after = inside.first(where: { $0.index >= time.upperBound }) {
                if joins(time.upperBound..<after.index), !words[time.upperBound..<after.index].contains(where: alone.contains) { found.insert(after.entry.id) }
            } else if joins(phrase.lowerBound..<time.lowerBound), joins(time.upperBound..<phrase.upperBound), let last = readings.last(where: { $0.index < phrase.lowerBound }) {
                // "Kanun, slow, enters late in the song"; without a verb the last phrase belongs to the one just before it.
                let gap = words[(last.index + last.length)..<phrase.lowerBound].filter(InstrumentRequest.isPunctuation).count, closes = phrase.upperBound == words.count || [".", ";", "!", "?"].contains(words[phrase.upperBound])
                if (gap == 1 && closes) || words[phrase].contains(where: enters) { found.insert(last.entry.id) }
            }
        }
        return found
    }

    /// An answer's parts without the late instruments in the first half (`BackingPlan.Part.instrument`).
    static func withoutEarly(_ parts: [BackingPlan.Part], late: Set<String>) -> [BackingPlan.Part] {
        guard !late.isEmpty else { return parts }
        let half = parts.reduce(0) { $0 + $1.bars } / 2
        var parts = parts, bar = 0
        for index in parts.indices {
            if bar < half, let asked = parts[index].instrument, let found = InstrumentCatalog.repair(asked, role: .harmony), late.contains(found.entry.id) { parts[index].instrument = nil }
            bar += parts[index].bars
        }
        return parts
    }

    /// The tracks that wait: they come in with the first part of the second half that leaves them time to be heard, else with a bar in the middle of
    /// the part that goes over it, and play in every part from there on.
    static func enterLate(_ project: inout Project, tracks: Set<UUID>) {
        let half = (project.length / 2 + barTicks - 1) / barTicks * barTicks, end = project.length
        guard !tracks.isEmpty, half < end else { return }
        let time = min(8 * barTicks, end / 4), entry = project.sections.map(\.start).first { $0 >= half && end - $0 >= time } ?? half
        for index in project.sections.indices {
            let section = project.sections[index]
            if section.start + section.length <= entry { rest(Array(tracks), in: index, of: &project) } else { wake(Array(tracks), in: index, of: &project) }
        }
        for index in project.tracks.indices where tracks.contains(project.tracks[index].id) {
            if let section = project.sections.first(where: { $0.start < entry && $0.start + $0.length > entry }) {
                var pattern = Arrangement.materialize(project, track: project.tracks[index], section: section)
                pattern.notes = (pattern.notes ?? []).filter { $0.tick >= entry - section.start }
                BeatMachine.place(pattern, on: index, section: section, in: &project)
            }
            let bars = (entry / barTicks)...(end / barTicks - 1)
            if MelodyWriting.notes(project, track: index, bars: bars).isEmpty { MelodyWriting.write(MelodyWriting.line(for: index, bars: bars, in: project), track: index, bars: bars, in: &project) }
        }
    }
}
