import Foundation

// MARK: - 73 · Phrase dynamics (the musician's feedback on generated songs)
//
// "The drums are a flat grid, the piano plays every note equally loud": a player leans on the downbeat, lets the
// ghost notes whisper, builds through a phrase and swells into the next part. `PlaybackFeel` already moves notes in
// time and drifts every hit a few velocity steps; this layer gives the loudness a shape.
//
// What it does, per note, from the part's feel (light, natural or loose set the depth; on the grid it does nothing):
// - the metre: the kick and the snare's backbeat lean in, ghost snares and off-beat hats are soft; keys, bass and
//   melody follow the beat (1 loudest, 3, then the off beats softer);
// - the phrase: four-bar arcs, quiet at the start and fullest at the end;
// - the breath: a slow wander of a few steps, different for every track, that crosses the bar lines;
// - the edge of a part: the last bar swells into a louder next part and falls away before a quieter one.
//
// Like the feel it is deterministic (the same song always sounds the same), runs only on the audio paths (live
// playback and every export, never inside `Compiler.notes`) and never changes the number of notes, their time or length.
public enum PhraseDynamics {
    /// How deep a feel level shapes the loudness (1 = the natural player).
    public static func depth(_ level: FeelLevel) -> Double {
        switch level {
        case .none: 0
        case .light: 0.6
        case .natural: 1
        case .loose: 1.3
        }
    }

    /// True when any part plays with a feel, so there is a dynamic to shape.
    public static func applies(to project: Project) -> Bool { project.playsWithFeel }

    /// The most a note's velocity moves at depth 1, in either direction.
    public static let reach = 26

    private static let sixteenth = barTicks / 16

    /// The loudness shape of one note, in velocity steps (before the depth). Exposed for tests.
    public struct Shape: Sendable, Equatable {
        public var metre = 0.0, phrase = 0.0, breath = 0.0, edge = 0.0
        /// A multiplier for a ghost note (1 = a full hit).
        public var ghost = 1.0
        public var total: Double { metre + phrase + breath + edge }
    }

    public static func apply(_ notes: [CompiledNote], project: Project, origin: Int = 0) -> [CompiledNote] {
        guard applies(to: project), !notes.isEmpty else { return notes }
        let parts = Parts(project)
        let roles = project.tracks.map(\.role)
        let dice = project.tracks.map { FeelDice(track: $0.id) }
        let click = project.tracks.firstIndex { $0.id == ClickTrack.id }
        var result = notes
        for index in notes.indices {
            let note = notes[index]
            guard roles.indices.contains(note.track), note.track != click else { continue }
            let absolute = max(0, note.tick + origin)
            let part = parts.part(at: absolute)
            let scale = depth(part.level)
            guard scale > 0 else { continue }
            let role = PlaybackFeel.role(of: note, track: roles[note.track])
            let shape = shape(role: role, pad: note.pad, tick: absolute, part: part, dice: dice[note.track])
            var velocity = Double(note.velocity)
            if shape.ghost < 1 { velocity *= 1 - (1 - shape.ghost) * min(1, scale) }
            velocity += max(-Double(reach), min(Double(reach), shape.total * scale))
            result[index].velocity = min(127, max(1, Int(velocity.rounded())))
        }
        return result
    }

    /// The shape of a note of `role` at an absolute tick inside `part`.
    static func shape(role: PlaybackFeel.Role, pad: Int, tick: Int, part: Part, dice: FeelDice) -> Shape {
        var shape = Shape()
        let inBar = tick % barTicks
        let slot = ((inBar + sixteenth / 2) / sixteenth) % 16
        let bar = tick / barTicks

        // The metre.
        switch role {
        case .kick:
            shape.metre = slot == 0 ? 7 : slot == 8 ? 3 : slot % 4 == 0 ? 1 : -2
        case .behind:
            // Backbeat snares and claps lean in; whatever sits off the backbeat is a ghost note.
            if slot == 4 || slot == 12 { shape.metre = 6 } else { shape.ghost = 0.62; shape.metre = -2 }
        case .hat:
            shape.metre = slot % 4 == 0 ? 4 : slot % 4 == 2 ? 1 : -6
        case .drum:
            // A crash on the first beat of a part lands hard; toms and percussion keep their own weight.
            shape.metre = pad == 9 && slot == 0 && tick - part.start < barTicks ? 9 : 0
        case .bass:
            shape.metre = slot == 0 ? 5 : slot == 8 ? 3 : slot % 4 == 0 ? 0 : slot % 2 == 0 ? -2 : -4
        case .chord, .melody:
            shape.metre = slot == 0 ? 6 : slot == 8 ? 4 : slot % 4 == 0 ? 1 : slot % 2 == 0 ? -1 : -4
        }

        // The phrase: a four-bar arc from the start of the part (drums breathe less than the harmony).
        let barInPart = max(0, (tick - part.start) / barTicks)
        let arc = [-3.0, 0, 2, 4][barInPart % 4]
        let drumLike = role == .kick || role == .behind || role == .hat || role == .drum
        shape.phrase = drumLike ? arc * 0.5 : arc

        // The breath: a value that wanders from bar to bar, different for every track.
        let here = dice.signed(tick: bar, pitch: 0, salt: 11), next = dice.signed(tick: bar + 1, pitch: 0, salt: 11)
        let along = Double(inBar) / Double(barTicks)
        let smooth = along * along * (3 - 2 * along)
        shape.breath = (here + (next - here) * smooth) * (drumLike ? 3 : 5)

        // The edge: the last bar of a part swells into a louder next part and falls into a quieter one.
        if let bars = part.bars, barInPart == bars - 1, let change = part.nextEnergy {
            let ramp = along * along
            let direction = Double(change - part.energy)
            shape.edge = direction > 0 ? ramp * 11 : direction < 0 ? -ramp * 9 : ramp * 3
        }
        return shape
    }

    // MARK: Parts

    /// One part's facts at a tick.
    struct Part {
        var start: Int
        /// Bars in the part (nil outside every part).
        var bars: Int?
        var level: FeelLevel
        var energy: Int
        /// The next part's energy rank, nil after the last one.
        var nextEnergy: Int?
    }

    private struct Parts {
        let sections: [Section]
        let project: Project
        init(_ project: Project) {
            self.project = project
            sections = project.sections.sorted { $0.start < $1.start }
        }

        func rank(_ section: Section) -> Int {
            switch section.backing?.energy ?? .normal {
            case .calm: 0
            case .normal: 1
            case .dense: 2
            }
        }

        func part(at tick: Int) -> Part {
            let fallback = project.feel ?? FeelLevel.none
            guard let first = sections.first, tick >= first.start else {
                return Part(start: 0, bars: nil, level: fallback, energy: 1, nextEnergy: nil)
            }
            var low = 0, high = sections.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if sections[middle].start <= tick { low = middle } else { high = middle - 1 }
            }
            let section = sections[low]
            let next = low + 1 < sections.count ? rank(sections[low + 1]) : nil
            return Part(start: section.start, bars: max(1, section.length / barTicks), level: project.resolvedFeel(for: section),
                        energy: rank(section), nextEnergy: next)
        }
    }
}
