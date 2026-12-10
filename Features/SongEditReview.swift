import SwiftUI
import MusicDomain

/// Build 45 review of an edit described in words: the parsed operations, the
/// parts that stay as they are, highlighted score cells, problems with their
/// fragment, choices for an ambiguous target, A/B from one place and Apply.
struct SongEditReview: View {
    @Bindable var session: Session
    let plan: SongEditPlan
    let source: Project
    let candidate: Project?
    let choose: (Int) -> Void
    let recalculate: () -> Void
    let apply: () -> Void
    /// U5: Discard closes the plan without changing the song.
    var discard: (() -> Void)? = nil
    /// 65: offered when the plan would change nothing you can hear.
    var askClaude: (() -> Void)? = nil
    @State private var previewB = false

    private var stale: Bool { session.project.id != plan.projectID || session.project.revision != plan.baseRevision }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SmallHeading(text: "EDIT PLAN")
            Text("Built locally from your words. Nothing changes until you apply.")
                .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("assistant.edit.provenance")
            ForEach(Array(plan.operations.enumerated()), id: \.offset) { index, op in
                Label(op.summary(in: source), systemImage: icon(op.kind))
                    .font(.subheadline).padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(StudioSurface())
                    .accessibilityIdentifier("assistant.edit.op.\(index)")
            }
            if !keptNames.isEmpty {
                Label(String(format: NSLocalizedString("Kept unchanged: %@", comment: "Song edit"), keptNames.joined(separator: ", ")), systemImage: "lock")
                    .font(.caption).foregroundStyle(Color.mint).accessibilityIdentifier("assistant.edit.protected")
            }
            ForEach(Array(plan.problems.enumerated()), id: \.offset) { index, problem in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "«\(problem.fragment)»").font(.callout.weight(.semibold)).foregroundStyle(Color.record)
                    Text(LocalizedStringKey(reason(problem.reason))).font(.caption).foregroundStyle(Color.muted)
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(StudioSurface())
                    .accessibilityElement(children: .combine).accessibilityIdentifier("assistant.edit.problem.\(index)")
            }
            if !plan.problems.isEmpty {
                Text("Your text is kept as a draft. Change the highlighted part and review again.")
                    .font(.caption).foregroundStyle(Color.muted)
            }
            if plan.needsClarification {
                Text("Which one do you mean?").font(.subheadline.weight(.semibold))
                ForEach(Array(plan.choices.enumerated()), id: \.offset) { index, choice in
                    Button { choose(index) } label: {
                        Text(verbatim: choice.label).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("assistant.edit.choice.\(index)")
                }
            }
            if plan.isApplicable, let candidate, !SongEditDiff.audible(before: source, after: candidate) {
                // 65: a plan that changes nothing you can hear is not offered to apply («Слышимых изменений нет»).
                silentPlan
            } else if plan.isApplicable, let candidate {
                ScoreCells(project: source, cells: Set(plan.affectedCells(in: source)))
                diffSummary(candidate)
                if stale {
                    Label("The project changed after this plan was made.", systemImage: "exclamationmark.arrow.circlepath")
                        .font(.caption).foregroundStyle(Color.studioText)
                    Button("Recalculate", action: recalculate).buttonStyle(StudioActionStyle(prominent: false))
                        .accessibilityIdentifier("assistant.edit.recalculate")
                } else {
                    // U5: the same Listen → Apply → Discard block as every proposal screen.
                    ABAuditionBar(playing: session.harmonyPreview ? previewB : nil,
                                  caption: Text(String(format: NSLocalizedString("Both versions play bars %d–%d at the same level.", comment: "Song edit audition"), window.lowerBound / barTicks + 1, window.upperBound / barTicks)),
                                  playA: { previewB = false; audition(source) },
                                  playB: { previewB = true; audition(candidate) },
                                  stop: { session.endHarmonyPreview() },
                                  apply: apply,
                                  discard: discard.map { action in { session.endHarmonyPreview(); action() } },
                                  captionIdentifier: "assistant.edit.window")
                }
            }
        }
    }

    private var silentPlan: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Label("Nothing would change in these bars. Reword the request or ask Claude.", systemImage: "speaker.slash")
                .font(.callout).foregroundStyle(Color.studioText).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("assistant.edit.silent")
            HStack {
                if let askClaude {
                    Button(action: askClaude) { Label("Ask Claude", systemImage: "sparkles") }
                        .buttonStyle(StudioActionStyle()).accessibilityIdentifier("assistant.edit.ask-claude")
                }
                if let discard {
                    Button("Discard") { session.endHarmonyPreview(); discard() }
                        .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("assistant.edit.discard")
                }
            }
        }
    }

    private var keptNames: [String] {
        var names = plan.protectedTracks.compactMap { id in source.tracks.first { $0.id == id }?.displayName }
        for kept in plan.protectedPads {
            names += (kept.pads ?? []).map { NSLocalizedString(Compiler.padNames[$0], comment: "Drum pad") }
        }
        return names
    }

    /// From the bar before the first change to one bar after the last, so a
    /// fill is heard together with the section boundary it leads into.
    private var window: Range<Int> {
        let edited = plan.operations.flatMap { ($0.kind == .fill || $0.kind == .stopBreak) ? [$0.bars.upperBound - 1] : $0.editedBars }
        let lower = max(0, (edited.min() ?? 0) - 1), upper = min(source.length / barTicks, (edited.max() ?? 0) + 2)
        return lower * barTicks..<max(lower + 1, upper) * barTicks
    }

    private func audition(_ project: Project) {
        guard let section = project.sections.first(where: { $0.start <= window.lowerBound && $0.start + $0.length > window.lowerBound }) else { return }
        session.previewAssistant(project, wholeSong: false, sectionID: section.id, rangeOverride: window, loopOverride: true)
    }

    private func diffSummary(_ candidate: Project) -> some View {
        let rows: [String] = Self.differenceRows(source: source, candidate: candidate)
        return VStack(alignment: .leading, spacing: 4) {
            SmallHeading(text: "MIDI DIFFERENCE")
            if rows.isEmpty { Text("No audible change.").font(.caption).foregroundStyle(Color.studioText) }
            ForEach(rows, id: \.self) { Text(verbatim: $0).font(.caption.monospaced()) }
        }.accessibilityElement(children: .combine).accessibilityIdentifier("assistant.edit.diff")
    }

    static func differenceRows(source: Project, candidate: Project) -> [String] {
        let diff = SongEditDiff(before: source, after: candidate)
        let format = NSLocalizedString("%@: +%lld / −%lld notes", comment: "Song edit MIDI difference")
        var rows: [String] = []
        for track in candidate.tracks {
            let events = diff.events(on: track.id)
            let added: Int = events.added.count
            let removed: Int = events.removed.count
            if added == 0 && removed == 0 { continue }
            rows.append(String(format: format, track.displayName, Int64(added), Int64(removed)))
        }
        return rows
    }

    private func icon(_ kind: SongEditOperation.Kind) -> String {
        switch kind {
        case .remove: "minus.circle"
        case .fill: "drum"
        case .denser: "plus.circle"
        case .sparser: "circle.dotted"
        case .arpeggiate: "arrow.up.and.down.text.horizontal"
        case .hook: "music.quarternote.3"
        case .stopBreak: "pause.circle"
        case .humanize: "hand.raised"
        case .swing: "metronome"
        case .scaleShift: "arrow.up.arrow.down"
        case .bassFromKick: "waveform.path"
        case .reharmonize: "pianokeys"
        case .duplicateSection: "plus.square.on.square"
        case .delay: "clock.arrow.circlepath"
        case .fadeIn: "speaker.wave.1"
        case .fadeOut: "speaker.slash"
        case .darker: "moon"
        case .brighter: "sun.max"
        case .tension: "arrow.up.forward"
        }
    }

    private func reason(_ reason: SongEditProblem.Reason) -> String {
        switch reason {
        case .unsupported: "This part of the request is not supported yet."
        case .contradiction: "This keeps and changes the same part. Choose one."
        case .missing: "This part, section or bar is not in the song."
        case .noBarBefore: "There is no bar before the start of the song."
        case .derivedBass: "The bass is built from the chords, so this would change the bass you asked to keep."
        case .trackLimit: "A project can contain up to eight tracks."
        case .silent: "This part does not play there, so nothing would change."
        }
    }
}

/// Track × section overview with the cells the plan touches highlighted.
private struct ScoreCells: View {
    let project: Project
    let cells: Set<SongEditCell>
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SmallHeading(text: "AFFECTED CELLS")
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3) {
                    ScoreHeaderRow(sections: project.sections)
                    ForEach(project.tracks) { track in
                        ScoreTrackRow(name: track.displayName, trackID: track.id, sections: project.sections, cells: cells)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Affected cells")
        .accessibilityValue(Text(verbatim: description))
        .accessibilityIdentifier("assistant.edit.cells")
    }
    private var description: String {
        project.tracks.compactMap { track in
            let names = project.sections.filter { cells.contains(SongEditCell(trackID: track.id, sectionID: $0.id)) }.map(\.name)
            return names.isEmpty ? nil : "\(track.displayName): \(names.joined(separator: ", "))"
        }.joined(separator: "; ")
    }
}

private func scoreCellWidth(_ section: MusicDomain.Section) -> CGFloat {
    max(28, CGFloat(section.length / barTicks) * 12)
}

private struct ScoreHeaderRow: View {
    let sections: [MusicDomain.Section]
    var body: some View {
        HStack(spacing: 3) {
            Color.clear.frame(width: 64, height: 12)
            ForEach(sections) { section in
                Text(verbatim: section.name).font(.caption2).foregroundStyle(Color.muted).lineLimit(1)
                    .frame(width: scoreCellWidth(section))
            }
        }
    }
}

private struct ScoreTrackRow: View {
    let name: String
    let trackID: UUID
    let sections: [MusicDomain.Section]
    let cells: Set<SongEditCell>
    var body: some View {
        HStack(spacing: 3) {
            Text(verbatim: name).font(.caption2).lineLimit(1).frame(width: 64, alignment: .leading)
            ForEach(sections) { section in
                ScoreCell(highlighted: cells.contains(SongEditCell(trackID: trackID, sectionID: section.id)), width: scoreCellWidth(section))
            }
        }
    }
}

private struct ScoreCell: View {
    let highlighted: Bool
    let width: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius:3,style:.continuous)
            .fill(highlighted ? Color.mint : Color.raised.opacity(0.6))
            .frame(width: width, height: 14)
    }
}

// MARK: - 59 · Instruments in the edit's review

/// "Instruments" in the review of an edit (BUILD59_DESIGN §6): one chip per track whose instrument
/// the edit chooses (group C's `setInstrument` / `setKit`, from Claude or the words this iPhone
/// knows), "Chords → String ensemble" with the instrument's tier badge. Tapping a chip swaps the
/// instrument (the browser in pick mode, or another recorded kit) or removes that change; `revise`
/// recomputes the preview with the edited actions. An id the catalog lacks shows its repair line.
struct InstrumentChangeChips: View {
    let session: Session
    let source: Project
    /// Every action of the edit, in order; only the instrument ones get a chip.
    let actions: [SongAction]
    let revise: ([SongAction]) -> Void
    @State private var swapping: Int? = nil

    private var chips: [(index: Int, action: SongAction)] {
        actions.enumerated().filter { $0.element.isInstrument }.map { ($0.offset, $0.element) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(text: "Instruments")
            ChipFlow(spacing: StudioMetrics.tight) {
                ForEach(Array(chips.enumerated()), id: \.offset) { number, chip in
                    chipMenu(chip.index, action: chip.action, number: number)
                }
            }
            ForEach(Array(SongActionResolver.instrumentRepairs(chips.map(\.action), in: source).enumerated()), id: \.offset) { number, line in
                Text(verbatim: line).font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("assistant.edit.instrument-repair.\(number)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("assistant.edit.instruments")
        .sheet(isPresented: Binding(get: { swapping != nil }, set: { shown in if !shown { swapping = nil } })) {
            NavigationStack {
                InstrumentBrowser(session: session, mode: .pick, onPick: { id in swap(to: id) }, onFinish: { swapping = nil })
            }
        }
    }

    private func chipMenu(_ index: Int, action: SongAction, number: Int) -> some View {
        Menu {
            if isKit(action) {
                ForEach(InstrumentCatalog.all.filter { $0.isKit && $0.id != chosen(action)?.id }) { kit in
                    Button(InstrumentNames.title(kit)) { replace(index, with: kit.id) }
                }
            } else {
                Button("Choose another sound…") { swapping = index }
            }
            Button("Remove", role: .destructive) { remove(index) }.disabled(actions.count < 2)
        } label: {
            chipLabel(action)
        }
        .accessibilityIdentifier("assistant.edit.instrument.\(number)")
    }

    private func chipLabel(_ action: SongAction) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: action.describe(in: source)).font(.subheadline).foregroundStyle(Color.studioText).lineLimit(2)
            if let entry = chosen(action) { TierBadge(state: InstrumentLibrary.shared.badge(entry)) }
        }
        .padding(.horizontal, StudioMetrics.compact)
        .frame(minHeight: StudioMetrics.hitTarget)
        .background(Color.raised, in: Capsule())
    }

    /// The catalog instrument an action ends up with (its id, or the repair the resolver applies).
    private func chosen(_ action: SongAction) -> InstrumentEntry? { action.instrumentEntry(in: source) }

    private func isKit(_ action: SongAction) -> Bool { chosen(action)?.isKit == true }

    private func swap(to id: String) {
        guard let index = swapping else { return }
        replace(index, with: id)
    }

    private func replace(_ index: Int, with id: String) {
        guard actions.indices.contains(index) else { return }
        var edited = actions
        if let named = edited[index].instrumentValue {
            edited[index].value = named.track + " " + id
        } else {
            edited[index].value = id
        }
        revise(edited)
    }

    private func remove(_ index: Int) {
        guard actions.indices.contains(index), actions.count > 1 else { return }
        var edited = actions
        edited.remove(at: index)
        revise(edited)
    }
}
