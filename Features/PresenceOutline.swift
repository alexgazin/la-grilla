import SwiftUI
import MusicDomain

/// 61 · "Vera is editing here" over the Grid (BUILD61_DESIGN §2.7; group J owns this file): a 2 pt outline in the
/// participant's colour and a capsule with the shape and name above it. It never fills the track with the colour and
/// never takes a touch. It moves with the participant's selection (`Luz.Motion.snap`; Reduce Motion jumps); it does not
/// follow the transport.
struct PresenceOutline: View {
    let participant: RoomParticipant
    var bars: ClosedRange<Int>?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let color = ParticipantBadge.color(participant.slot)
        RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)
            .strokeBorder(color, lineWidth: contrast == .increased ? 2.5 : 2)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 4) {
                    Image(systemName: participant.shape).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
                    Text(verbatim: participant.name).font(StudioTypography.detail).foregroundStyle(Color.studioText).lineLimit(1)
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.panel, in: Capsule())
                .overlay { Capsule().strokeBorder(color.opacity(0.7), lineWidth: 0.75) }
                .offset(y: -12)
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
    }

    /// "Vera is editing bars 9–12" (the Grid's "Participants" rotor reads it).
    private var label: String {
        guard let bars else { return participant.name }
        return RoomCopy.format("%@ is editing bars %@–%@", participant.name, String(bars.lowerBound), String(bars.upperBound))
    }
}
