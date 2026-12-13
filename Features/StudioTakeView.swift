import AVFoundation
import MusicDomain
import SwiftUI

// MARK: - 70 · Studio version
//
// One sheet, four steps a musician sees:
//  1. the first time: what is sent where, one "OK";
//  2. "Close to mine" / "Freer", then "Make it";
//  3. progress: rendering, sending, the studio queue, receiving;
//  4. "Original / Studio" to compare, then "Keep", "Again" or "Cancel".
// The result is marked "Made with AI · ACE-Step 1.5" here and on the kept track's name.

@MainActor @Observable final class StudioTakeModel {
    enum Step: Equatable { case choose, rendering(Double), sending, queued(Int?), receiving, ready, failed(String) }
    var step: Step = .choose
    var strength: StudioTake.Strength = .close
    var listening: Listening = .studio
    var playing = false
    enum Listening: Hashable { case original, studio }

    private(set) var originalURL: URL?
    private(set) var studio: TakeFileInfo?
    private var original: AVAudioPlayer?
    private var take: AVAudioPlayer?
    private var task: Task<Void, Never>?
    private var folder: URL?
    private var projectID: UUID?

    var busy: Bool {
        switch step { case .rendering, .sending, .queued, .receiving: true; default: false }
    }

    func make(_ session: Session) {
        stop()
        let snapshot = session.project
        guard StudioTake.canSend(snapshot) else { step = .failed(StudioTakeError.tooLong.localizedDescription); return }
        projectID = snapshot.id
        let strength = strength
        step = .rendering(0)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let folder = try self.workFolder()
                // The song as it plays now (full instruments), as AAC: the source the studio covers.
                let song: URL
                if let ready = self.originalURL { song = ready } else {
                    song = try await self.render(snapshot, session: session, folder: folder)
                    self.originalURL = song
                }
                try Task.checkCancellation()
                self.step = .sending
                let source = try await StudioTakeClient.upload(song)
                let body = StudioTake.request(snapshot, sourceURL: source, strength: strength, seed: Int.random(in: 0..<1_000_000))
                let id = try await StudioTakeClient.start(body)
                self.step = .queued(nil)
                let remote = try await StudioTakeClient.wait(id) { position in self.step = .queued(position) }
                self.step = .receiving
                let file = try await StudioTakeClient.download(remote, folder: folder)
                if let old = self.studio { try? FileManager.default.removeItem(at: old.url) }
                self.studio = file
                self.prepare()
                self.step = .ready
                Luz.Haptics.success()
                self.play(.studio)
            } catch is CancellationError {
            } catch {
                self.step = .failed((error as? LocalizedError)?.errorDescription ?? StudioTakeError.failed.localizedDescription)
                Luz.Haptics.warning()
            }
        }
    }

    private func workFolder() throws -> URL {
        if let folder { return folder }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("StudioTake-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folder = url
        return url
    }

    private func render(_ snapshot: Project, session: Session, folder: URL) async throws -> URL {
        let wav = folder.appendingPathComponent("song.wav"), m4a = folder.appendingPathComponent("song.m4a")
        let samples = await session.exportInstruments(for: snapshot, samples: session.audio.samples)
        defer { session.finishExportInstruments() }
        let sources = TuneRenderQueue.shared.takeSource(wrapping: session.audio.takeSource)
        let progress: @Sendable (Double) -> Void = { value in Task { @MainActor [weak self] in if case .rendering = self?.step { self?.step = .rendering(value) } } }
        _ = try await OfflineRenderer.render(snapshot, to: wav, settings: WAVSettings(sampleRate: 48_000, bitDepth: 24, tailSeconds: 1.5),
                                             range: 0..<snapshot.length, samples: samples, takes: sources, progress: progress)
        let effects = PluginEditing.activeMasterEffects(snapshot)
        if !effects.isEmpty { try await PluginHost.process(wav, through: effects) }
        try await Task.detached(priority: .userInitiated) { try AACEncoder.encode(wav: wav, to: m4a) }.value
        try? FileManager.default.removeItem(at: wav)
        return m4a
    }

    private func prepare() {
        original = originalURL.flatMap { try? AVAudioPlayer(contentsOf: $0) }
        take = studio.flatMap { try? AVAudioPlayer(contentsOf: $0.url) }
        original?.prepareToPlay(); take?.prepareToPlay()
    }

    /// Switches between the two at the same moment, so the difference is the sound, not the place.
    func play(_ which: Listening) {
        let time = (listening == .original ? original : take)?.currentTime ?? 0
        original?.pause(); take?.pause()
        listening = which
        let player = which == .original ? original : take
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player?.currentTime = min(time, max(0, (player?.duration ?? 0) - 0.1))
        playing = player?.play() ?? false
    }

    func togglePlay() {
        let player = listening == .original ? original : take
        if playing { player?.pause(); playing = false } else { playing = player?.play() ?? false }
    }

    func keep(_ session: Session) async -> Bool {
        guard let studio, let projectID else { return false }
        original?.stop(); take?.stop(); playing = false; take = nil
        let kept = await session.keepStudioTake(studio, projectID: projectID)
        if kept { self.studio = nil }
        return kept
    }

    func stop() {
        task?.cancel(); task = nil
        original?.stop(); take?.stop(); playing = false
    }

    func clean() {
        stop()
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil; originalURL = nil; studio = nil
    }
}

struct StudioTakeView: View {
    @Bindable var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var model = StudioTakeModel()
    @AppStorage("studio.consent.v1") private var consented = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(StudioCopy.text("Studio version")).font(StudioTypography.title.width(.expanded)).tracking(-0.6)
                    Text(StudioCopy.text("A neural network plays your song again as a studio recording: same tempo, key and parts, a real band's sound."))
                        .font(.subheadline).foregroundStyle(Color.muted)
                    if !StudioTakeClient.isAvailable {
                        notice(StudioTakeError.noServer.localizedDescription)
                    } else if !consented {
                        consent
                    } else {
                        content
                    }
                }
                .padding(20)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(StudioCopy.text("Close")) { model.clean(); dismiss() }.accessibilityIdentifier("studio.close")
                }
            }
        }
        .onDisappear { model.clean() }
        .interactiveDismissDisabled(model.busy)
    }

    private var consent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(StudioCopy.text("What is sent"), systemImage: "arrow.up.circle").font(.headline)
            Text(StudioCopy.text("The song as you hear it, audio tracks included, goes through the La Grilla server to the ACE-Step 1.5 neural network on fal.ai and comes back as a new recording. It is sent only when you tap Make it. The result is marked as made with AI."))
                .font(.subheadline).foregroundStyle(Color.studioText)
            Button { consented = true } label: {
                Text(StudioCopy.text("OK, continue")).font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(Color.ink).accessibilityIdentifier("studio.consent")
        }
        .padding(16).background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(StudioTake.Strength.allCases) { option in
                Button { model.strength = option; Luz.Haptics.selection() } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: model.strength == option ? "largecircle.fill.circle" : "circle").font(.title3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(StudioCopy.text(option.title)).font(StudioTypography.action)
                            Text(StudioCopy.text(option.detail)).font(.caption).foregroundStyle(model.strength == option ? Color.ink.opacity(0.75) : Color.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(model.strength == option ? Color.ink : Color.studioText)
                    .background(model.strength == option ? Color.mint : Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                }
                .buttonStyle(.plain).disabled(model.busy).accessibilityIdentifier("studio.strength." + option.rawValue)
            }
        }
        switch model.step {
        case .choose:
            makeButton(StudioCopy.text("Make it"))
            Text(StudioCopy.text("Usually 10–30 seconds. The first one after a pause can wait in the queue for a few minutes."))
                .font(.caption).foregroundStyle(Color.muted)
        case .rendering(let value):
            progress(StudioCopy.text("Playing your song into a file…"), value: value)
        case .sending:
            progress(StudioCopy.text("Sending to the studio…"), value: nil)
        case .queued(let position):
            progress(position.map { String(format: StudioCopy.text("In the queue · place %d"), $0 + 1) } ?? StudioCopy.text("The neural network is playing…"), value: nil)
        case .receiving:
            progress(StudioCopy.text("Receiving the studio version…"), value: nil)
        case .ready:
            comparison
        case .failed(let text):
            notice(text)
            makeButton(StudioCopy.text("Try again"))
        }
        if model.busy {
            Button(StudioCopy.text("Cancel"), role: .cancel) { model.stop(); model.step = .choose }
                .frame(maxWidth: .infinity).accessibilityIdentifier("studio.cancel")
        }
    }

    private func makeButton(_ title: String) -> some View {
        Button { model.make(session) } label: {
            Label(title, systemImage: "sparkles").font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(Color.ink).accessibilityIdentifier("studio.make")
    }

    private func progress(_ title: String, value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let value { ProgressView(value: value).tint(.mint) } else { ProgressView().tint(.mint) }
            Text(title).font(.subheadline).foregroundStyle(Color.studioText)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityIdentifier("studio.progress")
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker(StudioCopy.text("Listen"), selection: Binding(get: { model.listening }, set: { model.play($0) })) {
                Text(StudioCopy.text("Original")).tag(StudioTakeModel.Listening.original)
                Text(StudioCopy.text("Studio")).tag(StudioTakeModel.Listening.studio)
            }
            .pickerStyle(.segmented).accessibilityIdentifier("studio.ab")
            Button { model.togglePlay() } label: {
                Label(model.playing ? StudioCopy.text("Pause") : StudioCopy.text("Play"), systemImage: model.playing ? "pause.fill" : "play.fill")
                    .font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered).tint(.mint)
            Label(StudioCopy.text("Made with AI · ACE-Step 1.5"), systemImage: "sparkles").font(.caption).foregroundStyle(Color.muted)
            Button {
                Task { if await model.keep(session) { model.clean(); dismiss() } }
            } label: {
                Text(StudioCopy.text("Keep")).font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(Color.ink).accessibilityIdentifier("studio.keep")
            Text(StudioCopy.text("Keep puts it on its own track, “Studio version”, and mutes the others. Unmute them in the Mixer to hear yours again; Undo takes it all back."))
                .font(.caption).foregroundStyle(Color.muted)
            Button { model.make(session) } label: {
                Label(StudioCopy.text("Again"), systemImage: "arrow.clockwise").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered).accessibilityIdentifier("studio.again")
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Color.record)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .accessibilityIdentifier("studio.notice")
    }
}
