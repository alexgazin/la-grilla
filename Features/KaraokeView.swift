import SwiftUI
import AudioDSP
import MusicDomain

/// 61 · Karaoke (BUILD61_DESIGN §1.8; group P owns this file): solid like Perform (no glass, no blur), the current
/// line large, "Vocals: Off · Quiet · As is" through `Session.practiceOverlay`, the transport, lyrics fitted to the
/// vocal stem. `Session.Sheet.karaoke` (solid chrome in `StudioView.sheetView`).
///
/// Everything plays through the studio transport (`PracticeTransport`): the whole song loops, the vocals' gain is a
/// runtime overlay, "Shift for your voice" is the render front's transpose. Only the small lines view and the scrubber
/// read the transport's tick. "Fit" runs the 59 melody analysis on the vocal stem and lays the parts' syllables on the
/// sung notes (build 60's words under notes): one edit adds the muted "Vocals as notes" track, one Undo removes it.
struct KaraokeView: View {
    let session: Session
    @State private var transport: PracticeTransport?
    @State private var aligner = KaraokeAligner()
    @AppStorage("karaoke.textSize") private var textSize = 0
    @AppStorage("karaoke.readAloud") private var readAloud = false
    @Environment(\.verticalSizeClass) private var verticalSize

    private var lines: [KaraokeLine] { KaraokeLyrics.lines(session.project) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if verticalSize == .compact {
                HStack(spacing: 0) {
                    lyricsArea.frame(maxWidth: .infinity)
                    panel.frame(width: 300)
                }
            } else {
                lyricsArea.frame(maxHeight: .infinity)
                panel
            }
        }
        .background(Color.ink)
        .onAppear { start() }
        .onDisappear { transport?.end() }
        .task { await keepFront() }
    }

    // MARK: Lifecycle

    private func start() {
        guard transport == nil else { return }
        let karaoke = PracticeTransport(session: session, loop: PracticeLoop.whole(session.project))
        transport = karaoke
        karaoke.begin()
    }

    private func keepFront() async {
        while !Task.isCancelled {
            transport?.pushFront()
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func close() {
        transport?.end()
        session.sheet = nil
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: StudioMetrics.tight) {
            // 66 · HIG: the standard Close symbol on the leading side, never a lone Done.
            SheetCloseButton(id: "karaoke.close") { close() }
                .font(StudioTypography.action).frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
            Text(verbatim: session.project.name).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
            textMenu
        }
        .padding(.horizontal, StudioMetrics.standard)
        .frame(height: 52)
        .background(Color.panel)
    }

    private var textMenu: some View {
        Menu {
            Picker(StemsCopy.text("Text size"), selection: Binding(get: { textSize }, set: { value in textSize = value })) {
                Text(verbatim: StemsCopy.text("Normal")).tag(0)
                Text(verbatim: StemsCopy.text("Large")).tag(1)
                Text(verbatim: StemsCopy.text("Huge")).tag(2)
            }
            Toggle(StemsCopy.text("Read lines aloud"), isOn: Binding(get: { readAloud }, set: { value in readAloud = value }))
        } label: {
            Text(verbatim: "Aa").font(StudioTypography.action).frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
        }
        .accessibilityLabel(Text(verbatim: StemsCopy.text("Text size")))
        .accessibilityIdentifier("karaoke.text-size")
    }

    // MARK: Lyrics

    @ViewBuilder private var lyricsArea: some View {
        let all = self.lines
        let state = KaraokeLyrics.state(all)
        VStack(spacing: StudioMetrics.standard) {
            if state == .empty {
                emptyState
            } else {
                if state == .untimed { syncNotice }
                if let transport { KaraokeLinesView(transport: transport, lines: all, textSize: textSize, readAloud: readAloud) }
                if state == .timed, let summary = aligner.summary {
                    Text(verbatim: summary).font(.caption).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                        .accessibilityIdentifier("karaoke.aligned")
                }
            }
        }
        .padding(24)
    }

    private var emptyState: some View {
        VStack(spacing: StudioMetrics.standard) {
            LuzEmptyState(symbol: "text.quote", title: StemsCopy.key("No lyrics yet"),
                          detail: StemsCopy.key("Paste or type them: La Grilla doesn't look lyrics up online."), art: "empty-lyrics")
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("karaoke.empty")
            Button(StemsCopy.text("Add lyrics")) { addLyrics() }
                .buttonStyle(StudioActionStyle(prominent: false)).frame(maxWidth: 280)
                .accessibilityIdentifier("karaoke.add-lyrics")
        }
        .frame(maxHeight: .infinity)
    }

    private func addLyrics() {
        transport?.end()
        session.sheet = .lyrics
    }

    @ViewBuilder private var syncNotice: some View {
        if aligner.running {
            KaraokeListening(caption: StemsCopy.format("Listening to the vocals… %@%%", String(Int((aligner.progress * 100).rounded()))))
                .accessibilityIdentifier("karaoke.aligning")
        } else if KaraokeAlignment.vocalTake(session.project) != nil {
            PracticeNotice(text: StemsCopy.text("Lines aren't timed. Fit them to the vocal stem?"), action: StemsCopy.text("Fit"), identifier: "karaoke.align") { align() }
                .accessibilityIdentifier("karaoke.sync-notice")
        }
    }

    private func align() {
        let project = session.project
        guard let take = KaraokeAlignment.vocalTake(project), let record = project.audioAssets?.first(where: { $0.id == take.assetID }) else { return }
        aligner.start()
        let model = self.aligner, current = self.session
        Task {
            let found = await KaraokeAligner.analyse(record, session: current, aligner: model)
            model.finish(found, origin: take.origin, session: current, projectID: project.id)
        }
    }

    // MARK: Panel

    private var panel: some View {
        VStack(spacing: 14) {
            if let transport { KaraokeScrubber(transport: transport) }
            if let transport { vocalsSegments(transport) }
            transportRow
            Button { record() } label: {
                Label(StemsCopy.text("Sing and record"), systemImage: "mic.fill").font(StudioTypography.action)
                    .frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget)
            }
            .buttonStyle(StudioActionStyle(color: .record, prominent: false))
            .accessibilityIdentifier("karaoke.record")
        }
        .padding(StudioMetrics.standard)
        .background(Color.panel)
        .overlay(alignment: .top) { Rectangle().fill(Color.outline).frame(height: 0.75) }
    }

    private func vocalsSegments(_ transport: PracticeTransport) -> some View {
        StudioSegments(title: StemsCopy.key("Vocals"), selection: Binding(get: { transport.vocals }, set: { value in setVocals(value) }),
                       options: [(KaraokeVocals.off, StemsCopy.key("Off")), (KaraokeVocals.quiet, StemsCopy.key("Quiet")), (KaraokeVocals.asIs, StemsCopy.key("As is"))],
                       identifier: "karaoke.voice")
    }

    private func setVocals(_ value: KaraokeVocals) {
        guard let transport else { return }
        transport.vocals = value
        transport.apply()
    }

    private var transportRow: some View {
        HStack(spacing: StudioMetrics.standard) {
            Button(StemsCopy.text("−10 s")) { jump(-10) }
                .font(StudioTypography.action).frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
                .accessibilityIdentifier("karaoke.back")
            LuzPlayKey(playing: transport?.playing ?? false) { togglePlay() }
                .accessibilityIdentifier("karaoke.play")
            Button(StemsCopy.text("+10 s")) { jump(10) }
                .font(StudioTypography.action).frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
                .accessibilityIdentifier("karaoke.forward")
            keyStepper
        }
    }

    private var keyStepper: some View {
        VStack(alignment: .leading, spacing: 2) {
            Stepper(value: Binding(get: { transport?.settings.semitones ?? 0 }, set: { value in setKey(value) }), in: PracticeSpeed.karaokeSemitones) {
                Text(verbatim: keyText).font(StudioTypography.action.monospacedDigit())
            }
            .frame(minHeight: StudioMetrics.hitTarget)
            .accessibilityIdentifier("karaoke.key")
            Text(verbatim: StemsCopy.text("Shift for your voice")).font(StudioTypography.detail).foregroundStyle(Color.muted).lineLimit(2)
        }
    }

    private var keyText: String {
        let value = transport?.settings.semitones ?? 0
        return value == 0 ? "0" : String(format: "%+d", value)
    }

    private func setKey(_ value: Int) {
        guard let transport else { return }
        transport.settings.semitones = max(PracticeSpeed.karaokeSemitones.lowerBound, min(PracticeSpeed.karaokeSemitones.upperBound, value))
        transport.pushFront()
    }

    private func togglePlay() {
        guard let transport else { return }
        if transport.playing { transport.togglePlay(); return }
        let heard = Int(transport.heard)
        transport.play(from: heard >= session.project.length - ppq ? 0 : heard)
    }

    private func jump(_ seconds: Double) {
        guard let transport else { return }
        let ticks = AudioTrackEditing.ticks(seconds: abs(seconds), bpm: session.project.bpm)
        transport.seek(Int(transport.heard) + (seconds < 0 ? -ticks : ticks))
    }

    private func record() {
        transport?.end()
        session.sheet = nil
        session.openVocalStudio(arm: true)
    }
}

/// 61 · The karaoke alignment's progress and result (design §1.8 "Fit").
@MainActor @Observable final class KaraokeAligner {
    var running = false
    var progress = 0.0
    var summary: String?

    func start() { running = true; progress = 0; summary = nil }

    /// The vocal stem's sung notes: the fixture's under `--stems-fixture`, else the 59 melody analysis of its take.
    static func analyse(_ record: AudioAssetRecord, session: Session, aligner: KaraokeAligner) async -> (notes: [SungNote], frames: VoiceTakeFrames?)? {
        if Build61Launch.current.stemsFixture != nil { return (KaraokeAlignment.fixtureNotes(session.project), nil) }
        guard let audio = await VoiceTakeAnalysis.audio(record, session: session), audio.frames > 0 else { return nil }
        let seconds = Double(audio.frames) / max(1, audio.rate), id = record.id
        let report: @Sendable (Double) -> Void = { done in Task { @MainActor in aligner.progress = min(0.99, done / max(1, seconds)) } }
        let result = await Task.detached(priority: .userInitiated) { VoiceTakeAnalyzer.analyze(audio.mono, rate: audio.rate, assetID: id, progress: report) }.value
        return result.map { ($0.notes, $0.frames) }
    }

    /// Writes the alignment as one edit (one Undo) and says how it went.
    func finish(_ found: (notes: [SungNote], frames: VoiceTakeFrames?)?, origin: Double, session: Session, projectID: UUID) {
        running = false
        guard session.project.id == projectID else { return }
        guard let found, !found.notes.isEmpty else {
            session.showToast(StemsCopy.text("There's hardly any voice; it sounds like an instrumental. The Vocals track is quiet."))
            return
        }
        var aligned = session.project
        do {
            let report = try KaraokeAlignment.apply(notes: found.notes, frames: found.frames, origin: origin, name: StemsCopy.text("Vocals as notes"), to: &aligned)
            let result = aligned
            session.edit { project in project = result }
            let text = StemsCopy.format("Fitted %@ of %@ syllables. Check the marked lines.", String(report.fitted), String(report.total))
            summary = text
            session.showToast(text)
        } catch KaraokeAlignment.Failure.tooManyTracks {
            session.message = MusicError.trackLimit.localizedDescription
        } catch {
            session.showToast(StemsCopy.text("There's hardly any voice; it sounds like an instrumental. The Vocals track is quiet."))
        }
    }
}

/// 61 · The lines (design §1.8 item 2): the previous line muted, the current one large with the sung syllable in lime,
/// the next two muted, the part's name above. The only view besides the scrubber that reads the transport's tick.
struct KaraokeLinesView: View {
    let transport: PracticeTransport
    let lines: [KaraokeLine]
    let textSize: Int
    let readAloud: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var announced: Date = .distantPast
    @State private var lastLine: Int?

    private var reduceMotion: Bool { systemReduceMotion || Build61Launch.current.reduceMotion }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 20)) { _ in
            let tick = transport.heard
            let index = KaraokeLyrics.current(lines, at: tick) ?? 0
            content(index: index, tick: tick)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: index)
                .onChange(of: index) { _, value in announce(value) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func content(index: Int, tick: Double) -> some View {
        VStack(spacing: 14) {
            if lines.indices.contains(index) { SmallHeading(verbatim: lines[index].section) }
            if index > 0 { Text(verbatim: lines[index - 1].text).font(.title3).foregroundStyle(Color.muted.opacity(0.6)).multilineTextAlignment(.center) }
            if lines.indices.contains(index) { current(lines[index], tick: tick) }
            ForEach(Array(lines.dropFirst(index + 1).prefix(2))) { line in
                Text(verbatim: line.text).font(.title3).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var currentFont: Font {
        switch textSize {
        case 1: .largeTitle.weight(.semibold).width(.expanded)
        case 2: .system(size: 40, weight: .semibold).width(.expanded)
        default: .title.weight(.semibold).width(.expanded)
        }
    }

    private func current(_ line: KaraokeLine, tick: Double) -> some View {
        Text(highlighted(line, tick: tick))
            .font(currentFont)
            .multilineTextAlignment(.center)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: line.text))
            .accessibilityAction(named: Text(verbatim: StemsCopy.text("Read the line"))) { AccessibilityNotification.Announcement(line.text).post() }
            .accessibilityIdentifier("karaoke.line")
    }

    /// The line with the sung syllable in lime with a 3 pt underline; unsure lines get a dotted ivory underline.
    private func highlighted(_ line: KaraokeLine, tick: Double) -> AttributedString {
        var text = AttributedString(line.text)
        text.foregroundColor = Color.studioText
        if line.unsure { text.underlineStyle = Text.LineStyle(pattern: .dot, color: Color.studioText) }
        guard let index = KaraokeLyrics.syllable(line, at: tick), let range = line.syllables[index].characters else { return text }
        let characters = text.characters
        guard range.upperBound <= characters.count else { return text }
        let lower = characters.index(characters.startIndex, offsetBy: range.lowerBound), upper = characters.index(characters.startIndex, offsetBy: range.upperBound)
        text[lower..<upper].foregroundColor = Color.mint
        text[lower..<upper].underlineStyle = Text.LineStyle(pattern: .solid, color: Color.mint)
        return text
    }

    /// Line changes are read at most every 4 s, and only with "Read lines aloud" on (design §1.8 VoiceOver).
    private func announce(_ index: Int) {
        guard readAloud, index != lastLine, lines.indices.contains(index), Date().timeIntervalSince(announced) >= 4 else { return }
        lastLine = index
        announced = Date()
        AccessibilityNotification.Announcement(lines[index].text).post()
    }
}

/// 61 · The position row: "1:12" · the scrubber · "3:42" (reads the tick; a drag seeks when it ends).
struct KaraokeScrubber: View {
    let transport: PracticeTransport
    @State private var dragging: Double?

    private var length: Int { max(1, transport.session.project.length) }
    private var bpm: Double { transport.session.project.bpm }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 10)) { _ in
            let position = dragging ?? min(Double(length), max(0, transport.heard))
            HStack(spacing: StudioMetrics.tight) {
                Text(verbatim: PracticeLoop.time(Int(position), bpm: bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                Slider(value: Binding(get: { position }, set: { value in dragging = value }), in: 0...Double(length), onEditingChanged: { editing in
                    if !editing, let target = dragging { transport.seek(Int(target)); dragging = nil }
                })
                .accessibilityIdentifier("karaoke.scrub")
                Text(verbatim: PracticeLoop.time(length, bpm: bpm)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
            }
        }
    }
}

/// 61 · "Listening to the vocals… 30%" (design §1.8 "Fitting"): the skeleton's rows with the caption as text.
struct KaraokeListening: View {
    let caption: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<2, id: \.self) { row in
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.raised)
                    .frame(maxWidth: row == 1 ? 180 : .infinity, minHeight: 14, maxHeight: 14)
            }
            Text(verbatim: caption).font(.caption).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(glow ? 1 : 0.55)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: glow)
        .onAppear { glow = !reduceMotion }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: caption))
    }
}
