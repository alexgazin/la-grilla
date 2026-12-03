import Testing
import Foundation
@testable import MusicDomain

/// 61 · J: the room's frames and messages (architect §A2.2–§A2.3, §B3 `RoomCodecTests`).
struct RoomCodecTests {
    static func everyMessage() throws -> [RoomMessage] {
        let participant = RoomParticipant(name: "Boris Ivanov", slot: 1, isHost: false)
        var transport = RoomTransportState(); transport.playing = true; transport.anchorHost = 12.5; transport.anchorTick = 3840; transport.bpm = 96.5
        transport.loopStart = 0; transport.loopEnd = 15_360; transport.by = participant.id; transport.sequence = 4
        let ops: [RoomOp] = [.set(.bpm, .double(96.5)), .delete(.marker(UUID())), .order(.tracks, [UUID(), UUID()]), .listPresence(.markers, true),
                             .orderChildren(.pattern(UUID()), .drums, [UUID()]), .upsert(.section(UUID()), .object(["name": .string("Chorus")]))]
        var report = RoomMergeReport(); report.added = 6; report.conflicts = 1; report.roomBPM = 96; report.myBPM = 92
        return [
            .hello(RoomHello(appBuild: "61", name: "Anya", publicKey: Data(repeating: 1, count: 32), nonce: Data(repeating: 2, count: 16), roomID: UUID(), proof: Data([9, 9]))),
            .admit(RoomAdmit(participant: participant, rejoinSecret: "s3cret", byToken: true)),
            .deny(RoomDeny(reason: .full, hostName: "Anya")),
            .welcome(RoomWelcome(roomID: UUID(), roomName: "Anya", hostName: "Anya", revision: 3, snapshot: Project.demo(),
                                 assets: [RoomAsset(sha256: String(repeating: "c", count: 64), bytes: 4096, kind: .take, id: UUID())],
                                 transport: transport, participants: [participant], settings: RoomSettings())),
            .ops(RoomBatch(baseRevision: 3, ops: ops)),
            .applied(RoomApplied(revision: 4, author: participant.id, batchID: UUID(), ops: ops, dropped: 1, baseRevision: 2)),
            .rejected(RoomRejected(batchID: UUID(), reason: .validation)),
            .resync(RoomResync(revision: 9, snapshot: Project.demo(), report: report)),
            .rejoin(RoomRejoin(participant: participant.id, lastRevision: 4, base: Project.demo(), current: Project.demo())),
            .transport(RoomTransportMessage(request: RoomTransportRequest(play: true, tick: 960, loopStart: 0, loopEnd: 7680))),
            .transport(RoomTransportMessage(state: transport)),
            .ping(RoomPing(t1: 1.25)), .pong(RoomPing(t1: 1.25, t2: 101.5, t3: 101.5)),
            .presence(RoomPresence(participant: participant.id, focus: RoomFocus(editor: .chords, track: UUID(), firstBar: 9, lastBar: 12, section: "Chorus"))),
            .roster(RoomRoster(participants: [participant], settings: RoomSettings())),
            .assetWant(RoomAssetWant(sha256: String(repeating: "d", count: 64), offset: 65_536)),
            .assetChunk(RoomAssetChunk(sha256: String(repeating: "e", count: 64), offset: 131_072, bytes: Data((0..<1000).map { UInt8($0 % 251) }))),
            .assetDone(RoomAssetDone(sha256: String(repeating: "f", count: 64), ok: true)),
            .bye(RoomBye(reason: .close)),
        ]
    }

    @Test func everyMessageRoundTripsThroughTheWire() throws {
        let messages = try Self.everyMessage()
        #expect(Set(messages.map(\.type)) == Set(RoomMessageType.allCases), "every type is covered")
        var reader = RoomWire.Reader()
        var stream = Data()
        for message in messages { stream += try RoomWire.frame(message.encoded(), stream: message.type.stream) }
        // Delivered in odd slices, as TCP does.
        var frames: [(Data, RoomStream)] = []
        var offset = 0, step = 1
        while offset < stream.count {
            let end = min(stream.count, offset + step)
            frames += try reader.append(Data(stream[offset..<end]))
            offset = end; step = step * 3 % 1_777 + 1
        }
        #expect(frames.count == messages.count && reader.buffered == 0)
        for (frame, message) in zip(frames, messages) {
            #expect(frame.1 == message.type.stream)
            #expect(try RoomMessage.decode(frame.0) == message)
        }
    }

    @Test func oversizeUnknownAndWrongVersionAreRefused() throws {
        var reader = RoomWire.Reader()
        var length = UInt32(RoomProtocol.maximumFrameBytes + 1).bigEndian
        #expect(throws: RoomCodecError.tooLarge) { try reader.append(withUnsafeBytes(of: &length) { Data($0) } + Data([0])) }
        #expect(throws: RoomCodecError.tooLarge) { try RoomWire.frame(Data(count: RoomProtocol.maximumFrameBytes), stream: .bulk) }
        var unknownStream = RoomWire.Reader()
        #expect(throws: RoomCodecError.unknownStream) { try unknownStream.append(Data([0, 0, 0, 2, 7, 1])) }
        #expect(throws: RoomCodecError.unknownType) { try RoomMessage.decode(Data([99]) + Data("{}".utf8)) }
        #expect(throws: RoomCodecError.truncated) { try RoomMessage.decode(Data()) }
        var hello = RoomHello(appBuild: "61", name: "x", publicKey: Data(count: 32), nonce: Data(count: 16))
        hello.protocolVersion = 2
        let encoder = JSONEncoder()
        #expect(throws: RoomCodecError.version) { try RoomMessage.decode(Data([RoomMessageType.hello.rawValue]) + encoder.encode(hello)) }
        let tooMany = RoomBatch(baseRevision: 0, ops: Array(repeating: .delete(.marker(UUID())), count: RoomProtocol.maximumOpsPerBatch + 1))
        #expect(throws: RoomCodecError.tooLarge) { try RoomMessage.decode(Data([RoomMessageType.ops.rawValue]) + encoder.encode(tooMany)) }
    }

    @Test func tenThousandRandomFramesNeverCrash() throws {
        var random = RoomRandom(seed: 61)
        var decoded = 0
        let samples = try Self.everyMessage().map { try $0.encoded() }
        for index in 0..<10_000 {
            var bytes: [UInt8]
            if index % 3 == 0 {
                // A real message with a few bytes flipped.
                bytes = [UInt8](samples[index % samples.count])
                for _ in 0..<Int.random(in: 1...4, using: &random) where !bytes.isEmpty { bytes[Int.random(in: 0..<bytes.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            } else {
                bytes = (0..<Int.random(in: 0...200, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
                if index % 2 == 0, !bytes.isEmpty { bytes[0] = RoomMessageType.allCases.randomElement(using: &random)!.rawValue }
            }
            if (try? RoomMessage.decode(Data(bytes))) != nil { decoded += 1 }
            var reader = RoomWire.Reader()
            _ = try? reader.append(Data(bytes))
        }
        #expect(decoded < 10_000)
    }

    @Test func advertAndLink() throws {
        let advert = RoomAdvert(roomID: UUID(), hostName: "Anya", song: "Summer", taken: 2, appBuild: "61", bytes: 12_000_000)
        #expect(RoomAdvert(txt: advert.txt) == advert)
        #expect(!advert.txt.values.contains { $0.contains("iPhone") }, "never the device name")
        #expect(advert.compatible(appBuild: "61") && !advert.compatible(appBuild: "60") && !advert.isFull)
        #expect(RoomAdvert(txt: ["id": "nope"]) == nil)
        let link = RoomLink(roomID: UUID(), fingerprint: "0123456789abcdef", token: RoomSecurity.token())
        #expect(RoomLink(url: link.url) == link && RoomProtocol.isRoomLink(link.url))
        #expect(RoomLink(url: URL(string: "lagrilla://room#abc.def.123")!) == nil)
        #expect(RoomLink(url: URL(string: "lagrilla://remix#x")!) == nil)
    }

    @Test func participantsHaveShapeAndInitials() {
        #expect(RoomParticipant(name: "Anya", slot: 0, isHost: true).initials == "A")
        #expect(RoomParticipant(name: "Boris Ivanov", slot: 1, isHost: false).initials == "BI")
        #expect(RoomParticipant(name: " ", slot: 2, isHost: false).initials == "?")
        #expect((0..<4).map { RoomParticipant(name: "x", slot: $0, isHost: $0 == 0).shape } == ["circle.fill", "square.fill", "triangle.fill", "diamond.fill"])
    }
}
