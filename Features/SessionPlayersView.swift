import SwiftUI
import MusicDomain

// MARK: - 60 · Session players 2.0: the player card (design §7; group R)
//
// On top of the backing sheet's Rhythm, Bass and Texture pages: the drummer, the bassist and the
// accompanist of the chosen part (or the whole song, by the page's "Where" segment). Two knobs with
// five detents (the middle one is "as before"), fills or pickups, room for the vocal, the drummer's
// kit pieces, the bassist's kick lock, a held preview and "Make notes". Every change is one Undo; a
// part whose players all come back to as before stores nothing (classic).

/// The `Players` table (RU/EN). `Localizable.strings` is frozen in 60, so SwiftUI text that only
/// takes a `LocalizedStringKey` gets the already localized string as its key.
enum PlayersText {
    static func string(_ key: String) -> String { NSLocalizedString(key, tableName: "Players", comment: "Session players") }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(string(key)) }
    static func format(_ key: String, _ values: String...) -> String { String(format: string(key), arguments: values) }
}

extension PlayerRole {
    /// The backing page the player's card sits on.
    var page: HintChip.BackingPage {
        switch self {
        case .drums: .rhythm
        case .bass: .bass
        case .harmony: .texture
        }
    }
}

extension Session {
    /// 60 · "Player…" in Grid's track menu and the Mixer: the backing sheet on the player's page.
    func openPlayer(_ role: PlayerRole) {
        openBacking(page: role.page)
    }
}

/// One session player of a part, or of every part.
struct PlayerCard: View {
    @Bindable var session: Session
    let role: PlayerRole
    /// The parts the card changes: the selected part, or every part ("Whole song").
    let sectionIDs: [UUID]
    let wholeSong: Bool

    enum Axis: String { case complexity, intensity }
    @State private var dragging: Axis? = nil
    @State private var draft: Double? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    private var part: MusicDomain.Section { session.section }
    private var players: SessionPlayers { part.backing?.players ?? SessionPlayers() }
    private var axes: PlayerAxes { players.axes(role) }
    private var hasVoice: Bool { SessionPlayers.hasVoiceOrMelody(session.project) }
    private var frozen: Bool { players.frozen?.contains(role) == true }

    /// Nothing for this player in the part: no chords (bass, keys) or no beat (drums).
    private var empty: Bool {
        let project = session.project
        switch role {
        case .drums:
            guard let drums = project.tracks.first(where: { $0.role == .drums }) else { return true }
            return Arrangement.materialize(project, track: drums, section: part).drums.isEmpty
        case .bass:
            return !project.tracks.contains { $0.role == .bass } || BackingEditor.chordSlots(project, sectionID: part.id).isEmpty
        case .harmony:
            return BackingEditor.chordSlots(project, sectionID: part.id).isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if empty {
                Text(PlayersText.key("Nothing for the player yet: add chords or a beat.")).font(.caption).foregroundStyle(Color.muted)
                    .accessibilityIdentifier("player.\(role.rawValue).empty")
            }
            knobs.disabled(empty || frozen)
            fillsRow.disabled(empty || frozen)
            roomRow.disabled(empty || frozen)
            if role == .drums { PlayerKitPieces(session: session, sectionIDs: sectionIDs, players: players).disabled(empty) }
            if role == .bass { kickRow.disabled(empty || frozen) }
            actions
        }
        .padding(12)
        .modifier(StudioSurface())
        .disabled(session.recording || session.armed)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.\(role.rawValue)")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(role.artwork).resizable().aspectRatio(contentMode: .fill).frame(width: 40, height: 40)
                .background(ArtPlate.graphite).clipShape(RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(PlayersText.key(role.titleKey)).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.studioText)
                Text(verbatim: scopeText).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            resetMenu
        }
        .frame(minHeight: 52)
    }

    private var scopeText: String {
        wholeSong ? PlayersText.string("whole song") : PlayersText.format("for %@", "“" + part.name + "”")
    }

    private var resetMenu: some View {
        Menu {
            Button(PlayersText.string("Same as the song")) { sameAsTheSong() }
                .disabled(wholeSong || session.project.sections.count < 2)
            Button(PlayersText.string("As before")) { change { $0.reset(role) } }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Color.studioText).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text(PlayersText.key("Players")))
        .accessibilityIdentifier("player.\(role.rawValue).reset")
    }

    // MARK: Knobs

    private var knobs: some View {
        HStack(alignment: .top, spacing: 12) {
            knob(.complexity, title: "Complexity", low: "Simple", high: "Complex")
            knob(.intensity, title: "Intensity", low: "Soft", high: "Hard")
        }
    }

    private func value(_ axis: Axis) -> Double { axis == .complexity ? axes.complexity : axes.intensity }

    private func knob(_ axis: Axis, title: String, low: String, high: String) -> some View {
        VStack(spacing: 4) {
            if typeSize.isAccessibilitySize {
                SteadySlider(value: value(axis), in: 0...1, step: 0.25) { new in binding(axis).wrappedValue = new }
                    .accessibilityLabel(Text(PlayersText.key(title)))
                    .accessibilityValue(Text(verbatim: describe(axis, value(axis))))
                    .accessibilityIdentifier("player.\(role.rawValue).\(axis.rawValue)")
            } else {
                LuzKnob(title: PlayersText.key(title), value: binding(axis), range: 0...1, defaultValue: 0.5, detents: PlayerAxes.detents,
                        format: { describe(axis, $0) }, onEditingChanged: { editing in editingChanged(axis, editing) },
                        identifier: "player.\(role.rawValue).\(axis.rawValue)")
            }
            HStack {
                Text(PlayersText.key(low))
                Spacer(minLength: 4)
                Text(PlayersText.key(high))
            }
            .font(.system(size: 11)).foregroundStyle(Color.muted).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    /// "as before" at the middle detent ("as the part · Denser" for an untouched intensity), else "4 of 5".
    private func describe(_ axis: Axis, _ value: Double) -> String {
        let detent = PlayerAxes.detent(value)
        guard detent == 3 else { return PlayersText.format("%@ of %@", "\(detent)", "5") }
        if axis == .intensity {
            let version = NSLocalizedString((part.backing?.resolvedEnergy ?? .normal).title, comment: "Backing version")
            return PlayersText.format("as the part · %@", version)
        }
        return PlayersText.string("as before")
    }

    /// While the knob is dragged it shows its detent; letting go is one edit. An accessibility
    /// increment (or a UI test) steps one detent at once.
    private func binding(_ axis: Axis) -> Binding<Double> {
        Binding(get: { dragging == axis ? (draft ?? value(axis)) : value(axis) }, set: { new in
            let snapped = PlayerAxes.value(detent: PlayerAxes.detent(new))
            if dragging == axis { draft = snapped; return }
            let current = value(axis)
            var target = snapped
            if snapped == current, abs(new - current) > 0.04 {
                target = PlayerAxes.value(detent: PlayerAxes.detent(current) + (new > current ? 1 : -1))
            }
            commit(axis, target)
        })
    }

    private func editingChanged(_ axis: Axis, _ editing: Bool) {
        if editing { dragging = axis; draft = value(axis); return }
        if let draft, dragging == axis { commit(axis, draft) }
        dragging = nil; draft = nil
    }

    private func commit(_ axis: Axis, _ target: Double) {
        guard target != value(axis) else { return }
        let role = role
        change { players in
            var next = players.axes(role)
            if axis == .complexity { next.complexity = target } else { next.intensity = target }
            players.setAxes(next, for: role)
        }
    }

    // MARK: Fills, room, the kick

    private var fillsRow: some View {
        let title = role == .drums ? "Fills" : "Pickups"
        let selection = Binding(get: { PlayerFillChoice(players.fillAmount(role)) }, set: { choice in
            let role = role
            change { $0.setFillAmount(choice.amount, for: role) }
        })
        return VStack(alignment: .leading, spacing: 6) {
            SmallHeading(verbatim: PlayersText.string(title).uppercased())
            if typeSize.isAccessibilitySize {
                Picker(PlayersText.string(title), selection: selection) {
                    ForEach(PlayerFillChoice.allCases, id: \.self) { choice in Text(PlayersText.key(choice.titleKey)).tag(choice) }
                }
                .pickerStyle(.menu).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).accessibilityIdentifier("player.\(role.rawValue).fills")
            } else {
                StudioSegments(title: PlayersText.key(title), selection: selection,
                               options: PlayerFillChoice.allCases.map { ($0, PlayersText.key($0.titleKey)) }, identifier: "player.\(role.rawValue).fills")
            }
        }
    }

    private var roomRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { hasVoice && players.makesRoom(role) }, set: { on in
                let role = role
                change { $0.setRoom(on, for: role) }
            })) {
                Text(PlayersText.key("Leave room for the vocal")).font(.subheadline)
            }
            .tint(.mint).frame(minHeight: 44).disabled(!hasVoice)
            .accessibilityIdentifier("player.\(role.rawValue).room")
            Text(PlayersText.key(hasVoice ? "Where the vocal or melody plays, I play simpler and softer; in the gaps I fill in." : "No vocal or melody yet, so there's nothing to make room for."))
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var kickRow: some View {
        Toggle(isOn: Binding(get: { players.bassLocksKick == true }, set: { on in change { $0.bassLocksKick = on ? true : nil } })) {
            Text(PlayersText.key("Lock to the kick")).font(.subheadline)
        }
        .tint(.mint).frame(minHeight: 44)
        .accessibilityIdentifier("player.bass.kick")
    }

    // MARK: Listen and make notes

    private var actions: some View {
        HStack(spacing: 8) {
            Button { } label: {
                Label { Text(PlayersText.key("Listen")) } icon: { Image(systemName: "play.circle") }
                    .font(.system(.subheadline, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.mint)
            .holdToPreview(start: { listen() }, stop: { session.endHarmonyPreview() })
            .accessibilityHint(Text(verbatim: PlayersText.format("Hold for %@ bars with this player", "\(HoldPreview.bars)")))
            .accessibilityIdentifier("player.\(role.rawValue).preview")
            .disabled(empty)
            Button { makeNotes() } label: {
                Label { Text(PlayersText.key("Make notes")) } icon: { Image(systemName: "music.note.list") }
                    .font(.system(.subheadline, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(StudioQuietButtonStyle()).foregroundStyle(Color.studioText)
            .accessibilityHint(Text(PlayersText.key("The player's part becomes notes you can edit in the Piano Roll. One Undo brings the player back.")))
            .accessibilityIdentifier("player.\(role.rawValue).freeze")
            .disabled(empty || frozen)
        }
    }

    private func listen() -> Bool {
        let project = session.project
        return session.holdPreview(project, range: HoldPreview.range(project, from: part.start))
    }

    private func makeNotes() {
        let ids = sectionIDs, role = role, before = session.project.revision
        let name = PlayersText.format("%@ · notes", PlayersText.string(role.titleKey))
        session.edit { song in _ = try SessionPlayers.freeze(role, sectionIDs: ids, in: &song, trackName: name) }
        if session.project.revision != before { session.showToast(PlayersText.string("Made into notes. One Undo brings the player back.")) }
    }

    // MARK: Edits

    private func change(_ update: @escaping (inout SessionPlayers) -> Void) {
        let ids = sectionIDs, before = session.project.revision
        session.edit { song in try SessionPlayers.update(ids, in: &song, update) }
        if session.project.revision != before { Luz.Haptics.selection() }
    }

    private func sameAsTheSong() {
        let role = role, id = part.id
        let others = session.project.sections.filter { $0.id != id }
        let value = SessionPlayers.songValue(role, in: others)
        change { $0.copy(role, from: value) }
    }
}

/// The drummer's kit pieces: chips that turn groups of pads on and off (at least one stays on).
struct PlayerKitPieces: View {
    @Bindable var session: Session
    let sectionIDs: [UUID]
    let players: SessionPlayers

    private func isOn(_ piece: KitPiece) -> Bool {
        guard let pads = players.kitPieces else { return true }
        return piece.pads.allSatisfy(pads.contains)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmallHeading(verbatim: PlayersText.string("Kit pieces").uppercased())
            ChipFlow {
                ForEach(KitPiece.allCases) { piece in chip(piece) }
            }
        }
    }

    private func chip(_ piece: KitPiece) -> some View {
        let on = isOn(piece)
        return Button { toggle(piece) } label: {
            Text(PlayersText.key(piece.titleKey)).font(.system(.caption, weight: .semibold)).padding(.horizontal, 12).frame(minHeight: 44)
                .foregroundStyle(on ? Color.ink : Color.studioText)
                .background(on ? Color.mint : Color.raised, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("player.drums.piece.\(piece.id)")
    }

    private func toggle(_ piece: KitPiece) {
        var pads = Set(players.kitPieces ?? Array(0..<16))
        if isOn(piece) { pads.subtract(piece.pads) } else { pads.formUnion(piece.pads) }
        guard KitPiece.allCases.contains(where: { piece in piece.pads.allSatisfy(pads.contains) }) else { Luz.Haptics.warning(); return }
        let all = Set(KitPiece.allCases.flatMap(\.pads))
        let next: [Int]? = all.isSubset(of: pads) ? nil : pads.sorted()
        let ids = sectionIDs
        session.edit { song in try SessionPlayers.update(ids, in: &song) { $0.kitPieces = next } }
        Luz.Haptics.selection()
    }
}

/// The page footer under every player card.
struct PlayersFooter: View {
    var body: some View {
        Text(PlayersText.key("Players follow the chords. Everything stays notes you can fix in the Piano Roll."))
            .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
    }
}
