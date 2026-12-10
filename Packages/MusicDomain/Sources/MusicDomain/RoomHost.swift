import Foundation

// MARK: - 61 · The room's host (BUILD61_ARCHITECT §A2.1, §A2.3–§A2.7; group J owns this file)
//
// The host is the source of truth: it holds the song, admits guests (by code or QR token), gives each a slot (colour,
// shape), applies their batches in arrival order on a copy, validates, and broadcasts the result with a revision.
// The last writer wins per element; an upsert to an element someone deleted in this room is dropped unless it comes
// from the deleter. It keeps the last 2,000 batches for rejoins, merges a guest that was away longer with
// `ProjectMerge` (the room wins conflicts), runs the shared transport (anyone may press Play unless "Only I control the
// transport" is on) and closes the room for everyone, who all keep their copy. The host is not handed over.

/// Where the app keeps asset files, by sha256 (samples, takes, frozen plug-in audio, stems; the snapshot blob).
public protocol RoomAssetStore: AnyObject {
    /// True when this device already has the file.
    func has(_ sha256: String) -> Bool
    /// Host: bytes of the file (nil when it is not here).
    func read(_ sha256: String, offset: Int, count: Int) -> Data?
    /// Guest: one chunk of a file being received.
    func write(_ sha256: String, offset: Int, bytes: Data) -> Bool
    /// Guest: the file is complete; verify its sha256 and keep it (false = corrupt, dropped).
    func finish(_ sha256: String) -> Bool
}

/// An asset store in memory (tests, the in-process bot, the snapshot blob).
public final class RoomMemoryAssets: RoomAssetStore {
    public private(set) var files: [String: Data] = [:]
    private var partial: [String: Data] = [:]
    public init(files: [String: Data] = [:]) { self.files = files }
    public func add(_ data: Data) -> String { let sha = (try? AssetIntegrity.sha256(data)) ?? ""; files[sha] = data; return sha }
    public func has(_ sha256: String) -> Bool { files[sha256] != nil }
    public func read(_ sha256: String, offset: Int, count: Int) -> Data? {
        guard let data = files[sha256], offset >= 0, offset <= data.count else { return nil }
        return Data(data[offset..<min(data.count, offset + count)])
    }
    public func write(_ sha256: String, offset: Int, bytes: Data) -> Bool {
        var data = partial[sha256] ?? Data()
        guard offset == data.count else { return false }
        data += bytes; partial[sha256] = data
        return true
    }
    public func finish(_ sha256: String) -> Bool {
        guard let data = partial.removeValue(forKey: sha256), (try? AssetIntegrity.sha256(data)) == sha256 else { return false }
        files[sha256] = data
        return true
    }
}

public enum RoomAssets {
    /// What a guest may need to hear the song: samples and recordings (stems marked, never sent on their own).
    public static func manifest(_ project: Project) -> [RoomAsset] {
        var list: [RoomAsset] = project.referencedSamples.sorted { $0.sha256 < $1.sha256 }.map { RoomAsset(sha256: $0.sha256, bytes: $0.byteCount, kind: .sample, id: $0.id) }
        let frozen = Set(project.tracks.compactMap { $0.pluginFreeze?.assetID })
        for asset in project.audioAssets ?? [] {
            let kind: RoomAsset.Kind = asset.origin == .stem || asset.stem != nil ? .stem : frozen.contains(asset.id) ? .frozen : .take
            list.append(RoomAsset(sha256: asset.sha256, bytes: asset.byteCount, kind: kind, id: asset.id))
        }
        var seen = Set<String>()
        return list.filter { seen.insert($0.sha256).inserted }
    }
}

/// Who last wrote each spot, at which revision (conflicts, "Vera has already changed that spot").
public struct RoomLedger: Sendable {
    public struct Write: Equatable, Sendable { public var author: UUID; public var revision: Int; public var time: Double }
    /// Someone overwriting my edit this soon after it is a conflict too ("a moment earlier"), seen or not.
    public static let momentSeconds = 4.0
    public private(set) var writes: [String: Write] = [:]
    public init() {}

    /// Records an applied batch; returns the spots where it overwrote `me`'s confirmed edit without having seen it
    /// (my edit came after the batch's base revision): the soft conflicts of design §2.10.
    public mutating func record(_ applied: RoomApplied, baseRevision: Int, me: UUID?, now: Double) -> [String] {
        var superseded: [String] = []
        for op in applied.ops {
            let spot = op.spot
            if let me, applied.author != me, let previous = writes[spot], previous.author == me,
               previous.revision > baseRevision || now - previous.time < Self.momentSeconds, !superseded.contains(spot) { superseded.append(spot) }
            writes[spot] = Write(author: applied.author, revision: applied.revision, time: now)
        }
        return superseded
    }

    public func author(of spot: String) -> UUID? { writes[spot]?.author }
}

/// One connection's messages: encoded, sealed once the handshake is done, decoded; anything malformed closes it.
final class RoomPeer {
    let transport: RoomTransport
    var channel: RoomSecureChannel?
    var onMessage: ((RoomMessage) -> Void)?
    var onClosed: (() -> Void)?
    private(set) var isClosed = false

    init(_ transport: RoomTransport) {
        self.transport = transport
        transport.onReceive = { [weak self] data, stream in self?.receive(data, stream) }
        transport.onClose = { [weak self] in self?.closed() }
    }

    func send(_ message: RoomMessage) {
        guard !isClosed, var body = try? message.encoded() else { return }
        let stream = message.type.stream
        if channel != nil {
            guard let sealed = try? channel!.seal(body, on: stream) else { return }
            body = sealed
        }
        transport.send(body, on: stream)
    }

    private func receive(_ data: Data, _ stream: RoomStream) {
        guard !isClosed else { return }
        var body = data
        if channel != nil {
            guard let opened = try? channel!.open(data, on: stream) else { close(); return }
            body = opened
        }
        guard let message = try? RoomMessage.decode(body), message.type.stream == stream else { close(); return }
        onMessage?(message)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        transport.close()
        onClosed?()
    }

    private func closed() {
        guard !isClosed else { return }
        isClosed = true
        onClosed?()
    }
}

public final class RoomHost {
    /// A guest waiting to be let in (the host's alert: "Boris wants to join · code 4719").
    public struct JoinRequest: Equatable, Identifiable, Sendable {
        public var id: Int
        public var name: String
        public var code: String
        public var deviceClass: String
    }

    public enum Event: Sendable {
        case joinRequest(JoinRequest)
        case requestWithdrawn(Int)
        case joined(RoomParticipant, byToken: Bool)
        case left(RoomParticipant, RoomBye.Reason?)
        /// A guest's batch changed the song: the host's session shows `project`.
        case changed(Project, author: RoomParticipant)
        /// One of the host's own edits was overwritten by someone who had not seen it.
        case conflict(RoomConflict)
        case transport(RoomTransportState)
        case presence(RoomPresence)
        case roster
        case undoRefused(by: RoomParticipant?)
    }

    public let roomID: UUID
    public let crypto: any RoomCrypto
    public let appBuild: String
    public let keys: RoomKeyPair
    public private(set) var project: Project
    public private(set) var revision = 0
    public private(set) var participants: [RoomParticipant]
    public private(set) var settings = RoomSettings()
    public private(set) var transport = RoomTransportState()
    public private(set) var ledger = RoomLedger()
    public private(set) var undo = RoomUndo()
    public private(set) var closed = false
    public private(set) var requests: [JoinRequest] = []
    public var onEvent: ((Event) -> Void)?
    /// 66 · Names this host has blocked (`BlockedPeople`): their requests and QR joins are declined, as if the host said no.
    public var refuses: ((String) -> Bool)?
    public var assets: RoomAssetStore?
    /// Batches kept for rejoins (2,000; tests shorten it to reach "outside the log").
    public var logLimit = RoomProtocol.logBatches
    /// Recordings a guest made that the host is fetching from it: sha256 → (asset, connection, next offset).
    private var fetching: [String: (asset: RoomAsset, connection: Int, offset: Int)] = [:]
    private let clock: () -> Double
    private var log: [RoomApplied] = []
    private var tombstones: [RoomPath: UUID] = [:]
    private var connections: [Int: Connection] = [:]
    private var nextConnection = 1
    private var tokens: Set<String> = []
    private var secrets: [UUID: String] = [:]
    private var awaySince: [UUID: Double] = [:]
    private var blobs = RoomMemoryAssets()

    final class Connection {
        let id: Int
        let peer: RoomPeer
        var handshake: RoomHostHandshake
        var participant: UUID?
        /// Broadcasts reach it only once it has the song (after its welcome, or after its rejoin was answered), so
        /// revisions arrive in order.
        var ready = false
        var batchTimes: [Double] = []
        var presenceTimes: [Double] = []
        var sentBytes = 0
        init(id: Int, peer: RoomPeer, handshake: RoomHostHandshake) { self.id = id; self.peer = peer; self.handshake = handshake }
    }

    public init(project: Project, hostName: String, crypto: any RoomCrypto, appBuild: String, roomID: UUID = UUID(), clock: @escaping () -> Double) {
        self.project = project; self.crypto = crypto; self.appBuild = appBuild; self.roomID = roomID; self.clock = clock
        keys = crypto.makeKeyPair()
        participants = [RoomParticipant(name: hostName, slot: 0, isHost: true)]
        transport.bpm = project.bpm
    }

    public var me: RoomParticipant { participants[0] }
    public var hostName: String { me.name }
    public var roomName: String { hostName }
    public var guests: [RoomParticipant] { Array(participants.dropFirst()) }
    public var isFull: Bool { participants.count >= RoomProtocol.maximumParticipants }
    public var advert: RoomAdvert {
        RoomAdvert(roomID: roomID, hostName: hostName, song: project.name, taken: participants.count, appBuild: appBuild, open: settings.open && !closed)
    }
    public var fingerprint: String { RoomSecurity.fingerprint(keys.publicKey) }

    /// A one-time QR link; a new one replaces it once used.
    public func makeLink() -> RoomLink {
        let token = RoomSecurity.token()
        tokens.insert(token)
        return RoomLink(roomID: roomID, fingerprint: fingerprint, token: token)
    }

    public func participant(_ id: UUID) -> RoomParticipant? { participants.first { $0.id == id } }

    // MARK: Connections and admission

    /// A new incoming connection (Network.framework listener or loopback).
    public func accept(_ transport: RoomTransport) {
        guard !closed else { transport.close(); return }
        let id = nextConnection; nextConnection += 1
        let handshake = RoomHostHandshake(crypto: crypto, roomKeys: keys, roomID: roomID, hostName: hostName, appBuild: appBuild)
        let connection = Connection(id: id, peer: RoomPeer(transport), handshake: handshake)
        connections[id] = connection
        connection.peer.onMessage = { [weak self] message in self?.receive(message, from: id) }
        connection.peer.onClosed = { [weak self] in self?.disconnected(id) }
        connection.peer.send(.hello(handshake.hello))
    }

    public func admit(_ requestID: Int) {
        guard let index = requests.firstIndex(where: { $0.id == requestID }) else { return }
        let request = requests.remove(at: index)
        admitConnection(requestID, name: request.name, deviceClass: request.deviceClass, byToken: false)
    }

    public func decline(_ requestID: Int) {
        requests.removeAll { $0.id == requestID }
        deny(requestID, .declined)
    }

    private func deny(_ id: Int, _ reason: RoomRefusal) {
        guard let connection = connections[id] else { return }
        connection.peer.send(.deny(RoomDeny(reason: reason, hostName: hostName)))
        connection.peer.close()
        connections[id] = nil
    }

    private func freeSlot() -> Int? { (1..<RoomProtocol.maximumParticipants).first { slot in !participants.contains { $0.slot == slot } } }

    private func admitConnection(_ id: Int, name: String, deviceClass: String, byToken: Bool) {
        guard let connection = connections[id], !closed else { return }
        guard let slot = freeSlot() else { deny(id, .full); return }
        var participant = RoomParticipant(name: name.isEmpty ? "Musician" : name, slot: slot, isHost: false)
        participant.deviceClass = deviceClass == "pad" ? "pad" : "phone"
        let secret = RoomSecurity.token()
        secrets[participant.id] = secret
        participants.append(participant)
        connection.participant = participant.id
        connection.peer.send(.admit(RoomAdmit(participant: participant, rejoinSecret: secret, byToken: byToken)))
        connection.peer.send(.welcome(welcome()))
        connection.ready = true
        broadcastRoster()
        onEvent?(.joined(participant, byToken: byToken))
    }

    func welcome() -> RoomWelcome {
        var snapshot = Self.shareable(project)
        var snapshotAsset: RoomAsset?
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(snapshot), data.count > RoomProtocol.maximumFrameBytes / 2 {
            let sha = blobs.add(data)
            snapshotAsset = RoomAsset(sha256: sha, bytes: data.count, kind: .snapshot)
            snapshot = project
            return RoomWelcome(roomID: roomID, roomName: roomName, hostName: hostName, revision: revision, snapshot: nil, snapshotAsset: snapshotAsset,
                               assets: RoomAssets.manifest(snapshot), transport: transport, participants: participants, settings: settings)
        }
        return RoomWelcome(roomID: roomID, roomName: roomName, hostName: hostName, revision: revision, snapshot: snapshot, assets: RoomAssets.manifest(snapshot),
                           transport: transport, participants: participants, settings: settings)
    }

    /// The song as guests get it: without this device's trash, phrase log and performance takes.
    public static func shareable(_ project: Project) -> Project {
        var copy = project
        copy.performanceTakes = nil; copy.editLog = nil; copy.recentlyDeleted = nil
        copy.normalizeSchema()
        return copy
    }

    private func receive(_ message: RoomMessage, from id: Int) {
        guard let connection = connections[id] else { return }
        guard let participantID = connection.participant else {
            handshake(message, connection)
            return
        }
        switch message {
        case .ops(let batch): apply(batch, from: participantID, connection)
        case .ping(let ping): connection.peer.send(.pong(RoomPing(t1: ping.t1, t2: clock(), t3: clock())))
        case .transport(let message): if let request = message.request { requestTransport(request, from: participantID) }
        case .presence(let presence): relayPresence(presence, from: participantID, connection)
        case .rejoin(let rejoin): rejoined(rejoin, participantID, connection)
        case .assetWant(let want): serve(want, connection)
        case .assetChunk(let chunk): receiveChunk(chunk, connection)
        case .assetDone(let done): if !done.ok { fetching[done.sha256] = nil }
        case .bye(let bye): leave(participantID, bye.reason)
        default: break
        }
    }

    private func handshake(_ message: RoomMessage, _ connection: Connection) {
        guard case .hello(let hello) = message, let outcome = try? connection.handshake.receive(hello) else { connection.peer.close(); return }
        connection.peer.channel = connection.handshake.channel
        switch outcome {
        case .versionMismatch: deny(connection.id, .version)
        case .rejoin(let participant, let secret, _):
            guard secrets[participant] == secret, let index = participants.firstIndex(where: { $0.id == participant }) else { deny(connection.id, .badToken); return }
            // An older connection of the same participant goes.
            for (other, existing) in connections where existing.participant == participant && other != connection.id { existing.peer.close(); connections[other] = nil }
            participants[index].online = true
            awaySince[participant] = nil
            connection.participant = participant
            connection.peer.send(.admit(RoomAdmit(participant: participants[index], rejoinSecret: secret)))
            broadcastRoster()
        case .token(let token, let name, let deviceClass):
            guard tokens.remove(token) != nil else { deny(connection.id, .badToken); return }
            guard settings.open else { deny(connection.id, .closed); return }
            guard refuses?(name) != true else { deny(connection.id, .declined); return }
            admitConnection(connection.id, name: name, deviceClass: deviceClass, byToken: true)
        case .needsApproval(let code, let name, let deviceClass):
            guard settings.open else { deny(connection.id, .closed); return }
            guard refuses?(name) != true else { deny(connection.id, .declined); return }
            guard !isFull else { deny(connection.id, .full); return }
            let request = JoinRequest(id: connection.id, name: name, code: code, deviceClass: deviceClass)
            requests.append(request)
            onEvent?(.joinRequest(request))
        }
    }

    private func disconnected(_ id: Int) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        if requests.contains(where: { $0.id == id }) { requests.removeAll { $0.id == id }; onEvent?(.requestWithdrawn(id)) }
        guard let participant = connection.participant, let index = participants.firstIndex(where: { $0.id == participant }),
              !connections.values.contains(where: { $0.participant == participant }) else { return }
        // The seat is kept for a while: the guest may come back and merge.
        participants[index].online = false
        awaySince[participant] = clock()
        broadcastRoster()
    }

    private func leave(_ participant: UUID, _ reason: RoomBye.Reason?) {
        guard let index = participants.firstIndex(where: { $0.id == participant }), index > 0 else { return }
        let gone = participants.remove(at: index)
        secrets[participant] = nil; awaySince[participant] = nil
        for (id, connection) in connections where connection.participant == participant { connection.peer.close(); connections[id] = nil }
        broadcastRoster()
        onEvent?(.left(gone, reason))
    }

    /// "Remove from the room" (design §2.12): the guest keeps its copy.
    public func remove(_ participant: UUID) {
        for connection in connections.values where connection.participant == participant { connection.peer.send(.bye(RoomBye(reason: .remove))) }
        leave(participant, .remove)
    }

    /// "Close the room": everyone keeps a copy. No host migration.
    public func close() {
        guard !closed else { return }
        closed = true
        for connection in connections.values {
            if connection.participant != nil { connection.peer.send(.bye(RoomBye(reason: .close))) }
            connection.peer.close()
        }
        connections.removeAll(); requests.removeAll()
    }

    // MARK: Settings

    public func update(_ change: (inout RoomSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        settings = next
        broadcastRoster()
    }

    /// "Send" on the stems row (design §2.9): guests may now fetch the stems.
    public func offerStems() { update { $0.stemsOffered = true } }

    private func broadcastRoster() {
        broadcast(.roster(RoomRoster(participants: participants, settings: settings)))
        onEvent?(.roster)
    }

    private func broadcast(_ message: RoomMessage, except: Int? = nil) {
        for connection in connections.values where connection.ready && connection.id != except { connection.peer.send(message) }
    }

    // MARK: Edits

    /// The host's own edit (its session already shows `after`).
    public func commitLocal(before: Project, after: Project) {
        guard !closed, let b = try? RoomTree(before), let a = try? RoomTree(after) else { project = after; return }
        let ops = RoomDiff.ops(from: b, to: a)
        project = after
        guard !ops.isEmpty else { return }
        undo.record(ops, before: b, after: a, at: clock())
        publish(ops, author: me.id, batchID: UUID(), baseRevision: revision)
    }

    /// "Bring mine back": my value for a spot, as a new edit on top.
    public func bringBack(_ conflict: RoomConflict) -> Project? {
        guard let mine = conflict.mine, let op = conflict.restoring(mine), let outcome = try? RoomApply.apply([op], to: project), !outcome.applied.isEmpty else { return nil }
        project = outcome.project
        publish(outcome.applied, author: me.id, batchID: UUID(), baseRevision: revision)
        return project
    }

    /// Undo or Redo of the host's own edits; the new song, or nil when nothing changed.
    public func undoLocal(redo: Bool) -> Project? {
        guard let result = redo ? undo.redo(current: project) : undo.undo(current: project) else { return nil }
        if !result.refused.isEmpty { onEvent?(.undoRefused(by: result.refused.first.flatMap { ledger.author(of: $0) }.flatMap(participant))) }
        guard !result.ops.isEmpty, let outcome = try? RoomApply.apply(result.ops, to: project) else { return nil }
        project = outcome.project
        publish(outcome.applied, author: me.id, batchID: UUID(), baseRevision: revision)
        return project
    }

    private func publish(_ ops: [RoomOp], author: UUID, batchID: UUID, baseRevision: Int, dropped: Int = 0) {
        revision += 1
        let applied = RoomApplied(revision: revision, author: author, batchID: batchID, ops: ops, dropped: dropped, baseRevision: baseRevision)
        for op in ops {
            if case .delete(let path) = op { tombstones[path] = author }
            if case .upsert(let path, _) = op, tombstones[path] == author { tombstones[path] = nil }
        }
        let superseded = ledger.record(applied, baseRevision: baseRevision, me: me.id, now: clock())
        if let by = participant(author), !superseded.isEmpty, let tree = try? RoomTree(project) {
            for spot in superseded {
                let path = RoomConflict.path(from: spot, in: tree)
                let now = spot.hasPrefix("set.") ? tree.root[String(spot.dropFirst(4))] : path.flatMap { tree.full($0) }
                onEvent?(.conflict(RoomConflict(spot: spot, path: path, by: by, now: now, mine: undo.lastAfter(spot))))
            }
        }
        log.append(applied)
        if log.count > logLimit { log.removeFirst(log.count - logLimit) }
        broadcast(.applied(applied))
        reanchorForTempo(ops)
    }

    private func apply(_ batch: RoomBatch, from participant: UUID, _ connection: Connection) {
        let now = clock()
        connection.batchTimes = connection.batchTimes.filter { $0 > now - 1 } + [now]
        guard connection.batchTimes.count <= RoomProtocol.batchesPerSecond else {
            connection.peer.send(.rejected(RoomRejected(batchID: batch.batchID, reason: .rate))); return
        }
        guard batch.ops.count <= RoomProtocol.maximumOpsPerBatch,
              let outcome = try? RoomApply.apply(batch.ops, to: project, refuse: { [tombstones] op in
                  if case .upsert(let path, _) = op, let deleter = tombstones[path], deleter != participant { return true }
                  return false
              }) else {
            connection.peer.send(.rejected(RoomRejected(batchID: batch.batchID, reason: .validation))); return
        }
        project = outcome.project
        publish(outcome.applied, author: participant, batchID: batch.batchID, baseRevision: batch.baseRevision, dropped: outcome.dropped.count)
        if let author = self.participant(participant) { onEvent?(.changed(project, author: author)) }
        fetchMissing(from: connection)
    }

    /// A guest's new recording: the host fetches it from that guest (the others then fetch it from the host).
    private func fetchMissing(from connection: Connection) {
        guard let assets else { return }
        for asset in RoomAssets.manifest(project) where asset.kind != .stem && !assets.has(asset.sha256) && fetching[asset.sha256] == nil {
            fetching[asset.sha256] = (asset, connection.id, 0)
            connection.peer.send(.assetWant(RoomAssetWant(sha256: asset.sha256)))
        }
    }

    private func receiveChunk(_ chunk: RoomAssetChunk, _ connection: Connection) {
        guard let entry = fetching[chunk.sha256], entry.connection == connection.id, entry.offset == chunk.offset, !chunk.bytes.isEmpty,
              assets?.write(chunk.sha256, offset: chunk.offset, bytes: chunk.bytes) == true else { fetching[chunk.sha256] = nil; return }
        let next = chunk.offset + chunk.bytes.count
        if next >= entry.asset.bytes {
            fetching[chunk.sha256] = nil
            _ = assets?.finish(chunk.sha256)
        } else {
            fetching[chunk.sha256] = (entry.asset, connection.id, next)
            connection.peer.send(.assetWant(RoomAssetWant(sha256: chunk.sha256, offset: next)))
        }
    }

    // MARK: Rejoin

    private func rejoined(_ rejoin: RoomRejoin, _ participant: UUID, _ connection: Connection) {
        let first = log.first?.revision ?? (revision + 1)
        if rejoin.lastRevision >= first - 1, rejoin.lastRevision <= revision {
            // Inside the log: replay what the guest missed; it rebases its offline edits and sends them.
            for applied in log where applied.revision > rejoin.lastRevision { connection.peer.send(.applied(applied)) }
            connection.peer.send(.rejoin(RoomRejoin(participant: participant, lastRevision: revision)))
        } else if let base = rejoin.base, let current = rejoin.current, (try? base.validate()) != nil, (try? current.validate()) != nil {
            // Outside the log: merge its copy into the room; on conflict the room's version stays.
            var report = RoomMergeReport()
            report.merged = true
            if let merged = try? ProjectMerge.merge(base: base, mine: project, theirs: current, options: .room) {
                report.added = merged.report.takenFromTheirs + merged.report.added + merged.report.removed
                report.conflicts = merged.report.conflicts
                if base.bpm != current.bpm, project.bpm != base.bpm, project.bpm != current.bpm { report.roomBPM = project.bpm; report.myBPM = current.bpm }
                var next = merged.project
                next.id = project.id
                let ops = RoomDiff.ops(from: project, to: next)
                if !ops.isEmpty, let outcome = try? RoomApply.apply(ops, to: project) {
                    project = outcome.project
                    publish(outcome.applied, author: participant, batchID: UUID(), baseRevision: rejoin.lastRevision)
                    if let author = self.participant(participant) { onEvent?(.changed(project, author: author)) }
                }
            }
            connection.peer.send(.resync(RoomResync(revision: revision, snapshot: Self.shareable(project), report: report)))
        } else {
            connection.peer.send(.resync(RoomResync(revision: revision, snapshot: Self.shareable(project))))
        }
        connection.peer.send(.roster(RoomRoster(participants: participants, settings: settings)))
        connection.peer.send(.transport(RoomTransportMessage(state: transport)))
        connection.ready = true
    }

    // MARK: Transport

    /// Play or Stop from the host's own button.
    public func requestTransport(_ request: RoomTransportRequest) { requestTransport(request, from: me.id) }

    private func requestTransport(_ request: RoomTransportRequest, from participant: UUID) {
        guard !closed else { return }
        if settings.hostOnlyTransport, participant != me.id {
            // Refused: tell the asker where the transport is, so its button shows the truth.
            for connection in connections.values where connection.participant == participant { connection.peer.send(.transport(RoomTransportMessage(state: transport))) }
            return
        }
        let now = clock()
        var next = transport
        next.sequence += 1
        next.by = participant
        next.bpm = project.bpm
        if request.play {
            next.playing = true
            next.anchorHost = now + RoomProtocol.startLeadSeconds
            next.anchorTick = max(0, request.tick)
            next.loopStart = request.loopStart; next.loopEnd = request.loopEnd
            next.countIn = request.countIn
        } else {
            let at = now + RoomProtocol.stopLeadSeconds
            next.anchorTick = transport.tick(atHost: at)
            next.anchorHost = at
            next.playing = false
        }
        setTransport(next)
    }

    private func setTransport(_ state: RoomTransportState) {
        transport = state
        broadcast(.transport(RoomTransportMessage(state: state)))
        onEvent?(.transport(state))
    }

    /// A tempo change while playing re-anchors at the next bar, so nobody jumps.
    private func reanchorForTempo(_ ops: [RoomOp]) {
        guard ops.contains(where: { if case .set(.bpm, _) = $0 { return true }; return false }), project.bpm != transport.bpm else { return }
        var next = transport
        next.sequence += 1
        if transport.playing {
            let bar = RoomTimeline(state: transport, outputLatency: 0).nextBar(afterHost: clock() + RoomProtocol.stopLeadSeconds)
            next.anchorHost = bar.host; next.anchorTick = bar.tick
        }
        next.bpm = project.bpm
        setTransport(next)
    }

    // MARK: Presence, assets, time

    private func relayPresence(_ presence: RoomPresence, from participant: UUID, _ connection: Connection) {
        let now = clock()
        connection.presenceTimes = connection.presenceTimes.filter { $0 > now - 1 } + [now]
        guard connection.presenceTimes.count <= RoomProtocol.presencePerSecond else { return }
        let checked = RoomPresence(participant: participant, focus: presence.focus)
        broadcast(.presence(checked), except: connection.id)
        onEvent?(.presence(checked))
    }

    /// The host's own focus, for the guests' outlines.
    public func sendPresence(_ focus: RoomFocus) { broadcast(.presence(RoomPresence(participant: me.id, focus: focus))) }

    private func serve(_ want: RoomAssetWant, _ connection: Connection) {
        let manifest = RoomAssets.manifest(project)
        let entry = manifest.first { $0.sha256 == want.sha256 }
        let isBlob = blobs.has(want.sha256)
        guard isBlob || (entry != nil && (entry?.kind != .stem || settings.stemsOffered)) else {
            connection.peer.send(.assetDone(RoomAssetDone(sha256: want.sha256, ok: false))); return
        }
        guard connection.sentBytes <= RoomProtocol.maximumSessionAssetBytes,
              let bytes = (isBlob ? blobs : assets)?.read(want.sha256, offset: want.offset, count: RoomProtocol.maximumBulkChunk) else {
            connection.peer.send(.assetDone(RoomAssetDone(sha256: want.sha256, ok: false))); return
        }
        connection.sentBytes += bytes.count
        connection.peer.send(.assetChunk(RoomAssetChunk(sha256: want.sha256, offset: want.offset, bytes: bytes)))
    }

    /// Called every 50–100 ms: seats of guests away too long are given up.
    public func tick() {
        let now = clock()
        for (participant, since) in awaySince where now - since > RoomProtocol.rejoinWindowSeconds { leave(participant, nil) }
    }

    /// The host's app went to the background or came back ("the room is waiting").
    public func setAway(_ away: Bool) { update { $0.hostAway = away } }

    /// Batches in the log (tests).
    public var logCount: Int { log.count }
    public var firstLoggedRevision: Int? { log.first?.revision }
}
