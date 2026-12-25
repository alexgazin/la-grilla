import SwiftUI
import MusicDomain

/// 61 · The room strip under the studio header (BUILD61_DESIGN §2.5; group J owns this file): participant badges,
/// the room's name and status, one button that opens the room panel. Its own glass capsule beside the top bar's
/// container (84: outside it, because it comes and goes), never interactive glass; solid over Jam. Empty without a room, so the top bar is exactly as before.
struct RoomStrip: View {
    let session: Session
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let room = session.room
        if room.inRoom, room.joined {
            Button { session.sheet = .roomPanel } label: { content(room) }
                .buttonStyle(.plain)
                .frame(minHeight: StudioMetrics.hitTarget)
                .modifier(RoomStripSurface(solid: session.tab == 1))
                .padding(.horizontal, StudioMetrics.standard)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: RoomCopy.format("%@'s room, %@ participants, %@. Open the room panel", room.hostDisplayName, String(room.participants.count), room.status)))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("room.strip")
                .alert(admitTitle(room), isPresented: admitShown(room)) { admitButtons(room) }
        }
    }

    /// Landscape iPhone and the largest type sizes: only the badges and the status symbol.
    private var compact: Bool { verticalSize == .compact || typeSize.isAccessibilitySize }

    /// 66: secondary words and glyphs are hierarchical on the strip's glass (Clear and Tinted), not fixed muted ink.
    private func content(_ room: RoomController) -> some View {
        HStack(spacing: StudioMetrics.tight) {
            ParticipantStack(participants: room.participants)
            if compact {
                Image(systemName: symbol(room)).font(.footnote).foregroundStyle(.secondary)
                if typeSize.isAccessibilitySize { Text(verbatim: String(room.participants.count)).font(.footnote.weight(.semibold)) }
            } else {
                Text(verbatim: room.roomTitle).font(.subheadline.weight(.semibold)).lineLimit(1).layoutPriority(0)
                Text(verbatim: room.status)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                    .contentTransition(.interpolate)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, StudioMetrics.compact)
        .padding(.vertical, 6)
        .contentShape(Capsule())
    }

    private func symbol(_ room: RoomController) -> String {
        if room.offline { return "wifi.exclamationmark" }
        if room.flash != nil { return "play.fill" }
        return room.status == RoomCopy.text("weak connection") ? "wifi" : "checkmark.circle"
    }

    // The host's "Boris wants to join · code 4719" while no sheet covers the studio.
    private func admitShown(_ room: RoomController) -> Binding<Bool> {
        Binding(get: { session.sheet == nil && room.isHost && !room.joinRequests.isEmpty }, set: { _ in })
    }
    private func admitTitle(_ room: RoomController) -> Text {
        guard let request = room.joinRequests.first else { return Text(verbatim: "") }
        return Text(verbatim: RoomCopy.format("%@ wants to join · code %@", request.name, request.code))
    }
    @ViewBuilder private func admitButtons(_ room: RoomController) -> some View {
        if let request = room.joinRequests.first {
            Button(RoomCopy.text("Let in")) { room.admit(request.id) }.accessibilityIdentifier("room.admit")
            Button(RoomCopy.text("Decline"), role: .cancel) { room.decline(request.id) }.accessibilityIdentifier("room.decline")
        }
    }
}

/// The strip's own glass capsule (not interactive: it holds a button); solid in Jam.
private struct RoomStripSurface: ViewModifier {
    let solid: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if solid { content.background(Color.panel, in: Capsule()) } else { content.luzGlass() }
    }
}

/// 61 · The room's banners in the studio (design §2.10, §2.11, §2.15): offline and retrying, the host away, the room
/// closed while you were away, soft conflicts with "Bring mine back", an edit kept in Versions, the merge report. Empty without a room. At most two at once (design risk 11).
struct RoomNotices: View {
    let session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let room = session.room
        VStack(spacing: 6) {
            if room.offline {
                notice(.caution, symbol: "wifi.exclamationmark", RoomCopy.text("Lost the room. Keep editing; your changes go back to the room on their own."), id: "room.offline")
            } else if room.inRoom, room.settings.hostAway, !room.isHost {
                notice(.caution, symbol: "moon.zzz", RoomCopy.format("%@ left La Grilla; the room is waiting", room.hostDisplayName), id: "room.host-away")
            }
            if let message = room.closedMessage, !room.inRoom {
                notice(.info, symbol: "door.left.hand.open", message, id: "room.closed-away", actions: [(RoomCopy.text("Got it"), { room.dismissClosedMessage() })])
            }
            if let conflict = room.conflict {
                notice(.info, symbol: "arrow.triangle.2.circlepath", conflictText(conflict), id: "room.conflict",
                       actions: conflict.mine == nil ? [] : [(bringBackTitle(conflict), { room.bringBack() })])
            } else if let name = room.deletedBy {
                notice(.info, symbol: "trash", RoomCopy.format("%@ deleted this clip. Your edits in it are saved in Versions.", name), id: "room.conflict.deleted",
                       actions: [(RoomCopy.text("Show"), { session.sheet = .versions })])
            } else if room.lostEdit {
                notice(.info, symbol: "clock.arrow.circlepath", RoomCopy.text("The room couldn't take your last edit. Your version is in Versions."), id: "room.lost-edit",
                       actions: [(RoomCopy.text("Show"), { session.sheet = .versions })])
            } else if let refusal = room.undoRefusal {
                notice(.info, symbol: "arrow.uturn.backward", refusal, id: "room.undo-refused")
            }
        }
        .padding(.horizontal, 8)
        .animation(reduceMotion ? nil : Luz.Motion.morph, value: room.offline)
        .sheet(isPresented: mergeShown(room)) { RoomMergeReportSheet(session: session) }
    }

    private func mergeShown(_ room: RoomController) -> Binding<Bool> {
        Binding(get: { room.mergeReport != nil && session.sheet == nil }, set: { shown in if !shown { room.dismissMergeReport() } })
    }

    private func notice(_ kind: LuzNotice.Kind, symbol: String, _ text: String, id: String, actions: [(String, () -> Void)] = []) -> some View {
        LuzNotice(kind: kind, symbol: symbol, text: LocalizedStringKey(text), actions: actions.map { item in (title: LocalizedStringKey(item.0), run: item.1) })
            .accessibilityIdentifier(id)
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
    }

    /// "Vera changed this chord a moment earlier — now Am7." for a chord; a shorter line for anything else.
    private func conflictText(_ conflict: RoomConflict) -> String {
        if let now = Self.chord(conflict.now) { return RoomCopy.format("%@ changed this chord a moment earlier — now %@.", conflict.by.name, now) }
        return RoomCopy.format("%@ changed this a moment earlier.", conflict.by.name)
    }

    private func bringBackTitle(_ conflict: RoomConflict) -> String {
        if let mine = Self.chord(conflict.mine) { return RoomCopy.format("Bring mine back · %@", mine) }
        return RoomCopy.text("Bring mine back")
    }

    /// A chord event's name from its JSON (`Am7`).
    static func chord(_ value: JSONValue?) -> String? {
        guard case .object(let object)? = value, let chord = object["chord"], let data = try? chord.data(),
              let decoded = try? JSONDecoder().decode(Chord.self, from: data) else { return nil }
        return decoded.symbol
    }
}

/// 85 · What another person has just done, for three or four seconds: a new tempo, the bars they work on. It hangs under the header like a
/// toast and gives way to one. It stood above the header before: it pushed the whole studio down and let it jump back, and a tap that was on
/// its way hit the button below.
struct RoomHint: View {
    let session: Session
    let solid: Bool

    var body: some View {
        let room = session.room
        if session.toast == nil {
            if let tempo = room.tempoToast { drop(tempo, symbol: "metronome", id: "room.tempo-changed") }
            else if let hint = room.presenceHint { drop(hint, symbol: "person.2", id: "room.presence-hint") }
        }
    }

    private func drop(_ text: String, symbol: String, id: String) -> some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: symbol).accessibilityHidden(true) }
            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary).padding(.horizontal, 16).padding(.vertical, 10)
            .luzGlass()
            .glassEffectTransition(Luz.uiTesting ? .identity : .materialize)
            .environment(\.luzSolidChrome, solid)
            .transition(Luz.uiTesting ? .identity : .opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
            .accessibilityAddTraits([.isStaticText, .updatesFrequently])
            .accessibilityIdentifier(id)
            .allowsHitTesting(false)
    }
}

/// "You're back in the room" (design §2.11): what was added, what both changed, where my version is.
struct RoomMergeReportSheet: View {
    let session: Session

    var body: some View {
        let room = session.room
        VStack(alignment: .leading, spacing: StudioMetrics.standard) {
            ArtPlate(asset: "room-merge", height: 96)
            Text(verbatim: text(room.mergeReport ?? RoomMergeReport())).font(.body).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: StudioMetrics.tight) {
                Button(RoomCopy.text("Show my version")) { room.dismissMergeReport(); session.sheet = .versions }
                    .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("room.merge-report.versions")
                Button(RoomCopy.text("Got it")) { room.dismissMergeReport() }
                    .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("room.merge-report.done")
            }
        }
        .padding(StudioMetrics.section)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("room.merge-report")
        // 66 · HIG Sheets: medium for a glance, large to read a long report (or at large text sizes).
        .presentationDetents([.medium, .large])
    }

    private func text(_ report: RoomMergeReport) -> String {
        if let roomBPM = report.roomBPM, let myBPM = report.myBPM {
            return RoomCopy.format("You're back in the room. Your %@ changes were added. %@ spot was changed by both, the tempo: the room's %@ BPM stays; your %@ is in Versions.",
                                   String(report.added), String(report.conflicts), String(Int(roomBPM.rounded())), String(Int(myBPM.rounded())))
        }
        return RoomCopy.format("You're back in the room. Your %@ changes were added. %@ spots were changed by both: the room's version stays; yours is in Versions.",
                               String(report.added), String(report.conflicts))
    }
}
