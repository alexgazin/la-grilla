import Foundation

// MARK: - 60 · Sing an idea → the whole song with your exact melody (group G, architect A11.6, design §21.3)
//
// A hummed melody (59's voice → MIDI, ≤ 60 s) becomes the locked melody of one part of "Whole song". Claude gets
// its notes as text lines, never the recording. The part's notes in the finished song are byte-identical to the
// snapped idea, bends and vibrato included: anything Claude changes there is put back and listed as a repair.

public struct SungIdea: Equatable, Sendable {
    /// Notes from the first downbeat (tick 0 = bar 1, beat 1); a pickup sits before it at negative ticks.
    public var notes: [NoteEvent]
    public var bars: Int
    /// Ticks of pickup before the first downbeat (0 = none).
    public var pickup: Int
    public var key: PhraseKey
    public var tempo: Double
    /// The part it belongs to: "Chorus", "Verse", or "" when Claude decides (design `song.melody.role`).
    public var role: String
    public var snap: RhythmSnap
    /// The take it was sung in (kept as a muted local "Idea (voice)" track).
    public var source: UUID?
    /// "Note for note" (design `song.melody.exact`, on): off lets Claude adjust the rhythm and a few notes.
    public var exact: Bool

    public init(notes: [NoteEvent], bars: Int, pickup: Int = 0, key: PhraseKey, tempo: Double, role: String = "Chorus",
                snap: RhythmSnap = .soft, source: UUID? = nil, exact: Bool = true) {
        self.notes = notes; self.bars = bars; self.pickup = pickup; self.key = key; self.tempo = tempo; self.role = role
        self.snap = snap; self.source = source; self.exact = exact
    }

    public static let maximumSeconds = 60.0
    public static let maximumBars = 16

    /// An idea from transcribed notes (ticks from the take's start): finds the first downbeat, the pickup, the
    /// bar count and the key. Nil without notes.
    public static func make(from transcribed: [NoteEvent], tempo: Double, key: PhraseKey? = nil, role: String = "Chorus",
                            snap: RhythmSnap = .soft, source: UUID? = nil) -> SungIdea? {
        let sorted = transcribed.sorted { $0.tick < $1.tick }
        guard let first = sorted.first, let key = key ?? PhraseKeyFinder.detect(sorted) else { return nil }
        // The downbeat: the strongest-weighted note among the first beats; notes before it are the pickup.
        let window = sorted.prefix { $0.tick < first.tick + barTicks }
        let downbeat = window.max { lhs, rhs in
            let l = Double(lhs.duration) + (lhs.tick == first.tick ? 0 : Double(barTicks / 4) * 0.25)
            let r = Double(rhs.duration) + (rhs.tick == first.tick ? 0 : Double(barTicks / 4) * 0.25)
            return l < r
        } ?? first
        let downbeatTick = downbeat.tick - first.tick < barTicks / 2 ? downbeat.tick : first.tick
        let pickup = downbeatTick - first.tick
        let shifted = sorted.map { note -> NoteEvent in var copy = note; copy.tick -= downbeatTick; return copy }
        let end = shifted.map { $0.tick + $0.duration }.max() ?? barTicks
        let bars = min(maximumBars, max(1, Int((Double(end) / Double(barTicks)).rounded(.up))))
        return SungIdea(notes: shifted, bars: bars, pickup: pickup, key: key, tempo: tempo, role: role, snap: snap, source: source)
    }

    /// "Mелодия короче двух тактов — песня повторит её" (`song.melody.short`).
    public var isShort: Bool { bars < 2 }

    /// The notes inside the bars, as one part's melody (ticks from the part's start; the pickup goes into the
    /// previous part's last bar and is left to the caller).
    public var partNotes: [NoteEvent] { notes.filter { $0.tick >= 0 && $0.tick < bars * barTicks } }

    /// The plan's locked-melody line for Claude, in the 57 note-line grammar (scope `.notes`): text only.
    /// "Locked melody for Chorus (8 bars, D minor, 96 BPM; keep it note for note): bar 1: D4:1 F4:0.5 …".
    public func planLine() -> String {
        let role = self.role.isEmpty ? "the part you choose" : self.role
        let lines = MelodyWriting.lines(partNotes, bars: 0...(bars - 1)).map { "bar \($0.bar): \($0.notes)" }
        let rule = exact ? "keep it note for note" : "you may adjust its rhythm and a few notes"
        return "Locked melody for \(role) (\(bars) bars, \(key.name), \(Int(tempo.rounded())) BPM; \(rule)): " + lines.joined(separator: "; ")
    }
}

/// What enforcing the idea on a finished song changed (shown as repairs: "Claude moved 2 notes; I put them back").
public struct SungIdeaRepair: Equatable, Sendable {
    /// Notes Claude had moved, added or removed in the locked part.
    public var movedNotes: Int
    /// Chords of the part replaced by the harmonizer because the melody did not fit them.
    public var reharmonized: Bool
    public init(movedNotes: Int = 0, reharmonized: Bool = false) { self.movedNotes = movedNotes; self.reharmonized = reharmonized }
}

public enum SungIdeaLock {
    /// Claude's chords for the locked part stay only when at least this share of the strong-beat melody is
    /// chord tones (`PhraseHarmonizer.coverage`).
    public static let chordFit = 0.7

    /// The melody track's notes in one part of a song, from the part's start.
    public static func notes(in project: Project, section: Section) -> [NoteEvent] {
        guard let track = project.tracks.firstIndex(where: { $0.role == .melody }) else { return [] }
        var out: [NoteEvent] = []
        for clip in project.tracks[track].clips where clip.start < section.start + section.length && clip.start + clip.length > section.start {
            guard let pattern = project.patterns.first(where: { $0.id == clip.patternID }) else { continue }
            for note in pattern.notes ?? [] where note.tick >= clip.offset && note.tick < clip.offset + clip.length {
                var copy = note
                copy.tick = note.tick - clip.offset + clip.start - section.start
                if copy.tick >= 0 && copy.tick < section.length { out.append(copy) }
            }
        }
        return out.sorted { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick }
    }

    /// The parts of a song the idea belongs to: every part with its role's name (repeats copy the notes). A
    /// role of "" means the first chorus-like part, else the first part.
    public static func sections(for idea: SungIdea, in project: Project) -> [Section] {
        let wanted = idea.role.lowercased()
        let named = project.sections.filter { !wanted.isEmpty && $0.name.lowercased().hasPrefix(wanted) }
        if !named.isEmpty { return named }
        if let chorus = project.sections.first(where: { ["chorus", "припев"].contains(where: $0.name.lowercased().hasPrefix) }) { return [chorus] }
        return project.sections.first.map { [$0] } ?? []
    }

    /// Writes the idea into every part it belongs to, byte-identical (ids aside: each copy gets fresh note ids
    /// so the song stays valid), replacing whatever melody notes were there. Returns how many notes differed.
    @discardableResult
    public static func enforce(_ idea: SungIdea, on project: inout Project) throws -> SungIdeaRepair {
        try enforce(idea, in: sections(for: idea, in: project), on: &project)
    }

    /// The same for the parts the caller names (60 integration: Whole Song's locked part and its repeats, as its
    /// melody step placed them). A part whose notes already match is left as it is.
    @discardableResult
    public static func enforce(_ idea: SungIdea, in sections: [Section], on project: inout Project) throws -> SungIdeaRepair {
        guard idea.exact else { return SungIdeaRepair() }
        var repair = SungIdeaRepair()
        let locked = idea.partNotes
        for section in sections {
            let current = notes(in: project, section: section)
            let length = min(section.length, idea.bars * barTicks)
            let wanted = locked.filter { $0.tick < length }
            let moved = difference(current.filter { $0.tick < length }, wanted)
            repair.movedNotes += moved
            if moved > 0 { try write(wanted, into: section, length: length, project: &project) }
        }
        return repair
    }

    /// A part's chords bar by bar (ticks from the part's start), as `chordsFit` and the harmonizer count them.
    public static func chords(in project: Project, section: Section, bars: Int) -> [[BackingEditor.ChordSlot]] {
        let events = Arrangement.harmony(project, section: section)
        let beat = barTicks / 4
        return (0..<max(0, bars)).map { bar in
            let start = bar * barTicks, end = start + barTicks
            return events.compactMap { event -> BackingEditor.ChordSlot? in
                let from = max(start, event.tick), to = min(end, event.tick + event.duration)
                guard to > from else { return nil }
                return BackingEditor.ChordSlot(event.chord, beats: max(1, (to - from) / beat))
            }
        }
    }

    /// Writes chords bar by bar into the first bars of a part (equal neighbours held as one chord).
    static func writeChords(_ chords: [[BackingEditor.ChordSlot]], into section: Section, project: inout Project) throws {
        var runs: [(beat: Int, beats: Int, chord: Chord)] = []
        for (bar, slots) in chords.prefix(section.length / barTicks).enumerated() {
            var beat = bar * 4
            for slot in slots where slot.beats > 0 {
                if let last = runs.last, last.beat + last.beats == beat, last.chord == slot.chord { runs[runs.count - 1].beats += slot.beats }
                else { runs.append((beat, slot.beats, slot.chord)) }
                beat += slot.beats
            }
        }
        for run in runs { try BackingEditor.setChord(run.chord, atBeat: run.beat, beats: run.beats, sectionID: section.id, in: &project) }
    }

    /// Notes that are not the same in both lists (position, length, pitch, velocity and expression).
    static func difference(_ a: [NoteEvent], _ b: [NoteEvent]) -> Int {
        func key(_ n: NoteEvent) -> String { "\(n.tick)/\(n.duration)/\(n.pitch)/\(n.velocity)/\(String(describing: n.expression))" }
        var counts: [String: Int] = [:]
        for note in a { counts[key(note), default: 0] += 1 }
        var missing = 0
        for note in b { if let c = counts[key(note)], c > 0 { counts[key(note)] = c - 1 } else { missing += 1 } }
        return max(missing, counts.values.reduce(0, +))
    }

    /// Replaces the melody notes of the first `length` ticks of a part with `notes` (ticks from the part's start).
    static func write(_ notes: [NoteEvent], into section: Section, length: Int, project: inout Project) throws {
        guard let track = project.tracks.firstIndex(where: { $0.role == .melody }) else { return }
        let start = section.start, end = section.start + length
        // A fresh pattern for this part's locked bars keeps the other parts' notes untouched.
        var pattern = Pattern(length: length)
        pattern.notes = notes.map { note -> NoteEvent in var copy = note; copy.id = UUID(); return copy }
        project.patterns.append(pattern)
        var clips = project.tracks[track].clips
        var kept: [Clip] = []
        for clip in clips {
            let clipEnd = clip.start + clip.length
            if clipEnd <= start || clip.start >= end { kept.append(clip); continue }
            if clip.start < start { var left = clip; left.length = start - clip.start; kept.append(left) }
            if clipEnd > end { var right = clip; right.offset += end - clip.start; right.start = end; right.length = clipEnd - end; kept.append(right) }
        }
        kept.append(Clip(patternID: pattern.id, start: start, length: length))
        clips = kept.sorted { $0.start < $1.start }
        project.tracks[track].clips = clips
    }

    /// Whether chords fit the idea well enough to keep (else the harmonizer writes them).
    public static func chordsFit(_ idea: SungIdea, chords: [[BackingEditor.ChordSlot]]) -> Bool {
        PhraseHarmonizer.coverage(idea.partNotes, chords: chords) >= chordFit
    }

    /// The offline version: chords for the idea by the rules on this iPhone (free).
    public static func harmonize(_ idea: SungIdea, keyed project: Project) -> [[BackingEditor.ChordSlot]] {
        PhraseHarmonizer.harmonize(idea.partNotes, bars: idea.bars, keyed: project)
    }
}

private func voiceText(_ key: String) -> String { NSLocalizedString(key, tableName: "Voice", comment: "Sung idea") }

/// 60 integration · The sung idea after Whole Song's melody step (architect A11.6 items 3–4). Group C's step already
/// writes the idea into its part and the repeats and discards Claude's notes there; this checks the part note for note
/// (`SungIdeaLock.enforce`, the repeats too), and when Claude's chords leave the melody off its chord tones
/// (`SungIdeaLock.chordsFit`) the offline harmonizer (free, on the iPhone) writes chords for it into the part and its
/// repeats. Each change is listed with the song's repairs; a change that would leave the song invalid is skipped.
public extension WholeSongDraft {
    mutating func keep(_ idea: SungIdea) {
        guard let role = lockedRole, let first = roles.firstIndex(of: role), project.sections.indices.contains(first) else { return }
        let parts = ([first] + repeats(of: first)).filter { project.sections.indices.contains($0) }.map { project.sections[$0] }
        var notes: [String] = []
        // SungIdeaLock writes the first melody track: in a new song that is the guide track.
        if let guide = guideIndex, project.tracks.firstIndex(where: { $0.role == .melody }) == guide {
            var candidate = project
            do {
                let repair = try SungIdeaLock.enforce(idea, in: [parts[0]], on: &candidate)
                try SungIdeaLock.enforce(idea, in: Array(parts.dropFirst()), on: &candidate)
                candidate.removeUnusedPatterns()
                try candidate.validate()
                project = candidate
                if repair.movedNotes > 0 { notes.append(String(format: voiceText("Claude moved %@ notes; I put them back as you sang."), String(repair.movedNotes))) }
            } catch {}
        }
        let bars = min(idea.bars, parts[0].length / barTicks)
        if bars > 0, !SungIdeaLock.chordsFit(idea, chords: SungIdeaLock.chords(in: project, section: parts[0], bars: bars)) {
            let chords = SungIdeaLock.harmonize(idea, keyed: PhraseHarmonizer.keyed(project, key: idea.key))
            var candidate = project
            do {
                for part in parts { try SungIdeaLock.writeChords(chords, into: part, project: &candidate) }
                candidate.removeUnusedPatterns()
                try candidate.validate()
                project = candidate
                notes.append(String(format: voiceText("%@: the chords now follow your melody (chosen on this iPhone)."), parts[0].name))
            } catch {}
        }
        repairs = MelodyWriting.unique(repairs + notes)
    }
}

/// 60 · The sung idea in group C's "Whole song" brief: the idea's bars become the locked melody the
/// pipeline keeps note for note (`WholeSongBrief.lockedMelody`), in C's role words.
public extension WholeSongLockedMelody {
    init(idea: SungIdea) {
        let role = idea.role.lowercased().replacingOccurrences(of: "-", with: "")
        self.init(notes: idea.partNotes, role: role.isEmpty ? "chorus" : role, bars: idea.bars)
    }
}
