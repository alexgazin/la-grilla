import Foundation

// MARK: - 58 · Р1 Live feel (A4)

/// Deterministic noise for feel decisions. A value depends only on the track's identity, the
/// absolute tick and the pitch (SplitMix64), so live playback, an export of the whole song and an
/// export of a fragment all hear the same push and pull. `Hasher` is salted per launch, so it is
/// never used here.
public struct FeelDice: Sendable, Equatable {
    public let base: UInt64

    /// Seeds from a track's identity (FNV-1a over the UUID bytes).
    public init(track: UUID) {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        withUnsafeBytes(of: track.uuid) { raw in
            for byte in raw { hash ^= UInt64(byte); hash = hash &* 0x0000_0100_0000_01b3 }
        }
        base = hash
    }

    public init(base: UInt64) { self.base = base }

    static func splitMix(_ state: inout UInt64) -> UInt64 {
        state = state &+ 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }

    /// A value in [0, 1). `salt` separates independent decisions on the same note.
    public func unit(tick: Int, pitch: Int, salt: UInt64 = 0) -> Double {
        var state = base ^ (UInt64(bitPattern: Int64(tick)) &* 0x9e37_79b9_7f4a_7c15)
        state ^= UInt64(bitPattern: Int64(pitch)) &* 0xc2b2_ae3d_27d4_eb4f
        state ^= salt &* 0x1656_67b1_9e37_79f9
        _ = Self.splitMix(&state)
        return Double(Self.splitMix(&state) >> 11) / Double(UInt64(1) << 53)
    }

    /// A value in [-1, 1).
    public func signed(tick: Int, pitch: Int, salt: UInt64 = 0) -> Double {
        unit(tick: tick, pitch: pitch, salt: salt) * 2 - 1
    }
}

/// Humanizes playback per instrument role: the kick breathes around the beat, the snare and clap
/// sit a touch behind, the hats follow an accent contour, the bass leans a little, block chords
/// roll from the bottom up with the top voice brought out, and every hit's velocity drifts.
///
/// Applied only on the audio paths (`MusicCompilationCache.performedNotes` for live playback and
/// `OfflineRenderer.render` for every export), never inside `Compiler.notes`: the Grid, piano roll,
/// analysis and MIDI export stay on the grid. A part on the grid (`.none`) is untouched, so a
/// classic song plays exactly the compiled notes.
///
/// Rules
/// - A group is the notes of one track (one pad for drums) inside one sixteenth step; it moves
///   as a whole, so a strum or a ratchet never falls apart.
/// - A group whose first note is more than 5 ticks off the sixteenth grid was played by hand and is
///   left exactly as it is (no double humanizing).
/// - At a boundary (the song start, a part or clip start, the loop or export start) a group only
///   moves later, so no note is lost before the loop start.
/// - The number of notes never changes. Lengths are kept, shortened only where a moved note would
///   run into the next note of the same pitch or across the loop start; the notes of a rolled
///   chord still let go together.
public enum PlaybackFeel {
    /// The table of one feel level (milliseconds and velocity steps).
    public struct Profile: Sendable, Equatable {
        /// Kick and other drums: ± ms around the beat.
        public var kick: Double
        /// Snare, clap and rim: always later, ms.
        public var snareBehind: ClosedRange<Double>
        /// Hats, ride and shaker: ± ms.
        public var hat: Double
        /// Velocity taken off hats between the beats.
        public var hatWeak: Int
        /// Bass: ± ms.
        public var bass: Double
        /// A block chord rolls from the lowest to the highest note over this many ms.
        public var roll: ClosedRange<Double>
        /// Velocity added to the top voice of a chord.
        public var topVoice: Int
        /// ± velocity on every hit.
        public var velocity: Int
        /// Melody notes on the grid: ± ms.
        public var melody: Double
    }

    /// The designer's table (BUILD58 §Р1). On the grid has no profile.
    public static func profile(_ level: FeelLevel) -> Profile? {
        switch level {
        case .none: nil
        case .light: Profile(kick: 1, snareBehind: 2...4, hat: 1, hatWeak: 4, bass: 1, roll: 4...7, topVoice: 4, velocity: 3, melody: 2)
        case .natural: Profile(kick: 2, snareBehind: 3...6, hat: 2, hatWeak: 8, bass: 3, roll: 5...12, topVoice: 8, velocity: 6, melody: 4)
        case .loose: Profile(kick: 3, snareBehind: 5...8, hat: 3, hatWeak: 10, bass: 4, roll: 8...15, topVoice: 8, velocity: 9, melody: 6)
        }
    }

    /// What a note plays in the band, which decides how it moves.
    public enum Role: Sendable, Equatable { case kick, behind, hat, drum, bass, chord, melody }

    public static func role(of note: CompiledNote, track: TrackRole) -> Role {
        if note.pad >= 0 {
            switch note.pad {
            case 0: return .kick
            case 1, 4, 5: return .behind
            case 2, 3, 10, 14: return .hat
            default: return .drum
            }
        }
        if note.instrument == 2 || track == .bass { return .bass }
        return track == .harmony ? .chord : .melody
    }

    static let step = barTicks / 16
    /// A group further than this from the sixteenth grid was played by hand.
    public static let playedTolerance = 5

    /// Ticks per millisecond at a tempo.
    public static func ticks(perMillisecond bpm: Double) -> Double { bpm * Double(ppq) / 60_000 }

    private struct GroupKey: Hashable { var track: Int; var step: Int; var pad: Int }

    /// The notes as they are performed.
    /// - Parameters:
    ///   - notes: compiled notes; their tick 0 is the absolute tick `origin` of the song.
    ///   - origin: the absolute tick of the notes' tick 0 (an export range's first tick, else 0).
    ///   - floor: the absolute tick nothing may move before (the loop or export start); defaults to `origin`.
    ///   - end: the absolute tick every note must end by (the song or range end).
    public static func apply(_ notes: [CompiledNote], project: Project, origin: Int = 0, floor: Int? = nil, end: Int? = nil) -> [CompiledNote] {
        guard project.playsWithFeel, !notes.isEmpty else { return notes }
        let perMs = ticks(perMillisecond: project.bpm)
        let floorTick = max(0, floor ?? origin)
        let limit = max(1, (end ?? (origin + project.length)) - origin)
        let roles = project.tracks.map(\.role)
        let dice = project.tracks.map { FeelDice(track: $0.id) }
        var boundaries: Set<Int> = [0, floorTick]
        for section in project.sections { boundaries.insert(section.start) }
        for track in project.tracks { for clip in track.clips { boundaries.insert(clip.start) } }
        let levels = SectionLevels(project)

        var groups: [GroupKey: [Int]] = [:]
        // 69 · The backing click stays on the grid.
        let click = project.tracks.firstIndex { $0.id == ClickTrack.id }
        for (index, note) in notes.enumerated() where roles.indices.contains(note.track) && note.track != click {
            // 85: a ghost stroke has its place and its loudness; the grid of a moved stroke is where it was written.
            guard !note.isGhost else { continue }
            let absolute = max(0, note.tick - note.nudge + origin)
            groups[GroupKey(track: note.track, step: absolute / step, pad: note.pad >= 0 ? note.pad : -1), default: []].append(index)
        }
        var result = notes
        for (key, indices) in groups {
            let ordered = indices.sorted { notes[$0].tick == notes[$1].tick ? notes[$0].pitch < notes[$1].pitch : notes[$0].tick < notes[$1].tick }
            guard let first = ordered.first else { continue }
            let firstTick = notes[first].tick - notes[first].nudge + origin
            let grid = (firstTick + step / 2) / step * step
            guard abs(firstTick - grid) <= playedTolerance, let profile = profile(levels.level(at: firstTick)) else { continue }
            let role = role(of: notes[first], track: roles[key.track])
            let move = Move(role: role, profile: profile, dice: dice[key.track], grid: grid, pitch: notes[first].pitch, perMs: perMs)
            var shift = move.shift
            let atBoundary = boundaries.contains(grid) || boundaries.contains(firstTick)
            if atBoundary || (firstTick >= floorTick && firstTick + shift < floorTick) { shift = abs(shift) }
            let block = role == .chord && ordered.count >= 2 && ordered.allSatisfy { notes[$0].tick == notes[first].tick }
            let byPitch = block ? ordered.sorted { notes[$0].pitch == notes[$1].pitch ? $0 < $1 : notes[$0].pitch < notes[$1].pitch } : ordered
            let top = role == .chord && ordered.count >= 2 ? ordered.max { notes[$0].pitch == notes[$1].pitch ? $0 > $1 : notes[$0].pitch < notes[$1].pitch } : nil
            let roll = block ? move.roll : 0
            for (rank, index) in byPitch.enumerated() {
                let original = notes[index]
                var note = original
                let spread = block ? Int((roll * Double(rank) / Double(byPitch.count - 1)).rounded()) : 0
                note.tick = original.tick + shift + spread
                if original.tick - original.nudge + origin >= floorTick { note.tick = max(note.tick, floorTick - origin) }
                note.tick = min(max(0, note.tick), limit - 1)
                // A rolled chord still lets go together; nothing moves across the loop start.
                var duration = original.duration - spread
                let floorEnd = floorTick - origin
                if original.tick < floorEnd, original.tick + original.duration <= floorEnd { duration = min(duration, floorEnd - note.tick) }
                note.duration = max(1, min(duration, limit - note.tick))
                var velocity = original.velocity + Int((move.dice.signed(tick: original.tick - original.nudge + origin, pitch: original.pitch, salt: 3) * Double(profile.velocity)).rounded())
                if role == .hat, (grid / step) % 4 != 0 { velocity -= profile.hatWeak }
                if index == top { velocity += profile.topVoice }
                note.velocity = min(127, max(1, velocity))
                result[index] = note
            }
        }
        shortenOverlaps(&result, original: notes)
        return result.indices.sorted { a, b in
            result[a].tick != result[b].tick ? result[a].tick < result[b].tick : result[a].pitch != result[b].pitch ? result[a].pitch < result[b].pitch : a < b
        }.map { result[$0] }
    }

    /// The notes an export of `range` plays: the whole song performed exactly as live playback
    /// looping from the range's first tick (`MusicCompilationCache.performedNotes`), then cut to the
    /// range and rebased. The feel is decided on absolute ticks, so a fragment hears the same push
    /// and pull as the song. A song on the grid takes `Compiler.notes(project, range:)` unchanged.
    public static func performed(_ project: Project, range: Range<Int>) -> [CompiledNote] {
        let articulated = PartArticulation.applies(to: project)
        guard project.playsWithFeel || articulated else { return Compiler.notes(project, range: range) }
        // 73: then the loudness gets its shape (`PhraseDynamics`), the same on every path.
        let felt = PhraseDynamics.apply(apply(DrumTouchPlayer.hold(Compiler.notes(project), from: range.lowerBound), project: project, floor: range.lowerBound, end: project.length), project: project)
        // 65: each realism track's articulation, as live playback plays it.
        let whole = articulated ? PartArticulation.apply(felt, project: project) : felt
        let cut: [CompiledNote] = whole.compactMap { note in
            if note.nudge < 0, note.tick - note.nudge >= range.upperBound { return nil }
            let start = max(note.tick, range.lowerBound), end = min(note.tick + note.duration, range.upperBound)
            guard end > start else { return nil }
            var kept = note
            kept.tick = start - range.lowerBound; kept.duration = end - start
            kept.cropExpression(by: start - note.tick)
            return kept
        }
        // Notes cut at the range start move to tick 0; keep the order stable otherwise.
        return cut.indices.sorted { a, b in
            cut[a].tick != cut[b].tick ? cut[a].tick < cut[b].tick : cut[a].pitch != cut[b].pitch ? cut[a].pitch < cut[b].pitch : a < b
        }.map { cut[$0] }
    }

    /// One group's push or pull, in ticks.
    private struct Move {
        let role: Role
        let profile: Profile
        let dice: FeelDice
        let grid: Int
        let pitch: Int
        let perMs: Double

        var milliseconds: Double {
            let swing = dice.signed(tick: grid, pitch: pitch, salt: 1)
            switch role {
            case .kick, .drum: return swing * profile.kick
            case .behind:
                let range = profile.snareBehind
                return range.lowerBound + dice.unit(tick: grid, pitch: pitch, salt: 2) * (range.upperBound - range.lowerBound)
            case .hat: return swing * profile.hat
            case .bass: return swing * profile.bass
            case .melody: return swing * profile.melody
            case .chord: return 0
            }
        }
        var shift: Int { Int((milliseconds * perMs).rounded()) }
        /// The whole roll of a block chord, in ticks.
        var roll: Double {
            let range = profile.roll
            return (range.lowerBound + dice.unit(tick: grid, pitch: pitch, salt: 7) * (range.upperBound - range.lowerBound)) * perMs
        }
    }

    /// A note moved later must not run into the next note of the same pitch on its track.
    private static func shortenOverlaps(_ result: inout [CompiledNote], original: [CompiledNote]) {
        let order = original.indices.sorted { a, b in
            let x = original[a], y = original[b]
            if x.track != y.track { return x.track < y.track }
            if x.pitch != y.pitch { return x.pitch < y.pitch }
            return x.tick != y.tick ? x.tick < y.tick : a < b
        }
        for (a, b) in zip(order, order.dropFirst()) where original[a].track == original[b].track && original[a].pitch == original[b].pitch {
            let wasClear = original[a].tick + original[a].duration <= original[b].tick
            if wasClear, result[a].tick + result[a].duration > result[b].tick {
                result[a].duration = max(1, result[b].tick - result[a].tick)
            }
        }
    }

    /// The feel of the part at an absolute tick.
    private struct SectionLevels {
        let starts: [Int]
        let levels: [FeelLevel]
        let fallback: FeelLevel
        init(_ project: Project) {
            starts = project.sections.map(\.start)
            levels = project.sections.map { project.resolvedFeel(for: $0) }
            fallback = project.feel ?? FeelLevel.none
        }
        func level(at tick: Int) -> FeelLevel {
            guard let first = starts.first, tick >= first else { return fallback }
            var low = 0, high = starts.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if starts[middle] <= tick { low = middle } else { high = middle - 1 }
            }
            return levels[low]
        }
    }
}
