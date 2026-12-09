import Foundation

// MARK: - 61 · Undo in a room undoes only your own edits (BUILD61_ARCHITECT §A2.4, design §2.8; group J owns this file)
//
// Each of the participant's batches is kept with before- and after-images of every spot it wrote (a scalar, an
// element's own fields, a list's order or presence). Undo restores the before-image of each spot whose current value
// still equals the after-image, as new operations (computed with `RoomDiff` from the song now to the song with those
// spots restored), so it travels and orders like any edit. A spot someone else has changed since is left alone and
// reported ("Couldn't undo: Vera has already changed that spot"). Redo is the same with the images swapped.

public struct RoomUndo: Sendable {
    /// What a spot held before and after one of our batches.
    public struct Image: Sendable, Equatable {
        public enum Spot: Sendable, Equatable {
            case field(RoomField)
            case element(RoomPath)
            /// A list: its order only (`idsOnly`), or the whole list (presence, bulk replacement).
            case list(RoomCollection, parent: RoomPath?, idsOnly: Bool)
        }
        public var spot: Spot
        public var before: JSONValue?
        public var after: JSONValue?
        /// The element's preceding sibling before the batch (so a deleted element comes back in its place).
        public var previous: UUID?

        public var key: String {
            switch spot {
            case .field(let field): "set.\(field.rawValue)"
            case .element(let path): "el.\(path.collection.rawValue).\(path.id.uuidString)"
            case .list(let collection, let parent, _): "list.\(collection.rawValue)" + (parent.map { ".\($0.id.uuidString)" } ?? "")
            }
        }
    }

    public struct Entry: Sendable {
        public var images: [Image]
        public var time: Double
        public var keys: Set<String> { Set(images.map(\.key)) }
    }

    /// The outcome of an Undo or Redo: the operations to apply and send, and the spots left alone.
    public struct Result: Sendable {
        public var ops: [RoomOp]
        public var refused: [String]
        public var target: Project?
    }

    public static let depth = 80
    /// Edits of the same spots closer than this become one undo step (a fader drag).
    public static let coalesceSeconds = 1.5
    public private(set) var undoStack: [Entry] = []
    public private(set) var redoStack: [Entry] = []
    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Records one of our batches (clears Redo).
    public mutating func record(_ ops: [RoomOp], before: RoomTree, after: RoomTree, at time: Double) {
        let entry = Entry(images: Self.images(ops, before: before, after: after), time: time)
        guard !entry.images.isEmpty else { return }
        redoStack.removeAll()
        if var last = undoStack.last, time - last.time < Self.coalesceSeconds, entry.keys.isSubset(of: last.keys) {
            // Keep the oldest before-image, take the newest after-image.
            for image in entry.images { if let index = last.images.firstIndex(where: { $0.key == image.key }) { last.images[index].after = image.after } }
            last.time = time
            undoStack[undoStack.count - 1] = last
            return
        }
        undoStack.append(entry)
        if undoStack.count > Self.depth { undoStack.removeFirst() }
    }

    /// The value my latest edit wrote to a spot (for "Bring mine back").
    public func lastAfter(_ key: String) -> JSONValue? {
        for entry in undoStack.reversed() { if let image = entry.images.first(where: { $0.key == key }) { return image.after } }
        return nil
    }

    /// Forgets everything (the room ended).
    public mutating func reset() { undoStack.removeAll(); redoStack.removeAll() }

    public mutating func undo(current: Project) -> Result? { step(current: current, redo: false) }
    public mutating func redo(current: Project) -> Result? { step(current: current, redo: true) }

    private mutating func step(current: Project, redo: Bool) -> Result? {
        guard let entry = redo ? redoStack.popLast() : undoStack.popLast(), let now = try? RoomTree(current) else { return nil }
        var target = now
        var refused: [String] = []
        // Either stack holds steps the same way: `after` is what the step produced, undoing it restores `before`
        // (a Redo entry is the inverse of an Undo).
        for image in entry.images.reversed() {
            guard Self.current(image.spot, in: now) == Self.comparable(image.spot, image.after) else { refused.append(image.key); continue }
            Self.restore(image, value: image.before, in: &target)
        }
        // A child list the element did not have before goes again once its children are gone (`notes: nil`, not `[]`).
        for image in entry.images where !refused.contains(image.key) {
            guard case .element(let path) = image.spot, let spec = RoomSchema.specs[path.collection], !spec.children.isEmpty,
                  case .object(let restored)? = image.before, case .object(var object)? = target.full(path) else { continue }
            var changed = false
            for child in spec.children {
                guard let key = RoomSchema.specs[child]?.key, restored[key] == nil, object[key] == .array([]) else { continue }
                object[key] = nil; changed = true
            }
            guard changed, var items = target.list(path.collection, parent: path.parent),
                  let index = items.firstIndex(where: { RoomTree.id($0, spec) == path.id }) else { continue }
            items[index] = .object(object)
            target.setList(path.collection, parent: path.parent, items)
        }
        let ops = RoomDiff.ops(from: now, to: target)
        let project = try? target.project()
        // The inverse step goes on the other stack (only the spots that moved).
        if !ops.isEmpty {
            let inverse = Entry(images: Self.images(ops, before: now, after: target), time: entry.time)
            if redo { undoStack.append(inverse) } else { redoStack.append(inverse) }
        }
        return Result(ops: ops, refused: refused, target: project)
    }

    // Images.

    static func images(_ ops: [RoomOp], before b: RoomTree, after a: RoomTree) -> [Image] {
        var images: [Image] = []
        var seen = Set<String>()
        func add(_ image: Image) { if seen.insert(image.key).inserted { images.append(image) } }
        for op in ops {
            switch op {
            case .set(let field, _):
                add(Image(spot: .field(field), before: b.root[field.rawValue], after: a.root[field.rawValue]))
            case .upsert(let path, _), .delete(let path):
                add(Image(spot: .element(path), before: b.full(path), after: a.full(path), previous: previous(path, in: b)))
            case .order(let collection, _):
                add(Image(spot: .list(collection, parent: nil, idsOnly: true), before: list(collection, nil, b), after: list(collection, nil, a)))
            case .orderChildren(let parent, let collection, _):
                add(Image(spot: .list(collection, parent: parent, idsOnly: true), before: list(collection, parent, b), after: list(collection, parent, a)))
            case .listPresence(let collection, _):
                add(Image(spot: .list(collection, parent: nil, idsOnly: false), before: list(collection, nil, b), after: list(collection, nil, a)))
            case .replaceChildren(let parent, let collection, _):
                add(Image(spot: .list(collection, parent: parent, idsOnly: false), before: list(collection, parent, b), after: list(collection, parent, a)))
            }
        }
        return images
    }

    static func list(_ collection: RoomCollection, _ parent: RoomPath?, _ tree: RoomTree) -> JSONValue? {
        tree.list(collection, parent: parent).map { JSONValue.array($0) }
    }

    static func previous(_ path: RoomPath, in tree: RoomTree) -> UUID? {
        guard let spec = RoomSchema.specs[path.collection], let items = tree.list(path.collection, parent: path.parent),
              let index = items.firstIndex(where: { RoomTree.id($0, spec) == path.id }), index > 0 else { return nil }
        return RoomTree.id(items[index - 1], spec)
    }

    /// The value a spot is compared by: an element's own fields, a list's ids (order) or the whole list.
    static func comparable(_ spot: Image.Spot, _ value: JSONValue?) -> JSONValue? {
        guard let value else { return nil }
        switch spot {
        case .field: return value
        case .element(let path):
            guard let spec = RoomSchema.specs[path.collection] else { return value }
            return RoomTree.own(value, spec)
        case .list(let collection, _, let idsOnly):
            guard idsOnly, let spec = RoomSchema.specs[collection], case .array(let items) = value else { return value }
            return .array(items.map { item in RoomTree.id(item, spec).map { JSONValue.string($0.uuidString) } ?? .null })
        }
    }

    static func current(_ spot: Image.Spot, in tree: RoomTree) -> JSONValue? {
        switch spot {
        case .field(let field): return tree.root[field.rawValue]
        case .element(let path): return comparable(spot, tree.full(path))
        case .list(let collection, let parent, _): return comparable(spot, list(collection, parent, tree))
        }
    }

    /// Writes `value` (a before- or after-image) back into the spot.
    static func restore(_ image: Image, value: JSONValue?, in tree: inout RoomTree) {
        switch image.spot {
        case .field(let field):
            tree.root[field.rawValue] = value
        case .element(let path):
            guard let spec = RoomSchema.specs[path.collection] else { return }
            var items = tree.list(path.collection, parent: path.parent) ?? []
            let index = items.firstIndex { RoomTree.id($0, spec) == path.id }
            guard let value else {
                if let index { items.remove(at: index); tree.setList(path.collection, parent: path.parent, items) }
                return
            }
            if let index, case .object(var restored) = value, case .object(let existing) = items[index] {
                // Its own fields come back; the children it has now stay (they have their own images).
                for child in spec.children { if let key = RoomSchema.specs[child]?.key { restored[key] = existing[key] ?? (restored[key] != nil ? .array([]) : nil) } }
                items[index] = .object(restored)
            } else if index == nil {
                // It was deleted: back whole, after the element that preceded it.
                let position = image.previous.flatMap { previous in items.firstIndex { RoomTree.id($0, spec) == previous } }.map { $0 + 1 } ?? 0
                items.insert(value, at: min(position, items.count))
            }
            tree.setList(path.collection, parent: path.parent, items)
        case .list(let collection, let parent, let idsOnly):
            if idsOnly {
                guard let spec = RoomSchema.specs[collection], case .array(let order)? = value, let items = tree.list(collection, parent: parent) else { return }
                tree.setList(collection, parent: parent, RoomApply.reorder(items, order.compactMap { RoomTree.id($0, spec) }, collection))
            } else if case .array(let items)? = value {
                if parent != nil || tree.list(collection, parent: nil) == nil { tree.setList(collection, parent: parent, items) }
            } else {
                tree.setList(collection, parent: parent, nil)
            }
        }
    }
}
