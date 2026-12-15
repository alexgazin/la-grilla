import Foundation

// MARK: - 73 · A distorted guitar plays like one (the musician's feedback on rock songs)
//
// "Guitar with distortion is hard to recognise: the tone and the overdrive come out vague." Full three- and
// four-note chords through a heavily distorted guitar turn to mud, and a clean-guitar comping (GuitarSet) played on
// an overdrive sound is not what a rock guitarist does. A distorted rhythm guitar plays power chords (root, fifth
// and octave, low on the neck), palm-muted chugs between open hits, and lets the chord ring where the part opens up.
//
// Like `GuitarPhrases` it writes its notes on the "Rhythm guitar" track (a copy of the chord track's sound) and
// rests the chord track in those parts, so the chords as written, the derived bass and every editor keep working.
// Deterministic: the same song and seed play the same riff.
public enum DistortedGuitar {
    /// The catalog ids that play a distorted guitar.
    public static let sounds: Set<String> = ["electric-overdrive"]

    /// True when the chord track of the song plays a distorted guitar this player can write for.
    public static func plays(_ project: Project) -> Bool {
        guard let harmony = project.tracks.first(where: { $0.role == .harmony }) else { return false }
        return harmony.studioSound.map { sounds.contains($0) } ?? false
    }

    /// A riff pattern: a hit's sixteenth in the bar, its length in sixteenths, and whether it rings (open) or is palm-muted.
    struct Hit: Equatable { var slot: Int; var length: Double; var open: Bool }

    enum Riff: Equatable {
        /// Palm-muted eighths with an open hit on beats 1 and 3.
        case chug
        /// Open power chords on the beats and the pushes before them (a chorus).
        case drive
        /// One chord ringing per half bar (an intro, a calm part, an outro).
        case sustain
        /// A half-bar of chugs and a half-bar of rings (the lift before a chorus).
        case lift

        var hits: [Hit] {
            switch self {
            case .chug:
                [Hit(slot: 0, length: 2, open: true), Hit(slot: 2, length: 1, open: false), Hit(slot: 4, length: 1, open: false),
                 Hit(slot: 6, length: 1, open: false), Hit(slot: 8, length: 2, open: true), Hit(slot: 10, length: 1, open: false),
                 Hit(slot: 12, length: 1, open: false), Hit(slot: 14, length: 1, open: false)]
            case .drive:
                [Hit(slot: 0, length: 3.6, open: true), Hit(slot: 4, length: 3.6, open: true), Hit(slot: 8, length: 1.8, open: true),
                 Hit(slot: 10, length: 1.8, open: true), Hit(slot: 12, length: 3.6, open: true)]
            case .sustain:
                [Hit(slot: 0, length: 7.6, open: true), Hit(slot: 8, length: 7.6, open: true)]
            case .lift:
                [Hit(slot: 0, length: 2, open: true), Hit(slot: 2, length: 1, open: false), Hit(slot: 4, length: 1, open: false),
                 Hit(slot: 6, length: 1, open: false), Hit(slot: 8, length: 1.8, open: true), Hit(slot: 10, length: 1.8, open: true),
                 Hit(slot: 12, length: 3.6, open: true)]
            }
        }
    }

    /// The riff a part plays: its energy and what kind of part it is decide.
    static func riff(kind: StyleHarmony.PartKind, energy: SectionEnergy) -> Riff {
        switch (kind, energy) {
        case (_, .calm), (.intro, _), (.outro, _): .sustain
        case (.prechorus, _): .lift
        case (.chorus, _), (_, .dense): .drive
        default: .chug
        }
    }

    /// The riff in ticks for one chord of a part: the notes the guitar plays inside [start, end).
    /// The chord's first note is always an open hit, so a chord that changes mid-bar rings in at once.
    static func notes(for chord: Chord, from start: Int, to end: Int, riff: Riff) -> [NoteEvent] {
        let step = barTicks / 16
        // The root low on the neck: E2 (40) up to D#3 (51).
        let root = 40 + ((chord.root - 40) % 12 + 12) % 12
        let pitches = Chord.powerChord.map { root + $0 }
        var hits: [(tick: Int, length: Double, open: Bool)] = []
        let firstBar = start / barTicks, lastBar = (end - 1) / barTicks
        for barIndex in firstBar...max(firstBar, lastBar) {
            for hit in riff.hits {
                let tick = barIndex * barTicks + hit.slot * step
                if tick >= start && tick < end { hits.append((tick, hit.length, hit.open)) }
            }
        }
        if hits.first.map({ $0.tick > start }) ?? true { hits.insert((start, 3, true), at: 0) } else if let first = hits.first, !first.open { hits[0].open = true }
        var result: [NoteEvent] = []
        for (index, hit) in hits.enumerated() {
            let next = index + 1 < hits.count ? hits[index + 1].tick : end
            let wanted = Int((hit.length * Double(step)).rounded())
            // A ringing chord lets go a hair before the next hit; a muted one is short and dry.
            let length = max(1, min(wanted, next - hit.tick - (hit.open ? step / 8 : 0), end - hit.tick))
            let accent = hit.tick % barTicks == 0
            let velocity = hit.open ? (accent ? 108 : 100) : 82
            // A muted chug plays the root and the fifth only: the octave rings only when the chord opens.
            let chosen = hit.open ? pitches : Array(pitches.prefix(2))
            for pitch in chosen { result.append(NoteEvent(tick: hit.tick, duration: length, pitch: pitch, velocity: velocity)) }
        }
        return result
    }

    /// Writes the riffs for the parts `only` names (every part when nil) whose chord track plays a distorted guitar.
    /// Locked tracks and the parts where the chords rest are left alone. Returns the parts it wrote.
    @discardableResult
    public static func perform(_ project: inout Project, seed: UInt64 = 0, only: Set<UUID>? = nil) -> [UUID] {
        guard plays(project), let harmony = project.tracks.firstIndex(where: { $0.role == .harmony }),
              project.tracks[harmony].locked != true, project.tracks[harmony].instrumentPlugin == nil else { return [] }
        let harmonyID = project.tracks[harmony].id
        let sections = project.sections.filter { section in
            only?.contains(section.id) != false && !(section.backing?.restingTracks ?? []).contains(harmonyID)
        }
        guard !sections.isEmpty else { return [] }
        var target = project.tracks.firstIndex { $0.role == .melody && $0.name == GuitarPhrases.trackName }
        if let index = target, project.tracks[index].locked == true { return [] }
        if target == nil {
            guard project.tracks.count < 8 else { return [] }
            var line = project.tracks[harmony]
            line.id = UUID(); line.role = .melody; line.name = GuitarPhrases.trackName; line.clips = []
            line.locked = nil; line.solo = false; line.mutedPads = nil; line.studioKitOwnPads = nil; line.guideVoice = nil
            line.pluginFreeze = nil; line.instrumentPlugin = nil; line.glide = nil
            project.tracks.append(line)
            target = project.tracks.count - 1
        }
        guard let track = target else { return [] }
        project.removeUnusedPatterns()
        var written: [UUID] = []
        for section in sections {
            guard project.patterns.count < 128 else { break }
            let chords = Arrangement.harmony(project, section: section).filter { $0.duration > 0 }
            guard !chords.isEmpty else { continue }
            let kind = StyleHarmony.kind(of: section.name)
            let riff = Self.riff(kind: kind, energy: section.backing?.resolvedEnergy ?? .normal)
            var events: [NoteEvent] = []
            for event in chords {
                events += notes(for: event.chord, from: event.tick, to: min(section.length, event.tick + event.duration), riff: riff)
            }
            guard !events.isEmpty else { continue }
            BeatMachine.place(Pattern(length: section.length, notes: events), on: track, section: section, in: &project)
            try? BackingEditor.update([section.id], in: &project) { backing in
                if !(backing.restingTracks ?? []).contains(harmonyID) { backing.restingTracks = (backing.restingTracks ?? []) + [harmonyID] }
            }
            written.append(section.id)
        }
        if written.isEmpty, project.tracks[track].clips.isEmpty { project.tracks.remove(at: track) }
        project.removeUnusedPatterns()
        return written
    }
}
