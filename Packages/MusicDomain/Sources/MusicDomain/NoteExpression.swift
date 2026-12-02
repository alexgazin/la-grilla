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
