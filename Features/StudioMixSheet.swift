import SwiftUI
import UIKit
import MusicDomain

/// 58 · "Studio mix" (A10): one room for every track, gentle glue on the master and the limiter.
/// Every switch is one Undo through the mixer and plays at once, live and in every export. The A/B
/// renders the current part (at most 8 bars) without and with the studio and lowers the louder
/// side's master, so both play at the same loudness ("louder" never wins). Songs from before 58
/// (`studioMix == nil`) sound as before and show the offer. Width and the LED meter come in 59.
struct StudioMixSheet: View {
    @Bindable var session: Session
    /// The Mixer's studio button shows a dot until the sheet has been opened once.
    @AppStorage(StudioMixSheet.seenKey) private var seen = false
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var comparison: Comparison = .idle
    @State private var playing: ABCompare.Side?
    /// Bumped by Retry: the comparison runs again for the same song.
    @State private var attempt = 0

    static let seenKey = "studio-mix.seen"

    enum Comparison {
        case idle, matching, silent
        case ready(StudioMixAudition.Result)
        /// Not matched within 0.5 LU (or not measured): the sides play as they are.
        case unmatched
    }

    private var mix: StudioMix? { session.project.studioMix }
    private var proposed: StudioMix { session.project.proposedStudioMix }
    private var passage: Range<Int> { StudioMixAudition.range(of: session.section, in: session.project) }
    /// What the comparison depends on; a change runs it again.
    private var matchKey: String {
        "\(session.project.id)|\(session.project.revision)|\(proposed.room.rawValue)|\(proposed.glue)|\(session.section.id)|\(attempt)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    if UIImage(named: "studio-mix") != nil { ArtPlate(asset: "studio-mix", height: 120) }
                    studioToggle
                    if mix == nil { offer }
                    roomRow
                    switches
                    compareBlock
                    Text("One Undo brings the previous sound back. Export sounds the same.")
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }.padding(StudioMetrics.standard)
            }
            // 58: the sheet opens at half height on the system glass; the switches card stays solid.
            .navigationTitle("Studio mix").navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .presentationDetents([.medium, .large])
        .onAppear { seen = true }
        .onDisappear { session.endHarmonyPreview() }
        .task(id: matchKey) { await match() }
    }

    /// 66 · HIG Sheets: every choice here is heard at once and is one step of the sheet's own Undo, so nothing waits
    /// for a confirmation: one Close on the leading side, Undo on the trailing side.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            SheetCloseButton(id: "studio-mix.close") { session.endHarmonyPreview(); session.sheet = nil }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { session.endHarmonyPreview(); session.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!session.history.canUndo).accessibilityLabel("Undo").accessibilityIdentifier("studio-mix.undo")
        }
    }

    // MARK: Rows

    private var studioToggle: some View {
        Toggle(isOn: Binding(get: { mix != nil }, set: { on in setStudio(on) })) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Studio mix").font(.headline)
                Text("One room, gentle glue and a limiter. Notes and track levels stay as they are.")
                    .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(.mint).frame(minHeight: StudioMetrics.hitTarget)
        .disabled(session.performance.contextActive)
        .accessibilityIdentifier("studio-mix.toggle")
    }

    private var offer: some View {
        LuzNotice(kind: .info, symbol: "music.note.house", text: "This song sounds as before. Listen to Studio and turn it on if you like it.")
            .accessibilityIdentifier("studio-mix.offer")
    }

    private var roomRow: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(text: "Room")
            if dynamicType.isAccessibilitySize {
                Picker("Room", selection: roomBinding) {
                    ForEach(StudioRoom.allCases) { room in Text(LocalizedStringKey(room.title)).tag(room) }
                }
                .pickerStyle(.menu).frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("studio-mix.room")
            } else {
                StudioSegments(title: "Room", selection: roomBinding, options: roomOptions, identifier: "studio-mix.room", surface: .onGlass)
            }
            if mix == nil {
                Text("Turn the studio mix on to choose its room and glue.").font(.caption).foregroundStyle(Color.muted)
            }
        }
        .disabled(mix == nil || session.performance.contextActive)
    }

    private var switches: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: glueBinding) {
                HStack(alignment: .firstTextBaseline, spacing: StudioMetrics.tight) {
                    Text("Glue")
                    Text("2:1 · −2 dB").font(.caption.monospaced()).foregroundStyle(Color.muted)
                }
            }
            .tint(.mint).frame(minHeight: StudioMetrics.hitTarget)
            .disabled(mix == nil || session.performance.contextActive)
            .accessibilityIdentifier("studio-mix.glue")
            Divider().overlay(Color.outline)
            // The same flag as "Limiter at −1 dBFS" in the master menu.
            Toggle("Limiter −1 dBFS", isOn: limiterBinding)
                .tint(.mint).frame(minHeight: StudioMetrics.hitTarget)
                .disabled(session.performance.contextActive)
                .accessibilityIdentifier("studio-mix.limiter")
        }
        .padding(.horizontal, StudioMetrics.compact).padding(.vertical, StudioMetrics.micro)
        .modifier(StudioSurface())
    }

    // MARK: A/B at equal loudness

    private var compareBlock: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(text: "Compare")
            ABCompare(playing: session.harmonyPreview ? playing : nil, a: "A · Without", b: "B · Studio",
                      audition: { side in play(side) }, stop: { stop() },
                      identifiers: ("studio-mix.a", "studio-mix.b", "studio-mix.stop"))
                .disabled(!canCompare)
            levelLine
        }
    }

    private var canCompare: Bool {
        switch comparison {
        case .matching, .silent: false
        default: !session.performance.contextActive
        }
    }

    @ViewBuilder private var levelLine: some View {
        switch comparison {
        case .idle, .matching:
            LoadingSkeleton(rows: 1, caption: "Matching loudness…")
        case .silent:
            Text("Add chords or a beat to compare.").font(.caption).foregroundStyle(Color.muted)
                .accessibilityIdentifier("studio-mix.empty")
        case .ready(let result):
            Text(verbatim: String(format: NSLocalizedString("Loudness matched: both %@ LUFS", comment: "Studio mix"), Self.lufs(result.levelLUFS)))
                .font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                .accessibilityIdentifier("studio-mix.level")
        case .unmatched:
            LuzNotice(kind: .caution, text: "Couldn't match the loudness; comparing without matching.", actions: [("Retry", { attempt += 1 })])
                .accessibilityIdentifier("studio-mix.unmatched")
        }
    }

    /// "−14.2" in the current locale, with a true minus sign.
    static func lufs(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))).replacingOccurrences(of: "-", with: "−")
    }

    // MARK: Actions

    /// Dry · A little · Spacious (`studio-mix.room.0…2`).
    private var roomOptions: [(StudioRoom, LocalizedStringKey)] {
        StudioRoom.allCases.map { room in (room, LocalizedStringKey(room.title)) }
    }

    private var roomBinding: Binding<StudioRoom> {
        Binding(get: { proposed.room }, set: { room in
            guard session.project.studioMix != nil, room != session.project.studioMix?.room else { return }
            session.mixerImmediate { $0.studioMix?.room = room }
        })
    }

    private var glueBinding: Binding<Bool> {
        // 61 · M: one glue value with two entry points: while mastering is on the toggle edits mastering's glue.
        Binding(get: { session.project.mastering == nil ? proposed.glue : session.project.masterGlueOn }, set: { on in
            if session.project.mastering != nil { session.edit { project in project.setMasterGlue(on) }; return }
            guard session.project.studioMix != nil else { return }
            session.mixerImmediate { $0.studioMix?.glue = on }
        })
    }

    private var limiterBinding: Binding<Bool> {
        Binding(get: { session.project.masterFX?.limiter == true }, set: { on in
            session.mixerImmediate { p in var fx = p.masterFX ?? MasterFX(); fx.limiter = on ? true : nil; p.masterFX = fx }
        })
    }

    /// On: the song's genre preset (or the room shown), the limiter with it; off leaves the limiter.
    private func setStudio(_ on: Bool) {
        let chosen = proposed
        session.mixerImmediate { $0.setStudioMix(on ? chosen : nil) }
        Luz.Haptics.selection()
    }

    private func play(_ side: ABCompare.Side) {
        let project = session.project
        var sides = StudioMixAudition.sides(project, mix: proposed)
        if case .ready(let result) = comparison, result.studio.id == project.id, result.studio.revision == project.revision {
            sides = (result.without, result.studio)
        }
        playing = side
        session.previewPalette(side == .a ? sides.without : sides.studio, range: passage, samples: session.audio.samples)
    }

    private func stop() {
        session.endHarmonyPreview()
        playing = nil
    }

    private func match() async {
        let project = session.project, chosen = proposed, range = passage, samples = session.audio.samples
        let empty = Compiler.notes(project, range: range).isEmpty && (project.audioTracks ?? []).isEmpty
        guard !empty else { comparison = .silent; return }
        comparison = .matching
        do {
            let result = try await StudioMixAudition.matched(project, mix: chosen, range: range, samples: samples)
            guard !Task.isCancelled else { return }
            if result.isSilent { comparison = .silent }
            else { comparison = result.isMatched() ? .ready(result) : .unmatched }
        } catch is CancellationError {
            return
        } catch {
            comparison = .unmatched
        }
    }
}

/// 58 · The Mixer's way into the studio mix: it takes the master strip's decorative "STEREO OUT"
/// box, so the strips keep their size. The house fills while the studio is on; a dot marks it
/// until the sheet has been opened once (VoiceOver: "On, new").
struct StudioMixButton: View {
    @Bindable var session: Session
    @AppStorage(StudioMixSheet.seenKey) private var seen = false

    private var on: Bool { session.project.studioMix != nil }

    var body: some View {
        Button { session.openStudioMix() } label: {
            VStack(spacing: 3) {
                Image(systemName: on ? "music.note.house.fill" : "music.note.house")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(on ? Color.mint : Color.studioText)
                Text("Studio").font(.system(.caption2, weight: .semibold)).foregroundStyle(on ? Color.mint : Color.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(on ? Color.mint.opacity(0.12) : Color.ink.opacity(0.7), in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if !seen { Circle().fill(Color.mint).frame(width: 7, height: 7).padding(6).accessibilityHidden(true) }
            }
        }
        .buttonStyle(StudioQuietButtonStyle())
        .disabled(session.performance.contextActive)
        .accessibilityLabel("Studio mix")
        .accessibilityValue(Text(verbatim: value))
        .accessibilityIdentifier("mixer.studio")
    }

    private var value: String {
        let state = NSLocalizedString(on ? "On" : "Off", comment: "Toggle value")
        return seen ? state : state + ", " + NSLocalizedString("new", comment: "Studio mix button")
    }
}
