import SwiftUI
import AVFoundation
import AudioDSP
import UniformTypeIdentifiers
import MusicDomain

/// I42 · A player for working out a song by ear: loop a passage, slow it down without
/// changing pitch, shift the pitch, while the studio's transport is stopped.
/// 61: practice 2.0 keeps it for a file practised without separating (design §1.9).
@MainActor @Observable final class PracticePlayer {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private var file: AVAudioFile?
    var title = ""
    var duration: Double = 0
    var loopStart: Double = 0
    var loopEnd: Double = 0
    var rate: Double = 1 { didSet { timePitch.rate = Float(rate) } }
    var semitones: Double = 0 { didSet { timePitch.pitch = Float(semitones * 100) } }
    var playing = false
    var error: String?
    /// 61 · The local copy of the file ("Separate ›" hands it to "Any song").
    private(set) var source: URL?

    init() {
        engine.attach(node); engine.attach(timePitch)
        engine.connect(node, to: timePitch, format: nil)
        engine.connect(timePitch, to: engine.mainMixerNode, format: nil)
    }

    /// 84 · The whole chain in the file's format. The time stretch takes one format at both ends: with only its input
    /// changed the engine refused to start (-10868) for every file that is not in the output's own format, a mono one
    /// for instance. The mixer converts for the output.
    private func connect(_ format: AVAudioFormat) {
        engine.stop()
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(timePitch)
        engine.connect(node, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)
    }

    func load(_ url: URL) {
        stop()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            // Copy first: the security scope ends when this returns, the player reads later.
            let local = FileManager.default.temporaryDirectory.appendingPathComponent("Practice-" + UUID().uuidString).appendingPathExtension(url.pathExtension)
            try FileManager.default.copyItem(at: url, to: local)
            let opened = try AVAudioFile(forReading: local)
            file = opened
            source = local
            title = url.deletingPathExtension().lastPathComponent
            duration = Double(opened.length) / opened.processingFormat.sampleRate
            loopStart = 0; loopEnd = duration
            connect(opened.processingFormat)
            error = nil
        } catch { self.error = NSLocalizedString("This file could not be read as audio.", comment: "Chord import") }
    }

    func play() {
        guard let file, loopEnd > loopStart else { return }
        do { if !engine.isRunning { try engine.start() } } catch {
            // 84: a sentence with what to do, not the system's error number.
            self.error = NSLocalizedString("Audio could not start. Check the audio route and retry.", comment: "Audio startup")
            return
        }
        error = nil
        node.stop()
        scheduleLoop(file)
        node.play()
        playing = true
    }

    private func scheduleLoop(_ file: AVAudioFile) {
        let rate = file.processingFormat.sampleRate
        let start = AVAudioFramePosition(loopStart * rate), frames = AVAudioFrameCount(max(1, (loopEnd - loopStart) * rate))
        node.scheduleSegment(file, startingFrame: start, frameCount: frames, at: nil) { [weak self] in
            Task { @MainActor in guard let self, self.playing, let file = self.file else { return }; self.scheduleLoop(file) }
        }
    }

    func stop() { playing = false; node.stop(); if engine.isRunning { engine.pause() } }

    /// 61 · UI tests (`--practice-file-fixture`): a 12 s tone written to a temporary file stands in for the picker.
    static func fixtureFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Practice fixture.caf")
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000 * 12), let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = buffer.frameCapacity
        for index in 0..<Int(buffer.frameLength) { samples[index] = Float(0.2 * sin(2 * Double.pi * 220 * Double(index) / 48_000)) }
        try? FileManager.default.removeItem(at: url)
        do { let file = try AVAudioFile(forWriting: url, settings: format.settings); try file.write(from: buffer) } catch { return nil }
        return url
    }
}

/// 61 · Practice and karaoke through the studio transport (BUILD61_ARCHITECT §A1.8): the gains and the loop on a copy
/// of the song (`Session.practiceOverlay`), and the render front's speed, key, click and count-in, so MIDI parts follow
/// the speed and audio keeps its pitch. Nothing reaches the project, its history or an export; `end()` puts
/// everything back (the metronome, MIDI clock out, an idle front).
@MainActor @Observable final class PracticeTransport {
    let session: Session
    var settings: PracticeFrontSettings
    var loop: Range<Int>
    var mine: PracticePart?
    var level = PracticeLevel.off
    var vocals = KaraokeVocals.asIs
    @ObservationIgnored private var savedMetronome: Bool?
    @ObservationIgnored private(set) var running = false

    init(session: Session, loop: Range<Int>) {
        self.session = session
        self.loop = loop
        settings = PracticeFrontSettings(cheaper: PracticeSpeed.cheaper(modelIdentifier: LowLatencyController.modelIdentifier))
    }

    /// The studio stops its own click (the front writes one at the heard beats) and practice takes over the transport.
    func begin() {
        guard !running else { return }
        running = true
        savedMetronome = session.metronome
        session.metronome = false
        apply()
    }

    /// The overlay (gains, loop) and the front's settings after a change.
    func apply() {
        guard running else { return }
        session.practiceOverlay = PracticeOverlay.make(session.project, mine: mine, level: level, vocals: vocals, loop: loop)
        session.sync()
        pushFront()
        // A loop moved away from where the music is: it starts again at the loop's start.
        if playing, !loop.contains(Int(heard)) { seek(loop.lowerBound) }
    }

    /// The front's settings again (cheap: atomics): after `apply`, and every half second while the screen is open,
    /// so a restarted engine (a new, idle front) picks practice up again. MIDI clock out pauses while practising.
    func pushFront() {
        guard running, let pair = session.audio.renderFront else { return }
        _ = lg_render_front_practice(pair.front, Float(settings.rate), Float(settings.semitones), settings.click ? 1 : 0, settings.cheaper ? 1 : 0)
        _ = lg_render_front_transport(pair.front, session.project.bpm, Double(loop.lowerBound), Double(loop.upperBound), settings.countIn ? 1 : 0)
        session.audio.midiClock(false)
    }

    func end() {
        guard running else { return }
        running = false
        session.audio.stop()
        if let pair = session.audio.renderFront {
            _ = lg_render_front_practice(pair.front, 1, 0, 0, 0)
            _ = lg_render_front_transport(pair.front, 0, 0, 0, 0)
        }
        session.practiceOverlay = nil
        if let savedMetronome { session.metronome = savedMetronome }
        session.sync()   // the song as it is; syncMIDI restores MIDI clock out
    }

    var playing: Bool { session.audio.playing }

    func togglePlay() { if playing { stop() } else { play() } }

    func stop() { session.audio.stop() }

    /// Plays from `tick` (the loop's start by default), with the count-in when it is on.
    func play(from tick: Int? = nil) {
        guard session.ensureAudio() else { return }
        pushFront()
        seek(tick ?? loop.lowerBound)
        session.audio.play(countInBPM: settings.countIn ? session.project.bpm : nil)
    }

    /// A seek through the front: with the stretch on it fades out, seeks and pre-rolls, so there is no click.
    func seek(_ tick: Int) {
        let target = max(0, min(tick, max(0, session.project.length - 1)))
        if let pair = session.audio.renderFront, lg_render_front_seek(pair.front, Double(target)) == 1 { session.audio.tick = Double(target) }
        else { session.audio.seek(target) }
    }

    /// The tick heard now (the stretcher's latency taken off).
    var heard: Double {
        guard let pair = session.audio.renderFront else { return session.audio.tick }
        return lg_render_front_position(pair.front, pair.kernel)
    }
}

/// 61 · Peaks of the song's audio for the practice overview, read in chunks with AVAudioFile off the main actor: the
/// loudest of every file per bin (`origins`: the song second each file's second 0 sits at).
enum PracticePeaks {
    nonisolated static func load(_ urls: [URL], origins: [Double], seconds: Double, bins: Int) -> [Float] {
        guard seconds > 0, bins > 0 else { return [] }
        var peaks = [Float](repeating: 0, count: bins)
        for (index, url) in urls.enumerated() {
            guard let file = try? AVAudioFile(forReading: url),
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65_536) else { continue }
            let rate = file.processingFormat.sampleRate, origin = index < origins.count ? origins[index] : 0
            var frame: AVAudioFramePosition = 0
            while frame < file.length {
                guard (try? file.read(into: buffer, frameCount: 65_536)) != nil, buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
                for channel in 0..<Int(buffer.format.channelCount) {
                    let data = channels[channel]
                    for offset in stride(from: 0, to: Int(buffer.frameLength), by: 64) {
                        let second = origin + Double(frame + AVAudioFramePosition(offset)) / rate
                        let bin = Int(second / seconds * Double(bins))
                        if bin >= 0 && bin < bins { peaks[bin] = max(peaks[bin], abs(data[offset])) }
                    }
                }
                frame += AVAudioFramePosition(buffer.frameLength)
            }
        }
        let top = max(peaks.max() ?? 0, 1e-4)
        return peaks.map { $0 / top }
    }
}

/// 61 · Practice 2.0 (BUILD61_DESIGN §1.9): grows from "Work out a song". A song with stems (or a La Grilla song)
/// practises through the studio transport and the render front; a file without separating keeps the I42 player.
struct PracticePlayerView: View {
    @Bindable var session: Session
    @State private var player = PracticePlayer()
    @State private var transport: PracticeTransport?
    @State private var importing = false
    @State private var fileMode = false
    @State private var peaks: [Float] = []

    private var source: PracticeSource { fileMode ? .file : PracticeSource.of(session.project) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    sourceRow
                    overview
                    speedBlock
                    mineBlock
                    keyBlock
                    countBlock
                    Text(verbatim: StemsCopy.text("Speed, loop and key are for practice only: the song and exports don't change."))
                        .font(.caption).foregroundStyle(Color.muted)
                }
                .padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            .safeAreaBar(edge: .bottom) { playBar }
            .navigationTitle(StemsCopy.text("Practice")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton(id: "practice.close") { close() }
                }
            }
        }
        .tint(.mint)
        .onAppear { start() }
        .onDisappear { finish() }
        .task { await keepFront() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .mp3, .wav, .aiff, .mpeg4Audio]) { result in
            if case .success(let url) = result { loadFile(url) }
        }
    }

    // MARK: Lifecycle

    private func start() {
        guard transport == nil else { return }
        let section = session.section
        let practice = PracticeTransport(session: session, loop: section.start..<(section.start + section.length))
        transport = practice
        practice.begin()
        // 61 · T's "Practice without separating" hands the song over in `pendingSongFile`: it plays in the file player.
        if let file = session.pendingSongFile, session.sheet == .practicePlayer {
            session.pendingSongFile = nil
            loadFile(file)
            return
        }
        Task { await loadPeaks() }
    }

    private func finish() {
        player.stop()
        transport?.end()
    }

    private func close() {
        finish()
        session.sheet = nil
    }

    private func keepFront() async {
        while !Task.isCancelled {
            transport?.pushFront()
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func loadFile(_ url: URL) {
        transport?.stop()
        player.load(url)
        if player.duration > 0 { fileMode = true; peaks = []; Task { await loadPeaks() } }
    }

    private func chooseFile() {
        if ProcessInfo.processInfo.arguments.contains("--practice-file-fixture"), let url = PracticePlayer.fixtureFile() { loadFile(url); return }
        importing = true
    }

    private func loadPeaks() async {
        if fileMode {
            guard let url = player.source else { return }
            let seconds = player.duration
            peaks = await Task.detached(priority: .utility) { PracticePeaks.load([url], origins: [0], seconds: seconds, bins: 240) }.value
            return
        }
        let project = session.project
        var urls: [URL] = [], origins: [Double] = []
        for lane in (project.audioTracks ?? []) where lane.stem != nil {
            guard let clip = lane.clips.min(by: { $0.start < $1.start }), let record = project.audioAssets?.first(where: { $0.id == clip.assetID }),
                  let url = try? await session.store.assetURL(record, projectID: project.id) else { continue }
            urls.append(url)
            origins.append(AudioTrackEditing.seconds(ticks: clip.start, bpm: project.bpm) - clip.offset)
        }
        guard !urls.isEmpty else { return }
        let seconds = AudioTrackEditing.seconds(ticks: project.length, bpm: project.bpm), files = urls, starts = origins
        let found = await Task.detached(priority: .utility) { PracticePeaks.load(files, origins: starts, seconds: seconds, bins: 240) }.value
        if !fileMode { peaks = found }
    }

    // MARK: Source

    private var sourceTitle: String {
        switch source {
        case .file: StemsCopy.format("%@ · not separated", player.title)
        case .stems(let kinds): kinds.count == 4 ? StemsCopy.format("%@ · 4 stems", session.project.name) : session.project.name + " · " + StemsCopy.text("Vocals + backing")
        case .song: session.project.name + " · " + StemsCopy.text("whole song")
        }
    }

    private var sourceRow: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            HStack(spacing: StudioMetrics.tight) {
                Text(verbatim: sourceTitle).font(.headline).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("practice.source")
                if source == .file {
                    Button(StemsCopy.text("Separate ›")) { separate() }
                        .font(StudioTypography.action).frame(minHeight: StudioMetrics.hitTarget)
                        .buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("practice.separate")
                }
            }
            Button { chooseFile() } label: {
                Label(StemsCopy.text("Choose a song"), systemImage: "music.note").frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget)
            }
            .buttonStyle(StudioActionStyle(color: .mint, prominent: false)).accessibilityIdentifier("practice.load")
        }
    }

    private func separate() {
        guard let url = player.source else { return }
        player.stop()
        session.pendingSongFile = url
        session.sheet = .stems
    }

    // MARK: Overview and loop

    @ViewBuilder private var overview: some View {
        if fileMode {
            PracticeFileOverview(player: player, peaks: peaks)
        } else if let transport {
            PracticeOverview(transport: transport, peaks: peaks)
        }
    }

    // MARK: Speed

    private var rate: Double { fileMode ? player.rate : (transport?.settings.rate ?? 1) }

    private func setRate(_ value: Double) {
        let clamped = PracticeSpeed.clamped(value)
        if fileMode { player.rate = clamped; return }
        guard let transport, transport.settings.rate != clamped else { return }
        transport.settings.rate = clamped
        transport.pushFront()
    }

    private var speedBlock: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(verbatim: StemsCopy.text("Speed"))
            Text(verbatim: "\(PracticeSpeed.percent(rate)) %").font(.title2.monospacedDigit().weight(.semibold))
            Slider(value: Binding(get: { rate }, set: { value in setRate(value) }), in: PracticeSpeed.slowest...1, step: PracticeSpeed.step)
                .accessibilityIdentifier("practice.speed")
                .accessibilityValue(Text(verbatim: "\(PracticeSpeed.percent(rate)) %"))
            HStack(spacing: StudioMetrics.tight) {
                ForEach(PracticeSpeed.chips, id: \.self) { percent in speedChip(percent) }
            }
            Text(verbatim: StemsCopy.text("Pitch stays the same")).font(.caption).foregroundStyle(Color.muted)
        }
    }

    private func speedChip(_ percent: Int) -> some View {
        let selected = PracticeSpeed.percent(rate) == percent
        return Button { setRate(Double(percent) / 100) } label: {
            Text(verbatim: "\(percent)").font(StudioTypography.action.monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget)
                .foregroundStyle(selected ? Color.mint : Color.studioText)
                .background(Color.panel, in: Capsule())
                .overlay { Capsule().strokeBorder(selected ? Color.mint : Color.outline, lineWidth: selected ? 1.5 : 0.75) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("practice.speed.\(percent)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: I'm playing

    @ViewBuilder private var mineBlock: some View {
        if source == .file {
            PracticeNotice(text: StemsCopy.text("To mute your own part, separate the song into stems."), action: StemsCopy.text("Separate"),
                           identifier: "practice.separate.notice") { separate() }
        } else if let transport {
            PracticeMineBlock(transport: transport, parts: source.parts(session.project), project: session.project)
        }
    }

    // MARK: Key and count

    private var semitones: Int { fileMode ? Int(player.semitones) : (transport?.settings.semitones ?? 0) }

    private func setSemitones(_ value: Int) {
        let clamped = max(PracticeSpeed.semitones.lowerBound, min(PracticeSpeed.semitones.upperBound, value))
        if fileMode { player.semitones = Double(clamped); return }
        guard let transport else { return }
        transport.settings.semitones = clamped
        transport.pushFront()
    }

    private var keyBlock: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Stepper(value: Binding(get: { semitones }, set: { value in setSemitones(value) }), in: PracticeSpeed.semitones) {
                HStack {
                    Text("Key")
                    Spacer()
                    Text(verbatim: semitones == 0 ? "0" : String(format: "%+d", semitones)).monospacedDigit()
                }
            }
            .frame(minHeight: StudioMetrics.hitTarget)
            .accessibilityIdentifier("practice.pitch")
            Text(verbatim: StemsCopy.text("To suit your instrument or voice")).font(.caption).foregroundStyle(Color.muted)
        }
    }

    @ViewBuilder private var countBlock: some View {
        let enabled = !fileMode && transport != nil
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            Toggle(StemsCopy.text("Count-in before each loop"), isOn: Binding(get: { transport?.settings.countIn ?? false }, set: { value in setCountIn(value) }))
                .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("practice.count-in")
            Toggle(StemsCopy.text("Click"), isOn: Binding(get: { transport?.settings.click ?? false }, set: { value in setClick(value) }))
                .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("practice.click")
            if !enabled { Text(verbatim: StemsCopy.text("Needs the song's tempo")).font(.caption).foregroundStyle(Color.muted) }
        }
        .disabled(!enabled)
    }

    private func setCountIn(_ on: Bool) { transport?.settings.countIn = on; transport?.pushFront() }
    private func setClick(_ on: Bool) { transport?.settings.click = on; transport?.pushFront() }

    // MARK: Play

    private var isPlaying: Bool { fileMode ? player.playing : (transport?.playing ?? false) }

    private func togglePlay() {
        if fileMode {
            // 84: the file has its own player; another app's music stops for it as it does for the song.
            if player.playing { player.stop() } else { session.audio.stop(); session.audio.takeOutput(); player.play() }
            return
        }
        transport?.togglePlay()
    }

    private var playBar: some View {
        VStack(spacing: StudioMetrics.tight) {
            // 84: a file that does not open or play says so above the button; at the end of the page the button hid it.
            if let error = player.error {
                LuzNotice(kind: .danger, text: LocalizedStringKey(error)).accessibilityIdentifier("practice.error")
            }
            Button { togglePlay() } label: {
                Label(isPlaying ? NSLocalizedString("Stop", comment: "Transport") : StemsCopy.text("Play loop"), systemImage: isPlaying ? "stop.fill" : "play.fill")
                    .font(.headline).foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
            }
            .luzFloatingAction(prominent: true)
            .disabled(fileMode && player.duration <= 0)
            .accessibilityIdentifier("practice.play")
        }
        .padding(.horizontal, StudioMetrics.standard)
        .padding(.bottom, StudioMetrics.tight)
    }
}

/// 61 · A notice with its action as a separate button (so the button keeps its own identifier for UI tests).
struct PracticeNotice: View {
    let text: String
    let action: String
    let identifier: String
    let run: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(Color.mint).accessibilityHidden(true)
            Text(verbatim: text).font(.callout).foregroundStyle(Color.studioText).frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: run).font(StudioTypography.action).foregroundStyle(Color.mint)
                .frame(minHeight: StudioMetrics.hitTarget).buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay(alignment: .leading) { Capsule().fill(Color.mint).frame(width: 3).padding(.vertical, 8) }
        .accessibilityElement(children: .contain)
    }
}

/// 61 · "I'm playing" (design §1.9 item 4): the parts as chips (a lime outline and a check on the chosen one) and
/// "Off · Quiet".
struct PracticeMineBlock: View {
    let transport: PracticeTransport
    let parts: [PracticePart]
    let project: Project

    private func title(_ part: PracticePart) -> String {
        switch part {
        case .stem(let kind): StemsCopy.text(kind.titleKey)
        case .track(let id): project.tracks.first { $0.id == id }?.displayName ?? ""
        }
    }

    private func identifier(_ part: PracticePart?) -> String {
        switch part {
        case .stem(let kind): "practice.mine.\(kind.rawValue)"
        case .track(let id): "practice.mine.track.\(project.tracks.firstIndex { $0.id == id } ?? 0)"
        case nil: "practice.mine.none"
        }
    }

    private func choose(_ part: PracticePart?) {
        transport.mine = part
        transport.apply()
    }

    private func setLevel(_ level: PracticeLevel) {
        transport.level = level
        transport.apply()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            SmallHeading(verbatim: StemsCopy.text("I'm playing"))
            ChipFlow {
                ForEach(parts, id: \.self) { part in chip(part, title: title(part)) }
                chip(nil, title: StemsCopy.text("Nothing"))
            }
            StudioSegments(title: StemsCopy.key("I'm playing"), selection: Binding(get: { transport.level }, set: { value in setLevel(value) }),
                           options: [(PracticeLevel.off, StemsCopy.key("Off")), (PracticeLevel.quiet, StemsCopy.key("Quiet"))], identifier: "practice.mine-level")
                .disabled(transport.mine == nil)
            Text(verbatim: StemsCopy.text("Quiet is 15 dB down, so you still hear a guide.")).font(.caption).foregroundStyle(Color.muted)
        }
    }

    private func chip(_ part: PracticePart?, title: String) -> some View {
        let selected = transport.mine == part
        return Button { choose(part) } label: {
            HStack(spacing: 6) {
                if selected { Image(systemName: "checkmark").font(StudioTypography.label).accessibilityHidden(true) }
                Text(verbatim: title).font(StudioTypography.action).lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: StudioMetrics.hitTarget)
            .foregroundStyle(selected ? Color.mint : Color.studioText)
            .background(Color.panel, in: Capsule())
            .overlay { Capsule().strokeBorder(selected ? Color.mint : Color.outline, lineWidth: selected ? 1.5 : 0.75) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier(part))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 61 · The overview (design §1.9 item 2, `WaveformOverview`): the waveform of the stems, the parts, the loop in lime
/// with two handles (44 × 72) that stick to bars, the playhead, the loop label, the chips and "‹ Bar" / "Bar ›".
struct PracticeOverview: View {
    let transport: PracticeTransport
    let peaks: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var project: Project { transport.session.project }

    private func setLoop(_ loop: Range<Int>) {
        guard loop != transport.loop else { return }
        transport.loop = loop
        transport.apply()
    }

    /// While a handle is dragged only the picture follows; the loop reaches the transport when it is let go.
    private func dragLoop(_ loop: Range<Int>) { transport.loop = loop }

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            GeometryReader { proxy in wave(width: proxy.size.width) }
                .frame(height: 72)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("practice.wave")
            Text(verbatim: label).font(.caption.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("practice.loop.label")
            ChipFlow {
                loopChip(StemsCopy.text("This part"), "practice.loop.part") { PracticeLoop.part(at: transport.loop.lowerBound, in: project) }
                loopChip(StemsCopy.text("4 bars"), "practice.loop.4") { PracticeLoop.bars(4, from: transport.loop.lowerBound, in: project) }
                loopChip(StemsCopy.text("8 bars"), "practice.loop.8") { PracticeLoop.bars(8, from: transport.loop.lowerBound, in: project) }
                loopChip(StemsCopy.text("Whole song"), "practice.loop.all") { PracticeLoop.whole(project) }
            }
            HStack(spacing: StudioMetrics.tight) {
                shiftButton(StemsCopy.text("‹ Bar"), "practice.loop.earlier", -1)
                shiftButton(StemsCopy.text("Bar ›"), "practice.loop.later", 1)
            }
        }
    }

    private var label: String {
        let values = PracticeLoop.label(transport.loop, bpm: project.bpm)
        return StemsCopy.format("Loop %@–%@ · %@ bars", values.start, values.end, values.bars)
    }

    private func x(_ tick: Int, width: CGFloat) -> CGFloat { CGFloat(tick) / CGFloat(max(1, project.length)) * width }

    private func tick(_ x: CGFloat, width: CGFloat) -> Int { Int((x / max(1, width)) * CGFloat(project.length)) }

    private func wave(width: CGFloat) -> some View {
        let start = x(transport.loop.lowerBound, width: width), end = x(transport.loop.upperBound, width: width)
        return ZStack(alignment: .topLeading) {
            PracticeWaveShape(peaks: peaks, sections: project.sections.map { Double($0.start) / Double(max(1, project.length)) })
                .fill(Color.studioText.opacity(0.6))
                .background(Color.panel)
            Rectangle().fill(Color.mint.opacity(0.16)).frame(width: max(2, end - start)).offset(x: start)
            PracticePlayhead(transport: transport, width: width)
            handle(at: start, width: width, isStart: true)
            handle(at: end, width: width, isStart: false)
        }
        .coordinateSpace(.named("practice.overview"))
        .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private func handle(at position: CGFloat, width: CGFloat, isStart: Bool) -> some View {
        let loop = transport.loop
        let tick = isStart ? loop.lowerBound : loop.upperBound
        let time = PracticeLoop.time(tick, bpm: project.bpm), bar = String(PracticeLoop.bar(isStart ? tick : max(0, tick - 1)))
        let text = isStart ? StemsCopy.format("Loop start, %@, bar %@", time, bar) : StemsCopy.format("Loop end, %@, bar %@", time, bar)
        return ZStack {
            Rectangle().fill(Color.mint).frame(width: 2)
        }
        .frame(width: 44, height: 72)
        .contentShape(Rectangle())
        .offset(x: position - 22)
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("practice.overview"))
            .onChanged { value in moveHandle(isStart: isStart, to: self.tick(value.location.x, width: width), dragging: true) }
            .onEnded { _ in transport.apply() })
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: text))
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? barTicks : -barTicks
            moveHandle(isStart: isStart, to: tick + step, dragging: false)
        }
        .accessibilityIdentifier(isStart ? "practice.loop.start" : "practice.loop.end")
    }

    private func moveHandle(isStart: Bool, to tick: Int, dragging: Bool) {
        let moved = isStart ? PracticeLoop.movingStart(transport.loop, to: tick, in: project) : PracticeLoop.movingEnd(transport.loop, to: tick, in: project)
        guard moved != transport.loop else { return }
        withAnimation(reduceMotion ? nil : Luz.Motion.drag) { if dragging { dragLoop(moved) } else { setLoop(moved) } }
    }

    private func loopChip(_ title: String, _ identifier: String, _ make: @escaping () -> Range<Int>) -> some View {
        Button { setLoop(make()) } label: {
            Text(verbatim: title).font(StudioTypography.action).padding(.horizontal, 14).frame(minHeight: StudioMetrics.hitTarget)
                .background(Color.panel, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.outline, lineWidth: 0.75) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func shiftButton(_ title: String, _ identifier: String, _ bars: Int) -> some View {
        Button { setLoop(PracticeLoop.shifted(transport.loop, bars: bars, in: project)) } label: {
            Text(verbatim: title).font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: StudioMetrics.hitTarget)
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityIdentifier(identifier)
    }
}

/// The waveform as bars (or a flat line with no audio) with a thin mark at each part's start.
struct PracticeWaveShape: Shape {
    let peaks: [Float]
    let sections: [Double]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let middle = rect.midY
        if peaks.isEmpty {
            path.addRect(CGRect(x: rect.minX, y: middle - 0.5, width: rect.width, height: 1))
        } else {
            let step = rect.width / CGFloat(peaks.count)
            for (index, peak) in peaks.enumerated() {
                let height = max(1, CGFloat(peak) * (rect.height - 8))
                path.addRect(CGRect(x: rect.minX + CGFloat(index) * step, y: middle - height / 2, width: max(1, step - 1), height: height))
            }
        }
        for start in sections where start > 0 { path.addRect(CGRect(x: rect.minX + CGFloat(start) * rect.width, y: rect.minY, width: 1, height: rect.height)) }
        return path
    }
}

/// The playhead: the only part of the screen that reads the transport (design §8).
struct PracticePlayhead: View {
    let transport: PracticeTransport
    let width: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
            let length = max(1, transport.session.project.length)
            Rectangle().fill(Color.studioText).frame(width: 2)
                .offset(x: CGFloat(min(Double(length), max(0, transport.heard))) / CGFloat(length) * width)
                .opacity(transport.playing ? 1 : 0.4)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The file's overview (I42 player): the loop in seconds, handles that move by 0.5 s.
struct PracticeFileOverview: View {
    let player: PracticePlayer
    let peaks: [Float]

    private func time(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.tight) {
            PracticeWaveShape(peaks: peaks, sections: [])
                .fill(Color.studioText.opacity(0.6))
                .frame(height: 72)
                .background(Color.panel)
                .overlay(alignment: .topLeading) { GeometryReader { proxy in loopBand(width: proxy.size.width) } }
                .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                .accessibilityIdentifier("practice.wave")
            Text(verbatim: StemsCopy.format("Loop %@–%@", time(player.loopStart), time(player.loopEnd)))
                .font(.caption.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("practice.loop.label")
            Slider(value: Binding(get: { player.loopStart }, set: { value in player.loopStart = min(value, player.loopEnd - 0.5) }), in: 0...max(0.5, player.duration))
                .accessibilityIdentifier("practice.loop.start")
            Slider(value: Binding(get: { player.loopEnd }, set: { value in player.loopEnd = max(value, player.loopStart + 0.5) }), in: 0...max(0.5, player.duration))
                .accessibilityIdentifier("practice.loop.end")
        }
    }

    private func loopBand(width: CGFloat) -> some View {
        let total = max(0.5, player.duration)
        let start = CGFloat(player.loopStart / total) * width, end = CGFloat(player.loopEnd / total) * width
        // 66: the loop's own accent (`Color.loop`), as on the Grid's ruler and the transport.
        return Rectangle().fill(Color.loop.opacity(0.16)).frame(width: max(2, end - start)).offset(x: start)
            .overlay(alignment: .leading) { Rectangle().fill(Color.loop).frame(width: 2).offset(x: start) }
            .allowsHitTesting(false)
    }
}
