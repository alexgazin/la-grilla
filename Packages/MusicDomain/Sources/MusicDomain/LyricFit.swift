import Foundation

// MARK: - 60 · Words on a guide melody (architect A5; group C)

/// Fits the lines of a lyrics draft to the phrases of a guide melody. Each line is checked with
/// `Syllables.count`: within ±2 syllables of its phrase the melody bends (a long note splits in two,
/// or two short neighbours merge) so every syllable has a note; beyond that the line is only marked
/// ("2 lines are longer than their phrase") and its words are never rewritten. Syllables then go
/// onto the notes in order, as `Syllables.assign` does.
public enum LyricFit {
    /// How far a line may be from its phrase before it is marked instead of fitted.
    public static let tolerance = 2
    /// The shortest note a split may make: a sixteenth.
    static let sixteenth = barTicks / 16

    /// A line that does not fit its phrase.
    public struct Mark: Equatable, Sendable {
        /// The part (section index) and the line (from 0) in it.
        public var part: Int
        public var line: Int
        public var syllables: Int
        /// The phrase's notes (0 when the line has no phrase).
        public var notes: Int
        public var longer: Bool { syllables > notes }
        public init(part: Int, line: Int, syllables: Int, notes: Int) { self.part = part; self.line = line; self.syllables = syllables; self.notes = notes }
    }

    public struct Result: Sendable {
        /// The part's notes with syllables (ticks as given).
        public var notes: [NoteEvent]
        public var marks: [Mark]
        /// Notes split or merged so the words fit.
        public var changed: Int
    }

    /// The phrases of a melody: notes split at rests of a beat or more, and at two-bar blocks (ticks
    /// counted from the part's first bar) when a phrase runs on longer.
    public static func phrases(_ notes: [NoteEvent]) -> [[NoteEvent]] {
        var groups: [[NoteEvent]] = []
        for note in notes.sorted(by: { $0.tick < $1.tick }) {
            if let last = groups.last?.last, note.tick - (last.tick + last.duration) < ppq {
                groups[groups.count - 1].append(note)
            } else {
                groups.append([note])
            }
        }
        return groups.flatMap { group -> [[NoteEvent]] in
            guard let first = group.first, let last = group.last, last.tick - first.tick >= 2 * barTicks else { return [group] }
            let blocks = Dictionary(grouping: group) { Int(floor(Double($0.tick) / Double(2 * barTicks))) }
            return blocks.keys.sorted().compactMap { blocks[$0] }
        }
    }

    /// How many syllables each phrase wants (its notes), for the lyrics request.
    public static func targets(_ notes: [NoteEvent]) -> [Int] { phrases(notes).map(\.count) }

    /// Fits `lines` (one per phrase, in order) to the notes of part `part`. Without `bends` (the
    /// musician's own melody) the notes never change: lines that do not fit are only marked.
    public static func fit(lines: [String], to notes: [NoteEvent], part: Int, bends: Bool = true) -> Result {
        var phrases = phrases(notes)
        var marks: [Mark] = []
        var changed = 0
        for (index, text) in lines.enumerated() {
            let syllables = Syllables.line(text)
            guard index < phrases.count else {
                if !syllables.isEmpty { marks.append(Mark(part: part, line: index, syllables: syllables.count, notes: 0)) }
                continue
            }
            var phrase = phrases[index]
            let difference = syllables.count - phrase.count
            if bends, difference != 0, abs(difference) <= tolerance, let bent = bend(phrase, by: difference) {
                changed += abs(difference)
                phrase = bent
            } else if difference != 0 {
                marks.append(Mark(part: part, line: index, syllables: syllables.count, notes: phrase.count))
            }
            for position in phrase.indices { phrase[position].syllable = position < syllables.count ? String(syllables[position].prefix(32)) : nil }
            phrases[index] = phrase
        }
        // Phrases without a line keep their notes and no words.
        let lineCount = lines.count
        for index in phrases.indices where index >= lineCount {
            for position in phrases[index].indices { phrases[index][position].syllable = nil }
        }
        return Result(notes: phrases.flatMap { $0 }.sorted { $0.tick < $1.tick }, marks: marks, changed: changed)
    }

    /// The phrase with `difference` more notes (long notes split in two) or fewer (the shortest pair
    /// of neighbours merged into the first); nil when it cannot bend that far.
    static func bend(_ phrase: [NoteEvent], by difference: Int) -> [NoteEvent]? {
        var notes = phrase
        if difference > 0 {
            for _ in 0..<difference {
                guard let index = notes.indices.filter({ notes[$0].duration >= 2 * sixteenth }).max(by: { notes[$0].duration < notes[$1].duration || (notes[$0].duration == notes[$1].duration && $0 > $1) }) else { return nil }
                let note = notes[index]
                let first = max(sixteenth, note.duration / 2 / sixteenth * sixteenth)
                var head = note, tail = note
                head.duration = first
                tail.id = UUID(); tail.tick = note.tick + first; tail.duration = note.duration - first
                notes.replaceSubrange(index...index, with: [head, tail])
            }
        } else {
            for _ in 0..<(-difference) {
                guard notes.count >= 2 else { return nil }
                let index = (0..<(notes.count - 1)).min { a, b in
                    notes[a].duration + notes[a + 1].duration < notes[b].duration + notes[b + 1].duration
                } ?? 0
                var merged = notes[index]
                merged.duration = notes[index + 1].tick + notes[index + 1].duration - merged.tick
                notes.replaceSubrange(index...(index + 1), with: [merged])
            }
        }
        return notes
    }

    /// "Lines longer than their phrase: 2" / "Lines shorter than their phrase: 1", for the preview.
    public static func summary(_ marks: [Mark]) -> [String] {
        let longer = marks.filter(\.longer).count, shorter = marks.count - longer
        var lines: [String] = []
        if longer > 0 { lines.append(WholeSongStrings.t("Lines longer than their phrase: %@", String(longer))) }
        if shorter > 0 { lines.append(WholeSongStrings.t("Lines shorter than their phrase: %@", String(shorter))) }
        return lines
    }
}
