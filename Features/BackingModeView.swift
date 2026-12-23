import SwiftUI
import UIKit
import MusicDomain

// MARK: - 69 · Backing mode: play live over the song
//
// A full-screen stage page for a musician who plays over a backing track at rehearsals and gigs (a handpan, a guitar, a
// voice): the song's own form, key and tempo, a minus-one part, a click (in one ear for in-ear monitors), section
// pads that cue on the next bar, a vamp, presets saved with the song, a setlist and hands-free control (Page Down plays
// and stops, Page Up cues the next part, a learned MIDI foot switch does either). The setup reaches the audio as
// `Session.backing`, applied to a copy of the song in `Session.sync()` like the practice overlay, so nothing is written
// to the song unless the musician saves a preset.

/// Strings of backing mode (the BackingTrack table, RU and EN).
enum BackingCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "BackingTrack", comment: "Backing mode") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), arguments: arguments) }
}

/// 69 · The state of backing mode, kept by the session so the setlist, the pedal and the setup of the song survive the
/// screen closing and the next song opening under it.
@MainActor @Observable final class BackingTransport {
    unowned let session: Session
    /// The setup of the song that is open (`songID`).
    var setup = BackingSetup()
    private(set) var songID: UUID?
    private(set) var running = false
    /// The part a pad or the pedal cued, and the bar line it lands on (played ticks).
    private(set) var cuedSection: UUID?
    private(set) var cueTick: Int?
    var setlist: Setlist
    var pedals: [BackingPedal]
    var learning: BackingPedal.Action?
    var exporting = false
    var exportProgress = 0.0
    var exportError: String?
    var exportedURL: URL?
    @ObservationIgnored private var cueTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var pendingPreset: String?
    @ObservationIgnored private var pedalValues: [String: Int] = [:]
    @ObservationIgnored private let store: SetlistStore?
    private static let pedalsKey = "backing.pedals"

    init(session: Session) {
        self.session = session
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Backing", isDirectory: true)
        store = folder.map(SetlistStore.init(folder:))
        setlist = store?.load() ?? Setlist()
        pedals = (UserDefaults.standard.data(forKey: Self.pedalsKey).flatMap { try? JSONDecoder().decode([BackingPedal].self, from: $0) }) ?? []
    }

    // MARK: The screen

    /// The screen appeared: the setup plays, the screen stays awake, the pedal listens.
    func begin() {
        guard !running else { return }
        running = true
        ScreenAwake.hold(.backingMode, true)
        session.finishTake()
        songChanged()
        session.midi.onPedal = { [weak self] channel, controller, value in self?.pedal(channel: channel, controller: controller, value: value) ?? false }
    }

    /// The screen went away: the song plays as it is again, the screen may sleep.
    func end() {
        guard running else { return }
        running = false
        cancelCue()
        learning = nil
        session.audio.stop()
        session.backing = nil
        session.sync()
        session.midi.onPedal = nil
        ScreenAwake.hold(.backingMode, false)
    }

    /// Another song opened (the setlist, or the first time): its own setup, the preset the setlist names.
    func songChanged() {
        if songID != session.project.id {
            songID = session.project.id
            setup = BackingSetup()
            cancelCue()
        }
        if let name = pendingPreset {
            pendingPreset = nil
            if let preset = BackingPreset.named(name, in: session.project) { setup = preset.setup }
        }
        apply()
    }

    func apply() {
        guard running else { return }
        session.backing = setup
        session.sync()
    }

    func update(_ change: (inout BackingSetup) -> Void) {
        change(&setup)
        apply()
    }

    // MARK: What plays

    var played: Project { session.backingResolution?.played ?? session.project }
    var refusals: [BackingRefusal] { session.backingResolution?.refusals ?? [] }
    var playing: Bool { session.audio.playing }
    var tick: Double { session.audio.tick }
    var currentIndex: Int? { BackingCue.sectionIndex(at: tick, in: played) }
    var position: BackingPosition? { BackingCue.position(at: tick, in: played) }

    /// What comes next: the cued part, the vamped part again, or the part after this one.
    var nextSection: MusicDomain.Section? {
        if let cuedSection, let section = played.sections.first(where: { $0.id == cuedSection }) { return section }
        if let vamp = setup.loopSection, let index = currentIndex, played.sections[index].id == vamp { return played.sections[index] }
        return BackingCue.nextSection(at: tick, in: played)
    }

    func name(_ section: MusicDomain.Section) -> String {
        section.id == BackingSetup.countInSectionID ? BackingCopy.text("Count-in") : section.name
    }

    // MARK: Transport

    func togglePlay() {
        if playing { stop(); return }
        guard session.ensureAudio() else { return }
        apply()
        let resolution = session.backingResolution
        let range = resolution?.loop ?? 0..<played.length
        var start = Int(tick)
        if !range.contains(start) || start >= played.length - ppq { start = range.lowerBound }
        session.audio.seek(start)
        // From the top the count-in bars are part of the timeline; anywhere else the kernel counts one bar in.
        let countIn = (setup.click?.countInBars ?? 0) > 0
        let fromTop = start == 0 && (resolution?.countInTicks ?? 0) > 0
        session.audio.play(countInBPM: countIn && !fromTop ? played.bpm : nil)
        Luz.Haptics.transportStart()
    }

    func stop() {
        cancelCue()
        session.audio.stop()
        Luz.Haptics.transportStop()
    }

    /// Back to the first bar (the count-in when there is one).
    func toTop() {
        cancelCue()
        session.audio.seek(0)
    }

    /// A pad: stopped, the part plays from its start; playing, it is cued on the next bar line (a second tap cancels).
    func cue(_ id: UUID) {
        guard let section = played.sections.first(where: { $0.id == id }) else { return }
        if !playing {
            if setup.loopSection != nil, setup.loopSection != id { setup.loopSection = id; apply() }
            session.audio.seek(section.start)
            togglePlay()
            return
        }
        if cuedSection == id { cancelCue(); return }
        session.audio.refreshClock()
        let now = session.audio.tick
        let target = min(BackingCue.nextBar(after: now), played.length)
        let seconds = BackingCue.seconds(from: now, to: target, bpm: played.bpm)
        cuedSection = id; cueTick = target
        Luz.Haptics.selection()
        cueTask?.cancel()
        // The seek goes in a few milliseconds before the bar line, so the audio thread takes it at the line.
        let deadline = ContinuousClock.now + .milliseconds(max(0, Int(seconds * 1000) - 4))
        cueTask = Task { @MainActor [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            self.land(id)
        }
    }

    /// The pedal and Page Up: the part after the cued one, else after the one playing.
    func cueNext() {
        let from = cuedSection.flatMap { id in played.sections.first { $0.id == id } }
        let next = from.flatMap { BackingCue.section(after: $0.id, in: played) } ?? (from == nil ? BackingCue.nextSection(at: tick, in: played) : nil)
        guard let next else { return }
        cue(next.id)
    }

    private func land(_ id: UUID) {
        cueTask = nil
        guard playing, let section = played.sections.first(where: { $0.id == id }) else { cuedSection = nil; cueTick = nil; return }
        // A vamp follows the cued part.
        if setup.loopSection != nil, setup.loopSection != id { setup.loopSection = id; apply() }
        session.audio.seek(section.start)
        cuedSection = nil; cueTick = nil
    }

    func cancelCue() {
        cueTask?.cancel(); cueTask = nil
        cuedSection = nil; cueTick = nil
    }

    /// Vamp on the part playing now (the first part from the count-in), or let the song play on.
    func toggleVamp() {
        if setup.loopSection != nil { update { $0.loopSection = nil }; return }
        let index = currentIndex ?? 0
        let section = played.sections[index].id == BackingSetup.countInSectionID && played.sections.count > 1 ? played.sections[index + 1] : played.sections[index]
        update { $0.loopSection = section.id }
        Luz.Haptics.loopSet()
    }

    // MARK: Presets

    var presets: [BackingPreset] { session.project.backingPresets ?? [] }
    var suggestions: [BackingPreset] {
        let saved = Set(presets.map(\.name))
        return BackingPreset.suggestions(for: session.project).filter { !saved.contains($0.name) && !saved.contains(BackingCopy.text($0.name)) }
    }

    func applyPreset(_ preset: BackingPreset) {
        setup = preset.setup
        apply()
        Luz.Haptics.selection()
    }

    /// Saves the setup with the song (one edit, one Undo).
    func savePreset(_ name: String) {
        let setup = self.setup
        session.edit { try BackingPreset.save(name, setup: setup, in: &$0) }
    }

    func deletePreset(_ name: String) {
        session.edit { BackingPreset.delete(name, in: &$0) }
    }

    // MARK: Setlist

    func saveSetlist() {
        do { try store?.save(setlist) } catch { session.message = error.localizedDescription }
    }

    func addCurrentSong() {
        setlist.append(session.project.id)
        saveSetlist()
    }

    func add(_ id: UUID) {
        setlist.append(id)
        saveSetlist()
    }

    func open(_ entry: Setlist.Entry) {
        setlist.select(entry.id)
        saveSetlist()
        if entry.projectID == session.project.id {
            if let name = entry.preset, let preset = BackingPreset.named(name, in: session.project) { applyPreset(preset) }
            return
        }
        stop()
        pendingPreset = entry.preset
        let id = entry.projectID
        Task { @MainActor in
            await session.openStored(id)
            if session.project.id != id { pendingPreset = nil }
            songChanged()
        }
    }

    func nextSong() { if let entry = setlist.entries.indices.contains((setlist.current ?? -1) + 1) ? setlist.entries[(setlist.current ?? -1) + 1] : nil { open(entry) } }
    func previousSong() { if let index = setlist.current, index > 0 { open(setlist.entries[index - 1]) } }

    func title(_ entry: Setlist.Entry) -> String {
        if entry.projectID == session.project.id { return session.project.name }
        return session.entries.first { $0.id == entry.projectID }?.summary?.name ?? BackingCopy.text("Song not found")
    }

    // MARK: Pedal

    func learn(_ action: BackingPedal.Action) {
        learning = learning == action ? nil : action
    }

    func forget(_ action: BackingPedal.Action) {
        pedals.removeAll { $0.action == action }
        savePedals()
    }

    func pedal(for action: BackingPedal.Action) -> BackingPedal? { pedals.first { $0.action == action } }

    /// A controller message from MIDI: learned, acted on (on the press), or left to the studio's mappings.
    func pedal(channel: Int, controller: Int, value: Int) -> Bool {
        let key = "\(channel):\(controller)", previous = pedalValues[key]
        pedalValues[key] = value
        if let action = learning {
            guard BackingPedal.pressed(previous: previous, value: value) else { return true }
            pedals.removeAll { $0.action == action || $0.matches(channel: channel, controller: controller) }
            pedals.append(BackingPedal(action: action, channel: channel, controller: controller))
            learning = nil
            savePedals()
            Luz.Haptics.success()
            return true
        }
        guard running, let pedal = pedals.first(where: { $0.matches(channel: channel, controller: controller) }) else { return false }
        if BackingPedal.pressed(previous: previous, value: value) {
            switch pedal.action {
            case .playStop: togglePlay()
            case .nextSection: cueNext()
            }
        }
        return true
    }

    private func savePedals() {
        if let data = try? JSONEncoder().encode(pedals) { UserDefaults.standard.set(data, forKey: Self.pedalsKey) }
    }

    // MARK: Export

    /// Renders a backing file (WAV, or AAC for the mixes) off the screen; `exportedURL` is ready to share.
    func export(_ kind: BackingExportKind, aac: Bool) {
        exportTask?.cancel()
        exporting = true; exportProgress = 0; exportError = nil; exportedURL = nil
        let song = session.project, setup = self.setup, live = session.audio.samples
        let takes = TuneRenderQueue.shared.takeSource(wrapping: session.audio.takeSource)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GrillaBacking-" + UUID().uuidString)
        let safe = String(song.name.prefix(60)).components(separatedBy: CharacterSet(charactersIn: "/\\").union(.controlCharacters)).joined(separator: "-")
        let suffix = switch kind {
        case .mix: BackingCopy.text("backing")
        case .mixWithClick: BackingCopy.text("backing with click")
        case .clickStem: BackingCopy.text("click")
        case .stems: BackingCopy.text("stems")
        }
        let encodes = aac && (kind == .mix || kind == .mixWithClick)
        exportTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.session.finishExportInstruments() }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let snapshot = (try? BackingExport.project(kind, setup: setup, song: song).played) ?? song
                let samples = await self.session.exportInstruments(for: snapshot, samples: live)
                let progress: @Sendable (Double) -> Void = { [weak self] value in Task { @MainActor in self?.exportProgress = encodes ? value * 0.9 : value } }
                let file = folder.appendingPathComponent(safe + " · " + suffix).appendingPathExtension(kind == .stems ? "zip" : "wav")
                var result = try await BackingExport.render(kind, setup: setup, song: song, to: file, settings: WAVSettings(), samples: samples, takes: takes, progress: progress)
                if encodes {
                    let m4a = file.deletingPathExtension().appendingPathExtension("m4a")
                    try await Task.detached(priority: .userInitiated) { try AACEncoder.encode(wav: file, to: m4a) }.value
                    try? FileManager.default.removeItem(at: file)
                    result = m4a
                }
                try Task.checkCancellation()
                self.exportedURL = result; self.exportProgress = 1; self.exporting = false
                Luz.Haptics.success()
            } catch {
                try? FileManager.default.removeItem(at: folder)
                self.exporting = false
                if !(error is CancellationError) { self.exportError = error.localizedDescription }
            }
        }
    }

    func cancelExport() { exportTask?.cancel(); exportTask = nil; exporting = false }
}

// MARK: - The screen

struct BackingModeView: View {
    @Bindable var session: Session
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var naming = false
    @State private var presetName = ""
    @State private var aac = false
    private var transport: BackingTransport { session.backingTransport }
    private var played: Project { transport.played }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BackingStatusCard(transport: transport, songName: session.project.name, summary: summary)
                    transportButtons
                    pads
                    refusals
                    tempoAndKey
                    myPart
                    click
                    presets
                    export
                    setlist
                    pedal
                }
                .padding(18)
            }
            .background(Color.ink)
            .navigationTitle(Text(verbatim: BackingCopy.text("Backing track")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "backing.close") { session.sheet = nil } }
            }
            .background(keyCommands)
        }
        .presentationDetents([.large])
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        // A downward swipe must not stop a running song on stage; Close stays.
        .interactiveDismissDisabled(transport.playing)
        .onAppear { transport.begin() }
        .onDisappear { transport.end() }
        .onChange(of: session.project.id) { _, _ in transport.songChanged() }
        .alert(Text(verbatim: BackingCopy.text("Save as preset")), isPresented: $naming) {
            TextField(text: $presetName) { Text(verbatim: BackingCopy.text("Preset name")) }
            Button(BackingCopy.text("Save")) { transport.savePreset(presetName) }
                .disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(BackingCopy.text("Cancel"), role: .cancel) {}
        } message: {
            Text(verbatim: BackingCopy.text("The tempo, key, your part and the click are saved with this song."))
        }
    }

    // MARK: Hands-free keys

    /// Page Down plays and stops, Page Up cues the next part (page-turner pedals send these); space plays too.
    private var keyCommands: some View {
        Group {
            Button(BackingCopy.text("Play or stop (pedal)")) { transport.togglePlay() }.keyboardShortcut(.pageDown, modifiers: [])
            Button(BackingCopy.text("Cue the next part (pedal)")) { transport.cueNext() }.keyboardShortcut(.pageUp, modifiers: [])
            Button(BackingCopy.text("Play or stop")) { transport.togglePlay() }.keyboardShortcut(.space, modifiers: [])
        }
        // 84: a foot that stays on the pedal plays once, not play, stop, play.
        .buttonRepeatBehavior(.disabled)
        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }

    // MARK: Now and next

    private var setup: BackingSetup { transport.setup }

    private var summary: String {
        var parts = [BackingCopy.format("%d BPM", Int(played.bpm.rounded()))]
        parts.append(played.keyName)
        if setup.tempoPercent != 100 { parts.append(BackingCopy.format("Tempo %d%%", setup.tempoPercent)) }
        if setup.click != nil { parts.append(BackingCopy.text("Click on")) }
        return parts.joined(separator: " · ")
    }

    private var transportButtons: some View {
        HStack(spacing: 10) {
            Button { transport.togglePlay() } label: {
                Label(BackingCopy.text(transport.playing ? "Stop" : "Play"), systemImage: transport.playing ? "stop.fill" : "play.fill")
                    .font(.title2.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 72)
            }
            .buttonStyle(StudioActionStyle(prominent: true))
            .accessibilityIdentifier("backing.play")
            Button { transport.toTop() } label: {
                Image(systemName: "backward.end.fill").font(.title2).frame(width: 72, height: 72)
            }
            .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.pad))
            .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.pad, style: .continuous))
            .accessibilityLabel(Text(verbatim: BackingCopy.text("Back to the top")))
            .accessibilityIdentifier("backing.top")
        }
    }

    // MARK: Section pads

    private var pads: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SmallHeading(verbatim: BackingCopy.text("Parts · cue on the next bar"))
                Spacer()
                Button { transport.toggleVamp() } label: {
                    Label(BackingCopy.text(setup.loopSection == nil ? "Vamp this part" : "Play on"), systemImage: setup.loopSection == nil ? "repeat" : "arrow.right.to.line")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44).padding(.horizontal, 12)
                }
                .buttonStyle(StudioQuietButtonStyle(radius: 22))
                .foregroundStyle(setup.loopSection == nil ? Color.studioText : Color.mint)
                .accessibilityIdentifier("backing.vamp")
            }
            LazyVGrid(columns: dynamicType.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(played.sections.filter { $0.id != BackingSetup.countInSectionID }) { section in BackingPartPad(transport: transport, section: section) }
            }
        }
    }

    @ViewBuilder private var refusals: some View {
        if !transport.refusals.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(transport.refusals, id: \.self) { refusal in
                    Label(BackingCopy.text(refusal.message), systemImage: "info.circle").font(.footnote).foregroundStyle(Color.muted)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(StudioSurface())
            .accessibilityIdentifier("backing.refusals")
        }
    }

    // MARK: Tempo and key

    private var tempoAndKey: some View {
        VStack(alignment: .leading, spacing: 12) {
            stepper(title: BackingCopy.text("Tempo"), value: BackingCopy.format("%d%% · %d BPM", setup.tempoPercent, Int(played.bpm.rounded())),
                    minus: { transport.update { $0 = $0.steppingTempo(by: -1) } }, plus: { transport.update { $0 = $0.steppingTempo(by: 1) } },
                    reset: setup.tempoPercent == 100 ? nil : { transport.update { $0.tempoPercent = 100 } }, id: "tempo",
                    minusLabel: BackingCopy.text("Slower by 5%"), plusLabel: BackingCopy.text("Faster by 5%"))
            stepper(title: BackingCopy.text("Key"), value: setup.semitones == 0 ? played.keyName : BackingCopy.format("%+d · %@", setup.semitones, played.keyName),
                    minus: { transport.update { $0 = $0.steppingKey(by: -1) } }, plus: { transport.update { $0 = $0.steppingKey(by: 1) } },
                    reset: setup.semitones == 0 ? nil : { transport.update { $0.semitones = 0 } }, id: "key",
                    minusLabel: BackingCopy.text("A semitone down"), plusLabel: BackingCopy.text("A semitone up"))
        }
        .padding(14).modifier(StudioSurface())
    }

    private func stepper(title: String, value: String, minus: @escaping () -> Void, plus: @escaping () -> Void, reset: (() -> Void)?, id: String,
                         minusLabel: String, plusLabel: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.footnote.weight(.semibold)).foregroundStyle(Color.muted)
                Text(verbatim: value).font(.title3.weight(.semibold).monospacedDigit()).lineLimit(2).minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 6)
            if let reset {
                Button(action: reset) { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44) }
                    .accessibilityLabel(Text(verbatim: BackingCopy.format("Reset %@", title))).accessibilityIdentifier("backing.\(id).reset")
            }
            Button(action: minus) { Image(systemName: "minus").font(.title3.weight(.semibold)).frame(width: 56, height: 56) }
                .background(Color.raised, in: Circle()).accessibilityLabel(Text(verbatim: minusLabel)).accessibilityIdentifier("backing.\(id).minus")
            Button(action: plus) { Image(systemName: "plus").font(.title3.weight(.semibold)).frame(width: 56, height: 56) }
                .background(Color.raised, in: Circle()).accessibilityLabel(Text(verbatim: plusLabel)).accessibilityIdentifier("backing.\(id).plus")
        }
        .foregroundStyle(Color.studioText)
    }

    // MARK: My part

    private var parts: [(id: UUID, name: String)] {
        let tracks: [(id: UUID, name: String)] = played.tracks.filter { $0.id != ClickTrack.id && (!$0.clips.isEmpty || $0.role == .bass) }.map { (id: $0.id, name: $0.displayName) }
        let lanes: [(id: UUID, name: String)] = (played.audioTracks ?? []).filter { !$0.clips.isEmpty }.map { (id: $0.id, name: $0.name) }
        return tracks + lanes
    }

    private var myPart: some View {
        VStack(alignment: .leading, spacing: 10) {
            SmallHeading(verbatim: BackingCopy.text("My part"))
            ForEach(parts, id: \.id) { part in
                Toggle(isOn: Binding(get: { setup.mine.contains(part.id) }, set: { on in transport.update { if on { $0.mine.insert(part.id) } else { $0.mine.remove(part.id) } } })) {
                    Text(verbatim: part.name)
                }
                .tint(.mint).frame(minHeight: 44)
                .accessibilityHint(Text(verbatim: BackingCopy.text("On: you play this part, so the backing leaves it out.")))
            }
            Picker(selection: Binding(get: { setup.mineLevel }, set: { level in transport.update { $0.mineLevel = level } })) {
                Text(verbatim: BackingCopy.text("Off")).tag(BackingPartLevel.off)
                Text(verbatim: BackingCopy.text("Quiet")).tag(BackingPartLevel.quiet)
            } label: { Text(verbatim: BackingCopy.text("My part plays")) }
            .pickerStyle(.segmented)
            .disabled(setup.mine.isEmpty)
            .accessibilityIdentifier("backing.mine.level")
        }
        .padding(14).modifier(StudioSurface())
    }

    // MARK: Click

    private var clickBinding: Binding<ClickSetup> {
        Binding(get: { setup.click ?? ClickSetup() }, set: { value in transport.update { $0.click = value } })
    }

    private var click: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { setup.click != nil }, set: { on in transport.update { $0.click = on ? ClickSetup() : nil } })) {
                Label(BackingCopy.text("Click"), systemImage: "metronome").font(.headline)
            }
            .tint(.mint).frame(minHeight: 44).accessibilityIdentifier("backing.click")
            if setup.click != nil {
                Picker(selection: clickBinding.countInBars) {
                    ForEach(ClickSetup.countInChoices, id: \.self) { bars in
                        Text(verbatim: BackingCopy.text(bars == 0 ? "No count-in" : bars == 1 ? "1-bar count-in" : "2-bar count-in")).tag(bars)
                    }
                } label: { Text(verbatim: BackingCopy.text("Count-in")) }
                .pickerStyle(.segmented).accessibilityIdentifier("backing.countin")
                Toggle(isOn: clickBinding.split) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: BackingCopy.text("Split the ears"))
                        Text(verbatim: BackingCopy.text("The backing in the left ear, the click in the right, for in-ear monitors."))
                            .font(.caption).foregroundStyle(Color.muted)
                    }
                }
                .tint(.mint).frame(minHeight: 44).accessibilityIdentifier("backing.split")
                Toggle(isOn: clickBinding.accent) { Text(verbatim: BackingCopy.text("Accent the first beat")) }.tint(.mint).frame(minHeight: 44)
                Picker(selection: clickBinding.sound) {
                    Text(verbatim: BackingCopy.text("Beep")).tag(MetronomeSettings.Sound.beep)
                    Text(verbatim: BackingCopy.text("High")).tag(MetronomeSettings.Sound.high)
                    Text(verbatim: BackingCopy.text("Low")).tag(MetronomeSettings.Sound.low)
                } label: { Text(verbatim: BackingCopy.text("Sound")) }
                .pickerStyle(.segmented)
                HStack {
                    Text(verbatim: BackingCopy.text("Click level"))
                    Slider(value: clickBinding.levelDB, in: ClickSetup.levelRange, step: 1)
                        .accessibilityValue(Text(verbatim: BackingCopy.format("%d dB", Int(clickBinding.wrappedValue.levelDB))))
                }
                .frame(minHeight: 44)
            }
        }
        .padding(14).modifier(StudioSurface())
    }

    // MARK: Presets

    private var presets: some View {
        HStack(spacing: 10) {
            Menu {
                if !transport.presets.isEmpty {
                    ForEach(transport.presets) { preset in
                        Button(preset.name) { transport.applyPreset(preset) }
                    }
                    Divider()
                }
                ForEach(transport.suggestions) { preset in
                    Button(BackingCopy.text(preset.name)) { transport.applyPreset(BackingPreset(name: BackingCopy.text(preset.name), setup: preset.setup)) }
                }
                Divider()
                Button(BackingCopy.text("The song as it is")) { transport.applyPreset(BackingPreset(name: "", setup: BackingSetup())) }
                if !transport.presets.isEmpty {
                    Menu(BackingCopy.text("Delete a preset")) {
                        ForEach(transport.presets) { preset in
                            Button(preset.name, role: .destructive) { transport.deletePreset(preset.name) }
                        }
                    }
                }
            } label: {
                Label(BackingCopy.text("Presets"), systemImage: "slider.horizontal.3").menuLabel()
            }
            .accessibilityIdentifier("backing.presets")
            Button { presetName = ""; naming = true } label: {
                Label(BackingCopy.text("Save as preset"), systemImage: "square.and.arrow.down").frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(StudioActionStyle(prominent: false))
            .accessibilityIdentifier("backing.preset.save")
        }
    }

    // MARK: Export

    private var export: some View {
        VStack(alignment: .leading, spacing: 10) {
            SmallHeading(verbatim: BackingCopy.text("Export the backing"))
            Picker(selection: $aac) {
                Text(verbatim: "WAV").tag(false)
                Text(verbatim: "AAC").tag(true)
            } label: { Text(verbatim: BackingCopy.text("Format")) }
            .pickerStyle(.segmented)
            Menu {
                Button(BackingCopy.text("Backing mix")) { transport.export(.mix, aac: aac) }
                Button(BackingCopy.text("Backing with click")) { transport.export(.mixWithClick, aac: aac) }.disabled(setup.click == nil)
                Button(BackingCopy.text("Click stem (WAV)")) { transport.export(.clickStem, aac: false) }.disabled(setup.click == nil)
                Button(BackingCopy.text("Stems with the click (ZIP)")) { transport.export(.stems, aac: false) }
            } label: {
                Label(BackingCopy.text("Export…"), systemImage: "square.and.arrow.up").menuLabel()
            }
            .disabled(transport.exporting)
            .accessibilityIdentifier("backing.export")
            if transport.exporting {
                HStack {
                    ProgressView(value: transport.exportProgress).tint(.mint)
                    Button(BackingCopy.text("Cancel")) { transport.cancelExport() }.frame(minHeight: 44)
                }
            }
            if let url = transport.exportedURL {
                ShareLink(item: url) {
                    Label(BackingCopy.format("Share %@", url.lastPathComponent), systemImage: "square.and.arrow.up").font(.subheadline).frame(minHeight: 44)
                }
                .accessibilityIdentifier("backing.export.share")
            }
            if let error = transport.exportError {
                Text(verbatim: error).font(.footnote).foregroundStyle(Color.record)
            }
            Text(verbatim: BackingCopy.text("Every file starts with the count-in bars, so the mix, the click and the stems line up."))
                .font(.caption).foregroundStyle(Color.muted)
        }
        .padding(14).modifier(StudioSurface())
    }

    // MARK: Setlist

    private var setlist: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SmallHeading(verbatim: BackingCopy.text("Setlist"))
                Spacer()
                Menu {
                    Button(BackingCopy.text("Add this song")) { transport.addCurrentSong() }
                    Divider()
                    ForEach(session.entries.filter { $0.summary != nil }.prefix(60)) { entry in
                        Button(entry.summary?.name ?? "") { transport.add(entry.id) }
                    }
                } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text(verbatim: BackingCopy.text("Add a song")))
                .accessibilityIdentifier("backing.setlist.add")
            }
            if transport.setlist.entries.isEmpty {
                Text(verbatim: BackingCopy.text("Add tonight's songs in order. Next and Previous open them here, with their presets."))
                    .font(.footnote).foregroundStyle(Color.muted)
            }
            ForEach(Array(transport.setlist.entries.enumerated()), id: \.element.id) { index, entry in
                setlistRow(entry, index: index)
            }
            if !transport.setlist.entries.isEmpty {
                HStack(spacing: 10) {
                    Button { transport.previousSong() } label: {
                        Label(BackingCopy.text("Previous song"), systemImage: "backward.fill").frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(StudioActionStyle(prominent: false)).disabled(!transport.setlist.hasPrevious)
                    .accessibilityIdentifier("backing.setlist.previous")
                    Button { transport.nextSong() } label: {
                        Label(BackingCopy.text("Next song"), systemImage: "forward.fill").frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(StudioActionStyle(prominent: false)).disabled(!transport.setlist.hasNext)
                    .accessibilityIdentifier("backing.setlist.next")
                }
            }
        }
        .padding(14).modifier(StudioSurface())
    }

    private func setlistRow(_ entry: Setlist.Entry, index: Int) -> some View {
        let current = transport.setlist.current == index
        return HStack(spacing: 8) {
            Button { transport.open(entry) } label: {
                HStack {
                    Text(verbatim: "\(index + 1).").font(.body.monospacedDigit()).foregroundStyle(Color.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: transport.title(entry)).font(.body.weight(current ? .semibold : .regular))
                        if let preset = entry.preset { Text(verbatim: BackingCopy.text(preset)).font(.caption).foregroundStyle(Color.muted) }
                    }
                    Spacer(minLength: 4)
                    if current { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.mint).accessibilityHidden(true) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(verbatim: current ? BackingCopy.text("Now") : ""))
            Menu {
                Menu(BackingCopy.text("Preset")) {
                    Button(BackingCopy.text("The song as it is")) { setPreset(nil, of: entry) }
                    ForEach(presetNames(for: entry), id: \.self) { name in
                        Button(BackingCopy.text(name)) { setPreset(name, of: entry) }
                    }
                }
                Button(BackingCopy.text("Move up")) { transport.setlist.move(entry.id, by: -1); transport.saveSetlist() }.disabled(index == 0)
                Button(BackingCopy.text("Move down")) { transport.setlist.move(entry.id, by: 1); transport.saveSetlist() }.disabled(index == transport.setlist.entries.count - 1)
                Button(BackingCopy.text("Remove from the setlist"), role: .destructive) { transport.setlist.remove(entry.id); transport.saveSetlist() }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }
            .accessibilityLabel(Text(verbatim: BackingCopy.format("Options for %@", transport.title(entry))))
        }
    }

    /// The open song's presets and suggestions; another song names only the suggestions (its presets load with it).
    private func presetNames(for entry: Setlist.Entry) -> [String] {
        let suggested = ["Without melody", "Without bass", "Without drums", "Just drums and bass"]
        guard entry.projectID == session.project.id else { return suggested }
        return transport.presets.map(\.name) + BackingPreset.suggestions(for: session.project).map(\.name)
    }

    private func setPreset(_ name: String?, of entry: Setlist.Entry) {
        guard let index = transport.setlist.entries.firstIndex(where: { $0.id == entry.id }) else { return }
        transport.setlist.entries[index].preset = name
        transport.saveSetlist()
    }

    // MARK: Pedal

    private var pedal: some View {
        VStack(alignment: .leading, spacing: 10) {
            SmallHeading(verbatim: BackingCopy.text("Hands-free"))
            Text(verbatim: BackingCopy.text("Page-turner pedals: Page Down plays and stops, Page Up cues the next part. A MIDI foot switch can learn either (connect it in MIDI devices)."))
                .font(.footnote).foregroundStyle(Color.muted)
            ForEach(BackingPedal.Action.allCases, id: \.self) { action in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: BackingCopy.text(action == .playStop ? "Play or stop" : "Cue the next part"))
                        Text(verbatim: transport.learning == action ? BackingCopy.text("Press the pedal…") : transport.pedal(for: action).map { BackingCopy.format("Ch %d · CC %d", $0.channel + 1, $0.controller) } ?? BackingCopy.text("Not set"))
                            .font(.caption).foregroundStyle(transport.learning == action ? Color.mint : Color.muted)
                    }
                    Spacer()
                    if transport.pedal(for: action) != nil {
                        Button(BackingCopy.text("Forget")) { transport.forget(action) }.frame(minHeight: 44)
                    }
                    Button(BackingCopy.text(transport.learning == action ? "Cancel" : "Learn")) { transport.learn(action) }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("backing.pedal.\(action.rawValue)")
                }
            }
        }
        .padding(14).modifier(StudioSurface())
    }
}

private extension View {
    /// 69 · A menu's label drawn like a quiet action (a raised capsule, 48 pt), since a Menu takes no button style.
    func menuLabel() -> some View {
        font(.headline)
            .foregroundStyle(Color.mint)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Color.raised, in: Capsule(style: .continuous))
            .overlay { Capsule(style: .continuous).strokeBorder(Color.outline, lineWidth: 0.75).allowsHitTesting(false) }
            .contentShape(Capsule(style: .continuous))
    }
}

// 84: the card and the parts follow the song thirty times a second, so they are views of their own; the screen around them holds menus,
// pickers and a text field.

/// What plays now, its bar and beat, and what comes next.
private struct BackingStatusCard: View {
    let transport: BackingTransport
    let songName: String
    let summary: String
    @Environment(\.dynamicTypeSize) private var dynamicType
    private var played: Project { transport.played }
    private var setup: BackingSetup { transport.setup }

    var body: some View {
        let current = transport.currentIndex.map { played.sections[$0] }
        let position = transport.position
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: current.map { transport.name($0) } ?? songName)
                    .font(.system(.largeTitle, weight: .bold)).tracking(-0.8)
                    .lineLimit(dynamicType.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.6)
                Spacer(minLength: 8)
                if let position {
                    Text(verbatim: "\(position.bar):\(position.beat)")
                        .font(.system(.title, design: .monospaced, weight: .semibold))
                        .foregroundStyle(Color.mint)
                        .accessibilityLabel(Text(verbatim: BackingCopy.format("Bar %d of %d, beat %d", position.bar, position.bars, position.beat)))
                }
            }
            if let next = transport.nextSection {
                let landing = transport.cuedSection != nil ? BackingCopy.text("on the next bar") : setup.loopSection == next.id ? BackingCopy.text("vamping") : BackingCopy.text("next")
                Text(verbatim: BackingCopy.format("Next: %@ · %@", transport.name(next), landing))
                    .font(.title3.weight(.medium)).foregroundStyle(transport.cuedSection != nil ? Color.mint : Color.muted)
            }
            Text(verbatim: summary).font(.subheadline).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("backing.status")
    }
}

/// One part of the song: plays from it, or cues it for the next bar.
private struct BackingPartPad: View {
    let transport: BackingTransport
    let section: MusicDomain.Section
    @Environment(\.dynamicTypeSize) private var dynamicType
    private var played: Project { transport.played }
    private var setup: BackingSetup { transport.setup }

    var body: some View {
        let active = transport.currentIndex.map { played.sections[$0].id == section.id } ?? false
        let cued = transport.cuedSection == section.id
        let vamp = setup.loopSection == section.id
        return Button { transport.cue(section.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(verbatim: section.name).font(.title3.weight(.semibold)).lineLimit(dynamicType.isAccessibilitySize ? 3 : 1)
                    Spacer(minLength: 4)
                    if vamp { Image(systemName: "repeat").accessibilityHidden(true) }
                }
                Text(verbatim: BackingCopy.format("Bars: %d", section.length / barTicks)).font(.caption).foregroundStyle(Color.muted)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .litInstrument(SongFormStyle.color(for: section), isDown: active && !cued, radius: Luz.Radius.pad)
            .overlay {
                if cued {
                    RoundedRectangle(cornerRadius: Luz.Radius.pad, style: .continuous)
                        .strokeBorder(SongFormStyle.color(for: section), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(StudioQuietButtonStyle(plate: false))
        .accessibilityLabel(Text(verbatim: section.name))
        .accessibilityValue(Text(verbatim: [active ? BackingCopy.text("Playing") : nil, cued ? BackingCopy.text("Cued for the next bar") : nil, vamp ? BackingCopy.text("Vamping") : nil].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityHint(Text(verbatim: BackingCopy.text(transport.playing ? "Starts on the next bar." : "Plays from this part.")))
        .accessibilityIdentifier("backing.part.\(section.name)")
    }
}
