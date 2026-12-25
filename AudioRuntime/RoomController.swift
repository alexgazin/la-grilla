import Foundation
import AVFoundation
import AudioDSP
import MusicDomain
import Observation
import UIKit

/// 61 · The room's controller on the session (BUILD61_ARCHITECT §A2; group J owns this file). It becomes
/// `Session.roomObserver`: every committed edit turns into the room's operations, Undo undoes only this participant's
/// edits, Play and Stop are requests to the host. It runs `RoomHost` or `RoomClient` over Network.framework (or the
/// in-process bot under `--room-transport=loopback`), applies the room's changes to the open song outside the global
/// history, schedules the shared start on the render front and keeps the kernel on the timeline with the tempo trim.
/// A guest's song is a local copy ("Summer (Anya's room)"); after a dropped connection it merges back and its copy
/// before the merge is saved in Versions.
@MainActor @Observable final class RoomController: RoomObserver {
    enum Role: Equatable { case none, host, guest }
    enum Discovery: Equatable { case idle, searching, denied, failed }

    /// The app has one session; it has one room controller.
    private static var current: RoomController?
    static func shared(for session: Session) -> RoomController {
        if let current, current.session === session { return current }
        let controller = RoomController(session: session)
        current = controller
        return controller
    }

    @ObservationIgnored private unowned let session: Session
    // Who and where.
    private(set) var role: Role = .none
    private(set) var discovery: Discovery = .idle
    private(set) var nearby: [NearbyRoom] = []
    private(set) var onWiFi = false
    /// Searching this long on Wi-Fi without a room: the café and hotel line under "No one nearby yet".
    private(set) var longSearch = false
    /// A room was found but could not be reached (client isolation): the honest message.
    private(set) var unreachable = false
    /// UI tests start fresh every launch (intro, name) and never write the musician's own defaults.
    var displayName: String { didSet { if !Luz.uiTesting { UserDefaults.standard.set(displayName, forKey: Self.nameKey) }; namedThisLaunch = true } }
    var introSeen: Bool { didSet { if !Luz.uiTesting { UserDefaults.standard.set(introSeen, forKey: Self.introKey) } } }
    var hasName: Bool { namedThisLaunch || (!Luz.uiTesting && UserDefaults.standard.string(forKey: Self.nameKey) != nil) }
    @ObservationIgnored private var namedThisLaunch = false
    // The room.
    private(set) var participants: [RoomParticipant] = []
    private(set) var settings = RoomSettings()
    private(set) var transport = RoomTransportState()
    private(set) var me: RoomParticipant?
    private(set) var roomName = ""
    private(set) var songName = ""
    private(set) var guestPhase: RoomClient.Phase?
    private(set) var joinRequests: [RoomHost.JoinRequest] = []
    private(set) var link: RoomLink?
    private(set) var presence: [UUID: RoomFocus] = [:]
    // Notices.
    private(set) var conflict: RoomConflict?
    private(set) var deletedBy: String?
    private(set) var lostEdit = false
    private(set) var mergeReport: RoomMergeReport?
    private(set) var flash: String?
    private(set) var tempoToast: String?
    private(set) var presenceHint: String?
    private(set) var undoRefusal: String?
    private(set) var closedMessage: String?
    private(set) var versionMismatch: String?
    private(set) var muteMe = false
    /// Joining: whose room (for "Waiting for Anya to let you in").
    private(set) var joiningHost = ""
    private(set) var connectFailed = false
    /// What the guest's strip says about the connection. The client is not observed, so the tick copies these from it once a
    /// second and only when they change: a screen that read the client itself kept the old words until something else redrew it.
    private(set) var weakConnection = false
    private(set) var catchingUp = false
    /// The guest's tracks whose sound is still on the host (stems before they are offered).
    private(set) var missingSounds = false
    /// UI tests: what the in-process bot could do (`RoomBot.transportDiagnostics`).
    private(set) var botDiagnostics: String?

    @ObservationIgnored private var host: RoomHost?
    @ObservationIgnored private var client: RoomClient?
    @ObservationIgnored private var bot: RoomBot?
    @ObservationIgnored private var browser: RoomDiscovery?
    @ObservationIgnored private var listener: RoomListener?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ticks = 0
    /// The oldest edit on its way to the host when `followConnection` last looked.
    @ObservationIgnored private var oldestSent: UUID?
    @ObservationIgnored private var joinedRoom: NearbyRoom?
    @ObservationIgnored private var localCopyID: UUID?
    @ObservationIgnored private var preRoom: Project?
    @ObservationIgnored private var offlineSince: Double?
    @ObservationIgnored private var nextReconnect = 0.0
    @ObservationIgnored private var searchStarted = 0.0
    @ObservationIgnored private var trim = RoomTrimController()
    @ObservationIgnored private var lastFocus: RoomFocus?
    @ObservationIgnored private var hintedFocus: [UUID: RoomFocus] = [:]
    @ObservationIgnored private var assets: RoomFileAssets
    @ObservationIgnored private var lastMessages: [String: Double] = [:]

    static let nameKey = "room.displayName"
    static let introKey = "room.introSeen"
    static var appBuild: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "61" }
    static func now() -> Double { ProcessInfo.processInfo.systemUptime }
    private let launch = Build61Launch.current

    private init(session: Session) {
        self.session = session
        displayName = (Luz.uiTesting ? nil : UserDefaults.standard.string(forKey: Self.nameKey)) ?? RoomCopy.text("Musician")
        introSeen = Luz.uiTesting ? false : UserDefaults.standard.bool(forKey: Self.introKey)
        assets = RoomFileAssets(store: session.store)
        if launch.roomIsLoopback, let fixture = launch.roomFixture { bot = RoomBot(fixture: fixture) }
    }

    var isLoopback: Bool { launch.roomIsLoopback }
    var inRoom: Bool { role != .none }
    var isHost: Bool { role == .host }
    var joined: Bool { role == .host || guestPhase == .joined || guestPhase == .offline }
    var offline: Bool { guestPhase == .offline }
    var hostParticipant: RoomParticipant? { participants.first { $0.isHost } }
    var hostDisplayName: String { hostParticipant?.name ?? roomName }
    /// "Anya's room".
    var roomTitle: String { RoomCopy.format("%@'s room", hostDisplayName) }
    var receiving: (received: Int, total: Int)? { if case .receiving(let received, let total)? = guestPhase { return (received, total) }; return nil }
    var code: String? { if case .waiting(let code)? = guestPhase { return code }; return nil }

    /// The strip's status word (design §2.5).
    var status: String {
        if let flash { return flash }
        if offline { return RoomCopy.text("offline · retrying") }
        if settings.hostAway, !isHost { return RoomCopy.format("%@ left La Grilla; the room is waiting", hostDisplayName) }
        if weakConnection { return RoomCopy.text("weak connection") }
        if catchingUp { return RoomCopy.text("catching up…") }
        return RoomCopy.text("together")
    }

    // MARK: Discovery

    /// "Continue" on the intro: the first browse is what shows the system's Local Network prompt.
    func continueIntro() { introSeen = true; startBrowsing() }

    func startBrowsing() {
        unreachable = false
        searchStarted = Self.now()
        longSearch = false
        if isLoopback {
            discovery = launch.roomFixture == "denied" ? .denied : .searching
            nearby = bot?.advert(appBuild: Self.appBuild).map { [$0] } ?? []
            startTimer()
            return
        }
        let browser = self.browser ?? RoomDiscovery()
        browser.onState = { [weak self] state in MainActor.assumeIsolated { self?.discoveryChanged(state) } }
        browser.onRooms = { [weak self] rooms in
            MainActor.assumeIsolated {
                guard let self else { return }
                let own = self.host?.roomID
                self.nearby = rooms.filter { room in room.advert.roomID != own }
            }
        }
        browser.onPath = { [weak self] wifi in MainActor.assumeIsolated { self?.onWiFi = wifi } }
        self.browser = browser
        discovery = .searching
        browser.start()
        startTimer()
    }

    func stopBrowsing() {
        guard role == .none else { return }
        browser?.stop(); browser = nil
        if discovery != .denied { discovery = .idle }
        stopTimerIfIdle()
    }

    private func discoveryChanged(_ state: RoomDiscovery.State) {
        switch state {
        case .denied: discovery = .denied
        case .failed: discovery = .failed
        case .searching: if discovery != .denied { discovery = .searching }
        case .idle: break
        }
    }

    /// "Check again" after Local Network was refused.
    func retryPermission() { browser?.stop(); browser = nil; discovery = .idle; startBrowsing() }

    // MARK: Hosting

    /// "Open a room" with the open song.
    func openRoom() {
        guard role == .none else { return }
        let song = session.project
        let host = RoomHost(project: song, hostName: displayName, crypto: RoomCryptoKit(), appBuild: Self.appBuild, clock: { RoomController.now() })
        host.assets = assets
        assets.song = song
        host.onEvent = { [weak self] event in MainActor.assumeIsolated { self?.hostEvent(event) } }
        self.host = host
        refuseBlocked()
        role = .host
        preRoom = song
        roomName = displayName; songName = song.name
        participants = host.participants; settings = host.settings; me = host.me
        link = host.makeLink()
        beginRoom()
        if let bot, bot.joinsTheMusician {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated { if let host = self?.host { bot.join(host, appBuild: RoomController.appBuild) } }
            }
        } else if !isLoopback {
            let listener = RoomListener()
            listener.onConnection = { [weak self] transport in MainActor.assumeIsolated { self?.host?.accept(transport) } }
            listener.onFailure = { [weak self] denied in MainActor.assumeIsolated { if denied { self?.discovery = .denied } } }
            listener.start(advert(host))
            self.listener = listener
        }
        session.sheet = .roomPanel
    }

    /// The Bonjour advert with the song's size.
    private func advert(_ host: RoomHost) -> RoomAdvert {
        var advert = host.advert
        advert.bytes = songBytes
        return advert
    }

    func admit(_ id: Int) { host?.admit(id); joinRequests = host?.requests ?? [] }
    func decline(_ id: Int) { host?.decline(id); joinRequests = host?.requests ?? [] }
    func remove(_ participant: RoomParticipant) { host?.remove(participant.id) }
    /// 66 · Names blocked on this iPhone (Settings › Shared songs and rooms) are declined without asking the host.
    func refuseBlocked() {
        // Read live, so an Unblock in Settings counts in a room that is already open.
        host?.refuses = { [weak self] name in MainActor.assumeIsolated { self?.session.blockedPeople.contains(name) ?? false } }
        let blocked = session.blockedPeople
        for request in joinRequests where blocked.contains(request.name) { decline(request.id) }
    }
    /// 66 · "Block": the host removes the guest and declines that name from now on, here and in later rooms.
    func block(_ participant: RoomParticipant) {
        session.blockedPeople.block(participant.name)
        refuseBlocked()
        remove(participant)
    }
    /// 66 · A guest's "Leave and block": leaves, and that host's rooms no longer show under Nearby.
    func leaveAndBlockHost() {
        session.blockedPeople.block(hostDisplayName)
        leave()
    }
    /// 66 · Nearby rooms without the ones whose host is blocked.
    var visibleNearby: [NearbyRoom] { nearby.filter { !session.blockedPeople.contains($0.advert.hostName) } }
    /// A fresh one-time QR code (the last one may have been used).
    func refreshLink() { link = host?.makeLink() }
    func setHostOnlyTransport(_ on: Bool) { host?.update { $0.hostOnlyTransport = on } }
    func setSoundHostOnly(_ on: Bool) { host?.update { $0.soundHostOnly = on }; applyGain() }
    func setOpen(_ on: Bool) { host?.update { $0.open = on } }
    func offerStems() { host?.offerStems() }
    func setMuteMe(_ on: Bool) { muteMe = on; applyGain() }

    /// Stem tracks in the song and their size (the host's "Send them to guests · 170 MB" row).
    var stemsBytes: Int? {
        let stems = RoomAssets.manifest(session.project).filter { $0.kind == .stem }
        return stems.isEmpty ? nil : stems.reduce(0) { $0 + $1.bytes }
    }

    /// "12 MB with sounds": the song and every sound a guest would receive.
    var songBytes: Int {
        let json = (try? JSONEncoder().encode(session.project).count) ?? 0
        return json + RoomAssets.manifest(session.project).filter { $0.kind != .stem }.reduce(0) { $0 + $1.bytes }
    }

    private func hostEvent(_ event: RoomHost.Event) {
        guard let host else { return }
        switch event {
        case .joinRequest, .requestWithdrawn:
            joinRequests = host.requests
        case .joined(let participant, let byToken):
            if byToken { refreshLink(); session.showToast(RoomCopy.format("%@ joined with the QR code", participant.name)) }
            refreshRoster()
        case .left:
            refreshRoster()
        case .changed(let project, let author):
            let tempoChanged = project.bpm != session.project.bpm
            show(project)
            if tempoChanged { toastTempo(author.name, project.bpm) }
        case .conflict(let value):
            conflict = value
            expire(.conflict, after: 6)
        case .transport(let state):
            applyTransport(state)
        case .presence(let value):
            presence[value.participant] = value.focus
            checkPresenceHint()
        case .roster:
            refreshRoster()
        case .undoRefused(let by):
            refuseUndo(by)
        }
    }

    private func refreshRoster() {
        if let host {
            participants = host.participants; settings = host.settings; joinRequests = host.requests
            listener?.update(advert(host))
        } else if let client {
            participants = client.participants; settings = client.settings
        }
        applyGain()
    }

    // MARK: Joining

    /// "Join" on a nearby room (after the confirmation dialog).
    func join(_ room: NearbyRoom) {
        guard role == .none else { return }
        guard room.advert.compatible(appBuild: Self.appBuild) else { versionMismatch = room.advert.hostName; return }
        guard !room.advert.isFull else { return }
        joinedRoom = room
        joiningHost = room.advert.hostName
        startClient(link: nil)
        connect()
    }

    /// The host's QR code opened the app (`lagrilla://room#…`): join that room by its id, no approval needed.
    func join(link: RoomLink) {
        guard role == .none else { return }
        if isLoopback, let room = bot?.advert(appBuild: Self.appBuild) { join(room); return }
        startBrowsing()
        joiningHost = ""
        startClient(link: link)
        pendingLink = link
    }

    @ObservationIgnored private var pendingLink: RoomLink?

    private func startClient(link: RoomLink?) {
        let client = RoomClient(name: displayName, deviceClass: UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone", crypto: RoomCryptoKit(),
                                appBuild: Self.appBuild, link: link, clock: { RoomController.now() })
        client.assets = assets
        client.onEvent = { [weak self] event in MainActor.assumeIsolated { self?.clientEvent(event) } }
        self.client = client
        role = .guest
        guestPhase = .connecting
        connectFailed = false
        unreachable = false
        startTimer()
    }

    /// Connects (or reconnects) the guest to its room; false when the room cannot be reached now.
    @discardableResult private func connect() -> Bool {
        guard let client else { return false }
        if isLoopback {
            guard let transport = bot?.connect(appBuild: Self.appBuild, edited: client.hasUnconfirmedEdits) else { return false }
            client.connect(transport)
            return true
        }
        guard let endpoint = joinedRoom?.endpoint else { return false }
        let transport = NetworkRoomTransport(endpoint: endpoint)
        client.connect(transport)
        transport.start()
        // No hello within 8 s: the network keeps devices apart (cafés, hotels).
        let attempt = ObjectIdentifier(client)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let current = self.client, ObjectIdentifier(current) == attempt, current.phase == .connecting else { return }
                self.unreachable = true
                self.connectFailed = true
            }
        }
        return true
    }

    /// "Cancel" while waiting for the host.
    func cancelJoin() { client?.cancel(); endRoom(keepMessage: false) }

    private func clientEvent(_ event: RoomClient.Event) {
        guard let client else { return }
        switch event {
        case .phase(let phase):
            let previous = guestPhase
            guestPhase = phase
            switch phase {
            case .waiting: joiningHost = client.hostName
            case .joined:
                offlineSince = nil
                roomName = client.roomName; songName = client.displayed?.name ?? ""
                refreshRoster(); me = client.me
                if localCopyID == nil { openLocalCopy() }
                if previous == .offline { session.showToast(RoomCopy.text("together")) }
            case .offline:
                offlineSince = Self.now(); nextReconnect = Self.now() + 3
                applyTransport(RoomTransportState())   // the room's transport stops for you; the song plays locally
            case .closed(let closure): closed(closure)
            default: break
            }
        case .displayed(let project):
            let tempoChanged = localCopyID != nil && project.bpm != session.project.bpm && session.project.id == localCopyID
            show(project)
            if tempoChanged, let author = client.ledger.author(of: "set.bpm").flatMap(client.participant), author.id != client.me?.id { toastTempo(author.name, project.bpm) }
        case .conflict(let value):
            conflict = value
            expire(.conflict, after: 6)
        case .lostEdits(let mine, let by):
            saveVersion(mine)
            if let by { deletedBy = by.name; expire(.deletedBy, after: 6) } else { lostEdit = true; expire(.lostEdit, after: 5) }
        case .rejected: break
        case .transport(let state): applyTransport(state)
        case .presence(let value):
            presence[value.participant] = value.focus
            checkPresenceHint()
        case .roster: refreshRoster()
        case .merged(let report, let mine):
            saveVersion(mine)
            if report.conflicts > 0 { mergeReport = report } else { session.showToast(RoomCopy.format("You're back in the room · %@ changes added", String(report.added))) }
        case .undoRefused(let by): refuseUndo(by)
        }
    }

    private func closed(_ closure: RoomClient.Closure) {
        switch closure {
        case .closedByHost: closedMessage = RoomCopy.format("The room is closed. Your copy “%@” is saved with all your changes.", session.project.name)
        case .removed: closedMessage = RoomCopy.format("%@ removed you from the room. You keep a copy of the song.", hostDisplayName)
        case .denied(let reason, let hostName):
            if reason == .declined { closedMessage = RoomCopy.format("%@ didn't let you in.", hostName) }
            else if reason == .full { closedMessage = RoomCopy.format("%@ of %@ · full", String(RoomProtocol.maximumParticipants), String(RoomProtocol.maximumParticipants)) }
            else { closedMessage = RoomCopy.text("The connection to the room failed.") }
        case .versionMismatch(let hostName): versionMismatch = hostName
        case .failed: if localCopyID == nil { connectFailed = true; unreachable = true }
        case .left: break
        }
        endRoom(keepMessage: true)
    }

    /// The guest's song opens as its own copy, "Summer (Anya's room)"; its sounds are installed first.
    private func openLocalCopy() {
        guard let client, let shown = client.displayed else { return }
        var local = shown
        local.id = UUID()
        local.name = decorated(shown.name)
        let copy = local
        localCopyID = copy.id
        assets.install(for: copy)
        let session = self.session
        Task { @MainActor [weak self] in
            await session.open(copy)
            guard let self, session.project.id == copy.id else { return }
            session.history = History()
            self.beginRoom()
            if let latest = self.client?.displayed { self.show(latest) }
            await session.save()
        }
    }

    /// "Summer (Anya's room)".
    private func decorated(_ name: String) -> String { String(RoomCopy.format("%@ (%@'s room)", name, hostDisplayName).prefix(120)) }

    private func undecorated(_ name: String) -> String {
        guard let client, let roomSong = client.displayed?.name, name == decorated(roomSong) else { return name }
        return roomSong
    }

    // MARK: Leaving

    /// "Leave the room": the copy stays in Projects.
    func leave() { client?.leave(); endRoom(keepMessage: false) }

    /// "Close the room": everyone keeps a copy.
    func closeRoom() { host?.close(); endRoom(keepMessage: false) }

    private func beginRoom() {
        session.roomObserver = self
        startTimer()
        ScreenAwake.hold(.room, true)
        observeLifecycle()
    }

    private func endRoom(keepMessage: Bool) {
        let wasHost = role == .host
        if wasHost, let preRoom, session.project.id == preRoom.id {
            // One history checkpoint for the whole room: Undo after it goes back to the song before the room.
            var start = preRoom
            start.revision = session.project.revision
            var history = History()
            var current = start
            let now = session.project
            if (try? history.apply(&current, { project in project = now; project.revision = start.revision })) != nil {
                session.history = history
                session.project = current
                session.scheduleSave()
            }
        } else {
            session.history = History()
        }
        if session.roomObserver === self { session.roomObserver = nil }
        listener?.stop(); listener = nil
        host = nil; client = nil
        role = .none
        guestPhase = nil; participants = []; joinRequests = []; presence = [:]; me = nil
        localCopyID = nil; preRoom = nil; joinedRoom = nil; pendingLink = nil; offlineSince = nil
        transport = RoomTransportState(); trim.reset()
        conflict = nil; presenceHint = nil; flash = nil; tempoToast = nil
        weakConnection = false; catchingUp = false; missingSounds = false; oldestSent = nil
        if !keepMessage { closedMessage = nil }
        setTrim(1)
        ScreenAwake.hold(.room, false)
        stopTimerIfIdle()
    }

    func dismissClosedMessage() { closedMessage = nil }
    func dismissVersionMismatch() { versionMismatch = nil }
    func dismissMergeReport() { mergeReport = nil }

    // MARK: RoomObserver

    func didCommit(before: Project, after: Project) {
        switch role {
        case .host: host?.commitLocal(before: before, after: after); assets.song = after
        case .guest:
            guard let id = localCopyID, before.id == id, after.id == id else { return }
            client?.commitLocal(before: roomSpace(before), after: roomSpace(after))
        case .none: break
        }
    }

    func roomUndo(redo: Bool) -> Bool {
        switch role {
        case .host:
            if let project = host?.undoLocal(redo: redo) { show(project) } else if host?.undo.canUndo == false, !redo { refuseUndo(nil, nothing: true) }
            return true
        case .guest:
            guard localCopyID == session.project.id else { return false }
            if let project = client?.undoLocal(redo: redo) { show(project) } else if client?.undo.canUndo == false, !redo { refuseUndo(nil, nothing: true) }
            return true
        case .none: return false
        }
    }

    func roomTransport(play: Bool) -> Bool {
        switch role {
        case .none: return false
        case .guest:
            guard guestPhase == .joined, localCopyID == session.project.id else { return false }
            if settings.hostOnlyTransport {
                session.showToast(RoomCopy.format("%@ controls the transport", hostDisplayName))
                return true
            }
            client?.requestTransport(request(play: play))
        case .host:
            host?.requestTransport(request(play: play))
        }
        return true
    }

    private func request(play: Bool) -> RoomTransportRequest {
        let range = session.loopRange
        let tick = session.audio.tick >= Double(range.upperBound) || session.audio.tick < Double(range.lowerBound) ? range.lowerBound : Int(session.audio.tick)
        return RoomTransportRequest(play: play, tick: Double(tick), loopStart: session.loop ? range.lowerBound : nil, loopEnd: session.loop ? range.upperBound : nil, countIn: false)
    }

    /// The guest's copy in the room's terms (its own id and decorated name are local).
    private func roomSpace(_ local: Project) -> Project {
        var project = local
        project.name = undecorated(local.name)
        return project
    }

    /// Shows the room's song in the session, outside the global history (the room's changes are not this device's
    /// edits to undo).
    private func show(_ project: Project) {
        var next = project
        if role == .guest {
            guard let id = localCopyID, session.project.id == id else { return }
            next.id = id
            next.name = decorated(project.name)
        } else if session.project.id != project.id { return }
        guard next != session.project else { return }
        next.revision = min(Project.maximumRevision, session.project.revision + 1)
        next.modified = Date()
        session.project = next
        session.sync()
        session.scheduleSave()
        if role == .host { assets.song = next }
    }

    private func saveVersion(_ room: Project) {
        guard let id = localCopyID else { return }
        var local = room
        local.id = id
        local.name = decorated(room.name)
        local.revision = session.project.revision
        let copy = local
        let store = session.store
        let name = String(RoomCopy.text("Mine before merge").prefix(60))
        Task { _ = try? await store.saveVersion(copy, name: name) }
    }

    /// "Bring mine back · Am9".
    func bringBack() {
        guard let conflict else { return }
        let project = host?.bringBack(conflict) ?? client?.bringBack(conflict)
        if let project { show(project) }
        self.conflict = nil
    }

    func dismissConflict() { conflict = nil }

    private func refuseUndo(_ by: RoomParticipant?, nothing: Bool = false) {
        undoRefusal = nothing ? RoomCopy.text("Nothing of yours to undo.") : RoomCopy.format("Couldn't undo: %@ has already changed that spot.", by?.name ?? hostDisplayName)
        expire(.undoRefusal, after: 4)
    }

    private func toastTempo(_ name: String, _ bpm: Double) {
        tempoToast = RoomCopy.format("%@: %@ BPM", name, String(Int(bpm.rounded())))
        expire(.tempoToast, after: 3)
    }

    /// The room's short-lived notices.
    private enum Notice: String, Sendable { case conflict, deletedBy, flash, tempoToast, presenceHint, undoRefusal, lostEdit }

    private func expire(_ notice: Notice, after seconds: Double) {
        let token = UUID()
        expiryTokens[notice.rawValue] = token
        DispatchQueue.main.asyncAfter(deadline: .now() + Luz.stay(seconds)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.expiryTokens[notice.rawValue] == token else { return }
                self.clear(notice)
            }
        }
    }

    private func clear(_ notice: Notice) {
        switch notice {
        case .conflict: conflict = nil
        case .deletedBy: deletedBy = nil
        case .flash: flash = nil
        case .tempoToast: tempoToast = nil
        case .presenceHint: presenceHint = nil
        case .undoRefusal: undoRefusal = nil
        case .lostEdit: lostEdit = false
        }
    }
    @ObservationIgnored private var expiryTokens: [String: UUID] = [:]

    // MARK: Shared transport

    private var clock: RoomClock? { client?.clock }

    private var outputLatency: Double { AVAudioSession.sharedInstance().outputLatency }

    /// The latency lab's measurement beyond what iOS reports (half the extra round trip), D60-4.
    private var calibration: Double {
        guard let measured = session.routeLatency[session.currentRouteKey] else { return 0 }
        let audio = AVAudioSession.sharedInstance()
        return max(0, (measured / 1000 - audio.inputLatency - audio.outputLatency) / 2)
    }

    private func applyTransport(_ state: RoomTransportState) {
        let previous = transport
        transport = state
        if state.playing, !previous.playing || state.sequence != previous.sequence, let by = state.by, by != me?.id,
           let name = participants.first(where: { $0.id == by })?.name {
            flash = RoomCopy.format("▶ %@", name)
            expire(.flash, after: 2)
        }
        guard state.sequence != previous.sequence || state.playing != previous.playing else { return }
        trim.reset(); setTrim(1)
        if state.playing { followLoop(state) }
        schedule(state, play: state.playing, tick: state.anchorTick, atHost: state.anchorHost)
        applyGain()
    }

    /// The requester's loop becomes everyone's, so the timeline and the kernel wrap at the same seam.
    private func followLoop(_ state: RoomTransportState) {
        guard let start = state.loopStart, let end = state.loopEnd, end > start else {
            if session.loop { session.loop = false; session.sync() }
            return
        }
        let project = session.project
        guard let section = project.sections.last(where: { $0.start <= start }) else { return }
        let bars = max(1, (end - section.start) / barTicks)
        if !session.loop || session.selectedSection != section.id || session.loopBars != bars {
            session.selectedSection = section.id; session.loopBars = bars; session.loop = true
            session.sync()
        }
    }

    /// Starts or stops the kernel so the anchor is heard at `atHost` (host clock) on this device.
    private func schedule(_ state: RoomTransportState, play: Bool, tick: Double, atHost: Double) {
        guard session.ensureAudio() else { return }
        if play { session.audio.takeOutput() } // 84: another app's music stops, as it does at Play
        var shifted = state
        shifted.anchorHost = atHost
        let timeline = RoomTimeline(state: shifted, outputLatency: outputLatency, calibration: calibration)
        let local = role == .host ? atHost - outputLatency - calibration : timeline.renderStart(clock: clock ?? RoomClock())
        let hostTime = AudioController.hostTime(uptime: local)
        let scheduled = session.audio.withRenderFront { front in lg_render_front_schedule(front, hostTime, tick, play ? 1 : 0) } ?? 0
        guard scheduled != 1 else {
            // The front starts the kernel at the exact frame; the session's flag follows.
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, local - Self.now())) { [weak self] in
                MainActor.assumeIsolated { self?.session.audio.playing = play }
            }
            return
        }
        // Until the render front schedules (group P), start on the main queue at the time (a few ms of jitter).
        let delay = max(0, local - Self.now())
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.role != .none else { return }
                if play { self.session.audio.seek(Int(tick)); self.session.audio.play() } else { self.session.audio.stop() }
            }
        }
    }

    /// Once a second while playing: where the kernel is against the timeline → tempo trim (±0.2 %) or a re-anchor.
    private func followTimeline() {
        guard transport.playing, role != .none else { return }
        var sample = LGTransportSample()
        guard session.audio.withKernel({ kernel in lg_transport_sample(kernel, &sample) }) == 1, sample.playing == 1 else { return }
        let local = Self.uptime(hostTime: sample.hostTime)
        let timeline = RoomTimeline(state: transport, outputLatency: outputLatency, calibration: calibration)
        let error = timeline.error(kernelTick: sample.tick, renderLocal: local, clock: clock ?? RoomClock())
        switch trim.update(error: error, dt: 1) {
        case .trim(let ratio): setTrim(ratio)
        case .reanchor:
            let hostNow = clock?.hostTime(atLocal: Self.now()) ?? Self.now()
            let bar = timeline.nextBar(afterHost: hostNow + RoomProtocol.stopLeadSeconds)
            schedule(transport, play: true, tick: bar.tick, atHost: bar.host)
        }
    }

    private func setTrim(_ ratio: Double) { _ = session.audio.withKernel { kernel in lg_tempo_trim(kernel, ratio) } }

    /// "Sound: host only" mutes guests through the render front; "Mute on my device" too.
    private func applyGain() {
        let mute = muteMe || (role == .guest && settings.soundHostOnly)
        _ = session.audio.withRenderFront { front in lg_render_front_gain(front, mute ? -120 : 0) }
    }

    static func uptime(hostTime: UInt64) -> Double {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(hostTime) * Double(info.numer) / Double(info.denom) / 1_000_000_000
    }

    // MARK: Presence

    /// Where this participant is working, from the session (sheet, section, track).
    private var focus: RoomFocus {
        let section = session.section
        let first = section.start / barTicks + 1, last = (section.start + section.length) / barTicks
        let editor: RoomFocus.Editor
        switch session.sheet {
        case .notes?: editor = .pianoRoll
        case .harmony?, .chordImport?: editor = .chords
        case nil: editor = session.audio.playing ? .listening : session.tab == 2 ? .mixer : .grid
        default: editor = .grid
        }
        return RoomFocus(editor: editor, track: session.noteTrackID, firstBar: first, lastBar: last, section: section.name)
    }

    private func updateFocus() {
        let current = focus
        guard current != lastFocus else { return }
        lastFocus = current
        host?.sendPresence(current)
        client?.setFocus(current)
        checkPresenceHint()
    }

    /// "Vera is editing bars 9–12" when you start on the bars someone else is editing (4 s, nothing is blocked).
    private func checkPresenceHint() {
        guard let mine = lastFocus, let myFirst = mine.firstBar, let myLast = mine.lastBar, mine.editor != .listening else { return }
        for (id, theirs) in presence where id != me?.id {
            guard theirs.editor != .listening, let first = theirs.firstBar, let last = theirs.lastBar, first <= myLast, myFirst <= last,
                  hintedFocus[id] != theirs, let name = participants.first(where: { $0.id == id })?.name else { continue }
            hintedFocus[id] = theirs
            presenceHint = RoomCopy.format("%@ is editing bars %@–%@", name, String(first), String(last))
            expire(.presenceHint, after: 4)
            return
        }
    }

    /// The caption under a participant in the panel (design §2.7).
    func activity(_ participant: RoomParticipant) -> String? {
        guard let focus = participant.id == me?.id ? lastFocus : presence[participant.id] else { return nil }
        let section = focus.section ?? ""
        switch focus.editor {
        case .chords, .grid: return RoomCopy.format("editing chords · %@", section)
        case .pianoRoll: return RoomCopy.format("in Piano Roll · %@", section)
        case .listening, .mixer: return RoomCopy.text("listening")
        }
    }

    // MARK: Time

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    private func stopTimerIfIdle() {
        guard role == .none, browser == nil else { return }
        timer?.invalidate(); timer = nil
    }

    private func tick() {
        ticks += 1
        host?.tick(); client?.tick(); bot?.tick()
        if let host, joinRequests.map(\.id) != host.requests.map(\.id) { joinRequests = host.requests }
        if ticks % 5 == 0, joined { updateFocus() }
        if ticks % 20 == 0 { followTimeline(); followConnection() }
        if role == .none, discovery == .searching, nearby.isEmpty, !longSearch, Self.now() - searchStarted > 20, onWiFi || isLoopback { longSearch = !isLoopback }
        joinFromLink()
        reconnectIfDue()
    }

    /// Once a second: the words about the connection. "Catching up…" is for one edit the host has left unanswered from one
    /// look to the next, not for edits that are answered at once while the guest keeps editing.
    private func followConnection() {
        let weak = (client?.clock.roundTrip).map { $0 > RoomProtocol.weakRoundTripSeconds } ?? false
        if weakConnection != weak { weakConnection = weak }
        let sent = client?.pending.first(where: \.sent)?.batch.batchID
        let behind = sent != nil && sent == oldestSent
        oldestSent = sent
        if catchingUp != behind { catchingUp = behind }
        let missing = client?.missingSounds ?? false
        if missingSounds != missing { missingSounds = missing }
        let diagnostics = bot?.transportDiagnostics
        if botDiagnostics != diagnostics { botDiagnostics = diagnostics }
    }

    /// A QR join waits until the browser finds the room with that id.
    private func joinFromLink() {
        guard let link = pendingLink, joinedRoom == nil, let room = nearby.first(where: { $0.advert.roomID == link.roomID }) else { return }
        joinedRoom = room
        joiningHost = room.advert.hostName
        pendingLink = nil
        connect()
    }

    /// Offline: try again every 3 s for 10 minutes, then the room is closed for us (our copy stays).
    private func reconnectIfDue() {
        guard let since = offlineSince, role == .guest else { return }
        let now = Self.now()
        if now - since > RoomProtocol.rejoinWindowSeconds {
            closedMessage = RoomCopy.format("The room is closed. Your copy “%@” is saved with all your changes.", session.project.name)
            endRoom(keepMessage: true)
            return
        }
        guard now >= nextReconnect else { return }
        nextReconnect = now + 3
        if !isLoopback, let id = joinedRoom?.advert.roomID, let fresh = nearby.first(where: { $0.advert.roomID == id }) { joinedRoom = fresh }
        connect()
    }

    @ObservationIgnored private var observing = false
    private func observeLifecycle() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.host?.setAway(true) }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.host?.setAway(false)
                if let self, self.offline { self.nextReconnect = 0 }
            }
        }
    }
}

/// The room's sound files by sha256: the open song's samples and recordings (host), received files staged in Caches
/// (guest) and installed into the guest's copy before it opens.
final class RoomFileAssets: RoomAssetStore {
    private let root: URL
    private let staging: URL
    /// The song whose files the host serves.
    var song: Project?

    init(store: ProjectStore) {
        root = store.root
        staging = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Room", isDirectory: true)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    }

    private func package(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString).appendingPathExtension("grilla") }
    private func staged(_ sha: String) -> URL { staging.appendingPathComponent(sha) }
    private func partial(_ sha: String) -> URL { staging.appendingPathComponent(sha + ".part") }

    /// Where the open song keeps the file with this hash.
    private func source(_ sha: String) -> URL? {
        guard let song else { return nil }
        if let sample = song.referencedSamples.first(where: { $0.sha256 == sha }) { return package(song.id).appendingPathComponent(sample.relativePath) }
        if let record = (song.audioAssets ?? []).first(where: { $0.sha256 == sha }) { return package(song.id).appendingPathComponent(record.relativePath) }
        return nil
    }

    func has(_ sha256: String) -> Bool {
        if FileManager.default.fileExists(atPath: staged(sha256).path) { return true }
        return source(sha256).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    func read(_ sha256: String, offset: Int, count: Int) -> Data? {
        guard let url = source(sha256) ?? (FileManager.default.fileExists(atPath: staged(sha256).path) ? staged(sha256) : nil),
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil else { return nil }
        return try? handle.read(upToCount: count)
    }

    func write(_ sha256: String, offset: Int, bytes: Data) -> Bool {
        let url = partial(sha256)
        if offset == 0 { try? FileManager.default.removeItem(at: url); FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end == UInt64(offset) else { return false }
        return (try? handle.write(contentsOf: bytes)) != nil
    }

    func finish(_ sha256: String) -> Bool {
        let url = partial(sha256)
        guard RoomCryptoKit.sha256(of: url) == sha256 else { try? FileManager.default.removeItem(at: url); return false }
        try? FileManager.default.removeItem(at: staged(sha256))
        return (try? FileManager.default.moveItem(at: url, to: staged(sha256))) != nil
    }

    /// Copies the received files into the guest's copy (samples and recordings at their paths in its package).
    func install(for project: Project) {
        let folder = package(project.id)
        var files: [(String, String)] = project.referencedSamples.map { ($0.sha256, $0.relativePath) }
        files += (project.audioAssets ?? []).map { ($0.sha256, $0.relativePath) }
        for (sha, path) in files where FileManager.default.fileExists(atPath: staged(sha).path) {
            let target = folder.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: target.path) { try? FileManager.default.copyItem(at: staged(sha), to: target) }
        }
    }
}

extension Session {
    /// A room link (`lagrilla://room#<roomID>.<fingerprint>.<token>`, the host's QR code) from `LaGrillaApp.onOpenURL`:
    /// it waits in `pendingRoomLink` and the room screen joins with it.
    func openRoomLink(_ url: URL) async {
        pendingRoomLink = url
        sheet = .room
    }

    /// 61 · J: the room controller of this session.
    var room: RoomController { RoomController.shared(for: self) }
}
