import Foundation

// MARK: - 61 · A guest in the room (BUILD61_ARCHITECT §A2.4–§A2.7; group J owns this file)
//
// The guest keeps `confirmed` (the host's song at revision N) and its `pending` batches; `displayed` is confirmed plus
// pending, applied in order. Its own edits show at once (optimistic) and travel as batches (several quick ones merge
// into one, at most 20 a second). When the host applies someone else's batch the guest applies it to `confirmed` and
// rebases its pending batches on top; its own echo clears the batch. A pending edit whose element is gone is dropped,
// and the guest's copy before that is saved in Versions. After a dropped connection the guest keeps editing
// ("Keep editing; your changes go back to the room on their own"); back within the host's log it replays what it
// missed, keeps the room's version where both changed the same spot, and sends the rest; outside the log the host
// merges its copy with `ProjectMerge`. Either way its copy before the merge goes to Versions as "Mine before merge".

public final class RoomClient {
    public enum Closure: Equatable, Sendable {
        case closedByHost, removed, left, failed
        case denied(RoomRefusal, hostName: String)
        case versionMismatch(hostName: String)
    }

    public enum Phase: Equatable, Sendable {
        case connecting
        /// Both screens show `code`; the host decides.
        case waiting(code: String)
        /// The song and its sounds arrive.
        case receiving(received: Int, total: Int)
        case joined
        /// The connection dropped; edits keep going into `pending`.
        case offline
        case closed(Closure)
    }

    public enum Event: Sendable {
        case phase(Phase)
        /// The room changed what this guest shows (someone's edit, a rejected batch, a resync, an undo).
        case displayed(Project)
        /// Someone overwrote one of my edits without having seen it (design §2.10's soft conflict).
        case conflict(RoomConflict)
        /// My copy before the room dropped some of my edits (their element was deleted, or a batch was refused).
        case lostEdits(Project, by: RoomParticipant?)
        case rejected(RoomRefusal)
        case transport(RoomTransportState)
        case presence(RoomPresence)
        case roster
        /// Back after a dropped connection (`saveVersion` is my copy before the merge).
        case merged(RoomMergeReport, mineBefore: Project)
        case undoRefused(by: RoomParticipant?)
    }

    public struct Pending: Sendable {
        public var batch: RoomBatch
        public var sent: Bool
        /// Made while the connection was down.
        public var offline: Bool
    }

    public let crypto: any RoomCrypto
    public let appBuild: String
    public private(set) var name: String
    public let deviceClass: String
    public private(set) var phase: Phase = .connecting
    public private(set) var me: RoomParticipant?
    public private(set) var participants: [RoomParticipant] = []
    public private(set) var settings = RoomSettings()
    public private(set) var transport = RoomTransportState()
    public private(set) var roomID: UUID?
    public private(set) var roomName = ""
    public private(set) var hostName = ""
    public private(set) var confirmed: Project?
    public private(set) var revision = 0
    public private(set) var pending: [Pending] = []
    public private(set) var displayed: Project?
    public private(set) var clock = RoomClock()
    public private(set) var ledger = RoomLedger()
    public private(set) var undo = RoomUndo()
    public private(set) var presence: [UUID: RoomFocus] = [:]
    public private(set) var code: String?
    public var assets: RoomAssetStore?
    public var onEvent: ((Event) -> Void)?
    private let now: () -> Double
    private var link: RoomLink?
    private var peer: RoomPeer?
    private var handshake: RoomGuestHandshake?
    private var secret: String?
    private var rejoining = false
    private var mineBeforeRejoin: Project?
    private var lastSend = -Double.infinity, nextPing = -Double.infinity
    private var lastPresence = -Double.infinity, queuedPresence: RoomFocus?
    // Receiving the song and its sounds.
    private var wanted: [RoomAsset] = []
    private var progress: [String: Int] = [:]
    private var blobs = RoomMemoryAssets()
    private var welcomeWaiting: RoomWelcome?
    /// Send at most this often; quicker edits merge into one batch.
    public static let sendInterval = 0.05

    public init(name: String, deviceClass: String = "phone", crypto: any RoomCrypto, appBuild: String, link: RoomLink? = nil, clock: @escaping () -> Double) {
        self.name = String(name.prefix(40)); self.deviceClass = deviceClass; self.crypto = crypto; self.appBuild = appBuild; self.link = link; now = clock
    }

    public var isConnected: Bool { peer.map { !$0.isClosed } ?? false }
    public var host: RoomParticipant? { participants.first { $0.isHost } }
    public func participant(_ id: UUID) -> RoomParticipant? { participants.first { $0.id == id } }
    public var hasUnconfirmedEdits: Bool { !pending.isEmpty }

    // MARK: Connecting

    /// Joins over `transport` (first time) or comes back after a dropped connection (with the rejoin secret).
    public func connect(_ transport: RoomTransport) {
        peer?.onClosed = nil
        peer?.close()
        let peer = RoomPeer(transport)
        self.peer = peer
        rejoining = me != nil && secret != nil
        handshake = RoomGuestHandshake(crypto: crypto, name: name, deviceClass: deviceClass, appBuild: appBuild, link: rejoining ? nil : link,
                                       rejoin: rejoining ? me.map { ($0.id, secret ?? "") } : nil)
        peer.onMessage = { [weak self] message in self?.receive(message) }
        peer.onClosed = { [weak self] in self?.disconnected() }
        if !rejoining { set(.connecting) }
    }

    /// "Leave the room": the guest keeps its copy.
    public func leave() {
        peer?.send(.bye(RoomBye(reason: .leave)))
        peer?.onClosed = nil
        peer?.close()
        set(.closed(.left))
    }

    /// "Cancel" while waiting for the host.
    public func cancel() {
        peer?.onClosed = nil
        peer?.close()
        set(.closed(.left))
    }

    private func set(_ next: Phase) {
        guard phase != next else { return }
        phase = next
        onEvent?(.phase(next))
    }

    private func disconnected() {
        switch phase {
        case .joined, .offline: set(.offline)
        case .closed: break
        default: set(.closed(.failed))
        }
    }

    // MARK: Messages

    private func receive(_ message: RoomMessage) {
        switch message {
        case .hello(let hello): hostHello(hello)
        case .admit(let admit): admitted(admit)
        case .deny(let deny):
            set(.closed(deny.reason == .version ? .versionMismatch(hostName: deny.hostName) : .denied(deny.reason, hostName: deny.hostName)))
            peer?.onClosed = nil
        case .welcome(let welcome): welcomed(welcome)
        case .applied(let applied): apply(applied)
        case .rejected(let rejected): refuse(rejected)
        case .resync(let resync): resynced(resync)
        case .rejoin(let done): replayDone(done)
        case .transport(let message): if let state = message.state, state.sequence >= transport.sequence { transport = state; onEvent?(.transport(state)) }
        case .pong(let pong):
            if let t2 = pong.t2, let t3 = pong.t3 { clock.add(RoomClockSample(t1: pong.t1, t2: t2, t3: t3, t4: now())) }
        case .presence(let value): presence[value.participant] = value.focus; onEvent?(.presence(value))
        case .roster(let roster): participants = roster.participants; settings = roster.settings; onEvent?(.roster); fetchMissing()
        case .assetChunk(let chunk): received(chunk)
        case .assetDone(let done): if !done.ok { unavailable.insert(done.sha256); finishAsset(done.sha256, ok: false) }
        case .assetWant(let want): serve(want)
        case .bye(let bye):
            peer?.onClosed = nil
            peer?.close()
            set(.closed(bye.reason == .remove ? .removed : .closedByHost))
        default: break
        }
    }

    private func hostHello(_ hello: RoomHello) {
        guard var handshake else { return }
        do {
            let answer = try handshake.receive(hello)
            self.handshake = handshake
            peer?.send(.hello(answer))
            peer?.channel = handshake.channel
            code = handshake.code
            if !rejoining { hostName = hello.name; set(.waiting(code: handshake.code ?? "")) }
        } catch RoomHandshakeError.version {
            set(.closed(.versionMismatch(hostName: hello.name)))
            peer?.onClosed = nil; peer?.close()
        } catch {
            set(.closed(.failed))
            peer?.onClosed = nil; peer?.close()
        }
    }

    private func admitted(_ admit: RoomAdmit) {
        me = admit.participant
        secret = admit.rejoinSecret
        guard rejoining else { return }
        // Back after a dropped connection: say what we have; offline edits ride along for a merge outside the log.
        let offline = pending.contains { !$0.sent || $0.offline }
        mineBeforeRejoin = offline ? displayed : nil
        for index in pending.indices { pending[index].sent = false }
        peer?.send(.rejoin(RoomRejoin(participant: admit.participant.id, lastRevision: revision,
                                      base: offline ? confirmed : nil, current: offline ? displayed : nil)))
    }

    private func welcomed(_ welcome: RoomWelcome) {
        roomID = welcome.roomID; roomName = welcome.roomName; hostName = welcome.hostName
        participants = welcome.participants; settings = welcome.settings; transport = welcome.transport
        revision = welcome.revision
        wanted = welcome.assets.filter { $0.kind != .stem && !(assets?.has($0.sha256) ?? true) }
        if let blob = welcome.snapshotAsset { wanted.insert(blob, at: 0) }
        welcomeWaiting = welcome
        if let snapshot = welcome.snapshot { adopt(snapshot) }
        requestAssets()
        finishWelcomeIfReady()
    }

    private func adopt(_ snapshot: Project) {
        guard (try? snapshot.validate()) != nil else { set(.closed(.failed)); return }
        confirmed = snapshot
        displayed = snapshot
    }

    private var totalWanted: Int { wanted.reduce(0) { $0 + $1.bytes } }
    private var receivedBytes: Int { progress.values.reduce(0, +) }

    private func requestAssets() {
        let inFlight = wanted.prefix(RoomProtocol.parallelChunks)
        for asset in inFlight where progress[asset.sha256] == nil {
            progress[asset.sha256] = 0
            peer?.send(.assetWant(RoomAssetWant(sha256: asset.sha256)))
        }
        if !wanted.isEmpty, welcomeWaiting != nil { set(.receiving(received: receivedBytes, total: max(totalWanted, 1))) }
    }

    /// Sounds of the song this device lacks (a new take someone recorded; the stems once offered).
    private var unavailable: Set<String> = []
    private var nextFetch = -Double.infinity
    private func fetchMissing() {
        guard phase == .joined, let assets, let song = displayed ?? confirmed else { return }
        let missing = RoomAssets.manifest(song).filter { asset in
            (asset.kind != .stem || settings.stemsOffered) && !assets.has(asset.sha256) && !unavailable.contains(asset.sha256)
                && !wanted.contains { $0.sha256 == asset.sha256 }
        }
        guard !missing.isEmpty else { return }
        wanted += missing
        requestAssets()
    }

    /// The host fetches a recording this guest made.
    private func serve(_ want: RoomAssetWant) {
        guard let bytes = assets?.read(want.sha256, offset: want.offset, count: RoomProtocol.maximumBulkChunk), !bytes.isEmpty else {
            peer?.send(.assetDone(RoomAssetDone(sha256: want.sha256, ok: false))); return
        }
        peer?.send(.assetChunk(RoomAssetChunk(sha256: want.sha256, offset: want.offset, bytes: bytes)))
    }

    /// Sounds that are not here yet play silent ("audio on host's device").
    public var missingSounds: Bool {
        guard let assets, let song = displayed else { return false }
        return RoomAssets.manifest(song).contains { !assets.has($0.sha256) }
    }

    private func received(_ chunk: RoomAssetChunk) {
        guard let asset = wanted.first(where: { $0.sha256 == chunk.sha256 }), progress[chunk.sha256] == chunk.offset else { return }
        let store: RoomAssetStore? = asset.kind == .snapshot ? blobs : assets
        guard store?.write(chunk.sha256, offset: chunk.offset, bytes: chunk.bytes) == true, !chunk.bytes.isEmpty else { finishAsset(chunk.sha256, ok: false); return }
        let next = chunk.offset + chunk.bytes.count
        progress[chunk.sha256] = next
        set(.receiving(received: receivedBytes, total: max(totalWanted, 1)))
        if next >= asset.bytes { finishAsset(chunk.sha256, ok: store?.finish(chunk.sha256) == true) }
        else { peer?.send(.assetWant(RoomAssetWant(sha256: chunk.sha256, offset: next))) }
    }

    private func finishAsset(_ sha: String, ok: Bool) {
        guard let index = wanted.firstIndex(where: { $0.sha256 == sha }) else { return }
        let asset = wanted.remove(at: index)
        progress[sha] = nil
        if asset.kind == .snapshot {
            guard ok, let data = blobs.files[sha], let project = try? ProjectDocument.decode(data) else { set(.closed(.failed)); return }
            adopt(project)
        }
        // A sound that did not arrive plays silent ("audio on host's device"); the song still opens.
        requestAssets()
        finishWelcomeIfReady()
    }

    private func finishWelcomeIfReady() {
        guard welcomeWaiting != nil, wanted.isEmpty, let displayed else { return }
        welcomeWaiting = nil
        set(.joined)
        onEvent?(.displayed(displayed))
        nextPing = now()
    }

    // MARK: The room's edits

    private func apply(_ applied: RoomApplied) {
        guard let base = confirmed, applied.revision > revision else { return }
        guard applied.revision == revision + 1 else {
            // A gap: ask for what is missing (the host replays it, or sends the song).
            peer?.send(.rejoin(RoomRejoin(participant: me?.id ?? UUID(), lastRevision: revision)))
            return
        }
        let mine = applied.author == me?.id
        if mine, let index = pending.firstIndex(where: { $0.batch.batchID == applied.batchID }) {
            if applied.dropped > 0 { onEvent?(.lostEdits(displayed ?? base, by: nil)) }
            pending.remove(at: index)
        }
        guard let outcome = try? RoomApply.apply(applied.ops, to: base, validate: false), outcome.dropped.isEmpty else {
            // Out of step with the host (should not happen): ask for the song again.
            peer?.send(.rejoin(RoomRejoin(participant: me?.id ?? UUID(), lastRevision: -1)))
            return
        }
        confirmed = outcome.project
        revision = applied.revision
        let superseded = ledger.record(applied, baseRevision: applied.baseRevision, me: me?.id, now: now())
        // Offline edits that touch a spot the room changed meanwhile lose (the room's version stays).
        if rejoining, !mine { dropConflicting(applied.ops) }
        let shown = displayed
        rebase()
        fetchMissing()
        if let author = participant(applied.author) {
            let tree = displayed.flatMap { try? RoomTree($0) }
            for spot in superseded {
                let path = tree.flatMap { RoomConflict.path(from: spot, in: $0) }
                let now = spot.hasPrefix("set.") ? tree?.root[String(spot.dropFirst(4))] : path.flatMap { tree?.full($0) }
                onEvent?(.conflict(RoomConflict(spot: spot, path: path, by: author, now: now, mine: undo.lastAfter(spot))))
            }
        }
        if droppedInRebase { onEvent?(.lostEdits(shown ?? base, by: participant(applied.author))) }
        if displayed != shown, let displayed { onEvent?(.displayed(displayed)) }
    }

    private var offlineConflicts: [String] = []
    private var offlineBPM: Double?

    private func dropConflicting(_ ops: [RoomOp]) {
        let spots = Set(ops.map(\.spot))
        for index in pending.indices where pending[index].offline {
            let kept = pending[index].batch.ops.filter { op in
                guard spots.contains(op.spot) else { return true }
                if !offlineConflicts.contains(op.spot) { offlineConflicts.append(op.spot) }
                if case .set(.bpm, let value) = op { offlineBPM = value.number }
                return false
            }
            pending[index].batch.ops = kept
        }
    }

    /// A pending edit could no longer apply because its element is gone.
    private var droppedInRebase = false

    private func rebase() {
        guard var project = confirmed else { return }
        droppedInRebase = false
        for item in pending {
            guard let outcome = try? RoomApply.apply(item.batch.ops, to: project) else { continue }
            if !outcome.dropped.isEmpty { droppedInRebase = true }
            project = outcome.project
        }
        displayed = project
    }

    private func refuse(_ rejected: RoomRejected) {
        guard let index = pending.firstIndex(where: { $0.batch.batchID == rejected.batchID }) else { return }
        // Too many batches at once: the same batch goes again with the next send (nothing is lost).
        if rejected.reason == .rate { pending[index].sent = false; return }
        let before = displayed
        pending.remove(at: index)
        rebase()
        if let before, rejected.reason != .rate { onEvent?(.lostEdits(before, by: nil)) }
        onEvent?(.rejected(rejected.reason))
        if let displayed, displayed != before { onEvent?(.displayed(displayed)) }
    }

    private func resynced(_ resync: RoomResync) {
        guard (try? resync.snapshot.validate()) != nil else { return }
        let before = mineBeforeRejoin ?? displayed
        confirmed = resync.snapshot
        revision = resync.revision
        // A merge took our edits in; a plain resync (we were out of step) keeps them and sends them again.
        if resync.report != nil { pending.removeAll() } else { for index in pending.indices { pending[index].sent = false; pending[index].offline = false } }
        rebase()
        rejoining = false
        if phase == .offline || phase != .joined { set(.joined) }
        if let report = resync.report, let before { onEvent?(.merged(report, mineBefore: before)) }
        if let displayed { onEvent?(.displayed(displayed)) }
        mineBeforeRejoin = nil
        flush(force: true)
    }

    /// The host replayed what we missed: send what is left of our offline edits and report.
    private func replayDone(_ done: RoomRejoin) {
        guard rejoining else { return }
        rejoining = false
        pending.removeAll { $0.batch.ops.isEmpty }
        var report = RoomMergeReport()
        report.added = Set(pending.filter(\.offline).flatMap { $0.batch.ops.map(\.spot) }).count
        report.conflicts = offlineConflicts.count
        if offlineConflicts.contains("set.bpm") { report.roomBPM = confirmed?.bpm; report.myBPM = offlineBPM }
        for index in pending.indices { pending[index].offline = false; pending[index].batch.baseRevision = revision }
        rebase()
        set(.joined)
        if let before = mineBeforeRejoin, report.added + report.conflicts > 0 { onEvent?(.merged(report, mineBefore: before)) }
        if let displayed { onEvent?(.displayed(displayed)) }
        mineBeforeRejoin = nil; offlineConflicts = []; offlineBPM = nil
        flush(force: true)
    }

    // MARK: My edits

    /// One of this guest's edits (its session already shows `after`).
    public func commitLocal(before: Project, after: Project) {
        guard confirmed != nil, let b = try? RoomTree(before), let a = try? RoomTree(after) else { return }
        let ops = RoomDiff.ops(from: b, to: a)
        guard !ops.isEmpty else { return }
        undo.record(ops, before: b, after: a, at: now())
        queue(ops)
        displayed = after
    }

    private func queue(_ ops: [RoomOp]) {
        let offline = phase != .joined
        if let last = pending.last, !last.sent, last.offline == offline, last.batch.ops.count + ops.count <= RoomProtocol.maximumOpsPerBatch {
            pending[pending.count - 1].batch.ops += ops
        } else {
            pending.append(Pending(batch: RoomBatch(baseRevision: revision, ops: ops), sent: false, offline: offline))
        }
        flush(force: false)
    }

    /// Undo or Redo of my own edits; the song to show, or nil when nothing changed.
    public func undoLocal(redo: Bool) -> Project? {
        guard let current = displayed, let result = redo ? undo.redo(current: current) : undo.undo(current: current) else { return nil }
        if !result.refused.isEmpty { onEvent?(.undoRefused(by: result.refused.first.flatMap { ledger.author(of: $0) }.flatMap(participant))) }
        guard !result.ops.isEmpty, let outcome = try? RoomApply.apply(result.ops, to: current) else { return nil }
        queue(outcome.applied)
        displayed = outcome.project
        return outcome.project
    }

    /// "Bring mine back": my value for a spot, as a new edit on top.
    public func bringBack(_ conflict: RoomConflict) -> Project? {
        guard let current = displayed, let mine = conflict.mine, let op = conflict.restoring(mine),
              let outcome = try? RoomApply.apply([op], to: current), !outcome.applied.isEmpty else { return nil }
        queue(outcome.applied)
        displayed = outcome.project
        return outcome.project
    }

    /// Play or Stop: a request to the host (refused there with "Only I control the transport").
    public func requestTransport(_ request: RoomTransportRequest) {
        guard phase == .joined else { return }
        peer?.send(.transport(RoomTransportMessage(request: request)))
    }

    /// Where I am working (sent at most 5 times a second).
    public func setFocus(_ focus: RoomFocus) { queuedPresence = focus; sendPresenceIfDue() }

    private func sendPresenceIfDue() {
        guard let focus = queuedPresence, phase == .joined, let me, now() - lastPresence >= 1 / Double(RoomProtocol.presencePerSecond) else { return }
        queuedPresence = nil
        lastPresence = now()
        peer?.send(.presence(RoomPresence(participant: me.id, focus: focus)))
    }

    /// Sends unsent batches (merged into one) when the interval allows.
    private func flush(force: Bool) {
        guard phase == .joined, isConnected, !rejoining, force || now() - lastSend >= Self.sendInterval else { return }
        // Unsent batches at the tail merge into one.
        while pending.count >= 2, !pending[pending.count - 1].sent, !pending[pending.count - 2].sent,
              pending[pending.count - 2].batch.ops.count + pending[pending.count - 1].batch.ops.count <= RoomProtocol.maximumOpsPerBatch {
            let last = pending.removeLast()
            pending[pending.count - 1].batch.ops += last.batch.ops
        }
        var sentAny = false
        for index in pending.indices where !pending[index].sent {
            pending[index].sent = true
            peer?.send(.ops(pending[index].batch))
            sentAny = true
        }
        if sentAny { lastSend = now() }
    }

    /// Called every 50–100 ms: sends queued edits and presence, pings the host for the clock.
    public func tick() {
        flush(force: false)
        sendPresenceIfDue()
        guard phase == .joined, isConnected else { return }
        let t = now()
        if t >= nextFetch { nextFetch = t + 5; unavailable.removeAll(); fetchMissing() }
        if t >= nextPing {
            peer?.send(.ping(RoomPing(t1: t)))
            nextPing = t + clock.pingInterval
        }
    }

    /// Renames this participant locally (the next join uses it).
    public func rename(_ name: String) { self.name = String(name.prefix(40)) }

}

/// A soft conflict: someone overwrote one of my edits without having seen it. "Bring mine back" is a new edit.
public struct RoomConflict: Equatable, Sendable {
    public var spot: String
    /// The element (nil for a scalar of the song).
    public var path: RoomPath?
    public var by: RoomParticipant
    /// The spot's value now (theirs) and the one I had written.
    public var now: JSONValue?
    public var mine: JSONValue?
    public init(spot: String, path: RoomPath?, by: RoomParticipant, now: JSONValue?, mine: JSONValue?) {
        self.spot = spot; self.path = path; self.by = by; self.now = now; self.mine = mine
    }

    /// The scalar field of a `set.` spot.
    public var field: RoomField? { spot.hasPrefix("set.") ? RoomField(rawValue: String(spot.dropFirst(4))) : nil }

    /// The operation that writes `value` back (a scalar, or an element's own fields).
    public func restoring(_ value: JSONValue) -> RoomOp? {
        if let field { return .set(field, value) }
        guard let path, let spec = RoomSchema.specs[path.collection] else { return nil }
        return .upsert(path, RoomTree.own(value, spec))
    }

    static func path(from spot: String, in tree: RoomTree) -> RoomPath? {
        let parts = spot.split(separator: ".").map(String.init)
        guard parts.count == 3, parts[0] == "el", let collection = RoomCollection(rawValue: parts[1]), let id = UUID(uuidString: parts[2]),
              let spec = RoomSchema.specs[collection] else { return nil }
        if RoomSchema.topLevel.contains(collection) { return RoomPath.make(collection, parent: nil, id: id) }
        // A child: find its parent.
        for top in RoomSchema.topLevel where RoomSchema.specs[top]?.children.contains(collection) == true {
            guard let parentSpec = RoomSchema.specs[top], let parents = tree.list(top, parent: nil) else { continue }
            for parent in parents {
                guard let parentID = RoomTree.id(parent, parentSpec), case .object(let object) = parent, case .array(let items)? = object[spec.key],
                      items.contains(where: { RoomTree.id($0, spec) == id }) else { continue }
                return RoomPath.make(collection, parent: parentID, id: id)
            }
        }
        return nil
    }
}
