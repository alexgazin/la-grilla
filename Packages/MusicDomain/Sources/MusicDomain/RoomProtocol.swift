import Foundation

// MARK: - 61 · The room nearby: protocol version 1 (BUILD61_ARCHITECT §A2.2, §A2.3; group J owns this file)
//
// Up to 4 devices (the protocol carries 8), one host as the source of truth. On the wire a frame is
// `u32 length · u8 stream · body` (length counts the bytes after it, at most 4 MB); the body is `u8 type · payload`,
// sealed with ChaChaPoly once the handshake is done (`RoomSecureChannel`). Payloads are Codable JSON with sorted
// keys; asset chunks are binary. Control frames always pre-empt bulk chunks (≤ 64 KB), so an asset transfer delays
// an operation by one chunk at most. Encryption (X25519 → HKDF → ChaChaPoly, CryptoKit) is the app's `RoomCrypto`;
// the domain sees plaintext through that injected cipher and is tested with a deterministic one.
public enum RoomProtocol {
    public static let version = 1
    /// Devices in a room (manager decision: 4, there is no fifth free colour) and what the protocol can carry.
    public static let maximumParticipants = 4
    public static let protocolParticipants = 8
    public static let maximumFrameBytes = 4 << 20
    public static let maximumBulkChunk = 64 << 10
    /// Operations in one batch.
    public static let maximumOpsPerBatch = 512
    /// Batches the host keeps for rejoins (§A2.7).
    public static let logBatches = 2_000
    /// Bonjour service (Info.plist `NSBonjourServices`).
    public static let bonjourType = "_lagrilla-room._tcp"
    /// The QR join link: `lagrilla://room#<roomID>.<host key fingerprint>.<one-time token>`.
    public static let linkHost = "room"
    /// A guest away longer than this merges instead of replaying (design §2.11); the host keeps its seat this long.
    public static let rejoinWindowSeconds = 600.0
    /// Play is scheduled this far ahead so every device starts on the same frame (§A2.6).
    public static let startLeadSeconds = 0.25
    /// Stop is scheduled this far ahead (short enough to feel immediate, long enough to reach every device).
    public static let stopLeadSeconds = 0.1
    /// Presence messages per participant per second (never stored).
    public static let presencePerSecond = 5
    /// Batches per participant per second before the host refuses with `rate`.
    public static let batchesPerSecond = 30
    /// Asset transfer caps (§A2.5): bytes per session and chunks in flight.
    public static let maximumSessionAssetBytes = 512 << 20
    public static let parallelChunks = 4
    /// Round trips above this make the strip say "weak connection".
    public static let weakRoundTripSeconds = 0.08

    /// True for `lagrilla://room…` (the QR join link); the app checks it before the remix scheme.
    public static func isRoomLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == RemixLink.scheme && url.host?.lowercased() == linkHost
    }
}

/// The two logical streams on one connection.
public enum RoomStream: UInt8, Codable, Sendable { case control = 0, bulk = 1 }

/// The frame's type byte (§A2.3).
public enum RoomMessageType: UInt8, Codable, CaseIterable, Sendable {
    case hello = 1, admit, deny, welcome, ops, applied, rejected, resync, rejoin, transport, ping, pong, presence
    /// The participants and the host's settings changed (join, leave, away, "Only I control the transport").
    case roster
    case assetWant = 20, assetChunk, assetDone
    case bye = 30
    public var stream: RoomStream { self == .assetChunk ? .bulk : .control }
}

/// A participant's place: the host is slot 0. Colour, shape and initials together, never colour alone (design §2.6):
/// 0 ivory circle (host), 1 amber square, 2 lavender triangle, 3 teal diamond.
public struct RoomParticipant: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var slot: Int
    public var isHost: Bool
    /// False while the participant's connection is down (the seat is kept for `rejoinWindowSeconds`).
    public var online: Bool = true
    /// "phone" or "pad".
    public var deviceClass: String = "phone"
    public init(id: UUID = UUID(), name: String, slot: Int, isHost: Bool) { self.id = id; self.name = String(name.prefix(40)); self.slot = slot; self.isHost = isHost }
    /// The SF Symbol of the slot's shape.
    public var shape: String { ["circle.fill", "square.fill", "triangle.fill", "diamond.fill"][max(0, min(3, slot))] }
    /// One or two letters from the name ("Anya" → "A", "Anya Petrova" → "AP").
    public var initials: String {
        let words = name.split(whereSeparator: { $0.isWhitespace }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }
}

/// Why a host said no (`deny`), or why a batch was refused (`rejected`).
public enum RoomRefusal: String, Codable, Sendable { case full, version, declined, validation, deletedTarget, rate, closed, badToken }

// MARK: - Payloads

/// The first message each way. The host's carries the room id and its key; the guest's its key, name and a sealed
/// proof (an empty proof, a QR token or a rejoin secret), which also confirms both sides derived the same keys.
public struct RoomHello: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var appBuild: String
    public var name: String
    public var deviceClass: String
    public var publicKey: Data
    public var nonce: Data
    public var roomID: UUID?
    public var proof: Data?
    public init(protocolVersion: Int = RoomProtocol.version, appBuild: String, name: String, deviceClass: String = "phone", publicKey: Data, nonce: Data,
                roomID: UUID? = nil, proof: Data? = nil) {
        self.protocolVersion = protocolVersion; self.appBuild = appBuild; self.name = String(name.prefix(40)); self.deviceClass = deviceClass
        self.publicKey = publicKey; self.nonce = nonce; self.roomID = roomID; self.proof = proof
    }
}

/// What the guest's sealed proof says.
public struct RoomProof: Codable, Equatable, Sendable {
    public var token: String?
    public var rejoin: UUID?
    public var secret: String?
    public init(token: String? = nil, rejoin: UUID? = nil, secret: String? = nil) { self.token = token; self.rejoin = rejoin; self.secret = secret }
}

public struct RoomAdmit: Codable, Equatable, Sendable {
    public var participant: RoomParticipant
    /// Presented (sealed) when this participant comes back after a dropped connection: no new approval.
    public var rejoinSecret: String
    public var byToken: Bool
    public init(participant: RoomParticipant, rejoinSecret: String, byToken: Bool = false) { self.participant = participant; self.rejoinSecret = rejoinSecret; self.byToken = byToken }
}

public struct RoomDeny: Codable, Equatable, Sendable {
    public var reason: RoomRefusal
    public var hostName: String
    public init(reason: RoomRefusal, hostName: String) { self.reason = reason; self.hostName = hostName }
}

/// The host's settings (design §2.9, §2.14).
public struct RoomSettings: Codable, Equatable, Sendable {
    /// "Only I control the transport".
    public var hostOnlyTransport = false
    /// "Where the song plays: host only" (guests' output muted through the render front).
    public var soundHostOnly = false
    /// "Let new people in".
    public var open = true
    /// The host's app is in the background ("the room is waiting").
    public var hostAway = false
    /// The host sent its stems on purpose ("Share only if you have the rights"); they are never sent otherwise.
    public var stemsOffered = false
    public init() {}
}

/// The shared transport (§A2.6): anchored at a host-clock time, so every device starts on the same frame.
public struct RoomTransportState: Codable, Equatable, Sendable {
    public var playing = false
    /// Seconds on the host's monotonic clock at which `anchorTick` is heard.
    public var anchorHost = 0.0
    public var anchorTick = 0.0
    public var bpm = 120.0
    public var loopStart: Int?
    public var loopEnd: Int?
    public var countIn = false
    /// Who pressed Play or Stop (the strip says "▶ Boris").
    public var by: UUID?
    /// Increases with every new state, so a late message never wins.
    public var sequence = 0
    public init() {}

    /// Ticks per second at this tempo.
    public var ticksPerSecond: Double { bpm / 60 * Double(ppq) }

    /// The tick heard at host time `host`, wrapped into the loop.
    public func tick(atHost host: Double) -> Double {
        guard playing else { return anchorTick }
        let raw = anchorTick + max(0, host - anchorHost) * ticksPerSecond
        guard let start = loopStart, let end = loopEnd, end > start, raw >= Double(end) else { return raw }
        let length = Double(end - start)
        return Double(start) + (raw - Double(start)).truncatingRemainder(dividingBy: length)
    }
}

public struct RoomTransportRequest: Codable, Equatable, Sendable {
    public var play: Bool
    public var tick: Double
    public var loopStart: Int?
    public var loopEnd: Int?
    public var countIn = false
    public init(play: Bool, tick: Double, loopStart: Int? = nil, loopEnd: Int? = nil, countIn: Bool = false) {
        self.play = play; self.tick = tick; self.loopStart = loopStart; self.loopEnd = loopEnd; self.countIn = countIn
    }
}

/// `transport` carries a request (anyone → host) or a state (host → all).
public struct RoomTransportMessage: Codable, Equatable, Sendable {
    public var request: RoomTransportRequest?
    public var state: RoomTransportState?
    public init(request: RoomTransportRequest? = nil, state: RoomTransportState? = nil) { self.request = request; self.state = state }
}

/// One asset the room's song uses (§A2.5): the guest asks only for what it lacks, by sha256.
public struct RoomAsset: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case sample, take, frozen, stem, snapshot }
    public var sha256: String
    public var bytes: Int
    public var kind: Kind
    public var id: UUID?
    public init(sha256: String, bytes: Int, kind: Kind, id: UUID? = nil) { self.sha256 = sha256; self.bytes = bytes; self.kind = kind; self.id = id }
}

public struct RoomWelcome: Codable, Equatable, Sendable {
    public var roomID: UUID
    public var roomName: String
    public var hostName: String
    public var revision: Int
    /// The song (nil when it is larger than one frame: it then follows as a `snapshot` asset).
    public var snapshot: Project?
    public var snapshotAsset: RoomAsset?
    public var assets: [RoomAsset]
    public var transport: RoomTransportState
    public var participants: [RoomParticipant]
    public var settings: RoomSettings
    public init(roomID: UUID, roomName: String, hostName: String, revision: Int, snapshot: Project?, snapshotAsset: RoomAsset? = nil, assets: [RoomAsset],
                transport: RoomTransportState, participants: [RoomParticipant], settings: RoomSettings) {
        self.roomID = roomID; self.roomName = roomName; self.hostName = hostName; self.revision = revision; self.snapshot = snapshot
        self.snapshotAsset = snapshotAsset; self.assets = assets; self.transport = transport; self.participants = participants; self.settings = settings
    }
}

/// A guest's operations (`ops`) and the host's verdict (`applied` to all, or `rejected` to the author).
public struct RoomBatch: Codable, Equatable, Sendable {
    public var batchID: UUID
    public var baseRevision: Int
    public var ops: [RoomOp]
    public init(batchID: UUID = UUID(), baseRevision: Int, ops: [RoomOp]) { self.batchID = batchID; self.baseRevision = baseRevision; self.ops = ops }
}

public struct RoomApplied: Codable, Equatable, Sendable {
    public var revision: Int
    public var author: UUID
    public var batchID: UUID
    public var ops: [RoomOp]
    /// Operations of the batch the host dropped (their element was deleted in this room by someone else).
    public var dropped: Int
    /// The revision the author had seen: an edit of mine after it was overwritten unseen (a soft conflict).
    public var baseRevision: Int
    public init(revision: Int, author: UUID, batchID: UUID, ops: [RoomOp], dropped: Int = 0, baseRevision: Int? = nil) {
        self.revision = revision; self.author = author; self.batchID = batchID; self.ops = ops; self.dropped = dropped
        self.baseRevision = baseRevision ?? revision - 1
    }
}

public struct RoomRejected: Codable, Equatable, Sendable {
    public var batchID: UUID
    public var reason: RoomRefusal
    public init(batchID: UUID, reason: RoomRefusal) { self.batchID = batchID; self.reason = reason }
}

/// What a rejoin brought back (design §2.11's report).
public struct RoomMergeReport: Codable, Equatable, Sendable {
    /// Your edits that reached the room.
    public var added = 0
    /// Spots both sides changed; the room's version stayed.
    public var conflicts = 0
    /// The room's tempo and yours when the tempo was one of the conflicts.
    public var roomBPM: Double?
    public var myBPM: Double?
    /// True when the host merged with `ProjectMerge` (outside the log) rather than replaying it.
    public var merged = false
    public init() {}
}

public struct RoomResync: Codable, Equatable, Sendable {
    public var revision: Int
    public var snapshot: Project
    public var report: RoomMergeReport?
    public init(revision: Int, snapshot: Project, report: RoomMergeReport? = nil) { self.revision = revision; self.snapshot = snapshot; self.report = report }
}

/// A guest back after a dropped connection: its last confirmed revision, and (with edits made offline) its last
/// confirmed copy and its own, for a merge when the host's log no longer reaches back.
public struct RoomRejoin: Codable, Equatable, Sendable {
    public var participant: UUID
    public var lastRevision: Int
    public var base: Project?
    public var current: Project?
    public init(participant: UUID, lastRevision: Int, base: Project? = nil, current: Project? = nil) {
        self.participant = participant; self.lastRevision = lastRevision; self.base = base; self.current = current
    }
}

/// NTP-style clock probe: t1 sent by the asker, t2 received and t3 sent by the host (host clock).
public struct RoomPing: Codable, Equatable, Sendable {
    public var t1: Double
    public var t2: Double?
    public var t3: Double?
    public init(t1: Double, t2: Double? = nil, t3: Double? = nil) { self.t1 = t1; self.t2 = t2; self.t3 = t3 }
}

/// Where a participant is working (design §2.7); ephemeral.
public struct RoomFocus: Codable, Equatable, Sendable {
    public enum Editor: String, Codable, Sendable { case grid, chords, pianoRoll, mixer, listening }
    public var editor: Editor
    public var track: UUID?
    /// Bars (1-based, inclusive) the participant has selected.
    public var firstBar: Int?
    public var lastBar: Int?
    public var section: String?
    public init(editor: Editor, track: UUID? = nil, firstBar: Int? = nil, lastBar: Int? = nil, section: String? = nil) {
        self.editor = editor; self.track = track; self.firstBar = firstBar; self.lastBar = lastBar; self.section = section
    }
}

public struct RoomPresence: Codable, Equatable, Sendable {
    public var participant: UUID
    public var focus: RoomFocus
    public init(participant: UUID, focus: RoomFocus) { self.participant = participant; self.focus = focus }
}

public struct RoomRoster: Codable, Equatable, Sendable {
    public var participants: [RoomParticipant]
    public var settings: RoomSettings
    public init(participants: [RoomParticipant], settings: RoomSettings) { self.participants = participants; self.settings = settings }
}

public struct RoomAssetWant: Codable, Equatable, Sendable {
    public var sha256: String
    public var offset: Int
    public init(sha256: String, offset: Int = 0) { self.sha256 = sha256; self.offset = offset }
}

/// Binary: `u8 64 · sha256 (ASCII hex) · u64 offset · bytes` (≤ 64 KB).
public struct RoomAssetChunk: Equatable, Sendable {
    public var sha256: String
    public var offset: Int
    public var bytes: Data
    public init(sha256: String, offset: Int, bytes: Data) { self.sha256 = sha256; self.offset = offset; self.bytes = bytes }
}

public struct RoomAssetDone: Codable, Equatable, Sendable {
    public var sha256: String
    public var ok: Bool
    public init(sha256: String, ok: Bool) { self.sha256 = sha256; self.ok = ok }
}

public struct RoomBye: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable { case leave, close, remove }
    public var reason: Reason
    public init(reason: Reason) { self.reason = reason }
}

// MARK: - Messages and frames

public enum RoomCodecError: Error, Equatable {
    case tooLarge, truncated, unknownType, unknownStream, malformed, version
}

/// Every message of version 1.
public enum RoomMessage: Equatable, Sendable {
    case hello(RoomHello)
    case admit(RoomAdmit)
    case deny(RoomDeny)
    case welcome(RoomWelcome)
    case ops(RoomBatch)
    case applied(RoomApplied)
    case rejected(RoomRejected)
    case resync(RoomResync)
    case rejoin(RoomRejoin)
    case transport(RoomTransportMessage)
    case ping(RoomPing)
    case pong(RoomPing)
    case presence(RoomPresence)
    case roster(RoomRoster)
    case assetWant(RoomAssetWant)
    case assetChunk(RoomAssetChunk)
    case assetDone(RoomAssetDone)
    case bye(RoomBye)

    public var type: RoomMessageType {
        switch self {
        case .hello: .hello
        case .admit: .admit
        case .deny: .deny
        case .welcome: .welcome
        case .ops: .ops
        case .applied: .applied
        case .rejected: .rejected
        case .resync: .resync
        case .rejoin: .rejoin
        case .transport: .transport
        case .ping: .ping
        case .pong: .pong
        case .presence: .presence
        case .roster: .roster
        case .assetWant: .assetWant
        case .assetChunk: .assetChunk
        case .assetDone: .assetDone
        case .bye: .bye
        }
    }

    /// `u8 type · payload`.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        var body = Data([type.rawValue])
        switch self {
        case .hello(let value): body += try encoder.encode(value)
        case .admit(let value): body += try encoder.encode(value)
        case .deny(let value): body += try encoder.encode(value)
        case .welcome(let value): body += try encoder.encode(value)
        case .ops(let value): body += try encoder.encode(value)
        case .applied(let value): body += try encoder.encode(value)
        case .rejected(let value): body += try encoder.encode(value)
        case .resync(let value): body += try encoder.encode(value)
        case .rejoin(let value): body += try encoder.encode(value)
        case .transport(let value): body += try encoder.encode(value)
        case .ping(let value), .pong(let value): body += try encoder.encode(value)
        case .presence(let value): body += try encoder.encode(value)
        case .roster(let value): body += try encoder.encode(value)
        case .assetWant(let value): body += try encoder.encode(value)
        case .assetDone(let value): body += try encoder.encode(value)
        case .bye(let value): body += try encoder.encode(value)
        case .assetChunk(let chunk):
            guard chunk.sha256.utf8.count == 64, chunk.bytes.count <= RoomProtocol.maximumBulkChunk, chunk.offset >= 0 else { throw RoomCodecError.malformed }
            body.append(64); body += Data(chunk.sha256.utf8)
            var offset = UInt64(chunk.offset).bigEndian
            body += withUnsafeBytes(of: &offset) { Data($0) }
            body += chunk.bytes
        }
        guard body.count + 1 <= RoomProtocol.maximumFrameBytes else { throw RoomCodecError.tooLarge }
        return body
    }

    /// Refuses unknown types, oversize bodies and anything that does not decode; never traps on hostile bytes.
    public static func decode(_ body: Data) throws -> RoomMessage {
        guard body.count + 1 <= RoomProtocol.maximumFrameBytes else { throw RoomCodecError.tooLarge }
        guard let first = body.first else { throw RoomCodecError.truncated }
        guard let type = RoomMessageType(rawValue: first) else { throw RoomCodecError.unknownType }
        let payload = Data(body.dropFirst())
        let decoder = JSONDecoder()
        func value<T: Decodable>(_ kind: T.Type) throws -> T {
            do { return try decoder.decode(kind, from: payload) } catch { throw RoomCodecError.malformed }
        }
        switch type {
        case .hello:
            let hello = try value(RoomHello.self)
            guard hello.protocolVersion == RoomProtocol.version else { throw RoomCodecError.version }
            guard hello.publicKey.count <= 256, hello.nonce.count <= 64, (hello.proof?.count ?? 0) <= 4096 else { throw RoomCodecError.malformed }
            return .hello(hello)
        case .admit: return .admit(try value(RoomAdmit.self))
        case .deny: return .deny(try value(RoomDeny.self))
        case .welcome: return .welcome(try value(RoomWelcome.self))
        case .ops:
            let batch = try value(RoomBatch.self)
            guard batch.ops.count <= RoomProtocol.maximumOpsPerBatch else { throw RoomCodecError.tooLarge }
            return .ops(batch)
        case .applied: return .applied(try value(RoomApplied.self))
        case .rejected: return .rejected(try value(RoomRejected.self))
        case .resync: return .resync(try value(RoomResync.self))
        case .rejoin: return .rejoin(try value(RoomRejoin.self))
        case .transport: return .transport(try value(RoomTransportMessage.self))
        case .ping: return .ping(try value(RoomPing.self))
        case .pong: return .pong(try value(RoomPing.self))
        case .presence: return .presence(try value(RoomPresence.self))
        case .roster: return .roster(try value(RoomRoster.self))
        case .assetWant: return .assetWant(try value(RoomAssetWant.self))
        case .assetDone: return .assetDone(try value(RoomAssetDone.self))
        case .bye: return .bye(try value(RoomBye.self))
        case .assetChunk:
            let bytes = [UInt8](payload)
            guard bytes.count >= 1 + 64 + 8, bytes[0] == 64 else { throw RoomCodecError.truncated }
            guard let sha = String(bytes: bytes[1..<65], encoding: .ascii), sha.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw RoomCodecError.malformed }
            let offset = bytes[65..<73].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard offset <= UInt64(RoomProtocol.maximumSessionAssetBytes), bytes.count - 73 <= RoomProtocol.maximumBulkChunk else { throw RoomCodecError.malformed }
            return .assetChunk(RoomAssetChunk(sha256: sha, offset: Int(offset), bytes: Data(bytes[73...])))
        }
    }
}

/// The wire framing on a stream connection (TCP): `u32 length · u8 stream · body`.
public enum RoomWire {
    public static func frame(_ body: Data, stream: RoomStream) throws -> Data {
        guard body.count + 1 <= RoomProtocol.maximumFrameBytes else { throw RoomCodecError.tooLarge }
        var length = UInt32(body.count + 1).bigEndian
        var data = withUnsafeBytes(of: &length) { Data($0) }
        data.append(stream.rawValue)
        data += body
        return data
    }

    /// Splits a byte stream into frames. Throws on a frame over 4 MB or an unknown stream: the connection then closes.
    public struct Reader: Sendable {
        private var buffer = Data()
        public init() {}
        public var buffered: Int { buffer.count }
        public mutating func append(_ data: Data) throws -> [(Data, RoomStream)] {
            buffer += data
            var frames: [(Data, RoomStream)] = []
            while buffer.count >= 4 {
                let header = [UInt8](buffer.prefix(4))
                let length = header.reduce(0) { ($0 << 8) | Int($1) }
                guard length >= 1, length <= RoomProtocol.maximumFrameBytes else { buffer.removeAll(); throw RoomCodecError.tooLarge }
                guard buffer.count >= 4 + length else { break }
                let start = buffer.startIndex
                guard let stream = RoomStream(rawValue: buffer[start + 4]) else { buffer.removeAll(); throw RoomCodecError.unknownStream }
                frames.append((Data(buffer[(start + 5)..<(start + 4 + length)]), stream))
                buffer = Data(buffer[(start + 4 + length)...])
            }
            return frames
        }
    }
}

// MARK: - Bonjour advert and the QR link

/// The Bonjour TXT record (§A2.2): room id, room name, song, seats, protocol version and app build; never the device
/// name (the room name is the name the host typed).
public struct RoomAdvert: Equatable, Sendable {
    public var roomID: UUID
    public var hostName: String
    public var song: String
    public var taken: Int
    public var seats: Int
    public var protocolVersion: Int
    public var appBuild: String
    public var open: Bool
    /// The song with its sounds, in bytes ("Join Anya's room? “Summer” · 12 MB").
    public var bytes: Int?
    public init(roomID: UUID, hostName: String, song: String, taken: Int, seats: Int = RoomProtocol.maximumParticipants,
                protocolVersion: Int = RoomProtocol.version, appBuild: String, open: Bool = true, bytes: Int? = nil) {
        self.roomID = roomID; self.hostName = String(hostName.prefix(40)); self.song = String(song.prefix(60)); self.taken = taken; self.seats = seats
        self.protocolVersion = protocolVersion; self.appBuild = appBuild; self.open = open; self.bytes = bytes
    }

    public var isFull: Bool { taken >= seats }
    /// Same protocol and build (design §2.15 "Update to the same build").
    public func compatible(appBuild build: String) -> Bool { protocolVersion == RoomProtocol.version && appBuild == build }

    /// TXT entries (each value ≤ 255 bytes).
    public var txt: [String: String] {
        var entries = ["id": roomID.uuidString, "host": hostName, "song": song, "taken": String(taken), "seats": String(seats),
                       "v": String(protocolVersion), "build": appBuild, "open": open ? "1" : "0"]
        if let bytes { entries["size"] = String(bytes) }
        return entries
    }

    public init?(txt: [String: String]) {
        guard let id = txt["id"].flatMap(UUID.init(uuidString:)), let host = txt["host"], let song = txt["song"],
              let taken = txt["taken"].flatMap(Int.init), let seats = txt["seats"].flatMap(Int.init), let version = txt["v"].flatMap(Int.init),
              let build = txt["build"], (0...RoomProtocol.protocolParticipants).contains(taken), (1...RoomProtocol.protocolParticipants).contains(seats) else { return nil }
        self.init(roomID: id, hostName: host, song: song, taken: taken, seats: seats, protocolVersion: version, appBuild: build, open: txt["open"] != "0",
                  bytes: txt["size"].flatMap(Int.init).map { max(0, $0) })
    }

    /// The Bonjour service name: unique per room, carries no device name.
    public var serviceName: String { "La Grilla " + roomID.uuidString.prefix(8) }
}

/// `lagrilla://room#<roomID>.<host key fingerprint>.<one-time token>` (the host's QR code).
public struct RoomLink: Equatable, Sendable {
    public var roomID: UUID
    public var fingerprint: String
    public var token: String
    public init(roomID: UUID, fingerprint: String, token: String) { self.roomID = roomID; self.fingerprint = fingerprint; self.token = token }

    public var url: URL { URL(string: "\(RemixLink.scheme)://\(RoomProtocol.linkHost)#\(roomID.uuidString).\(fingerprint).\(token)")! }

    public init?(url: URL) {
        guard RoomProtocol.isRoomLink(url), let fragment = url.fragment else { return nil }
        let parts = fragment.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let id = UUID(uuidString: parts[0]), parts[1].count == 16, (16...64).contains(parts[2].count),
              parts[1].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              parts[2].utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
        self.init(roomID: id, fingerprint: parts[1], token: parts[2])
    }
}
