import Foundation
import MusicDomain
import Observation

/// 60 · The analysis queue of vocal takes (architect A2.3, A2.5; group H). After a take is recorded
/// (group A calls `analyze(_:session:)`) and when the vocal studio opens on takes without data, each
/// take streams through the 59 pYIN analyser on a background task. Its notes go into the project
/// (`Project.voiceTakes`, one edit); its 100 fps frames and onsets go to
/// `Library/Caches/VoiceTakes/<sha>.lgvf` for the graph, the target curve and the lyric aligner. A
/// newer analyser re-analyses and keeps the edits (`VoiceTakeData.reanalyzed`). Nothing runs while
/// the microphone is armed. `--vocal-fixture=<name>` stands in for the analyser in UI tests.
@MainActor @Observable final class VoiceTakeAnalysis {
    static let shared = VoiceTakeAnalysis()

    /// Takes being analysed and the seconds done so far ("12 of 40 s").
    private(set) var running: [UUID: Double] = [:]
    /// What the studio says about each analysed take (noisy, polyphonic, silent).
    private(set) var quality: [UUID: VoiceTakeQuality] = [:]
    /// Takes whose analysis failed (unreadable, too long); the studio shows "No notes found".
    private(set) var failed: Set<UUID> = []
    /// Bumps when frames arrive, so the graph redraws its curves.
    private(set) var framesVersion = 0
    @ObservationIgnored private var frames: [UUID: VoiceTakeFrames] = [:]
    @ObservationIgnored private var recent: [UUID] = []
    @ObservationIgnored private var waiting = false
    private static let keptInMemory = 6

    nonisolated static var cacheFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("VoiceTakes", isDirectory: true)
    }
    nonisolated static func cacheURL(_ record: AudioAssetRecord) -> URL { cacheFolder.appendingPathComponent(record.sha256 + ".lgvf") }

    /// The take's frames: from memory, else from the cache file (nil until analysed).
    func frames(for record: AudioAssetRecord) -> VoiceTakeFrames? {
        if let known = frames[record.id] { return known }
        guard let data = try? Data(contentsOf: Self.cacheURL(record)), let decoded = try? VoiceTakeFrames.decode(data) else { return nil }
        remember(decoded, for: record.id)
        return decoded
    }

    private func remember(_ value: VoiceTakeFrames, for id: UUID) {
        frames[id] = value
        recent.removeAll { $0 == id }
        recent.append(id)
        while recent.count > Self.keptInMemory { frames[recent.removeFirst()] = nil }
    }

    /// The recordings a track plays (clips and comp), in song order.
    static func records(_ project: Project, trackID: UUID) -> [AudioAssetRecord] {
        guard let track = project.audioTracks?.first(where: { $0.id == trackID }) else { return [] }
        var seen = Set<UUID>()
        let ids = SungLine.spans(project, track: track).map(\.assetID).filter { seen.insert($0).inserted }
        return ids.compactMap { id in project.audioAssets?.first { record in record.id == id } }
    }

    /// Starts the analysis of every take on the track that lacks notes, has older notes or lost its
    /// frames cache.
    func ensure(_ session: Session, trackID: UUID) {
        for record in Self.records(session.project, trackID: trackID) {
            let data = session.project.voiceTake(record.id)
            let current = data?.analysisVersion == VoiceTakeAnalyzer.version || Build60Launch.current.vocalFixture != nil && data != nil
            guard !current || frames(for: record) == nil, running[record.id] == nil, !failed.contains(record.id) else { continue }
            analyze(record, session: session)
        }
    }

    /// Analyses one take (after recording, or from `ensure`).
    func analyze(_ record: AudioAssetRecord, session: Session) {
        guard running[record.id] == nil else { return }
        guard !session.recording, !session.armed else { retryLater(session, record: record); return }
        running[record.id] = 0
        let projectID = session.project.id
        Task {
            let result = await self.result(for: record, session: session)
            self.running[record.id] = nil
            guard let result else { self.failed.insert(record.id); return }
            self.remember(result.frames, for: record.id)
            self.quality[record.id] = result.quality
            self.framesVersion += 1
            let encoded = result.frames.encoded(), url = Self.cacheURL(record)
            Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: Self.cacheFolder, withIntermediateDirectories: true)
                try? encoded.write(to: url, options: .atomic)
            }
            self.store(result, record: record, session: session, projectID: projectID)
        }
    }

    private func retryLater(_ session: Session, record: AudioAssetRecord) {
        guard !waiting else { return }
        waiting = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            self.waiting = false
            if session.project.audioAssets?.contains(where: { $0.id == record.id }) == true { self.analyze(record, session: session) }
        }
    }

    /// Runs the analyser (or the fixture) off the main actor.
    private func result(for record: AudioAssetRecord, session: Session) async -> VoiceTakeAnalyzer.Result? {
        if let fixture = Build60Launch.current.vocalFixture {
            return VocalFixture.analysis(fixture, seconds: record.duration, assetID: record.id)
        }
        guard let audio = await Self.audio(record, session: session) else { return nil }
        let id = record.id
        let report: @Sendable (Double) -> Void = { seconds in Task { @MainActor in VoiceTakeAnalysis.shared.progressed(id, seconds) } }
        return await Task.detached(priority: .userInitiated) {
            VoiceTakeAnalyzer.analyze(audio.mono, rate: audio.rate, assetID: id, progress: report)
        }.value
    }

    private func progressed(_ id: UUID, _ seconds: Double) { if running[id] != nil { running[id] = seconds } }

    /// The take's samples: decoded in memory (54/59 takes) or read from its file (60 takes).
    static func audio(_ record: AudioAssetRecord, session: Session) async -> TakeFileReader.Audio? {
        if let take = session.audio.takes.takes[record.id] { return TakeFileReader.Audio(samples: take.samples, channels: 1, rate: take.rate) }
        guard let url = try? await session.store.assetURL(record, projectID: session.project.id) else { return nil }
        return await Task.detached(priority: .userInitiated) { try? TakeFileReader.read(url) }.value
    }

    /// Writes the notes into the project as one edit, unless they are what it already has.
    private func store(_ result: VoiceTakeAnalyzer.Result, record: AudioAssetRecord, session: Session, projectID: UUID) {
        guard session.project.id == projectID, session.project.audioAssets?.contains(where: { $0.id == record.id }) == true else { return }
        let existing = session.project.voiceTake(record.id)
        if let existing, existing.analysisVersion == VoiceTakeAnalyzer.version, existing.notes.map(\.id) == result.notes.map(\.id) { return }
        guard !session.recording, !session.armed else { return }
        let fixture = Build60Launch.current.vocalFixture
        let take = existing.map { $0.reanalyzed(with: result.notes, version: VoiceTakeAnalyzer.version).take }
            ?? VoiceTakeData(assetID: record.id, analysisVersion: VoiceTakeAnalyzer.version, notes: result.notes)
        session.edit { project in
            if let fixture { VocalFixture.prepare(fixture, project: &project) }
            project.setVoiceTake(take, for: record.id)
            AudioTrackEditing.normalize(&project)
        }
        TuneRenderQueue.shared.schedule(session)
    }
}
