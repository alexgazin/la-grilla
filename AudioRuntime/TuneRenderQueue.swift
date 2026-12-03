import AudioDSP
import Foundation
import MusicDomain
import Observation

/// 60 · The render queue of pitch edits and harmonies (architect A2.3, A2.5, A3; group H).
///
/// Edits are debounced by 300 ms. Each vocal take with pitch edits becomes a render job
/// (`TuneRenderPlan`), each harmony line a harmony job (`HarmonyRenderPlan`); group T's offline engine
/// (`GrillaTune.h` through `KernelTuneRenderer`) renders them on a background task into
/// `Library/Caches/TuneRenders/<key>.caf`, where the key hashes the dry take and the resolved curve,
/// so the same edits never render twice and a purged cache renders again on open. A finished render
/// swaps in at the next audio submit; the stale one keeps playing until then. Nothing renders while
/// the microphone is armed. Until the engine is built in every take render fails (the voice plays as
/// sung, `vocal.notice.render-failed`) and harmonies sing on the "oo" choir (`vocal.harmony.failed`).
///
/// Integration (group A's `AudioController` and the exports in `Session`): live playback plays
/// `liveBuffers()` in place of the dry takes (and resubmits when `revision` changes); every export
/// renders with `takeSource(wrapping:)`; group V's `AudioTrackKernel` adds `harmonyPlacements` and the
/// track's doubles as clips through `VocalExtras.clips`. Live and export then play the same files.
@MainActor @Observable final class TuneRenderQueue {
    static let shared = TuneRenderQueue()

    enum Status: Equatable { case rendering, failed, ready }
    /// The A/B audition of the studio: A plays the dry voice (renders bypassed), B the edited one.
    enum Audition: Equatable { case asSung, edited }

    /// Per dry take: its render's state (absent = plays as sung, nothing to render).
    private(set) var takeStatus: [UUID: Status] = [:]
    /// Per harmony line: its render's state.
    private(set) var harmonyStatus: [UUID: Status] = [:]
    /// Lines that sing on the "oo" choir because the voice render was not possible.
    private(set) var choirLines: Set<UUID> = []
    /// Bumps whenever a render swaps in or out; live playback resubmits on a change.
    private(set) var revision = 0
    /// Nil = normal playback; `.asSung` bypasses every render (A of the studio's A/B).
    private(set) var audition: Audition?
    func setAudition(_ value: Audition?) {
        guard value != audition else { return }
        audition = value
        revision += 1
        onRevision?()
    }
    /// The session resubmits live playback when what plays changes outside a render pass (the A/B).
    @ObservationIgnored var onRevision: (@MainActor () -> Void)?

    struct Render: Sendable {
        let key: String
        let takeID: UUID
        let take: TunedTake
    }
    struct HarmonyRender: Sendable {
        let key: String
        let takeID: UUID
        let startTick: Int
        let seconds: Double
        let take: TunedTake
    }
    @ObservationIgnored private(set) var renders: [UUID: Render] = [:]
    @ObservationIgnored private(set) var harmonies: [UUID: HarmonyRender] = [:]
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var buffers: [String: OpaquePointer] = [:]
    private let renderer: any TuneRendering = KernelTuneRenderer()

    nonisolated static var cacheFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("TuneRenders", isDirectory: true)
    }
    nonisolated static func cacheURL(_ key: String) -> URL { cacheFolder.appendingPathComponent(key + ".caf") }

    /// True while anything is rendering ("Re-rendering the voice").
    var busy: Bool { takeStatus.values.contains(.rendering) || harmonyStatus.values.contains(.rendering) }
    /// More than one track waits: "Re-rendering tracks one by one".
    var queued: Int { takeStatus.values.filter { $0 == .rendering }.count + harmonyStatus.values.filter { $0 == .rendering }.count }

    /// Schedules a pass over the song's edits, 300 ms after the last call.
    func schedule(_ session: Session) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self.run(session)
        }
    }

    /// "Retry" after a failure: forgets the failures and renders again.
    func retry(_ session: Session) {
        for (id, status) in takeStatus where status == .failed { takeStatus[id] = nil }
        for (id, status) in harmonyStatus where status == .failed { harmonyStatus[id] = nil }
        for id in choirLines { harmonies[id] = nil }
        choirLines = []
        schedule(session)
    }

    private func run(_ session: Session) async {
        guard !running else { again = true; return }
        guard !session.recording, !session.armed else {
            try? await Task.sleep(for: .seconds(1))
            schedule(session)
            return
        }
        running = true
        defer {
            running = false
            if again { again = false; schedule(session) }
        }
        let project = session.project
        var changed = false
        var wanted = Set<UUID>(), wantedLines = Set<UUID>()
        for track in SungLine.vocalTracks(project) {
            for record in VoiceTakeAnalysis.records(project, trackID: track.id) {
                guard let take = project.voiceTake(record.id), let frames = VoiceTakeAnalysis.shared.frames(for: record),
                      let job = TuneRenderPlan.job(for: take, record: record, frames: frames, project: project, track: track) else { continue }
                wanted.insert(record.id)
                if renders[record.id]?.key == job.key || takeStatus[record.id] == .failed { continue }
                takeStatus[record.id] = .rendering
                if let rendered = await render(job, record: record, session: session) {
                    renders[record.id] = Render(key: job.key, takeID: job.renderID, take: rendered)
                    takeStatus[record.id] = .ready
                    changed = true
                } else {
                    takeStatus[record.id] = .failed
                }
            }
            for line in track.harmonies ?? [] where line.muted != true {
                wantedLines.insert(line.id)
                if await renderHarmony(line, track: track, project: project, session: session) { changed = true }
            }
        }
        for id in Set(renders.keys).subtracting(wanted) { renders[id] = nil; takeStatus[id] = nil; changed = true }
        for id in Set(takeStatus.keys).subtracting(wanted) { takeStatus[id] = nil }
        for id in Set(harmonies.keys).subtracting(wantedLines) { harmonies[id] = nil; harmonyStatus[id] = nil; choirLines.remove(id); changed = true }
        guard changed, session.project.id == project.id else { return }
        releaseUnusedBuffers()
        revision += 1
        session.sync()
    }

    /// One take: the cached file, else a fresh render (written to the cache). Nil when the engine
    /// could not render it.
    private func render(_ job: TuneRenderJob, record: AudioAssetRecord, session: Session) async -> TunedTake? {
        let url = Self.cacheURL(job.key)
        if let cached = await Task.detached(priority: .utility, operation: { try? TakeFileReader.read(url) }).value, cached.channels == 1 {
            return TunedTake(samples: cached.samples, rate: cached.rate)
        }
        guard let dry = await VoiceTakeAnalysis.audio(record, session: session) else { return nil }
        let renderer = self.renderer
        return await Task.detached(priority: .userInitiated) { () -> TunedTake? in
            guard let samples = renderer.render(job, source: dry.samples), !samples.isEmpty else { return nil }
            try? FileManager.default.createDirectory(at: TuneRenderQueue.cacheFolder, withIntermediateDirectories: true)
            TakeFileReader.write(samples, channels: job.channels, rate: job.rate, to: url)
            let mono = TakeFileReader.Audio(samples: samples, channels: job.channels, rate: job.rate).mono
            return TunedTake(samples: mono, rate: job.rate)
        }.value
    }

    /// One harmony line: the cached voice render, a fresh one, or the "oo" choir. True when what
    /// plays changed.
    private func renderHarmony(_ line: HarmonyLine, track: AudioTrack, project: Project, session: Session) async -> Bool {
        var audio: [UUID: TakeFileReader.Audio] = [:]
        for record in VoiceTakeAnalysis.records(project, trackID: track.id) {
            if let take = session.audio.takes.takes[record.id] { audio[record.id] = TakeFileReader.Audio(samples: take.samples, channels: 1, rate: take.rate) }
            else if let read = await VoiceTakeAnalysis.audio(record, session: session) { audio[record.id] = read }
        }
        let analysis = VoiceTakeAnalysis.shared
        let records = Dictionary((project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let job = HarmonyRenderPlan.job(line: line, track: track, project: project, frames: { id in records[id].flatMap { record in analysis.frames(for: record) } },
                                              audio: { audio[$0] }) else { return false }
        if harmonies[line.id]?.key == job.job.key { return false }
        harmonyStatus[line.id] = .rendering
        let url = Self.cacheURL(job.job.key), renderer = self.renderer
        let result = await Task.detached(priority: .userInitiated) { () -> (samples: [Float], voice: Bool) in
            if let cached = try? TakeFileReader.read(url), cached.channels == 1 { return (cached.samples, true) }
            let made = HarmonyRenderPlan.render(job, renderer: renderer)
            if made.voice {
                try? FileManager.default.createDirectory(at: TuneRenderQueue.cacheFolder, withIntermediateDirectories: true)
                TakeFileReader.write(made.samples, channels: 1, rate: job.job.rate, to: url)
            }
            return made
        }.value
        harmonies[line.id] = HarmonyRender(key: job.job.key, takeID: job.job.renderID, startTick: job.startTick, seconds: job.seconds,
                                           take: TunedTake(samples: result.samples, rate: job.job.rate))
        if result.voice { choirLines.remove(line.id); harmonyStatus[line.id] = .ready } else { choirLines.insert(line.id); harmonyStatus[line.id] = .failed }
        return true
    }

    // MARK: What live playback and the exports play

    /// Live playback: kernel buffers to play in place of each edited dry take (keyed by the dry take's
    /// id) and of each harmony render (keyed by its render id). Empty during the A side of an A/B.
    func liveBuffers() -> [UUID: OpaquePointer] {
        guard audition != .asSung else { return [:] }
        var result: [UUID: OpaquePointer] = [:]
        for (id, render) in renders { if let buffer = buffer(render.key, render.take) { result[id] = buffer } }
        for render in harmonies.values { if let buffer = buffer(render.key, render.take) { result[render.takeID] = buffer } }
        return result
    }

    /// Exports: the same renders over `base` (the decoded or streamed dry takes), with where each
    /// harmony render plays (the export adds those clips as live playback does).
    func takeSource(wrapping base: any AudioTakeSource) -> any AudioTakeSource {
        TunedTakeSource(base: base, renders: renders.mapValues(\.take),
                        extra: Dictionary(harmonies.values.map { ($0.takeID, $0.take) }, uniquingKeysWith: { first, _ in first }),
                        harmonies: harmonies.mapValues { VocalExtras.HarmonyRender(takeID: $0.takeID, startTick: $0.startTick, seconds: $0.seconds) })
    }

    /// Where each rendered harmony line plays (line id → take and start), for `VocalExtras.clips`.
    var harmonyPlacements: [UUID: VocalExtras.HarmonyRender] {
        guard audition != .asSung else { return [:] }
        return harmonies.mapValues { VocalExtras.HarmonyRender(takeID: $0.takeID, startTick: $0.startTick, seconds: $0.seconds) }
    }

    private func buffer(_ key: String, _ take: TunedTake) -> OpaquePointer? {
        if let known = buffers[key] { return known }
        guard take.samples.count >= 2,
              let made = take.samples.withUnsafeBufferPointer({ lg_audio_create($0.baseAddress, Int32(clamping: $0.count), Int32(take.rate.rounded())) }) else { return nil }
        buffers[key] = made
        return made
    }

    private func releaseUnusedBuffers() {
        let keys = Set(renders.values.map(\.key)).union(harmonies.values.map(\.key))
        for (key, buffer) in buffers where !keys.contains(key) { lg_audio_release(buffer); buffers[key] = nil }
    }
}
