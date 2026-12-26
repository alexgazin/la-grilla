import Foundation
import AudioDSP

/// 54 · A track of recorded audio (voice, guitar, anything from the microphone) that plays with
/// the song. Takes are the project's audio assets; clips place part of a take on the timeline.
public struct AudioTrack: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID = UUID()
    public var name: String
    public var gain: Double = -6
    public var pan: Double = 0
    public var mute = false
    public var solo = false
    public var color: Int?
    public var clips: [AudioClip] = []
    /// 54: made by playing a MIDI track through an instrument plugin ("Bounce again" re-renders).
    public var bounce: PluginBounce?
    // 60 · Audio track 2.0 (architect A1.1). Every field nil = the 54 behaviour and no key written;
    // any of them makes the song schema 17 (`Project.usesAudio2`).
    /// Vocal: presets, harmonies, vocal space, lyrics.
    public var kind: AudioTrackKind?
    /// Which input channels it records; `.stereo` makes the track 2-channel. Nil = the first (mono).
    public var input: InputChannels?
    /// Nil = dry.
    public var inserts: AudioInsertChain?
    /// Nil = dry (old tracks); a non-nil value with `room == nil` follows the studio.
    public var sends: AudioSends?
    /// Nil = off.
    public var tune: LiveTuneSettings?
    /// Comping (loop and punch passes).
    public var takeGroups: [TakeGroup]?
    public var harmonies: [HarmonyLine]?
    public var double: DoubleSettings?
    /// 60 · Voice 2.0 (group G): the vocoder or talkbox insert; nil = off.
    public var vocoder: VocoderSettings?
    /// 61 · The stem this lane plays (source, model and kind; group T): the Grid label opens the stems panel. Nil = a
    /// recorded track; makes the song schema 18.
    public var stem: StemRef?
    public init(name: String) { self.name = String(name.prefix(40)) }
    /// 60: true when the track uses a build-60 field or holds more clips than a schema-16 track may
    /// (the song is then schema 17).
    public var usesAudio2: Bool {
        kind != nil || input != nil || inserts != nil || sends != nil || tune != nil || takeGroups != nil || harmonies != nil || double != nil || vocoder != nil
            || clips.count > AudioTrackEditing.classicMaximumClips || clips.contains { $0.pan != nil || $0.fadeShape != nil }
    }
}

/// 60 · What a track records and how the app treats it.
public enum AudioTrackKind: String, Codable, CaseIterable, Sendable { case vocal, instrument }
/// 60 · The input channels a track records (nil = first, mono).
public enum InputChannels: String, Codable, CaseIterable, Sendable { case first, second, mix, stereo }
/// 60 · A clip fade's curve: linear (54) or equal power (comp seams).
public enum FadeShape: String, Codable, CaseIterable, Sendable { case linear, equalPower }

/// 54 · Part of a recorded take at a song position. `offset` and `duration` are seconds of the
/// take: trimming the start moves `offset`, trimming the end shortens `duration`. The take keeps
/// its recorded speed if the tempo changes.
public struct AudioClip: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID = UUID()
    public var assetID: UUID
    public var start: Int
    public var offset: Double
    public var duration: Double
    /// Clip gain in dB (−60…12).
    public var gain: Double = 0
    public var fadeIn: Double = 0
    public var fadeOut: Double = 0
    /// 60: pan inside a stereo lane (−1…1); nil = centre.
    public var pan: Double?
    /// 60: nil = linear (54).
    public var fadeShape: FadeShape?
    public init(assetID: UUID, start: Int, offset: Double, duration: Double) {
        self.assetID = assetID; self.start = start; self.offset = offset; self.duration = duration
    }
    /// Where the clip ends at `bpm`, in ticks.
    public func end(bpm: Double) -> Int { start + AudioTrackEditing.ticks(seconds: duration, bpm: bpm) }
}

extension Project {
    /// Schema written by songs that contain audio tracks; older apps then refuse them safely
    /// instead of opening them without their recordings.
    public static let audioSchemaVersion = 16
    /// 60: schema written by songs that use an audio-2.0 feature, so a build-59 app refuses them
    /// safely (as 54 did); every other song keeps 15 or 16 and writes no new key.
    public static let audio2SchemaVersion = 17
    /// 61: schema written by songs that use a build-61 feature (stems, plug-in instruments, mastering 2.0, more than
    /// 128 bars), so a build-60 app refuses them safely; every other song keeps 15, 16 or 17 and writes no 61 key.
    public static let build61SchemaVersion = 18
    /// The newest schema this app reads.
    public static let newestSchemaVersion = build61SchemaVersion
    public var hasAudioTracks: Bool { !(audioTracks ?? []).isEmpty }
    /// 60: a track field of build 60, a recording that is not a 54 mono Float32 take, sung-note data,
    /// more audio tracks, clips or recordings than a schema-16 song may hold, or an audio track in
    /// the song's trash (an older app could not read that trash item).
    public var usesAudio2: Bool {
        if voiceTakes != nil { return true }
        let tracks = audioTracks ?? [], assets = audioAssets ?? []
        return tracks.count > AudioTrackEditing.classicMaximumTracks || assets.count > AudioTrackEditing.classicMaximumTakes
            || assets.contains(where: \.isAudio2) || tracks.contains(where: \.usesAudio2)
            || (recentlyDeleted ?? []).contains { $0.audioTrack != nil }
    }
    /// 61: a stem lane or recording, a plug-in instrument or its frozen sound, mastering 2.0, or a song longer than
    /// the 128 bars of builds 38–60 (BUILD61 §3: `maximumSongBars` is 256; the old limit decides the schema).
    public var uses61: Bool {
        if mastering != nil || length > classicSongTickLimit { return true }
        if tracks.contains(where: { $0.instrumentPlugin != nil || $0.pluginFreeze != nil }) { return true }
        return (audioTracks ?? []).contains { $0.stem != nil } || (audioAssets ?? []).contains { $0.origin == .stem || $0.stem != nil }
    }
    /// The schema this song must carry: 18 with a build-61 feature, 17 with audio 2.0, 16 with audio tracks, else the
    /// current one.
    public var requiredSchemaVersion: Int {
        if uses61 { return Project.build61SchemaVersion }
        return usesAudio2 ? Project.audio2SchemaVersion : hasAudioTracks ? Project.audioSchemaVersion : Project.currentSchemaVersion
    }
    /// 61 · Keeps the schema in step with the content after an edit that adds or removes a build-61 field (the same
    /// rule as `AudioTrackEditing.normalize`, without touching the audio tracks).
    public mutating func normalizeSchema() { schemaVersion = requiredSchemaVersion }
}

public enum AudioTrackError: Error, LocalizedError, Equatable {
    case tooManyTracks, tooManyClips, missingTake, outsideTake, outsideSong, tooManyTakes
    public var errorDescription: String? {
        switch self {
        // 60: the raised limits are worded in the vocal studio's table (the 54 keys named four tracks
        // and 64 clips; Localizable.strings is frozen).
        case .tooManyTracks: return Self.vocal("The song already has %@ audio tracks. Delete one to add another.", [AudioTrackEditing.maximumTracks])
        case .tooManyClips: return Self.vocal("An audio track can hold up to %@ clips. Delete a few takes first.", [AudioTrackEditing.maximumClips])
        case .tooManyTakes: return Self.vocal("The song has %@ of %@ recordings. Delete unused takes to record more.",
                                              [AudioTrackEditing.maximumTakes, AudioTrackEditing.maximumTakes])
        case .missingTake: return NSLocalizedString("This recording is no longer in the song.", comment: "Audio track")
        case .outsideTake: return NSLocalizedString("The clip would go past the end of its recording.", comment: "Audio track")
        case .outsideSong: return NSLocalizedString("The clip would start outside the song.", comment: "Audio track")
        }
    }
    /// A `Vocal.strings` message with its numbers (the key is the English text).
    static func vocal(_ key: String, _ numbers: [Int]) -> String {
        let format = NSLocalizedString(key, tableName: "Vocal", bundle: .main, value: key, comment: "Audio track limit")
        return String(format: format, arguments: numbers.map { String($0) as CVarArg })
    }
}

public enum AudioTrackEditing {
    /// 60: the editing limits (manager decision: 8 audio tracks and 96 recordings a song; a track
    /// holds as many clips as a schema-17 track may). Going past a classic limit makes the song
    /// schema 17, so a build-59 app refuses it safely.
    public static let maximumTracks = 8
    public static let maximumClips = 128
    /// Recordings per song (takes for audio tracks and voice-to-MIDI sources together).
    public static let maximumTakes = 96
    /// The limits of a schema-15/16 song (the 54 editing limits).
    public static let classicMaximumTracks = 4
    public static let classicMaximumClips = 64
    public static let classicMaximumTakes = 24
    /// 60: the limits of a schema-17 song (architect A1.1; manager decision: 96 recordings).
    public static let audio2MaximumTracks = 8
    public static let audio2MaximumClips = 128
    public static let audio2MaximumTakes = 96
    /// 60: lanes the kernel plays (`LG_MAX_AUDIO_LANES`).
    public static let kernelLanes = Int(LG_MAX_AUDIO_LANES)
    /// 60: clips the kernel plays at once over all lanes (`LG_MAX_AUDIO_CLIPS`).
    public static let kernelClipLimit = Int(LG_MAX_AUDIO_CLIPS)

    /// 60 · Song tick ranges where a vocal sings: melody tracks named as vocal or guide, and audio
    /// tracks of kind `.vocal` (sung-note spans from `voiceTakes`, else clip and comp extents),
    /// merged and sorted. Muted tracks do not count. Session players make room in them
    /// (`SessionPlayers.apply`, vocal space). It never compiles the song (players call it from
    /// inside `Compiler.notes`).
    public static func vocalSpans(_ project: Project) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        for track in project.tracks where track.role == .melody && !track.mute && isVocalName(track.name) {
            spans += melodySpans(track, in: project)
        }
        let assets = Dictionary((project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sung = Dictionary((project.voiceTakes ?? []).map { ($0.assetID, $0) }, uniquingKeysWith: { first, _ in first })
        for (lane, track) in (project.audioTracks ?? []).enumerated() where track.kind == .vocal && !track.mute {
            for clip in dryClips(track, lane: lane, assets: assets, bpm: project.bpm) {
                spans += sungSpans(clip, notes: sung[clip.assetID]?.notes, bpm: project.bpm)
            }
        }
        return merge(spans.compactMap { span in
            let lower = max(0, span.lowerBound), upper = min(project.length, span.upperBound)
            return upper > lower ? lower..<upper : nil
        })
    }

    /// Names that mark a melody track as the song's voice (RU and EN).
    static func isVocalName(_ name: String?) -> Bool {
        guard let name = name?.lowercased() else { return false }
        return ["vocal", "voice", "vox", "guide", "sing", "lead vox", "вокал", "голос", "подсказ", "пение", "напев"].contains { name.contains($0) }
    }

    /// The written notes of a melody track as song ranges (the clip loop of `Compiler.notes`).
    static func melodySpans(_ track: Track, in project: Project) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        for clip in track.clips where clip.muted != true {
            guard let pattern = project.patterns.first(where: { $0.id == clip.patternID }), pattern.length > 0 else { continue }
            for cycle in stride(from: -clip.offset, to: clip.length, by: pattern.length) {
                for note in pattern.notes ?? [] {
                    let local = cycle + note.tick, start = max(0, local), end = min(clip.length, local + note.duration)
                    if end > start { spans.append(clip.start + start..<clip.start + end) }
                }
            }
        }
        return spans
    }

    /// Where a clip really sings: its take's sung notes inside the clip's window, or the whole clip
    /// when the take has not been analysed.
    static func sungSpans(_ clip: PlacedClip, notes: [SungNote]?, bpm: Double) -> [Range<Int>] {
        let whole = Int(clip.start.rounded(.down))..<Int(clip.end.rounded(.up))
        guard let notes else { return [whole] }
        return notes.compactMap { note in
            let start = clip.start + exactTicks(seconds: note.onset - clip.offset, bpm: bpm)
            let end = start + exactTicks(seconds: note.duration, bpm: bpm)
            let lower = max(clip.start, start), upper = min(clip.end, end)
            return upper > lower ? Int(lower.rounded(.down))..<Int(upper.rounded(.up)) : nil
        }
    }

    /// Sorted, with overlapping or touching ranges joined.
    static func merge(_ spans: [Range<Int>]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) where !span.isEmpty {
            if let last = result.last, span.lowerBound <= last.upperBound {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else { result.append(span) }
        }
        return result
    }

    public static func ticks(seconds: Double, bpm: Double) -> Int { Int((seconds * bpm / 60 * Double(ppq)).rounded()) }
    public static func seconds(ticks: Int, bpm: Double) -> Double { Double(ticks) / Double(ppq) * 60 / bpm }
    /// 60: unrounded conversions for comp seams (the kernel takes fractional ticks).
    static func exactTicks(seconds: Double, bpm: Double) -> Double { seconds * bpm / 60 * Double(ppq) }
    static func exactSeconds(ticks: Double, bpm: Double) -> Double { ticks / Double(ppq) * 60 / bpm }

    /// Keeps the schema in step with the content: 18 with a build-61 feature, 17 with audio 2.0, 16 with audio
    /// tracks, the current one without.
    public static func normalize(_ project: inout Project) {
        if project.audioTracks?.isEmpty == true { project.audioTracks = nil }
        project.schemaVersion = project.requiredSchemaVersion
    }

    @discardableResult
    public static func addTrack(named name: String, to project: inout Project) throws -> UUID {
        var tracks = project.audioTracks ?? []
        guard tracks.count < maximumTracks else { throw AudioTrackError.tooManyTracks }
        let track = AudioTrack(name: name)
        tracks.append(track)
        project.audioTracks = tracks
        normalize(&project)
        return track.id
    }

    /// 60 · A track made in the vocal studio: its kind and input, sends that follow the studio's
    /// room for its kind (`StudioMix`), live tune off (manager decision D1). The song is schema 17.
    @discardableResult
    public static func addTrack(named name: String, kind: AudioTrackKind, input: InputChannels? = nil, to project: inout Project) throws -> UUID {
        let id = try addTrack(named: name, to: &project)
        let index = project.audioTracks!.count - 1
        project.audioTracks![index].kind = kind
        project.audioTracks![index].input = input
        project.audioTracks![index].sends = AudioSends()
        normalize(&project)
        return id
    }

    /// Removes the track and every recording no clip or melody uses any more.
    public static func removeTrack(_ id: UUID, from project: inout Project) {
        project.audioTracks?.removeAll { $0.id == id }
        normalize(&project)
        removeUnusedTakes(&project)
    }

    /// Places a finished recording on a track. `startTick` is where the take began on the
    /// timeline; `latency` seconds at its start (the input delay) are skipped so it lines up
    /// with what was heard.
    @discardableResult
    public static func place(_ record: AudioAssetRecord, on trackID: UUID, at startTick: Int, latency: Double, in project: inout Project) throws -> UUID {
        guard let track = project.audioTracks?.firstIndex(where: { $0.id == trackID }) else { throw AudioTrackError.missingTake }
        guard project.audioTracks![track].clips.count < maximumClips else { throw AudioTrackError.tooManyClips }
        var assets = project.audioAssets ?? []
        if !assets.contains(where: { $0.id == record.id }) {
            guard assets.count < maximumTakes else { throw AudioTrackError.tooManyTakes }
            assets.append(record)
        }
        let skip = min(max(0, latency.isFinite ? latency : 0), max(0, record.duration - 0.05))
        guard startTick >= 0, startTick < project.length else { throw AudioTrackError.outsideSong }
        let clip = AudioClip(assetID: record.id, start: startTick, offset: skip, duration: record.duration - skip)
        project.audioAssets = assets
        project.audioTracks![track].clips.append(clip)
        project.audioTracks![track].clips.sort { $0.start < $1.start }
        normalize(&project)
        return clip.id
    }

    private static func locate(_ clipID: UUID, in project: Project) -> (track: Int, clip: Int)? {
        for (t, track) in (project.audioTracks ?? []).enumerated() {
            if let c = track.clips.firstIndex(where: { $0.id == clipID }) { return (t, c) }
        }
        return nil
    }

    private static func update(_ clipID: UUID, in project: inout Project, _ change: (inout AudioClip, AudioAssetRecord) throws -> Void) throws {
        guard let at = locate(clipID, in: project) else { throw AudioTrackError.missingTake }
        var clip = project.audioTracks![at.track].clips[at.clip]
        guard let record = project.audioAssets?.first(where: { $0.id == clip.assetID }) else { throw AudioTrackError.missingTake }
        try change(&clip, record)
        guard clip.start >= 0, clip.start < project.length else { throw AudioTrackError.outsideSong }
        guard clip.offset >= 0, clip.duration >= 0.05, clip.offset + clip.duration <= record.duration + 0.0005 else { throw AudioTrackError.outsideTake }
        clip.fadeIn = min(clip.fadeIn, clip.duration / 2); clip.fadeOut = min(clip.fadeOut, clip.duration / 2)
        project.audioTracks![at.track].clips[at.clip] = clip
        project.audioTracks![at.track].clips.sort { $0.start < $1.start }
    }

    /// Moves a clip by `ticks` (snap to bars or beats in the interface).
    public static func move(_ clipID: UUID, by ticks: Int, in project: inout Project) throws {
        try update(clipID, in: &project) { clip, _ in clip.start += ticks }
    }

    /// Trims the start: positive cuts the beginning (the rest stays where it was heard).
    public static func trimStart(_ clipID: UUID, by seconds: Double, in project: inout Project) throws {
        let bpm = project.bpm
        try update(clipID, in: &project) { clip, _ in
            let shift = max(-clip.offset, min(seconds, clip.duration - 0.05))
            clip.offset += shift; clip.duration -= shift
            clip.start += ticks(seconds: shift, bpm: bpm)
        }
    }

    /// Trims the end: positive makes the clip shorter, negative longer (up to the take's end).
    public static func trimEnd(_ clipID: UUID, by seconds: Double, in project: inout Project) throws {
        try update(clipID, in: &project) { clip, record in
            clip.duration = max(0.05, min(record.duration - clip.offset, clip.duration - seconds))
        }
    }

    public static func setGain(_ clipID: UUID, to decibels: Double, in project: inout Project) throws {
        try update(clipID, in: &project) { clip, _ in clip.gain = max(-60, min(12, decibels.isFinite ? decibels : 0)) }
    }

    public static func setFades(_ clipID: UUID, fadeIn: Double, fadeOut: Double, in project: inout Project) throws {
        try update(clipID, in: &project) { clip, _ in clip.fadeIn = max(0, fadeIn.isFinite ? fadeIn : 0); clip.fadeOut = max(0, fadeOut.isFinite ? fadeOut : 0) }
    }

    /// A copy of the clip `ticks` later (same take, no new recording).
    @discardableResult
    public static func duplicate(_ clipID: UUID, by ticks: Int, in project: inout Project) throws -> UUID {
        guard let at = locate(clipID, in: project) else { throw AudioTrackError.missingTake }
        guard project.audioTracks![at.track].clips.count < maximumClips else { throw AudioTrackError.tooManyClips }
        var copy = project.audioTracks![at.track].clips[at.clip]
        copy.id = UUID(); copy.start += ticks
        guard copy.start >= 0, copy.start < project.length else { throw AudioTrackError.outsideSong }
        project.audioTracks![at.track].clips.append(copy)
        project.audioTracks![at.track].clips.sort { $0.start < $1.start }
        normalize(&project)
        return copy.id
    }

    public static func delete(_ clipID: UUID, from project: inout Project) {
        guard let at = locate(clipID, in: project) else { return }
        project.audioTracks![at.track].clips.remove(at: at.clip)
        removeUnusedTakes(&project)
        normalize(&project)
    }

    /// Recordings that no audio clip, take group, melody (voice-to-MIDI source), frozen performance or (61) frozen
    /// plug-in sound refers to are dropped, with their sung-note data.
    public static func removeUnusedTakes(_ project: inout Project) {
        var used = Set((project.audioTracks ?? []).flatMap { $0.clips.map(\.assetID) })
        for track in project.audioTracks ?? [] { for group in track.takeGroups ?? [] { used.formUnion(group.takes.map(\.assetID)) } }
        for track in project.tracks { for clip in track.clips { if let source = clip.sourceAssetID { used.insert(source) } } }
        for take in project.performanceTakes ?? [] { used.formUnion((take.source.audioAssets ?? []).map(\.id)) }
        // 61: a frozen plug-in track keeps its rendered sound (group U).
        for track in project.tracks { if let frozen = track.pluginFreeze { used.insert(frozen.assetID) } }
        project.audioAssets = project.audioAssets?.filter { used.contains($0.id) }
        if project.audioAssets?.isEmpty == true { project.audioAssets = nil }
        if project.voiceTakes != nil {
            let kept = Set((project.audioAssets ?? []).map(\.id))
            project.voiceTakes = project.voiceTakes?.filter { kept.contains($0.assetID) }
            if project.voiceTakes?.isEmpty == true { project.voiceTakes = nil }
        }
    }

    public static func setMix(_ trackID: UUID, gain: Double? = nil, pan: Double? = nil, mute: Bool? = nil, solo: Bool? = nil, in project: inout Project) {
        guard let index = project.audioTracks?.firstIndex(where: { $0.id == trackID }) else { return }
        if let gain, gain.isFinite { project.audioTracks![index].gain = max(-61, min(6, gain)) }
        if let pan, pan.isFinite { project.audioTracks![index].pan = max(-1, min(1, pan)) }
        if let mute { project.audioTracks![index].mute = mute }
        if let solo { project.audioTracks![index].solo = solo }
    }

    /// A track is heard unless muted, or when another track (MIDI or audio) is soloed.
    public static func audible(_ track: AudioTrack, in project: Project) -> Bool {
        !track.mute && (!MixSolo.any(project) || track.solo)
    }

    /// 84 · The same rule for the note tracks, in their order: a recording or a stem heard alone silences them. The live mix asked only the
    /// note tracks for a solo, so the band played on under a soloed voice while the exported file had the voice alone.
    public static func audibleTracks(in project: Project) -> [Bool] {
        let solo = MixSolo.any(project)
        return project.tracks.map { !$0.mute && (!solo || $0.solo) }
    }

    /// What the kernel plays for `range` (ticks relative to its start). A clip starting before
    /// the range begins later in its take. 60: comp clips (fractional ticks at their seams) carry an
    /// equal-power fade shape, doubles a pan and an ADT; a 54 clip leaves every 60 field zero.
    public struct KernelClip: Equatable, Sendable {
        public let lane: Int
        public let assetID: UUID
        public let startTick: Double, endTick: Double, offset: Double
        public let gain: Double, fadeIn: Double, fadeOut: Double
        /// 60: pan inside a stereo lane (−1…1).
        public let pan: Double
        /// 60: equal-power fades (comp seams); false = the 54 linear fades.
        public let equalPower: Bool
        /// 60: the artificial double's detune (cents) and delay (ms); 0 = off.
        public let adtCents: Double, adtDelayMs: Double
        /// 60: the ADT's seed (the clip's identity, so a range export hears the same wander).
        public let seed: UInt64
        public init(lane: Int, assetID: UUID, startTick: Double, endTick: Double, offset: Double, gain: Double, fadeIn: Double, fadeOut: Double,
                    pan: Double = 0, equalPower: Bool = false, adtCents: Double = 0, adtDelayMs: Double = 0, seed: UInt64 = 0) {
            self.lane = lane; self.assetID = assetID; self.startTick = startTick; self.endTick = endTick; self.offset = offset
            self.gain = gain; self.fadeIn = fadeIn; self.fadeOut = fadeOut
            self.pan = pan; self.equalPower = equalPower; self.adtCents = adtCents; self.adtDelayMs = adtDelayMs; self.seed = seed
        }
        /// True when a 60 clip field is set (the 54 path cannot play it).
        public var usesAudio2: Bool { pan != 0 || equalPower || adtCents != 0 || adtDelayMs != 0 }
    }

    /// 60 · A clip on the song's timeline before the range cut (song ticks, fractional at comp seams).
    struct PlacedClip: Equatable {
        var lane: Int
        var assetID: UUID
        var start: Double, end: Double, offset: Double
        var gain: Double, fadeIn: Double, fadeOut: Double
        var pan: Double = 0
        var equalPower = false
        var adtCents: Double = 0, adtDelayMs: Double = 0
        var seed: UInt64 = 0

        /// The part inside `range`, relative to its start (the 54 rule: a fade survives only on a
        /// side the range does not cut).
        func cut(to range: Range<Int>, bpm: Double) -> KernelClip? {
            let lower = Double(range.lowerBound), upper = Double(range.upperBound)
            guard end > lower, start < upper else { return nil }
            let from = max(start, lower), to = min(end, upper)
            let skipped = AudioTrackEditing.exactSeconds(ticks: from - start, bpm: bpm)
            return KernelClip(lane: lane, assetID: assetID, startTick: from - lower, endTick: to - lower, offset: offset + skipped, gain: gain,
                              fadeIn: from == start ? fadeIn : 0, fadeOut: to == end ? fadeOut : 0,
                              pan: pan, equalPower: equalPower, adtCents: adtCents, adtDelayMs: adtDelayMs, seed: seed)
        }
    }

    /// The track's own clips and its comps (no doubles), on `lane`.
    static func dryClips(_ track: AudioTrack, lane: Int, assets: [UUID: AudioAssetRecord], bpm: Double) -> [PlacedClip] {
        // The 54 arithmetic exactly: integer ticks, the clip's end rounded as `AudioClip.end`.
        var clips = track.clips.map { clip in
            PlacedClip(lane: lane, assetID: clip.assetID, start: Double(clip.start), end: Double(clip.end(bpm: bpm)), offset: clip.offset,
                       gain: clip.gain, fadeIn: clip.fadeIn, fadeOut: clip.fadeOut, pan: clip.pan ?? 0, equalPower: clip.fadeShape == .equalPower)
        }
        for group in track.takeGroups ?? [] { clips += AudioComp.placed(group, lane: lane, assets: assets, bpm: bpm) }
        return clips
    }

    /// Everything a track plays on its lane: its clips and comps, then its extra clips (group H's
    /// `VocalExtras.clips`: the rendered harmony lines with their pan and gain, and the double's
    /// copies, artificial through the kernel's ADT with a seed per copy, or the second take where the
    /// comp plays another). A track without harmonies or a double plays exactly its dry clips.
    static func placedClips(_ track: AudioTrack, lane: Int, assets: [UUID: AudioAssetRecord], bpm: Double, extras: [VocalExtraClip] = []) -> [PlacedClip] {
        dryClips(track, lane: lane, assets: assets, bpm: bpm) + extras.map { extra in
            PlacedClip(lane: lane, assetID: extra.assetID, start: extra.startTick, end: extra.endTick, offset: extra.offset, gain: extra.gainDB,
                       fadeIn: extra.fadeIn, fadeOut: extra.fadeOut, pan: extra.pan, adtCents: extra.adtCents, adtDelayMs: extra.adtDelayMs, seed: extra.seed)
        }
    }

    /// `harmonies`: the rendered harmony lines (line id → take and start; group H's render queue).
    /// Live playback and exports pass the same renders, so both play the same extra clips.
    public static func kernelClips(_ project: Project, range: Range<Int>? = nil, harmonies: [UUID: VocalExtras.HarmonyRender] = [:]) -> [KernelClip] {
        let range = range ?? 0..<project.length
        let assets = Dictionary((project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // The extras on the song's timeline (their seeds never depend on the range), cut like the rest.
        let extras = Dictionary(grouping: VocalExtras.clips(project, harmonies: harmonies), by: \.lane)
        var result: [KernelClip] = []
        for (lane, track) in (project.audioTracks ?? []).prefix(kernelLanes).enumerated() {
            for clip in placedClips(track, lane: lane, assets: assets, bpm: project.bpm, extras: extras[lane] ?? []) {
                if let cut = clip.cut(to: range, bpm: project.bpm) { result.append(cut) }
            }
        }
        // The kernel's own limit; editing keeps songs far below it (8 tracks × 128 clips).
        return Array(result.prefix(kernelClipLimit))
    }

    /// 60 · True when a track's lane plays in stereo: a stereo input or recording, a clip pan, a
    /// double or harmony lines. A mono lane pans with the 54 equal-power law; a stereo lane balances.
    public static func isStereo(_ track: AudioTrack, assets: [UUID: AudioAssetRecord]) -> Bool {
        if track.input == .stereo || track.double != nil || !(track.harmonies ?? []).isEmpty || track.clips.contains(where: { $0.pan != nil }) { return true }
        let ids = Set(track.clips.map(\.assetID)).union((track.takeGroups ?? []).flatMap { $0.takes.map(\.assetID) })
        return ids.contains { (assets[$0]?.channels ?? 1) == 2 }
    }

    public static func validate(_ project: Project) throws {
        guard let tracks = project.audioTracks else { return }
        // 60: a schema-17 song may hold more (a 15/16 song past the old limits is refused by its schema).
        let audio2 = project.usesAudio2
        let trackLimit = audio2 ? audio2MaximumTracks : classicMaximumTracks, clipLimit = audio2 ? audio2MaximumClips : classicMaximumClips
        guard !tracks.isEmpty, tracks.count <= trackLimit, Set(tracks.map(\.id)).count == tracks.count else { throw MusicError.invalidProject }
        let assets = Dictionary((project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for track in tracks {
            guard !track.name.isEmpty, track.name.count <= 40, track.gain.isFinite, (-61...6).contains(track.gain), track.pan.isFinite, (-1...1).contains(track.pan),
                  track.clips.count <= clipLimit, Set(track.clips.map(\.id)).count == track.clips.count, track.color.map({ (0..<6).contains($0) }) ?? true else { throw MusicError.invalidProject }
            try validate60(track, in: project, assets: assets)
            // 61: a stem lane names a stem of a set (group T resolves the file through the stem library).
            try track.stem?.validate()
            if let bounce = track.bounce {
                try bounce.plugin.validate()
                guard bounce.plugin.kind == .instrument, project.tracks.contains(where: { $0.id == bounce.sourceTrack }) else { throw MusicError.invalidProject }
            }
            for clip in track.clips {
                guard let record = assets[clip.assetID], clip.start >= 0, clip.start < project.length,
                      clip.offset.isFinite, clip.offset >= 0, clip.duration.isFinite, clip.duration >= 0.05, clip.offset + clip.duration <= record.duration + 0.001,
                      clip.gain.isFinite, (-60...12).contains(clip.gain), clip.fadeIn.isFinite, clip.fadeOut.isFinite, clip.fadeIn >= 0, clip.fadeOut >= 0,
                      clip.fadeIn + clip.fadeOut <= clip.duration + 0.001 else { throw MusicError.invalidProject }
                if let pan = clip.pan { guard pan.isFinite, (-1...1).contains(pan) else { throw MusicError.invalidProject } }
            }
        }
    }

    /// 60 · The build-60 fields of a track (all nil on older tracks).
    static func validate60(_ track: AudioTrack, in project: Project, assets: [UUID: AudioAssetRecord]) throws {
        try track.inserts?.validate()
        try track.sends?.validate()
        try track.tune?.validate()
        try track.double?.validate()
        try track.vocoder?.validate()
        if let groups = track.takeGroups {
            guard groups.count <= 256, Set(groups.map(\.id)).count == groups.count else { throw MusicError.invalidProject }
            for group in groups { try group.validate(songLength: project.length, assets: Set(assets.keys)) }
            // A track's comps and clips fit the kernel's lane.
            let segments = groups.reduce(0) { $0 + $1.comp.count }
            guard segments + track.clips.count <= kernelClipLimit else { throw MusicError.invalidProject }
        }
        if let take = track.double?.take {
            guard (track.takeGroups ?? []).contains(where: { $0.take(take) != nil }) else { throw MusicError.invalidProject }
        }
        if let lines = track.harmonies {
            guard lines.count <= HarmonyLine.maximumLines, Set(lines.map(\.id)).count == lines.count else { throw MusicError.invalidProject }
            for line in lines { try line.validate(songLength: project.length) }
        }
    }
}

/// 54 · Mono float samples of a stored take (CAF, 32-bit float, either byte order).
public enum AudioTakeReader {
    public static func samples(_ data: Data) throws -> (samples: [Float], rate: Double) {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, Array(bytes[0..<4]) == Array("caff".utf8) else { throw ExportError.invalidArchive }
        func integer(_ position: Int, _ count: Int) throws -> UInt64 {
            guard position >= 0, position + count <= bytes.count else { throw ExportError.invalidArchive }
            return bytes[position..<position + count].reduce(0) { ($0 << 8) | UInt64($1) }
        }
        var cursor = 8, rate = 0.0, little = false, found = false
        var samples: [Float] = []
        for _ in 0..<64 where cursor + 12 <= bytes.count {
            let name = String(bytes: bytes[cursor..<cursor + 4], encoding: .ascii) ?? ""
            let raw = try integer(cursor + 4, 8)
            let size = (raw == UInt64.max && name == "data") ? UInt64(bytes.count - cursor - 12) : raw
            guard size <= UInt64(bytes.count - cursor - 12) else { throw ExportError.invalidArchive }
            let start = cursor + 12
            if name == "desc" {
                guard size == 32, Array(bytes[start + 8..<start + 12]) == Array("lpcm".utf8) else { throw ExportError.invalidArchive }
                rate = Double(bitPattern: try integer(start, 8))
                let flags = try integer(start + 12, 4)
                guard flags & 1 == 1, try integer(start + 24, 4) == 1, try integer(start + 28, 4) == 32 else { throw ExportError.invalidArchive }
                little = flags & 2 == 2
            }
            if name == "data" {
                let count = (Int(size) - 4) / 4
                guard count > 0 else { throw ExportError.invalidArchive }
                samples.reserveCapacity(count)
                for index in 0..<count {
                    let p = start + 4 + index * 4
                    let word = little ? UInt32(bytes[p]) | UInt32(bytes[p + 1]) << 8 | UInt32(bytes[p + 2]) << 16 | UInt32(bytes[p + 3]) << 24
                                      : UInt32(bytes[p]) << 24 | UInt32(bytes[p + 1]) << 16 | UInt32(bytes[p + 2]) << 8 | UInt32(bytes[p + 3])
                    let value = Float(bitPattern: word)
                    samples.append(value.isFinite ? max(-1, min(1, value)) : 0)
                }
                found = true
            }
            cursor = start + Int(size)
        }
        guard found, rate.isFinite, (8000...192000).contains(rate) else { throw ExportError.invalidArchive }
        return (samples, rate)
    }

    /// A mono 32-bit float CAF (little-endian), for tests and fixtures.
    public static func caf(_ samples: [Float], rate: Double) -> Data {
        var data = Data("caff".utf8); data += [0, 1, 0, 0]
        func be64(_ v: UInt64) -> [UInt8] { (0..<8).map { UInt8((v >> (56 - 8 * UInt64($0))) & 0xFF) } }
        func be32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (24 - 8 * UInt32($0))) & 0xFF) } }
        data += Array("desc".utf8) + be64(32) + be64(rate.bitPattern) + Array("lpcm".utf8) + be32(3) + be32(4) + be32(1) + be32(1) + be32(32)
        data += Array("data".utf8) + be64(UInt64(4 + samples.count * 4)) + [0, 0, 0, 0]
        for value in samples { let bits = value.bitPattern; data += [UInt8(bits & 0xFF), UInt8(bits >> 8 & 0xFF), UInt8(bits >> 16 & 0xFF), UInt8(bits >> 24)] }
        return data
    }
}

/// 54 · Decoded takes used to render audio tracks (offline exports and the live engine).
public struct AudioTakeLibrary: Sendable {
    public struct Take: Sendable { public let samples: [Float]; public let rate: Double }
    public private(set) var takes: [UUID: Take] = [:]
    public init() {}
    public mutating func insert(_ id: UUID, samples: [Float], rate: Double) { takes[id] = Take(samples: samples, rate: rate) }
    public mutating func retainOnly(_ ids: Set<UUID>) { takes = takes.filter { ids.contains($0.key) } }
    public func contains(_ id: UUID) -> Bool { takes[id] != nil }

    /// Hands the song's audio clips for `range` to `kernel`; a missing take fails rather than
    /// rendering the song without it.
    public static func submit(_ project: Project, range: Range<Int>, kernel: OpaquePointer, takes: AudioTakeLibrary, isolated: UUID?) -> Bool {
        // 60: `AudioTrackKernel.submit` does the work (group V); this stays for older callers.
        AudioTrackKernel.submit(project, range: range, kernel: kernel, takes: takes, isolated: isolated, live: false)
    }
}
