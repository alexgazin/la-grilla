import Foundation

/// U8 · Something deleted from a song (a track, a drum take, a clip) kept inside the
/// project for 30 days, so it can come back after a relaunch, when Undo is gone.
public struct DeletedItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case track, take, clip
        /// 60: a recorded audio track with its chain, comps and the records of its takes. A song with
        /// one in its trash is schema 17, so an older app never meets this kind.
        case audioTrack
    }
    public var id: UUID = UUID()
    public var kind: Kind
    public var deletedAt: Date
    /// Display name at the time of deletion ("Melody 2", "Drums", take number).
    public var name: String
    /// .track: the whole track; .clip: nil (see `clip`).
    public var track: Track?
    /// Patterns the item plays, so it sounds the same when it comes back.
    public var patterns: [Pattern]?
    /// .track: original position; .take/.clip: the owning track.
    public var trackIndex: Int?
    public var trackID: UUID?
    /// .take: the pattern the take was recorded over, the take and its hits.
    public var patternID: UUID?
    public var take: DrumTake?
    public var hits: [DrumEvent]?
    /// .clip: the clip itself.
    public var clip: Clip?
    /// 60 · .audioTrack: the track as it was (clips, chain, sends, tune, comps, harmonies, double),
    /// the records of the recordings only it used and their sung notes. The files stay in the
    /// project's package while the item is in the trash (`ProjectTrash.referencedAssets`).
    public var audioTrack: AudioTrack?
    public var audioAssets: [AudioAssetRecord]?
    public var voiceTakes: [VoiceTakeData]?
}

public enum ProjectTrashError: Error, LocalizedError, Equatable {
    case missing, noRoom, trackLimit
    /// 60: restoring an audio track would pass the song's audio track or recording limit.
    case audioLimit
    public var errorDescription: String? {
        let key = switch self {
        case .missing: "The place this came from no longer exists."
        case .noRoom: "Something else now plays in that spot. Clear it first, then restore."
        case .trackLimit: "This song already has 8 tracks. Delete one to restore this track."
        case .audioLimit: "The song has as many recordings as it can keep. Delete takes you do not use."
        }
        return NSLocalizedString(key, comment: "Recently deleted")
    }
}

public enum ProjectTrash {
    public static let retentionDays = 30
    public static let itemLimit = 200
    public static let byteLimit = 2_000_000

    /// Items still in the trash (not expired), newest first.
    public static func items(in project: Project, now: Date = Date()) -> [DeletedItem] {
        (project.recentlyDeleted ?? []).filter { now.timeIntervalSince($0.deletedAt) < Double(retentionDays) * 86_400 }
            .sorted { $0.deletedAt > $1.deletedAt }
    }

    public static func daysLeft(_ item: DeletedItem, now: Date = Date()) -> Int {
        max(0, retentionDays - Int(now.timeIntervalSince(item.deletedAt) / 86_400))
    }

    // MARK: Deleting into the trash (each is part of one edit)

    public static func deleteTrack(_ id: UUID, in project: inout Project, now: Date = Date()) throws {
        guard let index = project.tracks.firstIndex(where: { $0.id == id }) else { throw MusicError.invalidProject }
        let track = project.tracks[index]
        let used = Set(track.clips.flatMap { [$0.patternID] + ($0.variants ?? []) })
        let patterns = project.patterns.filter { used.contains($0.id) }
        try project.deleteTrack(id)
        push(DeletedItem(kind: .track, deletedAt: now, name: track.displayName, track: track, patterns: patterns, trackIndex: index, trackID: id), into: &project)
    }

    public static func deleteTake(_ take: UUID, pattern patternID: UUID, in project: inout Project, now: Date = Date()) throws {
        guard let index = project.patterns.firstIndex(where: { $0.id == patternID }),
              let record = project.patterns[index].drumTakes?.first(where: { $0.id == take }) else { throw MusicError.invalidProject }
        let hits = project.patterns[index].drums.filter { $0.take == take }
        let owner = project.tracks.first { $0.clips.contains { $0.patternID == patternID } }
        DrumTakes.delete(&project.patterns[index], take: take)
        push(DeletedItem(kind: .take, deletedAt: now, name: String(record.number), trackID: owner?.id, patternID: patternID, take: record, hits: hits), into: &project)
    }

    public static func deleteClip(_ clipID: UUID, track trackID: UUID, in project: inout Project, now: Date = Date()) throws {
        guard let trackIndex = project.tracks.firstIndex(where: { $0.id == trackID }),
              let clip = project.tracks[trackIndex].clips.first(where: { $0.id == clipID }) else { throw MusicError.invalidProject }
        let used = Set([clip.patternID] + (clip.variants ?? []))
        let patterns = project.patterns.filter { used.contains($0.id) }
        let payload = ArrangementDragPayload(project: project, trackID: trackID, clipID: clipID)
        try ClipEditing.delete(payload, in: &project)
        push(DeletedItem(kind: .clip, deletedAt: now, name: project.tracks[trackIndex].displayName, patterns: patterns, trackID: trackID, clip: clip), into: &project)
    }

    /// 60 · Moves an audio track to the trash with everything it plays: its 60 fields pass through
    /// unchanged, and the records (and sung notes) of the recordings no other part of the song uses
    /// leave the song with it, so the song's limits and exports no longer count them. Their files stay
    /// in the package until the item expires or is removed (`referencedAssets`).
    public static func deleteAudioTrack(_ id: UUID, in project: inout Project, now: Date = Date()) throws {
        guard let index = project.audioTracks?.firstIndex(where: { $0.id == id }) else { throw MusicError.invalidProject }
        let track = project.audioTracks![index]
        let before = project.audioAssets ?? [], notes = project.voiceTakes ?? []
        AudioTrackEditing.removeTrack(id, from: &project)
        let kept = Set((project.audioAssets ?? []).map(\.id))
        let gone = before.filter { !kept.contains($0.id) }, goneIDs = Set(gone.map(\.id))
        let goneNotes = notes.filter { goneIDs.contains($0.assetID) }
        push(DeletedItem(kind: .audioTrack, deletedAt: now, name: track.name, trackIndex: index, trackID: id, audioTrack: track,
                         audioAssets: gone.isEmpty ? nil : gone, voiceTakes: goneNotes.isEmpty ? nil : goneNotes), into: &project)
        AudioTrackEditing.normalize(&project)
    }

    /// 60 · Recordings the trash still holds (audio tracks deleted less than 30 days ago): the app
    /// keeps their files when it cleans up takes nothing uses.
    public static func referencedAssets(in project: Project) -> Set<UUID> {
        var ids = Set<UUID>()
        for item in project.recentlyDeleted ?? [] {
            ids.formUnion((item.audioAssets ?? []).map(\.id))
            guard let track = item.audioTrack else { continue }
            ids.formUnion(track.clips.map(\.assetID))
            for group in track.takeGroups ?? [] { ids.formUnion(group.takes.map(\.assetID)) }
        }
        return ids
    }

    /// Adds an item, then drops the oldest ones beyond the item and size limits.
    static func push(_ item: DeletedItem, into project: inout Project) {
        let audio2 = project.usesAudio2
        defer { if project.usesAudio2 != audio2 { AudioTrackEditing.normalize(&project) } }
        // Expired items leave with the next deletion; nothing is purged silently on open.
        var list = (project.recentlyDeleted ?? []).filter { item.deletedAt.timeIntervalSince($0.deletedAt) < Double(retentionDays) * 86_400 } + [item]
        list.sort { $0.deletedAt < $1.deletedAt }
        while list.count > itemLimit { list.removeFirst() }
        let encoder = JSONEncoder()
        while list.count > 1, ((try? encoder.encode(list).count) ?? 0) > byteLimit { list.removeFirst() }
        project.recentlyDeleted = list.isEmpty ? nil : list
    }

    // MARK: Restoring

    public static func restore(_ id: UUID, in project: inout Project) throws {
        guard let item = project.recentlyDeleted?.first(where: { $0.id == id }) else { throw ProjectTrashError.missing }
        var candidate = project
        candidate.recentlyDeleted?.removeAll { $0.id == id }
        if candidate.recentlyDeleted?.isEmpty == true { candidate.recentlyDeleted = nil }
        switch item.kind {
        case .track: try restoreTrack(item, in: &candidate)
        case .take: try restoreTake(item, in: &candidate)
        case .clip: try restoreClip(item, in: &candidate)
        case .audioTrack: try restoreAudioTrack(item, in: &candidate)
        }
        // 60: an audio track (back in the song, or gone from the trash) can change the schema.
        if candidate.usesAudio2 != project.usesAudio2 || item.kind == .audioTrack { AudioTrackEditing.normalize(&candidate) }
        try candidate.validate()
        project = candidate
    }

    private static func addMissingPatterns(_ patterns: [Pattern]?, to project: inout Project) {
        let present = Set(project.patterns.map(\.id))
        project.patterns += (patterns ?? []).filter { !present.contains($0.id) }
    }

    /// Keeps only the parts of clips that still fit inside the song.
    private static func fitting(_ clips: [Clip], length: Int) -> [Clip] {
        clips.compactMap { clip in
            guard clip.start < length else { return nil }
            var fitted = clip; fitted.length = min(clip.length, length - clip.start); return fitted
        }
    }

    private static func restoreTrack(_ item: DeletedItem, in project: inout Project) throws {
        guard var track = item.track else { throw ProjectTrashError.missing }
        guard project.tracks.count < 8 else { throw ProjectTrashError.trackLimit }
        guard !project.tracks.contains(where: { $0.id == track.id }) else { throw ProjectTrashError.noRoom }
        addMissingPatterns(item.patterns, to: &project)
        if track.role != .bass { track.clips = fitting(track.clips, length: project.length) }
        project.tracks.insert(track, at: min(max(2, item.trackIndex ?? project.tracks.count), project.tracks.count))
    }

    /// 60 · The audio track comes back where it was, with its recordings' records and sung notes;
    /// clips and comps past the song's end now are dropped.
    private static func restoreAudioTrack(_ item: DeletedItem, in project: inout Project) throws {
        guard var track = item.audioTrack else { throw ProjectTrashError.missing }
        var tracks = project.audioTracks ?? []
        guard tracks.count < AudioTrackEditing.maximumTracks else { throw ProjectTrashError.trackLimit }
        guard !tracks.contains(where: { $0.id == track.id }) else { throw ProjectTrashError.noRoom }
        var assets = project.audioAssets ?? []
        let present = Set(assets.map(\.id))
        assets += (item.audioAssets ?? []).filter { !present.contains($0.id) }
        guard assets.count <= AudioTrackEditing.maximumTakes else { throw ProjectTrashError.audioLimit }
        let known = Set(assets.map(\.id))
        track.clips = track.clips.filter { $0.start < project.length && known.contains($0.assetID) }
        track.takeGroups = track.takeGroups.map { groups in groups.filter { $0.end <= project.length && $0.takes.allSatisfy { known.contains($0.assetID) } } }
        if track.takeGroups?.isEmpty == true { track.takeGroups = nil }
        if let take = track.double?.take, !(track.takeGroups ?? []).contains(where: { $0.take(take) != nil }) { track.double = nil }
        track.harmonies = track.harmonies.map { lines in lines.map { line in
            var kept = line
            kept.notes = line.notes.filter { $0.tick + $0.duration <= project.length }
            return kept
        } }
        tracks.insert(track, at: min(max(0, item.trackIndex ?? tracks.count), tracks.count))
        project.audioTracks = tracks
        project.audioAssets = assets.isEmpty ? nil : assets
        let sung = Set((project.voiceTakes ?? []).map(\.assetID))
        let restoredNotes = (item.voiceTakes ?? []).filter { !sung.contains($0.assetID) && known.contains($0.assetID) }
        if !restoredNotes.isEmpty { project.voiceTakes = (project.voiceTakes ?? []) + restoredNotes }
        AudioTrackEditing.removeUnusedTakes(&project)
    }

    private static func restoreTake(_ item: DeletedItem, in project: inout Project) throws {
        guard let patternID = item.patternID, let take = item.take,
              let index = project.patterns.firstIndex(where: { $0.id == patternID }) else { throw ProjectTrashError.missing }
        var pattern = project.patterns[index]
        guard !(pattern.drumTakes ?? []).contains(where: { $0.id == take.id }) else { throw ProjectTrashError.noRoom }
        let present = Set(pattern.drums.map(\.id))
        pattern.drums += (item.hits ?? []).filter { $0.tick >= 0 && $0.tick < pattern.length && !present.contains($0.id) }
        var restored = take
        if (pattern.drumTakes ?? []).contains(where: { $0.number == take.number }) {
            restored.number = ((pattern.drumTakes ?? []).map(\.number).max() ?? 0) + 1
        }
        pattern.drumTakes = (pattern.drumTakes ?? []) + [restored]
        project.patterns[index] = pattern
    }

    private static func restoreClip(_ item: DeletedItem, in project: inout Project) throws {
        guard let clip = item.clip, let trackID = item.trackID,
              let index = project.tracks.firstIndex(where: { $0.id == trackID }) else { throw ProjectTrashError.missing }
        guard let fitted = fitting([clip], length: project.length).first else { throw ProjectTrashError.missing }
        let range = fitted.start..<fitted.start + fitted.length
        guard !project.tracks[index].clips.contains(where: { ($0.start..<$0.start + $0.length).overlaps(range) || $0.id == clip.id }) else {
            throw ProjectTrashError.noRoom
        }
        addMissingPatterns(item.patterns, to: &project)
        project.tracks[index].clips.append(fitted)
        project.tracks[index].clips.sort { $0.start < $1.start }
    }

    /// Removes items older than the retention period; returns how many went.
    @discardableResult public static func purge(_ project: inout Project, now: Date = Date()) -> Int {
        guard let list = project.recentlyDeleted else { return 0 }
        // 60: an expired audio track can take the song back from schema 17.
        let audio2 = project.usesAudio2
        defer { if project.usesAudio2 != audio2 { AudioTrackEditing.normalize(&project) } }
        let kept = list.filter { now.timeIntervalSince($0.deletedAt) < Double(retentionDays) * 86_400 }
        project.recentlyDeleted = kept.isEmpty ? nil : kept
        return list.count - kept.count
    }
}
