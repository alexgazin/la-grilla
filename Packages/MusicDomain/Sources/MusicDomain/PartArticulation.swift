import Foundation

// MARK: - 65 · How a player plays one part (engineer T)
//
// Applied to the notes as performed (`MusicCompilationCache.performedNotes` live,
// `PlaybackFeel.performed` for every export) on the tracks that play with realism
// (`InstrumentRealism.plays`), also on the grid. Older songs and tracks without a catalog
// instrument keep their notes. Every decision is seeded by the track's identity and the absolute
// tick (`FeelDice`), so live playback, a whole export and a fragment hear the same thing.
//
// - Pedal (piano, electric pianos) and let-ring (guitars, banjo, ukulele, harps): where most notes
//   of a chord already sound until the part's next note, every note of it keeps sounding until the
//   chord changes (at most two bars), as a pedal or a fretting hand holds it. Stabs and chops with
//   rests stay short, and a guitar's damping (`InstrumentRealism.damp`) stops them at note-off.
// - A piano rolls a chord change by 6–14 ms, a harp by 25–40 ms, low to high.
// - A guitar, banjo or ukulele strums a block chord: down (low to high, 16–26 ms) on the beat, up
//   (high to low, 10–18 ms, the low strings softer) on the offbeat; in sixteenths when the part has
//   offbeat sixteenths (down on every eighth).
// - A bass line joins notes that leave a hair's gap (legato).
// - A wind, brass or bowed solo line slurs steps and tongues repeated notes and leaps: a tongued
//   note leaves a breath before the next, so the kernel's legato does not slur it.

public enum PartArticulation {
    /// The way a track's part is played.
    public enum Kind: Equatable, Sendable {
        case pedal, strum, harp, bassLine, line
    }

    /// The articulation of each track (nil = its notes are kept), in project track order.
    public static func kinds(_ project: Project) -> [Kind?] {
        project.tracks.map(kind(of:))
    }

    static let strummedIDs: Set<String> = ["banjo", "ukulele", "strumstick"]
    static let pedalIDs: Set<String> = InstrumentRealism.pianos.union(InstrumentRealism.electricKeys)

    static func kind(of track: Track) -> Kind? {
        guard InstrumentRealism.plays(track), let entry = InstrumentRealism.instrument(of: track), !entry.isKit else { return nil }
        switch track.role {
        case .harmony:
            if pedalIDs.contains(entry.id) { return .pedal }
            if entry.family == .guitar || strummedIDs.contains(entry.id) { return .strum }
            if InstrumentRealism.harps.contains(entry.id) { return .harp }
            return nil
        case .bass:
            if entry.family == .bass { return .bassLine }
            return InstrumentRealism.slurs(track) ? .line : nil
        case .melody:
            return InstrumentRealism.slurs(track) ? .line : nil
        case .drums:
            return nil
        }
    }

    /// True when some track's notes change.
    public static func applies(to project: Project) -> Bool { kinds(project).contains { $0 != nil } }

    /// Longest a pedal or a ringing string holds a note.
    static let holdLimit = 2 * barTicks
    /// A note that sounds at least this share of the time until the part's next note is held.
    static let heldShare = 0.75
    /// Notes that start within this time of a chord's first note belong to that chord: the feel rolls
    /// a block chord over up to 15 ms (`PlaybackFeel.Profile.roll`), a hand spreads one too.
    static let chordOnsetMs = 30.0

    /// The notes with each realism track's articulation; others unchanged. Sorted as the input is
    /// (tick, pitch, then order).
    public static func apply(_ notes: [CompiledNote], project: Project) -> [CompiledNote] {
        let kinds = kinds(project)
        guard !notes.isEmpty, kinds.contains(where: { $0 != nil }) else { return notes }
        let perMs = PlaybackFeel.ticks(perMillisecond: project.bpm)
        guard perMs.isFinite, perMs > 0 else { return notes }
        let limit = max(1, project.length)
        let chordEnds = kinds.contains(where: { $0 == .pedal || $0 == .strum || $0 == .harp })
            ? ChordTones.timeline(project).map(\.range) : []
        var result = notes
        var byTrack: [Int: [Int]] = [:]
        for (index, note) in notes.enumerated() where note.pad < 0 && kinds.indices.contains(note.track) && kinds[note.track] != nil {
            byTrack[note.track, default: []].append(index)
        }
        for (track, indices) in byTrack {
            guard let kind = kinds[track] else { continue }
            let dice = FeelDice(track: project.tracks[track].id)
            let ordered = indices.sorted { notes[$0].tick == notes[$1].tick ? notes[$0].pitch < notes[$1].pitch : notes[$0].tick < notes[$1].tick }
            switch kind {
            case .pedal, .strum, .harp:
                hold(ordered, in: &result, chordEnds: chordEnds, limit: limit, perMs: perMs)
                spreadChords(ordered, kind: kind, in: &result, dice: dice, perMs: perMs, chordEnds: chordEnds, limit: limit)
            case .bassLine:
                joinBass(ordered, in: &result, perMs: perMs)
            case .line:
                phrase(ordered, in: &result, dice: dice, perMs: perMs)
            }
        }
        return result.indices.sorted { a, b in
            result[a].tick != result[b].tick ? result[a].tick < result[b].tick : result[a].pitch != result[b].pitch ? result[a].pitch < result[b].pitch : a < b
        }.map { result[$0] }
    }

    /// Pedal and let-ring: where most notes of a chord already sound until the part's next note (a
    /// comp, an arpeggio, a strum), the pedal or the fretting hand holds every note of that chord
    /// until it changes (at most `holdLimit`, never past the song). A chord played as stabs with
    /// rests keeps its lengths.
    static func hold(_ ordered: [Int], in result: inout [CompiledNote], chordEnds: [Range<Int>], limit: Int, perMs: Double) {
        guard !chordEnds.isEmpty else { return }
        // The part's onsets, a chord's notes as one (`chordOnsetMs`). The feel rolls a stab's notes a
        // few ticks apart: taken one by one, each note but the top one would sound "until the next
        // note" (its own chord's next), the stabs would count as a comp and the pedal would hold them
        // to the chord change, 5.8 dB louder in the house backing.
        let together = chordOnsetMs * perMs
        var onsets: [Int] = []
        for tick in Set(ordered.map { result[$0].tick }).sorted() where onsets.last.map({ Double(tick - $0) > together }) ?? true {
            onsets.append(tick)
        }
        var spanOf: [Int: Int] = [:]
        var counts: [Int: (filling: Int, total: Int)] = [:]
        for index in ordered {
            let note = result[index]
            guard let span = chordEnds.lastIndex(where: { $0.contains(note.tick) }) else { continue }
            // The part's next onset after this note (else the chord's end).
            var low = 0, high = onsets.count
            while low < high { let mid = (low + high) / 2; if onsets[mid] <= note.tick { low = mid + 1 } else { high = mid } }
            let next = low < onsets.count ? min(onsets[low], chordEnds[span].upperBound) : chordEnds[span].upperBound
            let filling = Double(note.duration) >= heldShare * Double(max(1, next - note.tick))
            spanOf[index] = span
            counts[span, default: (0, 0)].filling += filling ? 1 : 0
            counts[span, default: (0, 0)].total += 1
        }
        // A key struck again under the pedal (or a string picked again) restarts the same string: the
        // earlier sound stops there, so repeated chords never pile up copies of one note.
        var strikes: [Int: [Int]] = [:]
        for index in ordered { strikes[result[index].pitch, default: []].append(result[index].tick) }
        for (index, span) in spanOf {
            guard let count = counts[span], count.filling * 2 > count.total else { continue }
            let note = result[index]
            let again = strikes[note.pitch]?.first { $0 > note.tick } ?? Int.max
            let held = min(chordEnds[span].upperBound, note.tick + holdLimit, limit, again) - note.tick
            if held > note.duration { result[index].duration = held }
        }
    }

    /// Rolls a piano or harp chord change and strums a guitar's block chords.
    static func spreadChords(_ ordered: [Int], kind: Kind, in result: inout [CompiledNote], dice: FeelDice, perMs: Double,
                             chordEnds: [Range<Int>], limit: Int) {
        var groups: [Int: [Int]] = [:]
        for index in ordered { groups[result[index].tick, default: []].append(index) }
        let changes = Set(chordEnds.map(\.lowerBound))
        // A part with offbeat sixteenths strums in sixteenths (down on every eighth); else in
        // eighths (down on the beat, up on the offbeat).
        let sixteenth = max(1, ppq / 4)
        let sixteenths = groups.keys.contains { $0 % sixteenth == 0 && ($0 / sixteenth) % 2 == 1 }
        for (tick, members) in groups where members.count >= (kind == .strum ? 3 : 2) {
            let byPitch = members.sorted { result[$0].pitch == result[$1].pitch ? $0 < $1 : result[$0].pitch < result[$1].pitch }
            let roll = dice.unit(tick: tick, pitch: result[byPitch[0]].pitch, salt: 41)
            var milliseconds: Double
            var order = byPitch
            var down = true
            switch kind {
            case .pedal:
                // Only where the chord changes: the repeated chords of a comp stay together.
                guard changes.contains(tick) else { continue }
                milliseconds = 6 + 8 * roll
            case .harp:
                milliseconds = 25 + 15 * roll
            case .strum:
                let unit = sixteenths ? sixteenth : 2 * sixteenth
                down = tick % unit != 0 || (tick / unit) % 2 == 0
                milliseconds = down ? 16 + 10 * roll : 10 + 8 * roll
                if !down { order.reverse() }
            default:
                continue
            }
            let total = milliseconds * perMs
            let count = order.count
            for (rank, index) in order.enumerated() {
                let offset = Int((total * Double(rank) / Double(count - 1)).rounded())
                var note = result[index]
                guard note.tick + offset < limit else { continue }
                note.tick += offset
                note.duration = max(1, note.duration - offset)
                if kind == .strum {
                    // A down stroke leans on the low strings, an up stroke barely reaches them.
                    let fall = down ? rank * 2 : rank * 4
                    note.velocity = max(1, note.velocity - min(down ? 6 : 14, fall))
                }
                result[index] = note
            }
        }
    }

    /// A bass line joins a note to the next one when it leaves only a hair's gap (under 60 ms).
    static func joinBass(_ ordered: [Int], in result: inout [CompiledNote], perMs: Double) {
        let hair = Int((60 * perMs).rounded())
        for (position, index) in ordered.enumerated() where position + 1 < ordered.count {
            let next = result[ordered[position + 1]]
            let note = result[index]
            guard next.tick > note.tick else { continue }
            let gap = next.tick - (note.tick + note.duration)
            if gap > 0, gap <= hair { result[index].duration = next.tick - note.tick }
        }
    }

    /// A wind, brass or bowed line: steps slur (the note touches the next), repeated notes and
    /// leaps over a fourth are tongued (a breath of 70 ms, at most a third of the note), and a
    /// note on the beat is tongued about half the time.
    static func phrase(_ ordered: [Int], in result: inout [CompiledNote], dice: FeelDice, perMs: Double) {
        let window = Int((Double(InstrumentExpression.realismLegatoSeconds) * 1000 * perMs).rounded()) + 1
        let breath = Int((70 * perMs).rounded())
        for (position, index) in ordered.enumerated() where position + 1 < ordered.count {
            let next = result[ordered[position + 1]]
            let note = result[index]
            guard next.tick > note.tick else { continue }
            let gap = next.tick - (note.tick + note.duration)
            guard gap < window + breath else { continue }
            let leap = abs(next.pitch - note.pitch)
            let onBeat = next.tick % ppq == 0
            let tongued = leap == 0 || leap > 5 || (onBeat && dice.unit(tick: next.tick, pitch: next.pitch, salt: 43) < 0.5)
            if tongued {
                guard gap < window + breath / 2 else { continue }
                let shortened = next.tick - note.tick - window - breath
                result[index].duration = max(note.duration - note.duration / 3, max(1, shortened))
            } else if gap > 0 {
                result[index].duration = next.tick - note.tick
            }
        }
    }
}
