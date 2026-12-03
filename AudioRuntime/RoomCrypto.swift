import Foundation
import CryptoKit
import MusicDomain

/// 61 · The room's cipher (BUILD61_ARCHITECT §A2.2; group J owns this file): Apple's CryptoKit only — X25519 key
/// agreement, HKDF-SHA256 with the handshake transcript as salt, one ChaChaPoly key per direction, nonces from frame
/// counters (so a replayed or reordered frame does not open). Our own protocol over OS-provided cryptography:
/// `ITSAppUsesNonExemptEncryption` stays false (manager decision D7; the owner confirms in App Store Connect).
struct RoomCryptoKit: RoomCrypto {
    func makeKeyPair() -> RoomKeyPair {
        let key = Curve25519.KeyAgreement.PrivateKey()
        return RoomKeyPair(privateKey: key.rawRepresentation, publicKey: key.publicKey.rawRepresentation)
    }

    func sessionKeys(privateKey: Data, peerPublicKey: Data, salt: Data) throws -> RoomSessionKeys {
        let mine = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey)
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
        let secret = try mine.sharedSecretFromKeyAgreement(with: peer)
        func derive(_ label: String) -> Data {
            let key = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data(label.utf8), outputByteCount: 32)
            return key.withUnsafeBytes { bytes in Data(bytes) }
        }
        return RoomSessionKeys(hostToGuest: derive("lagrilla-room-v1 host-to-guest"), guestToHost: derive("lagrilla-room-v1 guest-to-host"))
    }

    /// Ciphertext followed by the 16-byte tag; the nonce is never sent (both sides count frames).
    func seal(_ plaintext: Data, key: Data, counter: UInt64) throws -> Data {
        let box = try ChaChaPoly.seal(plaintext, using: SymmetricKey(data: key), nonce: try Self.nonce(counter))
        return box.ciphertext + box.tag
    }

    func open(_ sealed: Data, key: Data, counter: UInt64) throws -> Data {
        guard sealed.count >= 16 else { throw RoomHandshakeError.sealed }
        let box = try ChaChaPoly.SealedBox(nonce: try Self.nonce(counter), ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
        return try ChaChaPoly.open(box, using: SymmetricKey(data: key))
    }

    /// 96 bits: four zero bytes, then the counter big-endian (the stream sits in its top bits).
    static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        var big = counter.bigEndian
        let bytes = Data(count: 4) + withUnsafeBytes(of: &big) { Data($0) }
        return try ChaChaPoly.Nonce(data: bytes)
    }

    /// SHA-256 of a file read in 1 MB pieces (received recordings can be larger than one read).
    static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
