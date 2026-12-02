import Foundation

// MARK: - 60 · Session players 2.0 (architect A7; group R)
//
// `SectionBacking.players` (nil = classic, no schema change, like 58's feel): complexity and intensity
// per role, fills, kit pieces, ghost notes, bass locked to the kick and room for the vocal. One
// deterministic pass in `Compiler.notes`, after `BackingRender` and before `shapeDrums`, only when some
// section has players; live and export share the compile. Old songs and new songs keep `nil` (manager
// decision D8): the player card turns them on, "Whole song" turns them on by itself
// (`SessionPlayers.band`, `SessionPlayers.turnOn(in:)`).
//
// Neutral is classic: both axes at 0.5 ("as before"), no fills setting ("Some" on the card: the parts'
// own transitions only), no kit pieces, no ghost or kick lock setting and no room for the vocal play
// exactly the notes a classic song plays. The engine is in `SessionPlayersEngine.swift`.

/// The three session players: the drummer, the bassist and the accompanist (keys, guitar and strings
/// of the chord track). The raw values are the design's identifiers (`player.<role>`).
public enum PlayerRole: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case drums, bass, harmony
    public var id: String { rawValue }
    /// `Players.strings` key of the player's name.
    public var titleKey: String {
        switch self {
        case .drums: "Drummer"
        case .bass: "Bassist"
        case .harmony: "Accompanist"
        }
    }
    /// The track role this player plays.
    public var trackRole: TrackRole {
        switch self {
        case .drums: .drums
        case .bass: .bass
        case .harmony: .harmony
        }
    }
    /// The player of a track role (melody tracks have none: they are the song's own line).
    public init?(trackRole: TrackRole) {
        switch trackRole {
        case .drums: self = .drums
        case .bass: self = .bass
        case .harmony: self = .harmony
        default: return nil
        }
    }
    /// The 59 family cover the card shows.
    public var artwork: String {
        switch self {
        case .drums: "family-drum-kit"
        case .bass: "family-bass"
        case .harmony: "family-keys"
        }
    }
}

/// 0…1 each; 0.5 is the 58 behaviour.
public struct PlayerAxes: Codable, Equatable, Hashable, Sendable {
    public var complexity: Double
    public var intensity: Double
    /// The bassist's and the accompanist's pickups into the next phrase (the drummer's fills are
    /// `SessionPlayers.fills`); nil = as written.
    public var fills: FillAmount?
    /// Whether this player makes room for the vocal; nil = as `SessionPlayers.vocalSpace` says.
    public var room: Bool?
    public init(complexity: Double = 0.5, intensity: Double = 0.5, fills: FillAmount? = nil, room: Bool? = nil) {
        self.complexity = complexity; self.intensity = intensity; self.fills = fills; self.room = room
    }
    public func validate() throws {
        guard complexity.isFinite, (0...1).contains(complexity), intensity.isFinite, (0...1).contains(intensity) else { throw MusicError.invalidProject }
    }

    /// Both axes "as before", no pickups and room as the part says.
    public static let neutral = PlayerAxes()

    /// The card's five detents: 0, 0.25, 0.5 ("as before"), 0.75 and 1.
    public static let detents: [Double] = [0, 0.25, 0.5, 0.75, 1]
    /// 1…5 for a value (the nearest detent).
    public static func detent(_ value: Double) -> Int { min(5, max(1, Int((min(1, max(0, value)) * 4).rounded()) + 1)) }
    /// The value of a detent 1…5.
    public static func value(detent: Int) -> Double { detents[min(4, max(0, detent - 1))] }

    /// True when the axes play exactly what a classic part plays.
    public var isNeutral: Bool { complexity == 0.5 && intensity == 0.5 && fills == nil }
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

/// The card's three-way "Fills" / "Pickups" choice: None, Some (as written: the parts' own
/// transitions; classic) and Often.
public enum PlayerFillChoice: Int, CaseIterable, Hashable, Sendable {
    case none = 0, some = 1, often = 2
    /// `Players.strings` key.
    public var titleKey: String {
        switch self {
        case .none: "None"
        case .some: "Some"
        case .often: "Often"
        }
    }
    /// What the card shows for a stored amount.
    public init(_ amount: FillAmount?) {
        switch amount {
        case .none?: self = .none
        case .some?, .many?: self = .often
        case .few?, nil: self = .some
        }
    }
    /// What the card stores: "Some" is classic (nil), "Often" a fill at the end of every 4-bar phrase.
    public var amount: FillAmount? {
        switch self {
        case .none: FillAmount.none
        case .some: nil
        case .often: FillAmount.some
        }
    }
}

/// The drummer's kit-piece chips: each turns a group of pads on or off.
public enum KitPiece: String, CaseIterable, Hashable, Sendable, Identifiable {
    case kick, snare, hat, ride, toms, perc
    public var id: String { rawValue }
    /// `Players.strings` key.
    public var titleKey: String {
        switch self {
        case .kick: "Kick"
        case .snare: "Snare"
        case .hat: "Hi-hat"
        case .ride: "Ride"
        case .toms: "Toms"
        case .perc: "Percussion"
        }
    }
    /// Pads 0 kick, 1 snare, 2 closed hat, 3 open hat, 4 clap, 5 rim, 6–8 toms, 9 crash, 10 ride, 11–15 percussion.
    public var pads: [Int] {
        switch self {
        case .kick: [0]
        case .snare: [1, 4, 5]
        case .hat: [2, 3]
        case .ride: [9, 10]
        case .toms: [6, 7, 8]
        case .perc: [11, 12, 13, 14, 15]
        }
    }
}

public struct SessionPlayers: Codable, Equatable, Hashable, Sendable {
    public var drums: PlayerAxes?
    public var bass: PlayerAxes?
    public var keys: PlayerAxes?
    /// The drummer's fills.
    public var fills: FillSettings?
    /// Pads that play (nil = all).
    public var kitPieces: [Int]?
    public var ghostNotes: Bool?
    public var bassLocksKick: Bool?
    public var vocalSpace: VocalSpace?
    /// Roles made into notes ("Make notes"): their part now lives on a note track, so the player no
    /// longer plays it here. Nil = none.
    public var frozen: [PlayerRole]?
    public init(drums: PlayerAxes? = nil, bass: PlayerAxes? = nil, keys: PlayerAxes? = nil, fills: FillSettings? = nil, kitPieces: [Int]? = nil,
                ghostNotes: Bool? = nil, bassLocksKick: Bool? = nil, vocalSpace: VocalSpace? = nil, frozen: [PlayerRole]? = nil) {
        self.drums = drums; self.bass = bass; self.keys = keys; self.fills = fills; self.kitPieces = kitPieces
        self.ghostNotes = ghostNotes; self.bassLocksKick = bassLocksKick; self.vocalSpace = vocalSpace; self.frozen = frozen
    }

    public func validate() throws {
        try drums?.validate(); try bass?.validate(); try keys?.validate(); try fills?.validate()
        if let pieces = kitPieces { guard Set(pieces).count == pieces.count, pieces.allSatisfy({ (0..<16).contains($0) }) else { throw MusicError.invalidProject } }
        if let frozen { guard !frozen.isEmpty, Set(frozen).count == frozen.count else { throw MusicError.invalidProject } }
    }

    /// The hook `Compiler.notes` calls when some section has players: the compiled notes (absolute
    /// song ticks, before `shapeDrums`) played by the session players of each section. Deterministic
    /// (seeded by `FeelDice`), so live equals export. Vocal space reads `AudioTrackEditing.vocalSpans(project)`.
    public static func apply(_ notes: [CompiledNote], project: Project) -> [CompiledNote] {
        SessionPlayersEngine.apply(notes, project: project, vocalSpans: AudioTrackEditing.vocalSpans(project))
    }

    /// The same pass with the vocal's spans given (tests and previews).
    public static func apply(_ notes: [CompiledNote], project: Project, vocalSpans: [Range<Int>]) -> [CompiledNote] {
        SessionPlayersEngine.apply(notes, project: project, vocalSpans: vocalSpans)
    }

    // MARK: Reading and writing one player

    /// The player's axes (neutral when unset).
    public func axes(_ role: PlayerRole) -> PlayerAxes {
        switch role {
        case .drums: drums ?? .neutral
        case .bass: bass ?? .neutral
        case .harmony: keys ?? .neutral
        }
    }

    public mutating func setAxes(_ axes: PlayerAxes?, for role: PlayerRole) {
        switch role {
        case .drums: drums = axes
        case .bass: bass = axes
        case .harmony: keys = axes
        }
    }

    /// The player's fills (drummer) or pickups (bassist, accompanist); nil = as written.
    public func fillAmount(_ role: PlayerRole) -> FillAmount? {
        role == .drums ? fills?.amount : axes(role).fills
    }

    public mutating func setFillAmount(_ amount: FillAmount?, for role: PlayerRole) {
        if role == .drums {
            if let amount { var settings = fills ?? FillSettings(amount: amount); settings.amount = amount; fills = settings } else { fills = nil }
        } else {
            var value = axes(role); value.fills = amount; setAxes(value, for: role)
        }
    }

    /// Whether the player makes room for the vocal here.
    public func makesRoom(_ role: PlayerRole) -> Bool {
        axes(role).room ?? (vocalSpace == .gentle || vocalSpace == .strong)
    }

    /// How much the player thins out under the vocal; nil when it does not make room.
    public func roomStrength(_ role: PlayerRole) -> VocalSpace? {
        guard makesRoom(role), frozen?.contains(role) != true else { return nil }
        return vocalSpace == .strong ? .strong : .gentle
    }

    public mutating func setRoom(_ on: Bool, for role: PlayerRole) {
        var value = axes(role)
        let follows = vocalSpace == .gentle || vocalSpace == .strong
        value.room = on == follows ? nil : on
        setAxes(value, for: role)
    }

    /// True when this player plays exactly what a classic part plays.
    public func isNeutral(_ role: PlayerRole) -> Bool {
        guard axes(role).isNeutral, roomStrength(role) == nil, frozen?.contains(role) != true else { return false }
        switch role {
        case .drums: return fills == nil && kitPieces == nil && ghostNotes == nil
        case .bass: return bassLocksKick == nil
        case .harmony: return true
        }
    }

    /// This player's settings taken from `other` (the card's "Same as the song").
    public mutating func copy(_ role: PlayerRole, from other: SessionPlayers) {
        setAxes(other.axes(role) == .neutral ? nil : other.axes(role), for: role)
        switch role {
        case .drums: fills = other.fills; kitPieces = other.kitPieces; ghostNotes = other.ghostNotes
        case .bass: bassLocksKick = other.bassLocksKick
        case .harmony: break
        }
    }

    /// This player back to as before (the card's "As before"); a part made into notes stays notes.
    public mutating func reset(_ role: PlayerRole) {
        copy(role, from: SessionPlayers())
        if roomStrength(role) != nil { var value = axes(role); value.room = false; setAxes(value, for: role) }
    }

    /// The most common settings of this player among `sections` (ties: the earliest part).
    public static func songValue(_ role: PlayerRole, in sections: [Section]) -> SessionPlayers {
        let candidates = sections.map { $0.backing?.players ?? SessionPlayers() }.map { players -> SessionPlayers in
            var only = SessionPlayers(); only.copy(role, from: players); return only
        }
        var best = SessionPlayers(), count = 0
        for candidate in candidates {
            let seen = candidates.filter { $0 == candidate }.count
            if seen > count { best = candidate; count = seen }
        }
        return best
    }

    /// True when a song has something to make room for: a vocal span, a recording or a melody with notes.
    public static func hasVoiceOrMelody(_ project: Project) -> Bool {
        if !AudioTrackEditing.vocalSpans(project).isEmpty { return true }
        if (project.audioTracks ?? []).contains(where: { !$0.clips.isEmpty }) { return true }
        return project.tracks.contains { track in
            track.role == .melody && track.clips.contains { clip in clip.muted != true && !(project.patterns.first { $0.id == clip.patternID }?.notes ?? []).isEmpty }
        }
    }

    /// Nil when every player is neutral (the part is classic again), else these players with unset
    /// neutral axes removed.
    public var stored: SessionPlayers? {
        var copy = self
        for role in PlayerRole.allCases where copy.axes(role) == .neutral { copy.setAxes(nil, for: role) }
        if copy.vocalSpace == .off { copy.vocalSpace = nil }
        if copy.frozen?.isEmpty == true { copy.frozen = nil }
        return copy == SessionPlayers() ? nil : copy
    }

    /// The band "Whole song" and `--players-defaults=60` start a song with: every player as before,
    /// a fill at the end of every 8-bar phrase and gentle room for the vocal.
    public static let band = SessionPlayers(drums: .neutral, bass: .neutral, keys: .neutral, fills: FillSettings(amount: .few), vocalSpace: .gentle)

    /// Gives every part without players the band (one edit for the caller). Returns how many parts changed.
    @discardableResult
    public static func turnOn(in project: inout Project, players: SessionPlayers = .band) -> Int {
        var changed = 0
        for index in project.sections.indices where project.sections[index].backing?.players == nil {
            var backing = project.sections[index].backing ?? SectionBacking()
            backing.players = players
            project.sections[index].backing = backing.stored
            changed += 1
        }
        return changed
    }

    /// Sets (or clears) a part's players, keeping classic parts storing nothing.
    public static func set(_ players: SessionPlayers?, sectionIDs: [UUID], in project: inout Project) throws {
        for id in sectionIDs {
            guard let index = project.sections.firstIndex(where: { $0.id == id }) else { throw MusicError.invalidProject }
            var backing = project.sections[index].backing ?? SectionBacking()
            backing.players = players?.stored
            project.sections[index].backing = backing.stored
        }
        try project.validate()
    }

    /// Changes one thing about the players of some parts (one edit for the caller); a part whose
    /// players all come back to neutral returns to classic.
    public static func update(_ sectionIDs: [UUID], in project: inout Project, _ change: (inout SessionPlayers) -> Void) throws {
        for id in sectionIDs {
            guard let index = project.sections.firstIndex(where: { $0.id == id }) else { throw MusicError.invalidProject }
            var backing = project.sections[index].backing ?? SectionBacking()
            var players = backing.players ?? SessionPlayers()
            change(&players)
            backing.players = players.stored
            project.sections[index].backing = backing.stored
        }
        try project.validate()
    }
}
