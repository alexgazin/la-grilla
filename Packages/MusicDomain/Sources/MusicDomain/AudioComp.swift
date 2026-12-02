import Foundation

// MARK: - 60 · Takes and comping (architect A1.5; group V)
//
// Non-destructive take groups: every loop pass or punch pass is a take, and the comp is a list of
// tick ranges mapped to takes, flattened into kernel clips with 10 ms equal-power crossfades. Punch-in
// is a comp (old material, the punched pass, old material). Every gesture is one undo. Step 0 holds
// the data and its limits; group V writes the flatten (`AudioComp.kernelClips`) and the gestures.

/// One recorded pass inside a take group.
public struct TakeRef: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var assetID: UUID
    /// Seconds into the file where this pass starts (the recording latency already skipped).
    public var offset: Double
    /// 1, 2, 3… as the musician sees them.
    public var number: Int
    public var label: String?
    public var muted: Bool?
    public init(id: UUID = UUID(), assetID: UUID, offset: Double, number: Int, label: String? = nil, muted: Bool? = nil) {
        self.id = id; self.assetID = assetID; self.offset = offset; self.number = number; self.label = label; self.muted = muted
    }
}

/// A tick range of the comp and the take it plays (nil = silence).
public struct CompSegment: Codable, Equatable, Sendable {
    public var start: Int
    public var end: Int
    public var take: UUID?
    public init(start: Int, end: Int, take: UUID?) { self.start = start; self.end = end; self.take = take }
}

public struct TakeGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The recorded range in song ticks (the loop region, or the punch range with its handles).
    public var start: Int
    public var length: Int
    public var takes: [TakeRef]
    public var comp: [CompSegment]
    /// Nil = 10 ms.
    public var crossfadeMs: Double?
    public init(id: UUID = UUID(), start: Int, length: Int, takes: [TakeRef] = [], comp: [CompSegment] = [], crossfadeMs: Double? = nil) {
        self.id = id; self.start = start; self.length = length; self.takes = takes; self.comp = comp; self.crossfadeMs = crossfadeMs
    }

    /// Takes a group keeps (architect A1.1).
    public static let maximumTakes = 32
    public static let defaultCrossfadeMs = 10.0

    /// Ranges inside the song, takes of recordings the song has, comp segments in order without
    /// overlap and inside the group, each naming one of its takes.
    public func validate(songLength: Int, assets: Set<UUID>) throws {
        guard start >= 0, length > 0, start + length <= songLength, takes.count <= Self.maximumTakes,
              Set(takes.map(\.id)).count == takes.count, comp.count <= 4_096 else { throw MusicError.invalidProject }
        for take in takes {
            guard assets.contains(take.assetID), take.offset.isFinite, take.offset >= 0, take.number > 0, (take.label?.count ?? 0) <= 40 else { throw MusicError.invalidProject }
        }
        let ids = Set(takes.map(\.id))
        var end = start
        for segment in comp {
            guard segment.start >= end, segment.end > segment.start, segment.end <= start + length, segment.take.map(ids.contains) ?? true else { throw MusicError.invalidProject }
            end = segment.end
        }
        if let crossfadeMs { guard crossfadeMs.isFinite, (0...100).contains(crossfadeMs) else { throw MusicError.invalidProject } }
    }
}

/// 60 · Comping helpers (group V).
public enum AudioComp {}
