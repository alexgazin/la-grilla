import Foundation

// MARK: - 60 · Session players 2.0: the engine (architect A7; group R)
//
// One deterministic pass over the compiled notes of the parts that have players, in `Compiler.notes`
// after `BackingRender` and before `shapeDrums`. Every random choice comes from `FeelDice` (the
// track's identity, the absolute tick and the pitch), so live playback, a whole-song export and a
// fragment export hear the same band. A neutral player leaves its notes exactly as they were: the
// order of untouched notes is kept and nothing is added.
//
// | Axis | Drums | Bass | Keys (the chord track) |
// |---|---|---|---|
// | intensity | velocity ±12; 16th hats and a crash on the part's start at ≥ 0.75; open hats at 1; thinner hats ≤ 0.25 | velocity ±12; octave doubling on downbeats at 1 | the part's version one or two steps calmer or denser, re-rendered by `BackingRender`; velocity ±8 |
// | complexity | syncopated kicks (by genre) and ghost snares at ≥ 0.75; hat accents above 0.5; ≤ 0.25 no ghosts or 16th kicks; 0 kick and snare on beats | ≤ 0.25 quarters, 0 held roots; 0.75 diatonic approach notes; 1 chromatic approaches | ≤ 0.25 triads only; 0.75 sevenths in the scale; 1 add9 and anticipations an eighth early |
// | fills | 8-bar (few), 4-bar (some), plus every part end (many): 8th snare → 16th roll → tom run → kick-snare-tom | a pickup into the next root | a pickup arpeggio |
//
// Room for the vocal (`vocalSpace`, per role `PlayerAxes.room`): under sung spans hats lose 8 velocity
// (14 strong) with no crash and no open hats, fills are suppressed, the bass plays softer, the keys
// drop one density step and the voices above the vocal's register. In gaps of at least a beat the
// keys answer with a pickup, and in gaps of two beats the drums answer with a one-beat fill.
enum SessionPlayersEngine {
    static let step = barTicks / 16
    static let beat = barTicks / 4
    static let eighth = barTicks / 8
    /// Below this a snare, clap or rim hit is a ghost note (the beat machine writes ghosts at 54).
    static let ghostVelocity = 60

    struct Part {
        let section: Section
        let players: SessionPlayers
        var range: Range<Int> { section.start..<(section.start + section.length) }
    }

    struct Context {
        let project: Project
        let spans: [Range<Int>]
        let roles: [TrackRole]
        let timeline: [ChordTones.Span]
        let scale: Set<Int>

        init(project: Project, spans: [Range<Int>]) {
            self.project = project
            self.spans = SessionPlayersEngine.merge(spans)
            roles = project.tracks.map(\.role)
            timeline = ChordTones.timeline(project)
            scale = project.pitchClasses
        }

        func role(_ note: CompiledNote) -> PlayerRole? {
            guard roles.indices.contains(note.track) else { return nil }
            switch roles[note.track] {
            case .drums: return note.pad >= 0 ? .drums : nil
            case .bass: return note.pad < 0 ? .bass : nil
            case .harmony: return note.pad < 0 ? .harmony : nil
            default: return nil
            }
        }
        func sung(_ tick: Int) -> Bool { spans.contains { $0.contains(tick) } }
        func overlapsSung(_ range: Range<Int>) -> Bool { spans.contains { $0.overlaps(range) } }
        func chord(at tick: Int) -> Chord? { ChordTones.span(at: tick, in: timeline)?.chord }
        func inScale(_ pitch: Int) -> Bool { scale.contains(((pitch % 12) + 12) % 12) }
        var drumsTrack: Int? { roles.firstIndex(of: .drums) }
        var bassTrack: Int? { roles.firstIndex(of: .bass) }
        var harmonyTrack: Int? { roles.firstIndex(of: .harmony) }
        func dice(_ track: Int?) -> FeelDice {
            guard let track, project.tracks.indices.contains(track) else { return FeelDice(base: 0x60) }
            return FeelDice(track: project.tracks[track].id)
        }
    }

    // MARK: Entry

    static func apply(_ notes: [CompiledNote], project: Project, vocalSpans: [Range<Int>]) -> [CompiledNote] {
        let parts = project.sections.compactMap { section in section.backing?.players.map { Part(section: section, players: $0) } }
        guard parts.contains(where: { part in PlayerRole.allCases.contains { !part.players.isNeutral($0) } }) else { return notes }
        let context = Context(project: project, spans: vocalSpans)
        var result = keysDensity(notes, parts: parts, context: context)
        for part in parts where !part.players.isNeutral(.drums) && part.players.frozen?.contains(.drums) != true {
            result = drums(result, part: part, context: context)
        }
        for part in parts where !part.players.isNeutral(.harmony) && part.players.frozen?.contains(.harmony) != true {
            result = keys(result, part: part, context: context)
        }
        for part in parts where !part.players.isNeutral(.bass) && part.players.frozen?.contains(.bass) != true {
            result = bass(result, part: part, context: context)
        }
        for part in parts where !(part.players.frozen ?? []).isEmpty {
            result = silence(result, roles: Set(part.players.frozen ?? []), part: part, context: context)
        }
        return result
    }

    // MARK: Shared helpers

    /// Merged, sorted spans (touching spans join).
    static func merge(_ spans: [Range<Int>]) -> [Range<Int>] {
        var merged: [Range<Int>] = []
        for span in spans.filter({ !$0.isEmpty }).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, span.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else { merged.append(span) }
        }
        return merged
    }

    static func clamp(_ velocity: Int) -> Int { min(127, max(1, velocity)) }

    /// The sixteenth of the bar a tick starts on (only meaningful on the grid).
    static func stepInBar(_ tick: Int) -> Int { (tick % barTicks) / step }

    /// Where a fill or pickup goes: the ends of 8-bar (few) or 4-bar (some, many) phrases counted
    /// from the part's start, and the part's end too for many.
    static func phraseEnds(_ range: Range<Int>, _ amount: FillAmount?) -> [Int] {
        guard let amount, amount != .none else { return [] }
        let phrase = (amount == .few ? 8 : 4) * barTicks
        var ends = Array(stride(from: range.lowerBound + phrase, through: range.upperBound, by: phrase))
        if amount == .many, ends.last != range.upperBound { ends.append(range.upperBound) }
        return ends
    }

    /// The gaps after each sung phrase inside a part: from the phrase's end to the next phrase (or the part's end).
    static func gaps(_ range: Range<Int>, context: Context) -> [Range<Int>] {
        let inside = context.spans.filter { $0.overlaps(range) }
        return inside.enumerated().compactMap { index, span in
            let start = span.upperBound
            let end = min(range.upperBound, index + 1 < inside.count ? inside[index + 1].lowerBound : range.upperBound)
            return start < end && start >= range.lowerBound ? start..<end : nil
        }
    }

    /// Notes of a role in a part keep their order; `transform` returns nil to drop one.
    static func map(_ notes: [CompiledNote], where match: (CompiledNote) -> Bool, _ transform: (CompiledNote) -> CompiledNote?) -> [CompiledNote] {
        notes.compactMap { note in match(note) ? transform(note) : note }
    }

    /// Cuts notes of a track that sound into `tick` from before it, so a new note there is clean.
    static func trim(_ notes: inout [CompiledNote], track: Int, at tick: Int, from start: Int = Int.min) {
        for index in notes.indices where notes[index].track == track && notes[index].tick < tick && notes[index].tick >= start
            && notes[index].tick + notes[index].duration > tick {
            notes[index].duration = max(1, tick - notes[index].tick)
        }
    }

    // MARK: Drums

    /// Positions (sixteenths) a busier drummer adds kicks on, by the part's beat style.
    static func kickVocabulary(_ genre: BeatPreset.Genre?) -> [Int] {
        switch genre {
        case .trap?, .drill?, .phonk?, .bass?: [3, 7, 10, 11, 14]
        case .house?, .techno?, .garage?: [14, 6, 10]
        case .boomBap?, .lofi?, .westCoast?, .jazz?: [7, 10, 14, 3]
        case .funk?, .rnb?, .afro?, .reggaeton?: [3, 6, 11, 14]
        case .rock?, .pop?, .synthwave?: [7, 10, 14]
        default: [7, 10, 14, 3, 6]
        }
    }

    static func drums(_ input: [CompiledNote], part: Part, context: Context) -> [CompiledNote] {
        guard let drumsTrack = context.drumsTrack else { return input }
        let players = part.players, axes = players.axes(.drums), range = part.range
        let complexity = axes.complexity, intensity = axes.intensity
        let track = context.project.tracks[drumsTrack]
        let dice = context.dice(drumsTrack)
        let pieces = players.kitPieces.map(Set.init)
        // 64: what the drummer adds plays pads the recorded kit has (`RecordedKits.padMap`).
        let kitPad = RecordedKits.padMap(for: track)
        func allowed(_ pad: Int) -> Bool { !track.isPadMuted(pad) && (pieces?.contains(pad) ?? true) }
        func inPart(_ note: CompiledNote) -> Bool { note.track == drumsTrack && note.pad >= 0 && range.contains(note.tick) }
        func hit(_ tick: Int, _ pad: Int, _ velocity: Int) -> CompiledNote {
            CompiledNote(tick: tick, duration: 120, pitch: Compiler.drumMap[kitPad[pad]], velocity: clamp(velocity), track: drumsTrack, pad: kitPad[pad], instrument: 1)
        }
        var notes = input
        // 1 · Kit pieces: only the chosen pads play.
        if let pieces { notes.removeAll { inPart($0) && !pieces.contains($0.pad) } }
        guard notes.contains(where: inPart) else { return notes }
        // 84: a tabla's or a darbuka's cycle has its own ghost strokes and turns: no kick, hat or fill joins it, it only gets softer or louder.
        if HandDrums.plays(part.section, in: context.project) {
            let delta = Int(((intensity - 0.5) * 24).rounded())
            return delta == 0 ? notes : map(notes, where: inPart) { note in var shaped = note; shaped.velocity = clamp(note.velocity + delta); return shaped }
        }

        // 2 · A simpler drummer: no ghost notes, no sixteenth kicks; at 0, kick and snare on the beats.
        let ghostsOff = players.ghostNotes == false || (players.ghostNotes == nil && complexity <= 0.25)
        let ghostsOn = players.ghostNotes == true || (players.ghostNotes == nil && complexity >= 0.75)
        if ghostsOff || complexity < 0.5 {
            notes.removeAll { note in
                guard inPart(note) else { return false }
                if ghostsOff, note.velocity < ghostVelocity, [1, 4, 5].contains(note.pad) { return true }
                guard note.tick % step == 0 else { return false }
                let position = stepInBar(note.tick)
                if complexity <= 0.25, note.pad == 0, position % 2 == 1 { return true }
                if complexity <= 0.125 {
                    if [0, 1, 4].contains(note.pad), position % 4 != 0 { return true }
                    if [2, 3].contains(note.pad), position % 2 == 1 { return true }
                }
                return false
            }
        }

        // 3 · A busier drummer: syncopated kicks, ghost snares, accented hats.
        if complexity > 0.5 || ghostsOn {
            let genre = part.section.backing?.rhythm.flatMap(BeatPreset.preset)?.genre
            var added: [CompiledNote] = []
            for bar in stride(from: range.lowerBound / barTicks * barTicks, to: range.upperBound, by: barTicks) {
                let barNotes = notes.filter { inPart($0) && $0.tick >= bar && $0.tick < bar + barTicks }
                let positions = { (pads: Set<Int>) in Set(barNotes.filter { pads.contains($0.pad) && $0.tick % step == 0 }.map { stepInBar($0.tick) }) }
                if complexity >= 0.75, allowed(0) {
                    let kicks = barNotes.filter { $0.pad == 0 }
                    if !kicks.isEmpty {
                        let taken = positions([0])
                        let free = kickVocabulary(genre).filter { position in
                            !taken.contains(position) && !taken.contains(position - 1) && !taken.contains(position + 1) && range.contains(bar + position * step)
                        }
                        let ranked = free.sorted { dice.unit(tick: bar + $0 * step, pitch: 36, salt: 21) < dice.unit(tick: bar + $1 * step, pitch: 36, salt: 21) }
                        let velocity = kicks.map(\.velocity).sorted()[kicks.count / 2] * 85 / 100
                        for position in ranked.prefix(complexity >= 0.875 ? 2 : 1) { added.append(hit(bar + position * step, 0, velocity)) }
                    }
                }
                if ghostsOn, allowed(1), barNotes.contains(where: { $0.pad == 1 || $0.pad == 4 }) {
                    let taken = positions([1, 4, 5])
                    let free = [3, 7, 9, 11, 15].filter { !taken.contains($0) && range.contains(bar + $0 * step) }
                    let ranked = free.sorted { dice.unit(tick: bar + $0 * step, pitch: 38, salt: 22) < dice.unit(tick: bar + $1 * step, pitch: 38, salt: 22) }
                    for position in ranked.prefix(complexity >= 0.875 ? 3 : 2) {
                        let tick = bar + position * step
                        added.append(hit(tick, 1, 25 + Int(dice.unit(tick: tick, pitch: 38, salt: 23) * 20)))
                    }
                }
            }
            if complexity > 0.5 {
                let accent = Int(((complexity - 0.5) * 16).rounded())
                notes = map(notes, where: { inPart($0) && $0.pad == 2 && $0.tick % step == 0 }) { note in
                    var shaped = note
                    let position = stepInBar(note.tick)
                    if position % 4 == 0 { shaped.velocity = clamp(note.velocity + accent) } else if position % 2 == 1 { shaped.velocity = clamp(note.velocity - accent) }
                    return shaped
                }
            }
            notes += added
        }

        // 4 · Intensity: velocity, then hats and cymbals.
        if intensity != 0.5 {
            let delta = Int(((intensity - 0.5) * 24).rounded())
            notes = map(notes, where: inPart) { note in
                var shaped = note; shaped.velocity = clamp(note.velocity + (note.velocity < ghostVelocity ? delta / 2 : delta)); return shaped
            }
            if intensity >= 0.75 {
                let hats = Set(notes.filter { inPart($0) && $0.pad == 2 }.map(\.tick))
                if allowed(2) {
                    for tick in hats.sorted() where tick % (2 * step) == 0 && !hats.contains(tick + step) && range.contains(tick + step) {
                        let velocity = notes.first { inPart($0) && $0.pad == 2 && $0.tick == tick }?.velocity ?? 90
                        notes.append(hit(tick + step, 2, velocity * 6 / 10))
                    }
                }
                if allowed(9), !notes.contains(where: { $0.track == drumsTrack && $0.pad == 9 && $0.tick == range.lowerBound }) {
                    notes.append(hit(range.lowerBound, 9, 100 + delta))
                }
            }
            if intensity >= 0.875, allowed(3) {
                notes = map(notes, where: { inPart($0) && $0.pad == 2 && $0.tick % step == 0 && stepInBar($0.tick) == 14 && (($0.tick - range.lowerBound) / barTicks) % 2 == 1 }) { note in
                    var open = note; open.pad = kitPad[3]; open.pitch = Compiler.drumMap[kitPad[3]]; return open
                }
            }
            if intensity <= 0.25 {
                notes.removeAll { note in
                    guard inPart(note), note.tick % step == 0 else { return false }
                    let position = stepInBar(note.tick)
                    if note.pad == 2, position % 2 == 1 { return true }
                    if intensity <= 0.125, note.pad == 2, position % 4 != 0 { return true }
                    if intensity <= 0.125, (11...15).contains(note.pad), position % 4 != 0 { return true }
                    return false
                }
            }
        }

        // 5 · Room for the vocal: softer hats, no crash, no open hats.
        let room = players.roomStrength(.drums)
        if let room, !context.spans.isEmpty {
            let cut = room == .strong ? 14 : 8
            notes = map(notes, where: { inPart($0) && context.sung($0.tick) }) { note in
                if note.pad == 9 { return nil }
                if room == .strong, [2, 3].contains(note.pad), note.tick % step == 0, stepInBar(note.tick) % 2 == 1 { return nil }
                var shaped = note
                if note.pad == 3 { shaped.pad = kitPad[2]; shaped.pitch = Compiler.drumMap[kitPad[2]] }
                if [2, 3].contains(note.pad) { shaped.velocity = clamp(note.velocity - cut) }
                return shaped
            }
        }

        // 6 · Fills at phrase ends (suppressed under the vocal).
        let fillComplexity = players.fills?.complexity ?? complexity
        let amount = players.fills?.amount
        let windowBeats = players.fills?.beats ?? (amount == .many || fillComplexity >= 0.75 ? 2 : 1)
        for end in phraseEnds(range, amount) {
            if end == range.upperBound, part.section.transition?.fill != nil || part.section.transition?.stop != nil { continue }
            let start = max(range.lowerBound, end - windowBeats * beat)
            guard start < end else { continue }
            if room != nil, context.overlapsSung(start..<end) { continue }
            fill(&notes, start: start, end: end, complexity: fillComplexity, track: drumsTrack, project: context.project, allowed: allowed)
        }

        // 7 · Answers: a one-beat fill in a vocal gap of two beats or more.
        if room != nil {
            for gap in gaps(range, context: context) where gap.count >= 2 * beat {
                let start = (gap.lowerBound + beat - 1) / beat * beat
                guard start + beat <= gap.upperBound else { continue }
                fill(&notes, start: start, end: start + beat, complexity: fillComplexity, track: drumsTrack, project: context.project, allowed: allowed)
            }
        }
        return notes
    }

    /// Replaces the drum hits of [start, end) (all but a kick on its first tick) with a fill:
    /// eighth snare → sixteenth roll → tom run → kick-snare-tom as `complexity` grows.
    static func fill(_ notes: inout [CompiledNote], start: Int, end: Int, complexity: Double, track: Int, project: Project, allowed: (Int) -> Bool) {
        var hits: [CompiledNote] = []
        let span = max(1, end - start)
        let kitPad = RecordedKits.padMap(for: project.tracks[track])
        func hit(_ tick: Int, _ pad: Int, _ velocity: Int) {
            guard allowed(pad) else { return }
            hits.append(CompiledNote(tick: tick, duration: 120, pitch: Compiler.drumMap[kitPad[pad]], velocity: clamp(velocity), track: track, pad: kitPad[pad], instrument: 1))
        }
        if complexity < 0.25 {
            for tick in stride(from: start, to: end, by: eighth) { hit(tick, 1, 72 + 36 * (tick - start) / span) }
        } else if complexity < 0.5 {
            hits = TransitionRender.fillHits(.snare, start: start, end: end, track: track, project: project).filter { allowed($0.pad) }
        } else if complexity < 0.75 {
            hits = TransitionRender.fillHits(.toms, start: start, end: end, track: track, project: project).filter { allowed($0.pad) }
        } else {
            let order = [0, 1, 8, 1, 7, 1, 6, 0]
            for (index, tick) in stride(from: start, to: end, by: step).enumerated() { hit(tick, order[index % order.count], 80 + 36 * (tick - start) / span) }
        }
        if hits.isEmpty {
            hits = TransitionRender.fillHits(.snare, start: start, end: end, track: track, project: project).filter { allowed($0.pad) }
        }
        guard !hits.isEmpty else { return }
        notes.removeAll { $0.track == track && $0.pad >= 0 && $0.tick >= start && $0.tick < end && !($0.pad == 0 && $0.tick == start) }
        notes += hits
    }

    // MARK: Keys: density from the part's version

    /// Steps the keys' intensity moves the part's version: −2…+2.
    static func energyShift(_ intensity: Double) -> Int {
        intensity <= 0.125 ? -2 : intensity <= 0.375 ? -1 : intensity < 0.625 ? 0 : intensity < 0.875 ? 1 : 2
    }

    static func shifted(_ energy: SectionEnergy, by steps: Int) -> SectionEnergy {
        let order: [SectionEnergy] = [.calm, .normal, .dense]
        let index = order.firstIndex(of: energy) ?? 1
        return order[min(2, max(0, index + steps))]
    }

    /// The keys of parts whose accompanist plays calmer or denser than the part's version: the chord
    /// track re-rendered by `BackingRender` with the moved version (one extra compile, no players).
    static func keysDensity(_ input: [CompiledNote], parts: [Part], context: Context) -> [CompiledNote] {
        let moved = parts.filter { part in
            part.players.frozen?.contains(.harmony) != true && energyShift(part.players.axes(.harmony).intensity) != 0
                && shifted(part.section.backing?.resolvedEnergy ?? .normal, by: energyShift(part.players.axes(.harmony).intensity)) != (part.section.backing?.resolvedEnergy ?? .normal)
        }
        guard !moved.isEmpty, context.harmonyTrack != nil else { return input }
        var copy = context.project
        for index in copy.sections.indices {
            copy.sections[index].transition = nil
            copy.sections[index].transpose = nil
            var backing = copy.sections[index].backing ?? SectionBacking()
            backing.players = nil
            if let part = moved.first(where: { $0.section.id == copy.sections[index].id }) {
                let energy = shifted(backing.resolvedEnergy, by: energyShift(part.players.axes(.harmony).intensity))
                backing.energy = energy == .normal ? nil : energy
            }
            copy.sections[index].backing = backing.stored
        }
        let rendered = Compiler.written(copy).filter { context.role($0) == .harmony }
        var notes = input
        for part in moved {
            let range = part.range
            notes = notes.compactMap { note in
                guard context.role(note) == .harmony else { return note }
                if range.contains(note.tick) { return nil }
                if note.tick < range.lowerBound, note.tick + note.duration > range.lowerBound { var cut = note; cut.duration = range.lowerBound - note.tick; return cut }
                return note
            }
            notes += rendered.filter { range.contains($0.tick) }.map { note in
                var cut = note; cut.duration = min(note.duration, range.upperBound - note.tick); return cut
            }
        }
        return notes
    }

    // MARK: Keys: velocity, voicing, pickups, room

    /// The chord's root, third and fifth pitch classes.
    static func triad(_ chord: Chord) -> Set<Int> {
        let root = ((chord.root % 12) + 12) % 12
        let intervals = chord.effectiveIntervals
        let third = intervals.first { $0 == 3 || $0 == 4 } ?? intervals.first { $0 == 2 || $0 == 5 } ?? 4
        let fifth = intervals.first { (6...8).contains($0) } ?? 7
        return [root, (root + third) % 12, (root + fifth) % 12]
    }

    /// Four sixteenths up the chord's tones in the middle register, ending at `end`.
    static func pickup(_ chord: Chord, end: Int, track: Int, velocity: Int) -> [CompiledNote] {
        let root = ((chord.root % 12) + 12) % 12
        let base = 60 + (root > 6 ? root - 12 : root)
        let tones = triad(chord).map { ($0 - root + 12) % 12 }.sorted()
        let pitches = tones.map { base + $0 } + [base + 12]
        return pitches.prefix(4).enumerated().map { index, pitch in
            CompiledNote(tick: end - beat + index * step, duration: step * 9 / 10, pitch: min(127, pitch), velocity: clamp(velocity + index * 4), track: track)
        }
    }

    static func keys(_ input: [CompiledNote], part: Part, context: Context) -> [CompiledNote] {
        guard let keysTrack = context.harmonyTrack else { return input }
        let players = part.players, axes = players.axes(.harmony), range = part.range
        func inPart(_ note: CompiledNote) -> Bool { context.role(note) == .harmony && range.contains(note.tick) }
        var notes = input
        guard notes.contains(where: inPart) else { return notes }
        // Velocity: continuous around the version the density step chose.
        let delta = Int(((axes.intensity - 0.5) * 16).rounded())
        if delta != 0 { notes = map(notes, where: inPart) { note in var shaped = note; shaped.velocity = clamp(note.velocity + delta); return shaped } }

        // Complexity: triads only (≤ 0.25), on the beats (0); sevenths (≥ 0.75), add9 and anticipations (1).
        let complexity = axes.complexity
        if complexity <= 0.25 {
            notes = map(notes, where: inPart) { note in
                guard let chord = context.chord(at: note.tick) else { return note }
                if !triad(chord).contains(((note.pitch % 12) + 12) % 12) { return nil }
                if complexity <= 0.125, note.tick % step == 0, stepInBar(note.tick) % 4 != 0, context.chord(at: note.tick - 1) == chord { return nil }
                return note
            }
        } else if complexity >= 0.75 {
            let groups = Dictionary(grouping: notes.filter(inPart), by: { [$0.track, $0.tick] }).filter { $0.value.count >= 3 }
            var added: [CompiledNote] = []
            for key in groups.keys.sorted(by: { $0[1] == $1[1] ? $0[0] < $1[0] : $0[1] < $1[1] }) {
                guard let group = groups[key], let chord = context.chord(at: key[1]), let top = group.map(\.pitch).max(), let low = group.map(\.pitch).min() else { continue }
                let root = ((chord.root % 12) + 12) % 12
                let present = Set(group.map { (($0.pitch % 12) + 12) % 12 })
                var colours: [Int] = []
                if present.isDisjoint(with: [(root + 10) % 12, (root + 11) % 12]),
                   let seventh = [10, 11].map({ (root + $0) % 12 }).first(where: { context.scale.contains($0) }) { colours.append(seventh) }
                if complexity >= 0.875, !present.contains((root + 2) % 12), context.scale.contains((root + 2) % 12) { colours.append((root + 2) % 12) }
                let duration = group.map(\.duration).min() ?? step
                let velocity = (group.map(\.velocity).min() ?? 80) - 4
                for colour in colours {
                    var pitch = top - ((top - colour) % 12 + 12) % 12
                    if pitch == top { pitch -= 12 }
                    if pitch < low { pitch += 12 }
                    guard pitch != top, (0...127).contains(pitch) else { continue }
                    added.append(CompiledNote(tick: key[1], duration: duration, pitch: pitch, velocity: clamp(velocity), track: key[0]))
                }
            }
            notes += added
            if complexity >= 0.875 {
                // Anticipations: a chord change on a downbeat comes an eighth early.
                let starts = Set(notes.filter { inPart($0) && $0.tick % barTicks == 0 && $0.tick > range.lowerBound }.map(\.tick))
                for tick in starts.sorted() {
                    guard let chord = context.chord(at: tick), context.chord(at: tick - 1) != chord else { continue }
                    let early = tick - eighth
                    trim(&notes, track: keysTrack, at: early)
                    notes = map(notes, where: { inPart($0) && $0.tick == tick }) { note in
                        var moved = note; moved.tick = early; moved.duration = note.duration + eighth; return moved
                    }
                }
            }
        }

        // Pickups into the next phrase.
        for end in phraseEnds(range, axes.fills) where end - beat >= range.lowerBound {
            guard let chord = context.chord(at: end - 1) else { continue }
            trim(&notes, track: keysTrack, at: end - beat)
            notes.removeAll { inPart($0) && $0.track == keysTrack && $0.tick >= end - beat && $0.tick < end }
            notes += pickup(chord, end: end, track: keysTrack, velocity: 70)
        }

        // Room for the vocal: one density step and nothing above the vocal's register.
        if let room = players.roomStrength(.harmony), !context.spans.isEmpty {
            let ceiling = room == .strong ? 67 : 72
            let cut = room == .strong ? 10 : 6
            let groups = Dictionary(grouping: notes.filter { inPart($0) && context.sung($0.tick) }, by: { [$0.track, $0.tick] })
            notes = map(notes, where: { inPart($0) && context.sung($0.tick) }) { note in
                if note.tick % step == 0, stepInBar(note.tick) % 4 != 0, context.chord(at: note.tick - 1) == context.chord(at: note.tick) { return nil }
                if note.pitch >= ceiling, (groups[[note.track, note.tick]] ?? []).filter({ $0.pitch < ceiling }).count >= 2 { return nil }
                var shaped = note; shaped.velocity = clamp(note.velocity - cut); return shaped
            }
            // Answers: a pickup in a vocal gap of a beat or more.
            for gap in gaps(range, context: context) where gap.count >= beat {
                let start = (gap.lowerBound + beat - 1) / beat * beat
                guard start + beat <= gap.upperBound, let chord = context.chord(at: start) else { continue }
                guard !notes.contains(where: { inPart($0) && $0.tick > start && $0.tick < start + beat }) else { continue }
                notes += pickup(chord, end: start + beat, track: keysTrack, velocity: 66)
            }
        }
        return notes
    }

    // MARK: Bass

    static func bass(_ input: [CompiledNote], part: Part, context: Context) -> [CompiledNote] {
        guard let bassTrack = context.bassTrack else { return input }
        let players = part.players, axes = players.axes(.bass), range = part.range
        func inPart(_ note: CompiledNote) -> Bool { context.role(note) == .bass && range.contains(note.tick) }
        var notes = input
        guard notes.contains(where: inPart) else { return notes }
        let complexity = axes.complexity, intensity = axes.intensity

        // Complexity down: quarters (≤ 0.25), held roots (0).
        if complexity <= 0.25 {
            let sorted = notes.filter(inPart).sorted { $0.tick < $1.tick }
            var kept: [CompiledNote] = []
            for note in sorted {
                let onBeat = note.tick % beat == 0
                if complexity <= 0.125 {
                    let barStart = note.tick % barTicks == 0
                    let change = kept.last.map { ($0.pitch % 12) != (note.pitch % 12) } ?? true
                    if barStart || change && onBeat { kept.append(note) }
                } else if onBeat || note.tick % step != 0 { kept.append(note) }
            }
            for index in kept.indices {
                let next = index + 1 < kept.count ? kept[index + 1].tick : min(range.upperBound, (kept[index].tick / barTicks + 1) * barTicks)
                let span = min(next, (kept[index].tick / barTicks + 1) * barTicks) - kept[index].tick
                kept[index].duration = max(kept[index].duration, max(30, span * 9 / 10))
            }
            notes.removeAll(where: inPart)
            notes += kept
        }

        // Complexity up: approach notes into the next bar's root.
        if complexity >= 0.75 {
            var added: [CompiledNote] = []
            for bar in stride(from: range.lowerBound + barTicks, through: range.upperBound, by: barTicks) {
                guard let target = notes.first(where: { context.role($0) == .bass && $0.tick == bar }) else { continue }
                let before = notes.filter { context.role($0) == .bass && $0.tick < bar && $0.tick >= range.lowerBound }.max { $0.tick < $1.tick }
                guard let previous = before, previous.pitch != target.pitch,
                      !notes.contains(where: { context.role($0) == .bass && $0.tick >= bar - eighth && $0.tick < bar }) else { continue }
                let up = previous.pitch > target.pitch
                var pitch = up ? target.pitch + 1 : target.pitch - 1
                if complexity < 0.875 {
                    for distance in 1...3 {
                        let candidate = up ? target.pitch + distance : target.pitch - distance
                        if context.inScale(candidate) { pitch = candidate; break }
                    }
                }
                trim(&notes, track: bassTrack, at: bar - eighth, from: range.lowerBound)
                added.append(CompiledNote(tick: bar - eighth, duration: eighth * 85 / 100, pitch: min(127, max(0, pitch)), velocity: clamp(target.velocity - 8), track: bassTrack, instrument: 2))
            }
            notes += added
        }

        // Locked to the kick: the bass plays where the kick plays.
        if players.bassLocksKick == true, let drumsTrack = context.drumsTrack {
            let kicks = Set(notes.filter { $0.track == drumsTrack && $0.pad == 0 && range.contains($0.tick) }.map(\.tick)).sorted()
            for bar in stride(from: range.lowerBound / barTicks * barTicks, to: range.upperBound, by: barTicks) {
                let barEnd = min(bar + barTicks, range.upperBound)
                let barKicks = kicks.filter { $0 >= max(bar, range.lowerBound) && $0 < barEnd }
                let barBass = notes.filter { inPart($0) && $0.tick >= bar && $0.tick < barEnd }.sorted { $0.tick < $1.tick }
                guard !barKicks.isEmpty, let first = barBass.first else { continue }
                var locked: [CompiledNote] = []
                for (index, kick) in barKicks.enumerated() {
                    let source = barBass.last { $0.tick <= kick } ?? first
                    let next = index + 1 < barKicks.count ? barKicks[index + 1] : barEnd
                    locked.append(CompiledNote(tick: kick, duration: max(30, (next - kick) * 85 / 100), pitch: source.pitch, velocity: source.velocity, track: source.track, instrument: 2))
                }
                trim(&notes, track: bassTrack, at: barKicks[0])
                notes.removeAll { inPart($0) && $0.tick >= bar && $0.tick < barEnd }
                notes += locked
            }
        }

        // Intensity: velocity, octave doubling on downbeats (1), sixteenths dropped (0).
        if intensity != 0.5 {
            let delta = Int(((intensity - 0.5) * 24).rounded())
            notes = map(notes, where: inPart) { note in
                if intensity <= 0.125, note.tick % step == 0, stepInBar(note.tick) % 2 == 1 { return nil }
                var shaped = note; shaped.velocity = clamp(note.velocity + delta); return shaped
            }
            if intensity >= 0.875 {
                notes += notes.filter { inPart($0) && $0.tick % barTicks == 0 && $0.pitch + 12 <= 84 }.map { note in
                    var octave = note; octave.pitch = note.pitch + 12; octave.velocity = clamp(note.velocity - 16); return octave
                }
            }
        }

        // Pickups into the next phrase's root.
        for end in phraseEnds(range, axes.fills) where end - eighth >= range.lowerBound {
            guard let target = notes.filter({ context.role($0) == .bass && $0.tick >= end && $0.tick < end + barTicks }).min(by: { $0.tick < $1.tick }) else { continue }
            let pitch = context.inScale(target.pitch - 2) ? target.pitch - 2 : target.pitch - 1
            notes.removeAll { inPart($0) && $0.tick >= end - eighth && $0.tick < end }
            trim(&notes, track: bassTrack, at: end - eighth, from: range.lowerBound)
            notes.append(CompiledNote(tick: end - eighth, duration: eighth * 85 / 100, pitch: max(0, pitch), velocity: clamp(target.velocity - 6), track: bassTrack, instrument: 2))
        }

        // Room for the vocal: softer, and no sixteenths when strong.
        if let room = players.roomStrength(.bass), !context.spans.isEmpty {
            notes = map(notes, where: { inPart($0) && context.sung($0.tick) }) { note in
                if room == .strong, note.tick % step == 0, stepInBar(note.tick) % 2 == 1 { return nil }
                var shaped = note; shaped.velocity = clamp(note.velocity - (room == .strong ? 12 : 6)); return shaped
            }
        }
        return notes
    }

    // MARK: Frozen roles

    /// Roles made into notes no longer play from the chords here.
    static func silence(_ input: [CompiledNote], roles: Set<PlayerRole>, part: Part, context: Context) -> [CompiledNote] {
        let range = part.range
        return input.compactMap { note in
            guard let role = context.role(note), roles.contains(role) else { return note }
            if range.contains(note.tick) { return nil }
            if note.tick < range.lowerBound, note.tick + note.duration > range.lowerBound, role != .drums { var cut = note; cut.duration = range.lowerBound - note.tick; return cut }
            return note
        }
    }
}
