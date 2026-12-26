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

// MARK: - 60 · Doubles and the extra clips a vocal track adds to its lane (architect A3; group H)

public extension DoubleSettings {
    /// Typical artificial double: 11 cents of wander, 22 ms of delay (architect A1.3: 8–15, 15–30).
    static let defaultCents = 11.0
    static let defaultDelayMs = 22.0
    /// The studio's one "Doubling" slider (design §3.4), 0…1: the copies' level (−24…−3 dB) and how
    /// wide they sit. Zero = no double (nil).
    static func artificial(amount: Double) -> DoubleSettings? {
        let amount = max(0, min(1, amount))
        guard amount > 0 else { return nil }
        return DoubleSettings(mode: .artificial, cents: defaultCents, delayMs: defaultDelayMs, width: 0.3 + 0.6 * amount, gainDB: -24 + 21 * amount)
    }
    /// The slider position of these settings.
    var amount: Double { max(0, min(1, ((gainDB ?? -6) + 24) / 21)) }
}

/// 60 · A clip that a vocal track's harmonies or double add to its lane. Group V maps it to
/// `LGAudioClip2` in `AudioTrackKernel` (pan, ADT detune and delay, seed); group K plays it.
public struct VocalExtraClip: Equatable, Sendable {
    public enum Kind: String, Sendable { case harmony, artificialDouble, realDouble }
    public var kind: Kind
    public var lane: Int
    /// A harmony render's take id, or the take the double plays.
    public var assetID: UUID
    /// Ticks from the start of the submitted range, and seconds into the take.
    public var startTick: Double, endTick: Double, offset: Double
    public var gainDB: Double, pan: Double
    public var fadeIn: Double, fadeOut: Double
    /// ADT: 0 = off. The seed is the copy's identity, so live equals export even after a seek.
    public var adtCents: Double, adtDelayMs: Double
    public var seed: UInt64
}

public enum VocalExtras {
    /// A rendered harmony line: the take it plays and where.
    public struct HarmonyRender: Equatable, Sendable {
        public var takeID: UUID
        public var startTick: Int
        public var seconds: Double
        public init(takeID: UUID, startTick: Int, seconds: Double) { self.takeID = takeID; self.startTick = startTick; self.seconds = seconds }
    }

    /// Every extra clip of the song's vocal tracks over `range` (the whole song when nil): harmony
    /// renders (by line id) with the line's pan and gain, and doubles. Empty for a song without them.
    public static func clips(_ project: Project, harmonies: [UUID: HarmonyRender] = [:], range: Range<Int>? = nil) -> [VocalExtraClip] {
        let range = range ?? 0..<project.length
        var result: [VocalExtraClip] = []
        func add(_ kind: VocalExtraClip.Kind, lane: Int, asset: UUID, start: Int, end: Int, offset: Double, gain: Double, pan: Double,
                 cents: Double = 0, delay: Double = 0, seed: UInt64 = 0) {
            // 84: a pass that began after its group has nothing before its first tick (`AudioComp.placed` trims the comp the same way); the
            // kernel refuses a clip from before the file, and with it every recorded track.
            let late = offset < 0 ? Int(AudioTrackEditing.exactTicks(seconds: -offset, bpm: project.bpm).rounded(.up)) : 0
            let start = start + late, offset = max(0, offset + AudioTrackEditing.seconds(ticks: late, bpm: project.bpm))
            guard end > range.lowerBound, start < range.upperBound, end > start else { return }
            let from = max(start, range.lowerBound), to = min(end, range.upperBound)
            let skipped = AudioTrackEditing.seconds(ticks: from - start, bpm: project.bpm)
            result.append(VocalExtraClip(kind: kind, lane: lane, assetID: asset, startTick: Double(from - range.lowerBound), endTick: Double(to - range.lowerBound),
                                         offset: offset + skipped, gainDB: gain, pan: max(-1, min(1, pan)), fadeIn: from == start ? 0.01 : 0, fadeOut: to == end ? 0.01 : 0,
                                         adtCents: cents, adtDelayMs: delay, seed: seed))
        }
        for (lane, track) in (project.audioTracks ?? []).prefix(AudioTrackEditing.kernelLanes).enumerated() {
            for line in track.harmonies ?? [] where line.muted != true {
                guard let render = harmonies[line.id] else { continue }
                let end = render.startTick + AudioTrackEditing.ticks(seconds: render.seconds, bpm: project.bpm)
                add(.harmony, lane: lane, asset: render.takeID, start: render.startTick, end: min(end, project.length), offset: 0, gain: line.gainDB ?? -4, pan: line.pan ?? 0)
            }
            guard let double = track.double else { continue }
            let width = double.width ?? 0.6, gain = double.gainDB ?? -6
            switch double.mode {
            case .artificial:
                for span in SungLine.spans(project, track: track) {
                    for side in [-1.0, 1.0] {
                        let seed = StableID.seed("double|\(track.id.uuidString)|\(span.assetID.uuidString)|\(span.start)|\(side)")
                        let delay = (double.delayMs ?? DoubleSettings.defaultDelayMs) * (side < 0 ? 1 : 0.8)
                        add(.artificialDouble, lane: lane, asset: span.assetID, start: span.start, end: span.end, offset: span.offset, gain: gain, pan: side * width,
                            cents: double.cents ?? DoubleSettings.defaultCents, delay: delay, seed: seed)
                    }
                }
            case .real:
                guard let id = double.take else { continue }
                for group in track.takeGroups ?? [] {
                    guard let take = group.takes.first(where: { $0.id == id }) else { continue }
                    for segment in group.comp where segment.take != nil && segment.take != id {
                        let offset = take.offset + AudioTrackEditing.seconds(ticks: segment.start - group.start, bpm: project.bpm)
                        add(.realDouble, lane: lane, asset: take.assetID, start: segment.start, end: segment.end, offset: offset, gain: gain, pan: width)
                    }
                }
            }
        }
        return result
    }

    /// True when the track has a second take under the bars it records (a real double is possible).
    public static func canDoubleWithSecondTake(_ track: AudioTrack) -> Bool {
        (track.takeGroups ?? []).contains { $0.takes.filter { $0.muted != true }.count >= 2 }
    }
}
