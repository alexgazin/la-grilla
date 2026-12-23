import Foundation
import AudioDSP

public struct WAVSettings: Sendable, Equatable {
    public var sampleRate: Int
    public var bitDepth: Int
    public var tailSeconds: Double
    public var dither: Bool
    /// I68: peak-normalize each stem to this level (dBFS); nil keeps the mix levels.
    public var normalizeStemsDBFS: Double?
    public init(sampleRate: Int = 48000, bitDepth: Int = 24, tailSeconds: Double = 2, dither: Bool = true, normalizeStemsDBFS: Double? = nil) {
        self.sampleRate = sampleRate; self.bitDepth = bitDepth; self.tailSeconds = tailSeconds; self.dither = dither; self.normalizeStemsDBFS = normalizeStemsDBFS
    }
    public func validate() throws {
        guard [44100,48000].contains(sampleRate), [16,24].contains(bitDepth), tailSeconds.isFinite, (0...10).contains(tailSeconds) else { throw ExportError.invalidSettings }
        if let target = normalizeStemsDBFS { guard target.isFinite, (-12...0).contains(target) else { throw ExportError.invalidSettings } }
    }
}
public enum ExportError: Error, LocalizedError {
    case invalidSettings, invalidRange, renderUnavailable, invalidArchive, archiveTooLarge, unsupportedArchive
    public var errorDescription: String? {
        let key = switch self {
        case .invalidSettings: "Choose 44.1 or 48 kHz, 16 or 24 bit, and a tail of 0–10 seconds."
        case .invalidRange: "Choose a non-empty range inside the song."
        case .renderUnavailable: "The offline audio renderer could not be prepared."
        case .invalidArchive: "This project archive is damaged or contains unsafe paths."
        case .archiveTooLarge: "This archive exceeds the supported size limit."
        case .unsupportedArchive: "This archive uses an unsupported format or compression method."
        }
        return NSLocalizedString(key, comment: "Export and import")
    }
}
public struct RenderReceipt: Sendable, Equatable {
    public let url: URL
    public let sampleRate: Int
    public let bitDepth: Int
    public let frames: Int
    public let peak: Float
    public let clipped: Bool
    /// 59: the version each track with a catalog instrument played (track id → tier), filled by the
    /// caller that resolved the instruments (`InstrumentResolver.tiers`). Empty for classic songs.
    public var tiers: [UUID: InstrumentTier] = [:]
    /// 61: where the song's audio came from, for imported material ("Source: your import «song.mp3», stems made on
    /// this iPhone"; group T fills it). Nil for songs without imported audio.
    public var source: String? = nil
    /// 61: the plug-in instruments that played ("Model D · Moog"), from `HostedInstrumentRendering` (group U).
    public var plugins: [String] = []
}
public enum OfflineRenderer {
    public static func renderPerformance(_ take:PerformanceTake,to url:URL,settings:WAVSettings=WAVSettings(tailSeconds:0),samples:SampleLibrary=SampleLibrary(),progress:@Sendable(Double)->Void={_ in})async throws->RenderReceipt {
        try take.validate();return try await render(take.source,to:url,settings:settings,performance:take,samples:samples,progress:progress)
    }
    /// Compiles an immutable value snapshot; the live AVAudioEngine is never touched.
    /// 60: `takes` is any `AudioTakeSource` (decoded 54/59 takes in an `AudioTakeLibrary`, or 60 takes
    /// read from disk), handed to `AudioTrackKernel.submit`.
    /// 61: `hosted` renders the song's plug-in instruments with offline instances (group U); nil uses
    /// `HostedInstrumentRenderers.standard` (the app's; none on Linux), and a song without `Track.instrumentPlugin` never
    /// asks it or attaches a slot (D = 0, bit-identical).
    public static func render(_ song: Project, to url: URL, settings: WAVSettings = WAVSettings(), range requested: Range<Int>? = nil, isolatedTrack requestedIsolation: UUID? = nil, performance:PerformanceTake?=nil, samples: SampleLibrary = SampleLibrary(), takes: any AudioTakeSource = AudioTakeLibrary(), hosted: (any HostedInstrumentRendering)? = nil, progress: @Sendable (Double) -> Void = { _ in }) async throws -> RenderReceipt {
        try Task.checkCancellation(); try song.validate(); try settings.validate()
        let range = requested ?? 0..<song.length
        guard range.lowerBound >= 0, range.upperBound <= song.length, !range.isEmpty else { throw ExportError.invalidRange }
        if let performance{try performance.validate();guard requestedIsolation==nil,song==performance.source,requested==nil else{throw ExportError.invalidSettings}}
        if let requestedIsolation, !song.tracks.contains(where: {$0.id == requestedIsolation}), !(song.audioTracks ?? []).contains(where: {$0.id == requestedIsolation}) { throw ExportError.invalidSettings }
        // 61 · U: plug-in tracks the renderer can play attach to hosted slots below; the others play their frozen sound
        // (on a lane of its own, when it is current and its recording is in `takes`) or their built-in sound. A song
        // without plug-in instruments renders exactly as before (no renderer is asked, nothing changes).
        let plugged = song.tracks.contains { $0.instrumentPlugin != nil }
        let renderer = plugged ? (hosted ?? HostedInstrumentRenderers.standard) : nil
        let live: Set<UUID> = await renderer?.playable(song) ?? []
        let project = plugged ? PluginInstrumentEditing.playback(song, live: live, hasRecording: { id in takes.withKernelTakes([id]) { found in found[id] != nil } }) : song
        // An isolated plug-in track whose frozen sound plays is heard from its lane.
        let isolatedTrack = requestedIsolation.map { id in
            let lane = PluginInstrumentEditing.frozenLaneID(for: id)
            return (project.audioTracks ?? []).contains { $0.id == lane } ? lane : id
        }
        guard let kernel = lg_create(Double(settings.sampleRate)) else { throw ExportError.renderUnavailable }
        defer { lg_destroy(kernel) }
        // 59: full packs stream synchronously here, byte-identical to live playback without underruns.
        InstrumentKernel.startStreaming(kernel, live: false)
        // 60: so do build-60 takes (group K; the stub changes nothing).
        AudioTrackKernel.startTakeStreaming(kernel, live: false)
        for (index,track) in project.tracks.enumerated(){_ = lg_preset_version(kernel,Int32(index),Int32(track.presetVersion))}
        let anySolo=project.tracks.contains(where: \.solo) || (project.audioTracks ?? []).contains(where: \.solo)
        let audible=Set(project.tracks.enumerated().filter { _,track in !track.mute && (!anySolo || track.solo) && (isolatedTrack == nil || track.id==isolatedTrack) }.map(\.offset))
        // 58: the feel moves timing and velocity exactly as live playback does (decided on absolute
        // ticks before the range is cut out); a song on the grid compiles as before.
        let compiled = PlaybackFeel.performed(project, range: range).filter{performance != nil || audible.contains($0.track)}
        let notes = compiled.map { LGNote(tick: Int32($0.tick), duration: Int32($0.duration), pitch: Int32($0.pitch), velocity: Int32($0.velocity), track: Int32($0.track), pad: Int32($0.pad),instrument:Int32($0.instrument)) }
        let firstSection=performance.flatMap{take in take.source.sections.first{$0.id==take.events.first?.sectionID}}
        let start=firstSection?.start ?? 0,end=firstSection.map{$0.start+$0.length} ?? range.count
        let submitted = try samples.withRoutes(for: project) { instruments, pads in
            notes.withUnsafeBufferPointer {
                lg_submit_samples_eq(kernel, $0.baseAddress, Int32($0.count), project.bpm, Int32(start), Int32(end),
                                  performance == nil ? 0 : 1, Int32(clamping: project.revision), instruments, pads,project.equalizerBands(includeMaster:isolatedTrack == nil))
            }
        }
        guard submitted != 0 else { throw ExportError.renderUnavailable }
        let solo = project.tracks.contains(where: \.solo) || (project.audioTracks ?? []).contains(where: \.solo)
        // 54: recorded audio tracks play with the song (not in performance replays).
        if performance == nil { guard AudioTrackKernel.submit(project, range: range, kernel: kernel, takes: takes, isolated: isolatedTrack, live: false) else { throw ExportError.renderUnavailable } }
        // 65: a level-matched track plays its voice's trim above its fader (`voiceTrims`; 0 elsewhere).
        let trims = project.voiceTrims(samples), gains = project.playingGains(trims: trims)
        for (index, track) in project.tracks.enumerated() {
            let audible = !track.mute && (!solo || track.solo) && (isolatedTrack == nil || isolatedTrack == track.id)
            lg_mix(kernel, Int32(index), Float(gains[index]), Float(track.pan), audible ? 1 : 0)
        }
        // Stems retain track gain and pan, but exclude master gain. Mute/solo are honored.
        lg_master(kernel, Float(isolatedTrack == nil ? project.master : 0))
        let fx=isolatedTrack==nil ? (project.masterFX ?? MasterFX()):MasterFX();lg_effects(kernel,Float(fx.filter),Float(fx.delayWet))
        lg_metronome(kernel, 0); lg_tail_on_end(kernel, settings.tailSeconds > 0 ? 1 : 0)
        guard project.applyDynamics(to: kernel, includeMaster: isolatedTrack == nil) else { throw ExportError.renderUnavailable }
        // 61: the hosted slots (group A) and mastering 2.0 (group M), as live playback sends them; nothing for a song
        // without plug-in instruments or mastering.
        guard project.applyHosted(to: kernel), project.applyMastering(to: kernel, includeMaster: isolatedTrack == nil) else { throw ExportError.renderUnavailable }
        // 61 · U: the plug-ins attach before the first block (D, the compensation, is dropped with the master latency).
        let attaching = live.isEmpty ? nil : renderer
        let played = try await attaching?.attach(project, kernel: kernel, sampleRate: Double(settings.sampleRate)) ?? []
        defer { attaching?.detach(kernel: kernel) }
        guard project.applyFeel(to: kernel, seedOrigin: performance == nil ? range.lowerBound : 0) else { throw ExportError.renderUnavailable }
        // 59: the instruments' expression and the notes' bends, exactly as live playback sends them
        // (a song without either sends count 0, which is bit-identical).
        guard project.applyExpression(to: kernel), project.applyNoteCurves(to: kernel, notes: compiled, revision: project.revision) else { throw ExportError.renderUnavailable }
        // 60: the audio tracks' live tune and the chord masks it follows, as live playback sends them.
        guard project.applyAudioTune(to: kernel, revision: project.revision, rangeStart: performance == nil ? range.lowerBound : 0) else { throw ExportError.renderUnavailable }
        project.applySynths(to: kernel)
        if isolatedTrack == nil { guard project.applyAutomation(to: kernel, rangeStart: performance == nil ? range.lowerBound : 0, trims: trims) else { throw ExportError.renderUnavailable } }
        var left = [Float](repeating: 0, count: 4096), right = left
        // Settle the exact same DSP ramps before the first written sample.
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel,l.baseAddress,r.baseAddress,Int32(min(4096,settings.sampleRate / 20))) } }
        let contentFrames:Int
        if let performance,let firstSection {
            contentFrames=Int((performance.durationSeconds*Double(settings.sampleRate)).rounded())
            let events=try PerformanceCodec.kernelEvents(performance,targetRate:Double(settings.sampleRate))
            let ok=events.withUnsafeBufferPointer{lg_perform_replay_submit(kernel,$0.baseAddress,Int32($0.count),UInt64(contentFrames),1)}
            guard ok != 0 else{throw ExportError.renderUnavailable}
            lg_seek(kernel,Int32(firstSection.start))
            guard lg_perform_begin(kernel,Int32(project.sections.firstIndex{$0.id==firstSection.id}!+1),1,0,0) != 0 else{throw ExportError.renderUnavailable}
        }else{lg_seek(kernel, 0);lg_play(kernel,1);contentFrames=Int((Double(range.count)*60/(project.bpm*Double(ppq))*Double(settings.sampleRate)).rounded())}
        let frames=contentFrames+Int((settings.tailSeconds*Double(settings.sampleRate)).rounded())
        // The limiter's look-ahead delays the master; drop it so the file starts on the beat. 61: so do the true-peak
        // stage of mastering 2.0 (lg_master_latency = lg_limiter_latency while it is off) and the plug-in delay
        // compensation D (0 without hosted slots).
        var latency=Int(lg_master_latency(kernel))+Int(lg_hosted_compensation(kernel))
        while latency>0{let count=min(4096,latency);left.withUnsafeMutableBufferPointer{l in right.withUnsafeMutableBufferPointer{r in lg_render(kernel,l.baseAddress,r.baseAddress,Int32(count))}};latency-=count}
        var complete = false
        defer { if !complete {try? FileManager.default.removeItem(at:url)} }
        let writer = try PCMWriter(url: url, sampleRate: settings.sampleRate, bits: settings.bitDepth, frames: frames)
        defer {try? writer.close()}
        var position = 0; var peak: Float = 0; var random: UInt32 = 0x4C475741
        let dither = settings.dither && settings.bitDepth == 16
        // 59: a studio export ends at or under −1 dBTP by construction (`TruePeakCeiling`); under the
        // ceiling its samples pass unchanged, so those files keep their bytes. Stems and songs
        // without the studio write exactly what the kernel renders, as before.
        var ceiling = project.studioMix != nil && isolatedTrack == nil ? TruePeakCeiling(sampleRate: settings.sampleRate) : nil
        progress(0)
        while position < frames {
            try Task.checkCancellation()
            let count = min(4096, frames-position)
            left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel,l.baseAddress,r.baseAddress,Int32(count)) } }
            peak = max(peak,lg_meter(kernel,Int32(masterBus)))
            let ready = ceiling?.process(left: &left, right: &right, count: count) ?? count
            try writer.append(left: left, right: right, count: ready, dither: dither, random: &random)
            position += count
            if position % (4096*16) == 0 { progress(Double(position)/Double(frames)); await Task.yield() }
        }
        // The stage's look-ahead: silence after the end (as the meter assumes) pushes its last frames out.
        if var stage = ceiling {
            var flushed = 0
            while flushed < stage.latency {
                let count = min(4096, stage.latency - flushed)
                for index in 0..<count { left[index] = 0; right[index] = 0 }
                let ready = stage.process(left: &left, right: &right, count: count)
                try writer.append(left: left, right: right, count: ready, dither: dither, random: &random)
                flushed += count
            }
        }
        try Task.checkCancellation(); try writer.close(); complete = true; progress(1)
        var receipt=RenderReceipt(url:url,sampleRate:settings.sampleRate,bitDepth:settings.bitDepth,frames:frames,peak:peak,clipped:peak>=0.98)
        receipt.plugins=played
        return receipt
    }
}
private final class PCMWriter {
    private let handle: FileHandle
    private let bits: Int
    private var closed = false
    init(url: URL, sampleRate: Int, bits: Int, frames: Int) throws {
        self.bits = bits
        let bytes = frames * 2 * (bits/8)
        guard frames > 0, bytes <= Int(UInt32.max)-36 else { throw ExportError.archiveTooLarge }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath:url.path,contents:nil) else {throw CocoaError(.fileWriteUnknown)}
        handle = try FileHandle(forWritingTo:url)
        try handle.write(contentsOf: pcmWAVHeader(rate: sampleRate, channels: 2, bits: bits, byteCount: bytes))
    }
    func append(left:[Float],right:[Float],count:Int,dither:Bool,random:inout UInt32) throws {
        var data=Data(); data.reserveCapacity(count*2*(bits/8)); let scale = bits == 16 ? 32767.0 : 8388607.0
        func noise(_ state:inout UInt32)->Double {state ^= state<<13;state ^= state>>17;state ^= state<<5;return Double(state)/Double(UInt32.max)}
        for frame in 0..<count { for channel in 0..<2 {
            let sample = channel == 0 ? left[frame] : right[frame]
            let value=Double(sample.isFinite ? sample : 0)
            let quantized=Int32((max(-1,min(1,value))*scale+(dither ? noise(&random)-noise(&random):0)).rounded())
            let raw=UInt32(bitPattern:quantized)
            data.append(UInt8(raw&255)); data.append(UInt8((raw>>8)&255)); if bits == 24 {data.append(UInt8((raw>>16)&255))}
        }}
        try handle.write(contentsOf:data)
    }
    func close() throws {if !closed {closed=true;try handle.close()}}
}
func pcmWAVHeader(rate: Int, channels: Int, bits: Int, byteCount: Int) -> Data {
    let blockBytes = channels * (bits / 8)
    var header = Data("RIFF".utf8)
    header.little(UInt32(byteCount + 36)); header.append(contentsOf: "WAVEfmt ".utf8)
    header.little(UInt32(16)); header.little(UInt16(1)); header.little(UInt16(channels))
    header.little(UInt32(rate)); header.little(UInt32(rate * blockBytes)); header.little(UInt16(blockBytes)); header.little(UInt16(bits))
    header.append(contentsOf: "data".utf8); header.little(UInt32(byteCount))
    return header
}

extension Data {
    mutating func little<T: FixedWidthInteger>(_ value:T) {var v=value.littleEndian; Swift.withUnsafeBytes(of:&v){append(contentsOf:$0)}}
}
