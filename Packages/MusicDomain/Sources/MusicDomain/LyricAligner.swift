import Foundation

// MARK: - 60 · Words under sung notes (architect A6; design §6; group H)
//
// The written syllables of a part are laid on its sung notes by a monotonic dynamic programme over
// syllables i and notes j. There is no speech recognition: the evidence is where notes start anew
// (onsets, unvoiced gaps, level dips from the 59 voice analysis) and what the onset sounds like
// (frication, closure silence, a voiced murmur) against the syllable's first letter (RU and EN letter
// classes). Moves: match (syllable on note), melisma (the syllable continues on the next note, cheap
// when that note has no onset), skip (an ornament under 80 ms carries nothing), split (two syllables
// on one long note with an internal onset or dip) and drop (a syllable finds no note). A lyric line
// that starts after a rest of 200 ms or more earns a bonus. The result uses 51's hyphen convention
// ("лю-", "бовь") plus "_" for a melisma.

public enum LyricAligner {
    /// The first letter's class. Voiced plosives (б д г, b d g) are sung as a short voiced dip as
    /// often as a closure, so they also accept a dip's evidence.
    public enum Consonant: String, CaseIterable, Sendable { case plosive, voicedPlosive, fricative, nasal, vowel }

    public struct Syllable: Equatable, Sendable {
        /// With 51's hyphen convention: "лю-" continues into the next syllable of the word.
        public var text: String
        /// The first syllable of a lyric line.
        public var lineStart: Bool
        public var consonant: Consonant
        public init(text: String, lineStart: Bool, consonant: Consonant? = nil) {
            self.text = text; self.lineStart = lineStart; self.consonant = consonant ?? LyricAligner.consonant(of: text)
        }
    }

    /// What a note's start sounds like.
    public struct Evidence: Equatable, Sendable {
        /// Seconds on any steady clock (take or song time).
        public var onset: Double
        public var duration: Double
        /// 0…1: how clearly the note starts anew (an onset, an unvoiced gap or a level dip).
        public var articulated: Double
        /// 0…1 per consonant class.
        public var plosive: Double, fricative: Double, nasal: Double, vowel: Double
        /// Seconds since the previous note ended (a large value for the first note).
        public var restBefore: Double
        /// A long note (≥ 400 ms) with an internal onset or a ≥ 6 dB dip: two syllables may share it.
        public var splittable: Bool
        public init(onset: Double, duration: Double, articulated: Double, plosive: Double = 0.5, fricative: Double = 0.5, nasal: Double = 0.5, vowel: Double = 0.5,
                    restBefore: Double, splittable: Bool = false) {
            self.onset = onset; self.duration = duration; self.articulated = articulated
            self.plosive = plosive; self.fricative = fricative; self.nasal = nasal; self.vowel = vowel; self.restBefore = restBefore; self.splittable = splittable
        }
        func score(_ consonant: Consonant) -> Double {
            switch consonant {
            case .plosive: plosive
            case .voicedPlosive: max(plosive, 0.9 * nasal)
            case .fricative: fricative
            case .nasal: nasal
            case .vowel: vowel
            }
        }
    }

    public struct Result: Equatable, Sendable {
        /// Per note: its syllable, "_" for a melisma, nil for none.
        public var texts: [String?]
        /// The note each syllable landed on (nil = dropped).
        public var notes: [Int?]
        /// Syllables that found no note.
        public var extra: Int { notes.filter { $0 == nil }.count }
    }

    public static let melisma = "_"
    static let restForLine = 0.2

    // MARK: Syllables and letters

    private static let plosives: Set<Character> = ["п", "т", "к", "p", "t", "k", "c", "q"]
    private static let voicedPlosives: Set<Character> = ["б", "д", "г", "b", "d", "g"]
    private static let fricatives: Set<Character> = ["с", "з", "ш", "ж", "щ", "ф", "в", "х", "ц", "ч", "s", "z", "f", "v", "h", "x", "j"]
    private static let nasals: Set<Character> = ["м", "н", "л", "р", "й", "m", "n", "l", "r", "w", "y"]

    /// The class of a syllable's first letter (RU and EN tables; "sh", "ch", "th" are fricatives).
    public static func consonant(of text: String) -> Consonant {
        let letters = text.lowercased().filter(\.isLetter)
        guard let first = letters.first else { return .vowel }
        let second = letters.dropFirst().first
        if first == "c" || first == "t" || first == "s", second == "h" { return .fricative }
        if plosives.contains(first) { return .plosive }
        if voicedPlosives.contains(first) { return .voicedPlosive }
        if fricatives.contains(first) { return .fricative }
        if nasals.contains(first) { return .nasal }
        return .vowel
    }

    /// The syllables of a part's lyrics, line by line (`Syllables.line`).
    public static func syllables(_ lyrics: String) -> [Syllable] {
        lyrics.components(separatedBy: .newlines).flatMap { line -> [Syllable] in
            Syllables.line(line).enumerated().map { index, text in Syllable(text: String(text.prefix(32)), lineStart: index == 0) }
        }
    }

    /// "Fit" (design §6.1): extra syllables join their neighbours, first inside a word (the shortest
    /// pair), then across words, until there are no more syllables than notes.
    public static func fit(_ syllables: [Syllable], notes: Int) -> [Syllable] {
        var result = syllables
        while result.count > max(1, notes) {
            var best: (index: Int, length: Int)?
            for index in 0..<(result.count - 1) where result[index].text.hasSuffix("-") && !result[index + 1].lineStart {
                let length = result[index].text.count + result[index + 1].text.count
                if length < (best?.length ?? .max) { best = (index, length) }
            }
            if best == nil {
                for index in 0..<(result.count - 1) {
                    let length = result[index].text.count + result[index + 1].text.count + (result[index + 1].lineStart ? 100 : 0)
                    if length < (best?.length ?? .max) { best = (index, length) }
                }
            }
            guard let pick = best?.index else { break }
            let first = result[pick], second = result[pick + 1]
            let joined = first.text.hasSuffix("-") ? String(first.text.dropLast()) + second.text : first.text + " " + second.text
            result[pick] = Syllable(text: String(joined.prefix(32)), lineStart: first.lineStart, consonant: first.consonant)
            result.remove(at: pick + 1)
        }
        return result
    }

    // MARK: Evidence

    /// Evidence for notes (in time order) from a take's analysis frames; without frames, from the gaps
    /// between the notes alone.
    public static func evidence(_ notes: [(onset: Double, duration: Double)], frames: VoiceTakeFrames?) -> [Evidence] {
        var result: [Evidence] = []
        var previousEnd: Double?
        for note in notes {
            let rest = previousEnd.map { max(0, note.onset - $0) } ?? 10
            previousEnd = max(previousEnd ?? 0, note.onset + note.duration)
            guard let frames, frames.count > 0 else {
                let articulated = rest >= 0.02 ? 1.0 : 0.4
                result.append(Evidence(onset: note.onset, duration: note.duration, articulated: articulated, vowel: 1 - articulated * 0.5, restBefore: rest))
                continue
            }
            result.append(evidence(onset: note.onset, duration: note.duration, rest: rest, frames: frames))
        }
        return result
    }

    static func evidence(onset t0: Double, duration: Double, rest: Double, frames: VoiceTakeFrames) -> Evidence {
        let k0 = max(0, min(frames.count - 1, VoiceTakeFrames.frame(t0)))
        // Onsets near the start (the analyser marks /t/ and /s/ up to ≈ 15 ms before the vowel).
        let near = frames.onsets.filter { Double($0.time) >= t0 - 0.08 && Double($0.time) <= t0 + 0.05 }
        let onset = near.max { $0.strength < $1.strength }
        // Unvoiced gap right before the note and how quiet it is.
        var gap = 0, quietest = 0.0
        var k = k0 - 1
        while k >= 0, gap < 30, frames.f0[k] <= 0 || frames.voiced[k] < 0.3 {
            quietest = gap == 0 ? frames.decibels(k) : min(quietest, frames.decibels(k)); gap += 1; k -= 1
        }
        let gapSeconds = Double(gap) / VoiceTakeFrames.framesPerSecond
        // Level dip in the 80 ms before the note (a consonant, a breath; a legato step keeps its level).
        let before = (max(0, k0 - 8)..<k0).map { frames.decibels($0) }.min() ?? frames.decibels(k0)
        let after = (k0..<min(frames.count, k0 + 6)).map { frames.decibels($0) }.max() ?? frames.decibels(k0)
        let dip = max(0, after - before)
        // Frication in the 150 ms before the note (an /s/, or the burst of a /t/).
        let window = max(0, k0 - 15)..<min(frames.count, k0 + 2)
        let high = Double(max(window.map { frames.highRatio[$0] }.max() ?? 0, onset?.highRatio ?? 0))
        let flat = Double(max(window.map { frames.flatness[$0] }.max() ?? 0, onset?.flatness ?? 0))
        let fricative = min(1, max(0, (high - 0.06) / 0.2) * 0.7 + max(0, (flat - 0.25) / 0.4) * 0.5)
        // A note starts anew with a level dip, an unvoiced gap that is quiet or noisy, frication or a
        // rest; an onset alone (a pitch change can make one) counts for little.
        let dipScore = min(1, max(0, (dip - 3) / 6))
        let gapScore = gapSeconds >= 0.02 && (dip >= 6 || fricative > 0.5 || quietest < after - 10) ? 1.0 : 0
        let articulated = min(1, max(onset == nil ? 0 : 0.35, dipScore, gapScore, fricative, rest >= 0.05 ? 1 : 0))
        let closure = gapSeconds >= 0.02 && quietest < -40
        let plosive = (closure ? 0.9 : gapSeconds >= 0.01 ? 0.45 : 0.1) * (1 - 0.7 * fricative)
        let nasal = articulated > 0.4 && gapSeconds < 0.02 ? 0.8 * (1 - 0.5 * fricative) : 0.25
        let vowel = max(1 - articulated, rest >= restForLine ? 0.6 : 0)
        // A long note that starts again inside: an onset or a 6 dB dip in its middle.
        var splittable = false
        if duration >= 0.4 {
            let inside = frames.onsets.contains { Double($0.time) > t0 + 0.12 && Double($0.time) < t0 + duration - 0.12 }
            let a = VoiceTakeFrames.frame(t0 + 0.1), b = min(frames.count, VoiceTakeFrames.frame(t0 + duration - 0.1))
            var dipInside = false
            if b > a + 2 {
                let levels = (a..<b).map { frames.decibels($0) }
                if let low = levels.dropFirst().dropLast().min(), let top = levels.max() { dipInside = top - low >= 6 }
            }
            splittable = inside || dipInside
        }
        return Evidence(onset: t0, duration: duration, articulated: articulated, plosive: plosive, fricative: fricative, nasal: nasal, vowel: vowel,
                        restBefore: rest, splittable: splittable)
    }

    // MARK: The programme

    static func matchCost(_ syllable: Syllable, _ note: Evidence) -> Double {
        var cost = 0.35 * (1 - note.score(syllable.consonant))
        cost += syllable.consonant == .vowel ? 0.15 * note.articulated : 0.9 * (1 - note.articulated)
        if syllable.lineStart { cost += note.restBefore >= restForLine ? -0.5 : 0.4 }
        else if note.restBefore >= restForLine { cost += 0.2 }
        return cost
    }
    static func melismaCost(_ note: Evidence) -> Double { 0.15 + 1.4 * note.articulated + (note.restBefore >= restForLine ? 1 : 0) }
    static func skipCost(_ note: Evidence) -> Double { note.duration < 0.08 ? 0.35 : 1.8 }
    static let dropCost = 2.2
    static func splitCost(_ note: Evidence) -> Double { note.splittable ? 0.5 : 4 }

    private enum Move: UInt8 { case none, match, melisma, skip, split, drop }

    /// Lays `syllables` on the notes described by `evidence` (time order).
    public static func align(_ syllables: [Syllable], evidence: [Evidence]) -> Result {
        let s = syllables.count, n = evidence.count
        guard s > 0, n > 0 else { return Result(texts: [String?](repeating: nil, count: n), notes: [Int?](repeating: nil, count: s)) }
        guard s * n <= 4_000_000 else { return inOrder(syllables, notes: n) }
        let width = n + 1
        var cost = [Double](repeating: .infinity, count: (s + 1) * width)
        var move = [Move](repeating: .none, count: (s + 1) * width)
        cost[0] = 0
        func relax(_ i: Int, _ j: Int, _ value: Double, _ how: Move) {
            let index = i * width + j
            if value < cost[index] { cost[index] = value; move[index] = how }
        }
        for i in 0...s {
            for j in 0...n {
                let here = cost[i * width + j]
                guard here.isFinite else { continue }
                if i < s { relax(i + 1, j, here + dropCost, .drop) }
                guard j < n else { continue }
                let note = evidence[j]
                if i < s { relax(i + 1, j + 1, here + matchCost(syllables[i], note), .match) }
                if i > 0 { relax(i, j + 1, here + melismaCost(note), .melisma) }
                relax(i, j + 1, here + skipCost(note), .skip)
                if i + 1 < s { relax(i + 2, j + 1, here + splitCost(note) + matchCost(syllables[i], note) + matchCost(syllables[i + 1], note) * 0.5, .split) }
            }
        }
        var texts = [String?](repeating: nil, count: n)
        var placed = [Int?](repeating: nil, count: s)
        var i = s, j = n
        while i > 0 || j > 0 {
            switch move[i * width + j] {
            case .match: texts[j - 1] = syllables[i - 1].text; placed[i - 1] = j - 1; i -= 1; j -= 1
            case .melisma: texts[j - 1] = melisma; j -= 1
            case .skip: j -= 1
            case .split:
                let first = syllables[i - 2].text, second = syllables[i - 1].text
                texts[j - 1] = String((first.hasSuffix("-") ? String(first.dropLast()) + second : first + " " + second).prefix(32))
                placed[i - 2] = j - 1; placed[i - 1] = j - 1; i -= 2; j -= 1
            case .drop: i -= 1
            case .none: i = 0; j = 0
            }
        }
        return Result(texts: texts, notes: placed)
    }

    /// Strictly in order, one syllable per note (51's rule), for very long inputs.
    static func inOrder(_ syllables: [Syllable], notes: Int) -> Result {
        let texts = (0..<notes).map { $0 < syllables.count ? Optional(syllables[$0].text) : nil }
        return Result(texts: texts, notes: syllables.indices.map { $0 < notes ? $0 : nil })
    }

    // MARK: Where it is used

    /// A part's words on its sung notes (vocal studio › Words): clears the syllables of the track's
    /// notes in the section, aligns, and writes them back to each take. Returns the syllable and note
    /// counts ("32 syllables · 30 notes").
    @discardableResult
    public static func apply(lyrics: String, section: Section, track: AudioTrack, to project: inout Project, frames: (UUID) -> VoiceTakeFrames?, fitting: Bool = false)
        -> (syllables: Int, notes: Int) {
        let range = section.start..<(section.start + section.length)
        let placed = SungLine.monophonic(SungLine.notes(project, track: track, range: range)).filter { range.contains($0.tick) }
        var words = syllables(lyrics)
        if fitting { words = fit(words, notes: placed.count) }
        var evidence: [Evidence] = []
        var previousEnd: Int?
        for note in placed {
            let rest = previousEnd.map { AudioTrackEditing.seconds(ticks: max(0, note.tick - $0), bpm: project.bpm) } ?? 10
            previousEnd = note.end
            let onset = AudioTrackEditing.seconds(ticks: note.tick, bpm: project.bpm)
            if let takeFrames = frames(note.assetID) {
                var item = LyricAligner.evidence(onset: note.note.onset, duration: note.note.duration, rest: rest, frames: takeFrames)
                item.onset = onset
                evidence.append(item)
            } else {
                evidence.append(LyricAligner.evidence([(onset, note.note.duration)], frames: nil)[0].with(rest: rest))
            }
        }
        let result = align(words, evidence: evidence)
        let ids = Set(placed.map(\.note.id))
        for index in (project.voiceTakes ?? []).indices {
            for n in project.voiceTakes![index].notes.indices where ids.contains(project.voiceTakes![index].notes[n].id) {
                project.voiceTakes![index].notes[n].syllable = nil
            }
        }
        for (position, note) in placed.enumerated() {
            guard let text = result.texts[position], let t = project.voiceTakes?.firstIndex(where: { $0.assetID == note.assetID }),
                  let n = project.voiceTakes![t].notes.firstIndex(where: { $0.id == note.note.id }) else { continue }
            project.voiceTakes![t].notes[n].syllable = text
        }
        return (words.count, placed.count)
    }

    /// Words under the notes of a melody (voice → MIDI, design §6.2): aligned with the take's frames
    /// when there are any (`takeStart` = the take time of tick 0), else from the gaps alone.
    public static func assign(_ lyrics: String, to notes: [NoteEvent], bpm: Double, frames: VoiceTakeFrames? = nil, takeStart: Double = 0) -> [NoteEvent] {
        var sorted = notes.sorted { $0.tick < $1.tick }
        let words = syllables(lyrics)
        guard !words.isEmpty, !sorted.isEmpty else { return sorted }
        let timing = sorted.map { (onset: takeStart + AudioTrackEditing.seconds(ticks: $0.tick, bpm: bpm), duration: AudioTrackEditing.seconds(ticks: $0.duration, bpm: bpm)) }
        let result = align(words, evidence: evidence(timing, frames: frames))
        for index in sorted.indices { sorted[index].syllable = result.texts[index] }
        return sorted
    }

    /// The teleprompter's timing (design §1.5, §6): the tick where each lyric line of `section` starts.
    /// With words already under the sung notes of `track`, a line starts at the note of its first
    /// syllable; otherwise the lines share the part evenly, bar by bar.
    public static func lineStarts(_ project: Project, section: Section, track: AudioTrack?) -> [(tick: Int, text: String)] {
        let lines = (section.lyrics ?? "").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return [] }
        let counts = lines.map { Syllables.line($0).count }
        var starts: [Int] = []
        if let track {
            let slots = SyllableEditing.slots(project, track: track, section: section)
            var sung = 0, line = 0, threshold = 0
            for slot in slots {
                guard let text = slot.note.syllable, text != melisma else { continue }
                while line < lines.count, sung >= threshold { starts.append(slot.tick); threshold += counts[line]; line += 1 }
                sung += 1 + text.filter { $0 == " " }.count
            }
            if starts.count != lines.count { starts = [] }
        }
        if starts.isEmpty {
            let bars = max(1, section.length / barTicks)
            starts = lines.indices.map { section.start + (bars * $0 / lines.count) * barTicks }
        }
        return zip(starts, lines).map { ($0, $1) }
    }

    /// The fit line of the Words mode: syllables against the sung notes.
    public static func fitSummary(syllables: Int, notes: Int) -> (extra: Int, fits: Bool) {
        let extra = max(0, syllables - notes)
        return (extra, extra == 0)
    }
}

/// 60 · Hand edits of the syllables under a part's sung notes (design §6.1 "Edit"): one list of
/// texts in note order, written back to the takes. Every change is one undoable project edit.
public enum SyllableEditing {
    /// The part's sung notes on `track`, in order: the slots syllables sit in.
    public static func slots(_ project: Project, track: AudioTrack, section: Section) -> [SungLine.Placed] {
        let range = section.start..<(section.start + section.length)
        return SungLine.monophonic(SungLine.notes(project, track: track, range: range)).filter { range.contains($0.tick) }
    }

    /// Writes `texts` (one per slot) back to the takes.
    public static func write(_ texts: [String?], slots: [SungLine.Placed], to project: inout Project) {
        for (slot, text) in zip(slots, texts) {
            guard let t = project.voiceTakes?.firstIndex(where: { $0.assetID == slot.assetID }),
                  let n = project.voiceTakes![t].notes.firstIndex(where: { $0.id == slot.note.id }) else { continue }
            let clean = text.map { String($0.trimmingCharacters(in: .whitespaces).prefix(32)) }
            project.voiceTakes![t].notes[n].syllable = clean?.isEmpty == true ? nil : clean
        }
    }

    public enum Change: Equatable, Sendable {
        case text(String?)
        /// Moves the syllable to the next note; the ones after it move along.
        case moveRight
        /// Moves the syllable onto the previous note when that note is free (or a melisma).
        case moveLeft
        /// The next note continues this syllable (a melisma); the rest move right.
        case stretch
        /// A gap after this syllable: the rest move one note to the right.
        case shiftRestRight
        /// Two syllables from one ("лю-бо" → "лю-", "бо"), the rest move right.
        case split
        /// This syllable and the next become one.
        case joinNext
    }

    /// The texts after `change` at `index`, or nil when it cannot apply (a syllable would fall off the
    /// end of the part, or there is nothing to join).
    public static func apply(_ change: Change, at index: Int, to texts: [String?]) -> [String?]? {
        guard texts.indices.contains(index) else { return nil }
        var result = texts
        // Inserting takes the free slot at the end of the part; with none, nothing changes.
        func insert(_ value: String?, at position: Int) -> Bool {
            guard position < result.count, let last = result.last, last == nil else { return false }
            result.insert(value, at: position)
            result.removeLast()
            return true
        }
        switch change {
        case .text(let text): result[index] = text
        case .moveRight: guard insert(nil, at: index) else { return nil }
        case .moveLeft:
            guard index > 0, result[index - 1] == nil || result[index - 1] == LyricAligner.melisma else { return nil }
            result.remove(at: index - 1); result.append(nil)
        case .stretch: guard index + 1 < result.count, insert(LyricAligner.melisma, at: index + 1) else { return nil }
        case .shiftRestRight: guard index + 1 < result.count, insert(nil, at: index + 1) else { return nil }
        case .split:
            guard let text = result[index], text != LyricAligner.melisma else { return nil }
            let hyphen = text.hasSuffix("-"), core = hyphen ? String(text.dropLast()) : text
            let first: String, rest: String
            if let space = core.firstIndex(of: " ") {
                // Two words that "Fit" joined.
                first = String(core[..<space]); rest = String(core[core.index(after: space)...]).trimmingCharacters(in: .whitespaces) + (hyphen ? "-" : "")
            } else {
                let syllables = Syllables.split(core)
                if syllables.count >= 2 {
                    first = syllables[0] + "-"; rest = syllables.dropFirst().joined() + (hyphen ? "-" : "")
                } else {
                    let letters = Array(core)
                    guard letters.count >= 2 else { return nil }
                    first = String(letters[..<(letters.count / 2)]) + "-"; rest = String(letters[(letters.count / 2)...]) + (hyphen ? "-" : "")
                }
            }
            result[index] = first
            guard index + 1 < result.count, insert(rest, at: index + 1) else { return nil }
        case .joinNext:
            guard index + 1 < result.count, let first = result[index], let second = result[index + 1], second != LyricAligner.melisma else { return nil }
            result[index] = String((first.hasSuffix("-") ? String(first.dropLast()) + second : first + " " + second).prefix(32))
            result.remove(at: index + 1); result.append(nil)
        }
        return result
    }
}

private extension LyricAligner.Evidence {
    func with(rest: Double) -> LyricAligner.Evidence {
        var copy = self
        copy.restBefore = rest
        if rest >= 0.05 { copy.articulated = 1; copy.vowel = max(copy.vowel, 0.6) }
        return copy
    }
}
