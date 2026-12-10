import SwiftUI
import MusicDomain

/// 57 · A sheet for the band: title, key, tempo and form, each part as rows of four bars with
/// chord symbols, notes per role from the backing (or written by Claude) and the transitions.
/// Shared as a PDF (A4, or Letter in the US) or MusicXML.
struct BandSheetView: View {
    @Bindable var session: Session
    @AppStorage("bandsheet.notes") private var includeNotes = true
    @AppStorage("bandsheet.lyrics") private var includeLyrics = true
    @State private var page = BandSheetPDF.Page.local
    /// Notes Claude wrote and the musician chose to use (only on this sheet, not in the song).
    @State private var notes: [Int: [BandRole: String]]?
    @State private var pending: [Int: [BandRole: String]]?
    @State private var request = AIRequest()
    @State private var settings = ClaudeSettings.load()

    private var layout: BandSheetLayout {
        BandSheet.make(session.project, notes: notes, includeNotes: includeNotes, includeLyrics: includeLyrics)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    options
                    if includeNotes { claudeNotes }
                    BandSheetPreview(layout: layout)
                }.padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            // 58: the share buttons float on a bar without its own fill.
            .safeAreaBar(edge: .bottom) { exportBar }
            .navigationTitle("Band sheet").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { session.sheet = nil }.accessibilityIdentifier("bandsheet.done") }
            }
        }
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request, offline: { writeOffline() })
        .onDisappear { request.cancel() }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Toggle("Notes for each player", isOn: $includeNotes).tint(.mint).frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("bandsheet.notes")
            Toggle("Lyrics", isOn: $includeLyrics).tint(.mint).frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("bandsheet.lyrics")
            StudioSegments(title: "Page", selection: $page, options: [(.a4, "A4"), (.letter, "Letter")], identifier: "bandsheet.page")
        }
    }

    /// Notes per player: from the backing at once, or written by Claude (previewed, then applied to this sheet only).
    @ViewBuilder private var claudeNotes: some View {
        AIRunControls(request: request, prefix: "bandsheet", claudeTitle: "Write role notes with Claude", claudeProfile: BandNotesTask.profile,
                      claudeFallback: AICost.free, claude: { writeNotes() })
        if notes != nil && request.phase == .idle {
            Button("Use notes from the backing") { notes = nil }
                .font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget)
                .accessibilityIdentifier("bandsheet.notes.reset")
        }
        AIResultPanel(session: session, request: request, offline: { writeOffline() },
                      apply: { _ in notes = pending; pending = nil; return true })
    }

    private var exportBar: some View {
        // While Claude's notes wait for Apply, that is the one prominent action.
        let pdfProminent = request.phase != .ready
        return VStack(spacing: StudioMetrics.micro) {
            HStack(spacing: StudioMetrics.tight) {
                Button { exportPDF() } label: { Label("Share PDF", systemImage: "doc.richtext").glassActionLabel(prominent: pdfProminent) }
                    .luzFloatingAction(prominent: pdfProminent).accessibilityIdentifier("bandsheet.share.pdf")
                Button { exportXML() } label: { Label("Share MusicXML", systemImage: "music.note.list").glassActionLabel(prominent: false) }
                    .luzFloatingAction().accessibilityIdentifier("bandsheet.share.xml")
            }
            Text("MusicXML opens in notation apps. Sounds are not included.").font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, StudioMetrics.standard).padding(.vertical, StudioMetrics.tight)
    }

    // MARK: Claude notes

    private func writeNotes() {
        guard ClaudeRunner.fixture || ClaudeTransport.isConfigured(settings) else { writeOffline(); return }
        let settings = settings
        request.start { @MainActor in
            let input = BandNotesTask.Input(project: session.project, language: ClaudeRunner.language,
                                            styleMemory: StyleMemoryStore.shared.summaryForRequests, variation: request.variation)
            return preview(try await ClaudeRunner.run(BandNotesTask.self, input: input, settings: settings))
        }
    }

    private func writeOffline() {
        do {
            guard let outcome = try ClaudeRunner.offline(BandNotesTask.self, input: BandNotesTask.Input(project: session.project, language: ClaudeRunner.language)) else { return }
            request.show(preview(outcome))
        } catch { session.message = error.localizedDescription }
    }

    private func preview(_ outcome: ClaudeOutcome<[Int: [BandRole: String]]>) -> AIPreviewModel {
        pending = outcome.result.output
        let rows = outcome.result.output.keys.sorted().flatMap { part -> [String] in
            let name = session.project.sections.indices.contains(part) ? session.project.sections[part].name : ""
            return BandRole.allCases.compactMap { role -> String? in
                guard let text = outcome.result.output[part]?[role] else { return nil }
                return String(format: NSLocalizedString("%@ · %@: %@", comment: "Band sheet"), name, NSLocalizedString(role.title, comment: "Band role"), text)
            }
        }
        return AIPreviewModel(title: NSLocalizedString("Band sheet", comment: "Band sheet"), explanation: outcome.result.explanation,
                              costLine: AIPreviewModel.cost(outcome.source, usage: outcome.usage), repairs: outcome.result.repairs,
                              variants: [AIVariant(label: "A", candidate: nil, rows: Array(rows.prefix(24)))], baseRevision: outcome.result.baseRevision)
    }

    // MARK: Export

    private var fileName: String {
        let cleaned = session.project.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String((cleaned.isEmpty ? NSLocalizedString("Band sheet", comment: "Band sheet") : cleaned).prefix(80))
    }

    private func exportPDF() { share(BandSheetPDF.render(layout, page: page), extension: "pdf") }
    private func exportXML() { share(MusicXMLExporter.data(session.project), extension: "musicxml") }

    /// Writes the file to a temporary folder and hands it to the share sheet as the sheet closes.
    private func share(_ data: Data, extension ext: String) {
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BandSheet-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(fileName).appendingPathExtension(ext)
            try data.write(to: url, options: .atomic)
            session.endHarmonyPreview()
            session.exportedURL = url
            session.sheet = nil
            Luz.Haptics.success()
        } catch {
            session.message = error.localizedDescription
        }
    }
}

/// The sheet as it will print: header, form, then each part's rows of bars.
private struct BandSheetPreview: View {
    let layout: BandSheetLayout

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: layout.header.title).font(.title3.weight(.semibold))
                Text(verbatim: String(format: NSLocalizedString("%@ · ♩ = %d", comment: "Band sheet"), layout.header.key, layout.header.tempo)).font(.subheadline)
                Text(verbatim: layout.header.form).font(.caption).foregroundStyle(Color.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("bandsheet.header")
            ForEach(layout.parts, id: \.index) { part in BandSheetPartView(part: part) }
        }
        .padding(14)
        .modifier(StudioSurface())
    }
}

private struct BandSheetPartView: View {
    let part: BandSheetLayout.Part

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: part.name).font(.subheadline.weight(.semibold))
                Text(verbatim: String.localizedStringWithFormat(NSLocalizedString("%lld bars", comment: "Band sheet"), part.bars)).font(.caption).foregroundStyle(Color.muted)
                Spacer()
                if let transition = part.transition { Text(verbatim: transition).font(.caption.italic()).foregroundStyle(Color.muted).lineLimit(2) }
            }
            ForEach(Array(part.rows.enumerated()), id: \.offset) { _, row in rowView(row) }
            if !part.notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(part.notes, id: \.role) { note in
                        Text(verbatim: String(format: NSLocalizedString("%@: %@", comment: "Band sheet role note"), NSLocalizedString(note.role.title, comment: "Band role"), note.text))
                            .font(.caption)
                    }
                }
            }
            ForEach(Array(part.lyrics.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line).font(.caption.italic())
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bandsheet.part.\(part.index)")
    }

    private func rowView(_ row: BandSheetLayout.Row) -> some View {
        HStack(spacing: 0) {
            ForEach(row.bars, id: \.number) { bar in barCell(bar) }
            if row.bars.count < BandSheet.barsPerRow {
                ForEach(row.bars.count..<BandSheet.barsPerRow, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, minHeight: 40) }
            }
        }
    }

    private func barCell(_ bar: BandSheetLayout.Bar) -> some View {
        ZStack(alignment: .topLeading) {
            Text(verbatim: bar.chords.isEmpty ? "–" : bar.chords.joined(separator: " "))
                .font(.system(.subheadline, design: .rounded, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 40)
            Text(verbatim: "\(bar.number)").font(.caption2.monospacedDigit()).foregroundStyle(Color.muted).padding(.leading, 3)
        }
        .overlay { Rectangle().strokeBorder(Color.outline, lineWidth: 0.75) }
        .accessibilityElement(children: .combine)
    }
}
