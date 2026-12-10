import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins
import MusicDomain

/// 61 · The room panel (BUILD61_DESIGN §2.14; group J owns this file): status, participants, invite by QR, the host's
/// settings (where the song plays, "Only I control the transport", "Let new people in", the stems row), the guest's
/// "Mute on my device", "Undo undoes only your own changes", leave or close, privacy. `Session.Sheet.roomPanel`, glass
/// on a partial detent; a side panel on iPad. No lime action here.
struct RoomPanel: View {
    let session: Session
    @State private var confirmLeave = false
    @State private var confirmClose = false
    @State private var showQR = false

    var body: some View {
        let room = session.room
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    Text(verbatim: RoomCopy.format("%@ of %@ · %@", String(room.participants.count), String(RoomProtocol.maximumParticipants), room.status))
                        .font(.subheadline.weight(.semibold)).accessibilityIdentifier("room.status")
                    SmallHeading(verbatim: RoomCopy.text("Participants"))
                    ForEach(Array(room.participants.enumerated()), id: \.element.id) { index, participant in
                        ParticipantRow(session: session, participant: participant, index: index)
                    }
                    if room.isHost {
                        invite(room)
                        hostSettings(room)
                    } else if room.inRoom {
                        guestSettings(room)
                    }
                    Text(verbatim: RoomCopy.text("Undo undoes only your own changes.")).font(.footnote).foregroundStyle(Color.muted)
                    ending(room)
                    RoomPrivacyFooter()
                    if room.isLoopback, let diagnostics = room.botDiagnostics {
                        Text(verbatim: diagnostics).font(.caption2).foregroundStyle(Color.muted).accessibilityIdentifier("room.bot-diagnostics")
                    }
                }
                .padding(StudioMetrics.standard)
            }
            .navigationTitle(room.inRoom ? room.roomTitle : RoomCopy.text("Room panel"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(RoomCopy.text("Done")) { session.sheet = nil }.accessibilityIdentifier("room-panel.done")
                }
            }
        }
        .alert(admitTitle(room), isPresented: admitShown(room)) {
            if let request = room.joinRequests.first {
                Button(RoomCopy.text("Let in")) { room.admit(request.id) }.accessibilityIdentifier("room.admit")
                Button(RoomCopy.text("Decline"), role: .cancel) { room.decline(request.id) }.accessibilityIdentifier("room.decline")
            }
        }
    }

    // MARK: Invite

    @ViewBuilder private func invite(_ room: RoomController) -> some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Button { showQR.toggle(); if showQR { room.refreshLink() } } label: {
                Label(RoomCopy.text("Show QR code"), systemImage: "qrcode").frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget, alignment: .leading)
            }
            .buttonStyle(StudioQuietButtonStyle())
            .accessibilityIdentifier("room.qr")
            if showQR, let link = room.link, let image = RoomQRCode.image(link.url.absoluteString) {
                VStack(spacing: StudioMetrics.tight) {
                    Image(uiImage: image).interpolation(.none).resizable().frame(width: 220, height: 220)
                        .padding(16).background(Color.white, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                        .accessibilityLabel(Text(verbatim: RoomCopy.text("Show QR code")))
                        .accessibilityIdentifier("room.qr.code")
                    Text(verbatim: RoomCopy.text("Point an iPhone camera at it; La Grilla opens")).font(.caption).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }
            Text(verbatim: RoomCopy.text("or let them open Room nearby on their iPhone")).font(.caption).foregroundStyle(Color.muted)
        }
    }

    // MARK: Settings

    @ViewBuilder private func hostSettings(_ room: RoomController) -> some View {
        SmallHeading(verbatim: RoomCopy.text("Where the song plays"))
        StudioSegments(title: RoomCopy.key("Where the song plays"),
                       selection: Binding(get: { room.settings.soundHostOnly }, set: { value in room.setSoundHostOnly(value) }),
                       options: [(false, RoomCopy.key("Everywhere")), (true, RoomCopy.key("Host only"))], identifier: "room.sound", surface: .onGlass)
        Text(verbatim: room.settings.soundHostOnly ? RoomCopy.text("Host only: handy when the host is on a speaker.") : RoomCopy.text("Everywhere: each device plays the song."))
            .font(.caption).foregroundStyle(Color.muted)
        Toggle(isOn: Binding(get: { room.settings.hostOnlyTransport }, set: { value in room.setHostOnlyTransport(value) })) {
            Text(verbatim: RoomCopy.text("Only I control the transport"))
        }
        .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("room.transport-host-only")
        Toggle(isOn: Binding(get: { room.settings.open }, set: { value in room.setOpen(value) })) {
            Text(verbatim: RoomCopy.text("Let new people in"))
        }
        .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("room.lock")
        if let bytes = room.stemsBytes, !room.settings.stemsOffered {
            HStack(alignment: .firstTextBaseline, spacing: StudioMetrics.tight) {
                Text(verbatim: RoomCopy.format("Stems stay on the host. Send them to guests · %@? Share only if you have the rights.", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button(RoomCopy.text("Send")) { room.offerStems() }.buttonStyle(StudioQuietButtonStyle()).frame(minHeight: StudioMetrics.hitTarget)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("room.stems-offer")
        }
    }

    @ViewBuilder private func guestSettings(_ room: RoomController) -> some View {
        Toggle(isOn: Binding(get: { room.muteMe }, set: { value in room.setMuteMe(value) })) {
            Text(verbatim: RoomCopy.text("Mute on my device"))
        }
        .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("room.mute-me")
        if room.settings.hostOnlyTransport {
            Text(verbatim: RoomCopy.format("%@ controls the transport", room.hostDisplayName)).font(.caption).foregroundStyle(Color.muted)
        }
        if room.missingSounds {
            CapsuleLabel(text: RoomCopy.text("audio on host's device"))
        }
    }

    // MARK: Leave or close

    @ViewBuilder private func ending(_ room: RoomController) -> some View {
        if room.isHost {
            Button(role: .destructive) { confirmClose = true } label: { Text(verbatim: RoomCopy.text("Close the room")).frame(minHeight: StudioMetrics.hitTarget) }
                .buttonStyle(StudioQuietButtonStyle())
                .accessibilityIdentifier("room.close")
                .confirmationDialog(RoomCopy.text("Close the room for everyone? Everyone keeps a copy."), isPresented: $confirmClose, titleVisibility: .visible) {
                    Button(RoomCopy.text("Close"), role: .destructive) { room.closeRoom(); session.sheet = nil }.accessibilityIdentifier("room.close.confirm")
                }
        } else if room.inRoom {
            Button(role: .destructive) { confirmLeave = true } label: { Text(verbatim: RoomCopy.text("Leave the room")).frame(minHeight: StudioMetrics.hitTarget) }
                .buttonStyle(StudioQuietButtonStyle())
                .accessibilityIdentifier("room.leave")
                .confirmationDialog(RoomCopy.format("Leave? You keep a copy, “%@”. You can come back while the room is open.", session.project.name), isPresented: $confirmLeave, titleVisibility: .visible) {
                    Button(RoomCopy.text("Leave"), role: .destructive) { room.leave(); session.sheet = nil }.accessibilityIdentifier("room.leave.confirm")
                    // 66 · G: leave and stop seeing this host's rooms (Settings › Shared songs and rooms to undo).
                    Button(SafetyCopy.format("Leave and block %@", SharedContentFilter.clean(room.hostDisplayName)), role: .destructive) { room.leaveAndBlockHost(); session.sheet = nil }
                        .accessibilityIdentifier("room.leave.block")
                }
        }
    }

    // The host's "Boris wants to join · code 4719" while the panel is up.
    private func admitShown(_ room: RoomController) -> Binding<Bool> {
        Binding(get: { session.sheet == .roomPanel && room.isHost && !room.joinRequests.isEmpty }, set: { _ in })
    }
    private func admitTitle(_ room: RoomController) -> Text {
        guard let request = room.joinRequests.first else { return Text(verbatim: "") }
        return Text(verbatim: RoomCopy.format("%@ wants to join · code %@", SharedContentFilter.clean(request.name), request.code))
    }
}

/// One participant (design §2.14): badge, name with "host" or "you", what they are doing; the host's "…" menu.
private struct ParticipantRow: View {
    let session: Session
    let participant: RoomParticipant
    let index: Int
    /// 66 · G: Report (anyone but you) and Block (the host), Guideline 1.2.
    @State private var report: ReportTarget?

    var body: some View {
        let room = session.room
        HStack(spacing: StudioMetrics.compact) {
            ParticipantBadge(participant: participant, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: SharedContentFilter.clean(participant.name)).font(.body.weight(.semibold)).lineLimit(1)
                    if participant.isHost { CapsuleLabel(text: RoomCopy.text("host")) }
                    if participant.id == room.me?.id { CapsuleLabel(text: RoomCopy.text("you")) }
                }
                if let activity = room.activity(participant) { Text(verbatim: activity).font(.caption).foregroundStyle(Color.muted).lineLimit(1) }
                if !participant.online { Text(verbatim: RoomCopy.text("offline · retrying")).font(.caption).foregroundStyle(Color.muted) }
            }
            Spacer(minLength: 0)
            if participant.id != room.me?.id {
                Menu {
                    Button { report = ReportTarget(subject: .roomParticipant(name: participant.name), person: participant.name, block: blockAction(room)) } label: {
                        Label(SafetyCopy.text("Report…"), systemImage: "flag")
                    }
                    .accessibilityIdentifier("room.participant.\(index).report")
                    if room.isHost, !participant.isHost {
                        Button { room.block(participant) } label: {
                            Label(SafetyCopy.format("Block %@", SharedContentFilter.clean(participant.name)), systemImage: "hand.raised")
                        }
                        .accessibilityIdentifier("room.participant.\(index).block")
                        Button(RoomCopy.text("Remove from the room"), role: .destructive) { room.remove(participant) }
                            .accessibilityIdentifier("room.participant.\(index).remove")
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: StudioMetrics.hitTarget, height: StudioMetrics.hitTarget)
                }
                .accessibilityLabel(Text(verbatim: SafetyCopy.format("Options for %@", SharedContentFilter.clean(participant.name))))
                .accessibilityIdentifier("room.participant.\(index).menu")
            }
        }
        .frame(minHeight: 56)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("room.participant.\(index)")
        .sheet(item: $report) { target in ContentReportSheet(session: session, target: target) }
    }

    /// "Also block" from a report: the host removes the guest; a guest leaves the host's room; another guest's name is
    /// only added to the list (their rooms and remix links), as you are not the one who can remove them.
    private func blockAction(_ room: RoomController) -> (() -> Void)? {
        if room.isHost, !participant.isHost { return { room.block(participant) } }
        if !room.isHost, participant.isHost { return { room.leaveAndBlockHost() } }
        return nil
    }
}

/// The host's QR code, drawn by CoreImage (functional graphics, design §2.4).
enum RoomQRCode {
    static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
