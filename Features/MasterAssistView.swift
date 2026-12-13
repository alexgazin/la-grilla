import SwiftUI
import MusicDomain
import AudioDSP

/// 61 · Mastering 2.0 (design §5; I15's "Prepare for release" grown up). Where the song is going (Streaming, Apple
/// Music, Club, Podcast), four meters, glue, width and character in plain words, an A/B at equal loudness and one
/// Apply that a single Undo takes back. "Measure the whole song" renders the song twice offline; every target and
/// control after that re-runs only the master stage over the measured input (`MasteringPlanner`), so changing your
/// mind costs a second, not a render. Listening plays the song through the kernel's own stage, exactly what the
/// export writes. Content is matte; glass only on the floating bottom bar (one lime action: Apply).
struct MasterAssistView: View {
    @Bindable var session: Session
    @State private var model = MasteringModel()
    @AppStorage(InterfacePreferences.featureLevelKey) private var featureLevel = FeatureLevel.full.rawValue
    @AppStorage("master.hero-seen") private var heroSeen = false
    @State private var showHero = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var simple: Bool { Build61Launch.current.featureLevel == "simple" || FeatureLevel(rawValue: featureLevel) == .simple }

    var body: some View {
        NavigationStack {
            ScrollView {
                content.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
            }
            .background(Color.ink)
            .safeAreaBar(edge: .bottom) { bottomBar }
            .navigationTitle(Text(verbatim: MasterCopy.text("Mastering")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton(id: "master.close") { model.stop(session); session.sheet = nil }
                }
            }
        }
        .tint(.mint)
        .onAppear {
            showHero = !heroSeen
            heroSeen = true
            model.open(session)
        }
        .onDisappear { model.stop(session); model.close() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showHero { ArtPlate(asset: "master-hero", height: 120) }
            MasterTargetGrid(selected: model.setting.target) { target in model.choose(target) }
            if model.setting.target == .podcast {
                Text(verbatim: MasterCopy.text("For speech, loudness is measured over the whole recording. Music beds sit a little under the voice; that's normal."))
                    .font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            meters
            measureRow
            if simple && !model.showMore { gainOnly } else { MasterControls(model: model, session: session) }
            if simple && !model.showMore { showMoreButton }
            MasterCompare(model: model, session: session)
            advice
            Text(verbatim: MasterCopy.text("One Undo brings the previous master back. Exports sound the same."))
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Meters (live at 30 Hz while listening, else the measurement)

    @ViewBuilder private var meters: some View {
        if model.playing != nil {
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                LoudnessMeterStack(values: model.meterValues(live: liveMeter()))
            }
        } else {
            LoudnessMeterStack(values: model.meterValues(live: nil))
        }
    }

    private func liveMeter() -> LGMaster2Meter? {
        session.audio.withKernel { (kernel) -> LGMaster2Meter? in
            var meter = LGMaster2Meter()
            return lg_master2_meter(kernel, &meter) == 1 ? meter : nil
        } ?? nil
    }

    @ViewBuilder private var measureRow: some View {
        if model.measuring {
            LoadingSkeleton(rows: 2, caption: LocalizedStringKey(MasterCopy.format("Listening to the whole song… %@%%", "\(Int((model.progress * 100).rounded()))")))
                .accessibilityIdentifier("master.measuring")
        } else {
            let again = model.source != nil || model.stored != nil
            Button { model.measure(session) } label: {
                Label { Text(verbatim: MasterCopy.text(again ? "Measure again" : "Measure the whole song")) } icon: { Image(systemName: "gauge.with.dots.needle.67percent") }
                    .frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
            }
            .buttonStyle(StudioActionStyle(prominent: false))
            .disabled(session.recording || session.armed)
            .accessibilityIdentifier("master.measure")
            if let line = model.resultLine {
                Text(verbatim: line).font(.footnote.monospacedDigit()).foregroundStyle(Color.studioText)
                    .accessibilityIdentifier("master.result")
            }
        }
    }

    private var gainOnly: some View {
        MasterGainRow(model: model)
            .padding(12)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private var showMoreButton: some View {
        Button { model.showMore = true } label: { Text(verbatim: MasterCopy.text("Show more")).frame(minHeight: StudioMetrics.hitTarget) }
            .font(.subheadline.weight(.semibold))
            .accessibilityIdentifier("master.show-more")
    }

    // MARK: Advice (design §5.7)

    @ViewBuilder private var advice: some View {
        if model.failed {
            Text("The song could not be measured. Try again.").font(.callout).foregroundStyle(Color.record)
                .accessibilityIdentifier("master.error")
        } else if model.silent || model.proposal?.advice == .silent {
            LuzEmptyState(symbol: "waveform.slash", title: MasterCopy.key("The song is silent"))
                .accessibilityIdentifier("master.advice.silent")
        } else if let proposal = model.proposal {
            MasterAdviceNotice(proposal: proposal)
                .id(proposal.advice)
                .transition(Luz.Transition.drop(reduceMotion || Build61Launch.current.reduceMotion))
        }
    }

    // MARK: Bottom bar: Listen ↔ Stop and the one lime action

    private var bottomBar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Button { model.toggleListening(session) } label: {
                    Label { Text(verbatim: MasterCopy.text(model.playing == nil ? "Listen" : "Stop")) } icon: { Image(systemName: model.playing == nil ? "play.fill" : "stop.fill") }
                        .glassActionLabel(prominent: false)
                }
                .luzFloatingAction()
                .disabled(session.recording || session.armed)
                .accessibilityIdentifier("master.listen")
                Button { model.apply(session) } label: {
                    Text(verbatim: MasterCopy.text("Apply to the master")).glassActionLabel(prominent: true)
                }
                .luzFloatingAction(prominent: true)
                .disabled(model.proposal == nil || model.proposal?.advice == .silent || session.recording || session.armed)
                .accessibilityIdentifier("master.apply")
            }
            if session.recording || session.armed {
                Text(verbatim: MasterCopy.text("Finish recording")).font(.caption).foregroundStyle(Color.muted)
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }
}

// MARK: - The screen's state

/// The Mastering screen's working state: the setting being shaped, the measured song, the current proposal, the A/B.
@MainActor @Observable
final class MasteringModel {
    var setting = Mastering.suggested(for: .streaming)
    /// The musician's "a little quieter or louder" on top of the target (±0.5 dB steps).
    var adjustDB = 0.0
    var source: MasteringSource?
    var proposal: MasteringProposal?
    /// The song's own stored measurement while it is still current (before measuring here).
    var stored: MasteringMeasurement?
    var measuring = false
    var progress = 0.0
    var failed = false
    var silent = false
    var planning = false
    var playing: ABCompare.Side?
    var matchLoudness = true
    /// 0 loudest bit, 1 this part, 2 whole song.
    var passage = 0
    var mono = false
    var showMore = false
    @ObservationIgnored private var planTask: Task<Void, Never>?
    @ObservationIgnored private var measureTask: Task<Void, Never>?

    func open(_ session: Session) {
        guard source == nil else { return }
        if let current = session.project.mastering {
            setting = current
            if !current.needsMeasuring(in: session.project) { stored = current.measured }
        }
    }

    func close() {
        planTask?.cancel(); measureTask?.cancel()
        source?.discard(); source = nil
    }

    // MARK: Measuring and proposing

    func measure(_ session: Session) {
        guard !measuring else { return }
        stop(session)
        measuring = true; failed = false; silent = false; progress = 0
        let project = session.project
        if let name = Build61Launch.current.masterFixture, let fixture = MasteringFixture(rawValue: name) {
            adopt(fixture.source(revision: project.revision, bpm: project.bpm, lengthTicks: project.length, faderDB: project.master))
            return
        }
        let samples = session.audio.samples, takes = session.audio.takeSource
        let signpost = PerfSignposts.begin(PerfSignposts.masterMeasure)
        let report: @Sendable (Double) -> Void = { [weak self] value in Task { @MainActor in self?.progress = value } }
        measureTask = Task { [weak self] in
            defer { PerfSignposts.end(PerfSignposts.masterMeasure, signpost) }
            do {
                let measured = try await MasteringMeasure.measure(project, samples: samples, takes: takes, progress: report)
                if Task.isCancelled { measured.discard(); return }
                self?.adopt(measured)
            } catch MasteringError.silent {
                self?.measuring = false; self?.silent = true
            } catch {
                self?.measuring = false; self?.failed = !(error is CancellationError)
            }
        }
    }

    private func adopt(_ measured: MasteringSource) {
        source?.discard()
        source = measured
        measuring = false
        silent = measured.before.isSilent
        plan(after: 0)
    }

    /// Re-runs the stage over the measured song with the current setting (debounced while a control moves).
    func plan(after milliseconds: Int = 250) {
        guard let source else { return }
        planTask?.cancel()
        let setting = self.setting, adjust = adjustDB
        planning = true
        planTask = Task { [weak self] in
            if milliseconds > 0 { try? await Task.sleep(for: .milliseconds(milliseconds)) }
            if Task.isCancelled { return }
            let result = await Task.detached(priority: .userInitiated) { () -> MasteringProposal? in
                PerfSignposts.interval(PerfSignposts.masterPlan) { try? MasteringPlanner.propose(setting, source: source, adjustDB: adjust) }
            }.value
            guard !Task.isCancelled, let self else { return }
            self.planning = false
            if let result { self.proposal = result; self.failed = false } else { self.failed = true }
        }
    }

    func choose(_ target: Mastering.Target) {
        guard setting.target != target else { return }
        setting.target = target
        if target != .custom { setting.customLUFS = nil }
        adjustDB = 0
        plan(after: 0)
    }

    func change(_ edit: (inout Mastering) -> Void) {
        edit(&setting)
        plan()
    }

    func nudge(_ step: Double) {
        adjustDB = max(-3, min(3, adjustDB + step))
        plan()
    }

    // MARK: What the screen shows

    func meterValues(live: LGMaster2Meter?) -> LoudnessMeterStack.Values {
        var values = LoudnessMeterStack.Values(targetLUFS: setting.targetLUFS + adjustDB)
        if let proposal {
            values.loudnessLUFS = proposal.after.integratedLUFS.isFinite ? proposal.after.integratedLUFS : nil
            values.peakDBTP = proposal.after.truePeakDBTP > -199 ? proposal.after.truePeakDBTP : nil
            values.rangeLU = proposal.after.loudnessRange
            values.correlation = proposal.after.correlation
        } else if let stored {
            values.loudnessLUFS = stored.integratedLUFS; values.peakDBTP = stored.truePeakDBTP
            values.rangeLU = stored.loudnessRange; values.correlation = stored.correlation
        }
        if let live, live.shortTermLUFS != 0 || live.truePeakDBTP != 0 {
            values.loudnessLUFS = live.shortTermLUFS > -119 ? Double(live.shortTermLUFS) : nil
            values.peakDBTP = live.truePeakDBTP > -119 ? Double(live.truePeakDBTP) : nil
            values.correlation = Double(live.correlation)
            values.live = true
        }
        return values
    }

    var resultLine: String? {
        guard let proposal, !proposal.after.isSilent else { return nil }
        return MasterCopy.format("%@ LUFS", MasterNumber.decibels(proposal.after.integratedLUFS)) + " · "
            + MasterCopy.format("%@ dBTP", MasterNumber.decibels(proposal.after.truePeakDBTP))
    }

    /// The gain shown on the loudness control (the proposal's, else the setting's).
    var gainDB: Double { proposal?.mastering.gainDB ?? setting.gainDB }

    // MARK: Listening and the A/B

    func toggleListening(_ session: Session) {
        if playing == nil { listen(session, side: .b) } else { stop(session) }
    }

    func listen(_ session: Session, side: ABCompare.Side) {
        guard let candidate = candidate(session) else { return }
        if playing == nil {
            guard session.holdPreview(candidate, range: passageRange(session)) else { return }
        }
        playing = side
        audition(session)
    }

    /// Restarts the preview after the passage or the proposal changed.
    func replay(_ session: Session) {
        guard let side = playing, let candidate = candidate(session) else { return }
        guard session.holdPreview(candidate, range: passageRange(session)) else { playing = nil; return }
        playing = side
        audition(session)
    }

    func audition(_ session: Session) {
        let match = matchLoudness ? Float(proposal?.matchDB ?? 0) : 0
        let bypass: Int32 = playing == .a ? 1 : 0, monoOn: Int32 = mono ? 1 : 0
        _ = session.audio.withKernel { kernel in
            _ = lg_master2_bypass(kernel, bypass, match)
            _ = lg_master2_mono(kernel, monoOn)
        }
    }

    func stop(_ session: Session) {
        guard playing != nil else { return }
        playing = nil
        _ = session.audio.withKernel { kernel in
            _ = lg_master2_bypass(kernel, 0, 0)
            _ = lg_master2_mono(kernel, 0)
        }
        session.endHarmonyPreview()
    }

    private func candidate(_ session: Session) -> Project? {
        var project = session.project
        project.mastering = proposal?.mastering ?? setting
        project.normalizeSchema()
        return (try? project.validate()) == nil ? nil : project
    }

    private func passageRange(_ session: Session) -> Range<Int> {
        let length = max(1, session.project.length)
        switch passage {
        case 0:
            let start = min(proposal?.after.loudestTick ?? stored?.loudestTick ?? 0, max(0, length - 1))
            return start..<min(length, start + 8 * barTicks)
        case 1:
            let section = session.section
            return section.start..<min(length, section.start + section.length)
        default:
            return 0..<length
        }
    }

    // MARK: Apply (one Undo)

    func apply(_ session: Session) {
        guard let proposal else { return }
        stop(session)
        let measuredAt = source?.revision
        session.edit { project in
            var value = proposal.mastering
            // The measurement describes this song as long as nothing changed since it was made.
            if let measuredAt, measuredAt == project.revision { value.measured?.revision = project.revision + 1 }
            project.mastering = value
            project.normalizeSchema()
        }
        // Back to the studio, where the toast says it and Undo takes it back.
        session.sheet = nil
        session.showToast(MasterCopy.text("Master ready"))
    }
}

// MARK: - Targets (design §5.2)

/// The 2×2 grid of targets (one column at accessibility sizes). Each tile is one button and one accessibility element.
private struct MasterTargetGrid: View {
    let selected: Mastering.Target
    let choose: (Mastering.Target) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmallHeading(verbatim: MasterCopy.text("Where it's going"))
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Mastering.Target.offered, id: \.self) { target in
                    MasterTargetTile(target: target, selected: target == selected) { choose(target) }
                }
            }
        }
    }

    private var columns: [GridItem] {
        typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
    }
}

private struct MasterTargetTile: View {
    let target: Mastering.Target
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var art: String {
        switch target { case .appleMusic: "master-apple-music"; case .club: "master-club"; case .podcast: "master-podcast"; default: "master-streaming" }
    }
    private var title: String {
        switch target { case .appleMusic: MasterCopy.text("Apple Music"); case .club: MasterCopy.text("Club"); case .podcast: MasterCopy.text("Podcast"); default: MasterCopy.text("Streaming") }
    }
    private var detail: String {
        switch target { case .appleMusic: MasterCopy.text("and other lossless"); case .club: MasterCopy.text("DJ sets"); case .podcast: MasterCopy.text("voice and music"); default: MasterCopy.text("Spotify, YouTube") }
    }
    private var lufs: Double { target.lufs ?? -14 }

    var body: some View {
        Button { Luz.Haptics.selection(); action() } label: { label }
            .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: accessibilityText))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("master.target.\(target.rawValue)")
    }

    private var label: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(art).resizable().aspectRatio(contentMode: .fill).frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(StudioTypography.action).foregroundStyle(Color.studioText).lineLimit(2)
                Text(verbatim: detail).font(.caption).foregroundStyle(Color.muted).lineLimit(2)
                Text(verbatim: MasterCopy.format("%@ LUFS", MasterNumber.decibels(lufs).replacingOccurrences(of: ",0", with: "").replacingOccurrences(of: ".0", with: "")) + " · "
                     + MasterCopy.format("%@ dBTP", "−1"))
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous)
                .strokeBorder(selected ? Color.mint : Color.outline.opacity(contrast == .increased ? 1 : 0.7), lineWidth: selected || contrast == .increased ? 1.5 : 0.75)
        }
        .animation(reduceMotion ? nil : Luz.Motion.snap, value: selected)
    }

    private var accessibilityText: String {
        let number = String(Int(abs(lufs)))
        if selected { return MasterCopy.format("%@, %@, minus %@ LUFS, selected", title, detail, number) }
        return title + ", " + detail + ", " + MasterCopy.format("%@ LUFS", "−" + number)
    }
}

// MARK: - Controls in plain words (design §5.5)

private struct MasterControls: View {
    @Bindable var model: MasteringModel
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MasterGainRow(model: model)
            Divider().overlay(Color.outline)
            glue
            Divider().overlay(Color.outline)
            MasterWidthRow(model: model, session: session)
            Divider().overlay(Color.outline)
            MasterCharacterRow(model: model)
        }
        .padding(12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private var glue: some View {
        let options: [(Mastering.Glue, LocalizedStringKey)] = [(.off, MasterCopy.key("Off")), (.soft, MasterCopy.key("Soft")),
                                                               (.medium, MasterCopy.key("Medium")), (.dense, MasterCopy.key("Dense"))]
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: MasterCopy.text("Glue")).font(.subheadline.weight(.semibold))
            StudioSegments(title: MasterCopy.key("Glue"), selection: Binding(get: { model.setting.glue }, set: { value in model.change { setting in setting.glue = value } }),
                           options: options, identifier: "master.glue")
            Text(verbatim: MasterCopy.text("Glues the instruments: quiet parts up a little, loud parts down a little."))
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Loudness": matched to the target automatically, a little quieter or louder by 0.5 dB.
private struct MasterGainRow: View {
    let model: MasteringModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(verbatim: MasterCopy.text("Loudness")).font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                step(-0.5, symbol: "minus")
                Text(verbatim: gainText).font(.body.monospacedDigit()).frame(minWidth: 72)
                step(0.5, symbol: "plus")
            }
            Text(verbatim: MasterCopy.text("I match the target; you can go a little quieter or louder."))
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: gainText))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.nudge(0.5)
            case .decrement: model.nudge(-0.5)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("master.gain")
    }

    private var gainText: String {
        let gain = model.gainDB
        return gain >= 0.05 ? MasterCopy.format("+%@ dB", MasterNumber.oneDecimal(gain)) : MasterNumber.decibels(gain) + " dB"
    }

    private func step(_ amount: Double, symbol: String) -> some View {
        Button { model.nudge(amount) } label: { Image(systemName: symbol).frame(width: 44, height: 44) }
            .buttonStyle(StudioQuietButtonStyle(radius: 22))
            .disabled(model.source == nil)
    }
}

/// Width 0–150 % (100 % = as is), bass always centred below 120 Hz, and "Listen in mono".
private struct MasterWidthRow: View {
    @Bindable var model: MasteringModel
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: MasterCopy.text("Width")).font(.subheadline.weight(.semibold))
                Spacer()
                Text(verbatim: "\(Int((model.setting.width * 100).rounded()))%").font(.subheadline.monospacedDigit()).foregroundStyle(Color.muted)
            }
            Slider(value: Binding(get: { model.setting.width }, set: { value in model.change { setting in setting.width = (value * 20).rounded() / 20 } }), in: 0...1.5)
                .accessibilityLabel(Text(verbatim: MasterCopy.text("Width")))
                .accessibilityValue(Text(verbatim: "\(Int((model.setting.width * 100).rounded()))%"))
                .accessibilityIdentifier("master.width")
            Text(verbatim: MasterCopy.text("Wider feels roomier; narrower is denser and safer in mono."))
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: Binding(get: { model.setting.bassMono }, set: { value in model.change { setting in setting.bassMono = value } })) {
                Text(verbatim: MasterCopy.text("Bass always centred"))
            }
            .tint(.mint).frame(minHeight: StudioMetrics.hitTarget)
            .accessibilityIdentifier("master.bass-mono")
            monoButton
        }
    }

    private var monoButton: some View {
        Button {
            model.mono.toggle()
            if model.playing != nil { model.audition(session) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: model.mono ? "speaker.wave.1.fill" : "speaker.wave.1").accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: MasterCopy.text("Listen in mono")).font(.subheadline)
                    Text(verbatim: MasterCopy.text("How the song sounds from one speaker.")).font(.caption).foregroundStyle(Color.muted)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityAddTraits(model.mono ? .isSelected : [])
        .accessibilityIdentifier("master.mono")
    }
}

/// Character chips and their amount.
private struct MasterCharacterRow: View {
    @Bindable var model: MasteringModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: MasterCopy.text("Character")).font(.subheadline.weight(.semibold))
            ChipFlow {
                ForEach(Mastering.Character.allCases, id: \.self) { character in chip(character) }
            }
            HStack {
                Text(verbatim: MasterCopy.text("Amount")).font(.subheadline)
                Slider(value: Binding(get: { model.setting.characterAmount }, set: { value in model.change { setting in setting.characterAmount = (value * 20).rounded() / 20 } }), in: 0...1)
                    .accessibilityLabel(Text(verbatim: MasterCopy.text("Amount")))
                    .accessibilityValue(Text(verbatim: "\(Int((model.setting.characterAmount * 100).rounded()))%"))
                    .accessibilityIdentifier("master.character.amount")
                    .disabled(model.setting.character == .neutral)
            }
            Text(verbatim: MasterCopy.text("Warm softens the top; Bright clarifies vocals and cymbals; Dense adds body; Spacious adds air."))
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chip(_ character: Mastering.Character) -> some View {
        let on = model.setting.character == character
        return Button { model.change { setting in setting.character = character } } label: {
            Text(verbatim: title(character)).font(StudioTypography.label)
                .foregroundStyle(on ? Color.ink : Color.studioText)
                .padding(.horizontal, 12).frame(minHeight: StudioMetrics.hitTarget)
                .background(on ? Color.mint : Color.raised, in: Capsule())
        }
        .buttonStyle(StudioQuietButtonStyle(radius: 22))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("master.character.\(character.rawValue)")
    }

    private func title(_ character: Mastering.Character) -> String {
        switch character {
        case .neutral: MasterCopy.text("Neutral")
        case .warm: MasterCopy.text("Warm")
        case .bright: MasterCopy.text("Bright")
        case .dense: MasterCopy.text("Dense")
        case .spacious: MasterCopy.text("Spacious")
        }
    }
}

// MARK: - A/B at equal loudness (design §5.6)

private struct MasterCompare: View {
    @Bindable var model: MasteringModel
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ABCompare(playing: model.playing, a: MasterCopy.key("A · Before"), b: MasterCopy.key("B · After"),
                      audition: { side in model.listen(session, side: side) }, stop: { model.stop(session) },
                      identifiers: ("master.a", "master.b", "master.stop"))
                .disabled(model.proposal == nil && model.stored == nil)
            Toggle(isOn: Binding(get: { model.matchLoudness }, set: { value in model.matchLoudness = value; if model.playing != nil { model.audition(session) } })) {
                Text(verbatim: MasterCopy.text("Compare at equal loudness"))
            }
            .tint(.mint).frame(minHeight: StudioMetrics.hitTarget)
            .accessibilityIdentifier("master.match-loudness")
            Text(verbatim: MasterCopy.text("After plays at Before's loudness, so you hear the difference in sound, not volume."))
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            if model.matchLoudness, let proposal = model.proposal, !MasteringAudition.isMatched(matchDB: proposal.after.integratedLUFS - proposal.before.integratedLUFS) {
                LuzNotice(kind: .caution, text: "Couldn't match the loudness; comparing without matching.")
                    .accessibilityIdentifier("studio-mix.unmatched")
            }
            Text(verbatim: MasterCopy.text("What to hear")).font(.subheadline.weight(.semibold))
            StudioSegments(title: MasterCopy.key("What to hear"),
                           selection: Binding(get: { model.passage }, set: { value in model.passage = value; model.replay(session) }),
                           options: [(0, MasterCopy.key("Loudest bit")), (1, MasterCopy.key("This part")), (2, MasterCopy.key("Whole song"))],
                           identifier: "master.passage")
        }
    }
}

/// One line of advice under the controls.
private struct MasterAdviceNotice: View {
    let proposal: MasteringProposal

    var body: some View {
        LuzNotice(kind: caution ? .caution : .info, symbol: proposal.advice == .ready ? "checkmark.seal" : nil, text: LocalizedStringKey(text))
            .accessibilityIdentifier("master.advice.\(proposal.advice.rawValue)")
    }

    private var caution: Bool { proposal.advice == .tooLoud || proposal.advice == .mono }

    private var targetName: String {
        switch proposal.mastering.target {
        case .appleMusic: MasterCopy.text("Apple Music")
        case .club: MasterCopy.text("Club")
        case .podcast: MasterCopy.text("Podcast")
        default: MasterCopy.text("Streaming")
        }
    }

    private var text: String {
        switch proposal.advice {
        case .ready:
            return MasterCopy.format("Ready for %@: %@ LUFS, peak %@ dBTP.", targetName.lowercased(), MasterNumber.decibels(proposal.after.integratedLUFS),
                                     MasterNumber.decibels(proposal.after.truePeakDBTP))
        case .louder: return MasterCopy.format("The master goes up %@ dB to reach the target.", MasterNumber.oneDecimal(proposal.mastering.gainDB))
        case .quieter: return MasterCopy.text("The master comes down; the service would turn it down anyway.")
        case .tooLoud: return MasterCopy.format("%@ needs more squeezing than sounds good; I stopped at 6 dB. Turn the loud tracks down or choose Streaming.", targetName)
        case .mono: return MasterCopy.text("Part of the sound disappears in mono; reduce the width or turn on Bass always centred.")
        case .quiet: return MasterCopy.text("The song is quiet, so it goes up a lot; listen for noise.")
        case .silent: return MasterCopy.text("The song is silent")
        }
    }
}

// MARK: - The export line (design §5.8)

/// "Master: streaming · −14 LUFS · peak −1 dBTP ›" above the main button of WAV, AAC, video and ringtone exports, or
/// "Master not set · loudness — LUFS ›"; a tap opens Mastering.
struct MasterExportLine: View {
    let project: Project
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            Text(verbatim: text).font(.footnote.weight(.semibold)).foregroundStyle(Color.mint)
                .frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("export.master-line")
    }

    private var text: String {
        guard let mastering = project.mastering else {
            return MasterCopy.format("Master not set · loudness %@ LUFS ›", "—")
        }
        let lufs = mastering.measured?.integratedLUFS ?? mastering.targetLUFS
        let peak = mastering.measured?.truePeakDBTP ?? mastering.ceilingDBTP
        return MasterCopy.format("Master: %@ · %@ LUFS · peak %@ dBTP ›", targetName(mastering.target).lowercased(),
                                 MasterNumber.decibels(lufs), MasterNumber.decibels(peak))
    }

    private func targetName(_ target: Mastering.Target) -> String {
        switch target {
        case .appleMusic: MasterCopy.text("Apple Music")
        case .club: MasterCopy.text("Club")
        case .podcast: MasterCopy.text("Podcast")
        default: MasterCopy.text("Streaming")
        }
    }
}
