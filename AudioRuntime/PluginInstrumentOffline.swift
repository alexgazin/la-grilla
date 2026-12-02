import AVFoundation
import AudioDSP
import Foundation
import MusicDomain

// MARK: - 61 · Plug-in instruments in exports and frozen sounds (BUILD61_ARCHITECT §A3.4, design §3.7; group U)
//
// `PluginInstrumentOffline` is the app's `HostedInstrumentRendering`: every export (`OfflineRenderer.render`) creates
// separate AU instances with `isRenderingOffline = true` from the song's saved settings, prepares them exactly as the
// live host does and attaches them to the export's kernel through the same render function
// (`HostedUnitTrampoline`), so a deterministic plug-in exports what plays live. The renderer drops D (the plug-in delay
// compensation) with the master latency. A plug-in that is not installed, or does not open, is left out: its track
// exports with its frozen sound when current, else its built-in sound, and the receipt lists only what played.
//
// `PluginFreezer` makes the frozen sound ("Keep the plugin's sound in the song"): the track's performed notes through
// an offline instance, stereo at 48 kHz, written to disk as a build-60 take (CAF Int24, up to 10 minutes; the 54
// bounce's 160-second mono limit does not apply).

final class PluginInstrumentOffline: HostedInstrumentRendering, @unchecked Sendable {
    /// Registered as `HostedInstrumentRenderers.standard` at the first sync, so every export uses it.
    static let shared = PluginInstrumentOffline()

    private struct Attached {
        let unit: AVAudioUnit
        let attachment: HostedSlotAttachment
    }
    private let lock = NSLock()
    private var running: [UInt: [Attached]] = [:]

    func playable(_ project: Project) async -> Set<UUID> {
        Set(project.tracks.filter { track in track.instrumentPlugin.map { plugin in PluginCatalog.isInstalled(plugin) } == true }.map(\.id))
    }

    func attach(_ project: Project, kernel: OpaquePointer, sampleRate: Double) async throws -> [String] {
        let hosted = project.tracks.filter { track in track.instrumentPlugin != nil }
        let slots = HostedSlotPlan.assign(hosted.map(\.id), keeping: [:])
        var attached: [Attached] = [], played: [String] = []
        for track in hosted {
            try Task.checkCancellation()
            guard let plugin = track.instrumentPlugin, let slot = slots[track.id], PluginCatalog.isInstalled(plugin) else { continue }
            guard let unit = try? await PluginHost.instantiate(plugin) else { continue }
            guard let prepared = try? HostedUnitSetup.prepare(unit.auAudioUnit, sampleRate: sampleRate, offline: true) else { continue }
            guard let attachment = HostedSlotAttachment(kernel: kernel, slot: slot, identity: PluginInstrumentEditing.kernelIdentity(of: track.id),
                                                        latencyFrames: prepared.latencyFrames, tailFrames: prepared.tailFrames, context: prepared.context) else {
                // The kernel cannot host slots (step 0's stub): the track exports with its stand-in.
                unit.auAudioUnit.deallocateRenderResources()
                continue
            }
            attached.append(Attached(unit: unit, attachment: attachment))
            played.append(plugin.title)
        }
        lock.withLock { running[UInt(bitPattern: kernel)] = attached }
        return played
    }

    func detach(kernel: OpaquePointer) {
        let attached = lock.withLock { running.removeValue(forKey: UInt(bitPattern: kernel)) ?? [] }
        for item in attached { item.attachment.detach() }
        // The export renders on its own task and has finished: the kernel renders no more block, so the contexts can go
        // now (lg_hosted_released would only flip at a next block that never comes).
        for item in attached {
            item.attachment.release()
            item.unit.auAudioUnit.deallocateRenderResources()
        }
    }
}

enum PluginFreezer {
    /// Renders `notes` through the plug-in offline into a build-60 take file at `url` (stereo CAF Int24 at `rate`).
    static func render(_ reference: PluginReference, notes: [PluginInstrumentEditing.FreezeNote], seconds: Double, to url: URL, rate: Double = 48_000,
                       progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> TakeFileInfo {
        guard seconds.isFinite, seconds > 0, seconds <= AudioAssetRecord.audio2MaximumDuration - 0.25 else { throw PluginInstrumentError.freezeTooLong }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { throw PluginHostError.render }
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        let unit = try await PluginHost.instantiate(reference)
        unit.auAudioUnit.isRenderingOffline = true
        engine.attach(unit)
        engine.connect(unit, to: engine.mainMixerNode, format: format)
        try engine.start()
        defer { engine.stop() }
        guard let schedule = unit.auAudioUnit.scheduleMIDIEventBlock,
              let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4_096) else { throw PluginHostError.render }
        // Note-ons and note-offs at their sample positions (offs first at the same sample).
        var events: [(frame: Int64, off: Bool, bytes: [UInt8])] = []
        for note in notes {
            events.append((Int64((note.start * rate).rounded()), false, [0x90, UInt8(note.pitch), UInt8(note.velocity)]))
            events.append((Int64((note.end * rate).rounded()), true, [0x80, UInt8(note.pitch), 0]))
        }
        events.sort { ($0.frame, $0.off ? 0 : 1) < ($1.frame, $1.off ? 0 : 1) }
        let total = Int64((seconds * rate).rounded())
        let writer = try CAFInt24Writer(url: url, rate: Int(rate), channels: 2, maximumFrames: total)
        do {
            var cursor = 0, position: Int64 = 0
            while position < total {
                try Task.checkCancellation()
                let frames = min(4_096, total - position)
                while cursor < events.count, events[cursor].frame < position + frames {
                    let event = events[cursor]
                    let offset = max(0, event.frame - position)
                    event.bytes.withUnsafeBufferPointer { pointer in schedule(AUEventSampleTimeImmediate + offset, 0, event.bytes.count, pointer.baseAddress!) }
                    cursor += 1
                }
                guard try engine.renderOffline(AVAudioFrameCount(frames), to: buffer) == .success, let channels = buffer.floatChannelData else { throw PluginHostError.render }
                let left = UnsafePointer(channels[0]), right = UnsafePointer(buffer.format.channelCount > 1 ? channels[1] : channels[0])
                try writer.append(planar: [left, right], count: Int(buffer.frameLength))
                position += frames
                if position % 96_000 < 4_096 { progress(Double(position) / Double(total)) }
            }
            return try writer.finish()
        } catch {
            writer.cancel()
            throw error
        }
    }
}
