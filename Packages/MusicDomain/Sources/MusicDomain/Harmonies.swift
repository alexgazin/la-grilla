import Foundation

// MARK: - 60 · Harmonies and doubles of a vocal track (architect A3; group H)
//
// Harmonies are editable notes (`HarmonyLine`), written from the chord track by rules
// (`HarmonyWriter`) and rendered from the lead's own comped voice; they play as clips on the parent's
// stereo lane. A double is either artificial (a kernel ADT per clip, nothing rendered) or real (a
// second take from the comp, panned opposite). Step 0 holds the data and its limits.

public enum HarmonyInterval: String, Codable, CaseIterable, Sendable {
    case thirdAbove, thirdBelow, fifthAbove, fifthBelow, sixthAbove, octaveBelow, octaveAbove
    /// A line the musician drew note by note ("Your own line").
    case custom
}

public struct HarmonyNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Song ticks.
    public var tick: Int
    public var duration: Int
    public var pitch: Int
    /// The sung note it shadows.
    public var source: UUID?
    /// Edited notes survive "Rebuild".
    public var edited: Bool?
    public init(id: UUID = UUID(), tick: Int, duration: Int, pitch: Int, source: UUID? = nil, edited: Bool? = nil) {
        self.id = id; self.tick = tick; self.duration = duration; self.pitch = pitch; self.source = source; self.edited = edited
    }
}

public struct HarmonyLine: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var interval: HarmonyInterval
    public var notes: [HarmonyNote]
    /// −12…12 (±2 typical).
    public var formantSemitones: Double?
    /// 0…100 ms of seeded timing spread.
    public var spreadMs: Double?
    public var pan: Double?
    public var gainDB: Double?
    public var muted: Bool?
    public init(id: UUID = UUID(), interval: HarmonyInterval, notes: [HarmonyNote] = [], formantSemitones: Double? = nil, spreadMs: Double? = nil,
                pan: Double? = nil, gainDB: Double? = nil, muted: Bool? = nil) {
        self.id = id; self.interval = interval; self.notes = notes; self.formantSemitones = formantSemitones; self.spreadMs = spreadMs
        self.pan = pan; self.gainDB = gainDB; self.muted = muted
    }

    /// Lines a track keeps (architect A3, rule 5).
    public static let maximumLines = 3

    public func validate(songLength: Int) throws {
        guard notes.count <= 4_096, Set(notes.map(\.id)).count == notes.count else { throw MusicError.invalidProject }
        for note in notes {
            guard note.tick >= 0, note.duration > 0, note.tick + note.duration <= songLength, (0...127).contains(note.pitch) else { throw MusicError.invalidProject }
        }
        if let formant = formantSemitones { guard formant.isFinite, (-12...12).contains(formant) else { throw MusicError.invalidProject } }
        if let spread = spreadMs { guard spread.isFinite, (0...100).contains(spread) else { throw MusicError.invalidProject } }
        if let pan { guard pan.isFinite, (-1...1).contains(pan) else { throw MusicError.invalidProject } }
        if let gain = gainDB { guard gain.isFinite, (-60...12).contains(gain) else { throw MusicError.invalidProject } }
    }
}

public struct DoubleSettings: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case artificial, real }
    public var mode: Mode
    /// The real double's take (a `TakeRef.id` of the track's take groups).
    public var take: UUID?
    /// Artificial: detune 0…50 cents (8–15 typical) and delay 0…60 ms (15–30 typical).
    public var cents: Double?
    public var delayMs: Double?
    /// 0…1 stereo width.
    public var width: Double?
    public var gainDB: Double?
    public init(mode: Mode, take: UUID? = nil, cents: Double? = nil, delayMs: Double? = nil, width: Double? = nil, gainDB: Double? = nil) {
        self.mode = mode; self.take = take; self.cents = cents; self.delayMs = delayMs; self.width = width; self.gainDB = gainDB
    }
    public func validate() throws {
        if let cents { guard cents.isFinite, (0...50).contains(cents) else { throw MusicError.invalidProject } }
        if let delayMs { guard delayMs.isFinite, (0...60).contains(delayMs) else { throw MusicError.invalidProject } }
        if let width { guard width.isFinite, (0...1).contains(width) else { throw MusicError.invalidProject } }
        if let gainDB { guard gainDB.isFinite, (-60...12).contains(gainDB) else { throw MusicError.invalidProject } }
        guard mode == .real || take == nil else { throw MusicError.invalidProject }
    }
}
