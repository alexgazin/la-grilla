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
        case .placeRhythm(let id, let presetID):
            guard let preset = BeatPreset.preset(presetID) else { return }
            let before = project.revision
            edit { try BackingEditor.placeRhythm(preset, at: .init(sectionID: id), in: &$0) }
            if project.revision != before { startListening(id) }
        case .openBacking(let id, let page):
            openBacking(id, page: page)
        case .writeChords(let id, let slots):
            edit { try BackingEditor.writeChords(slots, sectionID: id, fill: true, in: &$0) }
        case .setBacking(let id, let backing):
            let before = project.revision
            edit { song in try BackingEditor.update([id], in: &song) { $0 = backing } }
            if project.revision != before { startListening(id) }
        case .makeNextPart(let next):
            var created: UUID?
            edit { created = try BackingEditor.makeNextPart(next, localizedName: NSLocalizedString(next.name, comment: "Section name"), in: &$0) }
            if let created, let part = project.sections.first(where: { $0.id == created }) {
                select(part)
                if audio.playing { audio.seek(part.start) }
                showToast(String(format: NSLocalizedString("%@ added", comment: "Hint result"), part.name))
            }
        case .addOutro:
            let before = project.revision
            edit { try HintEngine.addOutro(NSLocalizedString("Outro", comment: "Section name"), in: &$0) }
            if project.revision != before, let last = project.sections.last { select(last) }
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
        exportedThisSession = true
        export(format: format, settings: WAVSettings(sampleRate: 48000, bitDepth: 24, tailSeconds: 2), range: range ?? 0..<project.length, tracks: Set(project.tracks.map(\.id)))
        // After export(): it starts by cancelling any earlier export, which clears this flag.
        quickExporting = exportInProgress
        showToast(NSLocalizedString("Exporting…", comment: "Quick export"))
    }

    /// Puts a ready beat on parts or some of their bars. With `useKit`, the beat's own drum
    /// sounds replace the song's kit (the drum track has one kit for the whole song).
    func applyRhythm(_ preset: BeatPreset, spans: [BackingEditor.BarSpan], useKit: Bool) async {
        guard let first = spans.first else { return }
        guard useKit else {
            let before = project.revision
            edit { song in for span in spans { try BackingEditor.placeRhythm(preset, at: span, in: &song) } }
            if project.revision != before { startListening(first.sectionID) }
            return
        }
        let id = project.id, revision = project.revision
        do {
            let kit = try await Task.detached(priority: .userInitiated) { try PaletteEngine.kit(preset.kit) }.value
            var candidate = project
            for span in spans { try BackingEditor.placeRhythm(preset, at: span, in: &candidate) }
            candidate.tracks[1].padSamples = Dictionary(uniqueKeysWithValues: kit.map { ($0.pad, $0.asset) })
            candidate.tracks[1].padEdits = nil
            candidate.tracks[1].mutedPads = nil
            try await applyPalette(candidate, kit: kit, projectID: id, revision: revision)
            startListening(first.sectionID)
        } catch { message = error.localizedDescription }
    }
}

/// 56 · One suggestion at a time under the tracks: tap to accept, swipe to put it away,
/// hold for "Don't suggest this". 58-LG: it floats on interactive glass above the tools; the
/// options inside are fills.
struct HintRail: View {
    @Bindable var session: Session
    /// Space under a shown chip (the gap to the tools); nothing while the rail is empty.
    var gap: CGFloat = 0
    @AppStorage("hints.dismissed") private var dismissedStore = ""
    @AppStorage("nextStep.off") private var hintsOff = false
    @State private var notNow: Set<String> = []
    @State private var drag: CGFloat = 0
    @State private var settledRevision = -1
    /// After an accepted hint: "Done · Undo" for four seconds.
    @State private var done: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// UI tests see hints only when they ask for them, so older tests keep their layout.
    private static let shown = !ProcessInfo.processInfo.arguments.contains("--uitesting") || ProcessInfo.processInfo.arguments.contains("--hints")

    private var dismissed: Set<String> { Set(dismissedStore.split(separator: "|").map(String.init)).union(notNow) }
    private var blocked: Bool { session.recording || session.armed || session.performance.contextActive || session.sheet != nil }
    private var chip: HintChip? {
        guard Self.shown, !hintsOff, !blocked, settledRevision == session.project.revision else { return nil }
        return HintEngine.next(session.project, sectionID: session.section.id, dismissed: dismissed, exported: session.exportedThisSession)
    }

    var body: some View {
        // 58-LG QA: a stack, not a Group. With no chip the rail is empty, and an empty Group carries
        // no `.task`: the settle below never ran, `settledRevision` stayed -1 and no hint ever showed.
        // An empty stack is one zero-size view, so the task runs; the gap under a shown chip is its
        // own padding, so an empty rail adds no space above the tools.
        VStack(spacing: 0) {
            if done != nil { doneView.padding(.bottom, gap).transition(.opacity) }
            else if let chip { chipView(chip).padding(.bottom, gap).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(motion(appearing: chip != nil), value: chip?.id)
        .animation(motion(appearing: done != nil), value: done)
        // Wait for the edit to settle so a chip never flickers during a gesture.
        .task(id: session.project.revision) {
            try? await Task.sleep(for: .milliseconds(800))
            settledRevision = session.project.revision
        }
    }

    /// A drop of glass arrives (glassIn) and leaves (glassOut); Reduce Motion snaps.
    private func motion(appearing: Bool) -> Animation? {
        Luz.Motion.glass(appearing ? Luz.Motion.glassIn : Luz.Motion.glassOut, reduceMotion: reduceMotion)
    }

    private func chipView(_ chip: HintChip) -> some View {
        chipContent(chip)
            .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 6)
            .luzGlass(in: chipShape)
            .offset(x: drag)
            .opacity(fade)
            .gesture(swipe(chip))
            .contextMenu { chipMenu(chip) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hint.chip")
            .accessibilityValue(Text(verbatim: chip.kind))
    }

    private var doneView: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint).accessibilityHidden(true)
            Text("Done").font(.system(.footnote, weight: .semibold)).foregroundStyle(.primary)
            Spacer(minLength: 0)
            Button { session.undo(); done = nil } label: {
                Label("Undo", systemImage: "arrow.uturn.backward").font(.system(.caption, weight: .semibold)).padding(.horizontal, 10).frame(minHeight: 44)
                    .foregroundStyle(.primary).background(Capsule().fill(Color.studioText.opacity(0.10)))
            }.buttonStyle(.plain).accessibilityIdentifier("hint.undo")
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .luzGlass(in: chipShape)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hint.done")
    }

    private var chipShape: RoundedRectangle { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous) }
    private var fade: Double { 1 - min(0.7, Double(abs(drag)) / 240) }

    private func chipContent(_ chip: HintChip) -> some View {
        HStack(spacing: 10) {
            Image(systemName: chip.symbol).font(.system(.subheadline, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            chipText(chip)
            ForEach(Array(chip.options.enumerated()), id: \.offset) { index, option in optionButton(option, index: index, chip: chip) }
            dismissButton(chip)
        }
    }

    private func chipText(_ chip: HintChip) -> some View {
        Text(verbatim: chip.text)
            .font(.system(.footnote, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(2)
            .minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("hint.text")
    }

    private func optionButton(_ option: HintChip.Option, index: Int, chip: HintChip) -> some View {
        // The first option is the hint's own action: a stronger light fill. Lime stays on Play, the
        // Grid's one prominent action (58-LG §2.3), so no option here is lime.
        let fill: Color = Color.studioText.opacity(index == 0 ? 0.18 : 0.10)
        return Button { act(option.action, chip: chip) } label: {
            Text(verbatim: option.title)
                .font(.system(.caption, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .foregroundStyle(.primary)
                .background(Capsule().fill(fill))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hint.option.\(index)")
    }

    private func dismissButton(_ chip: HintChip) -> some View {
        Button { putAway(chip) } label: {
            Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 44, height: 44)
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
        Button("Don't suggest this", systemImage: "hand.raised") { Luz.afterMenu { remember(chip.kind) } } // 85: the menu closes into the chip first
        Button("Turn off hints", systemImage: "lightbulb.slash") { Luz.afterMenu { hintsOff = true } }
    }

    private func act(_ action: HintChip.Action, chip: HintChip) {
        Luz.Haptics.selection()
        if case .dismiss = action { putAway(chip); return }
        let before = session.project.revision
        session.perform(action)
        guard session.project.revision != before else { return }
        let mark = session.project.revision
        done = mark
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if done == mark { done = nil }
        }
    }
    private func putAway(_ chip: HintChip) { withAnimation(Luz.Motion.snap) { _ = notNow.insert(chip.id) } }
    private func remember(_ kind: String) {
        var set = Set(dismissedStore.split(separator: "|").map(String.init)); set.insert(kind)
        dismissedStore = set.sorted().joined(separator: "|")
    }
}

/// 56 · Messages raised while a sheet is up are shown in the sheet (the studio's own alert
/// cannot appear over a sheet).
struct SheetMessageAlert: ViewModifier {
    @Bindable var session: Session
    func body(content: Content) -> some View {
        content.alert("La Grilla", isPresented: Binding(get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(LocalizedStringKey(session.message ?? ""))
        }
    }
}
