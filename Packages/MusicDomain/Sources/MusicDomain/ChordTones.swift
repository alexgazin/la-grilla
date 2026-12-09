import Foundation

/// F9: the chord sounding at a point of the song and the pitch classes to light up,
/// so a melody can be sketched over it (keyboard dots, piano-roll row tints).
public enum ChordTones {
    /// One chord of the harmony track on the song timeline, in absolute ticks.
    public struct Span: Equatable, Sendable {
        public let range: Range<Int>
        public let chord: Chord
        /// I22: semitones the section where the chord starts is moved from the song key.
        public let transpose: Int
        public init(range: Range<Int>, chord: Chord, transpose: Int = 0) {
            self.range = range; self.chord = chord; self.transpose = transpose
        }
    }

    /// Pitch classes to highlight: the root, and every chord tone (the root included).
    public struct Highlight: Equatable, Hashable, Sendable {
        public let root: Int
        public let tones: Set<Int>
        public init(root: Int, tones: Set<Int>) {
            self.root = pc(root); self.tones = Set(tones.map(pc)).union([pc(root)])
        }
        public func isRoot(_ pitch: Int) -> Bool { pc(pitch) == root }
        public func contains(_ pitch: Int) -> Bool { tones.contains(pc(pitch)) }
    }

    static func pc(_ value: Int) -> Int { (value % 12 + 12) % 12 }

    /// The chord's root pitch class and the pitch classes of its own notes (voicing and
    /// slash bass included). The root always counts as a chord tone, even when a voicing leaves it out.
    public static func pitchClasses(_ chord: Chord) -> (root: Int, tones: Set<Int>) {
        let root = pc(chord.root)
        let notes = chord.notes
        var tones = Set((notes.isEmpty ? chord.effectiveIntervals.map { root + $0 } : notes).map(pc))
        tones.insert(root)
        return (root, tones)
    }

    /// The pitch classes of `chord`, moved by `transpose` semitones (the section's key shift).
    public static func highlight(_ chord: Chord, transpose: Int = 0) -> Highlight {
        let classes = pitchClasses(chord)
        return Highlight(root: classes.root + transpose, tones: Set(classes.tones.map { $0 + transpose }))
    }

    /// The pitch classes of the song key's scale (major, or natural minor).
    public static func scale(keyRoot: Int, minor: Bool) -> Set<Int> {
        Set((minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]).map { pc($0 + keyRoot) })
    }

    /// Every chord of the harmony track that sounds, in song order: repeats and clip
    /// offsets are materialized and muted clips are left out, as in playback.
    public static func timeline(_ project: Project) -> [Span] {
        guard let track = project.tracks.first(where: { $0.role == .harmony }) else { return [] }
        var spans: [Span] = []
        for clip in track.clips where clip.muted != true && clip.length > 0 {
            guard let pattern = project.patterns.first(where: { $0.id == clip.patternID }), pattern.length > 0 else { continue }
            for cycle in stride(from: -clip.offset, to: clip.length, by: pattern.length) {
                for event in pattern.chords {
                    let start = max(0, cycle + event.tick), end = min(clip.length, cycle + event.tick + event.duration)
                    guard end > start else { continue }
                    let at = clip.start + start
                    spans.append(Span(range: at..<(clip.start + end), chord: event.chord, transpose: transpose(at: at, in: project)))
                }
            }
        }
        return spans.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// The chord sounding at `tick` (the latest one to start when chords overlap).
    public static func span(at tick: Int, in timeline: [Span]) -> Span? {
        timeline.last { $0.range.contains(tick) }
    }

    /// The chord of the harmony track sounding at the absolute song `tick`, as written.
    public static func chord(at tick: Int, in project: Project) -> Chord? {
        span(at: tick, in: timeline(project))?.chord
    }

    /// The chords under `range` (absolute ticks), with ticks relative to `range.lowerBound`
    /// and clipped to it: the piano roll draws them over a clip's pattern.
    public static func spans(in range: Range<Int>, of timeline: [Span]) -> [Span] {
        timeline.compactMap { span in
            let start = max(span.range.lowerBound, range.lowerBound), end = min(span.range.upperBound, range.upperBound)
            guard end > start else { return nil }
            return Span(range: (start - range.lowerBound)..<(end - range.lowerBound), chord: span.chord, transpose: span.transpose)
        }
    }

    /// The chord's tones from the root upward, each pitch class once, spelled by its
    /// interval in the chord ("D F A" for Dm, "E G♯ B" for E).
    public static func toneNames(_ chord: Chord, keyRoot: Int, minor: Bool, spelling: PitchSpelling = .automatic) -> [String] {
        let classes = pitchClasses(chord)
        let ordered = classes.tones.sorted { pc($0 - classes.root) < pc($1 - classes.root) }
        let notes = chord.notes
        return ordered.map { pitchClass in
            if let pitch = notes.first(where: { pc($0) == pitchClass }) {
                return withoutOctave(MusicalNotation.chordNoteName(pitch, chord: chord, keyRoot: keyRoot, minor: minor, spelling: spelling))
            }
            if pitchClass == classes.root, spelling != .solfege {
                return MusicalNotation.rootName(chord, keyRoot: keyRoot, minor: minor, spelling: spelling)
            }
            return MusicalNotation.pitchClassName(pitchClass, keyRoot: keyRoot, minor: minor, spelling: spelling)
        }
    }

    /// "Dm (D F A)": the chord symbol and its tones, for the piano roll's "Now" label.
    public static func summary(_ chord: Chord, keyRoot: Int, minor: Bool, spelling: PitchSpelling = .automatic) -> String {
        let symbol = MusicalNotation.chordSymbol(chord, keyRoot: keyRoot, minor: minor, spelling: spelling)
        return symbol + " (" + toneNames(chord, keyRoot: keyRoot, minor: minor, spelling: spelling).joined(separator: " ") + ")"
    }

    private static func transpose(at tick: Int, in project: Project) -> Int {
        project.sections.first { $0.start <= tick && tick < $0.start + $0.length }?.transpose ?? 0
    }

    private static func withoutOctave(_ name: String) -> String {
        var result = name
        while let last = result.last, last.isNumber || last == "-" { result.removeLast() }
        return result.isEmpty ? name : result
    }
}
