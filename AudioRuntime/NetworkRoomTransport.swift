import Foundation
import Network
import MusicDomain

// MARK: - 61 · The room on Network.framework (BUILD61_ARCHITECT §A2.2, §A2.8; group J owns this file)
//
// TCP with `noDelay` and a 5 s keepalive, Bonjour `_lagrilla-room._tcp` with peer-to-peer on (AWDL works without a
// router). One connection per guest carries the two logical streams; control frames always go before bulk chunks.
// The TXT record carries the room id, the host's typed name, the song, the seats, the protocol and the build — never
// the device name. "Denied" is the browser's policy-denied DNS error (iOS has no status API for Local Network).
// Under `--room-transport=loopback` the same state machines run in-process with a bot (`RoomBot`); nothing browses
// and no system prompt can appear. Everything here runs on the main queue.

/// One TCP connection framed with `RoomWire`.
final class NetworkRoomTransport: RoomTransport, @unchecked Sendable {
    var onReceive: ((Data, RoomStream) -> Void)?
    var onClose: (() -> Void)?
    /// The connection is up (guests start the handshake clock here) or it failed (the café case: see `RoomController`).
    var onReady: (() -> Void)?
    private let connection: NWConnection
    private var reader = RoomWire.Reader()
    private var control: [Data] = [], bulk: [Data] = []
    private var sending = false
    private(set) var isClosed = false

    init(connection: NWConnection) { self.connection = connection }

    convenience init(endpoint: NWEndpoint) { self.init(connection: NWConnection(to: endpoint, using: Self.parameters())) }

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.connectionTimeout = 8
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.onReady?(); self.receive()
            case .failed, .cancelled: self.finish()
            default: break
            }
        }
        connection.start(queue: .main)
    }

    func send(_ frame: Data, on stream: RoomStream) {
        guard !isClosed, let framed = try? RoomWire.frame(frame, stream: stream) else { return }
        if stream == .control { control.append(framed) } else { bulk.append(framed) }
        pump()
    }

    /// One frame in flight at a time; the next is a control frame whenever one waits.
    private func pump() {
        guard !sending, !isClosed else { return }
        let next: Data
        if !control.isEmpty { next = control.removeFirst() } else if !bulk.isEmpty { next = bulk.removeFirst() } else { return }
        sending = true
        connection.send(content: next, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.sending = false
            if error != nil { self.finish(); return }
            self.pump()
        })
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 << 10) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data, !data.isEmpty {
                do { for (frame, stream) in try self.reader.append(data) { self.onReceive?(frame, stream) } }
                catch { self.close(); return }
            }
            if isComplete || error != nil { self.finish(); return }
            self.receive()
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        onClose?()
    }

    private func finish() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        onClose?()
    }
}

/// The host's Bonjour listener: new connections become transports for `RoomHost.accept`.
final class RoomListener: @unchecked Sendable {
    var onConnection: ((NetworkRoomTransport) -> Void)?
    /// Local Network denied, or the listener failed.
    var onFailure: ((Bool) -> Void)?
    private var listener: NWListener?

    func start(_ advert: RoomAdvert) {
        guard listener == nil, let listener = try? NWListener(using: NetworkRoomTransport.parameters()) else { onFailure?(false); return }
        listener.service = NWListener.Service(name: advert.serviceName, type: RoomProtocol.bonjourType, domain: nil, txtRecord: NWTXTRecord(advert.txt))
        listener.newConnectionHandler = { [weak self] connection in
            let transport = NetworkRoomTransport(connection: connection)
            self?.onConnection?(transport)
            transport.start()
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let error): self?.onFailure?(RoomDiscovery.isPolicyDenied(error))
            case .waiting(let error): if RoomDiscovery.isPolicyDenied(error) { self?.onFailure?(true) }
            default: break
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    /// Seats taken or "Let new people in" changed: the TXT record follows.
    func update(_ advert: RoomAdvert) {
        listener?.service = NWListener.Service(name: advert.serviceName, type: RoomProtocol.bonjourType, domain: nil, txtRecord: NWTXTRecord(advert.txt))
    }

    func stop() { listener?.cancel(); listener = nil }
}

/// A room someone nearby opened.
struct NearbyRoom: Identifiable, Equatable {
    var id: UUID { advert.roomID }
    var advert: RoomAdvert
    /// Nil for the loopback bot's room.
    var endpoint: NWEndpoint?
    static func == (a: NearbyRoom, b: NearbyRoom) -> Bool { a.advert == b.advert && a.endpoint == b.endpoint }
}

/// Bonjour browsing for rooms, the Local Network permission and the Wi-Fi path (for honest messages).
final class RoomDiscovery: @unchecked Sendable {
    enum State: Equatable { case idle, searching, denied, failed }
    var onRooms: (([NearbyRoom]) -> Void)?
    var onState: ((State) -> Void)?
    /// True while the device is on a Wi-Fi network (for the café and hotel message).
    private(set) var onWiFi = false
    var onPath: ((Bool) -> Void)?
    private var browser: NWBrowser?
    private var monitor: NWPathMonitor?

    /// The browser's policy-denied DNS error is the only sign that Local Network was refused (kDNSServiceErr_PolicyDenied).
    static func isPolicyDenied(_ error: NWError) -> Bool {
        if case .dns(let code) = error { return Int(code) == -65570 }
        return false
    }

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: RoomProtocol.bonjourType, domain: nil), using: parameters)
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready, .setup: self?.onState?(.searching)
            case .waiting(let error), .failed(let error): self?.onState?(Self.isPolicyDenied(error) ? .denied : .failed)
            case .cancelled: self?.onState?(.idle)
            @unknown default: break
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let rooms = results.compactMap { result -> NearbyRoom? in
                guard case .bonjour(let record) = result.metadata, let advert = RoomAdvert(txt: record.dictionary) else { return nil }
                return NearbyRoom(advert: advert, endpoint: result.endpoint)
            }
            self?.onRooms?(rooms.sorted { a, b in a.advert.hostName < b.advert.hostName })
        }
        browser.start(queue: .main)
        self.browser = browser
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.onWiFi = path.status == .satisfied
            self.onPath?(self.onWiFi)
        }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    func stop() {
        browser?.cancel(); browser = nil
        monitor?.cancel(); monitor = nil
    }
}

/// An in-process connection for `--room-transport=loopback`: delivery on the next main-queue turn (as a network
/// would), in order. `drop()` cuts it like a lost Wi-Fi.
final class RoomAsyncLoopback: RoomTransport, @unchecked Sendable {
    var onReceive: ((Data, RoomStream) -> Void)?
    var onClose: (() -> Void)?
    private weak var peer: RoomAsyncLoopback?
    private(set) var isClosed = false

    static func pair() -> (RoomAsyncLoopback, RoomAsyncLoopback) {
        let a = RoomAsyncLoopback(), b = RoomAsyncLoopback()
        a.peer = b; b.peer = a
        return (a, b)
    }

    func send(_ frame: Data, on stream: RoomStream) {
        guard !isClosed, let peer else { return }
        DispatchQueue.main.async { [weak peer] in
            guard let peer, !peer.isClosed else { return }
            peer.onReceive?(frame, stream)
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        onClose?()
        DispatchQueue.main.async { [weak peer] in peer?.closeLocally() }
    }

    func drop() { closeLocally(); peer?.closeLocally() }

    fileprivate func closeLocally() {
        guard !isClosed else { return }
        isClosed = true
        onClose?()
    }
}

/// The in-process participant of the room UI tests (design §2.18): "Bot" hosts a room nearby or joins the musician's,
/// as the `--room-fixture` says, and plays its part (tempo 96, a conflicting chord, bars 9–12, a dropped connection).
@MainActor final class RoomBot {
    static let name = "Bot"
    let fixture: String
    private(set) var host: RoomHost?
    private(set) var client: RoomClient?
    private var link: RoomAsyncLoopback?
    /// While true (drop-rejoin), the bot's room does not answer.
    private var outage = false
    private var reacted = false
    private var lastChords: [UUID: Chord] = [:]

    init(fixture: String) { self.fixture = fixture }

    var hostsNearby: Bool { ["host-nearby", "drop-rejoin", "full", "version-mismatch", "peer-bot-conflict"].contains(fixture) }
    var joinsTheMusician: Bool { ["peer-bot-join", "peer-bot-edits"].contains(fixture) }

    static func song() -> Project {
        var song = Project(name: "Bot song", bars: 16)
        song.patterns[0].chords = (0..<16).map { bar in ChordEvent(tick: bar * barTicks, chord: Chord(root: [0, 9, 5, 7][bar % 4], quality: bar % 4 == 1 ? .minor : .major)) }
        song.patterns[1].drums = (0..<16).flatMap { bar in [DrumEvent(tick: bar * barTicks, pad: 0), DrumEvent(tick: bar * barTicks + barTicks / 2, pad: 1)] }
        return song
    }

    /// The bot's room in the "Nearby" list.
    func advert(appBuild: String) -> NearbyRoom? {
        guard hostsNearby else { return nil }
        let id = UUID(uuidString: "61B07000-0000-4000-8000-000000000061")!
        let build = fixture == "version-mismatch" ? "60" : appBuild
        return NearbyRoom(advert: RoomAdvert(roomID: id, hostName: Self.name, song: "Bot song", taken: fixture == "full" ? 4 : 1, appBuild: build), endpoint: nil)
    }

    /// The musician joins the bot's room: a new in-process connection (nil during the drop-rejoin outage). `edited`: the musician
    /// has changed something while cut off.
    func connect(appBuild: String, edited: Bool = false) -> RoomTransport? {
        if edited { outage = false }
        guard !outage else { return nil }
        if host == nil {
            let host = RoomHost(project: Self.song(), hostName: Self.name, crypto: RoomCryptoKit(), appBuild: appBuild, clock: { ProcessInfo.processInfo.systemUptime })
            host.onEvent = { [weak self] event in MainActor.assumeIsolated { self?.hostEvent(event) } }
            self.host = host
        }
        let (mine, theirs) = RoomAsyncLoopback.pair()
        host?.accept(mine)
        link = mine
        return theirs
    }

    /// The bot joins the musician's room.
    func join(_ musician: RoomHost, appBuild: String) {
        let client = RoomClient(name: Self.name, crypto: RoomCryptoKit(), appBuild: appBuild, clock: { ProcessInfo.processInfo.systemUptime })
        client.onEvent = { [weak self] event in MainActor.assumeIsolated { self?.clientEvent(event) } }
        self.client = client
        let (mine, theirs) = RoomAsyncLoopback.pair()
        client.connect(mine)
        musician.accept(theirs)
    }

    func tick() { host?.tick(); client?.tick() }

    /// Whether the bot could press Play (`room.transport-host-only` makes it "disabled").
    var transportDiagnostics: String { (client?.settings.hostOnlyTransport ?? false) ? "bot-transport-disabled" : "bot-transport-enabled" }

    private func hostEvent(_ event: RoomHost.Event) {
        switch event {
        case .joinRequest(let request):
            DispatchQueue.main.asyncAfter(deadline: .now() + (Luz.noticesStay ? 20 : 1)) { [weak self] in MainActor.assumeIsolated { self?.host?.admit(request.id) } }
        case .joined:
            remember(host?.project)
            afterJoining()
            if fixture == "drop-rejoin" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in MainActor.assumeIsolated { self?.dropAndChangeTempo() } }
            }
        case .changed(let project, _): reactToChords(project)
        default: break
        }
    }

    private func clientEvent(_ event: RoomClient.Event) {
        switch event {
        case .phase(.joined): remember(client?.displayed); afterJoining()
        case .displayed(let project): reactToChords(project)
        default: break
        }
    }

    private func afterJoining() {
        let focus = RoomFocus(editor: .chords, firstBar: 9, lastBar: 12, section: nil)
        host?.sendPresence(focus); client?.setFocus(focus)
        if fixture == "peer-bot-edits" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in MainActor.assumeIsolated { self?.edit { song in song.bpm = 96 } } }
        }
    }

    private func edit(_ change: (inout Project) -> Void) {
        if let host {
            let before = host.project
            var after = before
            change(&after)
            host.commitLocal(before: before, after: after)
        } else if let client, let before = client.displayed {
            var after = before
            change(&after)
            client.commitLocal(before: before, after: after)
        }
    }

    private func remember(_ project: Project?) {
        guard let harmony = project?.patterns.first else { return }
        lastChords = Dictionary(harmony.chords.map { ($0.id, $0.chord) }, uniquingKeysWith: { first, _ in first })
    }

    /// peer-bot-conflict: the musician changes a chord; a moment later the bot changes the same one.
    private func reactToChords(_ project: Project) {
        defer { remember(project) }
        guard fixture == "peer-bot-conflict", !reacted, let harmony = project.patterns.first,
              let changed = harmony.chords.first(where: { lastChords[$0.id] != nil && lastChords[$0.id] != $0.chord }) else { return }
        reacted = true
        let id = changed.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated {
                self?.edit { p in
                    if let index = p.patterns[0].chords.firstIndex(where: { chord in chord.id == id }) { p.patterns[0].chords[index].chord = Chord(root: 9, quality: .m7) }
                }
            }
        }
    }

    /// drop-rejoin: the connection drops until the musician has changed something (two minutes at most); meanwhile the room's tempo
    /// changes to 96.
    private func dropAndChangeTempo() {
        outage = true
        link?.drop()
        edit { $0.bpm = 96 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in MainActor.assumeIsolated { self?.outage = false } }
    }
}
