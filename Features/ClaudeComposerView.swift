import SwiftUI
import MusicDomain

/// 56 · Compose a backing with Claude: the musician keeps the key and the chords they wrote;
/// Claude chooses from the same templates the tables offer; the plan is previewed and applied
/// as one Undo. Offline, the rules-based composer writes the same kind of plan.
struct ClaudeComposerView: View {
    @Bindable var session: Session
    /// 59 · The musician's words to start from (a new-song request in the Assistant).
    var initialText = ""
    /// The first appearance set the form up (a later one keeps the musician's choices).
    @State private var started = false
    /// Music data allowed (consent v2; build 56's v1 carries over).
    @State private var consented = AIConsent.granted().contains(.music)
    @State private var settings = ClaudeSettings.load()
    @State private var style = ""
    @State private var genres: [BeatPreset.Genre] = []
    @State private var mood = ""
    /// 84: what stays of the song (its parts, their chords, its key, its tempo), and what of it the composer opened with (`ComposerStart`).
    @State private var choices = ComposerStart()
    @State private var opening = ComposerStart()
    /// 74: chords, a beat and a quiet background only; no melody, solo or lead is written.
    @State private var accompanimentOnly = false
    // 67: each composer opens on its own variation, so the band rotation and the suggested key do
    // not start from the same place every time (style memory may be off or full).
    @State private var variation = Int.random(in: 0...9_999)
    @State private var phase: Phase = .idle
    @State private var task: Task<Void, Never>?
    @State private var showSetup = false
    /// "Not now" on the consent screen, or (84) asked for on this iPhone: the offline composer only, nothing leaves the iPhone.
    @State private var offlineOnly = false
    /// Read from the Keychain once, then after the settings sheet closes.
    @State private var connected = false
    /// 66: when the request was sent (the working line's clock).
    @State private var startedAt = Date()
    /// 66: what the plan on screen changes, bar by bar (worked out off the main thread).
    @State private var change: AIChangeSummary?
    /// 66: the A side (the song as it is) is playing, not the plan.
    @State private var playingOriginal = false
    /// 84: the plan's levels, worked out while it is read, so Listen plays what Apply writes.
    @State private var levels = SongLevels()
    /// 84: a tap on Listen or Apply that waits for them, a few seconds.
    @State private var waiting: Task<Void, Never>?
    @State private var applying = false

    enum Phase {
        case idle
        /// `onDevice`: the offline composer writes, nothing leaves the iPhone.
        case working(onDevice: Bool)
        case failed(String)
        /// `claude`: the plan came from Claude (or its UI-test answer), not the offline composer. 84: `words`: what it was written
        /// from; the form can be changed while it is, and the balance, the mastering and the upgrade go by the plan's own words.
        case ready(ClaudeBacking.Result, explanation: String, usage: ClaudeUsage?, baseRevision: Int, claude: Bool, words: String)
    }

    /// A melody or a recording the musician made: then the AI never rewrites the form. 84: a melody the app wrote is not the musician's
    /// (`AppMusic`): a second song asked for in the same project used to keep the first one's parts, chords and band.
    private var hasOwnMusic: Bool { AppMusic.hasOwn(session.project) }
    private var form: BackingBrief.Form { choices.form }
    private var brief: BackingBrief {
        let styleText = (genres.map { $0.title } + [style]).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: ", ")
        var brief = choices.brief(style: styleText, mood: mood, variation: variation)
        brief.accompanimentOnly = accompanimentOnly
        // 65: the last songs for a similar request, so a new form differs from them (kept on this iPhone).
        brief.recent = StyleMemoryStore.shared.recent(for: styleText + " " + mood)
        // 67: a pack that is not on this iPhone gets a recorded stand-in, never a synth fallback.
        brief.installedPacks = PackManager.shared.installedPackIDs  // 73: installed, not only playing
        return brief
    }
    /// 65: Claude reads the last songs' fingerprints only with consent to send the style memory.
    private var claudeBrief: BackingBrief {
        var brief = brief
        brief.recent = StyleMemoryStore.shared.recentForRequests(brief.style + " " + brief.mood)
        return brief
    }

    var body: some View {
        NavigationStack {
            Group {
                if !consented && !offlineOnly { consent } else { content }
            }
            .navigationTitle("Compose with Claude").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "ai.close") { close() }.disabled(applying) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSetup = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Claude settings").accessibilityIdentifier("ai.settings")
                }
            }
            .sheet(isPresented: $showSetup, onDismiss: {
                let before = connected
                settings = ClaudeSettings.load(); refreshConnection()
                if connected, !before { offlineOnly = false }   // 84: connected from here, so Claude is wanted now
            }) {
                // 58: Claude's settings open at half height; the form lets the system glass show.
                ClaudeSetupSheet { showSetup = false }.scrollContentBackground(.hidden)
            }
        }
        .modifier(SheetMessageAlert(session: session))
        .onAppear {
            refreshConnection()
            if session.composerOffline { offlineOnly = true; session.composerOffline = false }
            guard !started else { return }
            started = true
            // 67 · Andrey: every new song kept the first one's key and tempo (the project had chords, so
            // "Keep key and tempo" started on, and Claude was told to keep C major at 120 BPM). A new song
            // described in words chooses its own; the switches still keep them when the musician wants.
            // 84: over a song that is still as the app wrote it nothing is kept, or every next song asked for from Tools is a copy of the
            // last one (parts, chords, tempo, band). What the musician wrote, typed, picked or locked stays (`ComposerStart`).
            opening = ComposerStart(over: session.project, words: initialText)
            choices = opening
            startFromWords()
        }
        .onDisappear { task?.cancel(); stopWaiting(); session.endHarmonyPreview() }
        .interactiveDismissDisabled(applying)   // 84: an Apply that waits for the levels is not lost with Claude's answer
    }

    // MARK: Consent (App Store 5.1.2(i))

    /// 66 · The same facts as every consent sheet (`AIConsentFacts`): what is sent and never sent,
    /// where it goes, retention and training, both privacy policies, how to take it back.
    private var consent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(Color.mint).accessibilityHidden(true)
                Text("Before Claude writes a backing").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                AIOriginMark(origin: .claude)
                AIConsentFacts(scope: .music)
                Text("Templates and the offline composer work without this.").font(.caption).foregroundStyle(Color.muted)
                Button { AIConsent.grant(.music); consented = true } label: { Text(AIStrings.t(ClaudeDisclosure.send)).frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioActionStyle()).accessibilityIdentifier("ai.consent.allow")
                Button { offlineOnly = true } label: { Text(AIStrings.t(ClaudeDisclosure.notNowOnDevice)).frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("ai.consent.later")
            }.padding(20)
        }
    }

    // MARK: Form, progress and preview

    @ViewBuilder private var content: some View {
        switch phase {
        case .ready(let result, let explanation, let usage, let base, let claude, let words):
            preview(result, explanation: explanation, usage: usage, base: base, claude: claude, words: words)
        default: request
        }
    }

    private var request: some View {
        Form {
            if !canUseClaude && !offlineOnly {
                Section {
                    Button { showSetup = true } label: { Label("Connect Claude: add your key or the server", systemImage: "key") }.accessibilityIdentifier("ai.setup")
                    Text("Without a connection, the offline composer writes the plan on this iPhone.").font(.caption).foregroundStyle(Color.muted)
                }
            }
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(BeatPreset.Genre.allCases.reversed()) { genre in
                            let on = genres.contains(genre)
                            Button { toggle(genre) } label: {
                                // 77 · Selected is more than a colour: a check mark and an outline, and VoiceOver hears "Selected".
                                HStack(spacing: 4) {
                                    if on { Image(systemName: "checkmark").font(.system(.caption2, weight: .bold)).accessibilityHidden(true) }
                                    Text(LocalizedStringKey(genre.title)).font(.system(.caption, weight: .semibold))
                                }
                                .padding(.horizontal, 10).frame(minHeight: 34)
                                .foregroundStyle(on ? Color.ink : Color.studioText).background(on ? Color.mint : Color.raised, in: Capsule())
                                .overlay(Capsule().strokeBorder(on ? Color.ink.opacity(0.35) : Color.clear, lineWidth: 1.5))
                            }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("ai.genre.\(genre.rawValue)")
                        }
                    }
                }
                // 77 · What the chips add to the request, and one tap to take it all back: a chip left on by accident
                // (Acoustic & handpan asks for a handpan) is visible here.
                if !genres.isEmpty {
                    HStack {
                        Text(verbatim: String(format: NSLocalizedString("Chosen styles: %@", comment: "AI composer"), genres.map { NSLocalizedString($0.title, comment: "Beat style") }.joined(separator: ", ")))
                            .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: StudioMetrics.tight)
                        Button("Clear") { genres = []; Luz.Haptics.selection() }.font(.caption.weight(.semibold)).buttonStyle(.borderless)
                            .frame(minHeight: 44).accessibilityIdentifier("ai.genre.clear")
                    }
                }
                TextField("Or in your words: handpan ambient, slow reggae…", text: $style, axis: .vertical).lineLimit(1...6).accessibilityIdentifier("ai.style")
                    .wordsLimit($style, identifier: "ai.style.count")
                // 80 · A detailed description of a track needs room; the count says how much is left.
                TextField("Mood and wishes (any language)", text: $mood, axis: .vertical).lineLimit(2...10).accessibilityIdentifier("ai.mood")
                    .wordsLimit($mood, identifier: "ai.mood.count")
                Toggle("Chords, beat and quiet background only", isOn: $accompanimentOnly).tint(.mint).accessibilityIdentifier("ai.accompaniment-only")
            } header: {
                Text("Style")
            } footer: {
                if accompanimentOnly { Text("No melody, solo or lead is written: Claude plays only the chords, a beat and a soft background.") }
            }
            Section {
                Toggle(String(format: NSLocalizedString("Keep the key: %@", comment: "AI composer"), session.project.keyName),
                       isOn: Binding(get: { choices.keepsKey || keyStays }, set: { choices.keepsKey = $0 }))
                    .tint(.mint).disabled(keyStays).accessibilityIdentifier("ai.keep-key")
                Toggle(String(format: NSLocalizedString("Keep the tempo: %d BPM", comment: "AI composer"), Int(session.project.bpm.rounded())),
                       isOn: Binding(get: { choices.keepsTempo || form == .append }, set: { choices.keepsTempo = $0 }))
                    .tint(.mint).disabled(form == .append).accessibilityIdentifier("ai.keep-tempo")
                Picker("Parts", selection: Binding(get: { form }, set: { choices = choices.choosing($0, over: session.project, opening: opening) })) {
                    Text("My parts").tag(BackingBrief.Form.keep)
                    Text("Add parts after mine").tag(BackingBrief.Form.append)
                    if !hasOwnMusic { Text(LocalizedStringKey(holdsLocked ? "New music around the locked tracks" : "Claude decides the form")).tag(BackingBrief.Form.free) }
                }.accessibilityIdentifier("ai.form")
            } footer: {
                Text(LocalizedStringKey(formNote))
            }
            if form == .keep {
                Section("Chords to keep") {
                    ForEach(Array(session.project.sections.enumerated()), id: \.element.id) { index, section in
                        let slots = BackingEditor.chordSlots(session.project, sectionID: section.id)
                        Toggle(isOn: Binding(get: { choices.lockedSections.contains(section.id) },
                                             set: { on in if on { choices.lockedSections.insert(section.id) } else { choices.lockedSections.remove(section.id) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: section.name).font(.subheadline.weight(.semibold))
                                Text(verbatim: slots.isEmpty ? NSLocalizedString("No chords yet: Claude writes them", comment: "AI composer") : slots.prefix(8).map(\.chord.symbol).joined(separator: " "))
                                    .font(.caption).foregroundStyle(Color.muted)
                            }
                        }.tint(.mint).disabled(slots.isEmpty).accessibilityIdentifier("ai.lock.\(index)")
                    }
                }
            }
            Section {
                if case .failed(let message) = phase {
                    Text(verbatim: message).font(.footnote).foregroundStyle(Color.record).accessibilityIdentifier("ai.error")
                    Button { composeOffline() } label: { Label("Use the offline composer", systemImage: "iphone") }.accessibilityIdentifier("ai.offline")
                }
                if case .working(let onDevice) = phase {
                    // 66: who works on it and what it does for this task, then Stop.
                    AIOriginMark(origin: onDevice ? .onDevice : .claude)
                    HStack(spacing: 10) {
                        ProgressView()
                        TimelineView(.periodic(from: startedAt, by: 0.5)) { context in
                            Text(verbatim: AIStrings.t(AIWorkingCard.status(onDevice: onDevice, started: startedAt, now: context.date))).font(.subheadline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("ai.working")
                    Button(role: .cancel) { task?.cancel(); phase = .idle } label: { Label(AIStrings.t("Stop"), systemImage: "stop.circle") }
                        .accessibilityIdentifier("ai.cancel")
                } else {
                    Button { compose() } label: {
                        Label(canUseClaude ? "Compose" : "Compose offline", systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(StudioActionStyle()).accessibilityIdentifier("ai.compose")
                }
            } footer: {
                Text(verbatim: estimate)
            }
        }
    }

    private var estimate: String {
        guard canUseClaude else { return NSLocalizedString("Offline: free, rules-based.", comment: "AI composer") }
        let price = settings.model.pricePerMillion
        let dollars = (4500 * price.input + 2500 * price.output) / 1_000_000
        return String(format: NSLocalizedString("%@ · about $%.3f per generation", comment: "AI composer"), NSLocalizedString(settings.model.title, comment: "AI model"), dollars)
    }

    private func preview(_ result: ClaudeBacking.Result, explanation: String, usage: ClaudeUsage?, base: Int, claude: Bool, words: String) -> some View {
        List {
            Section {
                // 66: who made the plan, always.
                AIOriginMark(origin: claude ? .claude : .onDevice)
                Text(verbatim: explanation).font(.subheadline).accessibilityIdentifier("ai.explanation")
                if let usage {
                    Text(String(format: NSLocalizedString("Cost: about $%.3f (%d in, %d out tokens)", comment: "AI composer"), usage.dollars, usage.inputTokens + usage.cacheReadTokens + usage.cacheWriteTokens, usage.outputTokens))
                        .font(.caption.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("ai.cost")
                } else if claude {
                    Text(verbatim: NSLocalizedString("Test answer", comment: "AI cost")).font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("ai.cost")
                } else {
                    Text(verbatim: AICost.free).font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("ai.cost")
                }
                // 66: the changed bars and what changes, before Apply (the outlines on the grid say the same).
                if let change, !change.isEmpty { AIChangePreview(summary: change) }
            }
            Section("Parts") {
                ForEach(Array(result.changes.enumerated()), id: \.offset) { index, change in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(verbatim: change.part).font(.subheadline.weight(.semibold))
                            if change.keptChords { Image(systemName: "lock.fill").font(.caption).foregroundStyle(Color.mint).accessibilityLabel("Chords kept") }
                            Spacer()
                            EnergyGlyph(energy: change.energy)
                        }
                        Text(verbatim: change.chords).font(.system(.footnote, design: .rounded, weight: .medium))
                        Text(verbatim: partLine(change)).font(.caption).foregroundStyle(Color.muted)
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("ai.part.\(index)")
                }
            }
            if !result.repairs.isEmpty {
                Section {
                    DisclosureGroup(String(format: NSLocalizedString("%d corrections to the answer", comment: "AI composer"), result.repairs.count)) {
                        ForEach(result.repairs, id: \.self) { Text(verbatim: $0).font(.caption) }
                    }.accessibilityIdentifier("ai.repairs")
                }
            }
            Section {
                // 66: A/B — the song as it is, then the plan (A only when the form stays the same length).
                if result.project.length == session.project.length, base == session.project.revision {
                    let playingA = session.harmonyPreview && playingOriginal
                    Button { listen(session.project, original: true) } label: {
                        Label(AIStrings.t(playingA ? "Stop" : "A · Before"), systemImage: playingA ? "stop.fill" : "play.fill")
                    }
                    .disabled(applying).accessibilityIdentifier("ai.listen.a")
                }
                Button { listen(result.project) } label: { listenLabel(result.project) }
                    .disabled(applying).accessibilityIdentifier("ai.listen")
                // 80 · Drag to any second, or jump to a part, without sitting through the intro again.
                let heard = session.harmonyPreview && playingOriginal ? session.project : result.project
                PreviewScrubber(session: session, song: heard) { if waiting == nil { listen(result.project) } }.disabled(applying)
                Button { apply(result, base: base, words: words) } label: { applyLabel }
                    .buttonStyle(StudioActionStyle()).disabled(applying).accessibilityIdentifier("ai.apply")
                Button { variation += 1; stopWaiting(); session.endHarmonyPreview(); compose() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .disabled(applying).accessibilityIdentifier("ai.again")
                Button("Change the request") { stopWaiting(); session.endHarmonyPreview(); phase = .idle }.disabled(applying)
            }
        }
        // 64: the candidate's recorded kit decodes before Listen, so its first bar plays it.
        .task(id: Set(result.project.tracks.compactMap(\.studioSound))) { await session.warmPreviewInstruments(for: result.project) }
        // 66: what the plan changes, once per plan; the grid outlines the same bars.
        .task(id: "\(base)|\(variation)|\(explanation)") {
            // 84: a new plan is heard from its start, with its own levels.
            session.previewPlace = 0
            levels.measure(result.project, words: words, holding: result.held, in: session)
            await workOutChange(result.project, base: base)
        }
        .onDisappear { AIDiffHighlight.shared.clear(); stopWaiting(); levels.cancel() }
    }

    /// The words the balance is chosen by, next to the notes (`AutoMix.genre`).
    private static func words(of brief: BackingBrief) -> String { brief.style + " " + brief.mood }

    /// Stop, a spinner while the tap waits for the levels, or what plays.
    @ViewBuilder private func listenLabel(_ candidate: Project) -> some View {
        if session.harmonyPreview && !playingOriginal {
            Label(AIStrings.t("Stop"), systemImage: "stop.fill")
        } else if waiting != nil && !applying {
            HStack(spacing: StudioMetrics.tight) { ProgressView(); Text("Preparing instruments…") }
        } else {
            Label(AIStrings.t(candidate.length == session.project.length ? "B · After" : "Listen"), systemImage: "play.fill")
        }
    }

    private var applyLabel: some View {
        HStack(spacing: StudioMetrics.tight) {
            if applying { ProgressView(); Text("Preparing instruments…") } else { Label("Apply to the song", systemImage: "checkmark") }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    /// 66 · The plan against the song as it is (only while the song is still the one it was made from).
    private func workOutChange(_ candidate: Project, base: Int) async {
        guard session.project.revision == base else { change = nil; AIDiffHighlight.shared.clear(); return }
        let source = session.project
        let summary = await Task.detached(priority: .userInitiated) { AIChangeSummary(before: source, after: candidate) }.value
        guard !Task.isCancelled else { return }
        change = summary
        AIDiffHighlight.shared.show(summary.changedBars.map(\.index))
    }

    /// "Lo-fi · Root, held · Strum · Loose, lazy strum": the beat, bass, texture and (58) the feel.
    private func partLine(_ change: ClaudeBacking.Change) -> String {
        let feel = change.feel != FeelLevel.none || change.strumHand != nil ? change.localizedFeel : nil
        return [change.rhythm.isEmpty ? nil : GrooveLibrary.localizedBeat(change.rhythm), NSLocalizedString(change.bass.title, comment: "Bass style"),
                NSLocalizedString(change.texture.title, comment: "Texture"), feel].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Actions

    /// UI tests answer with a canned Claude response, so no network or key is used.
    static var fixture: Bool { ProcessInfo.processInfo.arguments.contains("--ai-fixture") }

    /// Claude is reachable and allowed (consent given, key or server set, or the test fixture).
    private var canUseClaude: Bool { !offlineOnly && consented && (connected || Self.fixture) }
    private func refreshConnection() { connected = ClaudeTransport.isConfigured(ClaudeSettings.load()) }

    /// 84: the key cannot change here: the song is tuned to a scale, or music that stays plays in it.
    private var keyStays: Bool { BackingBrief.staysInKey(session.project, form: form, lockedSections: choices.lockedSections, words: style + " " + mood) }
    /// 84: a locked track with music in it stays in a new song too, with the parts it plays over.
    private var holdsLocked: Bool { BackingBrief.holdsLockedMusic(session.project) }
    /// What stays and what is written anew, under the choice of the parts.
    private var formNote: String {
        switch form {
        case .free where holdsLocked: "The locked tracks and the song's parts stay as they are; the rest is written anew. One Undo brings everything back."
        case .free: "Claude plans new parts; the chords and beat are rewritten. One Undo brings everything back."
        case .append: "Your parts keep their key, tempo and sounds; the new ones come after them."
        case .keep: "Your melody, lyrics and recordings are never changed."
        }
    }

    /// 59 · The Assistant's words go into the wishes (read once).
    private func startFromWords() {
        let words = initialText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
            mood = String(words.prefix(MusicianWords.limit))
            session.composerIdea = ""
        }
    }

    private func toggle(_ genre: BeatPreset.Genre) {
        if let index = genres.firstIndex(of: genre) { genres.remove(at: index) } else { genres = Array((genres + [genre]).suffix(2)) }
    }

    private func compose() {
        let brief = claudeBrief, snapshot = session.project, settings = settings
        guard canUseClaude else { composeOffline(); return }
        phase = .working(onDevice: false)
        startedAt = Date(); change = nil
        task?.cancel()
        task = Task { @MainActor in
            do {
                let input = BackingTask.Input(brief: brief, project: snapshot, language: ClaudeRunner.language)
                let outcome = try await ClaudeRunner.run(BackingTask.self, input: input, settings: settings)
                try Task.checkCancellation()
                let words = Self.words(of: brief)
                StyleMemoryStore.shared.observe(words: words)
                phase = .ready(outcome.result.output, explanation: outcome.result.explanation, usage: outcome.usage, baseRevision: snapshot.revision,
                               claude: outcome.source != .offline, words: words)
                Luz.Haptics.success()
            } catch is CancellationError {
            } catch { phase = .failed(error.localizedDescription) }
        }
    }

    /// 84: off the main thread. A long description is read word by word, which held the whole screen still for seconds.
    private func composeOffline() {
        let brief = brief, snapshot = session.project
        phase = .working(onDevice: true)
        startedAt = Date(); change = nil
        task?.cancel()
        task = Task { @MainActor in
            do {
                let written = try await Task.detached(priority: .userInitiated) {
                    let plan = RulesBackingComposer.plan(brief, project: snapshot)
                    return (result: try ClaudeBacking.candidate(plan, brief: brief, project: snapshot), explanation: plan.explanation)
                }.value
                guard !Task.isCancelled else { return }
                phase = .ready(written.result, explanation: written.explanation, usage: nil, baseRevision: snapshot.revision, claude: false, words: Self.words(of: brief))
            } catch { if !Task.isCancelled { phase = .failed(error.localizedDescription) } }
        }
    }

    /// Plays the plan, or (66, A) the song as it is; the same button again stops. 84: the plan plays with its levels, so the first tap may
    /// wait for them a few seconds (a second one takes it back), and from where it was stopped.
    private func listen(_ candidate: Project, original: Bool = false) {
        let waited = waiting != nil
        stopWaiting()
        if session.harmonyPreview, playingOriginal == original { session.stopPreview(); return }
        if original { play(candidate, original: true); return }
        if waited { return }
        guard levels.measuring else { play(levels.levelled(candidate), original: false); return }
        waiting = Task { @MainActor in
            let song = await levels.ready(candidate)
            guard !Task.isCancelled else { return }
            waiting = nil
            play(song, original: false)
        }
    }

    private func play(_ song: Project, original: Bool) {
        guard let first = song.sections.first else { return }
        playingOriginal = original
        session.previewAssistant(song, wholeSong: true, sectionID: first.id, from: session.previewPlace)
    }

    private func stopWaiting() { waiting?.cancel(); waiting = nil; applying = false }

    /// Applies the plan with its levels, after the few seconds they may still take: one edit, one Undo.
    private func apply(_ result: ClaudeBacking.Result, base: Int, words: String) {
        stopWaiting()
        guard levels.measuring else { write(levels.levelled(result.project), result: result, base: base, words: words); return }
        applying = true
        waiting = Task { @MainActor in
            let song = await levels.ready(result.project)
            guard !Task.isCancelled else { return }
            waiting = nil; applying = false
            write(song, result: result, base: base, words: words)
        }
    }

    private func write(_ candidate: Project, result: ClaudeBacking.Result, base: Int, words: String) {
        session.endHarmonyPreview()
        guard session.project.revision == base else {
            phase = .failed(NSLocalizedString("The song changed while Claude was writing. Compose again.", comment: "AI composer")); return
        }
        let summary = change
        session.edit { $0 = candidate }
        guard session.message == nil else { return }
        // 74: the next song for a similar request differs from this one (`Variety`).
        StyleMemoryStore.shared.recordGenerated(session.project)
        if let first = session.project.sections.first { session.select(first) }
        // 67: the new song comes out at streaming loudness (`AutoMaster`). 84: it came with its levels; when they were not ready in
        // time they follow at a quiet moment, in the same Undo.
        SongLevels.remember(result.project, as: session.project, holding: result.held)
        session.autoMaster(words: words, holding: result.held)
        session.upgradeWhenDownloaded(result.upgrades, words: words)
        // 66: one Undo, and what changed (bars, chords, parts) when it was worked out.
        if let summary, !summary.isEmpty { session.showChangeSummary(summary.applied) }
        else { session.showToast(NSLocalizedString("Backing applied: one Undo brings the song back", comment: "AI composer")) }
        session.sheet = nil
    }

    private func close() { task?.cancel(); stopWaiting(); session.endHarmonyPreview(); session.sheet = nil }

}

/// 56 · Settings for the AI composer: how it reaches Claude, the model, and consent.
struct ClaudeSettingsSection: View {
    @State private var settings = ClaudeSettings.load()
    @State private var keyText = ""
    @State private var savedKey = ClaudeKeychain.load()
    @State private var consented = AIConsent.granted()
    @AppStorage(ClaudeRunner.everyTaskKey) private var everyTask = false
    @AppStorage(ClaudeRunner.dailyCapKey) private var dailyCap = 2.0

    var body: some View {
        Section {
            // 59: what Claude does here, and whose key it uses.
            Label("Claude composes tracks, melodies and backings from your words, with your own Claude key or the La Grilla server.", systemImage: "sparkles")
                .font(.footnote).foregroundStyle(Color.studioText).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ai.claude-intro")
            // 59: the build's access code or a linked one is in use (the code itself is never shown).
            // 66 · Guideline 2.2: neutral words, nothing that reads as a test or beta build.
            if testAccess {
                // 84: one element that says the sentence. Hiding the seal inside the label did not help: it still came first, as "Verified".
                let connected = AIStrings.t(ownAccessCode ? "Claude connected · access code" : "Claude connected · built-in access")
                Label(connected, systemImage: "checkmark.seal").font(.footnote).foregroundStyle(Color.mint)
                    .accessibilityElement(children: .ignore).accessibilityLabel(connected).accessibilityAddTraits(.isStaticText)
                    .accessibilityIdentifier("ai.test-access")
            }
            Picker("Connection", selection: $settings.route) {
                ForEach(ClaudeRoute.allCases) { route in Text(LocalizedStringKey(route.title)).tag(route) }
            }.pickerStyle(.segmented).accessibilityIdentifier("ai.route")
            if settings.route == .direct {
                if let savedKey {
                    LabeledContent("Claude key", value: "••••" + String(savedKey.suffix(4)))
                    Button("Delete the key", role: .destructive) { ClaudeKeychain.delete(); self.savedKey = nil }.accessibilityIdentifier("ai.key.delete")
                } else {
                    SecureField("Claude API key (sk-ant-…)", text: $keyText).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("ai.key")
                    Button("Save in the Keychain") { if ClaudeKeychain.save(keyText) { savedKey = ClaudeKeychain.load(); keyText = "" } }
                        .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("ai.key.save")
                }
                Text("Kept only in this iPhone's Keychain: never in projects, exports or backups of the song.").font(.caption).foregroundStyle(.secondary)
            } else {
                TextField(ClaudeTransport.defaultServer.isEmpty ? "Server address (https://…)" : "Server address (built in)", text: $settings.serverURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).accessibilityIdentifier("ai.server")
                TextField("Access code", text: $settings.accessCode).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("ai.code")
                Text("The server holds the Claude key and counts requests per code. Requests pass through it and are not stored.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Model", selection: $settings.model) {
                ForEach(ClaudeModelChoice.allCases) { model in
                    let price = model.pricePerMillion
                    Text(String(format: NSLocalizedString("%@ · ≈ $%.3f", comment: "AI model price"), NSLocalizedString(model.title, comment: "AI model"), (4500 * price.input + 2500 * price.output) / 1_000_000)).tag(model)
                }
            }.accessibilityIdentifier("ai.model")
            Toggle("Use this model for every Claude task", isOn: $everyTask).tint(.mint).accessibilityIdentifier("ai.every-task")
            NavigationLink { StyleMemoryView() } label: { Label("Your style", systemImage: "person.crop.circle.badge.checkmark") }.accessibilityIdentifier("ai.style-memory")
            if settings.route == .direct {
                Stepper(value: $dailyCap, in: 0...20, step: 1) {
                    Text(dailyCap == 0 ? NSLocalizedString("No daily spending cap", comment: "AI settings") : String(format: NSLocalizedString("Daily cap: $%.0f", comment: "AI settings"), dailyCap))
                }.accessibilityIdentifier("ai.daily-cap")
            }
            LabeledContent("Today", value: spend(ClaudeLedger.today()))
            LabeledContent("This month", value: spend(ClaudeLedger.month()))
            if !consented.isEmpty { Button("Withdraw consent to send requests") { AIConsent.withdraw(); consented = [] }.accessibilityIdentifier("ai.consent.withdraw") }
        } header: { Text("Claude") } footer: {
            Text("Prices are per generation, about 4,500 tokens in and 2,500 out. Templates and the offline composer are free.")
        }
        .onChange(of: settings) { _, value in value.save() }
        consentSection
    }

    /// 66 · App Store 5.1.2(i): each kind of data Claude may receive, on or off here at any time
    /// (each is asked for before it is first sent), where it goes, how long it is kept, and both
    /// privacy policies. Switching one off never turns off a feature: its version on this iPhone stays.
    private var consentSection: some View {
        Section {
            ForEach(ClaudeDisclosure.kinds, id: \.rawValue) { kind in
                Toggle(isOn: Binding(get: { consented.contains(kind) }, set: { on in
                    if on { AIConsent.grant(kind) } else { AIConsent.withdrawScope(kind) }
                    consented = AIConsent.granted()
                })) {
                    Text(verbatim: AIConsentSheet.title(kind.titles.first ?? "")).fixedSize(horizontal: false, vertical: true)
                }
                .tint(.mint)
                .accessibilityIdentifier("ai.consent.scope.\(kind.rawValue)")
            }
            Link(AIStrings.t(ClaudeDisclosure.ourPolicy), destination: ClaudeDisclosure.privacyPolicy(russian: Locale.current.language.languageCode?.identifier == "ru"))
                .accessibilityIdentifier("ai.consent.policy")
            Link(AIStrings.t(ClaudeDisclosure.anthropicPolicy), destination: ClaudeDisclosure.anthropicPrivacy)
                .accessibilityIdentifier("ai.consent.anthropic-policy")
        } header: {
            Text(AIStrings.t("What Claude may receive"))
        } footer: {
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                Text(AIStrings.t("Claude is an AI model made by Anthropic. Each kind is asked for before it is first sent. Switch one off to stop sending it; the versions on this iPhone keep working."))
                Text(AIStrings.t(ClaudeDisclosure.destination(throughServer: settings.effective.route == .server)))
                Text(AIStrings.t(ClaudeDisclosure.retention(throughServer: settings.effective.route == .server)))
            }
            .accessibilityIdentifier("ai.consent.facts")
        }
        .onAppear { consented = AIConsent.granted() }
    }

    /// An access code of the musician's own (typed, or from an access link), not the build's.
    private var ownAccessCode: Bool { !settings.accessCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Whether the effective connection is an access code on the built-in server; a key saved here wins at once.
    private var testAccess: Bool {
        let server = ClaudeTransport.defaultServer
        let effective = settings.resolved(hasKey: savedKey != nil, builtInCode: ClaudeTransport.builtInCode, builtInServer: server)
        return effective.usesTestAccess(builtInServer: server)
    }

    private func spend(_ day: ClaudeLedger.Day) -> String {
        String(format: NSLocalizedString("%d requests · $%.2f", comment: "AI settings"), day.requests, day.dollars)
    }
}
