import AudioDSP
import Foundation

// MARK: - 60 · Audio tracks to the kernel (architect A1.2, A1.7; group V)
//
// The one place live playback (`AudioController.submitAudio`) and every export (`OfflineRenderer`)
// hand the song's audio tracks to the kernel. Step 0 sends exactly what build 59 sent, through the 54
// `lg_audio_submit`: group V builds the 60 lanes here (strips, comp, harmony and double clips, tune
// and chord masks) and moves to `lg_audio_submit2` once group K's strips land.

/// A take the kernel can play: a build-54/59 take decoded into memory (`LGAudioBuffer`), or a build-60
/// take streamed from disk (`LGTakeFile`, groups K and V).
public enum AudioKernelTake {
    case buffer(OpaquePointer)
    case file(OpaquePointer)
}

/// 60 · Where a submit finds its takes: decoded samples in memory (`AudioTakeLibrary`, the 54/59
/// takes), or files on disk for build-60 takes (group A's `TakeStore`). Exports take one instead of a
/// bare `AudioTakeLibrary`, so streamed takes can join without touching the renderer again.
public protocol AudioTakeSource: Sendable {
    /// Calls `body` with a kernel take for each id this source has (missing ids are left out). The
    /// takes stay valid until `body` returns; the kernel keeps its own references to what it plays.
    func withKernelTakes<T>(_ ids: Set<UUID>, _ body: ([UUID: AudioKernelTake]) throws -> T) rethrows -> T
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

public enum AudioTrackKernel {
    /// One lane's mix as the kernel takes it (group V adds the strip).
    public struct Lane: Equatable, Sendable {
        public var gainDB: Float
        public var pan: Float
        public var audible: Bool
        public init(gainDB: Float, pan: Float, audible: Bool) { self.gainDB = gainDB; self.pan = pan; self.audible = audible }
    }

    /// What a submit sends: the clips (`AudioTrackEditing.kernelClips`) and one lane per track. Live
    /// playback compares plans to skip a submit that would change nothing.
    public struct Plan: Equatable, Sendable {
        public var clips: [AudioTrackEditing.KernelClip]
        public var lanes: [Lane]
        public init(clips: [AudioTrackEditing.KernelClip], lanes: [Lane]) { self.clips = clips; self.lanes = lanes }
    }

    /// The song's audio clips over `range` (the whole song when nil) and its lanes; with `isolated`,
    /// only that track is heard (a stem).
    public static func plan(_ project: Project, range: Range<Int>? = nil, isolated: UUID? = nil) -> Plan {
        let lanes = (project.audioTracks ?? []).prefix(AudioTrackEditing.kernelLanes).map { track in
            Lane(gainDB: Float(track.gain), pan: Float(track.pan), audible: AudioTrackEditing.audible(track, in: project) && (isolated == nil || isolated == track.id))
        }
        return Plan(clips: AudioTrackEditing.kernelClips(project, range: range), lanes: lanes)
    }

    /// Sends `plan` with `takes` (every clip's take must be there).
    public static func submit(_ plan: Plan, kernel: OpaquePointer, takes: [UUID: AudioKernelTake]) -> Bool {
        var pointers: [OpaquePointer?] = []
        pointers.reserveCapacity(plan.clips.count)
        for clip in plan.clips {
            // Step 0: only in-memory takes play (the 54 path); streamed takes come with group K.
            guard case .buffer(let buffer)? = takes[clip.assetID] else { return false }
            pointers.append(buffer)
        }
        let clips = plan.clips.map { LGAudioClip(lane: Int32($0.lane), startTick: $0.startTick, endTick: $0.endTick, offsetSeconds: $0.offset,
                                                 gainDB: Float($0.gain), fadeInSeconds: Float($0.fadeIn), fadeOutSeconds: Float($0.fadeOut)) }
        let lanes = plan.lanes.map { LGTrackMix(gainDB: $0.gainDB, pan: $0.pan, audible: $0.audible ? 1 : 0) }
        return clips.withUnsafeBufferPointer { clipPointer in
            pointers.withUnsafeBufferPointer { bufferPointer in
                lanes.withUnsafeBufferPointer { lanePointer in
                    lg_audio_submit(kernel, clipPointer.baseAddress, bufferPointer.baseAddress, Int32(clips.count), lanePointer.baseAddress, Int32(lanes.count)) == 1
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
        let (full, takes) = live && isolated == nil ? GuideVoiceLive.shared.live(plan(project, range: range, isolated: isolated), project: project, takes: takes) : (plan(project, range: range, isolated: isolated), takes)
        let ids = Set(full.clips.map(\.assetID))
        return takes.withKernelTakes(ids) { available in
            if live {
                return submit(Plan(clips: full.clips.filter { available[$0.assetID] != nil }, lanes: full.lanes), kernel: kernel, takes: available)
            }
            guard !full.clips.isEmpty else { return lg_audio_submit(kernel, nil, nil, 0, nil, 0) == 1 }
            guard ids.allSatisfy({ available[$0] != nil }) else { return false }
            return submit(full, kernel: kernel, takes: available)
        }
    }

    /// Starts the take stream slots next to `InstrumentKernel.startStreaming`: the reader thread live,
    /// the synchronous mode for exports. Step 0: the kernel has no take streams yet (false), which
    /// changes nothing: every take plays from memory.
    @discardableResult
    public static func startTakeStreaming(_ kernel: OpaquePointer, live: Bool) -> Bool {
        lg_take_stream_config(kernel, 48, 16_384, 4_096) != 0
    }
}
