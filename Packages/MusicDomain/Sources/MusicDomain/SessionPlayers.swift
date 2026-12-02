import Foundation

// MARK: - 60 · Session players 2.0 (architect A7; group R)
//
// `SectionBacking.players` (nil = classic, no schema change, like 58's feel): complexity and intensity
// per role, fills, kit pieces, ghost notes, bass locked to the kick and room for the vocal. One
// deterministic pass in `Compiler.notes`, after `BackingRender` and before `shapeDrums`, only when some
// section has players; live and export share the compile. Old songs and new songs keep `nil` (manager
// decision D8): the player card turns them on, "Whole song" turns them on by itself.

/// 0…1 each; 0.5 is the 58 behaviour.
public struct PlayerAxes: Codable, Equatable, Hashable, Sendable {
    public var complexity: Double
    public var intensity: Double
    public init(complexity: Double = 0.5, intensity: Double = 0.5) { self.complexity = complexity; self.intensity = intensity }
    public func validate() throws {
        guard complexity.isFinite, (0...1).contains(complexity), intensity.isFinite, (0...1).contains(intensity) else { throw MusicError.invalidProject }
    }
}

public enum FillAmount: String, Codable, CaseIterable, Hashable, Sendable { case none, few, some, many }

public struct FillSettings: Codable, Equatable, Hashable, Sendable {
    public var amount: FillAmount
    /// 0…1: 8th snare → 16th roll → tom run → kick-snare-tom.
    public var complexity: Double?
    /// 1, 2 or 4 beats.
    public var beats: Int?
    public init(amount: FillAmount, complexity: Double? = nil, beats: Int? = nil) { self.amount = amount; self.complexity = complexity; self.beats = beats }
    public func validate() throws {
        if let complexity { guard complexity.isFinite, (0...1).contains(complexity) else { throw MusicError.invalidProject } }
        if let beats { guard [1, 2, 4].contains(beats) else { throw MusicError.invalidProject } }
    }
}

/// How much the players thin out while the voice sings.
public enum VocalSpace: String, Codable, CaseIterable, Hashable, Sendable { case off, gentle, strong }

public struct SessionPlayers: Codable, Equatable, Hashable, Sendable {
    public var drums: PlayerAxes?
    public var bass: PlayerAxes?
    public var keys: PlayerAxes?
    public var fills: FillSettings?
    /// Pads that play (nil = all).
    public var kitPieces: [Int]?
    public var ghostNotes: Bool?
    public var bassLocksKick: Bool?
    public var vocalSpace: VocalSpace?
    public init(drums: PlayerAxes? = nil, bass: PlayerAxes? = nil, keys: PlayerAxes? = nil, fills: FillSettings? = nil, kitPieces: [Int]? = nil,
                ghostNotes: Bool? = nil, bassLocksKick: Bool? = nil, vocalSpace: VocalSpace? = nil) {
        self.drums = drums; self.bass = bass; self.keys = keys; self.fills = fills; self.kitPieces = kitPieces
        self.ghostNotes = ghostNotes; self.bassLocksKick = bassLocksKick; self.vocalSpace = vocalSpace
    }

    public func validate() throws {
        try drums?.validate(); try bass?.validate(); try keys?.validate(); try fills?.validate()
        if let pieces = kitPieces { guard Set(pieces).count == pieces.count, pieces.allSatisfy({ (0..<16).contains($0) }) else { throw MusicError.invalidProject } }
    }

    /// The hook `Compiler.notes` calls when some section has players: the compiled notes (absolute
    /// song ticks, before `shapeDrums`) played by the session players of each section. Deterministic
    /// (seeded by `FeelDice`), so live equals export. Step 0: returns `notes` unchanged; group R fills
    /// it. Vocal space reads `AudioTrackEditing.vocalSpans(project)`.
    public static func apply(_ notes: [CompiledNote], project: Project) -> [CompiledNote] {
        notes
    }
}
