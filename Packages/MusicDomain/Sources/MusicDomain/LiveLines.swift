import Foundation

// MARK: - 67 · Claude's lines fit the part's chords

/// A line Claude writes note for note (`HookPlan`) is written once and repeats over its part, while
/// the part's chords move under it bar by bar; and now and then Claude writes a note that clashes
/// with the chord it lands on. `fit` keeps the line as written where it works and moves only what a
/// player would hear as a wrong note, each repetition against the chord sounding at that note:
/// - a note on a strong position (beat 1 or 3, or longer than a beat) that is neither a chord tone
///   nor a scale tone moves to the nearest chord tone (the bass prefers the one below);
/// - a short note between the beats that is a scale tone stays (a passing note); out of the scale it
///   moves to the nearest scale tone, unless it is a chromatic approach (a semitone into the next note);
/// - a bass line over a part whose chord changes starts each new chord on its root or fifth when the
///   written note is not a chord tone.
extension HookPlan {
    /// The line's notes fitted to the part. `notes` and `chords` count ticks from the part's start
    /// (`Arrangement.harmony`); `scale` is the song's pitch classes. Order, ticks, lengths and
    /// velocities stay; only pitches move, by at most a few semitones.
    static func fit(_ notes: [NoteEvent], chords: [ChordEvent], scale: Set<Int>, bass: Bool) -> [NoteEvent] {
        guard !notes.isEmpty else { return notes }
        var result = notes.sorted { $0.tick < $1.tick }
        let chords = chords.sorted { $0.tick < $1.tick }
        func chord(at tick: Int) -> Chord? {
            (chords.last { $0.tick <= tick && tick < $0.tick + max(1, $0.duration) } ?? chords.last { $0.tick <= tick })?.chord
        }
        // Where a new chord starts (a chord that differs from the one before); the bass's first note
        // there, within a beat of the change, gets the root or the fifth.
        var changeNotes = Set<Int>()
        if bass {
            var changes: [Int] = []
            var previous: Set<Int>?
            for event in chords {
                let tones = tones(of: event.chord)
                let key = tones.union([event.chord.bassPitchClass + 12])
                if key != previous { changes.append(event.tick) }
                previous = key
            }
            if changes.count > 1 {
                for (n, change) in changes.enumerated() {
                    let next = n + 1 < changes.count ? changes[n + 1] : Int.max
                    if let index = result.indices.first(where: { result[$0].tick >= change && result[$0].tick < min(next, change + ppq) }) {
                        changeNotes.insert(index)
                    }
                }
            }
        }
        // Backwards, so an approach note sees where the note it leads into ended up.
        for index in result.indices.reversed() {
            let note = result[index]
            let pc = ((note.pitch % 12) + 12) % 12
            let sounding = chord(at: note.tick)
            let chordTones = sounding.map(tones(of:)) ?? []
            let isChordTone = chordTones.contains(pc), isScaleTone = scale.contains(pc)
            let next = index + 1 < result.count ? result[index + 1] : nil
            let toward = next.map { $0.pitch - note.pitch } ?? 0
            var pitch = note.pitch
            if changeNotes.contains(index), let sounding, !isChordTone {
                let fifth = sounding.effectiveIntervals.first { (6...8).contains($0) } ?? 7
                pitch = nearest(note.pitch, in: [sounding.bassPitchClass, (sounding.root + fifth) % 12], preferDown: true, toward: 0)
            } else if isChordTone || isScaleTone {
                // As written: a chord tone, or a scale tone (on the beat or passing between).
            } else if strong(note) {
                pitch = nearest(note.pitch, in: chordTones.isEmpty ? scale : chordTones, preferDown: bass, toward: toward)
            } else if let next, abs(next.pitch - note.pitch) == 1, next.tick - (note.tick + note.duration) <= ppq / 4 {
                // A chromatic approach into the next note.
            } else {
                pitch = nearest(note.pitch, in: scale.union(chordTones), preferDown: bass, toward: toward)
            }
            result[index].pitch = min(127, max(0, pitch))
        }
        return result
    }

    /// The pitch classes a chord sounds (its slash bass included).
    static func tones(of chord: Chord) -> Set<Int> {
        let notes = chord.notes
        if !notes.isEmpty { return Set(notes.map { (($0 % 12) + 12) % 12 }) }
        return Set(chord.effectiveIntervals.map { ((chord.root + $0) % 12 + 12) % 12 })
    }

    /// Beat 1 or 3 of its bar, or a note longer than a beat.
    static func strong(_ note: NoteEvent) -> Bool {
        let position = note.tick % (2 * ppq)
        return position <= ppq / 16 || position >= 2 * ppq - ppq / 16 || note.duration > ppq
    }

    /// The closest pitch in `classes`. The bass takes the one below unless the one above is two or
    /// more semitones closer; a lead takes the closer one, a tie toward the next note (else down).
    static func nearest(_ pitch: Int, in classes: Set<Int>, preferDown: Bool, toward: Int) -> Int {
        guard !classes.isEmpty else { return pitch }
        func has(_ value: Int) -> Bool { classes.contains(((value % 12) + 12) % 12) }
        guard !has(pitch) else { return pitch }
        let down = (1...12).first { has(pitch - $0) } ?? 12
        let up = (1...12).first { has(pitch + $0) } ?? 12
        if preferDown { return down <= up + 1 ? pitch - down : pitch + up }
        if down != up { return down < up ? pitch - down : pitch + up }
        return toward > 0 ? pitch + up : pitch - down
    }
}

// MARK: - 67 · Claude's lines played like a musician

/// The melodic counterpart of `LiveGroove`. A line Claude wrote stood on the grid at two velocities;
/// a player leans on it: behind the beat in lofi, jazz and soul (a few ms up to about 25), tight in
/// rock and funk, on the grid in machine styles; louder toward the phrase's peak and softer at its
/// end, downbeats a little stronger; a calm style's lead joins its notes (legato) and a funk bass
/// clips its short notes. The same seed plays the same take, so playback and export agree. Notes
/// moved off the grid read as played by hand, so `PlaybackFeel` leaves them as they are.
public enum LiveLines {
    struct Feel: Sendable {
        /// ms behind the beat (negative pushes), and ± ms of a player's spread.
        let lay: Double, spread: Double
        /// Lead notes join; funk bass notes are clipped.
        let legato: Bool, staccatoBass: Bool
        /// Velocity steps from the phrase's start to its peak.
        let contour: Double
        /// The bar's downbeat stays where the kick is.
        let anchored: Bool
    }

    /// Per drummers' style (`LiveGroove.style`); nil is a machine style.
    static func feel(_ style: String?) -> Feel {
        switch style {
        case "hiphop": Feel(lay: 18, spread: 6, legato: true, staccatoBass: false, contour: 16, anchored: false)
        case "jazz": Feel(lay: 15, spread: 7, legato: true, staccatoBass: false, contour: 18, anchored: false)
        case "soul": Feel(lay: 12, spread: 6, legato: true, staccatoBass: false, contour: 16, anchored: false)
        case "reggae": Feel(lay: 12, spread: 5, legato: true, staccatoBass: false, contour: 12, anchored: false)
        case "country": Feel(lay: 4, spread: 5, legato: true, staccatoBass: false, contour: 12, anchored: true)
        case "pop": Feel(lay: 3, spread: 4, legato: true, staccatoBass: false, contour: 14, anchored: true)
        case "latin", "afrobeat": Feel(lay: 1, spread: 4, legato: false, staccatoBass: false, contour: 12, anchored: true)
        case "rock": Feel(lay: 0, spread: 3, legato: false, staccatoBass: false, contour: 12, anchored: true)
        case "punk": Feel(lay: -3, spread: 3, legato: false, staccatoBass: false, contour: 10, anchored: true)
        case "funk": Feel(lay: 0, spread: 3, legato: false, staccatoBass: true, contour: 12, anchored: true)
        default: Feel(lay: 0, spread: 0, legato: false, staccatoBass: false, contour: 8, anchored: true)
        }
    }

    /// Plays the line patterns `only` names (on bass or melody tracks that are not locked).
    public static func perform(_ project: inout Project, style: String?, seed: UInt64, only: Set<UUID>) {
        let feel = feel(style)
        let perMs = PlaybackFeel.ticks(perMillisecond: project.bpm)
        var bassPatterns = Set<UUID>(), leadPatterns = Set<UUID>()
        // 68: the GuitarSet comping (`GuitarPhrases`) already plays as its guitarist played it.
        for track in project.tracks where track.locked != true && track.role != .drums && track.role != .harmony && track.name != GuitarPhrases.trackName {
            for clip in track.clips where only.contains(clip.patternID) {
                if track.role == .bass || track.name == BeatMachine.bassTrackName || SongEditParser.isBassName(track.name) {
                    bassPatterns.insert(clip.patternID)
                } else { leadPatterns.insert(clip.patternID) }
            }
        }
        for index in project.patterns.indices {
            let id = project.patterns[index].id
            let bass = bassPatterns.contains(id)
            guard bass || leadPatterns.contains(id), let notes = project.patterns[index].notes, !notes.isEmpty else { continue }
            let dice = FeelDice(base: seed ^ (UInt64(index) &* 0x9e37_79b9_7f4a_7c15) ^ (bass ? 0xb455 : 0x1ead))
            project.patterns[index].notes = play(notes, length: project.patterns[index].length, bass: bass, feel: feel, perMs: perMs, dice: dice)
        }
    }

    static func play(_ written: [NoteEvent], length: Int, bass: Bool, feel: Feel, perMs: Double, dice: FeelDice) -> [NoteEvent] {
        var notes = written.sorted { $0.tick < $1.tick }
        // Phrases: a rest of three quarters of a beat or more, or every two bars, starts a new one.
        var phrases: [Range<Int>] = []
        var start = 0
        for n in notes.indices.dropFirst() {
            let gap = notes[n].tick - (notes[n - 1].tick + notes[n - 1].duration)
            if gap >= ppq * 3 / 4 || notes[n].tick / (2 * barTicks) != notes[start].tick / (2 * barTicks) {
                phrases.append(start..<n); start = n
            }
        }
        phrases.append(start..<notes.count)
        // Velocity: up toward the phrase's highest note, down to its end; downbeats a bit stronger.
        for phrase in phrases {
            let peak = phrase.max { notes[$0].pitch < notes[$1].pitch || (notes[$0].pitch == notes[$1].pitch && $0 > $1) } ?? phrase.lowerBound
            for n in phrase {
                var shape = 0.0
                if phrase.count > 1 {
                    if n <= peak {
                        shape = peak == phrase.lowerBound ? 0.5 : -0.5 + Double(n - phrase.lowerBound) / Double(peak - phrase.lowerBound)
                    } else {
                        shape = 0.5 - 1.1 * Double(n - peak) / Double(phrase.upperBound - 1 - peak)
                    }
                }
                let downbeat = notes[n].tick % barTicks == 0 ? 5.0 : notes[n].tick % ppq == 0 ? 1.0 : -1.0
                let wobble = dice.signed(tick: notes[n].tick, pitch: notes[n].pitch, salt: 1) * (feel.spread > 0 ? 3 : 1)
                let velocity = Double(notes[n].velocity) + shape * feel.contour + downbeat + wobble
                notes[n].velocity = max(1, min(127, Int(velocity.rounded())))
            }
        }
        // Time: the style's lean (the bass sits nearer the kick) and a player's spread.
        if feel.lay != 0 || feel.spread != 0 {
            let lean = bass ? feel.lay * 0.6 : feel.lay
            for n in notes.indices {
                if feel.anchored && notes[n].tick % barTicks == 0 { continue }
                let ms = max(-25, min(25, lean + dice.signed(tick: notes[n].tick, pitch: notes[n].pitch, salt: 2) * feel.spread))
                let moved = notes[n].tick + Int((ms * perMs).rounded())
                notes[n].tick = max(0, min(length - 1, moved))
            }
            notes.sort { $0.tick < $1.tick }
        }
        // Length: a calm lead joins its notes; a funk bass clips its short ones.
        let overlap = max(1, Int((12 * perMs).rounded()))
        for n in notes.indices {
            let next = n + 1 < notes.count ? notes[n + 1] : nil
            if !bass && feel.legato, let next, next.tick > notes[n].tick {
                let gap = next.tick - (notes[n].tick + notes[n].duration)
                if gap <= ppq / 2 {
                    let end = next.pitch == notes[n].pitch ? next.tick - 1 : next.tick + overlap
                    notes[n].duration = max(notes[n].duration, end - notes[n].tick)
                }
            } else if bass && feel.staccatoBass, next != nil, notes[n].duration <= ppq {
                notes[n].duration = max(ppq / 8, Int((Double(notes[n].duration) * 0.7).rounded()))
            }
            notes[n].duration = max(1, min(notes[n].duration, length - notes[n].tick))
        }
        return notes
    }
}
