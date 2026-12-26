import Foundation

// MARK: - 67 · Claude writes the song's own riff

/// Andrey on build 65: "it makes the same thing", "even the chords are alike". A backing plan only
/// picked menu items (a beat id, a bass style, a texture), so every song was built from the same
/// library material. The hook is a line Claude writes note for note: a bass riff or a lead hook of
/// one or two bars that plays in the parts it names (the intro, the choruses), so each song opens on
/// an idea of its own.
public struct HookPlan: Codable, Equatable, Sendable {
    /// bass | lead | none
    public var track: String
    /// 1 or 2
    public var bars: Int
    /// "A2:0:0.5 C3:0.75:0.25 …": note name with octave, start beat, length in beats.
    public var notes: String
    /// The parts it plays in, by name ("Intro", "Chorus").
    public var parts: [String]

    public init(track: String, bars: Int, notes: String, parts: [String]) {
        self.track = track; self.bars = bars; self.notes = notes; self.parts = parts
    }

    /// 67 · The parts' own lines (`BackingPlan.lines`): up to 8 bars each (68: a melody that develops
    /// over a whole 8-bar phrase, not a 2-bar loop).
    static let lineSchema = Schema.object([
        "track": Schema.oneOf(["bass", "lead"]),
        "bars": Schema.int("1 to 8"),
        "notes": Schema.string("Space-separated note:startBeat:lengthBeats over the line's bars, e.g. \"E4:0:1 G4:1.5:0.5 A4:2:1.5\""),
        "parts": Schema.array(Schema.string("A part name from sections")),
    ], description: "A melody or bass line written note for note for the parts it names")

    static let schema = Schema.object([
        "track": Schema.oneOf(["bass", "lead", "none"]),
        "bars": Schema.int(),
        "notes": Schema.string("Space-separated note:startBeat:lengthBeats, e.g. \"A2:0:0.75 C3:1:0.5 E3:1.5:0.5\" (note names with octave, # or b; beats from 0 within the hook)"),
        "parts": Schema.array(Schema.string("A part name from sections")),
    ], description: "The song's own riff or hook, written note for note")

    /// Note names with octave ("C#3", "Eb4") as MIDI pitches; nil for anything else.
    static func pitch(_ name: String) -> Int? {
        let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        var text = Substring(name.trimmingCharacters(in: .whitespaces))
        guard let first = text.first.map({ Character($0.uppercased()) }), let base = letters[first] else { return nil }
        text = text.dropFirst()
        var semitone = base
        if text.first == "#" || text.first == "♯" { semitone += 1; text = text.dropFirst() }
        else if text.first == "b" || text.first == "♭" { semitone -= 1; text = text.dropFirst() }
        guard let octave = Int(text), (0...8).contains(octave) else { return nil }
        return (octave + 1) * 12 + semitone
    }

    /// The hook's notes in ticks from its start, inside its bars; nil when fewer than two notes read.
    func events() -> [NoteEvent]? {
        let length = max(1, min(8, bars)) * barTicks
        // Tokens as written: "A2:0:0.5"; a note without a length ("G4:0", seen in answers) lasts to the
        // next start, at most a beat; rests ("r:3.5") only mark time.
        var read: [(pitch: Int?, tick: Int, beats: Double?)] = []
        for token in notes.split(whereSeparator: { $0 == " " || $0 == "," }).prefix(160) {
            let fields = token.split(separator: ":")
            guard fields.count == 2 || fields.count == 3, let start = Double(fields[1]), start >= 0 else { continue }
            let tick = Int((start * Double(ppq)).rounded())
            guard tick < length else { continue }
            let beats = fields.count == 3 ? Double(fields[2]).flatMap { $0 > 0 ? $0 : nil } : nil
            if fields.count == 3, beats == nil { continue }
            read.append((Self.pitch(String(fields[0])), tick, beats))
        }
        read.sort { $0.tick < $1.tick }
        var result: [NoteEvent] = []
        for (n, item) in read.enumerated() {
            guard let pitch = item.pitch else { continue }
            let next = read.dropFirst(n + 1).first { $0.tick > item.tick }?.tick ?? length
            let written = item.beats.map { Int(($0 * Double(ppq)).rounded()) } ?? min(ppq, next - item.tick)
            let duration = max(ppq / 8, min(length - item.tick, written))
            // Notes on the beat lead, the ones between lean back.
            result.append(NoteEvent(tick: item.tick, duration: duration, pitch: pitch, velocity: item.tick % ppq == 0 ? 102 : 86))
        }
        return result.count >= 2 ? result : nil
    }

    /// Plays the hook in its parts on the bass or the lead track (each part gets its own pattern, so
    /// other parts sharing a pattern keep theirs). False when there is nothing to play it on.
    @discardableResult
    static func apply(_ hook: HookPlan, to project: inout Project, sections allowed: Set<UUID>? = nil, repairs: inout [String]) -> Bool {
        !place(hook, in: &project, sections: allowed, repairs: &repairs).isEmpty
    }

    /// `apply`, returning the patterns it wrote (one per part). 67 · Each repetition of the line is
    /// fitted to the chords sounding under it (`fit`); a locked track keeps what it plays.
    static func place(_ hook: HookPlan, in project: inout Project, sections allowed: Set<UUID>? = nil, lead: Bool = true, bass: Bool = true, repairs: inout [String]) -> [UUID] {
        guard hook.track != "none", let events = hook.events() else { return [] }
        let isBass = hook.track == "bass"
        // A lead goes on the first melody that is not a bass line, a guide voice or the musician's
        // locked track, and only where the words ask for one (`BackingBrief.addsLead`).
        // 84: a bass line only where the words do not refuse the bass.
        if isBass ? !bass : !lead { return [] }
        let target: Int?
        if isBass { target = bassLineTrack(in: &project, repairs: &repairs) }
        else { target = InstrumentTargets.melodies(project).first { project.tracks[$0].guideVoice == nil } }
        guard let track = target else {
            let note = NSLocalizedString("The song's riff had no track to play on and was left out.", comment: "AI repair")
            if !isBass, !repairs.contains(note) { repairs.append(note) }
            return []
        }
        guard project.tracks[track].locked != true else {
            repairs.append(NSLocalizedString("The track for Claude's line is locked, so it keeps what it plays.", comment: "AI repair"))
            return []
        }
        // Into the track's register, by octaves.
        let range = isBass ? 28...55 : 55...86
        let middle = events.map(\.pitch).sorted()[events.count / 2]
        var shift = 0
        while middle + shift < range.lowerBound { shift += 12 }
        while middle + shift > range.upperBound { shift -= 12 }
        // 84: and into what the lead's instrument plays (a tenor saxophone ends at G5): the whole line by octaves, then the notes left over.
        let reach = InstrumentCatalog.entry(project.tracks[track].studioSound).map(\.range), low = events.map(\.pitch).min()!, high = events.map(\.pitch).max()!
        if let reach, !isBass {
            while high + shift > reach.upperBound, low + shift - 12 >= reach.lowerBound { shift -= 12 }
            while low + shift < reach.lowerBound, high + shift + 12 <= reach.upperBound { shift += 12 }
        }
        let span = max(1, min(8, hook.bars)) * barTicks
        var placed: [UUID] = []
        for section in project.sections where allowed?.contains(section.id) != false && Self.names(hook.parts, section.name) {
            var notes: [NoteEvent] = []
            let starts = Array(stride(from: 0, to: section.length, by: span))
            for (turn, offset) in starts.enumerated() {
                // A player repeating a line answers it a little softer every other time and lets the
                // part's last note ring, instead of looping the same take.
                let answer = turn % 2 == 1 ? -8 : 0
                for event in events where offset + event.tick < section.length {
                    var note = NoteEvent(tick: offset + event.tick, duration: min(event.duration, section.length - offset - event.tick),
                                         pitch: min(127, max(0, event.pitch + shift)), velocity: max(30, min(127, event.velocity + answer)))
                    note.duration = max(1, note.duration)
                    notes.append(note)
                }
            }
            if starts.count > 1, let last = notes.indices.last {
                notes[last].duration = max(notes[last].duration, min(2 * ppq, section.length - notes[last].tick))
            }
            notes = fit(notes, chords: Arrangement.harmony(project, section: section), scale: project.pitchClasses, bass: isBass)
            if let reach { notes = notes.map { var note = $0; note.pitch = BackingRender.folded(note.pitch, into: reach); return note } }
            let pattern = Pattern(length: section.length, notes: notes)
            BeatMachine.place(pattern, on: track, section: section, in: &project)
            // The derived root bass rests where Claude's bass line plays (it plays no clips of its own).
            if isBass, let derived = project.tracks.first(where: { $0.role == .bass })?.id {
                try? BackingEditor.update([section.id], in: &project) { backing in
                    if !(backing.restingTracks ?? []).contains(derived) { backing.restingTracks = (backing.restingTracks ?? []) + [derived] }
                }
            }
            placed.append(pattern.id)
        }
        return placed
    }

    /// Whether a part name a plan gives names `section` ("Chorus" names "Chorus 2"; "Verse 1" names "Verse 1").
    static func names(_ wanted: [String], _ section: String) -> Bool {
        let name = section.lowercased().trimmingCharacters(in: .whitespaces)
        return wanted.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .contains { name == $0 || name.hasPrefix($0 + " ") || $0.hasPrefix(name + " ") }
    }

    /// The track a written bass line plays on. The song's bass track derives its notes from the chords
    /// and plays no clips, so the line goes on a melody track named "Bass line" with the bass's own
    /// sound (the beat machine's 808 track when the song has one); the derived bass rests under it.
    static let lineTrackName = "Bass line"
    static func bassLineTrack(in project: inout Project, repairs: inout [String]) -> Int? {
        if project.tracks.contains(where: { $0.role == .bass && $0.locked == true }) {
            // A locked bass keeps playing: the musician chose it.
            repairs.append(NSLocalizedString("The track for Claude's line is locked, so it keeps what it plays.", comment: "AI repair"))
            return nil
        }
        if let existing = project.tracks.firstIndex(where: { $0.role == .melody && ($0.name == lineTrackName || $0.name == BeatMachine.bassTrackName) }) {
            return existing
        }
        guard let bass = project.tracks.first(where: { $0.role == .bass }), !bass.mute else { return nil }
        guard project.tracks.count < 8 else {
            repairs.append(NSLocalizedString("The song has no room for another track, so Claude's bass line was left out.", comment: "AI repair"))
            return nil
        }
        var line = bass
        line.id = UUID(); line.role = .melody; line.name = lineTrackName; line.clips = []
        line.locked = nil; line.solo = false
        project.tracks.append(line)
        return project.tracks.count - 1
    }
}

// MARK: - 67 · Claude's drum fills

/// A drum fill Claude writes for the end of a part: lanes of 16th steps over the last half bar (8
/// steps) or the last bar (16), in the beat notation (X accent, x hit, o ghost, 2–4 a roll, . rest).
/// It replaces the beat there, so the turns into a chorus or a bridge differ from song to song.
public struct FillPlan: Codable, Equatable, Sendable {
    /// The part whose end it plays.
    public var part: String
    /// "snare:....x.x.XxXx2222", "tomHigh:........x.x....." …
    public var lanes: [String]

    public init(part: String, lanes: [String]) { self.part = part; self.lanes = lanes }

    static let pads: [String: Int] = ["kick": 0, "snare": 1, "hat": 2, "openhat": 3, "clap": 4, "rim": 5, "tomlow": 6, "tommid": 7,
                                      "tomhigh": 8, "crash": 9, "ride": 10, "tambourine": 11, "cowbell": 12, "clave": 13, "shaker": 14, "perc": 15]

    static let schema = Schema.object([
        "part": Schema.string("A part name from sections"),
        "lanes": Schema.array(Schema.string("pad:steps with pad one of kick, snare, hat, openHat, clap, rim, tomLow, tomMid, tomHigh, crash, ride, tambourine, cowbell, clave, shaker, perc and 8 or 16 steps of X x o 2 3 4 ."))
    ], description: "A drum fill at the end of a part")

    /// The fill's hits in ticks from the start of its window, and the window's length; nil when
    /// nothing reads.
    func hits() -> (window: Int, hits: [DrumEvent])? {
        let step = ppq / 4
        var lanesRead: [(pad: Int, steps: [Character])] = []
        for lane in lanes.prefix(8) {
            let fields = lane.split(separator: ":", maxSplits: 1)
            guard fields.count == 2 else { continue }
            let key = fields[0].lowercased().filter { $0.isLetter }
            guard let pad = Self.pads[key] else { continue }
            let steps = Array(fields[1].filter { !$0.isWhitespace && $0 != "|" })
            guard steps.count == 8 || steps.count == 16 else { continue }
            lanesRead.append((pad, steps))
        }
        let window = (lanesRead.map(\.steps.count).max() ?? 0) * step
        var hits: [DrumEvent] = []
        for (pad, steps) in lanesRead {
            // A half-bar lane in a one-bar fill plays its last half: every lane ends with the part.
            let start = window - steps.count * step
            for (index, mark) in steps.enumerated() {
                let tick = start + index * step
                switch mark {
                case "X": hits.append(DrumEvent(tick: tick, pad: pad, velocity: 118))
                case "x": hits.append(DrumEvent(tick: tick, pad: pad, velocity: 96))
                case "o": hits.append(DrumEvent(tick: tick, pad: pad, velocity: 58))
                case "2", "3", "4":
                    let count = Int(String(mark)) ?? 2
                    for n in 0..<count { hits.append(DrumEvent(tick: tick + n * step / count, pad: pad, velocity: 72 + 10 * n)) }
                default: continue
                }
            }
        }
        guard window > 0, hits.count >= 3 else { return nil }
        return (window, hits.sorted { $0.tick < $1.tick })
    }

    /// Writes the fill over the end of its part's beat on the drums track (that part gets its own
    /// pattern); the part's ready-made transition fill gives way, its crash stays. False when the part
    /// has no programmed beat to end.
    @discardableResult
    static func apply(_ fill: FillPlan, to project: inout Project, sections allowed: Set<UUID>?) -> Bool {
        guard let (window, hits) = fill.hits(),
              let drums = project.tracks.firstIndex(where: { $0.role == .drums }), project.tracks[drums].locked != true else { return false }
        var played = false
        // Every part the name gives ("Verse" ends both verses).
        for index in project.sections.indices where allowed?.contains(project.sections[index].id) != false && HookPlan.names([fill.part], project.sections[index].name) {
            let section = project.sections[index]
            guard section.length >= window * 2, section.backing?.players?.fills?.amount != FillAmount.none,
                  !BackingEditor.hasHandMadeDrums(project, sectionID: section.id),
                  let clip = project.tracks[drums].clips.first(where: { $0.start == section.start && $0.length == section.length && $0.offset == 0 }),
                  let source = project.patterns.first(where: { $0.id == clip.patternID }), !source.drums.isEmpty else { continue }
            var pattern = BackingEditor.unrolled(source, to: section.length)
            let start = section.length - window
            // The fill takes over the window; a kick on its first step keeps the bar's downbeat feel
            // unless the fill plays its own there.
            let ownDownbeat = hits.contains { $0.tick == 0 && $0.pad == 0 }
            pattern.drums.removeAll { $0.tick >= start && !($0.tick == start && $0.pad == 0 && !ownDownbeat) }
            pattern.drums += hits.map { var hit = $0; hit.id = UUID(); hit.tick += start; return hit }
            pattern.drums.sort { $0.tick < $1.tick }
            BeatMachine.place(pattern, on: drums, section: section, in: &project)
            var transition = project.sections[index].transition ?? SectionTransition()
            // The ready-made fill, a drum stop and the swell's cymbal roll would cover the written one.
            transition.fill = nil
            if transition.stop == .drums || transition.stop == .all { transition.stop = nil }
            transition.swell = nil
            // A crash where the next part's drums come in.
            if index + 1 < project.sections.count {
                let next = project.sections[index + 1]
                let drumsNext = project.tracks[drums].clips.contains { clip in
                    clip.start <= next.start && clip.start + clip.length > next.start
                        && !(project.patterns.first { $0.id == clip.patternID }?.drums.isEmpty ?? true)
                }
                if drumsNext { transition.crash = true }
            }
            project.sections[index].transition = transition.stored
            played = true
        }
        return played
    }
}
