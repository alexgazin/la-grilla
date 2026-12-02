import Foundation

// MARK: - 61 · The room's operations (BUILD61_ARCHITECT §A2.4, §A2.7; group J owns this file)
//
// Clients never send editor events: after each `Session.withHistoryTransaction` the room hook
// (`RoomObserver.didCommit`) diffs the song's before and after state into element-level operations, at the
// granularity of `ProjectMerge` (scalars; tracks with their clips; patterns with their chords, drums and notes;
// sections; audio tracks and their clips; assets). Elements are compared as encoded JSON, so a new optional field
// travels without code. The host validates a batch on a copy (`Project.validate()`), orders it and broadcasts it.
//
// Step 0 holds the operation types, the observer the session calls and the list of model fields builds 60 and 61
// added (D60-6), which the completeness test must see registered or excluded. Group J adds `RoomDiff.ops`, the host
// apply, rebase, tombstones, own-only undo, `ProjectMerge` for audio tracks and the completeness test.

/// The session's room hook: called on the main actor after every committed edit, undo, redo and merge, with the
/// song before and after. Nil while there is no room (the classic path).
@MainActor public protocol RoomObserver: AnyObject {
    func didCommit(before: Project, after: Project)
}

/// A scalar of the song (`Project`'s own fields).
public enum RoomField: String, Codable, CaseIterable, Sendable {
    case name, bpm, keyRoot, minor, master, masterFX, masterEQ, feel, studioMix, scale, mastering
    case bassOctave, bassGate, license, publishing, midi, masterPlugins, arrangementRecipe, hasComposedEnding
}

/// A collection whose order an operation may set.
public enum RoomCollection: String, Codable, CaseIterable, Sendable {
    case tracks, sections, patterns, audioTracks, audioAssets, markers, notes, clips, chords, drums, patternNotes, audioClips
}

/// One element of the song by id.
public enum RoomPath: Codable, Hashable, Sendable {
    case track(UUID), clip(track: UUID, UUID), pattern(UUID), chord(pattern: UUID, UUID), drum(pattern: UUID, UUID)
    case note(pattern: UUID, UUID), section(UUID), audioTrack(UUID), audioClip(track: UUID, UUID), asset(UUID)
    case marker(UUID), projectNote(UUID), voiceTake(UUID)
}

/// One change: a scalar, one element's own fields (children excluded), a delete, an order, or a bulk replacement
/// of a parent's children (more than 256 of them in one edit).
public enum RoomOp: Codable, Equatable, Sendable {
    case set(RoomField, JSONValue)
    case upsert(RoomPath, JSONValue)
    case delete(RoomPath)
    case order(RoomCollection, [UUID])
    case replaceChildren(RoomPath, RoomCollection, [JSONValue])
}

public enum RoomDiff {
    /// The operations that turn `before` into `after`. Step 0: none (group J).
    public static func ops(from before: Project, to after: Project) -> [RoomOp] { [] }

    /// D60-6 and the build-61 fields: every model field added since build 59 that the room must carry. The
    /// completeness test (group J) fails when one of them, or any new coding key, is neither registered nor excluded.
    public static let fieldsSince59: [String] = [
        // 60 · audio track 2.0, vocal studio, Voice 2.0
        "AudioTrack.kind", "AudioTrack.input", "AudioTrack.inserts", "AudioTrack.sends", "AudioTrack.tune", "AudioTrack.takeGroups",
        "AudioTrack.harmonies", "AudioTrack.double", "AudioTrack.vocoder", "AudioClip.pan", "AudioClip.fadeShape",
        "AudioAssetRecord.channels", "AudioAssetRecord.encoding", "Project.voiceTakes", "SectionBacking.players", "Clip.loopID",
        "Track.guideVoice",
        // 61
        "Track.instrumentPlugin", "Track.pluginFreeze", "AudioTrack.stem", "AudioAssetRecord.stem", "Project.mastering",
    ]
}

// The room's payloads are JSON values both ways (57's `JSONValue` was encode-only). JSON has one number type, so an
// integral double (96.0) comes back as `.int(96)`: compare numbers by value, not by case (group J).
extension JSONValue: Decodable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }
}
