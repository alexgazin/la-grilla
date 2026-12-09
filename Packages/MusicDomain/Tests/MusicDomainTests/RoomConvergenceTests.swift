import Testing
import Foundation
@testable import MusicDomain

/// 61 · J: the room converges (architect §B3 `RoomConvergenceTests`, and the integration pass "a room of 3 clients over
/// loopback"): concurrent edits, own-only undo, the shared clock, a dropped guest merging back with its copy in Versions,
/// and every model field arriving.
struct RoomConvergenceTests {
    static func edit(_ client: RoomClient, _ change: (inout Project) -> Void) {
        guard let before = client.displayed else { return }
        var after = before
        change(&after)
        client.commitLocal(before: before, after: after)
    }

    static func editHost(_ host: RoomHost, _ change: (inout Project) -> Void) {
        let before = host.project
        var after = before
        change(&after)
        host.commitLocal(before: before, after: after)
    }

    /// Host + 2 guests on a virtual Wi-Fi, each guest with its own clock offset and drift.
    @Test func threeDeviceRoomOnLoopback() throws {
        var song = try Golden60.compHarmony()   // audio tracks, comps, harmonies, sung notes, a double
        try song.addMelody(name: "Lead")
        song.normalizeSchema()
        let harness = RoomHarness(project: song, seed: 3, latency: 0.002, jitter: 0.001)
        let boris = harness.join("Boris", offset: 37.25, drift: 0.000_04)
        let vera = harness.join("Vera", offset: -1_234.5, drift: -0.000_03)
        #expect(boris.phase == .joined && vera.phase == .joined)
        #expect(harness.host.participants.map(\.name) == ["Anya", "Boris", "Vera"] && harness.host.participants.map(\.slot) == [0, 1, 2])

        // 1 · Every model field arrives (completeness): the guests show exactly the host's song.
        #expect(RoomSchema.unregisteredKeys.isEmpty)
        #expect(try harness.converged())
        #expect(vera.displayed?.audioTracks?.first?.takeGroups == song.audioTracks?.first?.takeGroups && vera.displayed?.voiceTakes == song.voiceTakes)

        // 2 · Concurrent edits, all made before anyone hears of the others'.
        let chord = song.patterns[0].chords[2].id
        Self.editHost(harness.host) { $0.bpm = 100 }
        Self.edit(boris) { p in p.patterns[0].chords[2].chord = Chord(root: 9, quality: .minor) }
        Self.edit(vera) { p in
            p.patterns[1].drums.append(DrumEvent(tick: 240, pad: 3, velocity: 80))
            p.markers = [Marker(tick: barTicks, text: "Vera: chorus here")]
            p.patterns[0].chords[2].chord = Chord(root: 9, quality: .m7)          // the same chord as Boris
            p.audioTracks![0].tune = LiveTuneSettings(enabled: true)               // a build-60 field
        }
        harness.settle(1)
        #expect(try harness.converged())
        let room = harness.host.project
        #expect(room.bpm == 100 && room.markers?.first?.text == "Vera: chorus here" && room.patterns[1].drums.contains { $0.tick == 240 && $0.pad == 3 })
        #expect(room.audioTracks![0].tune == LiveTuneSettings(enabled: true))
        let quality = room.patterns[0].chords.first { $0.id == chord }?.chord.quality
        #expect(quality == .m7 || quality == .minor, "the last writer wins the chord")
        for client in harness.clients { #expect(client.pending.isEmpty && (try? client.displayed?.validate()) != nil) }

        // 3 · Undo undoes only your own edits.
        Self.edit(boris) { $0.keyRoot = 7 }
        Self.edit(vera) { $0.sections[0].name = "Chorus" }
        harness.settle(0.5)
        _ = try #require(boris.undoLocal(redo: false))
        harness.settle(0.5)
        #expect(harness.host.project.keyRoot == song.keyRoot && harness.host.project.sections[0].name == "Chorus")
        #expect(try harness.converged())

        // 4 · The shared clock: each guest maps its clock to the host's within 1.5 ms, and a Play pressed by Boris
        // starts every device on the same host instant.
        harness.settle(15)
        for (index, client) in harness.clients.enumerated() {
            let local = harness.network.now * (1 + harness.drifts[index]) + harness.offsets[index]
            let error = abs(client.clock.hostTime(atLocal: local) - harness.network.now)
            #expect(error <= 0.001_5, "\(client.name): clock error \(error * 1000) ms")
        }
        boris.requestTransport(RoomTransportRequest(play: true, tick: 0, loopStart: 0, loopEnd: 4 * barTicks))
        harness.settle(0.1)
        let state = harness.host.transport
        #expect(state.playing && state.by == boris.me?.id && state.anchorHost > harness.network.now)
        for (index, client) in harness.clients.enumerated() {
            #expect(client.transport == state)
            // The guest's render start on its own clock, back on the host's: the anchor (output latency 0 here).
            let start = RoomTimeline(state: client.transport, outputLatency: 0).renderStart(clock: client.clock)
            let hostAtStart = (start - harness.offsets[index]) / (1 + harness.drifts[index])
            #expect(abs(hostAtStart - state.anchorHost) <= 0.001_5, "\(client.name) starts \((hostAtStart - state.anchorHost) * 1000) ms off")
        }
        // "Only I control the transport": a guest's Stop is refused.
        harness.host.update { $0.hostOnlyTransport = true }
        harness.settle(0.1)
        vera.requestTransport(RoomTransportRequest(play: false, tick: 0))
        harness.settle(0.3)
        #expect(harness.host.transport.playing && vera.transport.playing)

        // 5 · Vera drops; both sides keep editing; she comes back and merges, her copy saved in Versions.
        harness.drop(1)
        harness.settle(0.2)
        #expect(vera.phase == .offline)
        Self.edit(vera) { $0.bpm = 92 }
        Self.edit(vera) { p in p.markers = (p.markers ?? []) + [Marker(tick: 2 * barTicks, text: "offline idea")] }
        Self.editHost(harness.host) { $0.bpm = 96 }
        Self.edit(boris) { p in p.tracks[1].gain = -12 }
        harness.settle(1)
        harness.reconnect(1)
        harness.settle(1)
        #expect(vera.phase == .joined)
        #expect(try harness.converged())
        let merges = harness.clientEvents[1].compactMap { event -> (RoomMergeReport, Project)? in if case .merged(let r, let p) = event { return (r, p) }; return nil }
        let (report, mine) = try #require(merges.last)
        #expect(report.conflicts == 1 && report.roomBPM == 96 && report.myBPM == 92 && report.added >= 1)
        #expect(mine.bpm == 92, "her copy before the merge")
        #expect(harness.host.project.bpm == 96 && harness.host.project.markers?.contains { $0.text == "offline idea" } == true && harness.host.project.tracks[1].gain == -12)
        // "Mine before merge" lands in Versions of her local copy.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ProjectStore(root: folder)
        var local = mine; local.id = UUID(); local.name = "Summer (Anya's room)"
        let copy = local
        let version = try runBlocking { try await store.saveVersion(copy, name: "Mine before merge") }
        let versions = try runBlocking { await store.versions(of: copy.id) }
        #expect(versions.map(\.name) == ["Mine before merge"] && versions.first?.id == version.id && version.bpm == 92)
    }

    /// Four participants, 2,000 random edits on a jittery network with drops: at quiescence everyone shows the host's
    /// song, it validates, and every batch got a verdict (applied or rejected with a reason).
    @Test func fourParticipantsConvergeAfterTwoThousandRandomEdits() throws {
        var song = Project.demo()
        try song.addMelody(name: "Lead")
        let harness = RoomHarness(project: song, seed: 11, latency: 0.003, jitter: 0.002)
        for name in ["Boris", "Vera", "Gleb"] { harness.join(name) }
        var random = RoomRandom(seed: 2_000)
        var edits = 0, attempts = 0
        while edits < 2_000, attempts < 20_000 {
            attempts += 1
            let who = Int.random(in: 0...3, using: &random)
            if who == 0 {
                if let next = RoomFixtures.randomEdit(harness.host.project, &random, author: "Anya") {
                    harness.host.commitLocal(before: harness.host.project, after: next); edits += 1
                }
            } else {
                let client = harness.clients[who - 1]
                if let shown = client.displayed, let next = RoomFixtures.randomEdit(shown, &random, author: client.name) {
                    client.commitLocal(before: shown, after: next); edits += 1
                }
            }
            if edits % 400 == 399, let victim = (0..<3).randomElement(using: &random), harness.clients[victim].phase == .joined {
                harness.drop(victim)
                harness.settle(0.05)
                harness.reconnect(victim)
            }
            harness.settle(Double.random(in: 0...0.02, using: &random))
        }
        harness.settle(3)
        #expect(edits == 2_000)
        #expect(try harness.converged(), "every device shows the host's song")
        try harness.host.project.validate()
        for client in harness.clients {
            #expect(client.phase == .joined && client.pending.isEmpty, "\(client.name): every batch got a verdict")
            try client.displayed?.validate()
        }
        // Rejections always carry a reason, and are rare (overlapping concurrent edits only).
        let rejected = harness.clientEvents.flatMap { $0 }.compactMap { event -> RoomRefusal? in if case .rejected(let reason) = event { return reason }; return nil }
        #expect(rejected.count < 200)
        #expect(harness.host.revision > 1_500)
    }
}

/// Runs an async closure to completion from a synchronous test.
func runBlocking<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
    let semaphore = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result: Result<T, Error>?
    Task { do { result = .success(try await work()) } catch { result = .failure(error) }; semaphore.signal() }
    semaphore.wait()
    return try result!.get()
}
