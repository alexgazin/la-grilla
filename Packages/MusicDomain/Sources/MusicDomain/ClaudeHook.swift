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
        let length = max(1, min(2, bars)) * barTicks
        // Tokens as written: "A2:0:0.5"; a note without a length ("G4:0", seen in answers) lasts to the
        // next start, at most a beat; rests ("r:3.5") only mark time.
        var read: [(pitch: Int?, tick: Int, beats: Double?)] = []
        for token in notes.split(whereSeparator: { $0 == " " || $0 == "," }).prefix(64) {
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
        guard hook.track != "none", let events = hook.events() else { return false }
        let role: TrackRole = hook.track == "bass" ? .bass : .melody
        guard let track = project.tracks.firstIndex(where: { $0.role == role }) else {
            repairs.append(NSLocalizedString("The song's riff had no track to play on and was left out.", comment: "AI repair"))
            return false
        }
        // Into the track's register, by octaves.
        let range = role == .bass ? 28...55 : 55...86
        let middle = events.map(\.pitch).sorted()[events.count / 2]
        var shift = 0
        while middle + shift < range.lowerBound { shift += 12 }
        while middle + shift > range.upperBound { shift -= 12 }
        let span = max(1, min(2, hook.bars)) * barTicks
        let wanted = hook.parts.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var played = false
        for section in project.sections where allowed?.contains(section.id) != false {
            let name = section.name.lowercased()
            guard wanted.contains(where: { name == $0 || name.hasPrefix($0 + " ") || $0.hasPrefix(name + " ") }) else { continue }
            var notes: [NoteEvent] = []
            for offset in stride(from: 0, to: section.length, by: span) {
                for event in events where offset + event.tick < section.length {
                    var note = NoteEvent(tick: offset + event.tick, duration: min(event.duration, section.length - offset - event.tick),
                                         pitch: min(127, max(0, event.pitch + shift)), velocity: event.velocity)
                    note.duration = max(1, note.duration)
                    notes.append(note)
                }
            }
            let pattern = Pattern(length: section.length, notes: notes)
            project.patterns.append(pattern)
            var clips = project.tracks[track].clips.filter { $0.start + $0.length <= section.start || $0.start >= section.start + section.length }
            clips.append(Clip(patternID: pattern.id, start: section.start, length: section.length))
            project.tracks[track].clips = clips.sorted { $0.start < $1.start }
            played = true
        }
        return played
    }
}
