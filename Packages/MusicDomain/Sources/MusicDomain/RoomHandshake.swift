import Foundation

// MARK: - 61 · The room's handshake and sealed frames (BUILD61_ARCHITECT §A2.2; group J owns this file)
//
// 1. On connect the host says `hello` in the clear: room id, protocol, build, its X25519 room key and a nonce.
// 2. A guest checks the version (and, joining by QR, the room id and the host key's fingerprint), makes an ephemeral
//    key pair and answers `hello`: its key, nonce, name and a proof sealed with the new guest→host key (an empty proof,
//    the QR's one-time token, or a rejoin secret). Both sides now hold the same transcript:
//    SHA-256(host key · guest key · host nonce · guest nonce). HKDF over the X25519 secret with that transcript as salt
//    gives one ChaChaPoly key per direction; nonces are frame counters, so a replayed or reordered frame fails to open.
// 3. Both screens show the same 4-digit code from the transcript; the host admits by hand ("Boris wants to join · code
//    4719"). A man in the middle has a 1 in 10,000 chance per attempt, and every attempt is a visible join request.
//    A valid QR token or rejoin secret admits without asking (the token works once).
// Every frame after the two hellos is sealed. CryptoKit lives in the app (`RoomCrypto.swift`); the domain is tested
// with `RoomTestCrypto`, a deterministic stand-in that is not secure and is never used by the app.

/// Key agreement and AEAD, injected (CryptoKit in the app).
public protocol RoomCrypto: Sendable {
    /// A fresh X25519 key pair (raw representations).
    func makeKeyPair() -> RoomKeyPair
    /// X25519 with the peer's key, then HKDF-SHA256 (salt = transcript hash) into one 32-byte key per direction.
    func sessionKeys(privateKey: Data, peerPublicKey: Data, salt: Data) throws -> RoomSessionKeys
    /// ChaChaPoly with a 96-bit nonce made from `counter`; the output carries its tag.
    func seal(_ plaintext: Data, key: Data, counter: UInt64) throws -> Data
    func open(_ sealed: Data, key: Data, counter: UInt64) throws -> Data
}

public struct RoomKeyPair: Sendable {
    public var privateKey: Data
    public var publicKey: Data
    public init(privateKey: Data, publicKey: Data) { self.privateKey = privateKey; self.publicKey = publicKey }
}

public struct RoomSessionKeys: Equatable, Sendable {
    public var hostToGuest: Data
    public var guestToHost: Data
    public init(hostToGuest: Data, guestToHost: Data) { self.hostToGuest = hostToGuest; self.guestToHost = guestToHost }
}

public enum RoomHandshakeError: Error, Equatable {
    case version, wrongRoom, fingerprint, sealed, unexpected, badProof
}

public enum RoomSecurity {
    /// SHA-256 of `data` as bytes.
    public static func sha256(_ data: Data) -> Data {
        guard let hex = try? AssetIntegrity.sha256(data) else { return Data() }
        return hexData(hex)
    }

    static func hexData(_ hex: String) -> Data {
        var bytes: [UInt8] = []
        var iterator = hex.utf8.makeIterator()
        func nibble(_ c: UInt8) -> UInt8 { c >= 97 ? c - 87 : c >= 65 ? c - 55 : c - 48 }
        while let high = iterator.next(), let low = iterator.next() { bytes.append(nibble(high) << 4 | nibble(low)) }
        return Data(bytes)
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// The transcript both sides hash (keys and nonces in a fixed order).
    public static func transcript(hostKey: Data, guestKey: Data, hostNonce: Data, guestNonce: Data) -> Data {
        sha256(hostKey + guestKey + hostNonce + guestNonce)
    }

    /// The 4-digit code both screens show ("4719").
    public static func code(transcript: Data) -> String {
        let value = transcript.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return String(format: "%04d", Int(value % 10_000))
    }

    /// The host key's fingerprint in the QR link: the first 8 bytes of its SHA-256, hex.
    public static func fingerprint(_ publicKey: Data) -> String { hex(sha256(publicKey).prefix(8)) }

    /// Random bytes (nonces, tokens, secrets).
    public static func random(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) })
    }

    /// A token for the QR link or a rejoin secret (letters and digits).
    public static func token(_ length: Int = 22) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] })
    }
}

/// Sealed frames in both directions with counter nonces: anything replayed, reordered or forged fails to open. Each
/// stream counts on its own (control frames overtake bulk chunks in the send queue, after sealing), and the stream is in
/// the nonce's top bits, so the two never share a nonce.
public struct RoomSecureChannel: Sendable {
    let crypto: any RoomCrypto
    let sendKey: Data, receiveKey: Data
    public private(set) var sent: [UInt64] = [0, 0]
    public private(set) var received: [UInt64] = [0, 0]

    init(crypto: any RoomCrypto, sendKey: Data, receiveKey: Data) {
        self.crypto = crypto; self.sendKey = sendKey; self.receiveKey = receiveKey
    }

    static func nonce(_ counter: UInt64, _ stream: RoomStream) -> UInt64 { (UInt64(stream.rawValue) << 62) | counter }

    public mutating func seal(_ body: Data, on stream: RoomStream = .control) throws -> Data {
        let index = Int(stream.rawValue)
        let sealed = try crypto.seal(body, key: sendKey, counter: Self.nonce(sent[index], stream))
        sent[index] += 1
        return sealed
    }

    public mutating func open(_ sealed: Data, on stream: RoomStream = .control) throws -> Data {
        let index = Int(stream.rawValue)
        guard let body = try? crypto.open(sealed, key: receiveKey, counter: Self.nonce(received[index], stream)) else { throw RoomHandshakeError.sealed }
        received[index] += 1
        return body
    }
}

/// The host's side of one connection's handshake.
public struct RoomHostHandshake: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Ask the musician; both screens show `code`.
        case needsApproval(code: String, name: String, deviceClass: String)
        /// A valid QR token: admit without asking.
        case token(String, name: String, deviceClass: String)
        /// A participant coming back with its rejoin secret.
        case rejoin(UUID, secret: String, name: String)
        /// A different protocol or build.
        case versionMismatch(name: String)
    }
    let crypto: any RoomCrypto
    let keys: RoomKeyPair
    public let hello: RoomHello
    public private(set) var channel: RoomSecureChannel?
    public private(set) var code: String?

    public init(crypto: any RoomCrypto, roomKeys: RoomKeyPair, roomID: UUID, hostName: String, appBuild: String) {
        self.crypto = crypto; self.keys = roomKeys
        hello = RoomHello(appBuild: appBuild, name: hostName, publicKey: roomKeys.publicKey, nonce: RoomSecurity.random(16), roomID: roomID)
    }

    /// The guest's hello: derive the keys, open the proof, decide.
    public mutating func receive(_ guest: RoomHello) throws -> Outcome {
        guard channel == nil else { throw RoomHandshakeError.unexpected }
        let transcript = RoomSecurity.transcript(hostKey: keys.publicKey, guestKey: guest.publicKey, hostNonce: hello.nonce, guestNonce: guest.nonce)
        let session = try crypto.sessionKeys(privateKey: keys.privateKey, peerPublicKey: guest.publicKey, salt: transcript)
        var channel = RoomSecureChannel(crypto: crypto, sendKey: session.hostToGuest, receiveKey: session.guestToHost)
        code = RoomSecurity.code(transcript: transcript)
        guard guest.protocolVersion == hello.protocolVersion, guest.appBuild == hello.appBuild else {
            self.channel = channel
            return .versionMismatch(name: guest.name)
        }
        guard let sealed = guest.proof else { throw RoomHandshakeError.badProof }
        let proof = try JSONDecoder().decode(RoomProof.self, from: channel.open(sealed))
        self.channel = channel
        if let id = proof.rejoin, let secret = proof.secret { return .rejoin(id, secret: secret, name: guest.name) }
        if let token = proof.token { return .token(token, name: guest.name, deviceClass: guest.deviceClass) }
        return .needsApproval(code: code ?? "0000", name: guest.name, deviceClass: guest.deviceClass)
    }
}

/// The guest's side.
public struct RoomGuestHandshake: Sendable {
    let crypto: any RoomCrypto
    let keys: RoomKeyPair
    public let name: String, deviceClass: String, appBuild: String
    public let link: RoomLink?
    public let proof: RoomProof
    public private(set) var channel: RoomSecureChannel?
    public private(set) var code: String?
    public private(set) var host: RoomHello?

    public init(crypto: any RoomCrypto, name: String, deviceClass: String = "phone", appBuild: String, link: RoomLink? = nil, rejoin: (UUID, String)? = nil) {
        self.crypto = crypto; self.name = name; self.deviceClass = deviceClass; self.appBuild = appBuild; self.link = link
        keys = crypto.makeKeyPair()
        proof = RoomProof(token: rejoin == nil ? link?.token : nil, rejoin: rejoin?.0, secret: rejoin?.1)
    }

    /// The host's hello: check it, derive the keys, answer with our hello (carrying the sealed proof).
    public mutating func receive(_ hostHello: RoomHello) throws -> RoomHello {
        guard channel == nil else { throw RoomHandshakeError.unexpected }
        guard hostHello.protocolVersion == RoomProtocol.version, hostHello.appBuild == appBuild else { host = hostHello; throw RoomHandshakeError.version }
        if let link {
            guard hostHello.roomID == link.roomID else { throw RoomHandshakeError.wrongRoom }
            guard RoomSecurity.fingerprint(hostHello.publicKey) == link.fingerprint else { throw RoomHandshakeError.fingerprint }
        }
        host = hostHello
        let nonce = RoomSecurity.random(16)
        let transcript = RoomSecurity.transcript(hostKey: hostHello.publicKey, guestKey: keys.publicKey, hostNonce: hostHello.nonce, guestNonce: nonce)
        let session = try crypto.sessionKeys(privateKey: keys.privateKey, peerPublicKey: hostHello.publicKey, salt: transcript)
        var channel = RoomSecureChannel(crypto: crypto, sendKey: session.guestToHost, receiveKey: session.hostToGuest)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let sealed = try channel.seal(encoder.encode(proof))
        self.channel = channel
        code = RoomSecurity.code(transcript: transcript)
        return RoomHello(appBuild: appBuild, name: name, deviceClass: deviceClass, publicKey: keys.publicKey, nonce: nonce, proof: sealed)
    }
}

/// A deterministic stand-in for tests (Linux has no CryptoKit). **Not secure**: the "key agreement" hashes both public
/// keys and the "cipher" is a SHA-256 keystream with a SHA-256 tag. It exercises the state machines, counters, replay
/// refusal and tampering; the CryptoKit adapter is tested on macOS.
public struct RoomTestCrypto: RoomCrypto {
    public init() {}

    public func makeKeyPair() -> RoomKeyPair {
        let secret = RoomSecurity.random(32)
        return RoomKeyPair(privateKey: secret, publicKey: RoomSecurity.sha256(secret))
    }

    public func sessionKeys(privateKey: Data, peerPublicKey: Data, salt: Data) throws -> RoomSessionKeys {
        let mine = RoomSecurity.sha256(privateKey)
        let pair = [mine, peerPublicKey].sorted { $0.lexicographicallyPrecedes($1) }
        let shared = RoomSecurity.sha256(pair[0] + pair[1] + salt)
        return RoomSessionKeys(hostToGuest: RoomSecurity.sha256(shared + Data("h2g".utf8)), guestToHost: RoomSecurity.sha256(shared + Data("g2h".utf8)))
    }

    private func stream(_ key: Data, _ counter: UInt64, _ count: Int) -> [UInt8] {
        var out: [UInt8] = []
        var block: UInt64 = 0
        var nonce = counter.bigEndian
        let nonceData = withUnsafeBytes(of: &nonce) { Data($0) }
        while out.count < count {
            var index = block.bigEndian
            out += RoomSecurity.sha256(key + nonceData + withUnsafeBytes(of: &index) { Data($0) })
            block += 1
        }
        return Array(out.prefix(count))
    }

    private func tag(_ key: Data, _ counter: UInt64, _ cipher: Data) -> Data {
        var nonce = counter.bigEndian
        return RoomSecurity.sha256(key + withUnsafeBytes(of: &nonce) { Data($0) } + cipher).prefix(16)
    }

    public func seal(_ plaintext: Data, key: Data, counter: UInt64) throws -> Data {
        let keystream = stream(key, counter, plaintext.count)
        let cipher = Data(zip(plaintext, keystream).map { $0 ^ $1 })
        return cipher + tag(key, counter, cipher)
    }

    public func open(_ sealed: Data, key: Data, counter: UInt64) throws -> Data {
        guard sealed.count >= 16 else { throw RoomHandshakeError.sealed }
        let cipher = Data(sealed.dropLast(16)), received = Data(sealed.suffix(16))
        guard tag(key, counter, cipher) == received else { throw RoomHandshakeError.sealed }
        return Data(zip(cipher, stream(key, counter, cipher.count)).map { $0 ^ $1 })
    }
}
