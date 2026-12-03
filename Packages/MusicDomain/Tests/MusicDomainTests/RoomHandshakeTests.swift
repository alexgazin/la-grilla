import Testing
import Foundation
@testable import MusicDomain

/// 61 · J: the handshake and sealed frames with the deterministic test cipher (architect §B3 `RoomHandshakeTests`;
/// the CryptoKit adapter is tested on macOS).
struct RoomHandshakeTests {
    let crypto = RoomTestCrypto()

    func pair(link: RoomLink? = nil, guestBuild: String = "61", keys: RoomKeyPair? = nil, roomID: UUID = UUID()) throws
        -> (host: RoomHostHandshake, guest: RoomGuestHandshake, outcome: RoomHostHandshake.Outcome) {
        var host = RoomHostHandshake(crypto: crypto, roomKeys: keys ?? crypto.makeKeyPair(), roomID: roomID, hostName: "Anya", appBuild: "61")
        var guest = RoomGuestHandshake(crypto: crypto, name: "Boris", appBuild: guestBuild, link: link)
        let answer = try guest.receive(host.hello)
        let outcome = try host.receive(answer)
        return (host, guest, outcome)
    }

    @Test func bothSidesShowTheSameCodeAndTheHostDecides() throws {
        let (host, guest, outcome) = try pair()
        #expect(host.code == guest.code && host.code?.count == 4 && host.code?.allSatisfy(\.isNumber) == true)
        #expect(outcome == .needsApproval(code: host.code!, name: "Boris", deviceClass: "phone"))
        // Sealed both ways from here.
        var hostChannel = try #require(host.channel), guestChannel = try #require(guest.channel)
        let sealed = try hostChannel.seal(Data("admit".utf8))
        #expect(try guestChannel.open(sealed) == Data("admit".utf8))
        let back = try guestChannel.seal(Data("ops".utf8))
        #expect(try hostChannel.open(back) == Data("ops".utf8))
    }

    @Test func codesDifferAcrossAttempts() throws {
        var codes = Set<String>()
        for _ in 0..<20 { codes.insert(try pair().host.code ?? "") }
        #expect(codes.count > 10, "fresh keys and nonces each time")
        let transcript = RoomSecurity.transcript(hostKey: Data([1]), guestKey: Data([2]), hostNonce: Data([3]), guestNonce: Data([4]))
        #expect(RoomSecurity.code(transcript: transcript) == RoomSecurity.code(transcript: transcript))
    }

    @Test func replayReorderAndTamperingAreRefused() throws {
        let (host, guest, _) = try pair()
        var hostChannel = try #require(host.channel), guestChannel = try #require(guest.channel)
        let first = try hostChannel.seal(Data("one".utf8)), second = try hostChannel.seal(Data("two".utf8))
        #expect(throws: RoomHandshakeError.sealed) { try guestChannel.open(second) }       // reordered
        #expect(try guestChannel.open(first) == Data("one".utf8))
        #expect(throws: RoomHandshakeError.sealed) { try guestChannel.open(first) }        // replayed
        var tampered = second; tampered[0] ^= 1
        #expect(throws: RoomHandshakeError.sealed) { try guestChannel.open(tampered) }
        #expect(try guestChannel.open(second) == Data("two".utf8))
        // Control and bulk count on their own: a chunk sealed first may be sent later.
        let chunk = try hostChannel.seal(Data("chunk".utf8), on: .bulk), op = try hostChannel.seal(Data("op".utf8), on: .control)
        #expect(try guestChannel.open(op, on: .control) == Data("op".utf8))
        #expect(try guestChannel.open(chunk, on: .bulk) == Data("chunk".utf8))
        #expect(throws: RoomHandshakeError.sealed) { try guestChannel.open(chunk, on: .control) }
    }

    @Test func theQRTokenAdmitsOnceAndChecksTheHostKey() throws {
        let keys = crypto.makeKeyPair(), roomID = UUID()
        let link = RoomLink(roomID: roomID, fingerprint: RoomSecurity.fingerprint(keys.publicKey), token: RoomSecurity.token())
        let (_, _, outcome) = try pair(link: link, keys: keys, roomID: roomID)
        #expect(outcome == .token(link.token, name: "Boris", deviceClass: "phone"))
        // Another host (a different key) or another room is refused before anything is sent.
        #expect(throws: RoomHandshakeError.fingerprint) { try pair(link: link, roomID: roomID) }
        #expect(throws: RoomHandshakeError.wrongRoom) { try pair(link: link, keys: keys) }
        // Single use, enforced by the host.
        let network = RoomVirtualNetwork()
        let host = RoomHost(project: .demo(), hostName: "Anya", crypto: crypto, appBuild: "61", clock: { network.now })
        let qr = host.makeLink()
        var joined: [Bool] = []
        host.onEvent = { if case .joined(_, let byToken) = $0 { joined.append(byToken) } }
        for attempt in 0..<2 {
            let guest = RoomClient(name: "Vera", crypto: crypto, appBuild: "61", link: qr, clock: { network.now })
            let (a, b) = network.connect()
            guest.connect(b); host.accept(a)
            network.run(until: network.now + 1)
            if attempt == 0 { #expect(guest.phase == .joined) } else { #expect(guest.phase == .closed(.denied(.badToken, hostName: "Anya"))) }
        }
        #expect(joined == [true])
    }

    @Test func aDifferentBuildIsRefusedOnBothSides() throws {
        #expect(throws: RoomHandshakeError.version) { try pair(guestBuild: "60") }
        let network = RoomVirtualNetwork()
        let host = RoomHost(project: .demo(), hostName: "Anya", crypto: crypto, appBuild: "61", clock: { network.now })
        let guest = RoomClient(name: "Boris", crypto: crypto, appBuild: "60", clock: { network.now })
        let (a, b) = network.connect()
        guest.connect(b); host.accept(a)
        network.run(until: 1)
        #expect(guest.phase == .closed(.versionMismatch(hostName: "Anya")))
    }

    @Test func admitDeclineFullAndLock() throws {
        let harness = RoomHarness(project: .demo())
        harness.autoAdmit = false
        let boris = harness.join("Boris")
        guard case .waiting(let code) = boris.phase else { Issue.record("waiting for the host"); return }
        #expect(harness.host.requests.first?.code == code && harness.host.requests.first?.name == "Boris")
        harness.host.decline(harness.host.requests[0].id)
        harness.settle()
        #expect(boris.phase == .closed(.denied(.declined, hostName: "Anya")))
        harness.autoAdmit = true
        for name in ["Vera", "Gleb", "Dina"] { harness.join(name) }
        #expect(harness.host.participants.count == 4 && harness.host.participants.map(\.slot) == [0, 1, 2, 3])
        let fifth = harness.join("Egor")
        #expect(fifth.phase == .closed(.denied(.full, hostName: "Anya")), "four devices: no fifth colour")
        harness.host.update { $0.open = false }
        harness.host.remove(harness.host.participants[3].id)
        harness.settle()
        #expect(harness.clients[3].phase == .closed(.removed))
        let late = harness.join("Fedor")
        #expect(late.phase == .closed(.denied(.closed, hostName: "Anya")), "\"Let new people in\" is off")
    }
}
