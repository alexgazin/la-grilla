import Foundation

// MARK: - 61 · The room's operations (BUILD61_ARCHITECT §A2.4, §A2.7; group J owns this file)
//
// Clients never send editor events: after each `Session.withHistoryTransaction` the room hook
// (`RoomObserver.didCommit`) diffs the song's before and after state into element-level operations, at the
// granularity of `ProjectMerge` (scalars; tracks with their clips; patterns with their chords, drums and notes;
// sections; audio tracks and their clips; assets; markers; co-author notes; sung-note data). Elements are compared as
// encoded JSON, so a new optional field of an element travels without code. The host validates a batch on a copy
// (`Project.validate()`), orders it and broadcasts it.
//
// `RoomSchema` says where every coding key of `Project` goes: a scalar (`RoomField`), a collection, or excluded with
// a reason. The completeness test fails when `Project` gains a key that is none of these, so a build-60 or build-61
// field cannot silently stop syncing (D60-6).

/// The session's room hook: called on the main actor after every committed edit, undo, redo and merge, with the
/// song before and after. Nil while there is no room (the classic path).
@MainActor public protocol RoomObserver: AnyObject {
    func didCommit(before: Project, after: Project)
    /// 61 · J: Undo (or Redo) inside a room undoes only this participant's own edits. True when the room took it, so
    /// the global history is left alone.
    func roomUndo(redo: Bool) -> Bool
    /// 61 · J: Play or Stop inside a room is a request to the host (shared transport). True when the room took it.
    func roomTransport(play: Bool) -> Bool
}

public extension RoomObserver {
    func roomUndo(redo: Bool) -> Bool { false }
    func roomTransport(play: Bool) -> Bool { false }
}

/// A scalar of the song (`Project`'s own fields).
public enum RoomField: String, Codable, CaseIterable, Sendable {
    case name, bpm, keyRoot, minor, master, masterFX, masterEQ, feel, studioMix, scale, mastering
    case bassOctave, bassGate, license, publishing, midi, masterPlugins, arrangementRecipe, hasComposedEnding
    /// A teacher's beat, a harmony exercise and the "Make your version" credit travel with the song too.
    case assignment, harmonyAssignment, remixOf
    /// 69 · Backing-mode presets ("Without melody", …) are saved with the song, so the room carries them too.
    case backingPresets
    /// 84 · What the app wrote (`AppMusic`): a song asked for in the room replaces the app's own music, never a person's.
    case appMusic
    /// 85 · How the drums are played (`DrumTouch`), one setting for everybody in the room.
    case drumTouch
}

/// A collection whose order an operation may set.
public enum RoomCollection: String, Codable, CaseIterable, Sendable {
    case tracks, sections, patterns, audioTracks, audioAssets, markers, notes, clips, chords, drums, patternNotes, audioClips
    case voiceTakes
}

/// One element of the song by id.
public enum RoomPath: Codable, Hashable, Sendable {
    case track(UUID), clip(track: UUID, UUID), pattern(UUID), chord(pattern: UUID, UUID), drum(pattern: UUID, UUID)
    case note(pattern: UUID, UUID), section(UUID), audioTrack(UUID), audioClip(track: UUID, UUID), asset(UUID)
    case marker(UUID), projectNote(UUID), voiceTake(UUID)

    /// The element's own id.
    public var id: UUID {
        switch self {
        case .track(let id), .pattern(let id), .section(let id), .audioTrack(let id), .asset(let id), .marker(let id), .projectNote(let id), .voiceTake(let id): id
        case .clip(_, let id), .chord(_, let id), .drum(_, let id), .note(_, let id), .audioClip(_, let id): id
        }
    }
    /// The collection the element lives in.
    public var collection: RoomCollection {
        switch self {
        case .track: .tracks
        case .clip: .clips
        case .pattern: .patterns
        case .chord: .chords
        case .drum: .drums
        case .note: .patternNotes
        case .section: .sections
        case .audioTrack: .audioTracks
        case .audioClip: .audioClips
        case .asset: .audioAssets
        case .marker: .markers
        case .projectNote: .notes
        case .voiceTake: .voiceTakes
        }
    }
    /// The parent element of a child (a clip's track, a chord's pattern); nil for top-level elements.
    public var parent: RoomPath? {
        switch self {
        case .clip(let track, _): .track(track)
        case .chord(let pattern, _), .drum(let pattern, _), .note(let pattern, _): .pattern(pattern)
        case .audioClip(let track, _): .audioTrack(track)
        default: nil
        }
    }
    /// The path of element `id` in `collection` under `parent`.
    public static func make(_ collection: RoomCollection, parent: UUID?, id: UUID) -> RoomPath {
        switch collection {
        case .tracks: .track(id)
        case .clips: .clip(track: parent ?? id, id)
        case .patterns: .pattern(id)
        case .chords: .chord(pattern: parent ?? id, id)
        case .drums: .drum(pattern: parent ?? id, id)
        case .patternNotes: .note(pattern: parent ?? id, id)
        case .sections: .section(id)
        case .audioTracks: .audioTrack(id)
        case .audioClips: .audioClip(track: parent ?? id, id)
        case .audioAssets: .asset(id)
        case .markers: .marker(id)
        case .notes: .projectNote(id)
        case .voiceTakes: .voiceTake(id)
        }
    }
}

/// One change: a scalar, one element's own fields (children excluded), a delete, an order, or a bulk replacement
/// of a parent's children (more than 256 of them in one edit).
public enum RoomOp: Codable, Equatable, Sendable {
    case set(RoomField, JSONValue)
    case upsert(RoomPath, JSONValue)
    case delete(RoomPath)
    case order(RoomCollection, [UUID])
    case replaceChildren(RoomPath, RoomCollection, [JSONValue])
    /// The order of a parent's children (a pattern's chords, a track's clips).
    case orderChildren(RoomPath, RoomCollection, [UUID])
    /// Whether an optional top-level list exists at all (`markers: nil` and `markers: []` are different songs).
    case listPresence(RoomCollection, Bool)

    /// The element the operation writes, if any.
    public var path: RoomPath? {
        switch self {
        case .upsert(let path, _), .delete(let path): path
        default: nil
        }
    }
    /// A stable key for "the same spot" (conflicts, undo): the element, the scalar, or the list.
    public var spot: String {
        switch self {
        case .set(let field, _): "set.\(field.rawValue)"
        case .upsert(let path, _), .delete(let path): "el.\(path.collection.rawValue).\(path.id.uuidString)"
        case .order(let collection, _), .listPresence(let collection, _): "list.\(collection.rawValue)"
        case .replaceChildren(let parent, let collection, _), .orderChildren(let parent, let collection, _): "list.\(collection.rawValue).\(parent.id.uuidString)"
        }
    }
}

// MARK: - Schema: where every key of the song goes

public enum RoomSchema {
    /// One list of identified elements.
    public struct Spec: Sendable {
        public let collection: RoomCollection
        /// The JSON key in the parent.
        public let key: String
        /// The element's id key (`assetID` for sung-note data).
        public let idKey: String
        /// A non-optional array in the model (`Track.clips`), so it always exists in JSON.
        public let required: Bool
        public let children: [RoomCollection]
    }

    public static let specs: [RoomCollection: Spec] = [
        .tracks: Spec(collection: .tracks, key: "tracks", idKey: "id", required: true, children: [.clips]),
        .patterns: Spec(collection: .patterns, key: "patterns", idKey: "id", required: true, children: [.chords, .drums, .patternNotes]),
        .sections: Spec(collection: .sections, key: "sections", idKey: "id", required: true, children: []),
        .audioTracks: Spec(collection: .audioTracks, key: "audioTracks", idKey: "id", required: false, children: [.audioClips]),
        .audioAssets: Spec(collection: .audioAssets, key: "audioAssets", idKey: "id", required: false, children: []),
        .markers: Spec(collection: .markers, key: "markers", idKey: "id", required: false, children: []),
        .notes: Spec(collection: .notes, key: "notes", idKey: "id", required: false, children: []),
        .voiceTakes: Spec(collection: .voiceTakes, key: "voiceTakes", idKey: "assetID", required: false, children: []),
        .clips: Spec(collection: .clips, key: "clips", idKey: "id", required: true, children: []),
        .chords: Spec(collection: .chords, key: "chords", idKey: "id", required: true, children: []),
        .drums: Spec(collection: .drums, key: "drums", idKey: "id", required: true, children: []),
        .patternNotes: Spec(collection: .patternNotes, key: "notes", idKey: "id", required: false, children: []),
        .audioClips: Spec(collection: .audioClips, key: "clips", idKey: "id", required: true, children: []),
    ]

    /// The song's top-level lists, parents before the lists that point into them (assets before audio tracks).
    public static let topLevel: [RoomCollection] = [.audioAssets, .patterns, .tracks, .sections, .audioTracks, .voiceTakes, .markers, .notes]

    /// `Project` keys that never travel in a room, and why. Everything else is a `RoomField` or a top-level list.
    public static let excluded: [String: String] = [
        "id": "each device keeps its own copy (\"Summer (Anya's room)\")",
        "schemaVersion": "derived from the content after every apply (normalizeSchema)",
        "revision": "local save and history counter",
        "modified": "local timestamp",
        "performanceTakes": "Perform mode is not available in a room (architect §A2.4, v1)",
        "editLog": "this device's phrase-edit log",
        "recentlyDeleted": "this device's trash",
    ]

    /// Every stored property of `Project`, which is exactly its synthesized coding keys.
    public static var projectKeys: [String] {
        Mirror(reflecting: Project(name: "Keys")).children.compactMap(\.label)
    }

    /// Keys of the song the room neither carries nor excludes (the completeness test wants none).
    public static var unregisteredKeys: [String] {
        let fields = Set(RoomField.allCases.map(\.rawValue)), lists = Set(topLevel.compactMap { specs[$0]?.key })
        return projectKeys.filter { !fields.contains($0) && !lists.contains($0) && excluded[$0] == nil }
    }
}

// MARK: - The song as a JSON tree

/// A song as one mutable JSON object, the form operations are diffed and applied in.
public struct RoomTree: Equatable, Sendable {
    public var root: [String: JSONValue]

    public init(_ project: Project) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard case .object(let object) = try JSONDecoder().decode(JSONValue.self, from: encoder.encode(project)) else { throw MusicError.invalidProject }
        root = object
    }

    /// The song again, its schema in step with its content; `local` supplies the keys the room excludes.
    public func project(local: Project? = nil) throws -> Project {
        var object = root
        if let local {
            let own = try RoomTree(local).root
            for key in RoomSchema.excluded.keys { object[key] = own[key] }
        }
        var project = try JSONDecoder().decode(Project.self, from: JSONValue.object(object).data())
        project.normalizeSchema()
        return project
    }

    /// The room's part of the song: every key but the excluded ones.
    public var shared: [String: JSONValue] { root.filter { RoomSchema.excluded[$0.key] == nil } }

    static func id(_ value: JSONValue, _ spec: RoomSchema.Spec) -> UUID? {
        guard case .object(let object) = value, case .string(let text)? = object[spec.idKey] else { return nil }
        return UUID(uuidString: text)
    }

    /// The element's own fields: its children lists are replaced by `[]` (present) or left out (absent).
    static func own(_ value: JSONValue, _ spec: RoomSchema.Spec) -> JSONValue {
        guard case .object(var object) = value else { return value }
        for child in spec.children { if let key = RoomSchema.specs[child]?.key, object[key] != nil { object[key] = .array([]) } }
        return .object(object)
    }

    // Locating lists and elements.

    func list(_ collection: RoomCollection, parent: RoomPath?) -> [JSONValue]? {
        guard let spec = RoomSchema.specs[collection] else { return nil }
        if let parent {
            guard let element = element(parent), case .object(let object) = element, case .array(let items)? = object[spec.key] else { return nil }
            return items
        }
        guard case .array(let items)? = root[spec.key] else { return nil }
        return items
    }

    func element(_ path: RoomPath) -> JSONValue? {
        guard let spec = RoomSchema.specs[path.collection], let items = list(path.collection, parent: path.parent) else { return nil }
        return items.first { Self.id($0, spec) == path.id }
    }

    /// The element with its children (for before-images).
    public func full(_ path: RoomPath) -> JSONValue? { element(path) }

    /// Replaces a list (nil removes the key). Fails when the parent is gone.
    @discardableResult mutating func setList(_ collection: RoomCollection, parent: RoomPath?, _ items: [JSONValue]?) -> Bool {
        guard let spec = RoomSchema.specs[collection] else { return false }
        if let parent {
            guard let parentSpec = RoomSchema.specs[parent.collection], var siblings = list(parent.collection, parent: parent.parent),
                  let index = siblings.firstIndex(where: { Self.id($0, parentSpec) == parent.id }), case .object(var object) = siblings[index] else { return false }
            object[spec.key] = items.map { JSONValue.array($0) }
            siblings[index] = .object(object)
            return setList(parent.collection, parent: parent.parent, siblings)
        }
        root[spec.key] = items.map { JSONValue.array($0) }
        return true
    }
}

// MARK: - Diff

public enum RoomDiff {
    /// One parent's child operations above this count travel as one `replaceChildren` (architect §A2.4).
    public static let bulkChildren = 256

    /// The operations that turn `before` into `after` (empty when only excluded keys changed).
    public static func ops(from before: Project, to after: Project) -> [RoomOp] {
        guard let b = try? RoomTree(before), let a = try? RoomTree(after) else { return [] }
        return ops(from: b, to: a)
    }

    static func ops(from b: RoomTree, to a: RoomTree) -> [RoomOp] {
        var plan = Plan()
        for field in RoomField.allCases where b.root[field.rawValue] != a.root[field.rawValue] {
            plan.sets.append(.set(field, a.root[field.rawValue] ?? .null))
        }
        for collection in RoomSchema.topLevel {
            guard let spec = RoomSchema.specs[collection] else { continue }
            let old = b.root[spec.key], new = a.root[spec.key]
            if old == new { continue }
            if old == nil { plan.presenceOn.append(.listPresence(collection, true)) }
            if new == nil {
                // The whole list goes; its elements go with it.
                plan.presenceOff.append(.listPresence(collection, false))
                continue
            }
            plan.diffList(spec, parent: nil, before: old.flatMap(Self.items) ?? [], after: Self.items(new!) ?? [])
        }
        plan.bulk(limit: RoomProtocol.maximumOpsPerBatch)
        return plan.ops
    }

    static func items(_ value: JSONValue) -> [JSONValue]? {
        if case .array(let items) = value { return items }
        return nil
    }

    /// Operations grouped so a batch applies in a safe order: lists that appear, deletes, scalars, element upserts
    /// (parents before their children), orders, lists that disappear.
    struct Plan {
        var presenceOn: [RoomOp] = [], deletes: [RoomOp] = [], sets: [RoomOp] = [], upserts: [RoomOp] = []
        /// Child operations per parent (so a large group can become one `replaceChildren`).
        var groups: [(parent: RoomPath, collection: RoomCollection, ops: [RoomOp], all: [JSONValue])] = []
        var orders: [RoomOp] = [], presenceOff: [RoomOp] = []

        var ops: [RoomOp] {
            var children: [RoomOp] = []
            for group in groups { children += group.ops }
            // Child deletes first (they never depend on anything), then parents, then child upserts and orders.
            let childDeletes = children.filter { if case .delete = $0 { return true }; return false }
            let childRest = children.filter { if case .delete = $0 { return false }; return true }
            return presenceOn + deletes + childDeletes + sets + upserts + childRest + orders + presenceOff
        }

        mutating func bulk(limit: Int) {
            for index in groups.indices where groups[index].ops.count > RoomDiff.bulkChildren {
                groups[index].ops = [.replaceChildren(groups[index].parent, groups[index].collection, groups[index].all)]
            }
            // Still too many for one batch: the largest groups become one operation each.
            while ops.count > limit, let index = groups.indices.filter({ groups[$0].ops.count > 1 }).max(by: { groups[$0].ops.count < groups[$1].ops.count }) {
                groups[index].ops = [.replaceChildren(groups[index].parent, groups[index].collection, groups[index].all)]
            }
        }

        mutating func diffList(_ spec: RoomSchema.Spec, parent: RoomPath?, before: [JSONValue], after: [JSONValue]) {
            let oldByID = Dictionary(before.compactMap { item in RoomTree.id(item, spec).map { ($0, item) } }, uniquingKeysWith: { first, _ in first })
            let newIDs = after.compactMap { RoomTree.id($0, spec) }
            let newSet = Set(newIDs)
            var local: [RoomOp] = [], localOrders: [RoomOp] = []
            func path(_ id: UUID) -> RoomPath { RoomPath.make(spec.collection, parent: parent?.id, id: id) }
            for item in before { if let id = RoomTree.id(item, spec), !newSet.contains(id) { local.append(.delete(path(id))) } }
            var childGroups: [(RoomSchema.Spec, RoomPath, [JSONValue], [JSONValue])] = []
            for item in after {
                guard let id = RoomTree.id(item, spec) else { continue }
                let old = oldByID[id]
                if old == item { continue }
                let own = RoomTree.own(item, spec)
                if old.map({ RoomTree.own($0, spec) }) != own { local.append(.upsert(path(id), own)) }
                for child in spec.children {
                    guard let childSpec = RoomSchema.specs[child], case .object(let object) = item, let value = object[childSpec.key], let new = RoomDiff.items(value) else { continue }
                    var oldChildren: [JSONValue] = []
                    if let old, case .object(let oldObject) = old, let value = oldObject[childSpec.key] { oldChildren = RoomDiff.items(value) ?? [] }
                    if oldChildren != new { childGroups.append((childSpec, path(id), oldChildren, new)) }
                }
            }
            // The order the list has once deletes and appends are applied; anything else needs an order operation.
            let expected = before.compactMap { RoomTree.id($0, spec) }.filter(newSet.contains) + newIDs.filter { oldByID[$0] == nil }
            if expected != newIDs {
                if let parent { localOrders.append(.orderChildren(parent, spec.collection, newIDs)) } else { localOrders.append(.order(spec.collection, newIDs)) }
            }
            if let parent {
                groups.append((parent, spec.collection, local + localOrders, after))
            } else {
                for op in local { if case .delete = op { deletes.append(op) } else { upserts.append(op) } }
                orders += localOrders
            }
            for (childSpec, childParent, old, new) in childGroups { diffList(childSpec, parent: childParent, before: old, after: new) }
        }
    }

    /// D60-6 and the build-61 fields: every model field added since build 59 that the room must carry. The
    /// completeness test fails when one of them, or any new coding key, is neither registered nor excluded.
    public static let fieldsSince59: [String] = [
        // 60 · audio track 2.0, vocal studio, Voice 2.0
        "AudioTrack.kind", "AudioTrack.input", "AudioTrack.inserts", "AudioTrack.sends", "AudioTrack.tune", "AudioTrack.takeGroups",
        "AudioTrack.harmonies", "AudioTrack.double", "AudioTrack.vocoder", "AudioClip.pan", "AudioClip.fadeShape",
        "AudioAssetRecord.channels", "AudioAssetRecord.encoding", "Project.voiceTakes", "SectionBacking.players", "Clip.loopID",
        "Track.guideVoice",
        // 61
        "Track.instrumentPlugin", "Track.pluginFreeze", "AudioTrack.stem", "AudioAssetRecord.stem", "Project.mastering",
        // 69 · backing mode
        "Project.backingPresets",
        // 84 · what the app wrote and chose
        "Project.appMusic",
        // 85 · how the drums are played
        "Project.drumTouch",
    ]
}

// MARK: - Apply

public enum RoomApply {
    /// What an apply did: the song, the operations that took effect (normalised), and those dropped because their
    /// element or its parent is gone (or `refuse` said no).
    public struct Outcome: Sendable {
        public var project: Project
        public var applied: [RoomOp]
        public var dropped: [RoomOp]
    }

    /// Applies `ops` to a copy of `project` and validates the result; throws when the song would be invalid (the
    /// host then rejects the whole batch). `local` keeps the keys the room excludes (default: `project`'s own).
    /// `validate: false` only for the host's own verdicts replayed on a guest (the host validated them already).
    public static func apply(_ ops: [RoomOp], to project: Project, local: Project? = nil, validate: Bool = true, refuse: (RoomOp) -> Bool = { _ in false }) throws -> Outcome {
        var tree = try RoomTree(project)
        var applied: [RoomOp] = [], dropped: [RoomOp] = []
        for op in ops {
            if !refuse(op), apply(op, to: &tree) { applied.append(op) } else { dropped.append(op) }
        }
        var result = try tree.project(local: local)
        result.id = (local ?? project).id
        if validate { try result.validate() }
        return Outcome(project: result, applied: applied, dropped: dropped)
    }

    /// One operation on the tree; false when its target (or the target's parent) is gone.
    @discardableResult public static func apply(_ op: RoomOp, to tree: inout RoomTree) -> Bool {
        switch op {
        case .set(let field, let value):
            if value == .null { tree.root[field.rawValue] = nil } else { tree.root[field.rawValue] = value }
            return true
        case .listPresence(let collection, let present):
            guard let spec = RoomSchema.specs[collection], !spec.required else { return false }
            if !present { tree.root[spec.key] = nil } else if tree.root[spec.key] == nil { tree.root[spec.key] = .array([]) }
            return true
        case .upsert(let path, let value):
            return upsert(path, value, in: &tree)
        case .delete(let path):
            guard let spec = RoomSchema.specs[path.collection], var items = tree.list(path.collection, parent: path.parent),
                  let index = items.firstIndex(where: { RoomTree.id($0, spec) == path.id }) else { return false }
            items.remove(at: index)
            return tree.setList(path.collection, parent: path.parent, items)
        case .order(let collection, let ids):
            guard let items = tree.list(collection, parent: nil) else { return false }
            return tree.setList(collection, parent: nil, reorder(items, ids, collection))
        case .orderChildren(let parent, let collection, let ids):
            guard let items = tree.list(collection, parent: parent) else { return false }
            return tree.setList(collection, parent: parent, reorder(items, ids, collection))
        case .replaceChildren(let parent, let collection, let values):
            guard tree.element(parent) != nil else { return false }
            return tree.setList(collection, parent: parent, values)
        }
    }

    static func upsert(_ path: RoomPath, _ value: JSONValue, in tree: inout RoomTree) -> Bool {
        guard let spec = RoomSchema.specs[path.collection], case .object(var object) = value, RoomTree.id(value, spec) == path.id else { return false }
        if let parent = path.parent, tree.element(parent) == nil { return false }
        var items = tree.list(path.collection, parent: path.parent)
        if items == nil {
            // An optional list that does not exist yet (top level: `listPresence` comes first; children: the parent's
            // own fields say whether it exists).
            guard path.parent == nil || spec.required == false else { return false }
            items = []
        }
        guard var list = items else { return false }
        if let index = list.firstIndex(where: { RoomTree.id($0, spec) == path.id }) {
            // Keep the element's children; the new own fields say which children lists exist.
            if case .object(let existing) = list[index] {
                for child in spec.children {
                    guard let key = RoomSchema.specs[child]?.key else { continue }
                    if object[key] != nil { object[key] = existing[key] ?? .array([]) }
                }
            }
            list[index] = .object(object)
        } else {
            list.append(.object(object))
        }
        return tree.setList(path.collection, parent: path.parent, list)
    }

    /// The elements named in `ids` in that order, then the others as they were (deterministic on every device).
    static func reorder(_ items: [JSONValue], _ ids: [UUID], _ collection: RoomCollection) -> [JSONValue] {
        guard let spec = RoomSchema.specs[collection] else { return items }
        let byID = Dictionary(items.compactMap { item in RoomTree.id(item, spec).map { ($0, item) } }, uniquingKeysWith: { first, _ in first })
        let named = Set(ids)
        return ids.compactMap { byID[$0] } + items.filter { RoomTree.id($0, spec).map { !named.contains($0) } ?? true }
    }
}

// The room's payloads are JSON values both ways (57's `JSONValue` was encode-only). JSON has one number type, so an
// integral double (96.0) comes back as `.int(96)`: compare numbers by value, not by case.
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

    /// The number as a Double (`.int` or `.double`), nil otherwise.
    public var number: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }
}
