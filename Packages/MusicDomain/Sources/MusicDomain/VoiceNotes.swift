import Foundation

// MARK: - 59 · Sung notes → the song's notes (architect B3)
//
// Places the transcribed notes in ticks (at the song's tempo, or at a free take's own tempo once
// the musician makes it the song's), then snaps them as chosen: rhythm (as sung, soft 50 %, 1/16,
// 1/8, 1/8 triplet, the song's swing), pitch (semitones, the key or the song's scale, chord tones
// for long notes) and expression (bends and vibrato, vibrato only, flat). Also the range check for
// "Hear it as…" and Claude's tidy-up, which receives only these notes, never the recording.

/// What the placement needs from the song.
public struct VoiceNoteContext: Equatable, Sendable {
    /// Tempo for seconds → ticks.
    public var bpm: Double
    /// Ticks available (the capture length; a free take may be longer than its part).
    public var length: Int
    /// The scale to snap to: root and intervals, and a handpan's own notes when the song has one.
    public var keyRoot: Int
    public var scaleIntervals: [Int]
    public var instrumentPitches: [Int]?
    /// Chords sounding under the take, in ticks from the take's start.
    public var chords: [ChordEvent]
    /// 0.5 straight … 0.75 (the song's swing for "Song swing").
    public var swing: Double
    /// Seconds of the take placed at tick 0 (a free take starts at its first note or beat).
    public var startSeconds: Double

    public init(bpm: Double, length: Int, keyRoot: Int = 0, scaleIntervals: [Int] = [0, 2, 4, 5, 7, 9, 11], instrumentPitches: [Int]? = nil,
                chords: [ChordEvent] = [], swing: Double = 0.5, startSeconds: Double = 0) {
        self.bpm = bpm; self.length = length; self.keyRoot = keyRoot; self.scaleIntervals = scaleIntervals
        self.instrumentPitches = instrumentPitches; self.chords = chords; self.swing = swing; self.startSeconds = startSeconds
    }

    /// The context of a take over `section` of `project`, starting `offsetTicks` into it.
    public static func make(project: Project, sectionID: UUID, offsetTicks: Int, length: Int, key: KeyCandidate? = nil,
                            bpm: Double? = nil, startSeconds: Double = 0) -> VoiceNoteContext {
        let scale = KeyTempoEstimator.snapKey(project: project, chosen: key)
        var chords: [ChordEvent] = []
        if let section = project.sections.first(where: { $0.id == sectionID }) {
            let start = section.start + offsetTicks
            chords = VoiceNotes.chords(project, range: start..<min(project.length, start + length))
        }
        return VoiceNoteContext(bpm: bpm ?? project.bpm, length: length, keyRoot: scale.root, scaleIntervals: scale.intervals,
                                instrumentPitches: scale.handpan, chords: chords, swing: VoiceNotes.songSwing(project, sectionID: sectionID),
                                startSeconds: startSeconds)
    }
}

public enum VoiceNotes {
    /// Slurred notes overlap the previous one by this many ticks (legato on a mono instrument).
    public static let legatoTicks = 12

    /// The notes in ticks, snapped as `options` say, mono (one note at a time), inside `length`.
    public static func events(_ notes: [TranscribedNote], options: TranscriptionOptions, context: VoiceNoteContext) -> [NoteEvent] {
        guard context.bpm.isFinite, (40...240).contains(context.bpm), context.length > 0, context.length <= songTickLimit,
              options.offsetSeconds.isFinite, abs(options.offsetSeconds) <= 1 else { return [] }
        let ticksPerSecond = context.bpm / 60 * Double(ppq)
        var placed: [(note: NoteEvent, slurred: Bool)] = []
        for sung in notes.sorted(by: { $0.onset < $1.onset }) {
            let shift = context.startSeconds + options.offsetSeconds
            var start = Int(((sung.onset - shift) * ticksPerSecond).rounded())
            var end = Int(((sung.onset + sung.duration - shift) * ticksPerSecond).rounded())
            guard end > 0, start < context.length else { continue }
            start = max(0, start); end = min(context.length, end)
            (start, end) = snapRhythm(start: start, end: end, snap: options.rhythm, swing: context.swing, length: context.length)
            guard end > start else { continue }
            var event = NoteEvent(tick: start, duration: end - start, pitch: snapPitch(sung.pitch, at: start, duration: end - start, snap: options.pitch, context: context),
                                  velocity: min(127, max(1, sung.velocity)), confidence: min(1, max(0, sung.confidence)))
            event.expression = NoteExpression.placed(sung.expression, ticksPerSecond: ticksPerSecond, duration: event.duration, keep: options.expression)
            placed.append((event, sung.slurred))
        }
        return mono(placed, length: context.length)
    }

    /// One note at a time: the more confident note wins a shared start; an earlier note ends where
    /// the next begins, overlapping it by `legatoTicks` when the voice slid into it.
    static func mono(_ placed: [(note: NoteEvent, slurred: Bool)], length: Int) -> [NoteEvent] {
        var result: [NoteEvent] = []
        var slurs: [Bool] = []
        for entry in placed.sorted(by: { $0.note.tick < $1.note.tick }) {
            if let previous = result.last, previous.tick == entry.note.tick {
                if (entry.note.confidence ?? 0) > (previous.confidence ?? 0) { result[result.count - 1] = entry.note; slurs[slurs.count - 1] = entry.slurred }
                continue
            }
            result.append(entry.note); slurs.append(entry.slurred)
        }
        for index in result.indices.dropLast() {
            let next = result[index + 1]
            let limit = next.tick + (slurs[index + 1] ? legatoTicks : 0)
            if result[index].tick + result[index].duration > limit || slurs[index + 1] {
                result[index].duration = max(1, min(limit, length) - result[index].tick)
            }
            if let expression = result[index].expression {
                result[index].expression = NoteExpression.trimmed(expression, duration: result[index].duration)
            }
        }
        return result
    }

    /// Moves a note's start (and end) toward the grid.
    static func snapRhythm(start: Int, end: Int, snap: RhythmSnap, swing: Double, length: Int) -> (Int, Int) {
        guard snap != .asSung else { return (start, end) }
        let quantizer = GrooveQuantizer(grid: snap.grid, strength: snap.strength, swing: snap == .songSwing ? swing : 0.5)
        let newStart = min(length - 1, quantizer.tick(start, length: Int.max / 4))
        let rawEnd = quantizer.tick(end, length: Int.max / 4)
        let minimum = max(1, snap.grid / 2)
        let newEnd = min(length, max(newStart + minimum, rawEnd))
        return (newStart, newEnd)
    }

    /// The pitch after snapping: as sung, the nearest scale (or handpan) note, or for notes of a
    /// beat or longer the nearest tone of the chord sounding then.
    static func snapPitch(_ pitch: Int, at tick: Int, duration: Int, snap: PitchSnap, context: VoiceNoteContext) -> Int {
        switch snap {
        case .semitone: return pitch
        case .scale: return scaleSnap(pitch, context: context)
        case .chordTones:
            guard duration >= ppq, let chord = context.chords.first(where: { $0.tick <= tick && tick < $0.tick + $0.duration })?.chord else {
                return scaleSnap(pitch, context: context)
            }
            let tones = Set(chord.notes.map { (($0 % 12) + 12) % 12 })
            for distance in 0...6 {
                if tones.contains(((pitch - distance) % 12 + 12) % 12) { return max(0, pitch - distance) }
                if tones.contains(((pitch + distance) % 12 + 12) % 12) { return min(127, pitch + distance) }
            }
            return pitch
        }
    }

    /// The nearest note of the scale (ties go down); on a handpan, its nearest note within a fifth.
    public static func scaleSnap(_ pitch: Int, context: VoiceNoteContext) -> Int {
        if let notes = context.instrumentPitches, !notes.isEmpty {
            let candidates = notes.flatMap { [$0 - 12, $0, $0 + 12] }
            if let best = candidates.min(by: { (abs($0 - pitch), $0) < (abs($1 - pitch), $1) }), abs(best - pitch) <= 6 { return best }
        }
        let classes = Set(context.scaleIntervals.map { (($0 + context.keyRoot) % 12 + 12) % 12 })
        guard !classes.isEmpty else { return pitch }
        for distance in 0...6 {
            if classes.contains(((pitch - distance) % 12 + 12) % 12) { return max(0, pitch - distance) }
            if classes.contains(((pitch + distance) % 12 + 12) % 12) { return min(127, pitch + distance) }
        }
        return pitch
    }

    /// The chords of the harmony track over `range` of the song, in ticks from the range's start.
    public static func chords(_ project: Project, range: Range<Int>) -> [ChordEvent] {
        guard let harmony = project.tracks.first(where: { $0.role == .harmony }) else { return [] }
        var result: [ChordEvent] = []
        for clip in harmony.clips where clip.muted != true {
            guard let pattern = project.patterns.first(where: { $0.id == clip.patternID }), pattern.length > 0 else { continue }
            for cycle in stride(from: -clip.offset, to: clip.length, by: pattern.length) {
                for chord in pattern.chords {
                    let start = clip.start + max(0, cycle + chord.tick), end = clip.start + min(clip.length, cycle + chord.tick + chord.duration)
                    let low = max(start, range.lowerBound), high = min(end, range.upperBound)
                    guard high > low else { continue }
                    result.append(ChordEvent(tick: low - range.lowerBound, duration: high - low, chord: chord.chord))
                }
            }
        }
        return result.sorted { $0.tick < $1.tick }
    }

    /// The song's swing for "Song swing": the part's beat template, else its latest drum take.
    public static func songSwing(_ project: Project, sectionID: UUID) -> Double {
        guard let section = project.sections.first(where: { $0.id == sectionID }), let drums = project.tracks.first(where: { $0.role == .drums }) else { return 0.5 }
        let patterns = drums.clips.filter { $0.start < section.start + section.length && $0.start + $0.length > section.start }
            .compactMap { clip in project.patterns.first { $0.id == clip.patternID } }
        for pattern in patterns {
            if let swing = pattern.template.flatMap(BeatPreset.preset)?.swing { return min(0.75, max(0.5, swing)) }
            if let swing = pattern.drumTakes?.last?.timing?.swing { return min(0.75, max(0.5, swing)) }
        }
        return 0.5
    }

    /// Notes below and above an instrument's range (its comfortable range when it has one).
    public static func outOfRange(_ notes: [NoteEvent], instrument: InstrumentEntry) -> (below: Int, above: Int, lowest: Int, highest: Int) {
        let range = instrument.range
        return (notes.filter { $0.pitch < range.lowerBound }.count, notes.filter { $0.pitch > range.upperBound }.count, range.lowerBound, range.upperBound)
    }

    /// The notes moved by octaves (kept inside MIDI).
    public static func transposed(_ notes: [NoteEvent], octaves: Int) -> [NoteEvent] {
        notes.map { note in var moved = note; moved.pitch = min(127, max(0, note.pitch + 12 * octaves)); return moved }
    }

    /// The parts of a note's spoken description: "bend up", "vibrato", "unsure" (English keys).
    public static func descriptionKeys(_ note: NoteEvent) -> [String] {
        var keys: [String] = []
        if let direction = note.expression?.bendDirection { keys.append(direction == .plus ? "bend up" : "bend down") }
        if note.expression?.vibrato != nil { keys.append("vibrato") }
        if (note.confidence ?? 1) < TranscribedNote.uncertainBelow { keys.append("unsure") }
        return keys
    }
}

extension NoteExpression {
    /// The expression of a note shortened to `duration` ticks: later points and a vibrato that
    /// would start after the end go.
    static func trimmed(_ expression: NoteExpression, duration: Int) -> NoteExpression? {
        var result = expression
        if let bend = expression.bend {
            let kept = bend.filter { $0.tick < duration }
            result.bend = kept.contains(where: { $0.cents != 0 }) ? kept : nil
        }
        if let vibrato = expression.vibrato, vibrato.delayTicks >= duration { result.vibrato = nil }
        return result.isEmpty ? nil : result
    }
}

// MARK: - Claude: tidy the sung melody (notes only, never the recording)

/// Claude's answer: the notes to keep, with corrected starts and lengths.
public struct VoiceTidyPlan: Codable, Sendable, Equatable {
    public struct Note: Codable, Sendable, Equatable {
        /// Index into the notes sent.
        public var index: Int
        public var tick: Int
        public var duration: Int
        /// Optional corrected pitch (at most two semitones away).
        public var pitch: Int?
        public init(index: Int, tick: Int, duration: Int, pitch: Int? = nil) { self.index = index; self.tick = tick; self.duration = duration; self.pitch = pitch }
    }
    public var explanation: String
    public var notes: [Note]
    public init(explanation: String, notes: [Note]) { self.explanation = explanation; self.notes = notes }
}

/// The tidied notes and what changed.
public struct VoiceTidyResult: Sendable, Equatable {
    public var notes: [NoteEvent]
    public var removed: Int
    public var evened: Int
    public var keptVibrato: Bool
}

public enum VoiceTidyTask: ClaudeTask {
    public struct Input: Sendable {
        public var notes: [NoteEvent]
        public var bpm: Double
        public var keyName: String
        public var length: Int
        public var language: String
        public var revision: Int
        public init(notes: [NoteEvent], bpm: Double, keyName: String, length: Int, language: String, revision: Int = 0) {
            self.notes = notes; self.bpm = bpm; self.keyName = keyName; self.length = length; self.language = language; self.revision = revision
        }
    }
    public typealias Plan = VoiceTidyPlan
    public typealias Output = VoiceTidyResult

    public static let profile = ClaudeTaskProfile(id: "voice-tidy", tier: .light, maxTokens: 4000, scopes: [.notes], usesPrimer: false)

    public static let instructions = """
    TASK: TIDY A SUNG MELODY
    The musician sang a melody; it was turned into notes on the phone (you never hear the recording). \
    Return the notes to keep with tidied timing. Remove stray notes (very short, unsure blips between real \
    notes), even out the rhythm where it is clearly meant to be on the beat, and keep the musician's \
    phrasing. Ticks: 960 per beat. Keep every note's pitch unless it is clearly a slip; then move it at \
    most two semitones. Never add notes. Notes must not overlap and must stay inside the given length.
    - notes: index (of the note sent), tick, duration, pitch (the sent pitch unless corrected).
    - explanation: one short sentence in the musician's language.
    """

    public static var schema: JSONValue {
        Schema.object([
            "explanation": Schema.string("One short sentence in the musician's language"),
            "notes": Schema.array(Schema.object(["index": Schema.int("Index of the sent note"), "tick": Schema.int("Start in ticks"),
                                                 "duration": Schema.int("Length in ticks"), "pitch": Schema.int("MIDI pitch: the sent one unless it is a slip")])),
        ])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        var lines = [ClaudePipeline.header(task: "tidy a sung melody", language: input.language, variation: 0)]
        lines.append("Tempo \(Int(input.bpm.rounded())) BPM, key \(input.keyName), length \(input.length) ticks.")
        lines.append("Notes (index: tick, duration, pitch, confidence 0–1, vibrato):")
        for (index, note) in input.notes.enumerated() {
            let confidence = String(format: "%.2f", note.confidence ?? 1)
            lines.append("\(index): \(note.tick), \(note.duration), \(note.pitch), \(confidence)\(note.expression?.vibrato != nil ? ", vibrato" : "")")
        }
        return [.text(lines.joined(separator: "\n"))]
    }

    /// On this iPhone: drop short unsure blips and pull starts halfway to the sixteenth grid.
    public static func offlinePlan(_ input: Input) -> VoiceTidyPlan? {
        let notes = input.notes.enumerated().compactMap { index, note -> VoiceTidyPlan.Note? in
            if note.duration < 120, (note.confidence ?? 1) < TranscribedNote.uncertainBelow { return nil }
            let grid = 240, target = (note.tick + grid / 2) / grid * grid
            return VoiceTidyPlan.Note(index: index, tick: note.tick + (target - note.tick) / 2, duration: note.duration, pitch: note.pitch)
        }
        return VoiceTidyPlan(explanation: NSLocalizedString("Made on this iPhone from the words it knows.", comment: "Bar edit"), notes: notes)
    }

    /// UI tests: the shortest note goes, the others start on the nearest eighth.
    public static func fixturePlan(_ input: Input) -> VoiceTidyPlan {
        let shortest = input.notes.indices.min { input.notes[$0].duration < input.notes[$1].duration }
        let notes = input.notes.enumerated().compactMap { index, note -> VoiceTidyPlan.Note? in
            guard index != shortest || input.notes.count < 2 else { return nil }
            return VoiceTidyPlan.Note(index: index, tick: (note.tick + 240) / 480 * 480, duration: note.duration, pitch: note.pitch)
        }
        return VoiceTidyPlan(explanation: "Fixture: removed the shortest note and put the others on eighths.", notes: notes)
    }

    public static func result(_ plan: VoiceTidyPlan, input: Input) throws -> ClaudeTaskResult<VoiceTidyResult> {
        var repairs: [String] = []
        var used = Set<Int>()
        var notes: [NoteEvent] = []
        var evened = 0
        for entry in plan.notes.sorted(by: { $0.tick < $1.tick }) {
            guard input.notes.indices.contains(entry.index), !used.contains(entry.index) else { continue }
            used.insert(entry.index)
            var note = input.notes[entry.index]
            let tick = min(max(0, input.length - 1), max(0, entry.tick))
            let duration = min(input.length - tick, max(1, entry.duration))
            if tick != note.tick || duration != note.duration { evened += 1 }
            note.tick = tick; note.duration = duration
            if let pitch = entry.pitch, abs(pitch - note.pitch) <= 2, (0...127).contains(pitch) { note.pitch = pitch }
            else if entry.pitch != nil, entry.pitch != note.pitch { repairs.append(NSLocalizedString("A pitch change larger than two semitones was ignored.", comment: "AI repair")) }
            if let expression = note.expression { note.expression = NoteExpression.trimmed(expression, duration: duration) }
            notes.append(note)
        }
        guard !notes.isEmpty else { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no notes were kept", comment: "AI composer")) }
        // No overlaps: an earlier note ends where the next begins.
        for index in notes.indices.dropLast() where notes[index].tick + notes[index].duration > notes[index + 1].tick {
            notes[index].duration = max(1, notes[index + 1].tick - notes[index].tick)
        }
        notes = notes.reduce(into: [NoteEvent]()) { kept, note in if kept.last?.tick != note.tick { kept.append(note) } }
        let removed = input.notes.count - notes.count
        let keptVibrato = notes.contains { $0.expression?.vibrato != nil } || !input.notes.contains { $0.expression?.vibrato != nil }
        let explanation = String(plan.explanation.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        return ClaudeTaskResult(output: VoiceTidyResult(notes: notes, removed: removed, evened: evened, keptVibrato: keptVibrato),
                                explanation: explanation, repairs: repairs, baseRevision: input.revision)
    }
}
