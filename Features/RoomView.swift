import SwiftUI
import UIKit
import MusicDomain

/// 61 · The room nearby (BUILD61_DESIGN §2.2–§2.4; group J owns this file): the intro before the local network prompt,
/// "No local network access", create or join, the code and admission, getting the song. `Session.Sheet.room`, `.large`,
/// `.content`. Nothing browses until "Continue" on the intro, so the system prompt never comes unexplained.
struct RoomView: View {
    let session: Session
    @State private var joinTarget: NearbyRoom?
    @State private var askingName = false
    @State private var nameDraft = ""

    var body: some View {
        let room = session.room
        NavigationStack {
            content(room)
                .navigationTitle(RoomCopy.text("Room nearby"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if !room.introSeen, !room.inRoom {
                            Button(RoomCopy.text("Not now")) { session.sheet = nil }.accessibilityIdentifier("room.intro.later")
                        } else {
                            SheetCloseButton(id: "room.close") { session.sheet = nil }
                        }
                    }
                }
        }
        .onAppear { appeared(room) }
        .onDisappear { room.stopBrowsing() }
        .alert(RoomCopy.text("What name should the room show?"), isPresented: $askingName) {
            // A name is not a word to correct. On a slow machine the closing alert also stood waiting for the keyboard's queue.
            TextField(RoomCopy.text("Musician"), text: $nameDraft).autocorrectionDisabled().accessibilityIdentifier("room.name.field")
            Button(RoomCopy.text("Continue")) { saveName(room) }.accessibilityIdentifier("room.name")
        }
        .confirmationDialog(joinTitle, isPresented: joinShown, titleVisibility: .visible) {
            Button(RoomCopy.text("Join")) { if let target = joinTarget { room.join(target) }; joinTarget = nil }.accessibilityIdentifier("room.join.confirm")
            Button(RoomCopy.text("Cancel"), role: .cancel) { joinTarget = nil }
        }
        .alert(mismatchTitle(room), isPresented: mismatchShown(room)) {
            Button(RoomCopy.text("Got it")) { room.dismissVersionMismatch() }.accessibilityIdentifier("room.version-mismatch")
        }
        .alert(admitTitle(room), isPresented: admitShown(room)) {
            if let request = room.joinRequests.first {
                Button(RoomCopy.text("Let in")) { room.admit(request.id) }.accessibilityIdentifier("room.admit")
                Button(RoomCopy.text("Decline"), role: .cancel) { room.decline(request.id) }.accessibilityIdentifier("room.decline")
            }
        }
    }

    @ViewBuilder private func content(_ room: RoomController) -> some View {
        if !room.introSeen, !room.inRoom {
            RoomIntro(session: session, askName: { askName(room) })
        } else if room.discovery == .denied, !room.inRoom {
            RoomDenied(session: session)
        } else if room.role == .guest, room.guestPhase != .joined {
            RoomJoining(session: session)
        } else {
            RoomHome(session: session, joinTarget: $joinTarget)
        }
    }

    private func appeared(_ room: RoomController) {
        if room.introSeen, !room.inRoom { room.startBrowsing() }
        if room.introSeen, !room.hasName { askName(room) }
        if let url = session.pendingRoomLink, let link = RoomLink(url: url) {
            session.pendingRoomLink = nil
            room.introSeen = true
            room.join(link: link)
        }
    }

    private func askName(_ room: RoomController) { nameDraft = room.hasName ? room.displayName : ""; askingName = true }

    private func saveName(_ room: RoomController) {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        room.displayName = String((trimmed.isEmpty ? RoomCopy.text("Musician") : trimmed).prefix(40))
    }

    private var joinShown: Binding<Bool> { Binding(get: { joinTarget != nil }, set: { shown in if !shown { joinTarget = nil } }) }

    private var joinTitle: Text {
        guard let target = joinTarget else { return Text(verbatim: "") }
        let advert = target.advert
        let size = advert.bytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
            ?? RoomCopy.format("%@ · %@ of %@", advert.song, String(advert.taken), String(advert.seats))
        return Text(verbatim: RoomCopy.format("Join %@'s room? “%@” · %@", advert.hostName, advert.song, size))
    }

    private func mismatchShown(_ room: RoomController) -> Binding<Bool> {
        Binding(get: { room.versionMismatch != nil }, set: { shown in if !shown { room.dismissVersionMismatch() } })
    }
    private func mismatchTitle(_ room: RoomController) -> Text {
        Text(verbatim: RoomCopy.format("%@ has a different La Grilla version. Update to the same build.", room.versionMismatch ?? ""))
    }

    // The host's "Boris wants to join · code 4719" while this sheet is up.
    private func admitShown(_ room: RoomController) -> Binding<Bool> {
        Binding(get: { session.sheet == .room && room.isHost && !room.joinRequests.isEmpty }, set: { _ in })
    }
    private func admitTitle(_ room: RoomController) -> Text {
        guard let request = room.joinRequests.first else { return Text(verbatim: "") }
        return Text(verbatim: RoomCopy.format("%@ wants to join · code %@", request.name, request.code))
    }
}

/// The first time (design §2.2): what the room is, and why iOS will ask about the local network.
private struct RoomIntro: View {
    let session: Session
    let askName: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                ArtPlate(asset: "room-hero", height: 120)
                Text(verbatim: RoomCopy.text("Write together, side by side")).font(StudioTypography.title)
                row("person.2", RoomCopy.text("Up to four iPhones and iPads in one room edit one song: chords, beat, melody, lyrics."))
                row("play.circle", RoomCopy.text("Shared Play and tempo: everyone hears the same bar."))
                row("lock.shield", RoomCopy.text("No internet, no accounts: devices talk directly, encrypted."))
                VStack(alignment: .leading, spacing: StudioMetrics.tight) {
                    ArtPlate(asset: "room-local-network", height: 96)
                    SmallHeading(verbatim: RoomCopy.text("First, iOS will ask about the local network"))
                    Text(verbatim: RoomCopy.text("That's how La Grilla finds devices near you on your Wi-Fi or directly. Tap Allow in the iOS prompt. Nothing goes to the internet."))
                        .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(StudioMetrics.standard)
                .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("room.permission-explain")
                RoomPrivacyFooter()
            }
            .padding(StudioMetrics.standard)
        }
        .accessibilityIdentifier("room.intro")
        .safeAreaBar(edge: .bottom) {
            Button { session.room.continueIntro(); askName() } label: {
                Text(verbatim: RoomCopy.text("Continue")).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight).foregroundStyle(Color.ink)
            }
            .luzFloatingAction(prominent: true)
            .padding(.horizontal, StudioMetrics.standard).padding(.vertical, StudioMetrics.tight)
            .accessibilityIdentifier("room.intro.continue")
        }
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: StudioMetrics.compact) {
            Image(systemName: symbol).foregroundStyle(Color.mint).frame(width: 28).accessibilityHidden(true)
            Text(verbatim: text).font(.body).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Local Network refused (design §2.2): iOS has no status API, the sign is the browser's policy-denied error.
private struct RoomDenied: View {
    let session: Session

    var body: some View {
        ScrollView {
            VStack(spacing: StudioMetrics.compact) {
                ArtPlate(asset: "room-local-network", height: 120)
                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(Color.mint).accessibilityHidden(true)
                Text(verbatim: RoomCopy.text("No local network access")).font(StudioTypography.title).multilineTextAlignment(.center)
                Text(verbatim: RoomCopy.text("Turn it on: Settings › Privacy & Security › Local Network › La Grilla."))
                    .font(.callout).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                Button(RoomCopy.text("Open Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(StudioActionStyle()).frame(maxWidth: 280).accessibilityIdentifier("room.denied.settings")
                Button(RoomCopy.text("Check again")) { session.room.retryPermission() }
                    .buttonStyle(StudioActionStyle(prominent: false)).frame(maxWidth: 280).accessibilityIdentifier("room.denied.retry")
            }
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.surface, style: .continuous))
            .padding(StudioMetrics.standard)
        }
        .accessibilityIdentifier("room.denied")
    }
}

/// A guest on its way in: waiting for the host with the code on both screens, then getting the song.
private struct RoomJoining: View {
    let session: Session

    var body: some View {
        let room = session.room
        VStack(spacing: StudioMetrics.section) {
            Spacer(minLength: 0)
            if let progress = room.receiving {
                VStack(spacing: StudioMetrics.compact) {
                    ProgressView(value: Double(progress.received), total: Double(max(1, progress.total)))
                    Text(verbatim: RoomCopy.format("Getting the song · %@ of %@", bytes(progress.received), bytes(progress.total)))
                        .font(.callout).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("room.receiving")
            } else {
                VStack(spacing: StudioMetrics.compact) {
                    Text(verbatim: RoomCopy.format("Waiting for %@ to let you in", room.joiningHost)).font(.headline).multilineTextAlignment(.center)
                    if let code = room.code {
                        Text(verbatim: code.map(String.init).joined(separator: " "))
                            .font(.system(.largeTitle, design: .monospaced, weight: .semibold))
                            .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
                            .accessibilityIdentifier("room.code")
                        Text(verbatim: RoomCopy.format("%@ sees the same code", room.joiningHost)).font(.callout).foregroundStyle(Color.muted)
                    } else {
                        ProgressView()
                    }
                    if room.unreachable {
                        LuzNotice(kind: .caution, symbol: "wifi.exclamationmark", text: RoomCopy.key("Can't reach this room. Public Wi-Fi in cafés and hotels often keeps devices apart. Disconnect both devices from this Wi-Fi (keep Wi-Fi and Bluetooth on) to connect directly, or join one iPhone's Personal Hotspot."))
                            .accessibilityIdentifier("room.isolated")
                    }
                    Button(RoomCopy.text("Cancel")) { room.cancelJoin() }
                        .buttonStyle(StudioActionStyle(prominent: false)).frame(maxWidth: 280).accessibilityIdentifier("room.waiting.cancel")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("room.waiting")
            }
            Spacer(minLength: 0)
        }
        .padding(StudioMetrics.standard)
    }

    private func bytes(_ count: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file) }
}

/// Create a room with the open song, or join one nearby (design §2.3).
private struct RoomHome: View {
    let session: Session
    @Binding var joinTarget: NearbyRoom?

    var body: some View {
        let room = session.room
        ScrollView {
            VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                if let message = room.closedMessage {
                    LuzNotice(kind: .info, text: LocalizedStringKey(message), actions: [(title: RoomCopy.key("Got it"), run: { room.dismissClosedMessage() })])
                        .accessibilityIdentifier("room.ended")
                }
                createCard(room)
                nearbySection(room)
                HStack(alignment: .firstTextBaseline, spacing: StudioMetrics.tight) {
                    Image(systemName: "qrcode").foregroundStyle(Color.muted).accessibilityHidden(true)
                    Text(verbatim: RoomCopy.text("Or point your iPhone camera at the QR code on the host's screen.")).font(.caption).foregroundStyle(Color.muted)
                }
                RoomPrivacyFooter()
            }
            .padding(StudioMetrics.standard)
        }
    }

    private func createCard(_ room: RoomController) -> some View {
        VStack(alignment: .leading, spacing: StudioMetrics.compact) {
            Menu {
                ForEach(session.entries.compactMap { entry in entry.summary.map { summary in (entry.id, summary.name) } }, id: \.0) { item in
                    Button(item.1) { Task { await session.openStored(item.0) } }
                }
            } label: {
                Text(verbatim: RoomCopy.format("Song: “%@” ›", session.project.name)).font(.headline).foregroundStyle(Color.studioText)
                    .frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget, alignment: .leading)
            }
            .accessibilityIdentifier("room.song")
            Text(verbatim: RoomCopy.format("%@ with sounds · guests get a copy", ByteCountFormatter.string(fromByteCount: Int64(room.songBytes), countStyle: .file)))
                .font(.caption).foregroundStyle(Color.muted)
            Button { room.openRoom() } label: { Text(verbatim: RoomCopy.text("Open a room")).frame(maxWidth: .infinity) }
                .buttonStyle(StudioActionStyle())
                .disabled(room.inRoom)
                .accessibilityIdentifier("room.host")
        }
        .padding(StudioMetrics.standard)
        .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("room.create-card")
    }

    @ViewBuilder private func nearbySection(_ room: RoomController) -> some View {
        HStack(spacing: StudioMetrics.tight) {
            SmallHeading(verbatim: RoomCopy.text("Nearby"))
            if room.discovery == .searching { ProgressView().controlSize(.small) }
        }
        .accessibilityIdentifier("room.nearby")
        if room.discovery == .failed {
            LuzNotice(kind: .caution, symbol: "antenna.radiowaves.left.and.right.slash", text: RoomCopy.key("Turn on Wi-Fi and Bluetooth so devices can find each other."))
                .accessibilityIdentifier("room.radios-off")
        }
        if room.unreachable, !room.inRoom {
            LuzNotice(kind: .caution, symbol: "wifi.exclamationmark", text: RoomCopy.key("Can't reach this room. Public Wi-Fi in cafés and hotels often keeps devices apart. Disconnect both devices from this Wi-Fi (keep Wi-Fi and Bluetooth on) to connect directly, or join one iPhone's Personal Hotspot."),
                      actions: [(title: RoomCopy.key("Check again"), run: { room.startBrowsing() })])
                .accessibilityIdentifier("room.isolated")
        }
        // 66 · G: rooms whose host you blocked don't show.
        if room.visibleNearby.isEmpty {
            VStack(spacing: StudioMetrics.tight) {
                LuzEmptyState(symbol: "dot.radiowaves.left.and.right", title: RoomCopy.key("No one nearby yet"),
                              detail: RoomCopy.key("Ask a friend to open Room nearby on their iPhone. Wi-Fi and Bluetooth must be on; a router isn't needed."), art: "empty-room")
                if room.longSearch {
                    Text(verbatim: RoomCopy.text("Still no one? Public Wi-Fi in cafés and hotels often hides devices from each other. Disconnect both devices from this Wi-Fi (keep Wi-Fi and Bluetooth on), or join one iPhone's Personal Hotspot."))
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("room.isolated-hint")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("room.nearby.empty")
        } else {
            ForEach(room.visibleNearby) { nearby in NearbyRow(room: nearby, join: { joinTarget = nearby }) }
        }
    }
}

/// One room nearby: the host's badge, "Anya's room", the song and seats, "Join".
private struct NearbyRow: View {
    let room: NearbyRoom
    let join: () -> Void

    var body: some View {
        let advert = room.advert
        HStack(spacing: StudioMetrics.compact) {
            ParticipantBadge(participant: RoomParticipant(id: advert.roomID, name: advert.hostName, slot: 0, isHost: true), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: RoomCopy.format("%@'s room", SharedContentFilter.clean(advert.hostName))).font(.headline).lineLimit(1)
                Text(verbatim: caption).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(RoomCopy.text("Join"), action: join)
                .buttonStyle(StudioQuietButtonStyle())
                .frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
                .disabled(advert.isFull || !advert.open)
                .accessibilityIdentifier("room.join.\(advert.roomID.uuidString)")
        }
        .frame(minHeight: 64)
        .padding(.horizontal, StudioMetrics.compact)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("room.nearby.\(advert.roomID.uuidString)")
    }

    private var caption: String {
        let advert = room.advert
        if advert.isFull { return RoomCopy.format("%@ of %@ · full", String(advert.taken), String(advert.seats)) }
        if !advert.open { return RoomCopy.text("closed to new people") }
        return RoomCopy.format("%@ · %@ of %@", advert.song, String(advert.taken), String(advert.seats))
    }
}

/// Always at the bottom of the room screens (design §2.13).
struct RoomPrivacyFooter: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: StudioMetrics.tight) {
            Image(systemName: "lock.shield").foregroundStyle(Color.muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: RoomCopy.text("Only this room: devices connect directly, with no internet or accounts. Only participants get the notes, edits and sounds. The connection is encrypted with a key from the code."))
                Text(verbatim: RoomCopy.text("In a room, Claude runs from the device of whoever asked and gets only notes and chords."))
            }
            .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("room.privacy")
    }
}
