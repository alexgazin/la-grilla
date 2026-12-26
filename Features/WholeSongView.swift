import MusicDomain
import Network
import SwiftUI

/// 60 · Text from `WholeSong.strings` (`WholeSongTests` checks every key in RU and EN).
typealias WS = WholeSongStrings

extension WholeSongStrings {
    /// Text already in the right language, for components that take a `LocalizedStringKey`.
    static func shown(_ text: String) -> LocalizedStringKey { LocalizedStringKey(text) }
}

// MARK: - The model

/// 60 · "Whole song in one tap" (architect A5, design §5): the request, the steps (Claude's three
/// requests through the relay, rules for sound, mix, guide), the preview with its cost, and one
/// Undo on a new project. Claude never receives audio.
@MainActor @Observable final class WholeSongModel {
    enum Phase: Equatable { case request, working, ready }

    var text = ""
    var genre: BeatPreset.Genre?
    var mood: WholeSongMood?
    var language: WholeSongLanguage = .device(Locale.preferredLanguages.first ?? "en")
    var lyrics = true
    var guide = true
    /// 65 · "Guide vocal (sketch voice)": the guide singer sings the melody in front of the band. Off by default.
    var vocal = false
    var engine: WholeSongRun.Engine = .claude
    var name = ""
    /// A sung idea the song keeps exactly (Voice 2.0, A11.6); nil = Claude writes every melody.
    var lockedMelody: WholeSongLockedMelody?
    /// The hummed idea itself ("Your melody", group G's `SungIdeaCard`); it sets `lockedMelody`.
    private(set) var sungIdea: SungIdea?
    private(set) var phase: Phase = .request
    private(set) var run: WholeSongRun?
    /// Why the failed step failed (shown on its row).
    private(set) var failure: String?
    /// "Stopped. About $0.07 spent." after Stop.
    private(set) var stoppedSpent: Double?
    var consentNeeded: ClaudeDataScope?
    private(set) var offline = WholeSongClaude.offlineFixture
    private(set) var connected = WholeSongClaude.connected
    private(set) var listening = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var monitor: NWPathMonitor?
    // 74: each song opens on a variation of its own (it was 0, so the first tap always gave the style's first sounds);
    // "Another version" counts on from it.
    @ObservationIgnored private var variation = Int.random(in: 0...9_999)

    init(text: String) {
        self.text = text
        refreshConnection()
    }

    /// Claude's tile works when Claude is connected (or canned) and there is a network.
    var claudeAvailable: Bool { connected && !offline }

    func refreshConnection() {
        connected = WholeSongClaude.connected
        if !claudeAvailable { engine = .iphone } else if run == nil { engine = .claude }
    }

    /// Watches the network (not under UI tests, where `--network-fixture=offline` decides).
    func watchNetwork() {
        guard monitor == nil, !ProcessInfo.processInfo.arguments.contains("--uitesting") else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let down = path.status != .satisfied
            Task { @MainActor in self?.networkChanged(offline: down) }
        }
        monitor.start(queue: DispatchQueue(label: "wholesong.network"))
        self.monitor = monitor
    }

    private func networkChanged(offline down: Bool) {
        offline = down || WholeSongClaude.offlineFixture
        refreshConnection()
    }

    func stopWatching() { monitor?.cancel(); monitor = nil }

    var brief: WholeSongBrief {
        var brief = WholeSongBrief(text: text, genre: genre, mood: mood, language: language, lyrics: lyrics && engine == .claude, guide: guide,
                                   variation: variation, lockedMelody: lockedMelody, sungIdea: sungIdea, vocal: vocal)
        // 65: the last songs for a similar request (sent to Claude only with style-memory consent).
        let words = [text, genre?.title ?? ""].joined(separator: " ")
        brief.recent = engine == .claude ? StyleMemoryStore.shared.recentForRequests(words) : StyleMemoryStore.shared.recent(for: words)
        brief.installedPacks = PackManager.shared.installedPackIDs  // 67; 73: installed, not only playing
        return brief
    }

    /// "Your melody": the idea (or none) and the melody the song keeps note for note.
    func setIdea(_ idea: SungIdea?) {
        sungIdea = idea
        lockedMelody = idea.map(WholeSongLockedMelody.init(idea:))
    }

    /// The guide singer is rendering the preview's words ("Getting the guide voice ready…").
    private(set) var guideVoicePreparing = false

    /// Whether the candidate's guide track sings the words.
    var guideVoiceOn: Bool {
        guard let draft = run?.draft, let index = draft.guideIndex else { return false }
        return draft.project.tracks[index].guideVoice?.enabled == true
    }

    /// "The guide voice sings the words" in the preview (design §21.4): on the candidate's guide track, rendered
    /// ahead so Listen can play it; applying the song keeps it.
    func setGuideVoice(_ on: Bool) {
        let lead: Bool? = run?.brief.vocal == true ? true : nil
        run?.adjust { draft in
            guard let index = draft.guideIndex else { return }
            draft.project.tracks[index].guideVoice = on ? GuideVoiceSettings(enabled: true, leadVocal: lead) : nil
        }
        guard on else { return }
        prepareGuideVoice()
    }

    /// Renders the candidate's guide phrases ahead of Listen (65: right away when the guide vocal is on).
    private func prepareGuideVoice() {
        guard let project = run?.draft?.project else { return }
        guideVoicePreparing = true
        Task { @MainActor in
            await GuideVoiceRenderer.shared.prepare(project)
            guideVoicePreparing = false
        }
    }

    /// The model the heavy steps run on (Settings › Claude).
    var model: ClaudeModelChoice { ClaudeSettings.load().model }

    /// "Build the song": asks for consent once (the kinds of data this run sends), then runs.
    func build() {
        stoppedSpent = nil
        var fresh = WholeSongRun(brief: brief, engine: claudeAvailable ? engine : .iphone)
        if !WholeSongClaude.fixture {
            let missing = fresh.scopes.subtracting(AIConsent.granted())
            guard missing.isEmpty else { consentNeeded = missing; return }
        }
        let first = fresh.start()
        run = fresh
        failure = nil
        phase = .working
        drive(first)
    }

    /// Runs steps until the song is ready, a step fails or Stop.
    private func drive(_ first: WholeSongStep?) {
        task?.cancel()
        task = Task { @MainActor in
            var step = first
            while let current = step, !Task.isCancelled {
                guard let snapshot = run else { return }
                do {
                    let (draft, usage, source) = try await perform(current, run: snapshot)
                    try Task.checkCancellation()
                    step = run?.complete(current, draft: draft, source: source, usage: usage)
                    announce(current)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    if let scope = (error as? ClaudeTaskError)?.missingScope {
                        consentNeeded = scope; phase = .request; run = nil; return
                    }
                    failure = Self.message(error)
                    step = run?.fail(current)
                }
            }
            if run?.isReady == true {
                if name.isEmpty { name = run?.draft?.title ?? "" }
                if run?.brief.vocal == true && guideVoiceOn { prepareGuideVoice() }
                phase = .ready
                Luz.Haptics.success()
            }
        }
    }

    /// One step: Claude's (through the runner and the relay) or the rules on this iPhone.
    private func perform(_ step: WholeSongStep, run: WholeSongRun) async throws -> (WholeSongDraft, ClaudeUsage?, WholeSongRun.Source) {
        if step.usesClaude && run.source(of: step) == .claude {
            let (draft, usage) = try await WholeSongClaude.step(step, run: run, language: ClaudeRunner.language)
            return (draft, usage, .claude)
        }
        var defaults = SoundDefaults.load()
        if !Build59Launch.current.genreInstruments { defaults.instruments = false }
        let settings = defaults
        let language = ClaudeRunner.language
        let draft = try await Task.detached(priority: .userInitiated) {
            try WholeSongPipeline.perform(step, run: run, mode: .rules, language: language, defaults: settings).0
        }.value
        return (draft, nil, .iphone)
    }

    /// VoiceOver says each row as it finishes: "Chords ready".
    private func announce(_ step: WholeSongStep) {
        let rows = WholeSongRow.allCases.filter { $0.step == step || (step == .guide && $0 == .mix) }
        for row in rows where row != .mix || step == .guide {
            AccessibilityNotification.Announcement(WS.t("%@ ready", WS.t(row.title))).post()
        }
    }

    static func message(_ error: Error) -> String {
        if let task = error as? ClaudeTaskError, task == .dailyCap {
            return WS.t("Claude's daily cap (%@) is used up. Raise it in Claude settings or build on this iPhone.", WholeSongCostText.dollars(dailyCap))
        }
        return WS.t("Didn't work: Claude didn't answer")
    }

    static var dailyCap: Double {
        UserDefaults.standard.object(forKey: ClaudeRunner.dailyCapKey) == nil ? 2 : UserDefaults.standard.double(forKey: ClaudeRunner.dailyCapKey)
    }

    /// "Retry step": the failed step again with Claude.
    func retry() { failure = nil; drive(run?.retry()) }

    /// "Finish on this iPhone": the failed step and the rest by rules, no words.
    func finishOnIPhone() { failure = nil; drive(run?.finishOnIPhone()) }

    /// "Different lyrics" / "Retry lyrics": the words again, then sound and guide.
    func againLyrics() {
        guard run?.againLyrics() != nil else { return }
        phase = .working
        drive(.lyrics)
    }

    /// "Another version": the whole song again with a new variation.
    func anotherVersion() { variation += 1; name = ""; build() }

    /// "Stop": nothing is applied; what Claude cost so far is said.
    func stop() {
        task?.cancel()
        let spent = run?.spent ?? 0
        run?.stop()
        stoppedSpent = spent
        run = nil
        phase = .request
    }

    /// "Discard": back to the request.
    func discard() { task?.cancel(); run = nil; phase = .request }

    func cancel() { task?.cancel(); stopWatching() }

    /// The guide on or off in the preview.
    func setGuide(_ on: Bool) {
        guide = on
        run?.setGuide(on)
    }

    /// The words the song's balance is chosen by, next to its notes (`AutoMix.genre`).
    var requestWords: String { [run?.brief.text ?? text, (run?.brief.genre ?? genre)?.title ?? ""].joined(separator: " ") }

    /// Another instrument on a track of the preview.
    func setInstrument(_ id: String, track: Int) {
        try? run?.adjust { try WholeSongRules.setInstrument(id, track: track, in: &$0) }
    }

    func setListening(_ on: Bool) { listening = on }
}

// MARK: - Prices

/// 60 · Prices in dollars, said before, during and after a run.
enum WholeSongCostText {
    static func dollars(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.maximumFractionDigits = value > 0 && value < 0.01 ? 3 : 2
        formatter.minimumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }

    /// "Claude · Best (Opus) · requests: 3–4 · about $0.08–$0.14 a song".
    static func before(model: ClaudeModelChoice, lyrics: Bool) -> String {
        let estimate = WholeSongCost.estimate(model: model, lyrics: lyrics)
        return WS.t("Claude · %@ · requests: %@–%@ · about %@ a song", model.title, String(estimate.requests.lowerBound), String(estimate.requests.upperBound),
                    dollars(estimate.low) + "–" + dollars(estimate.high))
    }

    /// "Claude · about $0.04 spent so far".
    static func during(_ run: WholeSongRun) -> String { WS.t("Claude · about %@ spent so far", dollars(run.spent)) }

    /// "Claude · Best (Opus) · requests: 3 · $0.11 (≈ 21,000 tokens)", or "On this iPhone · free".
    static func after(_ run: WholeSongRun, model: ClaudeModelChoice) -> String {
        guard run.requests > 0 else { return WS.t("On this iPhone · free") }
        let tokens = NumberFormatter.localizedString(from: NSNumber(value: run.tokens), number: .decimal)
        return WS.t("Claude · %@ · requests: %@ · %@ (≈ %@ tokens)", model.title, String(run.requests), dollars(run.spent), tokens)
    }

    /// One more request of a step ("Retry step · about $0.04").
    static func step(_ step: WholeSongStep, model: ClaudeModelChoice) -> String {
        dollars(WholeSongCost.request(step, model: model, writesPrimer: false, long: true))
    }
}

// MARK: - The screen

/// 60 · "Whole song" (design §5): request → steps → preview, in one sheet (`Session.Sheet.wholeSong`).
struct WholeSongView: View {
    @Bindable var session: Session
    @State private var model: WholeSongModel
    @State private var showSetup = false
    @State private var applying = false
    /// 84: the song's levels, worked out while it is looked at, so Listen plays what «Just keep it» writes.
    @State private var levels = SongLevels()

    init(session: Session) {
        self.session = session
        _model = State(initialValue: WholeSongModel(text: WholeSongLaunch.takeText()))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                content.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaBar(edge: .bottom) { WholeSongBottomBar(model: model, applying: applying, take: { apply(sing: false) }, sing: { apply(sing: true) }) }
            .navigationTitle(Text(WS.t("Whole song")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .sheet(isPresented: $showSetup, onDismiss: { model.refreshConnection() }) { ClaudeSetupSheet { showSetup = false }.scrollContentBackground(.hidden) }
        .sheet(isPresented: Binding(get: { model.consentNeeded != nil }, set: { if !$0 { model.consentNeeded = nil } })) {
            if let scope = model.consentNeeded {
                // 66: "Not now — on this iPhone" builds the song with the iPhone engine (nothing is sent).
                AIConsentSheet(scope: scope, onDevice: true, allow: { model.consentNeeded = nil; model.build() },
                               cancel: { model.consentNeeded = nil; model.engine = .iphone; model.build() })
            }
        }
        .onAppear { model.watchNetwork(); model.refreshConnection() }
        .onDisappear { model.cancel(); if model.listening { session.endHarmonyPreview() } }
        .interactiveDismissDisabled(model.phase == .working || applying)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            SheetCloseButton(id: "song.close") { close() }.disabled(applying)
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showSetup = true } label: { Image(systemName: "gearshape") }
                .accessibilityLabel(Text(WS.t("Claude settings"))).accessibilityIdentifier("song.settings")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .request: WholeSongRequestView(session: session, model: model, connect: { showSetup = true })
        case .working: WholeSongStepsView(model: model)
        case .ready: WholeSongPreviewView(session: session, model: model, levels: levels).disabled(applying)
        }
    }

    private func close() {
        model.cancel(); levels.cancel()
        if model.listening { session.endHarmonyPreview() }
        session.sheet = nil
    }

    /// "Just keep it" / "Sing over it": always a new project; one Undo brings back the empty one.
    private func apply(sing: Bool) {
        guard let draft = model.run?.draft, !applying else { return }
        applying = true
        if model.listening { session.stopPreview(); model.setListening(false) }
        let name = model.name, words = model.requestWords
        Task { @MainActor in
            // 84: with its levels; when they are not known yet, a few seconds.
            await levels.wait()
            let done = await session.applyWholeSong(draft, name: name, sing: sing, levels: levels, words: words)
            applying = false
            guard done else { return }
            model.cancel()
            if sing {
                session.openVocalStudio(arm: true)
            } else {
                session.sheet = nil
                session.showToast(WS.t("The song is ready: one Undo brings the empty song back"))
            }
        }
    }
}

/// 60 · Text another screen hands to "Whole song" (the Assistant's example).
@MainActor enum WholeSongLaunch {
    static var pendingText = ""
    static func takeText() -> String { defer { pendingText = "" }; return pendingText }
}

// MARK: - Request

private struct WholeSongRequestView: View {
    @Bindable var session: Session
    @Bindable var model: WholeSongModel
    let connect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ArtPlate(asset: "whole-song-hero", height: 120)
            Text(WS.t("Describe the song in words. Claude writes the form, chords, instruments, melody and a lyrics draft. You sing it."))
                .font(.subheadline).foregroundStyle(Color.studioText).fixedSize(horizontal: false, vertical: true)
            if let spent = model.stoppedSpent {
                LuzNotice(kind: .info, symbol: "stop.circle", text: WS.shown(WS.t("Stopped. About %@ spent.", WholeSongCostText.dollars(spent))))
                    .accessibilityIdentifier("song.stopped")
            }
            if model.offline {
                LuzNotice(kind: .info, symbol: "wifi.slash", text: WS.shown(WS.t("Offline. I'll build the song on this iPhone without lyrics; Claude when you're back online.")))
                    .accessibilityIdentifier("song.offline")
            }
            describeField
            // 60 · Voice 2.0 (group G): "Your melody", hummed; the song keeps it note for note.
            SungIdeaCard(session: session, idea: Binding(get: { model.sungIdea }, set: { idea in model.setIdea(idea) }))
            WholeSongChips(model: model)
            languageAndParts
            WholeSongEngines(model: model, connect: connect)
            Label { Text(WS.t("Claude gets the description, genre, mood, language, key and tempo. No audio, no other projects.")) } icon: { Image(systemName: "lock.circle") }
                .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var describeField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(WS.t("For example: warm indie pop about summer by the sea, in English, not too fast"), text: $model.text, axis: .vertical)
                .lineLimit(3...6)
                .padding(12)
                .frame(minHeight: 120, alignment: .topLeading)
                .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.7), lineWidth: 0.75) }
                .accessibilityIdentifier("song.text")
                .wordsLimit($model.text, identifier: "song.text.count")
            HStack(spacing: 10) {
                // 60 · Voice 2.0 (group G): dictation on this iPhone (`song.dictate`) adds to the description.
                SpeechTalkButton(session: session, entry: .wholeSong) { heard in dictated(heard) }
                if model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(WS.t("Empty: Claude picks the genre.")).font(.caption).foregroundStyle(Color.muted)
                }
                Spacer(minLength: 0)
            }
            SpeechStatus(session: session, entry: .wholeSong)
        }
    }

    /// The dictated words go after what is typed, as text to edit.
    private func dictated(_ heard: String) {
        let typed = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        model.text = typed.isEmpty ? heard : typed + " " + heard
    }

    private var languageAndParts: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSegments(title: WS.shown(WS.t("Lyrics language")), selection: $model.language,
                           options: WholeSongLanguage.allCases.map { ($0, WS.shown(WS.t($0.title))) }, identifier: "song.language")
            Text(WS.t("Form · chords · instruments · melody · lyrics · mix")).font(.caption).foregroundStyle(Color.muted)
            Toggle(isOn: $model.lyrics) { Text(WS.t("Lyrics draft")) }
                .tint(.mint).disabled(model.language == .none || model.engine == .iphone)
                .frame(minHeight: 44).accessibilityIdentifier("song.part.lyrics")
            Toggle(isOn: $model.guide) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(WS.t("Guide melody on the “oo” choir"))
                    Text(WS.t("So there's something to sing to.")).font(.caption).foregroundStyle(Color.muted)
                }
            }
            .tint(.mint).frame(minHeight: 44).accessibilityIdentifier("song.guide")
            // 65 · Tester feedback: hear the song with a voice. A synthesized guide voice, said plainly.
            Toggle(isOn: $model.vocal) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("Guide vocal (sketch voice)", tableName: "Voice", comment: "Whole song: guide vocal switch"))
                    Text(NSLocalizedString("A synthesized guide voice sings the melody in front of the band: the lyrics draft when Claude writes one, otherwise “la” and “loo”. Our own synth, not a real singer and not AI.", tableName: "Voice", comment: "Whole song: guide vocal note"))
                        .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(.mint).frame(minHeight: 44).accessibilityIdentifier("song.vocal")
        }
    }
}

/// Genre and mood chips (ChipFlow, 44 pt, the genre's cover).
private struct WholeSongChips: View {
    @Bindable var model: WholeSongModel
    static let genres: [BeatPreset.Genre] = [.pop, .lofi, .rnb, .rock, .acoustic, .house, .trap, .jazz]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmallHeading(verbatim: WS.t("Genre"))
            ChipFlow {
                ForEach(Self.genres) { genre in genreChip(genre) }
                if let genre = model.genre, !Self.genres.contains(genre) { genreChip(genre) }
                moreMenu
            }
            SmallHeading(verbatim: WS.t("Mood"))
            ChipFlow {
                ForEach(WholeSongMood.allCases, id: \.rawValue) { mood in moodChip(mood) }
            }
        }
    }

    private func genreChip(_ genre: BeatPreset.Genre) -> some View {
        let chosen = model.genre == genre
        return Button { model.genre = chosen ? nil : genre; Luz.Haptics.selection() } label: {
            HStack(spacing: 6) {
                LuzArtTile(asset: "genre-" + genre.rawValue, symbol: genre.symbol, shape: Circle(), side: 24)
                Text(NSLocalizedString(genre.title, comment: "Genre")).font(.subheadline.weight(.medium))
            }
            .modifier(WholeSongChipStyle(chosen: chosen))
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("song.genre.\(genre.rawValue)")
    }

    private var moreMenu: some View {
        Menu {
            ForEach(BeatPreset.Genre.allCases) { genre in
                Button(NSLocalizedString(genre.title, comment: "Genre")) { model.genre = genre }
            }
        } label: {
            Text(WS.t("More…")).font(.subheadline.weight(.medium)).modifier(WholeSongChipStyle(chosen: false))
        }
        .accessibilityIdentifier("song.genre.more")
    }

    private func moodChip(_ mood: WholeSongMood) -> some View {
        let chosen = model.mood == mood
        return Button { model.mood = chosen ? nil : mood; Luz.Haptics.selection() } label: {
            Text(WS.t(mood.title)).font(.subheadline.weight(.medium)).modifier(WholeSongChipStyle(chosen: chosen))
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("song.mood.\(mood.rawValue)")
    }
}

private struct WholeSongChipStyle: ViewModifier {
    let chosen: Bool
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color.studioText)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(Color.panel, in: Capsule(style: .continuous))
            .overlay { Capsule(style: .continuous).strokeBorder(chosen ? Color.mint : Color.outline.opacity(0.7), lineWidth: chosen ? 1.5 : 0.75) }
    }
}

/// "Who writes it": Claude with its price, or this iPhone for free (design §5.2, an exception to the
/// AI-sheet order: only Claude writes words, so both are tiles with their price).
private struct WholeSongEngines: View {
    @Bindable var model: WholeSongModel
    let connect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SmallHeading(verbatim: WS.t("Who writes it"))
            EngineTile(chosen: model.engine == .claude, symbol: "sparkles", title: claudeLine,
                       detail: WS.t("Everything, lyrics included. Needs the internet.")) { model.engine = .claude }
                .disabled(!model.claudeAvailable)
                .accessibilityIdentifier("song.engine.claude")
            if !model.connected {
                Button(action: connect) { Text(WS.t("Connect Claude: key or server ›")).font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
                    .accessibilityIdentifier("song.connect")
            }
            EngineTile(chosen: model.engine == .iphone, symbol: "iphone", title: WS.t("On this iPhone · free"),
                       detail: WS.t("Form, chords, beat, bass and melody by rules. No lyrics, no internet.")) { model.engine = .iphone }
                .accessibilityIdentifier("song.engine.iphone")
            if let cap = capLine {
                Text(cap).font(.caption.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("song.cap")
            }
        }
    }

    private var claudeLine: String {
        WholeSongCostText.before(model: model.model, lyrics: model.lyrics && model.language != .none)
    }

    /// "Spent today: $0.40 of $2" with the musician's own key and a daily cap.
    private var capLine: String? {
        let settings = ClaudeSettings.load()
        let cap = WholeSongModel.dailyCap
        guard model.connected, !WholeSongClaude.fixture, settings.effective.route == .direct, cap > 0 else { return nil }
        return WS.t("Spent today: %@ of %@", WholeSongCostText.dollars(ClaudeLedger.today().dollars), WholeSongCostText.dollars(cap))
    }
}

private struct EngineTile: View {
    let chosen: Bool
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(StudioTypography.icon).foregroundStyle(Color.mint).frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
                    Text(detail).font(.caption).foregroundStyle(Color.muted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen ? Color.mint : Color.outline).accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(chosen ? Color.mint : Color.outline.opacity(0.7), lineWidth: chosen ? 1.5 : 0.75) }
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// MARK: - Steps

private struct WholeSongStepsView: View {
    @Bindable var model: WholeSongModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let run = model.run {
                VStack(spacing: 0) {
                    ForEach(run.rows, id: \.rawValue) { row in
                        WholeSongStepRow(model: model, run: run, row: row)
                    }
                }
                .modifier(StudioSurface())
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("song.steps")
                Text(WS.t("Usually %@–%@ seconds", "30", "60")).font(.caption).foregroundStyle(Color.muted)
                if run.engine == .claude || run.requests > 0 {
                    Text(WholeSongCostText.during(run)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                        .accessibilityIdentifier("song.spent")
                }
            }
        }
    }
}

/// One row of the steps (52 pt): its state as a symbol, its name, who does it in words
/// ("Claude" or "iPhone"), what came out, and on a failure Retry and Finish on this iPhone.
private struct WholeSongStepRow: View {
    @Bindable var model: WholeSongModel
    let run: WholeSongRun
    let row: WholeSongRow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var status: WholeSongRow.Status { run.status(row) }
    private var who: String { run.source(of: row) == .claude ? "Claude" : "iPhone" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                symbol.frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(WS.t(row.title)).font(.subheadline.weight(.semibold)).foregroundStyle(status == .failed ? Color.record : Color.studioText)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Color.muted).lineLimit(2) }
                }
                Spacer(minLength: 8)
                Text(verbatim: who).font(.caption).foregroundStyle(Color.muted)
            }
            .frame(minHeight: 52)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [WS.t(row.title), statusWord, who].joined(separator: ", ")))
            .accessibilityValue(Text(verbatim: statusWord))
            .accessibilityIdentifier("song.step.\(row.rawValue)")
            if status == .failed && WholeSongRow.failureRow(failedStep) == row && row != .lyrics { failureActions }
        }
        .padding(.horizontal, 12)
    }

    private var failedStep: WholeSongStep {
        if case .failed(let step, _) = run.state { return step }
        return row.step
    }

    @ViewBuilder private var symbol: some View {
        switch status {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint).contentTransition(.symbolEffect(.replace))
        case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(Color.record)
        case .working:
            if reduceMotion { Image(systemName: "ellipsis.circle").foregroundStyle(Color.mint) } else { ProgressView() }
        case .waiting: Image(systemName: "circle").foregroundStyle(Color.outline)
        }
    }

    private var statusWord: String {
        switch status {
        case .done: WS.t("done")
        case .working: WS.t("working")
        case .failed: WS.t("failed")
        case .waiting: WS.t("waiting")
        }
    }

    /// What the step made, once it is done (the design's sample lines, from the song itself).
    private var detail: String? {
        if status == .failed { return model.failure ?? WS.t("Didn't work: Claude didn't answer") }
        guard status == .done, let draft = run.draft else { return nil }
        switch row {
        case .form: return WholeSongSummary.form(draft.project)
        case .chords: return WholeSongSummary.chords(draft)
        case .instruments: return WholeSongSummary.instruments(draft.project)
        case .melody: return WholeSongSummary.melody(draft)
        case .lyrics: return WholeSongSummary.lyrics(draft)
        case .mix: return WholeSongSummary.mix(draft.project)
        }
    }

    private var failureActions: some View {
        HStack(spacing: 12) {
            Button { model.retry() } label: {
                Label(WS.t("Retry step · about %@", WholeSongCostText.step(failedStep, model: model.model)), systemImage: "arrow.clockwise").frame(minHeight: 44)
            }
            .accessibilityIdentifier("song.step.\(row.rawValue).retry")
            Button { model.finishOnIPhone() } label: { Label(WS.t("Finish on this iPhone"), systemImage: "iphone").frame(minHeight: 44) }
                .accessibilityIdentifier("song.step.\(row.rawValue).offline")
        }
        .font(.caption.weight(.semibold))
        .padding(.leading, 40)
    }
}

// MARK: - Preview

private struct WholeSongPreviewView: View {
    @Bindable var session: Session
    @Bindable var model: WholeSongModel
    let levels: SongLevels
    /// 84: a tap on Listen that waits for the song's levels, a few seconds; «Just keep it» takes it back.
    @State private var waiting: Task<Void, Never>?
    @Environment(\.isEnabled) private var enabled

    /// What the sheet plays now; a call or pulled headphones end a preview without a tap.
    private var playing: Bool { model.listening && session.harmonyPreview }

    var body: some View {
        if let run = model.run, let draft = run.draft {
            VStack(alignment: .leading, spacing: 16) {
                summary(draft)
                WholeSongFormBand(draft: draft) { place in play(draft, from: place) }
                listen(draft)
                // 84: the same slider as under Claude's plan; the parts are the chips above.
                PreviewScrubber(session: session, song: draft.project, showsParts: false) { play(draft, from: session.previewPlace) }
                if run.lyricsFailed { lyricsFailed }
                WholeSongInstruments(model: model, draft: draft)
                if !draft.lyricParts.isEmpty { WholeSongLyricsCard(model: model, draft: draft) }
                guideToggle
                guideVoice(draft)
                repairs(draft)
                Text(WholeSongCostText.after(run, model: model.model)).font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
                    .accessibilityIdentifier("song.cost")
                quietActions(run)
                AIUndoNote(text: WS.shown(WS.t("The song opens as a new project. The current one is saved.")))
            }
            // 64: the song's recorded kit and instruments decode before Listen, so it starts on them.
            .task(id: Set(draft.project.tracks.compactMap(\.studioSound))) { await session.warmPreviewInstruments(for: draft.project) }
            // 84: measured again when an instrument, the guide or the words change.
            .task(id: draft.project) {
                levels.measure(draft.project, words: model.requestWords, samples: WholeSongPreviewSong.samples(draft, session: session), in: session)
            }
            .onAppear { session.previewPlace = 0 }
            .onDisappear { waiting?.cancel(); waiting = nil }
            .onChange(of: enabled) { if !enabled { waiting?.cancel(); waiting = nil } }
        }
    }

    private func summary(_ draft: WholeSongDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(WS.t("Name"), text: $model.name).font(.title3.weight(.semibold))
                .frame(minHeight: 44).accessibilityIdentifier("song.name")
            Text(WS.t("%@ · %@ BPM · %@ · parts: %@", draft.project.keyName, String(Int(draft.project.bpm.rounded())),
                      WholeSongSummary.duration(draft.project), String(draft.project.sections.count)))
                .font(.subheadline.monospacedDigit()).foregroundStyle(Color.muted)
            if !draft.explanation.isEmpty { Text(verbatim: draft.explanation).font(.footnote).foregroundStyle(Color.studioText).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func listen(_ draft: WholeSongDraft) -> some View {
        Button {
            if playing { waiting?.cancel(); waiting = nil; session.stopPreview(); model.setListening(false) }
            else if waiting != nil { waiting?.cancel(); waiting = nil }
            else { play(draft, from: session.previewPlace) }
        } label: {
            if waiting != nil {
                HStack(spacing: StudioMetrics.tight) { ProgressView(); Text("Preparing instruments…") }
            } else {
                Label(playing ? WS.t("Stop") : WS.t("Listen"), systemImage: playing ? "stop.fill" : "play.fill")
            }
        }
        .buttonStyle(StudioActionStyle(prominent: false))
        .accessibilityValue(Text(verbatim: playing ? WS.t("playing") : ""))
        .accessibilityIdentifier("song.play")
    }

    /// 84: the song plays with its levels, as «Just keep it» writes it; the first tap may wait for them a few seconds.
    private func play(_ draft: WholeSongDraft, from place: Int) {
        waiting?.cancel(); waiting = nil
        session.previewPlace = place
        guard levels.measuring else { hold(draft, song: levels.levelled(draft.project)); return }
        waiting = Task { @MainActor in
            await levels.wait()
            // An instrument or the guide changed meanwhile: the song as it is now, whose levels were waited for.
            guard !Task.isCancelled, let now = model.run?.draft else { return }
            waiting = nil
            hold(now, song: levels.levelled(now.project))
        }
    }

    private func hold(_ draft: WholeSongDraft, song: Project) {
        model.setListening(WholeSongPreviewSong.hold(draft, song: song, from: session.previewPlace, session: session))
    }

    private var lyricsFailed: some View {
        VStack(alignment: .leading, spacing: 6) {
            LuzNotice(kind: .caution, text: WS.shown(WS.t("The lyrics didn't work out; the song is built without them.")))
                .accessibilityIdentifier("song.error")
            Button { model.againLyrics() } label: {
                Label(WS.t("Retry lyrics · about %@", WholeSongCostText.step(.lyrics, model: model.model)), systemImage: "arrow.clockwise").frame(minHeight: 44)
            }
            .font(.subheadline.weight(.semibold)).accessibilityIdentifier("song.lyrics.again")
        }
    }

    private var guideToggle: some View {
        Toggle(isOn: Binding(get: { model.guide }, set: { model.setGuide($0) })) {
            Text(WS.t("The “oo” choir sings the melody; turn it off once you've recorded your voice.")).font(.footnote)
        }
        .tint(.mint).frame(minHeight: 44).accessibilityIdentifier("song.guide")
    }

    /// 60 · Voice 2.0 (group G): the guide singer sings the draft's words instead of "oo" (`song.guide-voice`).
    @ViewBuilder private func guideVoice(_ draft: WholeSongDraft) -> some View {
        if let index = draft.guideIndex { WholeSongGuideVoice(model: model, draft: draft, track: index) }
    }

    @ViewBuilder private func repairs(_ draft: WholeSongDraft) -> some View {
        let lines = draft.repairs + LyricFit.summary(draft.fit)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lines.prefix(8).enumerated()), id: \.offset) { _, line in
                    Label { Text(verbatim: line) } icon: { Image(systemName: "wrench.adjustable") }.font(.caption).foregroundStyle(Color.muted)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("song.repairs")
        }
    }

    private func quietActions(_ run: WholeSongRun) -> some View {
        HStack(spacing: 12) {
            Button { model.anotherVersion() } label: {
                Text(run.requests > 0 ? WS.t("Another version · about %@", WholeSongCostText.dollars(WholeSongCost.estimate(model: model.model, lyrics: run.brief.writesLyrics).high))
                                      : WS.t("Another version · free")).frame(minHeight: 44)
            }
            .accessibilityIdentifier("song.again")
            Spacer(minLength: 8)
            Button(WS.t("Discard"), role: .destructive) { model.discard() }.frame(minHeight: 44).accessibilityIdentifier("song.discard")
        }
        .font(.subheadline.weight(.semibold))
    }
}

/// 60 · Voice 2.0 (group G, design §21.4): "The guide voice sings the words" on the candidate song. G's
/// `GuideVoiceToggle` edits the session's song (the Piano Roll hosts it); the preview is not the session's song yet,
/// so this is the same switch, with G's words and identifier, bound to the candidate.
private struct WholeSongGuideVoice: View {
    @Bindable var model: WholeSongModel
    let draft: WholeSongDraft
    let track: Int

    private func voice(_ key: String) -> String { NSLocalizedString(key, tableName: "Voice", comment: "Guide voice") }

    /// The syllables the guide melody carries (the lyrics draft fitted to it).
    private var words: String {
        let ids = Set(draft.project.tracks[track].clips.map(\.patternID))
        let notes = draft.project.patterns.filter { pattern in ids.contains(pattern.id) }.flatMap { pattern in pattern.notes ?? [] }
        return notes.compactMap(\.syllable).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        let sung = words
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { model.guideVoiceOn }, set: { on in model.setGuideVoice(on) })) {
                Text(voice("The guide voice sings the words")).font(.footnote)
            }
            .tint(.mint).frame(minHeight: 44).disabled(sung.isEmpty)
            .accessibilityIdentifier("song.guide-voice")
            if sung.isEmpty {
                Text(voice("No lyrics, so the “oo” choir sings.")).font(.caption).foregroundStyle(Color.muted)
            } else if G2P.language(of: sung) == nil {
                Text(voice("The guide can't sing this language yet; it sings “oo”.")).font(.caption).foregroundStyle(Color.muted)
            } else if model.guideVoicePreparing {
                Text(voice("Getting the guide voice ready…")).font(.caption).foregroundStyle(Color.muted)
            }
            Text(voice("Our own synth on the iPhone: not AI, not anyone's voice. It's a guide for learning the melody, not a release vocal."))
                .font(.caption2).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The candidate as Apply writes it. Listen holds the song with the sounds Apply stages (the guide's
/// choir pad, `draft.sounds`) in the audition library, so the guide plays the sound it will have.
enum WholeSongPreviewSong {
    /// 84: `song` is the draft's project with its levels; it plays from `place` and goes on when the app is left, like a song.
    @MainActor static func hold(_ draft: WholeSongDraft, song: Project, from place: Int, session: Session) -> Bool {
        let range = 0..<song.length, started: Bool
        if let samples = samples(draft, session: session) {
            started = session.holdPreview(song, range: range, samples: samples, long: true)
        } else {
            started = session.holdPreview(playable(draft, song), range: range, long: true)
        }
        // A place at the very end would be over at once: from the start then.
        if started { session.jumpPreview(to: (0..<max(1, song.length - ppq)).contains(place) ? place : 0) }
        return started
    }

    /// 64 · The draft's own sounds: the guide's choir pad and the drum machine's pads an electronic beat plays.
    @MainActor static func samples(_ draft: WholeSongDraft, session: Session) -> SampleLibrary? {
        guard !draft.sounds.isEmpty else { return nil }
        return try? session.paletteLibrary(draft.sounds.map { (pad: -1, asset: $0.asset, data: $0.data) })
    }

    /// Without its staged sound the guide plays the built-in melody voice.
    private static func playable(_ draft: WholeSongDraft, _ song: Project) -> Project {
        var song = song
        if let index = draft.guideIndex { song.tracks[index].instrumentSample = nil }
        return song
    }
}

/// The parts as chips (44 pt, coloured by energy like the Backing cards, the name inside); a tap
/// plays from that part.
private struct WholeSongFormBand: View {
    let draft: WholeSongDraft
    /// Plays from a tick.
    let play: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(draft.project.sections.enumerated()), id: \.element.id) { index, section in
                    Button { play(section.start) } label: {
                        Text(verbatim: section.name).font(.caption.weight(.semibold)).foregroundStyle(Color.ink)
                            .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44)
                            .background(color(section), in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                    }
                    .buttonStyle(StudioQuietButtonStyle(plate: false))
                    .accessibilityIdentifier("song.preview.part.\(index)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("song.preview.form")
    }

    private func color(_ section: MusicDomain.Section) -> Color {
        switch section.backing?.energy {
        case .dense?: .mint
        case .calm?: .bass
        default: .harmony
        }
    }
}

/// What each role plays, with "Change ›" to the genre's instruments for that track.
private struct WholeSongInstruments: View {
    @Bindable var model: WholeSongModel
    let draft: WholeSongDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmallHeading(verbatim: WS.t("Instruments"))
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack {
                    Text(verbatim: row.title).font(.subheadline).foregroundStyle(Color.studioText)
                    Spacer(minLength: 8)
                    change(row.index, role: row.role)
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("song.preview.instrument.\(row.id)")
            }
        }
    }

    private var rows: [(id: String, title: String, index: Int, role: TrackRole)] {
        draft.project.tracks.indices.compactMap { index in
            let track = draft.project.tracks[index]
            guard index != draft.guideIndex, let id = InstrumentTargets.actionID(of: index, in: draft.project) else { return nil }
            let sound = InstrumentCatalog.entry(track.studioSound)?.localizedTitle ?? track.displayName
            return (id.replacingOccurrences(of: " ", with: "-"), track.displayName + " · " + sound, index, track.role)
        }
    }

    private func change(_ index: Int, role: TrackRole) -> some View {
        Menu {
            ForEach(InstrumentCatalog.suggestions(for: draft.genre, role: role), id: \.id) { entry in
                Button(entry.localizedTitle) { model.setInstrument(entry.id, track: index) }
            }
        } label: {
            Text(WS.t("Change ›")).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
    }
}

/// Claude's draft by part, with "Different lyrics" (one more request).
private struct WholeSongLyricsCard: View {
    @Bindable var model: WholeSongModel
    let draft: WholeSongDraft
    @State private var open = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: $open) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(draft.lyricParts, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: draft.project.sections[index].name).font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                            Text(verbatim: draft.project.sections[index].lyrics ?? "").font(.callout).foregroundStyle(Color.studioText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(WS.t("A draft by Claude: change it however you like; the words are yours.")).font(.caption).foregroundStyle(Color.muted)
                }
                .padding(.top, 6)
            } label: {
                Text(WS.t("Lyrics draft")).font(.subheadline.weight(.semibold))
            }
            .accessibilityIdentifier("song.preview.lyrics")
            Button { model.againLyrics() } label: {
                Text(WS.t("Different lyrics · about %@", WholeSongCostText.step(.lyrics, model: model.model))).frame(minHeight: 44)
            }
            .font(.subheadline.weight(.semibold)).accessibilityIdentifier("song.lyrics.again")
        }
        .padding(12)
        .modifier(StudioSurface())
    }
}

// MARK: - Bottom bar

/// The floating actions: Build the song (lime) → Stop (glass) → Sing over it (lime) and Just keep it
/// (glass). One lime action at a time.
private struct WholeSongBottomBar: View {
    @Bindable var model: WholeSongModel
    let applying: Bool
    let take: () -> Void
    let sing: () -> Void

    var body: some View {
        VStack(spacing: StudioMetrics.tight) {
            switch model.phase {
            case .request:
                Button { model.build() } label: { Text(WS.t("Build the song")).glassActionLabel(prominent: true) }
                    .luzFloatingAction(prominent: true).accessibilityIdentifier("song.build")
            case .working:
                Button { model.stop() } label: { Text(WS.t("Stop")).glassActionLabel(prominent: false) }
                    .luzFloatingAction().accessibilityIdentifier("song.stop")
            case .ready:
                Button(action: sing) { Text(WS.t("Sing over it")).glassActionLabel(prominent: true) }
                    .luzFloatingAction(prominent: true).disabled(applying).accessibilityIdentifier("song.sing")
                Button(action: take) {
                    HStack(spacing: StudioMetrics.tight) {
                        if applying { ProgressView() }
                        Text(WS.t("Just keep it"))
                    }
                    .glassActionLabel(prominent: false)
                }
                    .luzFloatingAction().disabled(applying).accessibilityIdentifier("song.take")
            }
        }
        .padding(.horizontal, StudioMetrics.section)
        .padding(.vertical, StudioMetrics.tight)
    }
}

// MARK: - Session

extension Session {
    /// 60 · Opens "Whole song" (from Projects, New project, the empty song, Grid's tools, the
    /// Assistant's example, the first screen), optionally with a description to start from.
    func openWholeSong(_ text: String = "") {
        WholeSongLaunch.pendingText = text
        presentEditor(.wholeSong)
    }

    /// 60 · Applies a whole song: always a new project (the current one is saved first), the song
    /// written into it as one history step, so one Undo brings back the empty project. With `sing`,
    /// the "Voice" audio track comes in the same step and the first chorus is selected.
    /// 84: `levels` are what Listen played it with; a song to sing over takes the parts' balance and keeps its headroom.
    func applyWholeSong(_ draft: WholeSongDraft, name: String, sing: Bool, levels: SongLevels, words: String) async -> Bool {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = typed.isEmpty ? draft.title : typed
        let song = draft.project
        guard await create(name: title, bpm: song.bpm, root: song.keyRoot, minor: song.minor, bars: 4, template: .empty, genre: draft.genre) else { return false }
        let written = WholeSongRules.rebase(song, onto: project, name: title)
        do {
            var candidate = levels.levelled(written, mastered: !sing)
            if sing { try WholeSongRules.addVoiceTrack(to: &candidate) }
            let kit = draft.sounds.map { (pad: -1, asset: $0.asset, data: $0.data) }
            try await applyPalette(candidate, kit: kit, projectID: project.id, revision: project.revision)
        } catch {
            message = error.localizedDescription
            return false
        }
        // 67: at streaming loudness; a sung song keeps headroom for the voice. 84: it came with its levels, or they follow.
        if !sing { SongLevels.remember(written, as: project); autoMaster(words: words) }
        upgradeWhenDownloaded(draft.upgrades, words: words)  // 68
        StyleMemoryStore.shared.recordGenerated(project)  // 74: the next song differs from this one
        let start = sing ? WholeSongRules.singingStart(draft) : 0
        if let start, project.sections.indices.contains(start) { select(project.sections[start]) }
        return true
    }
}

// MARK: - Entry

/// 60 · The "Whole song" card of Projects and New project (72 pt, the hero art as its cover).
/// Quiet: the lime stays with New project.
struct WholeSongEntryCard: View {
    var body: some View {
        HStack(spacing: StudioMetrics.compact) {
            LuzArtTile(asset: "whole-song-hero", symbol: "sparkles", shape: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous), side: 52)
            VStack(alignment: .leading, spacing: StudioMetrics.micro) {
                Text(WS.t("Whole song")).font(.headline).foregroundStyle(Color.studioText)
                Text(WS.t("Describe it; Claude builds it, you sing it")).font(.subheadline).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: StudioMetrics.tight)
            Image(systemName: "chevron.right").foregroundStyle(Color.muted).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
