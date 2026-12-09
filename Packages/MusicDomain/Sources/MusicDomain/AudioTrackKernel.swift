import AudioDSP
import Foundation

// MARK: - 60 · Audio tracks to the kernel (architect A1.2, A1.3, A1.7; group V)
//
// The one place live playback (`AudioController.submitAudio`) and every export (`OfflineRenderer`)
// hand the song's audio tracks to the kernel, so both play the same lanes. Every submit goes through
// `lg_audio_submit2`: one `LGAudioLane` strip per track (inserts, sends, stereo) and one
// `LGAudioClip2` per clip (the track's clips, its comps, its doubles and harmonies), each with an in-memory buffer
// (54/59 takes) or a take file streamed from disk (60 takes). A song made before 60 sends all-zero
// strips and zero clip fields, which the kernel plays on the 54 path, bit for bit; an export with
// nothing to play sends an empty layout.

/// A take the kernel can play: a build-54/59 take decoded into memory (`LGAudioBuffer`), or a build-60
/// take streamed from disk (`LGTakeFile`, groups K and V).
public enum AudioKernelTake {
    case buffer(OpaquePointer)
    case file(OpaquePointer)
}

/// 60 · Where a submit finds its takes: decoded samples in memory (`AudioTakeLibrary`, the 54/59
/// takes), or files on disk for build-60 takes (group A's `TakeStore`; `AudioTakeFiles` for exports).
/// Exports take one instead of a bare `AudioTakeLibrary`, so streamed takes join without touching the
/// renderer again.
public protocol AudioTakeSource: Sendable {
    /// Calls `body` with a kernel take for each id this source has (missing ids are left out). The
    /// takes stay valid until `body` returns; the kernel keeps its own references to what it plays.
    func withKernelTakes<T>(_ ids: Set<UUID>, _ body: ([UUID: AudioKernelTake]) throws -> T) rethrows -> T
    /// 60 · Rendered harmony lines whose takes this source holds (line id → where each plays), so an
    /// export places exactly the harmony clips it can play (`VocalExtras.clips`). Empty for plain takes.
    var harmonyPlacements: [UUID: VocalExtras.HarmonyRender] { get }
}

public extension AudioTakeSource {
    var harmonyPlacements: [UUID: VocalExtras.HarmonyRender] { [:] }
}

extension AudioTakeLibrary: AudioTakeSource {
    /// Builds a kernel buffer for each take it holds (a copy for the call), released afterwards.
    public func withKernelTakes<T>(_ ids: Set<UUID>, _ body: ([UUID: AudioKernelTake]) throws -> T) rethrows -> T {
        var buffers: [UUID: OpaquePointer] = [:]
        defer { for buffer in buffers.values { lg_audio_release(buffer) } }
        for id in ids {
            guard let take = takes[id], take.samples.count >= 2,
                  let buffer = take.samples.withUnsafeBufferPointer({ lg_audio_create($0.baseAddress, Int32(clamping: $0.count), Int32(take.rate.rounded())) }) else { continue }
            buffers[id] = buffer
        }
        return try body(buffers.mapValues { AudioKernelTake.buffer($0) })
    }
}

/// 60 · Takes read from files for an export: build-60 takes (Int24 or stereo, up to 10 minutes) open
/// as `LGTakeFile` handles that stream from disk, never into memory; every other id comes from
/// `memory` (the decoded 54/59 takes). The app's `TakeStore` may give the URLs.
public struct AudioTakeFiles: AudioTakeSource {
    public var files: [UUID: URL]
    public var memory: AudioTakeLibrary
    public init(files: [UUID: URL], memory: AudioTakeLibrary = AudioTakeLibrary()) { self.files = files; self.memory = memory }
    public func withKernelTakes<T>(_ ids: Set<UUID>, _ body: ([UUID: AudioKernelTake]) throws -> T) rethrows -> T {
        var handles: [UUID: OpaquePointer] = [:]
        defer { for handle in handles.values { lg_take_close(handle) } }
        for id in ids {
            guard let url = files[id] else { continue }
            var info = LGTakeInfo()
            if let handle = lg_take_open(url.path, &info) { handles[id] = handle }
        }
        return try memory.withKernelTakes(ids.subtracting(handles.keys)) { buffers in
            var all = buffers
            for (id, handle) in handles { all[id] = .file(handle) }
            return try body(all)
        }
    }
}

public enum AudioTrackKernel {
    /// One EQ band of a strip (`LGEQBand`: kind 0 off, 1 bell, 2 low shelf, 3 high shelf, 4 high-pass,
    /// 5 low-pass).
    public struct EQBand: Equatable, Sendable {
        public var kind: Int32
        public var frequency: Float, gainDB: Float, q: Float
        public init(kind: Int32, frequency: Float, gainDB: Float, q: Float) { self.kind = kind; self.frequency = frequency; self.gainDB = gainDB; self.q = q }
    }

    /// A lane's strip (`LGAudioLane` without the fader): all zero is dry and plays the 54 path.
    public struct Strip: Equatable, Sendable {
        public var stereo = false
        public var highPassHz: Float = 0
        /// Up to four bands; empty = off.
        public var eq: [EQBand] = []
        public var deessHz: Float = 0, deessThresholdDB: Float = 0, deessMaxDB: Float = 0
        public var compThresholdDB: Float = 0, compRatio: Float = 0, compAttackMs: Float = 0, compReleaseMs: Float = 0
        public var compKneeDB: Float = 0, compMakeupDB: Float = 0
        public var saturation: Float = 0
        public var sendRoom: Float = 0, sendDelay: Float = 0
        public init() {}
        public static let dry = Strip()
        public var isDry: Bool { self == .dry }

        /// The strip of an insert chain (nil or bypassed = no inserts) and its sends.
        public init(chain: AudioInsertChain?, room: Double, delay: Double, stereo: Bool) {
            self.stereo = stereo
            sendRoom = Float(max(0, min(1, room))); sendDelay = Float(max(0, min(1, delay)))
            guard let chain, chain.bypass != true else { return }
            highPassHz = Float(chain.highPassHz ?? 0)
            if let eq = chain.eq, eq.enabled {
                let bands = eq.bands.prefix(4).map { band in
                    EQBand(kind: band.enabled ? band.filter.rawValue : 0, frequency: Float(band.frequency), gainDB: Float(band.gain), q: Float(band.q))
                }
                if bands.contains(where: { $0.kind != 0 }) { self.eq = bands }
            }
            if let deesser = chain.deesser, deesser.maxReductionDB > 0 {
                deessHz = Float(deesser.frequency); deessThresholdDB = Float(deesser.thresholdDB); deessMaxDB = Float(deesser.maxReductionDB)
            }
            if let compressor = chain.compressor, compressor.ratio > 1 {
                compThresholdDB = Float(compressor.thresholdDB); compRatio = Float(compressor.ratio); compAttackMs = Float(compressor.attackMs)
                compReleaseMs = Float(compressor.releaseMs); compKneeDB = Float(compressor.kneeDB); compMakeupDB = Float(compressor.makeupDB)
            }
            saturation = Float(chain.saturation ?? 0)
        }
    }

    /// One lane's mix as the kernel takes it: the fader, pan, audibility and the strip.
    public struct Lane: Equatable, Sendable {
        public var gainDB: Float
        public var pan: Float
        public var audible: Bool
        public var strip: Strip
        public init(gainDB: Float, pan: Float, audible: Bool, strip: Strip = .dry) { self.gainDB = gainDB; self.pan = pan; self.audible = audible; self.strip = strip }

        var kernel: LGAudioLane {
            var lane = LGAudioLane()
            lane.gainDB = gainDB; lane.pan = pan; lane.audible = audible ? 1 : 0
            lane.stereo = strip.stereo ? 1 : 0
            lane.highPassHz = strip.highPassHz
            withUnsafeMutableBytes(of: &lane.eq) { raw in
                let bands = raw.bindMemory(to: LGEQBand.self)
                for (index, band) in strip.eq.prefix(bands.count).enumerated() {
                    bands[index] = LGEQBand(kind: band.kind, frequency: band.frequency, gainDB: band.gainDB, q: band.q)
                }
            }
            lane.deessHz = strip.deessHz; lane.deessThresholdDB = strip.deessThresholdDB; lane.deessMaxDB = strip.deessMaxDB
            lane.compThresholdDB = strip.compThresholdDB; lane.compRatio = strip.compRatio; lane.compAttackMs = strip.compAttackMs
            lane.compReleaseMs = strip.compReleaseMs; lane.compKneeDB = strip.compKneeDB; lane.compMakeupDB = strip.compMakeupDB
            lane.saturation = strip.saturation; lane.sendRoom = strip.sendRoom; lane.sendDelay = strip.sendDelay
            return lane
        }
    }

    /// What a submit sends: the clips (`AudioTrackEditing.kernelClips`) and one lane per track. Live
    /// playback compares plans to skip a submit that would change nothing.
    public struct Plan: Equatable, Sendable {
        public var clips: [AudioTrackEditing.KernelClip]
        public var lanes: [Lane]
        public init(clips: [AudioTrackEditing.KernelClip], lanes: [Lane]) { self.clips = clips; self.lanes = lanes }
        /// True when a lane has a strip or a clip a 60 field (the song needs the 60 kernel).
        public var usesAudio2: Bool { lanes.contains { !$0.strip.isDry } || clips.contains(where: \.usesAudio2) }
    }

    /// The song's audio clips over `range` (the whole song when nil) and its lanes; with `isolated`,
    /// only that track is heard (a stem, which keeps its chain and sends). `harmonies` are the rendered
    /// harmony lines (group H's render queue); they and the doubles play as extra clips of their lane.
    public static func plan(_ project: Project, range: Range<Int>? = nil, isolated: UUID? = nil, harmonies: [UUID: VocalExtras.HarmonyRender] = [:]) -> Plan {
        let assets = Dictionary((project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lanes = (project.audioTracks ?? []).prefix(AudioTrackEditing.kernelLanes).enumerated().map { index, track in
            Lane(gainDB: Float(track.gain), pan: Float(track.pan), audible: AudioTrackEditing.audible(track, in: project) && (isolated == nil || isolated == track.id),
                 strip: strip(track, index: index, in: project, assets: assets))
        }
        return Plan(clips: AudioTrackEditing.kernelClips(project, range: range, harmonies: harmonies), lanes: lanes)
    }

    /// The strip of track `index`: its chain, the room send (`Project.roomSend(audioTrack:)`, 0 for a
    /// track without sends, so songs made before 60 stay dry), the delay send and stereo.
    public static func strip(_ track: AudioTrack, index: Int, in project: Project, assets: [UUID: AudioAssetRecord]) -> Strip {
        guard track.usesAudio2 else { return .dry }
        return Strip(chain: track.inserts, room: project.roomSend(audioTrack: index), delay: track.sends?.delay ?? 0,
                     stereo: AudioTrackEditing.isStereo(track, assets: assets))
    }

    /// The tempo delay the lanes' delay sends feed: a dotted eighth (the design's "1/8 at the song's
    /// tempo"), feedback 0.35, repeats cut above 6 kHz.
    public static let sendDelayDivision: Int32 = 0
    public static let sendDelayFeedback: Float = 0.35
    public static let sendDelayHighCutHz: Float = 6_000

    /// Sends `plan` with `takes` (every clip's take must be there).
    public static func submit(_ plan: Plan, kernel: OpaquePointer, takes: [UUID: AudioKernelTake]) -> Bool {
        var buffers: [OpaquePointer?] = [], files: [OpaquePointer?] = []
        buffers.reserveCapacity(plan.clips.count); files.reserveCapacity(plan.clips.count)
        for clip in plan.clips {
            switch takes[clip.assetID] {
            case .buffer(let buffer)?: buffers.append(buffer); files.append(nil)
            case .file(let file)?: buffers.append(nil); files.append(file)
            case nil: return false
            }
        }
        let clips = plan.clips.map { clip in
            LGAudioClip2(lane: Int32(clip.lane), startTick: clip.startTick, endTick: clip.endTick, offsetSeconds: clip.offset, gainDB: Float(clip.gain),
                         fadeInSeconds: Float(clip.fadeIn), fadeOutSeconds: Float(clip.fadeOut), pan: Float(clip.pan), fadeShape: clip.equalPower ? 1 : 0,
                         adtCents: Float(clip.adtCents), adtDelayMs: Float(clip.adtDelayMs), seed: clip.seed)
        }
        let lanes = plan.lanes.map(\.kernel)
        let streamed = files.contains { $0 != nil }
        if plan.lanes.contains(where: { $0.strip.sendDelay > 0 }) {
            _ = lg_send_delay(kernel, sendDelayDivision, sendDelayFeedback, sendDelayHighCutHz)
        }
        return clips.withUnsafeBufferPointer { clipPointer in
            buffers.withUnsafeBufferPointer { bufferPointer in
                files.withUnsafeBufferPointer { filePointer in
                    lanes.withUnsafeBufferPointer { lanePointer in
                        lg_audio_submit2(kernel, clipPointer.baseAddress, bufferPointer.baseAddress, streamed ? filePointer.baseAddress : nil,
                                         Int32(clips.count), lanePointer.baseAddress, Int32(lanes.count)) == 1
                    }
                }
            }
        }
    }

    /// Hands the song's audio tracks for `range` to `kernel`. Live (`live: true`) plays what is loaded
    /// and lets a missing take wait for its load; an export (`live: false`) fails on a missing take
    /// rather than rendering the song without it, and sends an empty layout when nothing sounds.
    @discardableResult
    public static func submit(_ project: Project, range: Range<Int>? = nil, kernel: OpaquePointer, takes: any AudioTakeSource, isolated: UUID? = nil, live: Bool) -> Bool {
        // 60 · Voice 2.0 (group G): live playback appends the guide singer's lane; exports leave it out (manager decision).
        // Harmony lines (group H) come with the take source, live and in exports alike.
        let planned = plan(project, range: range, isolated: isolated, harmonies: takes.harmonyPlacements)
        let (full, takes) = live && isolated == nil ? GuideVoiceLive.shared.live(planned, project: project, takes: takes) : (planned, takes)
        let ids = Set(full.clips.map(\.assetID))
        return takes.withKernelTakes(ids) { available in
            if live {
                return submit(Plan(clips: full.clips.filter { available[$0.assetID] != nil }, lanes: full.lanes), kernel: kernel, takes: available)
            }
            guard !full.clips.isEmpty else { return lg_audio_submit2(kernel, nil, nil, nil, 0, nil, 0) == 1 }
            guard ids.allSatisfy({ available[$0] != nil }) else { return false }
            return submit(full, kernel: kernel, takes: available)
        }
    }

    /// Starts the take stream slots next to `InstrumentKernel.startStreaming`: the reader thread live,
    /// the synchronous mode for exports (48 slots × 16,384 frames, 4,096-frame refills). Until group K's
    /// streams land the kernel answers false, which changes nothing: every take plays from memory.
    @discardableResult
    public static func startTakeStreaming(_ kernel: OpaquePointer, live: Bool) -> Bool {
        lg_take_stream_config(kernel, 48, 16_384, 4_096) != 0
    }
}
