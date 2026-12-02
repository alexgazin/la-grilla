import Foundation

// MARK: - 59 · Note expression: bends and vibrato (architect B2)
//
// `NoteEvent.expression` keeps what the voice sang (or what was drawn in the piano roll): bend
// points relative to the note's own pitch and a vibrato. Nil is an absent key, so every song before
// 59 saves, links and plays exactly as before. The notes carry it through `Compiler.notes` and
// `PlaybackFeel` (`CompiledNote.expression`) to the kernel's per-note curves (`applyNoteCurves`).
// The track's instrument decides whether it sounds (`InstrumentEntry.bendPolicy`): humming onto a
// piano keeps the data without wobbling. Group F owns this file.

/// A pitch offset at a time inside the note.
public struct BendPoint: Codable, Equatable, Sendable {
    /// Ticks from the note's start (≥ 0, rising within a note).
    public var tick: Int
    /// Cents from the note's pitch, ±2400.
    public var cents: Double
    public init(tick: Int, cents: Double) { self.tick = tick; self.cents = cents }
}

/// A sung vibrato, stored as parameters (not as points).
public struct Vibrato: Codable, Equatable, Sendable {
    /// 3…9 Hz.
    public var rateHz: Double
    /// Peak deviation, 0…200 cents.
    public var depthCents: Double
    /// Ticks after the note start before it fades in (≥ 0).
    public var delayTicks: Int
    public init(rateHz: Double, depthCents: Double, delayTicks: Int = 0) {
        self.rateHz = rateHz; self.depthCents = depthCents; self.delayTicks = delayTicks
    }
}

public struct NoteExpression: Codable, Equatable, Sendable {
    /// At most `maximumBendPoints`, ticks strictly rising; nil = no bend.
    public var bend: [BendPoint]?
    public var vibrato: Vibrato?

    public static let maximumBendPoints = 16
    public static let centsLimit = 2400.0
    public static let vibratoRates = 3.0...9.0
    public static let vibratoDepths = 0.0...200.0

    public init(bend: [BendPoint]? = nil, vibrato: Vibrato? = nil) { self.bend = bend; self.vibrato = vibrato }

    /// Nothing to play: the note sounds exactly as without an expression.
    public var isEmpty: Bool { (bend ?? []).isEmpty && vibrato == nil }

    public func validate() throws {
        if let bend {
            guard bend.count <= Self.maximumBendPoints,
                  bend.allSatisfy({ $0.tick >= 0 && $0.tick < songTickLimit && $0.cents.isFinite && abs($0.cents) <= Self.centsLimit }),
                  zip(bend, bend.dropFirst()).allSatisfy({ $0.tick < $1.tick }) else { throw MusicError.invalidProject }
        }
        if let vibrato {
            guard vibrato.rateHz.isFinite, Self.vibratoRates.contains(vibrato.rateHz), vibrato.depthCents.isFinite,
                  Self.vibratoDepths.contains(vibrato.depthCents), vibrato.delayTicks >= 0, vibrato.delayTicks < songTickLimit else {
                throw MusicError.invalidProject
            }
        }
    }
}

// MARK: - Editing, placing and reading an expression

extension NoteExpression {
    /// The expression of a note whose first `ticks` were cut off (a clip or range starting inside it):
    /// the bend continues from where the cut falls, the vibrato's delay shrinks. Nil when nothing is
    /// left to play.
    public func cropped(by ticks: Int) -> NoteExpression? {
        guard ticks > 0 else { return isEmpty ? nil : self }
        var result = NoteExpression()
        if let bend, !bend.isEmpty {
            let start = cents(at: ticks)
            var points = [BendPoint(tick: 0, cents: start)]
            for point in bend where point.tick > ticks { points.append(BendPoint(tick: point.tick - ticks, cents: point.cents)) }
            if points.contains(where: { $0.cents != 0 }) { result.bend = Array(points.prefix(Self.maximumBendPoints)) }
        }
        if let vibrato { result.vibrato = Vibrato(rateHz: vibrato.rateHz, depthCents: vibrato.depthCents, delayTicks: max(0, vibrato.delayTicks - ticks)) }
        return result.isEmpty ? nil : result
    }

    /// The bend in cents `tick` ticks into the note: linear between points, held before the first and
    /// after the last (0 without a bend). Vibrato is not included.
    public func cents(at tick: Int) -> Double {
        guard let bend, let first = bend.first else { return 0 }
        if tick <= first.tick { return first.cents }
        for (a, b) in zip(bend, bend.dropFirst()) where tick < b.tick {
            let fraction = Double(tick - a.tick) / Double(max(1, b.tick - a.tick))
            return a.cents + (b.cents - a.cents) * fraction
        }
        return bend[bend.count - 1].cents
    }

    /// The pitch offset in cents including vibrato, `seconds` into a note at `bpm` (for drawing).
    public func curve(atSeconds seconds: Double, bpm: Double) -> Double {
        let ticksPerSecond = bpm / 60 * Double(ppq)
        guard ticksPerSecond > 0 else { return 0 }
        var value = cents(at: Int((seconds * ticksPerSecond).rounded()))
        if let vibrato {
            let delay = Double(vibrato.delayTicks) / ticksPerSecond
            if seconds > delay {
                let ramp = min(1, (seconds - delay) / 0.15)
                value += vibrato.depthCents * ramp * sin(2 * Double.pi * vibrato.rateHz * (seconds - delay))
            }
        }
        return value
    }

    /// The expression of a note placed in ticks from what was sung in seconds; `keep` chooses bends
    /// and vibrato, vibrato only or neither. Points past the note's end are dropped.
    public static func placed(_ sung: SungExpression?, ticksPerSecond: Double, duration: Int, keep: ExpressionSnap = .bendsAndVibrato) -> NoteExpression? {
        guard let sung, keep != .flat, ticksPerSecond.isFinite, ticksPerSecond > 0, duration > 0 else { return nil }
        var result = NoteExpression()
        if keep == .bendsAndVibrato, !sung.bend.isEmpty {
            var points: [BendPoint] = []
            for point in sung.bend where point.seconds.isFinite && point.cents.isFinite {
                let tick = max(0, Int((point.seconds * ticksPerSecond).rounded()))
                guard tick < duration else { break }
                let cents = min(centsLimit, max(-centsLimit, point.cents))
                if let last = points.last, tick <= last.tick { points[points.count - 1].cents = cents; continue }
                points.append(BendPoint(tick: tick, cents: cents))
            }
            if points.contains(where: { $0.cents != 0 }) { result.bend = Array(points.prefix(maximumBendPoints)) }
        }
        if let vibrato = sung.vibrato, vibrato.rateHz.isFinite, vibrato.depthCents.isFinite, vibrato.delaySeconds.isFinite {
            let rate = min(vibratoRates.upperBound, max(vibratoRates.lowerBound, vibrato.rateHz))
            let depth = min(vibratoDepths.upperBound, max(vibratoDepths.lowerBound, vibrato.depthCents))
            let delay = max(0, Int((vibrato.delaySeconds * ticksPerSecond).rounded()))
            if delay < duration, depth > 0 { result.vibrato = Vibrato(rateHz: rate, depthCents: depth, delayTicks: delay) }
        }
        return result.isEmpty ? nil : result
    }

    /// Up or down overall (by the largest offset); nil without a bend of at least 10 cents.
    public var bendDirection: FloatingPointSign? {
        guard let bend, let largest = bend.max(by: { abs($0.cents) < abs($1.cents) }), abs(largest.cents) >= 10 else { return nil }
        return largest.cents < 0 ? .minus : .plus
    }

    /// What is left with `snap`: everything, vibrato only, or nothing.
    public func keeping(_ snap: ExpressionSnap) -> NoteExpression? {
        switch snap {
        case .bendsAndVibrato: isEmpty ? nil : self
        case .vibratoOnly: vibrato.map { NoteExpression(vibrato: $0) }
        case .flat: nil
        }
    }
}

extension CompiledNote {
    /// Cuts the note's expression where its start was cut (`ticks` after its written start), so a
    /// note that begins inside a clip or an exported range bends from the right place.
    public mutating func cropExpression(by ticks: Int) {
        guard ticks > 0, let expression else { return }
        self.expression = expression.cropped(by: ticks)
    }
}
