import SwiftUI
import MusicDomain

/// 61 · A participant of the room (BUILD61_DESIGN §2.6; group J owns this file): a ring in the participant's colour,
/// the initials and the slot's shape, so colour is never the only sign. The host gives the colour on entry and it is
/// the same on every device; lime (play, the main action) and coral (record, danger) never go to people.
struct ParticipantBadge: View {
    let participant: RoomParticipant
    var size: CGFloat = 28
    @Environment(\.colorSchemeContrast) private var contrast

    /// Slot 0 ivory (host), 1 amber, 2 lavender, 3 teal.
    static func color(_ slot: Int) -> Color { [Color.studioText, .harmony, .drums, .bass][max(0, min(3, slot))] }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle().fill(Color.raised)
                .overlay { Circle().strokeBorder(Self.color(participant.slot), lineWidth: contrast == .increased ? 2.5 : 2) }
                .overlay {
                    Text(verbatim: participant.initials)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.studioText)
                        .minimumScaleFactor(0.8)
                        .lineLimit(1)
                        .padding(3)
                }
                .frame(width: size, height: size)
            Image(systemName: participant.shape)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Self.color(participant.slot))
                .padding(1.5)
                .background(Color.ink, in: Circle())
                .offset(x: 3, y: 3)
        }
        .opacity(participant.online ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: participant.name))
    }
}

/// Up to four badges overlapping by 8 pt (the strip's stack).
struct ParticipantStack: View {
    let participants: [RoomParticipant]
    var size: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: -8) {
            ForEach(participants.prefix(RoomProtocol.maximumParticipants)) { participant in
                ParticipantBadge(participant: participant, size: size)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: participants.map(\.id))
        .accessibilityHidden(true)
    }
}
