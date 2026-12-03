import Foundation

// MARK: - 57 · Rhythm trainer for handpan (no AI)

/// How a stroke is played on a handpan or frame drum.
public enum RhythmStrokeKind: String, Codable, CaseIterable, Sendable {
    /// The low centre tone (the ding).
    case dum
    /// A light edge or field tap.
    case tak
    /// A sharp accent on a field.
    case slap
    /// A very soft tap between strokes; optional when scoring.
    case ghost

    /// One letter for pattern lanes: D, T, S, g.
    public var glyph: String {
        switch self {
        case .dum: "D"
        case .tak: "T"
        case .slap: "S"
        case .ghost: "g"
        }
    }
    /// English name; the app localizes it.
    public var title: String {
        switch self {
        case .dum: "Dum"
        case .tak: "Tak"
        case .slap: "Slap"
        case .ghost: "Ghost"
        }
    }
    /// What the tap surface can play: the ding is a dum, a field is a tak.
    public var surface: RhythmStrokeKind { self == .dum ? .dum : .tak }
    /// Ghost strokes may be left out without a penalty.
    public var isOptional: Bool { self == .ghost }
}

public struct RhythmStroke: Codable, Equatable, Hashable, Sendable {
    /// Grid step from the start of the exercise (0 ..< grid × bars).
    public var step: Int
    public var kind: RhythmStrokeKind
    public init(_ step: Int, _ kind: RhythmStrokeKind) { self.step = step; self.kind = kind }
}

/// One exercise: a one- or two-bar pattern on a 12-step (triplet, 12/8 feel) or 16-step grid.
public struct RhythmExercise: Identifiable, Equatable, Sendable {
    public let id: String
    /// English; the app localizes it.
    public let title: String
    /// Steps per bar: 12 or 16.
    public let grid: Int
    /// 1 or 2.
    public let bars: Int
    public let strokes: [RhythmStroke]
    /// Suggested tempos, slow to fast.
    public let tempos: [Int]
    /// 1 (first steps) … 5.
    public let level: Int

    public init(id: String, title: String, grid: Int, bars: Int, strokes: [RhythmStroke], tempos: [Int], level: Int) {
        self.id = id; self.title = title; self.grid = grid; self.bars = bars; self.strokes = strokes.sorted { $0.step < $1.step }; self.tempos = tempos; self.level = level
    }

    public var totalSteps: Int { grid * bars }
    public var stepsPerBeat: Int { grid / 4 }
    /// Ticks of one grid step (240 on 16 steps, 320 on 12).
    public var stepTicks: Int { barTicks / grid }
    /// Seconds of one grid step at `bpm`.
    public func stepSeconds(bpm: Double) -> Double { 60 / bpm / Double(stepsPerBeat) }
    public var defaultTempo: Int { tempos.first ?? 80 }

    /// "D··T··T·D··T··T·" with " | " between bars.
    public var lane: String {
        var cells = Array(repeating: "·", count: totalSteps)
        for stroke in strokes where cells.indices.contains(stroke.step) { cells[stroke.step] = stroke.kind.glyph }
        return stride(from: 0, to: totalSteps, by: grid).map { cells[$0..<min(totalSteps, $0 + grid)].joined() }.joined(separator: " | ")
    }

    public func validate() throws {
        guard !id.isEmpty, [12, 16].contains(grid), (1...2).contains(bars), !strokes.isEmpty,
              strokes.allSatisfy({ (0..<totalSteps).contains($0.step) }), Set(strokes.map(\.step)).count == strokes.count,
              !tempos.isEmpty, tempos.allSatisfy({ (40...200).contains($0) }), (1...5).contains(level) else { throw MusicError.invalidProject }
    }
}

public enum RhythmLibrary {
    private static func pattern(_ text: String) -> [RhythmStroke] {
        // "D..T..T." — one character per step; D dum, T tak, S slap, g ghost, anything else a rest.
        Array(text.filter { !$0.isWhitespace && $0 != "|" }).enumerated().compactMap { index, character in
            switch character {
            case "D": RhythmStroke(index, .dum)
            case "T": RhythmStroke(index, .tak)
            case "S": RhythmStroke(index, .slap)
            case "g": RhythmStroke(index, .ghost)
            default: nil
            }
        }
    }

    public static let exercises: [RhythmExercise] = [
        RhythmExercise(id: "dum-tak", title: "Dum and tak", grid: 16, bars: 1, strokes: pattern("D...T...D...T..."), tempos: [70, 80, 90, 100], level: 1),
        RhythmExercise(id: "off-beat", title: "Off-beat taks", grid: 16, bars: 1, strokes: pattern("D.T.D.T.D.T.D.T."), tempos: [70, 80, 90, 100], level: 1),
        RhythmExercise(id: "three-three-two", title: "3-3-2 ripple", grid: 16, bars: 1, strokes: pattern("D..T..T.D..T..T."), tempos: [72, 84, 96, 108], level: 2),
        RhythmExercise(id: "maqsum", title: "Maqsum", grid: 16, bars: 1, strokes: pattern("D.T...T.D...T..."), tempos: [70, 80, 92, 104], level: 3),
        RhythmExercise(id: "saidi", title: "Saidi", grid: 16, bars: 1, strokes: pattern("D.T...D.D...T..."), tempos: [70, 80, 92, 104], level: 3),
        RhythmExercise(id: "baladi", title: "Baladi", grid: 16, bars: 1, strokes: pattern("D.D...T.D...T..."), tempos: [70, 80, 92, 104], level: 3),
        // The 12/8 bell: 2-2-1-2-2-2-1 on twelve steps.
        RhythmExercise(id: "bell-12-8", title: "12/8 bell", grid: 12, bars: 1, strokes: pattern("D.T.TT.T.T.T"), tempos: [60, 70, 80, 90], level: 4),
        RhythmExercise(id: "groove-a", title: "Handpan groove A", grid: 16, bars: 2, strokes: pattern("D..T..T.D.gT..T. D..T..T.D.T.S.T."), tempos: [70, 80, 90], level: 4),
        RhythmExercise(id: "groove-b", title: "Handpan groove B", grid: 16, bars: 2, strokes: pattern("D...T.D.T...T.g. D...T.D.T...S.T."), tempos: [66, 76, 86], level: 5),
    ]

    public static func exercise(_ id: String) -> RhythmExercise? { exercises.first { $0.id == id } }
}

/// One tap or onset: seconds from the first downbeat after the count-in, and what was played.
public struct RhythmHit: Equatable, Sendable {
    public var time: Double
    public var kind: RhythmStrokeKind?
    public init(time: Double, kind: RhythmStrokeKind? = nil) { self.time = time; self.kind = kind }
    /// A hit given in song ticks from the first downbeat.
    public init(tick: Int, bpm: Double, kind: RhythmStrokeKind? = nil) {
        self.init(time: Double(tick) / Double(ppq) * 60 / bpm, kind: kind)
    }
}

public struct RhythmScore: Equatable, Sendable {
    public enum Tendency: String, Sendable { case early, late, steady
        /// English; the app localizes it.
        public var title: String { switch self { case .early: "Early"; case .late: "Late"; case .steady: "Steady" } }
    }
    /// Within ±40 ms.
    public var good: Int
    /// Within ±80 ms but not ±40 ms.
    public var close: Int
    public var missed: Int
    public var extra: Int
    /// Hits on time but with the other stroke (a tak on the ding, a dum on a field).
    public var wrongStroke: Int
    /// Mean signed offset of the matched hits (positive = late).
    public var meanOffsetMs: Double
    /// Standard deviation of the offsets.
    public var spreadMs: Double
    public var tendency: Tendency
    /// For every expected stroke in playing order (all passes): its offset, or nil when missed.
    public var perStep: [Double?]
    /// The expected strokes' times (seconds from the first downbeat), parallel to `perStep`.
    public var expectedTimes: [Double]
    /// Whether each expected stroke may be left out (ghosts).
    public var optional: [Bool]
    /// Times of extra hits (seconds from the first downbeat).
    public var extraTimes: [Double]
    /// 0…100.
    public var percent: Int
    /// 0…3.
    public var stars: Int

    public var hit: Int { good + close }
}

/// Scores a take against an exercise: each hit is matched to at most one expected stroke (an
/// optimal in-order alignment), ±40 ms is on time and ±80 ms is close.
public enum RhythmScorer {
    public static let goodMs = 40.0
    public static let okMs = 80.0
    /// Mean offsets beyond this are a tendency (early or late).
    public static let tendencyMs = 15.0

    /// Expected stroke times for `passes` repetitions.
    public static func expected(_ exercise: RhythmExercise, bpm: Double, passes: Int = 1) -> [(time: Double, stroke: RhythmStroke)] {
        let step = exercise.stepSeconds(bpm: bpm)
        return (0..<max(1, passes)).flatMap { pass in
            exercise.strokes.map { (Double(pass * exercise.totalSteps + $0.step) * step, $0) }
        }
    }

    public static func score(_ exercise: RhythmExercise, hits: [RhythmHit], bpm: Double, latencyMs: Double = 0, passes: Int = 1) -> RhythmScore {
        let targets = expected(exercise, bpm: max(20, bpm), passes: passes)
        let played = hits.map { RhythmHit(time: $0.time - latencyMs / 1000, kind: $0.kind) }.sorted { $0.time < $1.time }
        let tolerance = okMs / 1000
        let n = targets.count, m = played.count
        // cost[i][j]: best cost aligning the first i targets with the first j hits.
        var cost = Array(repeating: Array(repeating: Double.infinity, count: m + 1), count: n + 1)
        var move = Array(repeating: Array(repeating: UInt8(0), count: m + 1), count: n + 1)   // 1 match, 2 miss, 3 extra
        cost[0][0] = 0
        func missCost(_ i: Int) -> Double { targets[i].stroke.kind.isOptional ? 0.0001 : tolerance }
        for i in 0...n {
            for j in 0...m where cost[i][j] < .infinity {
                let here = cost[i][j]
                if i < n, j < m {
                    let offset = abs(played[j].time - targets[i].time)
                    if offset <= tolerance {
                        let mismatch = kindMismatch(targets[i].stroke.kind, played[j].kind) ? tolerance * 0.25 : 0
                        let value = here + offset + mismatch
                        if value < cost[i + 1][j + 1] { cost[i + 1][j + 1] = value; move[i + 1][j + 1] = 1 }
                    }
                }
                if i < n, here + missCost(i) < cost[i + 1][j] { cost[i + 1][j] = here + missCost(i); move[i + 1][j] = 2 }
                if j < m, here + tolerance < cost[i][j + 1] { cost[i][j + 1] = here + tolerance; move[i][j + 1] = 3 }
            }
        }
        var perStep: [Double?] = Array(repeating: nil, count: n)
        var extraTimes: [Double] = []
        var wrong = 0
        var i = n, j = m
        while i > 0 || j > 0 {
            switch move[i][j] {
            case 1:
                perStep[i - 1] = (played[j - 1].time - targets[i - 1].time) * 1000
                if kindMismatch(targets[i - 1].stroke.kind, played[j - 1].kind) { wrong += 1 }
                i -= 1; j -= 1
            case 3 where j > 0: extraTimes.append(played[j - 1].time + latencyMs / 1000); j -= 1
            default:
                if i > 0 { i -= 1 } else { extraTimes.append(played[j - 1].time + latencyMs / 1000); j -= 1 }
            }
        }
        extraTimes.reverse()
        let offsets = perStep.compactMap { $0 }
        let good = offsets.filter { abs($0) <= goodMs }.count
        let close = offsets.count - good
        let required = zip(perStep, targets).filter { !$0.1.stroke.kind.isOptional }
        let missed = required.filter { $0.0 == nil }.count
        let mean = offsets.isEmpty ? 0 : offsets.reduce(0, +) / Double(offsets.count)
        let spread = offsets.count < 2 ? 0 : (offsets.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(offsets.count)).squareRoot()
        let tendency: RhythmScore.Tendency = offsets.count < 2 ? .steady : mean > tendencyMs ? .late : mean < -tendencyMs ? .early : .steady
        // Optional strokes that were played count like the others; missed ones don't count at all.
        let matchedOptional = zip(perStep, targets).filter { $0.1.stroke.kind.isOptional && $0.0 != nil }.count
        let denominator = Double(required.count + matchedOptional + extraTimes.count)
        let points = Double(good) + 0.6 * Double(close) - 0.3 * Double(wrong)
        let percent = denominator == 0 ? 0 : Int((max(0, min(1, points / denominator)) * 100).rounded())
        let stars = percent >= 90 ? 3 : percent >= 75 ? 2 : percent >= 50 ? 1 : 0
        return RhythmScore(good: good, close: close, missed: missed, extra: extraTimes.count, wrongStroke: wrong,
                           meanOffsetMs: (mean * 10).rounded() / 10, spreadMs: (spread * 10).rounded() / 10, tendency: tendency,
                           perStep: perStep, expectedTimes: targets.map(\.time), optional: targets.map { $0.stroke.kind.isOptional },
                           extraTimes: extraTimes, percent: percent, stars: stars)
    }

    /// A tap kind that can't be the expected stroke (unknown kinds always fit).
    static func kindMismatch(_ expected: RhythmStrokeKind, _ played: RhythmStrokeKind?) -> Bool {
        guard let played else { return false }
        return expected.surface != played.surface
    }

    /// Canned hits for UI tests (`--trainer-fixture`): late and early touches, one missed stroke,
    /// one extra tap and one swapped stroke, always the same.
    public static func fixtureHits(_ exercise: RhythmExercise, bpm: Double, passes: Int = 1) -> [RhythmHit] {
        let offsets: [Double] = [12, -8, 30, -22, 5, 18, -35, 9, 61, -4, 14, -12]
        var hits: [RhythmHit] = []
        for (index, target) in expected(exercise, bpm: bpm, passes: passes).enumerated() {
            if index == 2 { continue }
            var kind = target.stroke.kind.surface
            if index == 4 { kind = kind == .dum ? .tak : .dum }
            hits.append(RhythmHit(time: target.time + offsets[index % offsets.count] / 1000, kind: kind))
        }
        hits.append(RhythmHit(time: exercise.stepSeconds(bpm: bpm) * 1.5, kind: .tak))
        return hits.sorted { $0.time < $1.time }
    }
}

/// One short tip for the result card (English; the app localizes it).
public enum RhythmCoach {
    public static func tip(_ score: RhythmScore) -> String {
        let required = score.optional.filter { !$0 }.count
        if score.hit == 0 { return NSLocalizedString("Nothing was heard. Tap the ding for dum and the fields for tak.", comment: "Rhythm tip") }
        if score.missed * 4 >= max(1, required) { return NSLocalizedString("Some strokes were missed. Try it slower and count the steps aloud.", comment: "Rhythm tip") }
        if score.extra * 4 >= max(1, required) { return NSLocalizedString("Extra strokes crept in. Play only the marked steps and rest the hands in between.", comment: "Rhythm tip") }
        if score.wrongStroke * 5 >= max(1, required) { return NSLocalizedString("Some dums and taks swapped. Dum is the ding in the centre, tak is a field.", comment: "Rhythm tip") }
        switch score.tendency {
        case .late: return String(format: NSLocalizedString("You are a little late (%d ms). Lead with the stroke; don't wait for the click.", comment: "Rhythm tip"), Int(score.meanOffsetMs.rounded()))
        case .early: return String(format: NSLocalizedString("You rush a little (%d ms early). Breathe and let the click come to you.", comment: "Rhythm tip"), Int(abs(score.meanOffsetMs).rounded()))
        case .steady: break
        }
        if score.spreadMs > 35 { return NSLocalizedString("The timing wanders. Keep the hands loose and play smaller.", comment: "Rhythm tip") }
        if score.stars == 3 { return NSLocalizedString("Steady and on time. Try it faster.", comment: "Rhythm tip") }
        return NSLocalizedString("Good. Play it again and aim for the centre of each step.", comment: "Rhythm tip")
    }
}

/// Best stars and the last tempo per exercise. The app keeps it in UserDefaults
/// ("trainer.progress.v1"), never in a project.
public struct RhythmProgress: Codable, Equatable, Sendable {
    public var best: [String: Int] = [:]
    public var lastTempo: [String: Int] = [:]
    public init() {}

    public func stars(_ id: String) -> Int { best[id] ?? 0 }
    public func tempo(for exercise: RhythmExercise) -> Int { lastTempo[exercise.id] ?? exercise.defaultTempo }

    public mutating func record(_ score: RhythmScore, exercise: RhythmExercise, bpm: Int) {
        best[exercise.id] = max(best[exercise.id] ?? 0, min(3, max(0, score.stars)))
        lastTempo[exercise.id] = min(200, max(40, bpm))
    }
}

/// The click a take plays: one bar of count-in (beat one accented), then the exercise bars for
/// every pass with a quarter-note click and, when `guide` is on, the pattern itself. One silent
/// bar follows so the take never loops back into the count-in.
public enum RhythmClick {
    public static let countInBars = 1

    public static func project(_ exercise: RhythmExercise, bpm: Int, passes: Int, guide: Bool) throws -> Project {
        let passes = min(8, max(1, passes))
        let bars = countInBars + exercise.bars * passes + 1
        var project = Project(name: "Rhythm trainer", bars: bars)
        project.bpm = Double(min(200, max(40, bpm)))
        var drums: [DrumEvent] = []
        for beat in 0..<4 { drums.append(DrumEvent(tick: beat * ppq, pad: 5, velocity: beat == 0 ? 118 : 92)) }
        let start = countInBars * barTicks
        for bar in 0..<(exercise.bars * passes) {
            for beat in 0..<4 { drums.append(DrumEvent(tick: start + bar * barTicks + beat * ppq, pad: 2, velocity: beat == 0 ? 84 : 58)) }
        }
        if guide {
            for pass in 0..<passes {
                for stroke in exercise.strokes {
                    let tick = start + (pass * exercise.totalSteps + stroke.step) * exercise.stepTicks
                    let pad: Int, velocity: Int
                    switch stroke.kind {
                    case .dum: pad = 0; velocity = 96
                    case .tak: pad = 1; velocity = 70
                    case .slap: pad = 4; velocity = 100
                    case .ghost: pad = 1; velocity = 34
                    }
                    drums.append(DrumEvent(tick: tick, pad: pad, velocity: velocity))
                }
            }
        }
        project.patterns[1].drums = drums.sorted { $0.tick < $1.tick }
        try project.validate()
        return project
    }

    /// Seconds of the count-in.
    public static func countInSeconds(bpm: Double) -> Double { Double(countInBars * 4) * 60 / bpm }
    /// Seconds from the first downbeat to the end of the last pass.
    public static func takeSeconds(_ exercise: RhythmExercise, bpm: Double, passes: Int) -> Double {
        Double(exercise.bars * 4 * max(1, passes)) * 60 / bpm
    }
}
