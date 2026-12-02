import AVFoundation
import AudioDSP
import Foundation
import MusicDomain
import Observation

// MARK: - 61 · Live AUv3 instruments (BUILD61_ARCHITECT §A3.3, §A3.5, §A3.6; group U owns this file)
//
// `Session.syncInstrumentPlugins()` runs at the end of every `sync()`. It keeps one live unit per plug-in track (at
// most 4): instantiated out of process on a background task, its saved `fullState` restored, prepared for slot
// rendering (`HostedUnitSetup`), then attached to the live kernel's slot with the C render function
// (`lg_hosted_attach`). Until the unit is ready the track plays its stand-in (the kernel makes voices for a track
// without an attached slot); a track with a current frozen sound plays that instead (`Session.pluginPlayback`, applied
// to the copy `sync()` submits). Detach is two-phase: `lg_hosted_detach`, then the context is freed once
// `lg_hosted_released` says the render thread let go of it.
//
// A few times a second the host reads each slot's call meter into `HostedSlotHealth`:
//  - the call check (manager decision D10 replaces the device gate with this self-measurement): p99 per call under
//    0.5 ms and no failures over the first second of calls, else the track moves to fallback F1, the engine-level mix
//    (the unit on the engine's main mixer behind a mixer node with the track's volume and pan only; the kernel still
//    sequences it and forwards its events). The choice is remembered per plug-in;
//  - a crash (the extension stopped): the slot goes silent, the song plays on, the studio says so with Restart;
//  - overload: the slot sleeps, the studio suggests a bigger buffer.
// A kernel that refuses the slot (step 0's stub, before group A's slots land) leaves the track on its stand-in with a
// plain "can't play live right now" state; its unit stays for its own screen.
//
// UI tests: `--auv3-fixture=missing` puts "Model D" (Moog, not installed) on the first track, `crash` puts AUSampler
// there and reports one crash after it loads, `latency-42ms` puts AUSampler there and reports 42 ms of plug-in latency.

extension Session {
    /// Called at the end of every `sync()`: attaches the song's plug-in instruments to hosted slots and lets removed
    /// ones go.
    func syncInstrumentPlugins() { PluginInstrumentHost.shared.sync(self) }

    /// 61 · The song as it plays live: plug-in tracks that are not live play their frozen sound (current and loaded) or
    /// their built-in sound. Applied to the copy `sync()` submits, never to the song or its history.
    func pluginPlayback(_ song: Project) -> Project {
        guard song.tracks.contains(where: { track in track.instrumentPlugin != nil && track.pluginFreeze != nil }) else { return song }
        return PluginInstrumentEditing.playback(song, live: PluginInstrumentHost.shared.liveTracks, hasRecording: { id in audio.hasTake(id) })
    }

    /// 61 · Puts a plug-in on a track (one edit, one Undo); the toast names it. With "Keep plugin sound in songs" on,
    /// the sound is frozen right away.
    @discardableResult func assignInstrumentPlugin(_ plugin: PluginReference, to trackID: UUID) -> Bool {
        let before = project.revision
        edit { project in try PluginInstrumentEditing.assign(plugin, to: trackID, in: &project) }
        guard project.revision != before, let track = project.tracks.first(where: { candidate in candidate.id == trackID }) else { return false }
        showToast(String(format: NSLocalizedString("The %@ track now plays “%@”", tableName: "Plugins", comment: "Plug-in assigned"), track.displayName, plugin.name))
        if UserDefaults.standard.bool(forKey: PluginInstrumentHost.freezeByDefaultKey) { Task { @MainActor in await self.freezePlugin(trackID) } }
        return true
    }

    /// 61 · "Remove plugin": the built-in sound plays again (one Undo).
    func removeInstrumentPlugin(_ trackID: UUID) {
        edit { project in PluginInstrumentEditing.remove(from: trackID, in: &project) }
    }

    /// 61 · The plug-in screen closed: its settings go into the song as one edit (over 2 MB they stay in the session).
    func saveInstrumentPluginState(_ trackID: UUID) {
        guard let track = project.tracks.first(where: { candidate in candidate.id == trackID }), track.instrumentPlugin != nil,
              let unit = PluginInstrumentHost.shared.unit(for: trackID) else { return }
        guard let state = PluginInstrumentHost.fullState(of: unit) else { return }
        guard state.count <= PluginReference.maximumState else { message = PluginInstrumentError.stateTooLarge.localizedDescription; return }
        guard state != track.instrumentPlugin?.state else { return }
        PluginInstrumentHost.shared.noteSaved(trackID, state: state)
        edit { project in try PluginInstrumentEditing.setState(state, of: trackID, in: &project) }
    }

    /// 61 · "Keep the plugin's sound in the song" and "Update": renders the track through its plug-in offline and keeps
    /// the result with the track as one edit. The stamp is taken now, so edits made meanwhile show "Update" again.
    @discardableResult func freezePlugin(_ trackID: UUID) async -> Bool {
        let host = PluginInstrumentHost.shared
        guard host.freezing[trackID] == nil, let track = project.tracks.first(where: { candidate in candidate.id == trackID }),
              var reference = track.instrumentPlugin, let stamp = PluginInstrumentEditing.stamp(project, track: trackID) else { return false }
        if let state = host.unit(for: trackID).flatMap({ unit in PluginInstrumentHost.fullState(of: unit) }), state.count <= PluginReference.maximumState { reference.state = state }
        let notes = PluginInstrumentEditing.freezeNotes(project, track: trackID), seconds = PluginInstrumentEditing.freezeSeconds(project)
        let projectID = project.id, root = store.root, bpm = project.bpm
        host.freezing[trackID] = 0
        defer { host.freezing[trackID] = nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GrillaFreeze-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("frozen.caf")
            let progress: @Sendable (Double) -> Void = { value in Task { @MainActor in if host.freezing[trackID] != nil { host.freezing[trackID] = value } } }
            let source = reference
            let made = try await Task.detached(priority: .userInitiated) { () async throws -> (TakeFileInfo, AudioAssetRecord) in
                let file = try await PluginFreezer.render(source, notes: notes, seconds: seconds, to: url, progress: progress)
                return (file, try TakeStore.record(file, origin: .plugin, latency: 0, bpm: bpm))
            }.value
            guard project.id == projectID else { return false }
            let staged = try await Task.detached(priority: .userInitiated) { try TakeStore.stage(made.0, as: made.1, root: root, projectID: projectID) }.value
            let before = project.revision
            edit { project in try PluginInstrumentEditing.freeze(made.1, track: trackID, stamp: stamp, renderedAt: Date(), in: &project) }
            guard project.revision != before else { TakeStore.removeStaged(made.1, root: root, projectID: projectID); return false }
            audio.insertTakeFile(made.1.id, url: staged)
            sync(); await save()
            return saveError == nil
        } catch {
            if !(error is CancellationError) { message = error.localizedDescription }
            return false
        }
    }

    /// 61 · "Keep the plugin's sound" off (one Undo).
    func unfreezePlugin(_ trackID: UUID) {
        edit { project in PluginInstrumentEditing.unfreeze(track: trackID, in: &project) }
    }
}

@MainActor @Observable final class PluginInstrumentHost {
    static let shared = PluginInstrumentHost()
    /// Settings › "Keep plugin sound in songs" (off by default).
    static let freezeByDefaultKey = "plugins.freezeByDefault"
    private static let engineMixKey = "plugins.engineMix."

    enum Phase: Equatable, Sendable {
        case loading, live, engineMix, unavailable, failed, outdated, crashed, overloaded, missing
        /// The plug-in plays (in its slot or through the engine-level mix).
        var plays: Bool { self == .live || self == .engineMix }
    }

    private(set) var phases: [UUID: Phase] = [:]
    private(set) var latencyFrames: [UUID: Int] = [:]
    /// Tracks being frozen, with their progress (0…1).
    var freezing: [UUID: Double] = [:]
    /// "Not now" on the missing banner (until the next launch).
    var dismissedMissing: Set<UUID> = []
    var liveTracks: Set<UUID> { Set(phases.filter { entry in entry.value.plays }.map(\.key)) }

    private final class LiveUnit {
        let trackID: UUID
        let reference: PluginReference
        let unit: AVAudioUnit
        var appliedState: Data?
        var context: HostedUnitContext?
        var attachment: HostedSlotAttachment?
        var health = HostedSlotHealth()
        var mixer: AVAudioMixerNode?
        weak var engine: AVAudioEngine?
        init(trackID: UUID, reference: PluginReference, unit: AVAudioUnit) { self.trackID = trackID; self.reference = reference; self.unit = unit; appliedState = reference.state }
    }
    private struct Retiring {
        let attachment: HostedSlotAttachment
        let unit: AVAudioUnit?
        let kernel: KernelHandle
    }

    @ObservationIgnored private var slots: [UUID: Int] = [:]
    @ObservationIgnored private var units: [UUID: LiveUnit] = [:]
    @ObservationIgnored private var loading: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var retiring: [Retiring] = []
    @ObservationIgnored private var kernel: KernelHandle?
    @ObservationIgnored private weak var session: Session?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var registered = false
    @ObservationIgnored private var seeded = false
    @ObservationIgnored private var crashReported = false

    // MARK: Reading

    func phase(_ trackID: UUID) -> Phase? { phases[trackID] }
    /// The live instance, for the plug-in screen (nil while it loads or when it did not open).
    func unit(for trackID: UUID) -> AVAudioUnit? { units[trackID]?.unit }

    /// What the plug-in adds: one sub-block plus the unit's latency (`--auv3-fixture=latency-42ms` reports 42 ms).
    func pluginMilliseconds(_ trackID: UUID, sampleRate: Double) -> Double {
        if let fixture = Build61Launch.current.auv3LatencyMilliseconds, Build61Launch.current.uiTesting { return fixture }
        return PluginLatency.pluginMilliseconds(latencyFrames: latencyFrames[trackID] ?? 0, sampleRate: sampleRate)
    }

    /// The iPhone's audio: output latency plus the I/O buffer.
    func deviceMilliseconds() -> Double {
        let audio = AVAudioSession.sharedInstance()
        return max(0, (audio.outputLatency + audio.ioBufferDuration) * 1_000)
    }

    /// The plug-in tracks whose plug-in is not installed here (for the studio banner), without the dismissed ones.
    func missing(_ song: Project, hasRecording: (UUID) -> Bool) -> [PluginInstrumentEditing.Absent] {
        let absent = Set(phases.filter { entry in entry.value == .missing }.map(\.key)).subtracting(dismissedMissing)
        guard !absent.isEmpty else { return [] }
        return PluginInstrumentEditing.absent(song, installed: [], hasRecording: hasRecording).filter { entry in absent.contains(entry.trackID) }
    }

    /// The unit's settings as a property list (nil when it has none).
    static func fullState(of unit: AVAudioUnit) -> Data? {
        guard let state = unit.auAudioUnit.fullState else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
    }

    /// The song now holds what the unit has: a sync must not restore it again.
    func noteSaved(_ trackID: UUID, state: Data) { units[trackID]?.appliedState = state }

    // MARK: Sync

    func sync(_ session: Session) {
        self.session = session
        if !registered { registered = true; HostedInstrumentRenderers.standard = PluginInstrumentOffline.shared }
        seedFixture(session)
        let song = session.project
        let wanted = song.tracks.filter { track in track.instrumentPlugin != nil }
        let ids = Set(wanted.map(\.id))
        let handle = session.audio.hostedKernel
        if handle !== kernel { retireAll(); kernel = handle }
        for (id, live) in units where !wanted.contains(where: { track in track.id == id && track.instrumentPlugin?.sameUnit(as: live.reference) == true }) { retire(id) }
        for (id, task) in loading where !ids.contains(id) { task.cancel(); loading[id] = nil }
        let keptPhases = phases.filter { entry in ids.contains(entry.key) }
        if keptPhases != phases { phases = keptPhases }
        let keptLatency = latencyFrames.filter { entry in ids.contains(entry.key) }
        if keptLatency != latencyFrames { latencyFrames = keptLatency }
        slots = HostedSlotPlan.assign(wanted.map(\.id), keeping: slots)
        guard let handle else { return }
        for track in wanted {
            guard let plugin = track.instrumentPlugin else { continue }
            if let live = units[track.id] {
                if live.appliedState != plugin.state { restore(plugin.state, into: live) }
                if live.mixer != nil { applyMix(live, song: song) }
                continue
            }
            guard loading[track.id] == nil, phases[track.id] == nil || phases[track.id] == .loading else { continue }
            guard PluginCatalog.isInstalled(plugin) else { set(.missing, track.id); continue }
            guard let slot = slots[track.id] else { continue }
            load(track.id, plugin, slot: slot, kernel: handle, sampleRate: session.audio.sampleRate)
        }
        updateTimer()
    }

    /// "Restart plugin", "Try again", or after the iPhone paused it: a fresh instance.
    func restart(_ trackID: UUID) {
        retire(trackID)
        set(nil, trackID)
        dismissedMissing.remove(trackID)
        crashReported = true
        if let session { sync(session) }
    }

    private func set(_ phase: Phase?, _ trackID: UUID) {
        guard phases[trackID] != phase else { return }
        let played = phases[trackID]?.plays == true
        phases[trackID] = phase
        if played != (phase?.plays == true) { resubmitIfFrozen(trackID) }
    }

    /// A frozen track switches between its plug-in and its frozen sound: the song is submitted again.
    private func resubmitIfFrozen(_ trackID: UUID) {
        guard let session, session.project.tracks.first(where: { track in track.id == trackID })?.pluginFreeze != nil else { return }
        Task { @MainActor in session.sync() }
    }

    private func restore(_ state: Data?, into live: LiveUnit) {
        live.appliedState = state
        guard let state, let plist = try? PropertyListSerialization.propertyList(from: state, options: [], format: nil) as? [String: Any] else { return }
        live.unit.auAudioUnit.fullState = plist
    }

    private func load(_ trackID: UUID, _ plugin: PluginReference, slot: Int, kernel handle: KernelHandle, sampleRate: Double) {
        set(.loading, trackID)
        loading[trackID] = Task { @MainActor [weak self] in
            let made: AVAudioUnit
            do { made = try await PluginHost.instantiateLive(plugin) }
            catch {
                guard let self, !Task.isCancelled else { return }
                self.loading[trackID] = nil
                self.set(.failed, trackID)
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.loading[trackID] = nil
            guard self.kernel === handle, let current = self.session?.project.tracks.first(where: { track in track.id == trackID })?.instrumentPlugin,
                  current.sameUnit(as: plugin) else { self.set(nil, trackID); return }
            self.start(made, trackID: trackID, plugin: current, slot: slot, kernel: handle, sampleRate: sampleRate)
        }
    }

    private func start(_ unit: AVAudioUnit, trackID: UUID, plugin: PluginReference, slot: Int, kernel handle: KernelHandle, sampleRate: Double) {
        let live = LiveUnit(trackID: trackID, reference: plugin, unit: unit)
        units[trackID] = live
        if Build61Launch.current.uiTesting, Build61Launch.current.auv3Fixture == "crash", !crashReported {
            crashReported = true
            set(.crashed, trackID)
            units[trackID] = nil
            return
        }
        if Self.prefersEngineMix(plugin) { startEngineMix(live, slot: slot, kernel: handle, sampleRate: sampleRate); return }
        let prepared: HostedUnitSetup.Prepared
        do { prepared = try HostedUnitSetup.prepare(unit.auAudioUnit, sampleRate: sampleRate, offline: false) }
        catch { set(error as? HostedUnitError == .format ? .outdated : .failed, trackID); return }
        latencyFrames[trackID] = Int(prepared.latencyFrames)
        live.context = prepared.context
        guard let attachment = HostedSlotAttachment(kernel: handle.pointer, slot: slot, identity: PluginInstrumentEditing.kernelIdentity(of: trackID),
                                                    latencyFrames: prepared.latencyFrames, tailFrames: prepared.tailFrames, context: prepared.context) else {
            // The kernel cannot host slots: the stand-in (or the frozen sound) plays; the unit stays for its screen.
            set(.unavailable, trackID)
            return
        }
        live.attachment = attachment
        live.health = HostedSlotHealth(checking: true)
        set(.live, trackID)
        updateTimer()
    }

    // MARK: Fallback F1, the engine-level mix

    private static func prefersEngineMix(_ plugin: PluginReference) -> Bool { UserDefaults.standard.bool(forKey: engineMixKey + plugin.componentKey) }
    private static func rememberEngineMix(_ plugin: PluginReference) { UserDefaults.standard.set(true, forKey: engineMixKey + plugin.componentKey) }

    private func startEngineMix(_ live: LiveUnit, slot: Int, kernel handle: KernelHandle, sampleRate: Double) {
        guard let session, let engine = session.audio.captureEngine,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { set(.failed, live.trackID); return }
        let au = live.unit.auAudioUnit
        if au.renderResourcesAllocated { au.deallocateRenderResources() }
        // The musical context is the host's before the engine allocates the unit's render resources.
        let musical = HostedUnitSetup.installMusicalContext(au, sampleRate: sampleRate, beatsPerBar: 4)
        let mixer = AVAudioMixerNode()
        engine.attach(live.unit); engine.attach(mixer)
        engine.connect(live.unit, to: mixer, format: format)
        engine.connect(mixer, to: engine.mainMixerNode, format: format)
        live.mixer = mixer; live.engine = engine
        let prepared = HostedUnitSetup.forwarding(au, musical: musical)
        latencyFrames[live.trackID] = Int(prepared.latencyFrames)
        live.context = prepared.context
        guard let attachment = HostedSlotAttachment(kernel: handle.pointer, slot: slot, identity: PluginInstrumentEditing.kernelIdentity(of: live.trackID),
                                                    latencyFrames: prepared.latencyFrames, tailFrames: prepared.tailFrames, context: prepared.context) else {
            stopEngineMix(live)
            set(.unavailable, live.trackID)
            return
        }
        live.attachment = attachment
        live.health = HostedSlotHealth(checking: false)
        applyMix(live, song: session.project)
        set(.engineMix, live.trackID)
        updateTimer()
    }

    /// F1 has the track's volume, pan and mute only (no EQ, sends or automation; documented parity).
    private func applyMix(_ live: LiveUnit, song: Project) {
        guard let mixer = live.mixer, let track = song.tracks.first(where: { candidate in candidate.id == live.trackID }) else { return }
        let anySolo = song.tracks.contains(where: \.solo) || (song.audioTracks ?? []).contains(where: \.solo)
        let audible = !track.mute && (!anySolo || track.solo)
        let volume = audible ? Float(pow(10, max(-61, min(6, track.gain)) / 20)) : 0
        if mixer.outputVolume != volume { mixer.outputVolume = volume }
        let pan = Float(max(-1, min(1, track.pan)))
        if mixer.pan != pan { mixer.pan = pan }
    }

    private func stopEngineMix(_ live: LiveUnit) {
        guard let engine = live.engine else { return }
        if let mixer = live.mixer { engine.disconnectNodeOutput(mixer); engine.detach(mixer) }
        engine.disconnectNodeOutput(live.unit); engine.detach(live.unit)
        live.mixer = nil; live.engine = nil
    }

    // MARK: Letting go

    private func retire(_ trackID: UUID) {
        loading[trackID]?.cancel(); loading[trackID] = nil
        guard let live = units.removeValue(forKey: trackID) else { return }
        stopEngineMix(live)
        if let attachment = live.attachment, let kernel {
            attachment.detach()
            retiring.append(Retiring(attachment: attachment, unit: live.unit, kernel: kernel))
        } else if live.attachment == nil {
            live.unit.auAudioUnit.deallocateRenderResources()
        }
        live.attachment = nil
        updateTimer()
    }

    private func retireAll() {
        for id in Array(units.keys) + Array(loading.keys) { retire(id) }
        if !phases.isEmpty { phases = [:] }
        if !latencyFrames.isEmpty { latencyFrames = [:] }
        slots = [:]
    }

    /// Frees the contexts the render thread let go of (or whose kernel renders no more: its engine was stopped and
    /// replaced).
    private func releaseRetired() {
        retiring.removeAll { item in
            guard item.attachment.released || item.kernel !== kernel else { return false }
            item.attachment.release()
            item.unit?.auAudioUnit.deallocateRenderResources()
            return true
        }
    }

    // MARK: Health

    private func updateTimer() {
        let needed = units.values.contains { live in live.attachment != nil } || !retiring.isEmpty
        if needed, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.poll() } }
        } else if !needed, let running = timer {
            running.invalidate(); timer = nil
        }
    }

    private func poll() {
        let now = ProcessInfo.processInfo.systemUptime
        let overflows = session?.audio.overflows ?? 0
        for (id, live) in units {
            guard let context = live.context, live.attachment != nil else { continue }
            let meter = context.meter.snapshot()
            let reading = HostedSlotHealth.Reading(time: now, calls: meter.calls, failures: meter.failures, consecutiveFailures: meter.consecutiveFailures,
                                                   slowCalls: meter.slowCalls, histogram: meter.histogram, overflows: overflows, lastStatus: meter.lastStatus)
            switch live.health.update(reading) {
            case .crashed: retire(id); set(.crashed, id)
            case .overloaded: retire(id); set(.overloaded, id)
            case .switchToEngineMix:
                Self.rememberEngineMix(live.reference)
                retire(id); set(nil, id)
                if let session { sync(session) }
            case .checking, .healthy: break
            }
        }
        releaseRetired()
        updateTimer()
    }

    // MARK: UI test fixtures

    private func seedFixture(_ session: Session) {
        guard !seeded else { return }
        seeded = true
        let launch = Build61Launch.current
        guard launch.uiTesting, let fixture = launch.auv3Fixture, fixture == "missing" || fixture == "crash" || launch.auv3LatencyMilliseconds != nil else { return }
        guard session.project.tracks.allSatisfy({ track in track.instrumentPlugin == nil }), let target = session.project.tracks.first?.id else { return }
        let plugin = fixture == "missing"
            ? PluginReference(kind: .instrument, type: PluginReference.fourCC("aumu"), subtype: PluginReference.fourCC("MdlD"), manufacturer: PluginReference.fourCC("Moog"),
                              name: "Model D", maker: "Moog")
            : PluginReference(kind: .instrument, type: PluginReference.fourCC("aumu"), subtype: PluginReference.fourCC("samp"), manufacturer: PluginReference.fourCC("appl"),
                              name: "AUSampler", maker: "Apple")
        Task { @MainActor in session.edit { project in try PluginInstrumentEditing.assign(plugin, to: target, in: &project) } }
    }
}
