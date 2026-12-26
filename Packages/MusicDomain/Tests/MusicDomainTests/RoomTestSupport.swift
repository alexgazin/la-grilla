import Foundation
@testable import MusicDomain

/// 61 · J: shared fixtures for the room tests — kitchen-sink songs, seeded random edits and a room on a virtual network.
enum RoomFixtures {
    static let build = "61"

    /// The room's part of a song (what must be equal on every device).
    static func shared(_ project: Project) throws -> [String: JSONValue] { try RoomTree(project).shared }

    /// Songs that between them set every model field added since build 59 (the 60 goldens, plus build-61 fields and the
    /// 60 clip and record fields the goldens leave nil).
    static func kitchenSinks() throws -> [Project] {
        var songs = try Golden60.songs().map(\.project)
        // 60 clip pan and fade shape, a stereo Int24 record.
        var clips = try Golden60.vocalChain()
        clips.audioTracks![1].clips[0].pan = 0.4
        clips.audioTracks![1].clips[0].fadeShape = .equalPower
        clips.audioAssets![1].channels = 2
        clips.audioAssets![1].encoding = .pcm24
        clips.markers = [Marker(tick: barTicks, text: "add vocals here")]
        clips.notes = [ProjectNote(author: "Vera", text: "Louder chorus")]
        clips.scale = nil
        clips.normalizeSchema()
        try clips.validate()
        songs.append(clips)
        // 61 · mastering, a plug-in instrument with its frozen sound, a stem lane and a stem record.
        var sixtyOne = try Golden59.audio()
        sixtyOne.mastering = Mastering()
        // 69 · a backing preset travels with the song.
        sixtyOne.backingPresets = [BackingPreset(name: "Without melody", setup: BackingSetup(tempoPercent: 90))]
        // 84 · what the app wrote travels with the song.
        AppMusic.record(&sixtyOne)
        // 85 · how the drums are played travels with the song.
        sixtyOne.drumTouch = DrumTouch(ghosts: 0.6, swing: 0.58, snareOffset: 12)
        sixtyOne.tracks[2].instrumentPlugin = Build61ContractTests.plugin()
        var frozen = sixtyOne.audioAssets![0]; frozen.id = UUID(); frozen.origin = .plugin
        sixtyOne.audioAssets!.append(frozen)
        sixtyOne.tracks[2].pluginFreeze = FrozenSound(assetID: frozen.id, stamp: "notes|state")
        var stem = sixtyOne.audioAssets![0]; stem.id = UUID(); stem.origin = .stem; stem.stem = Build61ContractTests.stemRef(); stem.channels = 2; stem.encoding = .pcm16
        sixtyOne.audioAssets!.append(stem)
        sixtyOne.audioTracks![0].stem = Build61ContractTests.stemRef()
        sixtyOne.normalizeSchema()
        try sixtyOne.validate()
        songs.append(sixtyOne)
        return songs
    }

    /// One random, valid edit of `project` (nil when the pick did not apply).
    static func randomEdit(_ project: Project, _ random: inout RoomRandom, author: String) -> Project? {
        var p = project
        let roll = Int.random(in: 0..<14, using: &random)
        let harmony = p.tracks[0].clips.first?.patternID
        let drums = p.tracks[1].clips.first?.patternID
        func pattern(_ id: UUID?) -> Int? { id.flatMap { id in p.patterns.firstIndex { $0.id == id } } }
        switch roll {
        case 0: p.bpm = Double(Int.random(in: 70...170, using: &random))
        case 1:
            guard let index = pattern(harmony), !p.patterns[index].chords.isEmpty else { return nil }
            let chord = Int.random(in: 0..<p.patterns[index].chords.count, using: &random)
            p.patterns[index].chords[chord].chord = Chord(root: Int.random(in: 0..<12, using: &random), quality: Bool.random(using: &random) ? .minor : .major)
        case 2:
            guard let index = pattern(drums) else { return nil }
            let tick = Int.random(in: 0..<(p.patterns[index].length / 240), using: &random) * 240
            p.patterns[index].drums.append(DrumEvent(tick: tick, pad: Int.random(in: 0..<8, using: &random), velocity: Int.random(in: 40...127, using: &random)))
        case 3:
            guard let index = pattern(drums), !p.patterns[index].drums.isEmpty else { return nil }
            p.patterns[index].drums.remove(at: Int.random(in: 0..<p.patterns[index].drums.count, using: &random))
        case 4:
            let track = Int.random(in: 0..<p.tracks.count, using: &random)
            p.tracks[track].gain = Double(Int.random(in: -30...0, using: &random))
            p.tracks[track].pan = Double(Int.random(in: -10...10, using: &random)) / 10
        case 5:
            let track = Int.random(in: 0..<p.tracks.count, using: &random)
            p.tracks[track].mute.toggle()
        case 6:
            guard (p.markers ?? []).count < 20 else { return nil }
            p.markers = (p.markers ?? []) + [Marker(tick: Int.random(in: 0..<(p.length / ppq), using: &random) * ppq, text: "\(author) here")]
        case 7:
            guard var markers = p.markers, !markers.isEmpty else { return nil }
            markers.remove(at: Int.random(in: 0..<markers.count, using: &random))
            p.markers = markers.isEmpty ? nil : markers
        case 8: p.sections[Int.random(in: 0..<p.sections.count, using: &random)].name = ["Verse", "Chorus", "Bridge", "Intro"].randomElement(using: &random)!
        case 9:
            guard p.tracks.count < 6 else { return nil }
            try? p.addMelody(name: "\(author) melody")
        case 10:
            guard let index = p.tracks.indices.dropFirst(2).randomElement(using: &random) else { return nil }
            try? p.deleteTrack(p.tracks[index].id)
        case 11:
            guard let track = p.tracks.dropFirst(2).randomElement(using: &random), let clip = track.clips.first, let index = pattern(clip.patternID) else { return nil }
            var notes = p.patterns[index].notes ?? []
            let tick = Int.random(in: 0..<(p.patterns[index].length / 240), using: &random) * 240
            notes.append(NoteEvent(tick: tick, duration: 240, pitch: Int.random(in: 55...80, using: &random), velocity: 90))
            p.patterns[index].notes = notes
        case 12: p.keyRoot = Int.random(in: 0..<12, using: &random)
        default:
            guard let index = pattern(drums), p.patterns[index].drums.count > 1 else { return nil }
            p.patterns[index].drums.reverse()
        }
        guard p != project, (try? p.validate()) != nil else { return nil }
        return p
    }
}

/// A host and guests on a virtual network, each with its own clock (offset and drift against the network's).
final class RoomHarness {
    let network: RoomVirtualNetwork
    let host: RoomHost
    var clients: [RoomClient] = []
    var ends: [RoomSimulatedEnd] = []
    var offsets: [Double] = []
    var drifts: [Double] = []
    var hostEvents: [RoomHost.Event] = []
    var clientEvents: [[RoomClient.Event]] = []
    var autoAdmit = true
    let latency: Double, jitter: Double

    init(project: Project, seed: UInt64 = 61, latency: Double = 0.002, jitter: Double = 0.001) {
        let network = RoomVirtualNetwork(seed: seed)
        self.network = network; self.latency = latency; self.jitter = jitter
        host = RoomHost(project: project, hostName: "Anya", crypto: RoomTestCrypto(), appBuild: RoomFixtures.build, clock: { network.now })
        host.onEvent = { [weak self] event in
            guard let self else { return }
            self.hostEvents.append(event)
            if case .joinRequest(let request) = event, self.autoAdmit { self.host.admit(request.id) }
        }
    }

    /// A guest joins (and is let in); `offset` and `drift` set its clock against the host's.
    @discardableResult func join(_ name: String, offset: Double = 0, drift: Double = 0, link: RoomLink? = nil) -> RoomClient {
        let network = self.network
        let index = clients.count
        let client = RoomClient(name: name, crypto: RoomTestCrypto(), appBuild: RoomFixtures.build, link: link, clock: { network.now * (1 + drift) + offset })
        clientEvents.append([])
        client.onEvent = { [weak self] event in self?.clientEvents[index].append(event) }
        clients.append(client); offsets.append(offset); drifts.append(drift)
        ends.append(connect(client))
        settle(0.5)
        return client
    }

    func connect(_ client: RoomClient) -> RoomSimulatedEnd {
        let (hostEnd, guestEnd) = network.connect(latency: latency, jitter: jitter)
        client.connect(guestEnd)
        host.accept(hostEnd)
        return guestEnd
    }

    /// Drops a guest's connection (Wi-Fi gone).
    func drop(_ index: Int) { ends[index].drop() }

    /// Brings a dropped guest back on a new connection.
    func reconnect(_ index: Int) { ends[index] = connect(clients[index]); settle(0.5) }

    /// Runs the network with host and guest ticks every 50 ms.
    func settle(_ seconds: Double = 1) {
        network.run(until: network.now + seconds, every: 0.05) {
            host.tick()
            for client in clients { client.tick() }
        }
    }

    /// Everyone shows the host's song and nothing is pending.
    func converged() throws -> Bool {
        let truth = try RoomFixtures.shared(host.project)
        for client in clients where client.phase == .joined {
            guard client.pending.isEmpty, let shown = client.displayed, try RoomFixtures.shared(shown) == truth else { return false }
        }
        return true
    }
}
