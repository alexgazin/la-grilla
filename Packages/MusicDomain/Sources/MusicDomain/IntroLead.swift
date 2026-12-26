import Foundation

// MARK: - 73 · "Start with a handpan" (the musician's feedback on generated songs)
//
// "The prompt says the song starts with a handpan, but the piano plays": a song has one sound per track for the whole
// song, so an instrument the words ask for only at the start had no place: it was either dropped for the band's own
// sound or, when it took the chord track, played under the whole song. Now a request that opens with an instrument
// ("start with a handpan, then a rock band", «начни с хэндпана») gives that instrument the intro, played as an
// arpeggio over the intro's chords on a track of its own, while the other tracks rest in the intro and come in after
// it. (74: the figure comes from a seeded bank of orders, rates and articulations that suits the instrument's family.) The words are read by the app, so the intro does not depend on what Claude happens to choose.
public enum IntroLead {
    /// An instrument the request opens with.
    public struct Request: Equatable, Sendable {
        /// The catalog id.
        public var id: String
        /// The request's words (`InstrumentRequest.words`) that name it, an opener and the instrument.
        var phrase: Range<Int>
        /// 84 · «Начни с хэндпана, потом барабаны и контрабас»: nobody else is named to play the chords, so the instrument opens the song alone and
        /// goes on when the others come in.
        var stays = false
    }

    /// Words that open a request's first part (prefix match): "start with", "begins with", "intro on", «начни с», «открывает».
    static let openers = ["start", "begin", "open", "intro", "нач", "откр", "вступлен", "интро"]
    /// 84 · «Сначала только хэндпан, потом группа», "first the handpan, then the band": the opening, when a "then" follows.
    static let firsts: Set<String> = ["first", "firstly", "сначала", "сперва", "поначалу", "вначале"]
    /// The openers that are nouns, so the instrument may stand before them ("handpan intro").
    static let nouns = ["intro", "вступлен", "интро"]
    /// How many words after an opener may come before the instrument ("start the song with a soft").
    static let reach = 5
    /// Words that end the phrase: the instrument after them is another part's.
    static let ends: Set<String> = ["then", "after", "later", "потом", "затем", "после", "далее", "дальше"]

    /// The instrument the words open with, or nil. An instrument the words also name somewhere else is wanted for the whole
    /// song, so it is no intro (nil).
    public static func parse(_ text: String) -> Request? {
        // 84: a gong at the start opens the song by itself, it plays no intro (`NamedTextures`).
        let words = InstrumentRequest.words(text), readings = InstrumentRequest.readings(words).filter { !NamedTextures.isStruck($0.entry.id) }
        guard var request = opening(words, readings) else { return nil }
        request.stays = stays(request, words, readings)
        return request
    }

    /// Whether the instrument goes on after the intro: the words name drums, a bass or a band to join it, and no other instrument for the chords
    /// nor a style whose band plays without it ("start with a handpan, then a rock band").
    private static func stays(_ request: Request, _ words: [String], _ readings: [InstrumentRequest.Reading]) -> Bool {
        let bands: Set<String> = ["band", "everyone", "everybody", "everything", "rest", "trio", "quartet", "группа", "бэнд", "бенд", "все", "остальные", "ансамбль", "трио", "квартет"]
        let joined = words.indices.contains { index in
            !request.phrase.contains(index) && (InstrumentRequest.isBassWord(words[index]) || InstrumentRequest.isBeatWord(words[index]) || bands.contains(words[index])) && !InstrumentRequest.negated(words, at: index)
        } || readings.contains { !$0.negated && ($0.entry.isKit || $0.entry.family == .bass) }
        guard !readings.contains(where: { !$0.negated && $0.entry.id != request.id && playsChords($0.entry) }) else { return false }
        let rest = words.enumerated().filter { !request.phrase.contains($0.offset) }.map(\.element).joined(separator: " ")
        guard let band = StyleBand.band(for: rest) else { return joined && [nil, .acoustic, .world].contains(RulesBackingComposer.styleGenre(rest)) }
        // A band that lives on it («Manu Delago, во вступлении только хэндпан») goes on with it; another one that has it does where a band is named.
        if band.chords.first == .instrument(request.id) { return true }
        return joined && (band.chords + band.lead).contains(.instrument(request.id))
    }

    /// An instrument that carries a song's chords by itself: keys, guitars, mallets, a handpan, sections; a trumpet or a flute sings over them.
    static func playsChords(_ entry: InstrumentEntry) -> Bool {
        !entry.isKit && entry.roles.contains(.harmony) && (![.bass, .woodwinds, .brass, .strings].contains(entry.family) || ["strings-ensemble", "brass-section"].contains(entry.id))
    }

    private static func opening(_ words: [String], _ readings: [InstrumentRequest.Reading]) -> Request? {
        func word(_ index: Int) -> String { words.indices.contains(index) ? words[index] : "" }
        func elsewhere(_ reading: InstrumentRequest.Reading) -> Bool { readings.contains { $0.entry.id == reading.entry.id && $0.index != reading.index } }
        // 84: "a handpan in the intro", «соло хэндпан в начале», "only the piano at the start".
        for reading in readings where !reading.negated && !reading.entry.isKit && reading.entry.family != .bass {
            var next = reading.index + reading.length
            if ["alone", "only", "solo", "соло", "только", "один", "одна"].contains(word(next)) { next += 1 }
            guard ["in", "at", "during", "for", "в", "во", "на"].contains(word(next)) else { continue }
            next += 1
            while ["the", "its", "самом", "a"].contains(word(next)) { next += 1 }
            if ["intro", "start", "beginning", "opening", "вступлен", "интро", "начал"].contains(where: { word(next).hasPrefix($0) }), !["of", "with", "с"].contains(word(next + 1)) {
                return elsewhere(reading) ? nil : Request(id: reading.entry.id, phrase: reading.index..<(next + 1))
            }
        }
        // 84: "first only the handpan, then the band".
        for index in words.indices where firsts.contains(words[index]) {
            guard let then = words[index...].firstIndex(where: { ends.contains($0) }),
                  let reading = readings.first(where: { $0.index > index && $0.index <= index + reach && $0.index < then && !$0.negated && !$0.entry.isKit && $0.entry.family != .bass }) else { continue }
            return elsewhere(reading) ? nil : Request(id: reading.entry.id, phrase: index..<(reading.index + reading.length))
        }
        for (index, word) in words.enumerated() where openers.contains(where: { word.hasPrefix($0) }) {
            // "handpan intro", «хэндпан вступление»: the instrument stands right before the noun.
            if nouns.contains(where: { word.hasPrefix($0) }),
               let before = readings.first(where: { $0.index + $0.length == index && !$0.negated && !$0.entry.isKit }),
               !readings.contains(where: { $0.entry.id == before.entry.id && $0.index != before.index }) {
                return Request(id: before.entry.id, phrase: before.index..<index)
            }
            var step = index + 1
            while step < words.count, step <= index + reach {
                let next = words[step]
                if ends.contains(next) || (InstrumentRequest.isPunctuation(next) && next != ",") { break }
                if let reading = readings.first(where: { $0.index == step && !$0.negated && !$0.entry.isKit }) {
                    let others = readings.filter { $0.entry.id == reading.entry.id && $0.index != reading.index }
                    if !others.isEmpty { return nil }
                    return Request(id: reading.entry.id, phrase: index..<(reading.index + reading.length))
                }
                step += 1
            }
        }
        return nil
    }

    /// The words with the instrument's own words taken out, so the band is read without it ("start with, then rock").
    public static func removing(_ request: Request, from text: String) -> String {
        let words = InstrumentRequest.words(text)
        let named = words.indices.filter { request.phrase.contains($0) && InstrumentRequest.readings([words[$0]]).first?.entry.id == request.id }
        return words.enumerated().filter { !named.contains($0.offset) }.map(\.element).joined(separator: " ")
    }

    // MARK: 74 · a bank of arpeggio figures

    /// One sounding cell of an order: the tone indices that sound together (a chord's tones from the low one up), how many
    /// slots of the rate it lasts, and whether the tones roll (stagger) rather than sound at once.
    struct Cell: Equatable {
        var tones: [Int]; var span = 1; var roll = false
        init(_ tones: [Int], span: Int = 1, roll: Bool = false) { self.tones = tones; self.span = span; self.roll = roll }
    }

    /// The order the chord's tones are played in (the tone indices are clamped to the chord's tones).
    enum Order: Int, CaseIterable, Sendable {
        case up, down, upDown, skip, broken, pedal, ostinato34, thumbBass, rolled, sparse, melodic, wave, alternating, padHold

        var cycle: [Cell] {
            func line(_ indices: [Int]) -> [Cell] { indices.map { Cell([$0]) } }
            switch self {
            case .up: return line([0, 1, 2, 3])
            case .down: return line([3, 2, 1, 0])
            case .upDown: return line([0, 1, 2, 3, 2, 1])
            case .skip: return line([0, 2, 1, 3, 2, 4])
            case .broken: return line([0, 3, 1, 3, 2, 3])
            case .pedal: return line([0, 1, 0, 2, 0, 3, 0, 2])
            case .ostinato34: return line([0, 2, 3])
            case .thumbBass: return line([0, 3, 2, 3, 1, 3, 2, 3])
            case .rolled: return [Cell([0, 1, 2, 3], span: 4, roll: true), Cell([1, 2, 3], span: 4, roll: true)]
            case .sparse: return [Cell([0], span: 4), Cell([2], span: 4), Cell([3], span: 4), Cell([1], span: 4)]
            case .melodic: return [Cell([2], span: 2), Cell([3], span: 1), Cell([4], span: 1), Cell([3], span: 2), Cell([1], span: 2)]
            case .wave: return line([0, 1, 2, 3, 4, 3, 2, 1])
            case .alternating: return [Cell([0]), Cell([1, 2, 3]), Cell([0]), Cell([1, 2, 3])]
            case .padHold: return [Cell([0, 1, 2], span: 8), Cell([1, 2, 3], span: 8)]
            }
        }
    }

    /// How fast the figure moves: a slot is a quarter, an eighth or a sixteenth.
    enum Rate: Int, CaseIterable, Sendable {
        case quarter, eighth, sixteenth
        var ticks: Int { switch self { case .quarter: ppq; case .eighth: ppq / 2; case .sixteenth: ppq / 4 } }
    }

    /// How the notes are joined.
    enum Articulation: Int, CaseIterable, Sendable { case legato, detached, accented }

    /// An order, a rate and an articulation: one figure of the bank.
    struct Style: Equatable, Sendable {
        var order: Order, rate: Rate, articulation: Articulation
        /// The figure every earlier build played.
        static let legacy = Style(order: .upDown, rate: .eighth, articulation: .legato)
        /// A family's loudness offset: pads and bowed strings sit softer, plucked and struck sounds stand out.
        var loudness = 0
    }

    /// The figure of an instrument at a tempo: a pure function of the seed. Seed 0 is the original arpeggio.
    static func style(seed: UInt64, family: InstrumentFamily?, bpm: Double) -> Style {
        guard seed != 0, let family else { return .legacy }
        let orders: [Order], rates: [Rate], arts: [Articulation]
        var loudness = 0
        switch family {
        case .woodwinds, .brass:   // a slow melodic line of chord tones
            orders = [.melodic, .sparse, .up, .down, .melodic, .upDown, .skip, .wave, .broken]; rates = [.quarter, .eighth]; arts = [.legato, .legato, .detached]; loudness = -4
        case .strings, .voices:
            orders = [.melodic, .sparse, .padHold, .rolled, .melodic, .down, .up, .wave, .skip]; rates = [.quarter, .eighth]; arts = [.legato, .legato, .detached]; loudness = -6
        case .guitar:   // fingerpicking
            orders = [.thumbBass, .pedal, .broken, .alternating, .ostinato34, .upDown, .rolled, .thumbBass]; rates = [.eighth, .eighth, .sixteenth, .quarter]; arts = [.detached, .legato, .accented]
        case .keys:
            orders = [.upDown, .broken, .pedal, .alternating, .rolled, .padHold, .ostinato34, .skip, .wave]; rates = [.eighth, .quarter, .sixteenth]; arts = [.legato, .detached, .accented]; loudness = -2
        case .synth:
            orders = [.padHold, .up, .pedal, .wave, .rolled, .ostinato34, .sparse, .upDown]; rates = [.eighth, .quarter, .sixteenth]; arts = [.legato, .legato, .detached]; loudness = -4
        default:   // handpan, kalimba, harp, marimba and the rest of the plucked and struck sounds arpeggiate
            orders = [.up, .down, .upDown, .skip, .broken, .pedal, .ostinato34, .wave, .rolled, .sparse, .thumbBass, .alternating]
            rates = [.eighth, .quarter, .sixteenth]; arts = [.legato, .detached, .accented]
        }
        // A sixteenth needs room: only at a slow tempo. A fast one keeps to eighths and quarters.
        let allowed = rates.filter { $0 != .sixteenth || bpm <= 96 }
        let familyCode = UInt64(family.rawValue.utf8.reduce(0) { Int($0) &* 31 &+ Int($1) } & 0xffff)
        let base = DistortedGuitar.mix(seed, familyCode)
        return Style(order: orders[Int(DistortedGuitar.mix(base, 1) % UInt64(orders.count))],
                     rate: allowed[Int(DistortedGuitar.mix(base, 2) % UInt64(allowed.count))],
                     articulation: arts[Int(DistortedGuitar.mix(base, 3) % UInt64(arts.count))], loudness: loudness)
    }

    /// The arpeggio the intro instrument plays over one chord, in ticks from the part's start.
    static func arpeggio(_ chord: Chord, from start: Int, to end: Int, range: ClosedRange<Int>, style: Style = .legacy) -> [NoteEvent] {
        let slot = style.rate.ticks
        // The chord's tones from a root near the middle of the instrument, up to two octaves.
        var base = 48 + ((chord.root - 48) % 12 + 12) % 12
        while base < range.lowerBound { base += 12 }
        while base + 12 > range.upperBound, base - 12 >= range.lowerBound { base -= 12 }
        var tones = Set(chord.effectiveIntervals.map { $0 % 12 }).sorted().map { base + $0 }
        tones += tones.map { $0 + 12 }
        tones = tones.filter { range.contains($0) }.sorted()
        guard tones.count >= 3 else { return [] }
        let cycle = style.order.cycle
        let (accentLow, accentHigh): (Int, Int)
        switch style.articulation {
        case .legato: (accentLow, accentHigh) = (78, 64)
        case .detached: (accentLow, accentHigh) = (82, 68)
        case .accented: (accentLow, accentHigh) = (96, 66)
        }
        var notes: [NoteEvent] = []
        var tick = start, position = 0
        while tick < end {
            let cell = cycle[position % cycle.count]
            let accent = style.order == .ostinato34 ? position % cycle.count == 0 : (tick % barTicks) % (2 * ppq) == 0
            let span = cell.span
            let factor: Double = switch style.articulation {
            case .legato: span == 1 ? 1.8 : 1.0
            case .detached: 0.5
            case .accented: 0.9
            }
            let length = max(1, min(Int(Double(slot * span) * factor), end - tick))
            let velocity = max(1, min(127, (accent ? accentLow : accentHigh) + style.loudness))
            for (offset, index) in cell.tones.enumerated() {
                let stagger = cell.roll ? min(slot / 4, 70) * offset : 0
                let at = tick + stagger
                guard at < end else { continue }
                notes.append(NoteEvent(tick: at, duration: max(1, min(length - stagger, end - at)), pitch: tones[min(index, tones.count - 1)], velocity: velocity))
            }
            tick += slot * span
            position += 1
        }
        // A pitch never sounds twice at once: a note lets go where the same pitch comes again.
        for index in notes.indices {
            if let next = notes[(index + 1)...].filter({ $0.pitch == notes[index].pitch && $0.tick > notes[index].tick }).map(\.tick).min() {
                notes[index].duration = max(1, min(notes[index].duration, next - notes[index].tick))
            }
        }
        return notes
    }

    /// 84 · The instrument plays the whole song: in the intro the others rest.
    static func openAlone(_ project: inout Project, request: Request, only: Set<UUID>? = nil) {
        guard let track = project.tracks.firstIndex(where: { $0.studioSound == request.id && $0.role != .drums }),
              let section = project.sections.first(where: { StyleHarmony.kind(of: $0.name) == .intro }) ?? project.sections.first, only?.contains(section.id) ?? true else { return }
        let player = project.tracks[track].id
        let others = project.tracks.filter { $0.id != player && $0.guideVoice == nil && $0.id != ClickTrack.id }.map(\.id)
        try? BackingEditor.update([section.id], in: &project) { backing in
            let resting = (backing.restingTracks ?? []).filter { $0 != player }
            backing.restingTracks = resting + others.filter { !resting.contains($0) }
        }
    }

    /// Plays the intro on the requested instrument. Returns true when it did. The first part named like an intro (else the
    /// first part) is the intro; `only` limits it to the parts this backing wrote; the other tracks rest in it.
    @discardableResult
    public static func perform(_ project: inout Project, request: Request, only: Set<UUID>? = nil, seed: UInt64 = 0) -> Bool {
        guard let entry = InstrumentCatalog.entry(request.id), !entry.isKit, project.tracks.count < 8,
              let harmony = project.tracks.firstIndex(where: { $0.role == .harmony }) else { return false }
        guard let sectionIndex = project.sections.firstIndex(where: { StyleHarmony.kind(of: $0.name) == .intro })
                ?? (project.sections.isEmpty ? nil : 0) else { return false }
        let section = project.sections[sectionIndex]
        if let only, !only.contains(section.id) { return false }
        let chords = Arrangement.harmony(project, section: section).filter { $0.duration > 0 }
        guard !chords.isEmpty else { return false }
        let range = entry.comfortable ?? entry.range
        let style = style(seed: seed, family: entry.family, bpm: project.bpm)
        var events: [NoteEvent] = []
        for event in chords {
            events += arpeggio(event.chord, from: event.tick, to: min(section.length, event.tick + event.duration), range: range, style: style)
        }
        guard !events.isEmpty else { return false }
        // A track of its own, in the sound of the request (a copy of the chord track, as the guitar's riff is).
        var line = project.tracks[harmony]
        line.id = UUID(); line.role = .melody; line.name = trackName; line.clips = []
        line.locked = nil; line.solo = false; line.mutedPads = nil; line.studioKitOwnPads = nil; line.guideVoice = nil
        line.pluginFreeze = nil; line.instrumentPlugin = nil; line.glide = nil
        line.studioSound = entry.id; line.synth = nil
        project.tracks.append(line)
        let track = project.tracks.count - 1
        BeatMachine.place(Pattern(length: section.length, notes: events), on: track, section: section, in: &project)
        // Everything else rests in the intro: the band comes in after it.
        let resting = project.tracks.indices.filter { $0 != track && project.tracks[$0].guideVoice == nil && project.tracks[$0].id != ClickTrack.id }
            .map { project.tracks[$0].id }
        try? BackingEditor.update([section.id], in: &project) { backing in
            backing.restingTracks = (backing.restingTracks ?? []) + resting.filter { !(backing.restingTracks ?? []).contains($0) }
        }
        return true
    }

    /// The track the intro instrument plays on.
    public static let trackName = "Intro"
}
