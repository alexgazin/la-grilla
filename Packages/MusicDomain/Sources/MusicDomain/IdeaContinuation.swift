import Foundation

// MARK: - 57 · F7 Continue the idea

/// A few bars of the musician's melody that the continuation reuses.
public struct Motif: Equatable, Sendable {
    public var id: String
    /// Notes with ticks from the motif's first bar.
    public var notes: [NoteEvent]
    /// Length in ticks (whole bars).
    public var length: Int
    public init(id: String, notes: [NoteEvent], length: Int) { self.id = id; self.notes = notes; self.length = length }
}

/// How a motif comes back: as it is, moved along the scale, upside down, backwards, in a new
/// rhythm, or as an answer that comes home.
public enum MotifTransform: String, CaseIterable, Sendable {
    case repeating = "repeat", sequence, invert, retrograde, rhythm, answer
    /// English name; the app localizes it.
    public var title: String {
        switch self {
        case .repeating: "repeat"
        case .sequence: "sequence"
        case .invert: "upside down"
        case .retrograde: "backwards"
        case .rhythm: "new rhythm"
        case .answer: "answer"
        }
    }
}

/// 57 · Renders a motif with a transform. Claude only names the transform; the notes are
/// computed here, so the motif survives by construction. Steps move along the song's scale (the
/// handpan's notes when it has a layout), and strong-beat notes lean to the new chords' tones.
public enum MotifEngine {
    static let sixteenth = barTicks / 16

    /// The motif on a melody track's song bars, or nil when they have no notes.
    public static func motif(_ project: Project, track: Int, bars: ClosedRange<Int>, id: String) -> Motif? {
        let notes = MelodyWriting.notes(project, track: track, bars: bars)
        return notes.isEmpty ? nil : Motif(id: id, notes: notes, length: bars.count * barTicks)
    }

    /// The pitches a motif steps along: the scale over 36…96, or the handpan's notes with their octaves.
    static func ladder(_ project: Project) -> [Int] {
        if let notes = project.instrumentPitches {
            return Array(Set(notes.flatMap { [$0 - 12, $0, $0 + 12] })).filter { (0...127).contains($0) }.sorted()
        }
        return (36...96).filter { project.pitchClasses.contains($0 % 12) }
    }

    static func index(of pitch: Int, in ladder: [Int]) -> Int {
        ladder.indices.min { abs(ladder[$0] - pitch) == abs(ladder[$1] - pitch) ? ladder[$0] < ladder[$1] : abs(ladder[$0] - pitch) < abs(ladder[$1] - pitch) } ?? 0
    }

    static func step(_ pitch: Int, by steps: Int, ladder: [Int]) -> Int {
        ladder[min(ladder.count - 1, max(0, index(of: pitch, in: ladder) + steps))]
    }

    /// The motif's notes after the transform (ticks inside the motif's length).
    static func transformed(_ motif: Motif, transform: MotifTransform, steps: Int, project: Project) -> [NoteEvent] {
        let ladder = ladder(project)
        let notes = motif.notes.filter { $0.tick >= 0 && $0.tick < motif.length }.sorted { $0.tick < $1.tick }
        guard !notes.isEmpty, !ladder.isEmpty else { return notes }
        switch transform {
        case .repeating:
            return notes
        case .sequence:
            return notes.map { var copy = $0; copy.pitch = step($0.pitch, by: steps, ladder: ladder); return copy }
        case .invert:
            let axis = index(of: notes[0].pitch, in: ladder)
            return notes.map { note in
                var copy = note
                copy.pitch = ladder[min(ladder.count - 1, max(0, 2 * axis - index(of: note.pitch, in: ladder)))]
                return copy
            }
        case .retrograde:
            return notes.map { note in
                var copy = note
                copy.tick = max(0, motif.length - note.tick - note.duration)
                return copy
            }.sorted { $0.tick < $1.tick }
        case .rhythm:
            // The motif's pitches in order, in a 3-3-2 rhythm.
            let grid = [0, 3, 6, 8, 11, 14]
            var result: [NoteEvent] = []
            var next = 0
            for bar in 0..<max(1, motif.length / barTicks) {
                for (index, onset) in grid.enumerated() {
                    let end = index + 1 < grid.count ? grid[index + 1] : 16
                    let source = notes[next % notes.count]
                    next += 1
                    result.append(NoteEvent(tick: bar * barTicks + onset * sixteenth, duration: (end - onset) * sixteenth, pitch: source.pitch, velocity: source.velocity))
                }
            }
            return result
        case .answer:
            // The opening as it is; the second half turns the other way and ends on the home note.
            let half = motif.length / 2
            var result = notes
            if let pivot = notes.first(where: { $0.tick >= half }) {
                let axis = index(of: pivot.pitch, in: ladder)
                for index in result.indices where result[index].tick >= half {
                    result[index].pitch = ladder[min(ladder.count - 1, max(0, 2 * axis - self.index(of: notes[index].pitch, in: ladder)))]
                }
            }
            if let last = result.indices.last {
                let homes = ladder.filter { $0 % 12 == project.keyRoot }
                if let home = homes.min(by: { abs($0 - result[last].pitch) < abs($1 - result[last].pitch) }) { result[last].pitch = home }
            }
            return result
        }
    }

    /// A pitch on the song's notes: the handpan's notes, else the scale (or key) over the melody range.
    static func snap(_ pitch: Int, in project: Project) -> Int {
        if project.instrumentPitches != nil { return MelodyWriting.place(pitch, in: project) }
        let ladder = MelodyWriting.ladder(project)
        let folded = MelodyWriting.fold(pitch, in: project)
        return ladder.min { abs($0 - folded) == abs($1 - folded) ? $0 < $1 : abs($0 - folded) < abs($1 - folded) } ?? folded
    }

    /// Notes fitted to chords (ticks from the start of `chords`' window): a note on beat 1 or 3,
    /// or one a beat or longer, moves to the nearest chord tone within a minor third; every note
    /// then sits on the song's notes and in range.
    public static func fit(_ notes: [NoteEvent], chords: [ChordEvent], project: Project) -> [NoteEvent] {
        let ladder = MelodyWriting.ladder(project)
        return notes.map { note in
            var copy = note
            var pitch = snap(note.pitch, in: project)
            let strong = note.tick % (barTicks / 2) == 0 || note.duration >= barTicks / 4
            if strong, let chord = chords.last(where: { $0.tick <= note.tick && note.tick < $0.tick + $0.duration }) {
                let tones = Set(chord.chord.notes.map { (($0 % 12) + 12) % 12 })
                if !tones.contains(pitch % 12) {
                    let near = ladder.filter { tones.contains($0 % 12) && abs($0 - pitch) <= 3 }
                    if let best = near.min(by: { abs($0 - pitch) == abs($1 - pitch) ? $0 < $1 : abs($0 - pitch) < abs($1 - pitch) }) { pitch = best }
                }
            }
            copy.pitch = pitch
            return copy
        }
    }

    /// The motif transformed and repeated over `bars` bars, fitted to `chords` (ticks from the
    /// window's start) and the song's scale.
    public static func render(_ motif: Motif, transform: MotifTransform, steps: Int, bars: Int, chords: [ChordEvent], project: Project) -> [NoteEvent] {
        let length = bars * barTicks
        guard length > 0, motif.length > 0 else { return [] }
        let figure = transformed(motif, transform: transform, steps: max(-7, min(7, steps)), project: project)
        var result: [NoteEvent] = []
        var offset = 0
        while offset < length {
            for note in figure where offset + note.tick < length {
                var copy = note
                copy.id = UUID(); copy.syllable = nil; copy.confidence = nil
                copy.tick += offset
                copy.duration = max(1, min(copy.duration, length - copy.tick))
                result.append(copy)
            }
            offset += motif.length
        }
        return fit(Array(result.prefix(4096)), chords: chords, project: project)
    }
}

/// How much the continuation adds.
public enum ContinueLength: String, CaseIterable, Sendable {
    case onePart, verseChorus, fullSong
    /// English name; the app localizes it.
    public var title: String {
        switch self {
        case .onePart: "+1 part"
        case .verseChorus: "Verse and chorus"
        case .fullSong: "Full song"
        }
    }
    var request: String {
        switch self {
        case .onePart: "one more part"
        case .verseChorus: "a verse and a chorus"
        case .fullSong: "the rest of the song: up to six parts such as chorus, verse, chorus, bridge, chorus, outro"
        }
    }
}

/// 57 · Continues a song after its end: new parts with chords, backing, transitions and a
/// melody built from the musician's motifs. The song itself is never rewritten.
public enum IdeaContinuation {
    public static let roles = ["intro", "verse", "chorus", "bridge", "outro"]
    public static let transitions = ["none", "fill-crash", "riser", "stop", "sweep-down", "toms"]

    public struct Result: Sendable {
        public var project: Project
        public var newSections: [UUID]
        /// The first new bar (0-based).
        public var firstBar: Int
        public var rows: [String]
    }

    static func role(_ text: String) -> RulesBackingComposer.Role? {
        switch text.lowercased() {
        case "intro": .intro
        case "verse": .verse
        case "chorus": .chorus
        case "bridge": .bridge
        case "outro": .outro
        default: nil
        }
    }

    static func name(_ role: RulesBackingComposer.Role) -> String {
        switch role {
        case .intro: NSLocalizedString("Intro", comment: "Section name")
        case .verse: NSLocalizedString("Verse", comment: "Section name")
        case .chorus: NSLocalizedString("Chorus", comment: "Section name")
        case .bridge: NSLocalizedString("Bridge", comment: "Section name")
        case .outro: NSLocalizedString("Outro", comment: "Section name")
        }
    }

    static func roleID(_ role: RulesBackingComposer.Role) -> String {
        switch role { case .intro: "intro"; case .verse: "verse"; case .chorus: "chorus"; case .bridge: "bridge"; case .outro: "outro" }
    }

    /// The melody track motifs come from: the chosen one, else the first melody track with notes.
    public static func melodyTrack(_ project: Project, preferred: UUID?) -> Int? {
        if let preferred, let index = project.tracks.firstIndex(where: { $0.id == preferred }), project.tracks[index].role == .melody { return index }
        let melodies = project.tracks.indices.filter { project.tracks[$0].role == .melody }
        let songBars = 0...max(0, project.length / barTicks - 1)
        return melodies.first { !MelodyWriting.notes(project, track: $0, bars: songBars).isEmpty } ?? melodies.first
    }

    /// Song bars (0-based) that hold notes on a track.
    static func barsWithNotes(_ project: Project, track: Int) -> [Int] {
        let songBars = project.length / barTicks
        guard songBars > 0 else { return [] }
        let notes = MelodyWriting.notes(project, track: track, bars: 0...(songBars - 1))
        return Array(Set(notes.map { $0.tick / barTicks })).sorted()
    }

    /// The musician's first 2–4 bars of melody (0-based song bars), or nil without a melody.
    public static func firstMotifBars(_ project: Project, track: Int) -> ClosedRange<Int>? {
        let bars = barsWithNotes(project, track: track)
        guard let first = bars.first else { return nil }
        let songBars = project.length / barTicks
        var last = first
        while last + 1 < songBars, last - first < 3, bars.contains(last + 1) { last += 1 }
        if last == first, first + 1 < songBars { last = first + 1 }
        return first...last
    }

    /// Contiguous runs of bars as "1–4, 9–12" (1-based) for the request.
    static func runs(_ bars: [Int]) -> String {
        var parts: [String] = []
        var start: Int?, previous = -2
        for bar in bars {
            if bar != previous + 1 { if let start { parts.append(start == previous ? "\(start + 1)" : "\(start + 1)–\(previous + 1)") }; start = bar }
            previous = bar
        }
        if let start { parts.append(start == previous ? "\(start + 1)" : "\(start + 1)–\(previous + 1)") }
        return parts.joined(separator: ", ")
    }

    /// Checks the plan and appends its parts after the song. Every note of the song as it was
    /// sounds exactly as before (checked); only new parts are added.
    public static func result(_ plan: ContinueTask.Plan, input: ContinueTask.Input) throws -> ClaudeTaskResult<Result> {
        let project = input.project
        try project.validate()
        let songBars = project.length / barTicks
        let roomBars = 64 - songBars, roomParts = maximumSections - project.sections.count
        guard roomBars > 0, roomParts > 0 else { throw GeneratorError.songFull }
        var repairs: [String] = []
        let source = melodyTrack(project, preferred: input.melodyTrackID)
        // Motifs: A, B or C, 1–4 bars of the song that hold notes.
        var motifs: [String: Motif] = [:]
        for reference in plan.motifs.prefix(6) {
            let id = reference.id.trimmingCharacters(in: .whitespaces).uppercased()
            guard ["A", "B", "C"].contains(id), motifs[id] == nil else {
                repairs.append(String(format: NSLocalizedString("Motif \"%@\" is not A, B or C and was left out.", comment: "AI repair"), reference.id)); continue
            }
            guard input.keepMotifs else { continue }
            let from = reference.fromBar - 1
            var to = min(songBars - 1, reference.toBar - 1)
            guard let source, from >= 0, from < songBars, to >= from else {
                repairs.append(String(format: NSLocalizedString("Motif %@: bars %d–%d are not in the song's melody.", comment: "AI repair"), id, reference.fromBar, reference.toBar)); continue
            }
            if to - from > 3 { to = from + 3; repairs.append(String(format: NSLocalizedString("Motif %@ was shortened to 4 bars.", comment: "AI repair"), id)) }
            guard let motif = MotifEngine.motif(project, track: source, bars: from...to, id: id) else {
                repairs.append(String(format: NSLocalizedString("Motif %@ (bars %d–%d) has no notes and was left out.", comment: "AI repair"), id, from + 1, to + 1)); continue
            }
            motifs[id] = motif
        }
        var result = project
        var melodyTarget: Int? = source
        if let index = source, project.tracks[index].locked == true {
            melodyTarget = nil
            repairs.append(NSLocalizedString("The melody track is locked, so the new parts have no melody.", comment: "AI repair"))
        }
        let melodyAllowed = source.map { project.tracks[$0].locked != true } ?? true
        let hasBass = project.tracks.contains { $0.role == .bass }
        if plan.sections.count > roomParts { repairs.append(String(format: NSLocalizedString("Only %d parts fit in the song.", comment: "AI repair"), roomParts)) }
        var newIDs: [UUID] = []
        var rows: [String] = []
        var used = 0
        for part in plan.sections.prefix(roomParts) {
            let label = part.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let partRole = role(part.role) ?? RulesBackingComposer.role(of: label)
            if role(part.role) == nil { repairs.append(String(format: NSLocalizedString("Unknown part role \"%@\" was read from the name.", comment: "AI repair"), part.role)) }
            let name = String((label.isEmpty ? self.name(partRole) : label).prefix(60))
            var bars = min(16, max(1, part.bars))
            if bars != part.bars { repairs.append(String(format: NSLocalizedString("%@ was given %d bars.", comment: "AI repair"), name, bars)) }
            if used + bars > roomBars {
                let left = roomBars - used
                guard left >= 1 else { repairs.append(String(format: NSLocalizedString("%@ did not fit in 64 bars and was left out.", comment: "AI repair"), name)); break }
                bars = left
                repairs.append(String(format: NSLocalizedString("%@ was shortened to fit 64 bars.", comment: "AI repair"), name))
            }
            try SectionEditing.append(name: name, bars: bars, to: &result)
            let section = result.sections[result.sections.count - 1]
            newIDs.append(section.id); used += bars
            // Chords
            var chordText = ""
            if result.tracks[0].locked == true {
                if newIDs.count == 1 { repairs.append(NSLocalizedString("The chords track is locked, so the new parts have no chords.", comment: "AI repair")) }
            } else {
                var slots = PartRegeneration.chordSlots(part.chords, part: name, project: result, repairs: &repairs)
                if slots.isEmpty {
                    slots = [.init(PartRegeneration.chord(degree: 0, project: result), beats: 4)]
                    repairs.append(String(format: NSLocalizedString("%@ had no chords and plays the key's home chord.", comment: "AI repair"), name))
                }
                let beats = BackingEditor.beats(slots), wanted = bars * 4
                if beats > wanted || wanted % max(1, beats) != 0 { repairs.append(String(format: NSLocalizedString("%@: the chords were cut at the end of the part.", comment: "AI repair"), name)) }
                try BackingEditor.writeChords(slots, sectionID: section.id, fill: true, in: &result)
                chordText = slots.prefix(6).map(\.chord.symbol).joined(separator: " ")
            }
            // Backing
            if let preset = BeatPreset.preset(part.rhythm) {
                if result.tracks[1].locked != true { try BackingEditor.placeRhythm(preset, at: .init(sectionID: section.id), in: &result) }
            } else if part.rhythm != "none" {
                repairs.append(String(format: NSLocalizedString("Unknown beat \"%@\": the drums stay as they are.", comment: "AI repair"), part.rhythm))
            }
            let texture = ChordTexture(rawValue: part.texture), bass = BassStyle(rawValue: part.bass), energy = SectionEnergy(rawValue: part.energy)
            if texture == nil { repairs.append(String(format: NSLocalizedString("Unknown texture \"%@\" was left out.", comment: "AI repair"), part.texture)) }
            if bass == nil { repairs.append(String(format: NSLocalizedString("Unknown bass style \"%@\" was left out.", comment: "AI repair"), part.bass)) }
            if energy == nil { repairs.append(String(format: NSLocalizedString("Unknown energy \"%@\" was left out.", comment: "AI repair"), part.energy)) }
            // A new bass track would also play under the song's own parts, so it is never added here.
            if texture != nil || energy != nil || (bass != nil && hasBass) {
                try BackingEditor.update([section.id], in: &result) { backing in
                    if let texture { backing.texture = texture == .sustain ? nil : texture }
                    if let bass, hasBass { backing.bass = bass }
                    if let energy { backing.energy = energy == .normal ? nil : energy }
                }
            }
            // Transition into the next part
            if part.transition != "none" {
                if let transition = SongActionResolver.transition(part.transition) {
                    let beats = bars * 4
                    var fitted = transition
                    if fitted.window > beats { fitted.beats = beats }
                    if (try? fitted.validate(sectionBeats: beats)) != nil, let index = result.sections.firstIndex(where: { $0.id == section.id }) {
                        result.sections[index].transition = fitted
                    }
                } else {
                    repairs.append(String(format: NSLocalizedString("Unknown transition \"%@\" was left out.", comment: "AI repair"), part.transition))
                }
            }
            // Melody
            var notes: [NoteEvent] = []
            var cursor = 0
            var melodyParts: [String] = []
            let firstBar = section.start / barTicks
            for segment in part.melody.prefix(16) {
                guard cursor < bars else { repairs.append(String(format: NSLocalizedString("%@: the melody was longer than the part and was cut.", comment: "AI repair"), name)); break }
                let length = min(max(1, segment.bars), bars - cursor)
                if segment.bars > bars - cursor { repairs.append(String(format: NSLocalizedString("%@: the melody was longer than the part and was cut.", comment: "AI repair"), name)) }
                let window = (firstBar + cursor)...(firstBar + cursor + length - 1)
                let chords = MelodyWriting.chords(result, bars: window)
                let kind = segment.source.trimmingCharacters(in: .whitespaces).uppercased()
                switch kind {
                case "A", "B", "C":
                    if !input.keepMotifs { break }
                    guard let motif = motifs[kind] else {
                        repairs.append(String(format: NSLocalizedString("%@: motif %@ is unknown, so those bars rest.", comment: "AI repair"), name, kind)); break
                    }
                    var transform = MotifTransform.repeating
                    if let known = MotifTransform(rawValue: segment.transform) { transform = known } else {
                        repairs.append(String(format: NSLocalizedString("Unknown motif change \"%@\": the motif repeats.", comment: "AI repair"), segment.transform))
                    }
                    let rendered = MotifEngine.render(motif, transform: transform, steps: segment.steps, bars: length, chords: chords, project: result)
                    notes += rendered.map { var copy = $0; copy.tick += cursor * barTicks; return copy }
                    melodyParts.append(String(format: NSLocalizedString("motif %@ %@", comment: "Continue preview"), kind, NSLocalizedString(transform.title, comment: "Motif change")))
                case "NEW":
                    let lines = segment.notes.split(whereSeparator: { $0 == "|" || $0 == "\n" }).enumerated().map { index, line in
                        MelodyBarLine(bar: window.lowerBound + index + 1, notes: String(line))
                    }
                    let parsed = MelodyWriting.parse(lines, bars: window, project: result, loop: true)
                    repairs += parsed.repairs
                    notes += parsed.notes.map { var copy = $0; copy.tick += cursor * barTicks; return copy }
                    if !parsed.notes.isEmpty { melodyParts.append(NSLocalizedString("new melody", comment: "Continue preview")) }
                case "REST":
                    break
                default:
                    repairs.append(String(format: NSLocalizedString("%@: unknown melody source \"%@\", so those bars rest.", comment: "AI repair"), name, segment.source))
                }
                cursor += length
            }
            if !notes.isEmpty, melodyAllowed {
                if melodyTarget == nil {
                    if result.tracks.count < 8 {
                        try result.addMelody(name: NSLocalizedString("Melody (AI)", comment: "Track name"))
                        melodyTarget = result.tracks.count - 1
                    } else if newIDs.count == 1 || melodyParts.count > 0 {
                        repairs.append(NSLocalizedString("There is no room for a melody track, so the new parts have no melody.", comment: "AI repair"))
                    }
                }
                if let target = melodyTarget { MelodyWriting.write(notes, track: target, bars: firstBar...(firstBar + bars - 1), in: &result) }
            }
            var row = String(format: NSLocalizedString("%@ · %d bars", comment: "Continue preview"), name, bars)
            if !chordText.isEmpty { row += " · " + chordText }
            if !melodyParts.isEmpty { row += " · " + MelodyWriting.unique(melodyParts).joined(separator: ", ") }
            rows.append(row)
        }
        guard !newIDs.isEmpty else { throw GeneratorError.emptyAnswer }
        result.removeUnusedPatterns()
        try result.validate()
        guard Compiler.written(project, range: 0..<project.length) == Compiler.written(result, range: 0..<project.length) else { throw GeneratorError.sourceChanged }
        return ClaudeTaskResult(output: Result(project: result, newSections: newIDs, firstBar: songBars, rows: rows), explanation: plan.explanation,
                                repairs: MelodyWriting.unique(repairs), baseRevision: project.revision)
    }

    /// The part to add after the song's last part.
    static func next(after role: RulesBackingComposer.Role, project: Project) -> RulesBackingComposer.Role {
        let roles = Set(project.sections.map { RulesBackingComposer.role(of: $0.name) })
        switch role {
        case .intro: return .verse
        case .verse: return .chorus
        case .chorus: return roles.contains(.bridge) ? .outro : .bridge
        case .bridge: return .chorus
        case .outro: return .chorus
        }
    }

    /// The rules' continuation: a role sequence (Chorus → Verse → Chorus → Bridge → Chorus →
    /// Outro for a full song), chords and templates from the offline composer, transitions where
    /// they usually go, and the musician's first bars of melody as motif A.
    public static func offlinePlan(_ input: ContinueTask.Input) -> ContinueTask.Plan {
        let project = input.project
        let songBars = project.length / barTicks
        var roomBars = 64 - songBars, roomParts = maximumSections - project.sections.count
        guard roomBars > 0, roomParts > 0 else { return ContinueTask.Plan(explanation: "", motifs: [], sections: []) }
        let lastRole = RulesBackingComposer.role(of: project.sections.last?.name ?? "")
        let sequence: [RulesBackingComposer.Role]
        switch input.length {
        case .onePart: sequence = [next(after: lastRole, project: project)]
        case .verseChorus: sequence = [.verse, .chorus]
        case .fullSong: sequence = lastRole == .chorus ? [.verse, .chorus, .bridge, .chorus, .outro] : [.chorus, .verse, .chorus, .bridge, .chorus, .outro]
        }
        let base = min(8, max(4, (project.sections.last?.length ?? 4 * barTicks) / barTicks))
        var layout: [(role: RulesBackingComposer.Role, bars: Int)] = []
        for role in sequence where roomParts > 0 && roomBars > 0 {
            var bars = role == .verse || role == .chorus ? base : max(2, base / 2)
            bars = min(bars, roomBars)
            layout.append((role, bars)); roomBars -= bars; roomParts -= 1
        }
        // A full song that had to be trimmed still ends with its outro.
        if input.length == .fullSong, layout.count < sequence.count, layout.count >= 2, let last = layout.last, last.role != .outro {
            layout[layout.count - 1].role = .outro
        }
        let genre = PhraseBacking.songGenre(project)
        let (texture, bass) = RulesBackingComposer.defaults(for: genre)
        // Motif A: the musician's first bars of melody.
        var motifs: [ContinueTask.Plan.MotifReference] = []
        var motifBars = 0
        if input.keepMotifs, let track = melodyTrack(project, preferred: input.melodyTrackID), let bars = firstMotifBars(project, track: track) {
            motifs = [.init(id: "A", fromBar: bars.lowerBound + 1, toBar: bars.upperBound + 1)]
            motifBars = bars.count
        }
        let shapes: [RulesBackingComposer.Role: [(String, String, Int)]] = [
            .chorus: [("A", "repeat", 0), ("A", "sequence", 2), ("A", "repeat", 0), ("A", "answer", 0)],
            .verse: [("A", "sequence", -1), ("rest", "repeat", 0), ("A", "rhythm", 0), ("A", "answer", 0)],
            .bridge: [("A", "invert", 0), ("rest", "repeat", 0)],
            .outro: [("A", "retrograde", 0), ("rest", "repeat", 0)],
            .intro: [("rest", "repeat", 0)],
        ]
        // 65: the new parts take the progressions of the song's style (its beat's family), chosen by
        // the song's own chords so each song continues its own way; another variation moves on.
        let written = project.sections.flatMap { BackingEditor.chordSlots(project, sectionID: $0.id) }.map(\.chord.symbol).joined(separator: " ")
        let harmony = StyleHarmony.song(StyleHarmony.family(request: "", project: project, genre: genre), project: project,
                                        seed: StyleHarmony.seed(written), variation: input.variation, verseBars: layout.first { $0.role == .verse }?.bars)
        var parts: [ContinueTask.Plan.Part] = []
        for (index, item) in layout.enumerated() {
            let calm = item.role == .intro || item.role == .outro || item.role == .bridge
            let kind: StyleHarmony.PartKind = switch item.role { case .intro: .intro; case .verse: .verse; case .chorus: .chorus; case .bridge: .bridge; case .outro: .outro }
            let chords = harmony.plan(kind, bars: item.bars)
            let beat = RulesBackingComposer.rhythm(for: genre, bpm: project.bpm, variation: max(0, input.variation) + (item.role == .chorus ? 1 : 0), kit: HandDrums.kit(of: project))
            var transition = "none"
            if index + 1 < layout.count {
                switch (item.role, layout[index + 1].role) {
                case (.intro, _): transition = "riser"
                case (_, .chorus): transition = "fill-crash"
                case (_, .bridge): transition = "stop"
                case (_, .outro): transition = "sweep-down"
                default: transition = "toms"
                }
            }
            var melody: [ContinueTask.Plan.Segment] = []
            if motifBars > 0, let shape = shapes[item.role] {
                var cursor = 0, step = 0
                while cursor < item.bars {
                    let pick = shape[step % shape.count]
                    let length = min(motifBars, item.bars - cursor)
                    melody.append(.init(bars: length, source: pick.0, transform: pick.1, steps: pick.2, notes: ""))
                    cursor += length; step += 1
                }
            }
            parts.append(.init(name: name(item.role), role: roleID(item.role), bars: item.bars, chords: chords, rhythm: beat?.id ?? "none",
                               bass: (calm ? BassStyle.held : bass).rawValue, texture: (calm && texture != .handpan ? ChordTexture.pad : texture).rawValue,
                               energy: RulesBackingComposer.energy(item.role).rawValue, transition: transition, melody: melody))
        }
        let explanation = motifs.isEmpty
            ? String(format: NSLocalizedString("%d new parts after your song, in its style.", comment: "Continue"), parts.count)
            : String(format: NSLocalizedString("%d new parts after your song; the melody grows from your bars %d–%d.", comment: "Continue"), parts.count, motifs[0].fromBar, motifs[0].toBar)
        return ContinueTask.Plan(explanation: explanation, motifs: motifs, sections: parts)
    }
}

/// 57 · "Continue the idea" as a task of the shared AI layer.
public enum ContinueTask: ClaudeTask {
    public struct Input: Sendable {
        public var project: Project
        public var length: ContinueLength
        /// Build the melody from the musician's motifs (otherwise new lines or rests).
        public var keepMotifs: Bool
        /// The melody track motifs come from (nil = the first melody track with notes).
        public var melodyTrackID: UUID?
        public var language: String
        public var variation: Int
        public var styleMemory: String?
        public init(project: Project, length: ContinueLength = .verseChorus, keepMotifs: Bool = true, melodyTrackID: UUID? = nil,
                    language: String = "en", variation: Int = 0, styleMemory: String? = nil) {
            self.project = project; self.length = length; self.keepMotifs = keepMotifs; self.melodyTrackID = melodyTrackID
            self.language = language; self.variation = variation; self.styleMemory = styleMemory
        }
    }
    public struct Plan: Codable, Equatable, Sendable {
        public struct MotifReference: Codable, Equatable, Sendable {
            public var id: String
            public var fromBar: Int
            public var toBar: Int
            public init(id: String, fromBar: Int, toBar: Int) { self.id = id; self.fromBar = fromBar; self.toBar = toBar }
        }
        public struct Segment: Codable, Equatable, Sendable {
            public var bars: Int
            public var source: String
            public var transform: String
            public var steps: Int
            public var notes: String
            public init(bars: Int, source: String, transform: String, steps: Int, notes: String) {
                self.bars = bars; self.source = source; self.transform = transform; self.steps = steps; self.notes = notes
            }
        }
        public struct Part: Codable, Equatable, Sendable {
            public var name: String
            public var role: String
            public var bars: Int
            public var chords: [BackingPlan.ChordStep]
            public var rhythm: String
            public var bass: String
            public var texture: String
            public var energy: String
            public var transition: String
            public var melody: [Segment]
            public init(name: String, role: String, bars: Int, chords: [BackingPlan.ChordStep], rhythm: String, bass: String, texture: String, energy: String, transition: String, melody: [Segment]) {
                self.name = name; self.role = role; self.bars = bars; self.chords = chords; self.rhythm = rhythm; self.bass = bass
                self.texture = texture; self.energy = energy; self.transition = transition; self.melody = melody
            }
        }
        public var explanation: String
        public var motifs: [MotifReference]
        public var sections: [Part]
        public init(explanation: String, motifs: [MotifReference], sections: [Part]) { self.explanation = explanation; self.motifs = motifs; self.sections = sections }
    }
    public typealias Output = IdeaContinuation.Result

    public static let profile = ClaudeTaskProfile(id: "continue", tier: .heavy, maxTokens: 12000, scopes: [.music, .notes])

    public static let instructions = """
    TASK: CONTINUE THE IDEA
    Write the parts that come after the end of the song. The existing parts stay exactly as they are; you only add.
    - motifs: up to three of the musician's own melody fragments, id A, B or C, fromBar and toBar as song bars from 1 \
    (1–4 bars that hold notes).
    - sections: the new parts in order: name, role (intro, verse, chorus, bridge, outro), bars (1–16), chords \
    {symbol, beats} (beats add up to bars × 4; a shorter list repeats), rhythm, bass, texture, energy, and transition: \
    how the part leads into the next one (none, fill-crash, riser, stop, sweep-down, toms).
    - melody: segments that fill the part in order: {bars, source, transform, steps, notes}. source A, B or C reuses a \
    motif with transform repeat, sequence (steps = scale steps up or down), invert, retrograde, rhythm (same notes, \
    new rhythm) or answer (comes home); the app computes the notes. source new writes notes: note lines, one bar per \
    line, separated by "|". source rest is silence. Unused fields: transform "repeat", steps 0, notes "".
    - Build the song's shape: choruses denser than verses, a bridge that contrasts, calm outros. Reuse the motifs so \
    the new parts sound like the same song.
    - Stay inside the song's scale; keep its tempo and style. Respect the room given in the request.
    - explanation: one or two short sentences.
    """

    public static var schema: JSONValue {
        let chord = Schema.object(["symbol": Schema.string("Chord symbol such as Am, F#m7, Bbmaj7, Dsus4"), "beats": Schema.int("Length in beats; 4 beats = 1 bar")])
        let motif = Schema.object(["id": Schema.oneOf(["A", "B", "C"]), "fromBar": Schema.int("Song bar from 1"), "toBar": Schema.int("Song bar from 1")])
        let segment = Schema.object([
            "bars": Schema.int(),
            "source": Schema.oneOf(["A", "B", "C", "new", "rest"]),
            "transform": Schema.oneOf(MotifTransform.allCases.map(\.rawValue)),
            "steps": Schema.int("Scale steps for sequence, else 0"),
            "notes": Schema.string("For source new: note lines separated by |; else empty"),
        ])
        let part = Schema.object([
            "name": Schema.string(), "role": Schema.oneOf(IdeaContinuation.roles), "bars": Schema.int(), "chords": Schema.array(chord),
            "rhythm": Schema.oneOf(BeatPreset.library.map(\.id) + ["none"]),
            "bass": Schema.oneOf(BassStyle.allCases.map(\.rawValue)),
            "texture": Schema.oneOf(ChordTexture.allCases.map(\.rawValue)),
            "energy": Schema.oneOf(SectionEnergy.allCases.map(\.rawValue)),
            "transition": Schema.oneOf(IdeaContinuation.transitions),
            "melody": Schema.array(segment),
        ])
        return Schema.object(["explanation": Schema.string("One or two sentences in the musician's language"), "motifs": Schema.array(motif), "sections": Schema.array(part)])
    }

    public static func content(_ input: Input) throws -> [ClaudeContent] {
        let project = input.project
        let songBars = project.length / barTicks
        let roomBars = 64 - songBars, roomParts = maximumSections - project.sections.count
        guard roomBars > 0, roomParts > 0 else { throw GeneratorError.songFull }
        var lines = [ClaudePipeline.header(task: "continue the idea", language: input.language, variation: input.variation)]
        lines.append("Continue the song after bar \(songBars) with \(input.length.request). Room: at most \(roomBars) more bars and \(roomParts) more parts.")
        var focus = Set(project.sections.indices.suffix(2))
        if let track = IdeaContinuation.melodyTrack(project, preferred: input.melodyTrackID) {
            let bars = IdeaContinuation.barsWithNotes(project, track: track)
            if input.keepMotifs, !bars.isEmpty {
                lines.append("Melody bars with notes (\(SongDigest.trackTitle(project, index: track))): \(IdeaContinuation.runs(bars)). Name up to three motifs from them and reuse them in the new parts.")
                if let first = bars.first, let part = project.sections.firstIndex(where: { $0.start <= first * barTicks && first * barTicks < $0.start + $0.length }) { focus.insert(part) }
            } else {
                lines.append("Do not reuse motifs: write new melody lines (source new) or rests; motifs [].")
            }
        } else {
            lines.append("The song has no melody yet: write new melody lines (source new) or rests; motifs [].")
        }
        lines.append(SongDigest.text(project, focus: .parts(focus.sorted()), detail: [.harmony, .backing, .notes]))
        if let style = input.styleMemory, !style.isEmpty { lines.append("Musician usually: " + String(style.prefix(500))) }
        return [.text(lines.joined(separator: "\n"))]
    }

    public static func offlinePlan(_ input: Input) -> Plan? {
        let plan = IdeaContinuation.offlinePlan(input)
        return plan.sections.isEmpty ? nil : plan
    }

    public static func fixturePlan(_ input: Input) -> Plan {
        var fixed = input
        fixed.variation = 0
        var plan = IdeaContinuation.offlinePlan(fixed)
        plan.explanation = "Fixture: new parts that grow from your first bars."
        return plan
    }

    public static func result(_ plan: Plan, input: Input) throws -> ClaudeTaskResult<Output> { try IdeaContinuation.result(plan, input: input) }
}
