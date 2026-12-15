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

    /// One hit of a riff in ticks: its start, its length, whether it rings and its velocity.
    struct Played: Equatable { var tick: Int; var length: Int; var open: Bool; var velocity: Int }

    /// The hits of a riff over one chord of a part, inside [start, end). The chord's first hit is always open, so a
    /// chord that changes mid-bar rings in at once.
    static func hits(from start: Int, to end: Int, riff: Riff) -> [Played] {
        let step = barTicks / 16
        var hits: [(tick: Int, length: Double, open: Bool)] = []
        let firstBar = start / barTicks, lastBar = (end - 1) / barTicks
        for barIndex in firstBar...max(firstBar, lastBar) {
            for hit in riff.hits {
                let tick = barIndex * barTicks + hit.slot * step
                if tick >= start && tick < end { hits.append((tick, hit.length, hit.open)) }
            }
        }
        if hits.first.map({ $0.tick > start }) ?? true { hits.insert((start, 3, true), at: 0) } else if let first = hits.first, !first.open { hits[0].open = true }
        var result: [Played] = []
        for (index, hit) in hits.enumerated() {
            let next = index + 1 < hits.count ? hits[index + 1].tick : end
            let wanted = Int((hit.length * Double(step)).rounded())
            // A ringing chord lets go a hair before the next hit; a muted one is short and dry.
            let length = max(1, min(wanted, next - hit.tick - (hit.open ? step / 8 : 0), end - hit.tick))
            let accent = hit.tick % barTicks == 0
            result.append(Played(tick: hit.tick, length: length, open: hit.open, velocity: hit.open ? (accent ? 108 : 100) : 82))
        }
        return result
    }

    /// The riff in ticks for one chord of a part: the notes the guitar plays inside [start, end), as three-note power
    /// chords (root, fifth, octave) on a guitar that plays one string at a time.
    static func notes(for chord: Chord, from start: Int, to end: Int, riff: Riff) -> [NoteEvent] {
        // The root low on the neck: E2 (40) up to D#3 (51).
        let root = 40 + ((chord.root - 40) % 12 + 12) % 12
        let pitches = Chord.powerChord.map { root + $0 }
        var result: [NoteEvent] = []
        for hit in hits(from: start, to: end, riff: riff) {
            // A muted chug plays the root and the fifth only: the octave rings only when the chord opens.
            let chosen = hit.open ? pitches : Array(pitches.prefix(2))
            for pitch in chosen { result.append(NoteEvent(tick: hit.tick, duration: hit.length, pitch: pitch, velocity: hit.velocity)) }
        }
        return result
    }

    /// The riff for the power-chord samples (`electric-power-open`, `electric-power-palm`): each recording is the whole
    /// power chord, so a hit is the root alone, low on the neck (E1 up to D#2, where the recordings are), and the open and
    /// the muted hits go to different instruments.
    static func sampledNotes(for chord: Chord, from start: Int, to end: Int, riff: Riff) -> (open: [NoteEvent], muted: [NoteEvent]) {
        let root = 28 + ((chord.root - 28) % 12 + 12) % 12
        var open: [NoteEvent] = [], muted: [NoteEvent] = []
        for hit in hits(from: start, to: end, riff: riff) {
            let note = NoteEvent(tick: hit.tick, duration: hit.length, pitch: root, velocity: hit.velocity)
            if hit.open { open.append(note) } else { muted.append(note) }
        }
        return (open, muted)
    }

    /// The recordings of power chords (Carbonthief, CC0): one note plays the whole chord.
    public static let powerOpen = "electric-power-open", powerPalm = "electric-power-palm"

    /// True when the pack of the power-chord recordings is installed, so the riff can play them.
    public static func sampledPowerChords(installed packs: Set<String>) -> Bool {
        guard let open = InstrumentCatalog.entry(powerOpen)?.full?.packID, let palm = InstrumentCatalog.entry(powerPalm)?.full?.packID else { return false }
        return packs.contains(open) && packs.contains(palm)
    }

    /// The name of the track the muted hits play on when the recordings are used.
    public static let palmTrackName = GuitarPhrases.trackName + " · palm"

    /// A track of its own for the riff, in the sound of the chord track (or the sound given), reusing the one an earlier
    /// pass added. Nil when the track limit is reached or the track is locked.
    private static func riffTrack(_ project: inout Project, name: String, like harmony: Int, sound: String? = nil) -> Int? {
        var target = project.tracks.firstIndex { $0.role == .melody && $0.name == name }
        if let index = target, project.tracks[index].locked == true { return nil }
        if target == nil {
            guard project.tracks.count < 8 else { return nil }
            var line = project.tracks[harmony]
            line.id = UUID(); line.role = .melody; line.name = name; line.clips = []
            line.locked = nil; line.solo = false; line.mutedPads = nil; line.studioKitOwnPads = nil; line.guideVoice = nil
            line.pluginFreeze = nil; line.instrumentPlugin = nil; line.glide = nil
            if let sound { line.studioSound = sound; line.synth = nil }
            project.tracks.append(line)
            target = project.tracks.count - 1
        }
        return target
    }

    /// Writes the riffs for the parts `only` names (every part when nil) whose chord track plays a distorted guitar.
    /// Locked tracks and the parts where the chords rest are left alone. Returns the parts it wrote.
    /// `sampled`: the power-chord recordings play it (one note per hit, open and muted hits on two tracks); otherwise
    /// the overdriven guitar plays three-note power chords on one track.
    @discardableResult
    public static func perform(_ project: inout Project, seed: UInt64 = 0, only: Set<UUID>? = nil, sampled: Bool = false) -> [UUID] {
        guard plays(project), let harmony = project.tracks.firstIndex(where: { $0.role == .harmony }),
              project.tracks[harmony].locked != true, project.tracks[harmony].instrumentPlugin == nil else { return [] }
        let harmonyID = project.tracks[harmony].id
        let sections = project.sections.filter { section in
            only?.contains(section.id) != false && !(section.backing?.restingTracks ?? []).contains(harmonyID)
        }
        guard !sections.isEmpty else { return [] }
        let sampled = sampled && InstrumentCatalog.entry(powerOpen) != nil && InstrumentCatalog.entry(powerPalm) != nil
        let before = project.tracks.count
        guard let track = riffTrack(&project, name: GuitarPhrases.trackName, like: harmony, sound: sampled ? powerOpen : nil) else { return [] }
        var palm: Int?
        if sampled {
            palm = riffTrack(&project, name: palmTrackName, like: harmony, sound: powerPalm)
            if palm == nil { project.tracks.removeLast(project.tracks.count - before); return [] }   // no room for both: leave the song as it is
        }
        project.removeUnusedPatterns()
        var written: [UUID] = []
        for section in sections {
            guard project.patterns.count < 126 else { break }
            let chords = Arrangement.harmony(project, section: section).filter { $0.duration > 0 }
            guard !chords.isEmpty else { continue }
            let kind = StyleHarmony.kind(of: section.name)
            let riff = Self.riff(kind: kind, energy: section.backing?.resolvedEnergy ?? .normal)
            var events: [NoteEvent] = [], mutedEvents: [NoteEvent] = []
            for event in chords {
                let end = min(section.length, event.tick + event.duration)
                if sampled {
                    let split = sampledNotes(for: event.chord, from: event.tick, to: end, riff: riff)
                    events += split.open; mutedEvents += split.muted
                } else {
                    events += notes(for: event.chord, from: event.tick, to: end, riff: riff)
                }
            }
            guard !events.isEmpty || !mutedEvents.isEmpty else { continue }
            if !events.isEmpty { BeatMachine.place(Pattern(length: section.length, notes: events), on: track, section: section, in: &project) }
            if let palm, !mutedEvents.isEmpty { BeatMachine.place(Pattern(length: section.length, notes: mutedEvents), on: palm, section: section, in: &project) }
            try? BackingEditor.update([section.id], in: &project) { backing in
                if !(backing.restingTracks ?? []).contains(harmonyID) { backing.restingTracks = (backing.restingTracks ?? []) + [harmonyID] }
            }
            written.append(section.id)
        }
        // A track that got no clip at all is taken out again (the last one first, so the indices stay right).
        for index in [palm, track].compactMap({ $0 }).sorted(by: >) where project.tracks.indices.contains(index) && project.tracks[index].clips.isEmpty {
            project.tracks.remove(at: index)
        }
        project.removeUnusedPatterns()
        return written
    }
}
