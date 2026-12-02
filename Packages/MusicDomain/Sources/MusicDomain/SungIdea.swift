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
        guard idea.exact else { return SungIdeaRepair() }
        var repair = SungIdeaRepair()
        let locked = idea.partNotes
        for section in sections(for: idea, in: project) {
            let current = notes(in: project, section: section)
            let length = min(section.length, idea.bars * barTicks)
            let wanted = locked.filter { $0.tick < length }
            repair.movedNotes += difference(current.filter { $0.tick < length }, wanted)
            try write(wanted, into: section, length: length, project: &project)
        }
        return repair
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

/// 60 · The sung idea in group C's "Whole song" brief: the idea's bars become the locked melody the
/// pipeline keeps note for note (`WholeSongBrief.lockedMelody`), in C's role words.
public extension WholeSongLockedMelody {
    init(idea: SungIdea) {
        let role = idea.role.lowercased().replacingOccurrences(of: "-", with: "")
        self.init(notes: idea.partNotes, role: role.isEmpty ? "chorus" : role, bars: idea.bars)
    }
}
