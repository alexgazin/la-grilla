import SwiftUI
import MusicDomain

/// 56 · Session actions for the backing sheet, the hint rail, quick export and the AI composer.
extension Session {
    /// Opens the backing sheet on a part (the selected one by default), a page and optional bars.
    func openBacking(_ sectionID: UUID? = nil, page: HintChip.BackingPage = .song, bars: Range<Int>? = nil) {
        backingSectionID = sectionID ?? section.id
        backingPage = page
        backingBars = bars
        if let id = backingSectionID, let target = project.sections.first(where: { $0.id == id }), target.id != section.id { select(target) }
        presentEditor(.backing)
    }

    /// Runs a hint chip's action as one edit.
    func perform(_ action: HintChip.Action) {
        switch action {
        case .repeatBars(let id, let source, let bars):
            edit { try BackingEditor.repeatBars(sectionID: id, source: source, toBars: bars, in: &$0) }
            if message == nil { showToast(String(format: NSLocalizedString("Repeated to %d bars", comment: "Hint result"), bars)) }
        case .placeRhythm(let id, let presetID):
            guard let preset = BeatPreset.preset(presetID) else { return }
            edit { try BackingEditor.placeRhythm(preset, at: .init(sectionID: id), in: &$0) }
            if message == nil { showToast(NSLocalizedString("Beat added", comment: "Hint result")); startListening(id) }
        case .openBacking(let id, let page):
            openBacking(id, page: page)
        case .writeChords(let id, let slots):
            edit { try BackingEditor.writeChords(slots, sectionID: id, fill: true, in: &$0) }
            if message == nil { showToast(NSLocalizedString("Chords added", comment: "Hint result")) }
        case .setBacking(let id, let backing):
            edit { song in try BackingEditor.update([id], in: &song) { $0 = backing } }
            if message == nil { startListening(id) }
        case .makeNextPart(let next):
            var created: UUID?
            edit { created = try BackingEditor.makeNextPart(next, localizedName: NSLocalizedString(next.name, comment: "Section name"), in: &$0) }
            if let created, let part = project.sections.first(where: { $0.id == created }) {
                select(part)
                if audio.playing { audio.seek(part.start) }
                showToast(String(format: NSLocalizedString("%@ added", comment: "Hint result"), part.name))
            }
        case .addOutro:
            edit { try HintEngine.addOutro(NSLocalizedString("Outro", comment: "Section name"), in: &$0) }
            if message == nil, let last = project.sections.last { select(last) }
        case .export(let midi):
            quickExport(midi ? .midi : .wav)
        case .compose:
            presentEditor(.aiComposer)
        case .dismiss:
            break
        }
    }

    /// Plays the part from its start when nothing is playing, so a choice is heard at once.
    func startListening(_ sectionID: UUID) {
        guard !audio.playing, !recording, !armed, let part = project.sections.first(where: { $0.id == sectionID }) else { return }
        select(part)
        togglePlay()
    }

    /// Exports with default settings straight to the share sheet (no export sheet).
    func quickExport(_ format: ExportFormat, range: Range<Int>? = nil) {
        guard !exportInProgress else { return }
        quickExporting = true
        exportedThisSession = true
        export(format: format, settings: WAVSettings(sampleRate: 48000, bitDepth: 24, tailSeconds: 2), range: range ?? 0..<project.length, tracks: Set(project.tracks.map(\.id)))
        showToast(NSLocalizedString("Exporting…", comment: "Quick export"))
    }

    /// Puts a ready beat on a part or some of its bars. With `useKit`, the beat's own drum sounds
    /// replace the song's kit (the drum track has one kit for the whole song).
    func applyRhythm(_ preset: BeatPreset, span: BackingEditor.BarSpan, useKit: Bool) async {
        guard useKit else {
            edit { try BackingEditor.placeRhythm(preset, at: span, in: &$0) }
            if message == nil { startListening(span.sectionID) }
            return
        }
        let id = project.id, revision = project.revision
        do {
            let kit = try await Task.detached(priority: .userInitiated) { try PaletteEngine.kit(preset.kit) }.value
            var candidate = project
            try BackingEditor.placeRhythm(preset, at: span, in: &candidate)
            candidate.tracks[1].padSamples = Dictionary(uniqueKeysWithValues: kit.map { ($0.pad, $0.asset) })
            candidate.tracks[1].padEdits = nil
            candidate.tracks[1].mutedPads = nil
            try await applyPalette(candidate, kit: kit, projectID: id, revision: revision)
            startListening(span.sectionID)
        } catch { message = error.localizedDescription }
    }
}

/// 56 · One suggestion at a time under the tracks: tap to accept, swipe to put it away,
/// hold for "Don't suggest this". It sits between the tracks and the tools, so it never
/// covers a lane.
struct HintRail: View {
    @Bindable var session: Session
    @AppStorage("hints.dismissed") private var dismissedStore = ""
    @AppStorage("nextStep.off") private var hintsOff = false
    @State private var notNow: Set<String> = []
    @State private var drag: CGFloat = 0
    @State private var settledRevision = -1

    private var dismissed: Set<String> { Set(dismissedStore.split(separator: "|").map(String.init)).union(notNow) }
    private var blocked: Bool { session.recording || session.armed || session.performance.contextActive || session.sheet != nil }
    private var chip: HintChip? {
        guard !hintsOff, !blocked, settledRevision == session.project.revision else { return nil }
        return HintEngine.next(session.project, sectionID: session.section.id, dismissed: dismissed, exported: session.exportedThisSession)
    }

    var body: some View {
        Group {
            if let chip { chipView(chip).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(Luz.Motion.snap, value: chip?.id)
        // Wait for the edit to settle so a chip never flickers during a gesture.
        .task(id: session.project.revision) {
            try? await Task.sleep(for: .milliseconds(800))
            settledRevision = session.project.revision
        }
    }

    private func chipView(_ chip: HintChip) -> some View {
        chipContent(chip)
            .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 6)
            .background(chipShape.fill(Color.raised))
            .overlay(chipShape.strokeBorder(Color.mint.opacity(0.35), lineWidth: 0.75))
            .offset(x: drag)
            .opacity(fade)
            .gesture(swipe(chip))
            .contextMenu { chipMenu(chip) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hint.chip")
            .accessibilityValue(Text(verbatim: chip.kind))
    }

    private var chipShape: RoundedRectangle { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous) }
    private var fade: Double { 1 - min(0.7, Double(abs(drag)) / 240) }

    private func chipContent(_ chip: HintChip) -> some View {
        HStack(spacing: 10) {
            Image(systemName: chip.symbol).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.mint).accessibilityHidden(true)
            chipText(chip)
            ForEach(Array(chip.options.enumerated()), id: \.offset) { index, option in optionButton(option, index: index, chip: chip) }
            dismissButton(chip)
        }
    }

    private func chipText(_ chip: HintChip) -> some View {
        Text(verbatim: chip.text)
            .font(.system(.footnote, weight: .medium))
            .foregroundStyle(Color.studioText)
            .lineLimit(2)
            .minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("hint.text")
    }

    private func optionButton(_ option: HintChip.Option, index: Int, chip: HintChip) -> some View {
        let primary = index == 0
        let ink: Color = primary ? Color.ink : Color.mint
        let fill: Color = primary ? Color.mint : Color.mint.opacity(0.12)
        return Button { act(option.action, chip: chip) } label: {
            Text(verbatim: option.title)
                .font(.system(.caption, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .foregroundStyle(ink)
                .background(Capsule().fill(fill))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hint.option.\(index)")
    }

    private func dismissButton(_ chip: HintChip) -> some View {
        Button { putAway(chip) } label: {
            Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Color.muted).frame(width: 30, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Not now")
        .accessibilityIdentifier("hint.dismiss")
    }

    private func swipe(_ chip: HintChip) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in drag = value.translation.width }
            .onEnded { value in
                if abs(value.translation.width) > 90 { putAway(chip) }
                withAnimation(Luz.Motion.snap) { drag = 0 }
            }
    }

    @ViewBuilder private func chipMenu(_ chip: HintChip) -> some View {
        Button("Don't suggest this", systemImage: "hand.raised") { remember(chip.kind) }
        Button("Turn off hints", systemImage: "lightbulb.slash") { hintsOff = true }
    }

    private func act(_ action: HintChip.Action, chip: HintChip) {
        Luz.Haptics.selection()
        if case .dismiss = action { putAway(chip); return }
        session.perform(action)
    }
    private func putAway(_ chip: HintChip) { withAnimation(Luz.Motion.snap) { _ = notNow.insert(chip.id) } }
    private func remember(_ kind: String) {
        var set = Set(dismissedStore.split(separator: "|").map(String.init)); set.insert(kind)
        dismissedStore = set.sorted().joined(separator: "|")
    }
}
