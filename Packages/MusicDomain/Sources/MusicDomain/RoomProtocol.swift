import Foundation

// MARK: - 61 · The room nearby: protocol version 1 (BUILD61_ARCHITECT §A2.2, §A2.3; group J owns this file)
//
// Up to 4 devices (the protocol carries 8), one host as the source of truth. Frames are
// `u32 length · u8 stream · u8 type · payload`, at most 4 MB; payloads are Codable JSON with sorted keys, bulk chunks
// binary. Control frames always pre-empt bulk chunks (≤ 64 KB). Encryption (X25519 → HKDF → ChaChaPoly, CryptoKit) is
// the app's `RoomCrypto` around these frames; the domain only sees plaintext through an injected cipher.
//
// Step 0 holds the shape: version, limits, streams, message types and the participant model. Group J adds the
// messages' payloads, the frame codec and its fuzz test, the handshake, host and client state machines.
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
    /// A guest away longer than this merges instead of replaying (design §2.11).
    public static let rejoinWindowSeconds = 600.0
    /// Play is scheduled this far ahead so every device starts on the same frame (§A2.6).
    public static let startLeadSeconds = 0.25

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
    public init(id: UUID = UUID(), name: String, slot: Int, isHost: Bool) { self.id = id; self.name = String(name.prefix(40)); self.slot = slot; self.isHost = isHost }
    /// The SF Symbol of the slot's shape.
    public var shape: String { ["circle.fill", "square.fill", "triangle.fill", "diamond.fill"][max(0, min(3, slot))] }
    /// One or two letters from the name ("Anya" → "A").
    public var initials: String { String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased() }
}

/// Why a host said no (`deny`), or why a batch was refused (`rejected`).
public enum RoomRefusal: String, Codable, Sendable { case full, version, declined, validation, deletedTarget, rate }
