import Foundation
import AudioDSP

// MARK: - 61 · AUv3 instruments played live (BUILD61_ARCHITECT §A3.1, §A3.3–A3.6; group U owns this file)
//
// `Track.instrumentPlugin` makes a track play an AUv3 instrument through a hosted slot in the kernel (group A's
// `GrillaHosted.h`); the track keeps its notes, and its built-in sound (`studioSound`, `synth`, the palette) stays the
// stand-in where the plug-in is missing or not live yet. `Track.pluginFreeze` keeps the plug-in's rendered sound in the
// song ("Keep the plugin's sound in the song"), stamped with what it was rendered from; a different stamp shows
// "Update". Exports render the same graph with offline instances through `HostedInstrumentRendering` (the app's
// `PluginInstrumentOffline`, registered in `HostedInstrumentRenderers`); nil = today's path.
//
// Where a plug-in track is not live (not installed here, still loading, crashed, the kernel cannot host it), the song
// plays `PluginInstrumentEditing.playback`: the frozen sound on a lane of its own when it is current and its recording
// is loaded, else the track's built-in sound. A song without plug-in instruments comes back unchanged, so classic songs
// render bit-identically. Everything here is pure and tested on Linux; the units themselves are app code.

/// The audio a frozen plug-in track plays where the plug-in is missing, and what it was rendered from.
public struct FrozenSound: Codable, Equatable, Sendable {
    /// An `AudioAssetRecord` of the song (origin `.plugin`).
    public var assetID: UUID
    /// A stamp of the notes and the plug-in state it was rendered from; a different stamp shows "Update".
    public var stamp: String
    public var renderedAt: Date?
    public init(assetID: UUID, stamp: String, renderedAt: Date? = nil) { self.assetID = assetID; self.stamp = stamp; self.renderedAt = renderedAt }
}

/// What an offline render needs to play plug-in tracks (the app's offline AU instances). Called on the export's
/// task: attach every hosted track to `kernel` (`lg_hosted_attach` with an offline render function) before the first
/// block and detach after the last. Returns the plug-ins that played ("Model D · Moog") for `RenderReceipt.plugins`.
public protocol HostedInstrumentRendering: Sendable {
    func attach(_ project: Project, kernel: OpaquePointer, sampleRate: Double) async throws -> [String]
    func detach(kernel: OpaquePointer)
    /// The plug-in tracks this renderer can play (installed and opening on this device). The others play their
    /// frozen sound or their built-in sound (`PluginInstrumentEditing.playback`). Asked before the song is submitted.
    func playable(_ project: Project) async -> Set<UUID>
}

public extension HostedInstrumentRendering {
    func playable(_ project: Project) async -> Set<UUID> { Set(project.tracks.filter { $0.instrumentPlugin != nil }.map(\.id)) }
}

/// The renderer exports use when their caller passes none (`OfflineRenderer.render(…, hosted: nil)`): the app registers
/// its offline AU host once, so every render (WAV, stems, A/B, the room) plays the same plug-ins. Nil on Linux and in
/// tests: plug-in tracks then play their frozen or built-in sound.
public enum HostedInstrumentRenderers {
    private final class Storage: @unchecked Sendable {
        let lock = NSLock()
        var renderer: (any HostedInstrumentRendering)?
    }
    private static let storage = Storage()

    public static var standard: (any HostedInstrumentRendering)? {
        get { storage.lock.lock(); defer { storage.lock.unlock() }; return storage.renderer }
        set { storage.lock.lock(); storage.renderer = newValue; storage.lock.unlock() }
    }
}

/// Plug-in instrument limits and messages (worded in the Plugins table).
public enum PluginInstrumentError: Error, LocalizedError, Equatable {
    case tooManyTracks, notAnInstrument, stateTooLarge, freezeTooLong
    public var errorDescription: String? {
        switch self {
        case .tooManyTracks:
            return String(format: Self.text("Up to %@ tracks can play plug-ins. Remove one first."), String(PluginInstrumentEditing.maximumTracks))
        case .notAnInstrument: return Self.text("This plugin is an effect, not an instrument.")
        case .stateTooLarge: return Self.text("The plugin's settings are over 2 MB, so they stay in this session only.")
        case .freezeTooLong: return Self.text("A frozen sound can be up to 10 minutes long.")
        }
    }
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Plugins", bundle: .main, value: key, comment: "Plug-in instruments") }
}

public extension PluginReference {
    /// "aumu-samp-appl": the component in identifiers (`sound-bank.row.plugin.<component>`) and settings keys, its
    /// four-character codes trimmed of spaces ("dls " → "dls").
    var componentKey: String {
        [type, subtype, manufacturer].map { code in
            let text = PluginReference.fourCC(code).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? "_" : text
        }.joined(separator: "-")
    }
    /// "Model D · Moog".
    var title: String { maker.isEmpty ? name : name + " · " + maker }
}

public enum PluginInstrumentEditing {
    /// Tracks with a live plug-in (manager decision D5); the interface recommends 2 on A13 iPhones.
    public static let maximumTracks = 4
    public static let recommendedOnA13 = 2

    /// The 61 track fields: an instrument plug-in of kind `.instrument` (≤ 2 MB state), at most 4 of them, and a
    /// frozen sound whose recording is in the song.
    public static func validate(_ project: Project) throws {
        let hosted = project.tracks.filter { $0.instrumentPlugin != nil }
        guard hosted.count <= maximumTracks, hosted.count <= Int(LG_HOSTED_SLOTS) else { throw MusicError.invalidProject }
        for track in hosted {
            guard let plugin = track.instrumentPlugin, plugin.kind == .instrument else { throw MusicError.invalidProject }
            try plugin.validate()
        }
        for track in project.tracks {
            guard let frozen = track.pluginFreeze else { continue }
            guard !frozen.stamp.isEmpty, frozen.stamp.count <= 128, (project.audioAssets ?? []).contains(where: { $0.id == frozen.assetID }),
                  frozen.renderedAt.map({ $0.timeIntervalSinceReferenceDate.isFinite }) ?? true else { throw MusicError.invalidProject }
        }
    }

    /// The A13 iPhones (iPhone 11, 11 Pro, 11 Pro Max, SE 2nd generation) by their hardware identifier.
    public static let a13Machines: Set<String> = ["iPhone12,1", "iPhone12,3", "iPhone12,5", "iPhone12,8"]
    /// Plug-in tracks that play comfortably on `machine` (`utsname.machine`): 2 on A13, else all 4.
    public static func recommendedTracks(machine: String) -> Int { a13Machines.contains(machine) ? recommendedOnA13 : maximumTracks }

    /// The kernel identity of a track (the FNV-1a key the live layout and `lg_hosted_attach` use).
    public static func kernelIdentity(of trackID: UUID) -> UInt64 { TrackFeel.identity(of: trackID) }

    // MARK: Editing

    /// Puts an instrument plug-in on a track, replacing the one there (its built-in sound stays as the stand-in).
    /// A fifth plug-in track throws `tooManyTracks`; the song becomes schema 18.
    public static func assign(_ plugin: PluginReference, to trackID: UUID, in project: inout Project) throws {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { throw MusicError.invalidProject }
        guard plugin.kind == .instrument else { throw PluginInstrumentError.notAnInstrument }
        guard (plugin.state?.count ?? 0) <= PluginReference.maximumState else { throw PluginInstrumentError.stateTooLarge }
        try plugin.validate()
        let others = project.tracks.indices.filter { $0 != index && project.tracks[$0].instrumentPlugin != nil }.count
        guard others < maximumTracks, others < Int(LG_HOSTED_SLOTS) else { throw PluginInstrumentError.tooManyTracks }
        var made = plugin
        if let current = project.tracks[index].instrumentPlugin, current.sameUnit(as: plugin) { made.id = current.id } else { made.id = UUID() }
        made.bypassed = nil
        project.tracks[index].instrumentPlugin = made
        project.normalizeSchema()
    }

    /// Takes the plug-in off a track: its built-in sound plays again, the frozen sound and its recording go.
    public static func remove(from trackID: UUID, in project: inout Project) {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { return }
        project.tracks[index].instrumentPlugin = nil
        project.tracks[index].pluginFreeze = nil
        AudioTrackEditing.removeUnusedTakes(&project)
        AudioTrackEditing.normalize(&project)
    }

    /// The unit's settings after its screen closes (one edit, one Undo). Over 2 MB throws `stateTooLarge`: the
    /// plug-in keeps them for the session only.
    public static func setState(_ state: Data?, of trackID: UUID, in project: inout Project) throws {
        guard (state?.count ?? 0) <= PluginReference.maximumState else { throw PluginInstrumentError.stateTooLarge }
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }), project.tracks[index].instrumentPlugin != nil else { return }
        project.tracks[index].instrumentPlugin!.state = state
    }

    // MARK: Freeze ("Keep the plugin's sound in the song")

    /// The note a frozen render plays: seconds at the song's tempo; drum hits as their GM notes (as MIDI out sends).
    public struct FreezeNote: Equatable, Sendable {
        public let start: Double, end: Double
        public let pitch: Int, velocity: Int
        public init(start: Double, end: Double, pitch: Int, velocity: Int) { self.start = start; self.end = end; self.pitch = pitch; self.velocity = velocity }
    }

    /// The track's notes as live playback performs them (the feel included), over the whole song.
    public static func freezeNotes(_ project: Project, track trackID: UUID) -> [FreezeNote] {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }), project.length > 0 else { return [] }
        let secondsPerTick = 60 / (project.bpm * Double(ppq))
        return PlaybackFeel.performed(project, range: 0..<project.length).filter { $0.track == index }
            .map { note in
                let pitch = note.pad >= 0 ? Compiler.drumMap[note.pad % Compiler.drumMap.count] : note.pitch
                return FreezeNote(start: Double(note.tick) * secondsPerTick, end: Double(note.tick + max(1, note.duration)) * secondsPerTick,
                                  pitch: max(0, min(127, pitch)), velocity: max(1, min(127, note.velocity)))
            }
            .sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
    }

    /// How long a frozen render runs: the song plus `tail` seconds (the plug-in's release), at most 600 s.
    public static func freezeSeconds(_ project: Project, tail: Double = 2) -> Double {
        min(AudioAssetRecord.audio2MaximumDuration - 0.25, AudioTrackEditing.seconds(ticks: project.length, bpm: project.bpm) + max(0, min(10, tail.isFinite ? tail : 2)))
    }

    /// A stamp of what a frozen sound was rendered from: the performed notes, the tempo, the length, the plug-in and its
    /// settings. Nil when the track has no plug-in.
    public static func stamp(_ project: Project, track trackID: UUID) -> String? {
        guard let track = project.tracks.first(where: { $0.id == trackID }), let plugin = track.instrumentPlugin else { return nil }
        var notes = FNV()
        notes.add(project.bpm.bitPattern); notes.add(UInt64(project.length))
        for note in freezeNotes(project, track: trackID) {
            notes.add(note.start.bitPattern); notes.add(note.end.bitPattern); notes.add(UInt64(note.pitch << 8 | note.velocity))
        }
        var unit = FNV()
        unit.add(UInt64(plugin.type)); unit.add(UInt64(plugin.subtype)); unit.add(UInt64(plugin.manufacturer))
        for byte in plugin.state ?? Data() { unit.add(byte: byte) }
        return "v1-" + notes.hex + "-" + unit.hex
    }

    public enum FreezeState: Equatable, Sendable { case none, current, stale }
    /// "Keep the plugin's sound": off, current, or out of date after edits ("Update").
    public static func freezeState(_ project: Project, track trackID: UUID) -> FreezeState {
        guard let track = project.tracks.first(where: { $0.id == trackID }), let frozen = track.pluginFreeze else { return .none }
        return stamp(project, track: trackID) == frozen.stamp ? .current : .stale
    }

    /// Keeps a rendered sound (an `.plugin` recording) with the track, replacing the previous one.
    public static func freeze(_ record: AudioAssetRecord, track trackID: UUID, stamp: String, renderedAt: Date? = nil, in project: inout Project) throws {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }), project.tracks[index].instrumentPlugin != nil,
              record.origin == .plugin, !stamp.isEmpty, stamp.count <= 128 else { throw MusicError.invalidProject }
        try record.validate()
        guard record.duration <= AudioAssetRecord.audio2MaximumDuration else { throw PluginInstrumentError.freezeTooLong }
        var assets = (project.audioAssets ?? []).filter { $0.id != record.id }
        guard assets.count < AudioTrackEditing.maximumTakes else { throw AudioTrackError.tooManyTakes }
        assets.append(record)
        project.audioAssets = assets
        project.tracks[index].pluginFreeze = FrozenSound(assetID: record.id, stamp: stamp, renderedAt: renderedAt)
        AudioTrackEditing.removeUnusedTakes(&project)
        AudioTrackEditing.normalize(&project)
    }

    /// "Keep the plugin's sound" off: the recording goes with it.
    public static func unfreeze(track trackID: UUID, in project: inout Project) {
        guard let index = project.tracks.firstIndex(where: { $0.id == trackID }), project.tracks[index].pluginFreeze != nil else { return }
        project.tracks[index].pluginFreeze = nil
        AudioTrackEditing.removeUnusedTakes(&project)
        AudioTrackEditing.normalize(&project)
    }

    /// The recordings frozen plug-in tracks keep (loaded with the song's takes so they can play).
    public static func frozenAssets(_ project: Project) -> Set<UUID> { Set(project.tracks.compactMap { $0.pluginFreeze?.assetID }) }

    // MARK: Playback where the plug-in is not live

    /// The lane a frozen sound plays on while its plug-in is not live: a stable id derived from the track's, so an
    /// isolated stem of the track finds it.
    public static func frozenLaneID(for trackID: UUID) -> UUID {
        var bytes = trackID.uuid
        withUnsafeMutableBytes(of: &bytes) { raw in for index in raw.indices { raw[index] ^= 0x5A } }
        return UUID(uuid: bytes)
    }

    /// What plays where a plug-in track is not live (`live` holds the tracks whose plug-in plays now): the frozen sound
    /// on a lane of its own when it is current and `hasRecording` says its recording is loaded (the MIDI track is then
    /// muted, the lane takes its gain, pan, mute and solo), else the track's built-in sound (no change). A song without
    /// plug-in instruments comes back unchanged.
    public static func playback(_ project: Project, live: Set<UUID>, hasRecording: (UUID) -> Bool) -> Project {
        guard project.tracks.contains(where: { $0.instrumentPlugin != nil && $0.pluginFreeze != nil && !live.contains($0.id) }) else { return project }
        var result = project
        let assets = Dictionary((project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let songSeconds = AudioTrackEditing.seconds(ticks: project.length, bpm: project.bpm)
        for (index, track) in project.tracks.enumerated() {
            guard track.instrumentPlugin != nil, !live.contains(track.id), let frozen = track.pluginFreeze,
                  freezeState(project, track: track.id) == .current, let record = assets[frozen.assetID], hasRecording(record.id),
                  (result.audioTracks ?? []).count < AudioTrackEditing.maximumTracks, songSeconds > 0 else { continue }
            var lane = AudioTrack(name: track.displayName)
            lane.id = frozenLaneID(for: track.id)
            lane.gain = max(-61, min(6, track.gain)); lane.pan = max(-1, min(1, track.pan))
            lane.mute = track.mute; lane.solo = track.solo; lane.color = track.color
            lane.clips = [AudioClip(assetID: record.id, start: 0, offset: 0, duration: min(record.duration, songSeconds))]
            result.audioTracks = (result.audioTracks ?? []) + [lane]
            result.tracks[index].mute = true
            result.tracks[index].solo = false
        }
        if result.audioTracks != project.audioTracks { AudioTrackEditing.normalize(&result) }
        return result
    }

    /// A plug-in track whose plug-in does not play here, for the studio and export notices.
    public struct Absent: Equatable, Sendable, Identifiable {
        public var id: UUID { trackID }
        public let trackID: UUID
        public let trackName: String
        public let plugin: PluginReference
        /// The frozen sound plays (current and loaded); else the built-in sound.
        public let frozen: Bool
    }

    /// The plug-in tracks whose plug-in is not installed (`installed` holds component keys), with what they play.
    public static func absent(_ project: Project, installed: Set<String>, hasRecording: (UUID) -> Bool = { _ in true }) -> [Absent] {
        project.tracks.compactMap { track in
            guard let plugin = track.instrumentPlugin, !installed.contains(plugin.componentKey) else { return nil }
            let frozen = freezeState(project, track: track.id) == .current && track.pluginFreeze.map { hasRecording($0.assetID) } == true
            return Absent(trackID: track.id, trackName: track.displayName, plugin: plugin, frozen: frozen)
        }
    }

    /// FNV-1a 64 for stamps (stable across platforms and launches, unlike `Hasher`).
    struct FNV {
        private(set) var value: UInt64 = 14_695_981_039_346_656_037
        mutating func add(byte: UInt8) { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 }
        mutating func add(_ word: UInt64) { for shift in stride(from: 0, to: 64, by: 8) { add(byte: UInt8(truncatingIfNeeded: word >> UInt64(shift))) } }
        var hex: String { let text = String(value, radix: 16); return String(repeating: "0", count: 16 - text.count) + text }
    }
}

// MARK: - Latency (BUILD61_DESIGN §3.5)

/// The latency line: what the plug-in adds (the kernel's D: one sub-block plus the unit's latency), what the iPhone's
/// audio adds (output latency plus the I/O buffer), and the latency lab's touch-to-sound measurement when there is one.
public struct PluginLatency: Equatable, Sendable {
    public var pluginMilliseconds: Double
    public var deviceMilliseconds: Double
    public var measuredMilliseconds: Double?
    public init(pluginMilliseconds: Double, deviceMilliseconds: Double, measuredMilliseconds: Double? = nil) {
        self.pluginMilliseconds = max(0, pluginMilliseconds.isFinite ? pluginMilliseconds : 0)
        self.deviceMilliseconds = max(0, deviceMilliseconds.isFinite ? deviceMilliseconds : 0)
        self.measuredMilliseconds = measuredMilliseconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
    /// D in milliseconds for a unit with `latencyFrames` at `sampleRate`.
    public static func pluginMilliseconds(latencyFrames: Int, sampleRate: Double) -> Double {
        guard sampleRate > 0 else { return 0 }
        return Double(Int(LG_HOSTED_SUBBLOCK) + max(0, min(Int(LG_HOSTED_MAX_LATENCY), latencyFrames))) / sampleRate * 1000
    }
    public var totalMilliseconds: Double { pluginMilliseconds + deviceMilliseconds }
    public enum Verdict: Equatable, Sendable { case good, noticeable, hard }
    /// ≤ 20 ms good for playing live, 20–40 ms noticeable on fast parts, more is hard (record and listen back).
    public var verdict: Verdict { totalMilliseconds <= 20 ? .good : totalMilliseconds <= 40 ? .noticeable : .hard }
    /// "5.3", "16", "42": one decimal under 10 ms, whole milliseconds above.
    public static func text(_ milliseconds: Double, locale: Locale = .current) -> String {
        let value = max(0, milliseconds.isFinite ? milliseconds : 0)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = value < 10 ? 1 : 0
        return formatter.string(from: NSNumber(value: value)) ?? String(Int(value.rounded()))
    }
}

// MARK: - Slot health: the call check, crashes and overload (BUILD61_ARCHITECT §A3.5, §A3.6)

/// Watches one hosted slot from what its render function measured (calls, failures, slow calls, the call-time
/// histogram) and the kernel's overflow counter, read a few times a second on the control thread. It decides the
/// in-app call check that replaces the device gate (manager decision D10: p99 per call under 0.5 ms over the first
/// second of calls after a short warm-up, no failures; else fallback F1, the engine-level mix), a crash (the extension stopped: the unit's
/// instance was invalidated, or 32 failing calls in a row) and overload (most calls over half the sub-block for 2 s,
/// or rising overflows).
public struct HostedSlotHealth: Equatable, Sendable {
    public struct Reading: Equatable, Sendable {
        /// Seconds on a monotonic clock.
        public var time: Double
        public var calls: UInt64
        public var failures: UInt64
        public var consecutiveFailures: UInt64
        /// Calls slower than half a sub-block.
        public var slowCalls: UInt64
        /// The call-time histogram (`bucketMicroseconds` wide; the last bucket holds everything slower).
        public var histogram: [UInt64]
        /// `lg_overflows` of the live kernel.
        public var overflows: Int
        /// The last error the unit's render block returned (0 = none).
        public var lastStatus: Int32
        public init(time: Double, calls: UInt64, failures: UInt64 = 0, consecutiveFailures: UInt64 = 0, slowCalls: UInt64 = 0,
                    histogram: [UInt64] = [], overflows: Int = 0, lastStatus: Int32 = 0) {
            self.time = time; self.calls = calls; self.failures = failures; self.consecutiveFailures = consecutiveFailures
            self.slowCalls = slowCalls; self.histogram = histogram; self.overflows = overflows; self.lastStatus = lastStatus
        }
    }
    public enum Verdict: Equatable, Sendable { case checking, healthy, crashed, overloaded, switchToEngineMix }

    public static let bucketMicroseconds = 25.0
    public static let buckets = 41
    /// One second of sub-blocks at 48 kHz, measured after the first `warmUpCalls` (a unit's first calls warm its caches
    /// and, out of process, its connection).
    public static let gateCalls: UInt64 = 375
    public static let warmUpCalls: UInt64 = 64
    public static let gateP99Microseconds = 500.0
    public static let crashFailures: UInt64 = 32
    public static let overloadSeconds = 2.0
    /// `kAudioComponentErr_InstanceInvalidated`: the extension's process went away.
    public static let instanceInvalidated: Int32 = -66749

    /// True for the kernel path until the call check passed; false for the engine-level mix (nothing to check).
    public private(set) var checking: Bool
    private var previous: Reading?
    /// The meter when the warm-up ended (the check measures from here).
    private var baseline: Reading?
    private var slowSince: Double?
    private var overflowSince: Double?

    public init(checking: Bool = true) { self.checking = checking }

    /// The p-quantile (0…1) of a call-time histogram in microseconds (the upper edge of its bucket); nil when empty.
    public static func percentile(_ histogram: [UInt64], _ quantile: Double) -> Double? {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return nil }
        let wanted = UInt64((Double(total) * min(1, max(0, quantile))).rounded(.up))
        var seen: UInt64 = 0
        for (index, count) in histogram.enumerated() {
            seen += count
            if seen >= max(1, wanted) { return Double(index + 1) * bucketMicroseconds }
        }
        return Double(histogram.count) * bucketMicroseconds
    }

    /// The bucket a call of `microseconds` falls in.
    public static func bucket(microseconds: Double) -> Int {
        guard microseconds.isFinite, microseconds > 0 else { return 0 }
        return min(buckets - 1, Int(microseconds / bucketMicroseconds))
    }

    public mutating func update(_ reading: Reading) -> Verdict {
        defer { previous = reading }
        if reading.lastStatus == Self.instanceInvalidated || reading.consecutiveFailures >= Self.crashFailures { return .crashed }
        if checking, baseline == nil, reading.calls >= Self.warmUpCalls { baseline = reading }
        if checking, let start = baseline, reading.calls >= start.calls + Self.gateCalls {
            checking = false
            let measured = zip(reading.histogram, start.histogram + Array(repeating: 0, count: max(0, reading.histogram.count - start.histogram.count))).map { pair in pair.0 &- pair.1 }
            if reading.failures > start.failures || (Self.percentile(measured, 0.99) ?? 0) > Self.gateP99Microseconds { return .switchToEngineMix }
        }
        guard let previous, reading.time > previous.time else { return checking ? .checking : .healthy }
        let calls = reading.calls &- previous.calls, slow = reading.slowCalls &- previous.slowCalls
        if calls > 0, slow * 2 > calls { slowSince = slowSince ?? previous.time } else if calls > 0 { slowSince = nil }
        // Overflows that keep rising reading after reading (one quiet reading starts over).
        if reading.overflows > previous.overflows { overflowSince = overflowSince ?? previous.time } else { overflowSince = nil }
        if let since = slowSince, reading.time - since >= Self.overloadSeconds { slowSince = nil; return .overloaded }
        if let since = overflowSince, reading.time - since >= Self.overloadSeconds { overflowSince = nil; return .overloaded }
        return checking ? .checking : .healthy
    }
}

// MARK: - Slots

/// Which kernel slot each plug-in track uses: a track keeps its slot while it stays, new tracks take the free ones in
/// song order, at most `LG_HOSTED_SLOTS`.
public enum HostedSlotPlan {
    public static func assign(_ tracks: [UUID], keeping current: [UUID: Int]) -> [UUID: Int] {
        let slots = min(PluginInstrumentEditing.maximumTracks, Int(LG_HOSTED_SLOTS))
        var result = current.filter { entry in tracks.contains(entry.key) && (0..<slots).contains(entry.value) }
        var used = Set(result.values)
        for track in tracks where result[track] == nil {
            guard let free = (0..<slots).first(where: { !used.contains($0) }) else { break }
            result[track] = free; used.insert(free)
        }
        return result
    }
}
