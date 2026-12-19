import Foundation

/// 57 · The notes a song keeps to: a scale (pitch classes above the song's key) and, for a
/// handpan, the instrument's layout (the ding and the tone field). The root is always the
/// song's `keyRoot`, so transposing the song moves the scale with it.
public struct PitchSet: Codable, Equatable, Hashable, Sendable {
    /// A catalog id ("kurd", "pygmy"…) or "custom".
    public var kind: String
    /// Semitones above the key root, sorted, unique, starting at 0 (5–8 notes).
    public var intervals: [Int]
    /// Handpan layout: semitones from the ding, ascending from 0 (5–18 notes). Nil for a plain scale.
    public var layout: [Int]?
    /// Octave of the ding (MIDI octave: 3 = the octave of middle C's lower neighbour… D3 = 50).
    public var dingOctave: Int?
    /// 76 · A player's own pan: its name ("My D Kurd"). Nil for catalog scales and in older files.
    public var name: String?
    /// 76 · Underside notes of a pan, in semitones from the ding (any sign). They are not part of the
    /// song's scale. Nil when the pan has none and in older files.
    public var under: [Int]?

    public init(kind: String, intervals: [Int], layout: [Int]? = nil, dingOctave: Int? = nil, name: String? = nil, under: [Int]? = nil) {
        self.kind = kind; self.intervals = intervals; self.layout = layout; self.dingOctave = dingOctave; self.name = name; self.under = under
    }

    public func validate() throws {
        guard !kind.isEmpty, kind.count <= 40, (5...8).contains(intervals.count), intervals.first == 0,
              intervals == Array(Set(intervals)).sorted(), intervals.allSatisfy({ (0...11).contains($0) }) else { throw MusicError.invalidProject }
        if let layout {
            guard let octave = dingOctave, (2...4).contains(octave), (5...18).contains(layout.count), layout.first == 0,
                  zip(layout, layout.dropFirst()).allSatisfy({ $0 < $1 }), (layout.last ?? 0) <= 36,
                  layout.allSatisfy({ intervals.contains($0 % 12) }) else { throw MusicError.invalidProject }
        } else if dingOctave != nil { throw MusicError.invalidProject }
        if let name, name.count > 40 { throw MusicError.invalidProject }
        if let under {
            guard layout != nil, !under.isEmpty, under.count <= 8, Set(under).count == under.count, under.allSatisfy({ (-24...24).contains($0) }) else { throw MusicError.invalidProject }
        }
    }

    /// True when the scale has a minor third and no major third.
    public var isMinor: Bool { intervals.contains(3) && !intervals.contains(4) }
}

/// One entry in the scale picker.
public struct ScaleKind: Identifiable, Equatable, Sendable {
    public let id: String
    /// English name without the root; the app localizes it.
    public let name: String
    public let intervals: [Int]
    public let layout: [Int]?
    /// Usual root and ding octave for a handpan of this kind (D3 for most).
    public let usualRoot: Int
    public let dingOctave: Int?
    public var isHandpan: Bool { layout != nil }

    public func pitchSet() -> PitchSet { PitchSet(kind: id, intervals: intervals, layout: layout, dingOctave: dingOctave) }
}

public enum ScaleCatalog {
    /// Handpan tunings (common 8–10 note layouts; makers vary, so the layout is data) and plain scales.
    public static let all: [ScaleKind] = [
        ScaleKind(id: "kurd", name: "Kurd", intervals: [0, 2, 3, 5, 7, 8, 10], layout: [0, 7, 8, 10, 12, 14, 15, 17, 19], usualRoot: 2, dingOctave: 3),
        ScaleKind(id: "celtic", name: "Celtic minor", intervals: [0, 2, 3, 5, 7, 10], layout: [0, 7, 10, 12, 14, 15, 17, 19, 22], usualRoot: 2, dingOctave: 3),
        ScaleKind(id: "amara", name: "Amara", intervals: [0, 2, 3, 5, 7, 10], layout: [0, 7, 10, 12, 14, 15, 17, 19, 22, 24], usualRoot: 2, dingOctave: 3),
        ScaleKind(id: "pygmy", name: "Pygmy", intervals: [0, 2, 3, 7, 10], layout: [0, 7, 10, 12, 14, 15, 19, 22, 24], usualRoot: 2, dingOctave: 3),
        ScaleKind(id: "integral", name: "Integral", intervals: [0, 2, 3, 7, 8, 10], layout: [0, 7, 8, 10, 12, 14, 15, 19], usualRoot: 2, dingOctave: 3),
        ScaleKind(id: "hijaz", name: "Hijaz", intervals: [0, 2, 3, 5, 7, 8, 11], layout: [0, 7, 8, 11, 12, 14, 15, 17, 19], usualRoot: 2, dingOctave: 3),
        ScaleKind(id: "equinox", name: "Equinox", intervals: [0, 2, 3, 7, 8, 10], layout: [0, 3, 7, 8, 10, 12, 14, 15, 19], usualRoot: 5, dingOctave: 3),
        ScaleKind(id: "aegean", name: "Aegean", intervals: [0, 4, 6, 7, 11], layout: [0, 4, 7, 11, 12, 16, 18, 19, 23], usualRoot: 0, dingOctave: 3),
        ScaleKind(id: "mixolydian", name: "Mixolydian (handpan)", intervals: [0, 2, 4, 5, 7, 9, 10], layout: [0, 7, 9, 10, 12, 14, 16, 17, 19], usualRoot: 2, dingOctave: 3),
        ScaleKind(id: "major", name: "Major", intervals: [0, 2, 4, 5, 7, 9, 11], layout: nil, usualRoot: 0, dingOctave: nil),
        ScaleKind(id: "minor", name: "Natural minor", intervals: [0, 2, 3, 5, 7, 8, 10], layout: nil, usualRoot: 9, dingOctave: nil),
        ScaleKind(id: "harmonic-minor", name: "Harmonic minor", intervals: [0, 2, 3, 5, 7, 8, 11], layout: nil, usualRoot: 9, dingOctave: nil),
        ScaleKind(id: "dorian", name: "Dorian", intervals: [0, 2, 3, 5, 7, 9, 10], layout: nil, usualRoot: 2, dingOctave: nil),
        ScaleKind(id: "phrygian", name: "Phrygian", intervals: [0, 1, 3, 5, 7, 8, 10], layout: nil, usualRoot: 4, dingOctave: nil),
        ScaleKind(id: "major-pentatonic", name: "Major pentatonic", intervals: [0, 2, 4, 7, 9], layout: nil, usualRoot: 0, dingOctave: nil),
        ScaleKind(id: "minor-pentatonic", name: "Minor pentatonic", intervals: [0, 3, 5, 7, 10], layout: nil, usualRoot: 9, dingOctave: nil),
    ]
    public static var handpans: [ScaleKind] { all.filter(\.isHandpan) }
    public static func kind(_ id: String) -> ScaleKind? { all.first { $0.id == id } }
}

extension Project {
    /// Semitones above the key root the song keeps to (the scale, else major or natural minor).
    public var scaleIntervals: [Int] { scale?.intervals ?? (minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]) }
    /// Pitch classes of the song's notes.
    public var pitchClasses: Set<Int> { Set(scaleIntervals.map { ($0 + keyRoot) % 12 }) }
    /// The handpan's notes as MIDI pitches (ding first), when the song has a layout.
    public var instrumentPitches: [Int]? {
        guard let layout = scale?.layout, let octave = scale?.dingOctave else { return nil }
        let ding = 12 * (octave + 1) + keyRoot
        return layout.map { ding + $0 }
    }
    /// 76 · The underside notes of the player's pan as MIDI pitches, lowest first, when it has any.
    public var undersidePitches: [Int]? {
        guard let under = scale?.under, let octave = scale?.dingOctave else { return nil }
        let ding = 12 * (octave + 1) + keyRoot
        return under.sorted().map { ding + $0 }
    }
    /// A readable name: "D Kurd", "A minor", or the player's own pan's name.
    public var scaleName: String {
        let root = Chord.roots[keyRoot]
        if let scale, scale.kind == "custom" {
            let own = scale.name.flatMap { $0.isEmpty ? nil : $0 } ?? NSLocalizedString("My pan", comment: "Scale")
            return root + " " + own
        }
        guard let scale, let kind = ScaleCatalog.kind(scale.kind) else { return keyName }
        return root + " " + NSLocalizedString(kind.name, comment: "Scale")
    }
}

/// Chords and notes that fit a song's scale.
public enum ScaleFit {
    public static func contains(_ pitch: Int, in project: Project) -> Bool { project.pitchClasses.contains(((pitch % 12) + 12) % 12) }
    public static func contains(_ chord: Chord, in project: Project) -> Bool {
        Set(chord.notes.map { (($0 % 12) + 12) % 12 }).isSubset(of: project.pitchClasses)
    }
    /// The nearest scale note (ties go down); on a handpan, the nearest instrument note within an octave.
    public static func snap(_ pitch: Int, in project: Project) -> Int {
        if let notes = project.instrumentPitches {
            var best: Int?
            for note in notes {
                for candidate in [note - 12, note, note + 12] {
                    let distance = abs(candidate - pitch)
                    if let current = best {
                        let currentDistance = abs(current - pitch)
                        if distance < currentDistance || (distance == currentDistance && candidate < current) { best = candidate }
                    } else { best = candidate }
                }
            }
            if let best, abs(best - pitch) <= 6 { return best }
        }
        guard !contains(pitch, in: project) else { return pitch }
        for distance in 1...6 {
            if contains(pitch - distance, in: project) { return pitch - distance }
            if contains(pitch + distance, in: project) { return pitch + distance }
        }
        return pitch
    }
}

public enum ScaleChords {
    /// Chords whose notes all fit the song's scale, rooted on scale notes in scale order: triads
    /// first, then sus, sevenths and add9 where they fit. What a backing can use without clashing.
    public static func palette(_ project: Project) -> [Chord] {
        var result: [Chord] = []
        let qualities: [Quality] = [.minor, .major, .sus2, .sus4, .m7, .maj7, .seventh, .dim]
        for interval in project.scaleIntervals {
            let root = (project.keyRoot + interval) % 12
            for quality in qualities {
                let chord = Chord(root: root, quality: quality)
                if ScaleFit.contains(chord, in: project), !result.contains(where: { $0.root == root && $0.quality == quality }) { result.append(chord) }
            }
        }
        return result
    }

    /// One chord per scale note (the first that fits), in scale order: the "key's chords" strip.
    public static func strip(_ project: Project) -> [Chord] {
        guard project.scale != nil else { return SongFormBrief.diatonic(keyRoot: project.keyRoot, minor: project.minor) }
        let palette = palette(project)
        return project.scaleIntervals.compactMap { interval in palette.first { $0.root == (project.keyRoot + interval) % 12 } }
    }

    /// The chord that replaces an out-of-scale chord: same root (another quality) or the nearest root.
    /// Without a chosen scale every chord is allowed (borrowed chords are welcome).
    public static func nearest(_ chord: Chord, in project: Project) -> Chord {
        guard project.scale != nil, !ScaleFit.contains(chord, in: project) else { return chord }
        let palette = palette(project)
        if let same = palette.first(where: { $0.root == chord.root }) { return same }
        return palette.min { distance($0.root, chord.root) < distance($1.root, chord.root) } ?? chord
    }

    static func distance(_ a: Int, _ b: Int) -> Int { min((a - b + 12) % 12, (b - a + 12) % 12) }

    /// The chord for a degree of the major/minor key (0 = I … 6 = VII), taken from the song's
    /// scale: the same as the diatonic chord without a scale, else the closest scale chord.
    public static func degree(_ index: Int, in project: Project) -> Chord {
        let diatonic = SongFormBrief.diatonic(keyRoot: project.keyRoot, minor: project.minor)
        let wanted = diatonic[((index % 7) + 7) % 7]
        guard project.scale != nil else { return wanted }
        return nearest(wanted, in: project)
    }
}

public enum ScaleEditing {
    /// Puts the song in a scale. A handpan scale also moves the key to the scale's root when
    /// `useUsualRoot` (a D Kurd song is in D); notes already written stay as they are.
    public static func setScale(_ kind: ScaleKind?, root: Int? = nil, in project: inout Project) throws {
        guard let kind else { project.scale = nil; return }
        if let root { project.keyRoot = ((root % 12) + 12) % 12 }
        project.scale = kind.pitchSet()
        project.minor = kind.pitchSet().isMinor
        try project.validate()
    }
}
