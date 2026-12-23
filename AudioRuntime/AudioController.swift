import AVFoundation
import AudioDSP
import MusicDomain
import Observation
import Darwin
import Foundation

/// Only routing metadata is retained for a rendered generation, never a second
/// mutable project. MIDI must follow the layout actually adopted by the callback.
struct AudioMIDIRouting {
    let midi:MIDISettings
    let tracks:[Track]
}
private struct AudioTrackLayout:Equatable {
    let identity:UInt64
    let instrument:Int32
    let preset:Int32
    let channel:Int32
    let sample: SampleAsset?
    let pads: [Int: SampleAsset]?
    /// 58: the studio bank the track plays, nil while it plays its v1 `sample` (no id, or the bank
    /// is not loaded yet). A v1→v2 change, its Undo, or a bank that loads late resubmits the song.
    let studio: String?
}
final class KernelHandle: @unchecked Sendable {
    let pointer: OpaquePointer
    /// 61 · P, J: the render front between the source node and the kernel (`GrillaFront.h`): the room's scheduled
    /// start and stop, the practice stretch. Idle (or nil) it renders straight through, bit-identically.
    let front: OpaquePointer?
    /// 59: the stream engine started (`lg_stream_start`): full packs can play live.
    let streams: Bool
    init(rate: Double) throws {
        guard let pointer=lg_create(rate) else {
            throw NSError(domain:"LaGrilla.Audio",code:2,userInfo:[NSLocalizedDescriptionKey:"Could not allocate the audio renderer."])
        }
        // 59: full packs stream from disk through the reader thread (export reads synchronously).
        streams=InstrumentKernel.startStreaming(pointer, live: true)
        // 60: so do build-60 takes (group K; the step-0 stub changes nothing).
        AudioTrackKernel.startTakeStreaming(pointer, live: true)
        // 60: the monitor ring the input's sink node feeds (8,192 stereo frames), allocated here on
        // the control thread before anything renders (group K; 0 until the kernel has it).
        monitorReady=lg_monitor_config(pointer,2,8192)==1
        front=lg_render_front_create(rate,4096)
        self.pointer=pointer
    }
    /// 60: the kernel accepted the monitor ring, so a recording can hear itself through its lane.
    let monitorReady: Bool
    deinit { lg_render_front_destroy(front); lg_destroy(pointer) }   // 61: the front first (nothing renders through either now)
}

/// Bounded, read-only startup/recovery evidence. It contains no audio, device
/// names, port identifiers or user project data, and never creates an input node.
struct AudioFailureDetails:Codable,Sendable {
    let stage:String
    let domain:String
    let code:Int
    let fourCC:String?
    let detail:String
    let category:String
    let mode:String
    let sessionSampleRate:Double?
    let outputPortTypes:[String]
    let observedOutputSampleRate:Double?
    let observedOutputChannels:Int?
    let inputPriming:String
    let inputPrimed:Bool
    let preferenceWarnings:[String]
    let qaInjected:Bool
    let inputRetirementCount:Int
    let inputRetirementMilliseconds:Double
    let inputRetirementPending:Bool
    let currentGraphHasInputNode:Bool
    let activeAudioGraphCount:Int
}

/// Input failure metadata is deliberately copied into a separate, sanitized
/// shape. The historical QA route snapshots contain port names; those snapshots
/// must never be serialized into a user's shareable support report.
struct AudioInputFailureDetails:Codable,Sendable {
    struct Port:Codable,Sendable {
        let type:String
        let channels:Int
        init(_ port:AVAudioSessionPortDescription){type=String(port.portType.rawValue.prefix(80));channels=port.channels?.count ?? 0}
    }
    struct Route:Codable,Sendable {
        let stage:String
        let hardwareInput:LiveInputRouteSnapshot.Format
        let engineInput:LiveInputRouteSnapshot.Format
        let inputUnit:LiveInputRouteSnapshot.IOUnit
        let outputUnit:LiveInputRouteSnapshot.IOUnit
        init(_ value:LiveInputRouteSnapshot){stage=value.stage;hardwareInput=value.inputFormat;engineInput=value.outputFormat;inputUnit=value.inputUnit;outputUnit=value.outputUnit}
    }
    let stage:String
    let domain:String
    let code:Int
    let permission:String
    let category:String
    let mode:String
    let sessionSampleRate:Double?
    let inputAvailable:Bool
    let inputs:[Port]
    let availableInputs:[Port]
    let outputs:[Port]
    let observations:[Route]
    let inputPriming:String
    let inputPrimedAtStartup:Bool
    let inputTransitionCount:Int
    let inputTransitionMilliseconds:Double
    var cleanupDomain:String?
    var cleanupCode:Int?
}

private struct AudioStartFailure:LocalizedError {
    let underlying:Error
    var errorDescription:String? {
        NSLocalizedString("Audio could not start. Check the audio route and retry.",comment:"Audio startup")
    }
}
/// The render block must be constructed outside MainActor. AVFAudio's legacy block
/// type does not express Sendable; creating it in prepare() inherits MainActor
/// and Swift 6 traps when the engine calls it on the real-time audio thread.
private enum AudioRender {
    nonisolated static func makeSource(format: AVAudioFormat, kernel: KernelHandle,hub:MIDIHubHandle) -> AVAudioSourceNode {
        var info=mach_timebase_info_data_t();mach_timebase_info(&info)
        let ticks=1_000_000_000*Double(info.denom)/Double(info.numer)
        return AVAudioSourceNode(format:format) { @Sendable [kernel,hub] _, stamp, count, buffers in
            let output=UnsafeMutableAudioBufferListPointer(buffers)
            guard output.count==2,let left=output[0].mData,let right=output[1].mData else {
                for buffer in output {if let data=buffer.mData{memset(data,0,Int(buffer.mDataByteSize))}}
                return noErr
            }
            let host=stamp.pointee.mHostTime==0 ? mach_absolute_time():stamp.pointee.mHostTime
            // 61 · P: through the render front (an idle or missing front calls lg_render_midi, bit-identical).
            lg_render_front_render(kernel.front,kernel.pointer,hub.pointer,host,ticks,left.assumingMemoryBound(to:Float.self),right.assumingMemoryBound(to:Float.self),Int32(count))
            return noErr
        }
    }
}
@MainActor @Observable final class AudioController {
    @ObservationIgnored var samples = SampleLibrary()
    /// 54 · Decoded takes of audio tracks (exports read them) and their kernel buffers, made once
    /// per take so a sync never copies a recording again.
    @ObservationIgnored private(set) var takes = AudioTakeLibrary()
    @ObservationIgnored private var liveTakes:[UUID:OpaquePointer]=[:]
    @ObservationIgnored private var submittedAudio:(kernel:OpaquePointer,plan:AudioTrackKernel.Plan,tune:Int)?
    func insertTake(_ id:UUID,samples:[Float],rate:Double){
        takes.insert(id,samples:samples,rate:rate)
        if liveTakes[id]==nil,let buffer=samples.withUnsafeBufferPointer({lg_audio_create($0.baseAddress,Int32(clamping:$0.count),Int32(rate.rounded()))}){liveTakes[id]=buffer}
        submittedAudio=nil
    }
    func retainTakes(_ ids:Set<UUID>){
        takes.retainOnly(ids)
        for (id,buffer) in liveTakes where !ids.contains(id){lg_audio_release(buffer);liveTakes[id]=nil}
        takeFiles.retainOnly(ids)
    }
    func hasTake(_ id:UUID)->Bool{liveTakes[id] != nil || takeFiles.contains(id)}
    /// 60 · Build-60 takes play from their files (`LGTakeFile`, group K's take streams): a handle per
    /// take, nothing read into memory, so the 54 double copy is gone for them.
    @ObservationIgnored private(set) var takeFiles=TakeFileHandles()
    @discardableResult func insertTakeFile(_ id:UUID,url:URL)->Bool{
        guard takeFiles.insert(id,url:url) else{return false}
        submittedAudio=nil;return true
    }
    /// 60 · What an export plays: the decoded 54/59 takes and the build-60 take files.
    var takeSource:ProjectTakes{ProjectTakes(memory:takes,files:takeFiles.urls)}
    /// The kernel's takes: buffers for 54/59 takes, file handles for build-60 takes.
    private var kernelTakes:[UUID:AudioKernelTake]{
        var all=liveTakes.mapValues{AudioKernelTake.buffer($0)}
        for (id,file) in takeFiles.handles{all[id] = .file(file)}
        return all
    }
    /// Hands the audio clips to the kernel when they changed (missing takes wait for loading).
    /// 60: `AudioTrackKernel` builds and sends the lanes (group V); this keeps the live cache. Takes
    /// with pitch edits play their renders and rendered harmony lines join their lanes (group H's
    /// `TuneRenderQueue`, the same files every export plays); a new render resubmits.
    @discardableResult func submitAudio(_ p:Project)->Bool {
        guard let k=handle?.pointer else{return false}
        let tuning=TuneRenderQueue.shared
        let rendered=tuning.liveBuffers()
        var plan=AudioTrackKernel.plan(p,harmonies:tuning.harmonyPlacements)
        plan.clips=plan.clips.filter{hasTake($0.assetID) || rendered[$0.assetID] != nil}
        plan=GuideVoiceLive.shared.lane(plan,project:p) // 65 · the guide singer's lanes (this submit never added them)
        if let last=submittedAudio,last.kernel==k,last.plan==plan,last.tune==tuning.revision{return true}
        var takes=kernelTakes
        for (id,buffer) in rendered{takes[id] = .buffer(buffer)}
        guard GuideVoiceLive.shared.submit(plan,kernel:k,takes:takes) else{return false}
        submittedAudio=(k,plan,tuning.revision);return true
    }
    func audioMeter(_ lane:Int)->Float{guard let k=handle?.pointer else{return 0};return lg_audio_meter(k,Int32(lane))}
    /// 60 · The lane's strip meter (peaks after the fader, compressor and de-esser reduction in dB);
    /// zeros until group K's strips report.
    func laneMeter(_ lane:Int)->LGLaneMeter{
        var meter=LGLaneMeter()
        guard let k=handle?.pointer else{return meter}
        _ = lg_audio_lane_meter(k,Int32(lane),&meter);return meter
    }
    /// 60 · The live kernel, for the input sink's monitor ring (only when the kernel has one).
    var monitorKernel:KernelHandle?{handle?.monitorReady == true ? handle:nil}
    /// 60 · Routes the input to the armed lane (nil switches monitoring off).
    func setMonitor(_ plan:MonitorPlan?){
        guard let k=handle?.pointer else{return}
        var route=plan?.kernelRoute ?? LGMonitorRoute(lane:0,enabled:0,gainDB:0,punchIn:-1,punchOut:-1,crossfadeMs:10,hearLane:1)
        _ = lg_monitor_route(k,&route)
    }
    /// 60 · Blocks over budget since the last call (render load, group K): the strips cannot keep up.
    /// Read without resetting, so the latency lab's own reads keep their counts.
    @ObservationIgnored private var seenOverBudget:UInt64=0
    func renderOverBudget()->Bool{
        guard let k=handle?.pointer else{return false}
        var load=LGRenderLoad()
        guard lg_render_load(k,&load,0)==1 else{return false}
        defer{seenOverBudget=load.overBudget}
        return load.overBudget>seenOverBudget
    }

    /// 54 · Effect plugins after the whole mix: kernel → effects → mixer. `signature` names what
    /// is connected so a sync only rebuilds the chain when the song's effects change.
    @ObservationIgnored private(set) var masterUnits:[AVAudioUnit]=[]
    @ObservationIgnored private(set) var masterSignature:[String]=[]
    @ObservationIgnored private weak var masterEngine:AVAudioEngine?
    func masterChainCurrent(_ signature:[String])->Bool{masterSignature==signature && masterEngine===engine && engine != nil}
    func setMasterEffects(_ units:[AVAudioUnit],signature:[String]){
        guard let engine,let source else{return}
        let format=source.outputFormat(forBus:0)
        engine.disconnectNodeOutput(source)
        for unit in masterUnits where unit.engine===engine{engine.disconnectNodeOutput(unit);engine.detach(unit)}
        var previous:AVAudioNode=source
        for unit in units{engine.attach(unit);engine.connect(previous,to:unit,format:format);previous=unit}
        engine.connect(previous,to:engine.mainMixerNode,format:format)
        masterUnits=units;masterSignature=signature;masterEngine=engine
    }
    enum InputPrimingPolicy:String {case platformDefault,outputOnly,sharedInputFirst}
    private let inputPriming:InputPrimingPolicy
    private(set) var inputPrimedAtStartup=false
    private(set) var failureDetails:AudioFailureDetails?
    private(set) var inputFailureDetails:AudioInputFailureDetails?
    // Historical result of the latest capture setup, not current mic usage.
    // After retirement currentGraphHasInputNode describes the new output graph.
    private(set) var inputConfigured=false
    private(set) var inputTransitionCount=0
    private(set) var inputTransitionMilliseconds=0.0
    private(set) var inputRetirementCount=0
    private(set) var inputRetirementMilliseconds=0.0
    @ObservationIgnored private weak var lastRetiredInputEngine:AVAudioEngine?
    @ObservationIgnored private var pendingInputRetirement:PendingInputRetirement?
    @ObservationIgnored private var inputNodeTouchedInCurrentGraph=false
    private struct PendingInputRetirement {
        let engine:AVAudioEngine
        let category:AVAudioSession.Category
        let mode:AVAudioSession.Mode
        let options:AVAudioSession.CategoryOptions
        let began:UInt64
    }
    var inputRetirementPending:Bool{pendingInputRetirement != nil}
    // Inspect attachment state without invoking the lazy inputNode getter.
    var currentGraphHasInputNode:Bool{engine?.attachedNodes.contains{$0 is AVAudioInputNode} ?? false}
    var retiredInputGraphStopped:Bool{
        if let lastRetiredInputEngine{return !lastRetiredInputEngine.isRunning}
        return inputRetirementCount>0
    }
    var activeAudioGraphCount:Int{
        var count=engine?.isRunning == true ? 1:0
        if let retired=lastRetiredInputEngine,retired !== engine,retired.isRunning{count+=1}
        return count
    }
    var inputPrimingName:String{inputPriming.rawValue}
    @ObservationIgnored private var preferenceWarnings:[String]=[]
    @ObservationIgnored private var observedOutputSampleRate:Double?
    @ObservationIgnored private var observedOutputChannels:Int?
    let midiHub=MIDIHubHandle()
    private var engine: AVAudioEngine?
    private var source: AVAudioSourceNode?
    private var handle: KernelHandle?
    /// 61 · P, J: the live render front and its kernel (`GrillaFront.h`), nil until the engine runs; a restarted engine
    /// brings a new, idle front, so practice (and the room) set it again.
    var renderFront:(front:OpaquePointer,kernel:OpaquePointer)?{guard let h=handle,let f=h.front else{return nil};return (f,h.pointer)}
    var tick: Double = 0; var playing = false; var appliedRevision = -1
    var meters: [Float] = Array(repeating:0,count:masterBus+1); var sampleRate: Double = 48000
    /// Luz meters: the highest recent level per bus, held 1 s, then falling.
    var peakHolds: [Float] = Array(repeating:0,count:masterBus+1)
    /// U37 · How many times each pad has sounded (read with the meters; the UI lights pads that changed).
    var padHits: [UInt32] = Array(repeating:0,count:16)
    @ObservationIgnored private var peakTimes = [TimeInterval](repeating:0,count:masterBus+1)
    var countRemaining = 0; var error: String?
    var overflows = 0
    @ObservationIgnored var onPoll:(()->Void)?
    @ObservationIgnored var onRuntimeTrace:((String)->Void)?
    @ObservationIgnored private var lastRuntimeTracePoll:String?
    @ObservationIgnored private var powerObserver: NSObjectProtocol?
    private var timer: Timer?
    @ObservationIgnored private var configurationObserver:NSObjectProtocol?
    private var generation = 0
    @ObservationIgnored private var musicCompilationCache=MusicCompilationCache()
    private var submittedNotes:[CompiledNote]?;private var submittedBPM=0.0;private var submittedRange:Range<Int>?;private var submittedLoop=false;private var submittedProject:UUID?
    private var performanceEpoch=0
    private var performanceBuffer=[LGPerformanceEvent](repeating:LGPerformanceEvent(),count:512)
    private var sentRevisions: [Int:Int] = [:]
    private var submittedLayout:[AudioTrackLayout]=[]
    /// 59: the banks routed with the last submit (`SampleLibrary.routesToken`).
    private var submittedRoutes:UInt64=0
    private var routing:[Int:AudioMIDIRouting]=[:]
    private var pendingPreviews:[(UUID,Int)]=[]
    init(inputPriming:InputPrimingPolicy = .platformDefault){
        if inputPriming != .platformDefault {self.inputPriming=inputPriming}
        else if ProcessInfo.processInfo.arguments.contains("--uitesting"),ProcessInfo.processInfo.arguments.contains("--device-output-startup") {self.inputPriming = .outputOnly}
        else {
            #if targetEnvironment(simulator)
            self.inputPriming = .sharedInputFirst
            #else
            self.inputPriming = .outputOnly
            #endif
        }
    }
    var isPrepared: Bool { engine?.isRunning == true }
    /// 84: counts the changes of the audio route. The system's own route is not observed, so whoever reads it reads this with it: a screen
    /// that says "put on wired headphones" follows when they are put on, also while the song plays.
    private(set) var routeVersion=0
    func routeDidChange(){routeVersion &+= 1}
    /// U16: output port types of the current route, first first.
    var outputPortTypes:[String]{_ = routeVersion;return AVAudioSession.sharedInstance().currentRoute.outputs.map{$0.portType.rawValue}}
    var wirelessOutput:Bool {
        _ = routeVersion
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains{[AVAudioSession.Port.bluetoothA2DP,.bluetoothHFP,.bluetoothLE,.airPlay].contains($0.portType)}
    }
    var captureEngine:AVAudioEngine? {engine}
    var pendingSnapshot:Bool {guard let k=handle?.pointer else{return false};return generation != Int(lg_revision(k))}
    var activeMIDIRouting:AudioMIDIRouting? {guard let k=handle?.pointer else{return nil};return routing[Int(lg_revision(k))]}
    /// Bounded metadata retained alongside the kernel's three musical slots.
    var retainedRoutingCount:Int {routing.count}
    /// Control-path diagnostic; no render callback consults the compiler cache.
    var musicCompilationCount:Int{musicCompilationCache.compileCount}
    /// U37: compiled notes of a project from the shared cache (the playing project is already compiled).
    func compiledNotes(_ p:Project)->[CompiledNote]{musicCompilationCache.notes(p)}
    var clock: UInt64 = 0
    var failureReport:String {
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        if let inputFailureDetails {
            struct Report:Encodable {let output:AudioFailureDetails?;let input:AudioInputFailureDetails}
            guard let data=try? encoder.encode(Report(output:failureDetails,input:inputFailureDetails))else{return ""}
            return String(decoding:data,as:UTF8.self)
        }
        guard let failureDetails,let data=try? encoder.encode(failureDetails)else{return ""}
        return String(decoding:data,as:UTF8.self)
    }
    /// Read-only native test diagnostics. Never called from the render thread.
    var runtimeTraceState:String {
        let prefix="engineRunning=\(engine?.isRunning == true) controllerPlaying=\(playing) controllerTick=\(tick) controllerClock=\(clock) appliedRevision=\(appliedRevision) submittedGeneration=\(generation) inputPriming=\(inputPriming.rawValue) inputPrimed=\(inputPrimedAtStartup) inputConfigured=\(inputConfigured) inputTransitionCount=\(inputTransitionCount) inputTransitionMilliseconds=\(inputTransitionMilliseconds) inputRetirementCount=\(inputRetirementCount) inputRetirementMilliseconds=\(inputRetirementMilliseconds) inputRetirementPending=\(inputRetirementPending) currentGraphHasInputNode=\(currentGraphHasInputNode) retiredInputGraphStopped=\(retiredInputGraphStopped) activeAudioGraphCount=\(activeAudioGraphCount) failureStage=\(failureDetails?.stage ?? "none") qaAudioUnavailable=\(failureDetails?.qaInjected ?? false)"
        guard let k=handle?.pointer else{return prefix+" kernel=none error=\(error ?? "none")"}
        let revision=Int(lg_revision(k))
        return prefix+" kernel=\(UInt(bitPattern:k)) actualClock=\(lg_clock(k)) actualTick=\(lg_tick(k)) actualPlaying=\(lg_playing(k)) actualGeneration=\(revision) actualRevision=\(sentRevisions[revision] ?? -1) pending=\(generation != revision) error=\(error ?? "none")"
    }
    func prepare() throws {
        // A failed privacy handoff must retry a fresh output-only graph, never
        // revive the input-enabled graph that was deliberately retired.
        if pendingInputRetirement != nil{try finishInputRetirement();return}
        if engine?.isRunning == true { return }
        // A microphone category/configuration change may stop AVAudioEngine.
        // Restart the same graph: replacing the kernel would lose its clock,
        // pending musical transaction, held MIDI and ongoing performance.
        var stage="activate-existing-output"
        var pendingEngine:AVAudioEngine?
        do {
            if let engine,handle != nil {
                try AVAudioSession.sharedInstance().setActive(true)
                try startOutputGraph(engine,stage:&stage);error=nil;return
            }
            let arguments=ProcessInfo.processInfo.arguments
            if arguments.contains("--uitesting"),arguments.contains("--audio-unavailable") {
                stage="qa-output-unavailable"
                throw unavailableOutput()
            }
            let session = AVAudioSession.sharedInstance()
            stage="set-playback-category"
            // 84 · Another app is playing, a reference to compare with or a podcast: the studio opens beside it instead of
            // stopping it. The first thing of ours that plays takes the output, and the other app stops as before.
            playsBesideOthers=session.isOtherAudioPlaying
            try session.setCategory(.playback, mode: .default, options: playsBesideOthers ? [.mixWithOthers]:[])
            preferenceWarnings=[]
            // These are preferences, not requirements. Use the negotiated
            // hardware format even when a route rejects the requested hints.
            preference("sample-rate"){try session.setPreferredSampleRate(48000)}
            // 60: the low-latency mode (group L) chooses the buffer; 5.3 ms until it is on.
            preference("io-buffer"){try session.setPreferredIOBufferDuration(LowLatencyMode.preferredBuffer)}
            stage="activate-playback"
            try session.setActive(true)
            let e=AVAudioEngine();pendingEngine=e
            inputPrimedAtStartup=false;inputNodeTouchedInCurrentGraph=false
            if inputPriming == .sharedInputFirst {
                // Simulator HAL requires this ordering for later shared input.
                // A physical playback-only graph must not initialize input
                // before the user explicitly grants capture permission.
                stage="prime-simulator-input"
                _ = e.inputNode;inputPrimedAtStartup=true;inputNodeTouchedInCurrentGraph=true
            }
            stage="read-initial-output-format"
            let output=try outputFormat(e)
            sampleRate=output.sampleRate
            let h=try KernelHandle(rate:sampleRate)
            // 59: the resolver offers full packs only once the kernel streams from disk.
            if h.streams{PackManager.shared.setStreaming(true)}
            // Preserve position only when creating a new kernel after an idle
            // reset. Recovery of an existing graph never resets/seeks it.
            lg_seek(h.pointer,Int32(max(0,tick).rounded(.down)))
            asked=Asked(tick:max(0,tick).rounded(.down),clock:0)
            guard let format=AVAudioFormat(standardFormatWithSampleRate:sampleRate,channels:2)else{throw unavailableOutput()}
            let node=AudioRender.makeSource(format:format,kernel:h,hub:midiHub)
            stage="connect-source"
            e.attach(node);e.connect(node,to:e.mainMixerNode,format:format)
            try startOutputGraph(e,stage:&stage)
            metronomeSettings.apply(to: h.pointer)
            handle=h;source=node;engine=e;submittedNotes=nil;pendingEngine=nil
            observeConfiguration(of:e)
            startPolling()
            error=nil
        }catch {
            pendingEngine?.stop()
            recordFailure(error,stage:stage,qaInjected:stage=="qa-output-unavailable")
            throw AudioStartFailure(underlying:error)
        }
    }
    /// An output-only I/O unit may already be initialized without input. Stop
    /// it BEFORE changing category or lazily creating the input node, rather
    /// than asking an initialized output unit for a zero-format input and then
    /// trying to repair it. The source/kernel and every musical queue survive.
    /// Simulator's input-first graph already owns input and needs no such stop.
    /// Reapply this for each output-only lease: restoring playback or changing
    /// hardware can invalidate the previous input configuration.
    func beginMicrophoneConfiguration()throws->UInt64? {
        guard let engine,handle != nil else{throw LiveInputError.outputUnavailable}
        inputConfigured=false
        guard !inputPrimedAtStartup else{return nil}
        let began=mach_absolute_time()
        engine.stop()
        inputTransitionCount+=1
        onRuntimeTrace?("audio.input.transition.begin")
        return began
    }
    func finishMicrophoneConfiguration(_ began:UInt64?,ready:Bool){
        inputConfigured=ready
        if let began {
            var info=mach_timebase_info_data_t();mach_timebase_info(&info)
            inputTransitionMilliseconds=Double(mach_absolute_time()-began)*Double(info.numer)/Double(info.denom)/1_000_000
        }
        onRuntimeTrace?(ready ? "audio.input.transition.ready":"audio.input.transition.failed")
    }
    func recordInputFailure(_ cause:Error,stage:String,routes:[LiveInputRouteSnapshot]){
        let failure=cause as NSError,session=AVAudioSession.sharedInstance()
        let permission=AVAudioApplication.shared.recordPermission
        inputFailureDetails=AudioInputFailureDetails(
            stage:String(stage.prefix(100)),domain:String(failure.domain.prefix(160)),code:failure.code,
            permission:permission == .granted ? "granted":permission == .denied ? "denied":"undetermined",
            category:session.category.rawValue,mode:session.mode.rawValue,
            sessionSampleRate:session.sampleRate.isFinite ? session.sampleRate:nil,
            inputAvailable:session.isInputAvailable,
            inputs:session.currentRoute.inputs.prefix(8).map{.init($0)},
            availableInputs:(session.availableInputs ?? []).prefix(8).map{.init($0)},
            outputs:session.currentRoute.outputs.prefix(8).map{.init($0)},
            observations:routes.prefix(4).map{.init($0)},inputPriming:inputPriming.rawValue,
            inputPrimedAtStartup:inputPrimedAtStartup,inputTransitionCount:inputTransitionCount,
            inputTransitionMilliseconds:inputTransitionMilliseconds
        )
        onRuntimeTrace?("audio.input.failure."+stage)
    }
    func recordInputCleanupFailure(_ cause:Error){
        let failure=cause as NSError
        inputFailureDetails?.cleanupDomain=String(failure.domain.prefix(160));inputFailureDetails?.cleanupCode=failure.code
    }
    func noteMicrophoneInputAccess(on expectedEngine:AVAudioEngine){
        if engine === expectedEngine{inputNodeTouchedInCurrentGraph=true}
    }
    /// AVAudioEngine's SDK contract warns that once input has been enabled,
    /// running that engine can keep the microphone-use indicator active. After
    /// an explicit capture stop, retire its I/O graph for the output-only policy.
    /// DSP state is owned by KernelHandle, not by either AVAudioEngine instance.
    func restoreAfterMicrophone(expectedEngine:AVAudioEngine,category:AVAudioSession.Category,mode:AVAudioSession.Mode,options:AVAudioSession.CategoryOptions)throws {
        // Explicit cleanup and a queued deinit may both arrive. An old lease
        // cannot change the category or restart a successor's current graph.
        guard engine === expectedEngine else{return}
        let hasInput=expectedEngine.attachedNodes.contains{$0 is AVAudioInputNode}
        if inputPriming == .outputOnly,(inputNodeTouchedInCurrentGraph || hasInput) {
            if pendingInputRetirement == nil {
                pendingInputRetirement=PendingInputRetirement(engine:expectedEngine,category:category,mode:mode,options:options,began:mach_absolute_time())
                lastRetiredInputEngine=expectedEngine
                if let configurationObserver{NotificationCenter.default.removeObserver(configurationObserver)}
                configurationObserver=nil
                // Stop before restoring the playback category. The old graph
                // stays stopped even if constructing its replacement fails.
                expectedEngine.stop()
                onRuntimeTrace?("audio.input.retirement.begin")
            }
            try finishInputRetirement()
        }else{
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(category,mode:mode,options:options)
            if !expectedEngine.isRunning{try resumeOutputAfterInputChange()}
            if playing{takeOutput()}
        }
    }
    private func finishInputRetirement()throws {
        guard let pending=pendingInputRetirement else{return}
        guard engine === pending.engine,let handle else{throw LiveInputError.outputUnavailable}
        var stage="retire-input-stop"
        var replacement:AVAudioEngine?
        do {
            pending.engine.stop()
            guard !pending.engine.isRunning else{throw LiveInputError.outputUnavailable}
            let session=AVAudioSession.sharedInstance()
            stage="retire-input-category"
            try session.setCategory(pending.category,mode:pending.mode,options:pending.options)
            stage="retire-input-activate-output"
            try session.setActive(true)
            let next=AVAudioEngine();replacement=next
            // Do not touch next.inputNode, including from diagnostics. The new
            // source shares the existing kernel, MIDI hub and original DSP rate.
            guard let format=AVAudioFormat(standardFormatWithSampleRate:sampleRate,channels:2)else{throw unavailableOutput()}
            let node=AudioRender.makeSource(format:format,kernel:handle,hub:midiHub)
            stage="retire-input-connect-source"
            next.attach(node);next.connect(node,to:next.mainMixerNode,format:format)
            try startOutputGraph(next,stage:&stage)
            guard next.isRunning,!pending.engine.isRunning else{throw LiveInputError.outputUnavailable}
            // Publish only a running replacement. No kernel creation, stop,
            // seek, music resubmission, generation or routing changes occur.
            source=node;engine=next;replacement=nil;inputNodeTouchedInCurrentGraph=false
            observeConfiguration(of:next)
            inputRetirementCount+=1
            inputRetirementMilliseconds=milliseconds(since:pending.began)
            pendingInputRetirement=nil
            error=nil
            // 84: started while the microphone was on, the song could not take the output from another app then.
            if playing{takeOutput()}
            onRuntimeTrace?("audio.input.retirement.ready")
        }catch {
            replacement?.stop();pending.engine.stop()
            inputRetirementMilliseconds=milliseconds(since:pending.began)
            recordFailure(error,stage:stage)
            throw AudioStartFailure(underlying:error)
        }
    }
    private func milliseconds(since host:UInt64)->Double {
        var info=mach_timebase_info_data_t();mach_timebase_info(&info)
        return Double(mach_absolute_time()-host)*Double(info.numer)/Double(info.denom)/1_000_000
    }
    private func observeConfiguration(of observedEngine:AVAudioEngine){
        if let configurationObserver{NotificationCenter.default.removeObserver(configurationObserver)}
        let identity=ObjectIdentifier(observedEngine)
        configurationObserver=NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,object:observedEngine,queue:.main){ @Sendable [weak self] _ in
            Task{@MainActor in
                guard let self,let current=self.engine,ObjectIdentifier(current)==identity else{return}
                self.resumeConfiguredGraph()
            }
        }
    }
    /// Called after category/tap changes only if the OS stopped this graph.
    /// The source, kernel, musical clock and submitted generations are retained.
    func resumeOutputAfterInputChange()throws {
        if pendingInputRetirement != nil{try finishInputRetirement();return}
        guard let engine,handle != nil else{throw LiveInputError.outputUnavailable}
        guard !engine.isRunning else{return}
        var stage="resume-input-output"
        do{try startOutputGraph(engine,stage:&stage);error=nil}
        catch{recordFailure(error,stage:stage);throw AudioStartFailure(underlying:error)}
    }
    private func outputFormat(_ engine:AVAudioEngine)throws->AVAudioFormat {
        let format=engine.outputNode.inputFormat(forBus:0)
        observedOutputSampleRate=format.sampleRate.isFinite ? format.sampleRate:nil
        observedOutputChannels=Int(format.channelCount)
        guard format.sampleRate.isFinite,(8000...192000).contains(format.sampleRate),format.channelCount>0,format.channelCount<=32 else{throw unavailableOutput()}
        return format
    }
    private func startOutputGraph(_ engine:AVAudioEngine,stage:inout String)throws {
        stage="read-output-format"
        let output=try outputFormat(engine)
        // A route can change the negotiated output rate or mono/stereo layout. The mixer
        // converts the existing stereo source; never change the DSP clock rate.
        let mixer=engine.mainMixerNode
        let connected=engine.outputConnectionPoints(for:mixer,outputBus:0).contains{$0.node === engine.outputNode && $0.bus==0}
        let current=mixer.outputFormat(forBus:0)
        if !connected || current.sampleRate != output.sampleRate || current.channelCount != output.channelCount {
            stage="connect-engine-output"
            engine.connect(mixer,to:engine.outputNode,format:output)
        }
        stage="prepare-output"
        engine.prepare()
        stage="start-output"
        try engine.start()
    }
    private func preference(_ name:String,_ action:()throws->Void){
        do{try action()}catch{
            let failure=error as NSError
            preferenceWarnings.append(String((name+": "+failure.domain+"/"+String(failure.code)).prefix(160)))
            if preferenceWarnings.count>4{preferenceWarnings.removeFirst()}
        }
    }
    private func unavailableOutput()->NSError {
        NSError(domain:"LaGrilla.Audio",code:1,userInfo:[NSLocalizedDescriptionKey:"No audio output is available. Connect an audio device and retry."])
    }
    private func recordFailure(_ cause:Error,stage:String,qaInjected:Bool=false){
        let failure=cause as NSError,session=AVAudioSession.sharedInstance()
        let bits=UInt32(truncatingIfNeeded:failure.code)
        let bytes=[UInt8((bits>>24)&255),UInt8((bits>>16)&255),UInt8((bits>>8)&255),UInt8(bits&255)]
        let fourCC=bytes.allSatisfy{(32...126).contains($0)} ? String(bytes:bytes,encoding:.ascii):nil
        let sessionRate:Double?=session.sampleRate.isFinite ? session.sampleRate:nil
        let ports:[String]=session.currentRoute.outputs.prefix(8).map{String($0.portType.rawValue.prefix(80))}
        failureDetails=AudioFailureDetails(
            stage:stage,
            domain:String(failure.domain.prefix(160)),
            code:failure.code,
            fourCC:fourCC,
            detail:String(failure.localizedDescription.prefix(400)),
            category:session.category.rawValue,
            mode:session.mode.rawValue,
            sessionSampleRate:sessionRate,
            outputPortTypes:ports,
            observedOutputSampleRate:observedOutputSampleRate,
            observedOutputChannels:observedOutputChannels,
            inputPriming:inputPriming.rawValue,
            inputPrimed:inputPrimedAtStartup,
            preferenceWarnings:preferenceWarnings,
            qaInjected:qaInjected,inputRetirementCount:inputRetirementCount,
            inputRetirementMilliseconds:inputRetirementMilliseconds,inputRetirementPending:inputRetirementPending,
            currentGraphHasInputNode:currentGraphHasInputNode,activeAudioGraphCount:activeAudioGraphCount
        )
        error=AudioStartFailure(underlying:cause).localizedDescription
        onRuntimeTrace?("audio.failure."+stage)
    }
    private func resumeConfiguredGraph(){
        onRuntimeTrace?("audio.configuration.before")
        defer{onRuntimeTrace?("audio.configuration.after")}
        guard let engine,handle != nil,!engine.isRunning else{return}
        do{try resumeOutputAfterInputChange()}
        catch{/* The resume operation retained its real failure diagnostics. */}
    }
    /// U63 · Meters and the playhead are read 30 times a second, 15 in eco mode (Low Power Mode).
    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / EcoMode.meterRate(lowPower: Luz.ecoMode), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        if powerObserver == nil {
            powerObserver = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in if self?.timer != nil { self?.startPolling() } }
            }
        }
    }
    func poll() {
        guard let k = handle?.pointer else { return }
        readTransport(k); appliedRevision = sentRevisions[Int(lg_revision(k))] ?? -1; countRemaining = Int(lg_countremaining(k)); overflows = Int(lg_overflows(k))
        meters = (0...masterBus).map {lg_meter(k,Int32($0))}
        let hits = (0..<16).map { lg_pad_hits(k, Int32($0)) }
        if hits != padHits { padHits = hits }
        let now = ProcessInfo.processInfo.systemUptime
        var holds = peakHolds
        for bus in holds.indices {
            if meters[bus] >= holds[bus] { holds[bus] = meters[bus]; peakTimes[bus] = now }
            else if now - peakTimes[bus] > 1 { holds[bus] = max(meters[bus], holds[bus] * 0.92) }
        }
        if holds != peakHolds { peakHolds = holds }
        if let onRuntimeTrace {
            let state="\(engine?.isRunning == true)/\(playing)/\(lg_revision(k))/\(generation)"
            if state != lastRuntimeTracePoll{lastRuntimeTracePoll=state;onRuntimeTrace("audio.poll.transition")}
        }
        flushPreviews();onPoll?()
    }
    /// Read the audio clock at the touch, rather than using the last 30 Hz UI poll.
    func refreshClock(){guard let k=handle?.pointer else{return};readTransport(k);countRemaining=Int(lg_countremaining(k))}
    /// 84 · What the transport was asked for and the kernel has not taken yet: it does so at the start of its next block, and a poll that
    /// came before read the old place. A draft that was just moved then looked as if it had come to its end, and was stopped.
    private struct Asked{var playing:Bool?;var tick:Double?;var clock:UInt64}
    @ObservationIgnored private var asked:Asked?
    private func ask(_ k:OpaquePointer,playing:Bool?=nil,tick:Double?=nil){
        asked=Asked(playing:playing ?? asked?.playing,tick:tick ?? asked?.tick,clock:lg_clock(k))
    }
    private func readTransport(_ k:OpaquePointer){
        let frames=lg_clock(k);var place=lg_tick(k),sounds=lg_playing(k) != 0
        if let asked{
            let there=(asked.playing ?? sounds)==sounds && abs((asked.tick ?? place)-place)<Double(ppq)/2
            // Two of the largest blocks iOS asks for (4,096 frames) later it has been taken in any case.
            if there || frames>=asked.clock+8192{self.asked=nil}
            else{
                place=asked.tick ?? place
                // An engine that does not run takes nothing: then nothing plays, and Play says so.
                if engine?.isRunning==true{sounds=asked.playing ?? sounds}
            }
        }
        clock=frames;tick=place;playing=sounds
    }
    @discardableResult func submit(_ p: Project, loop: Bool, range: Range<Int>, auditionSamples: SampleLibrary? = nil) -> Bool {
        guard let k = handle?.pointer else { return false }
        // 58: the feel (PlaybackFeel) moves timing and velocity the same way the export does; a song
        // on the grid submits its compiled notes unchanged.
        let silenced=GuideVoiceLive.shared.silenced(p) // 60 · G: melody tracks the guide singer sings (live only; empty without it)
        let compiled=musicCompilationCache.performedNotes(p,loopStart:range.lowerBound).filter{silenced.isEmpty || !silenced.contains($0.track)},layout=trackLayout(p,library:auditionSamples ?? samples)
        // 59: the routed banks are part of what was submitted, so a studio bank that finishes loading
        // (or an instrument swapped on a track) reaches the kernel even when the notes are unchanged.
        let routes=(auditionSamples ?? samples).routesToken(for:p)
        if compiled==submittedNotes,p.bpm==submittedBPM,range==submittedRange,loop==submittedLoop,p.id==submittedProject,layout==submittedLayout,routes==submittedRoutes {
            sentRevisions[generation]=p.revision;routing[generation]=midiRouting(p)
            if Int(lg_revision(k))==generation{appliedRevision=p.revision};let mixed=mix(p,library:auditionSamples);submitAudio(p);return mixed
        }
        let next=generation+1
        let notes = compiled.map { LGNote(tick: Int32($0.tick), duration: Int32($0.duration), pitch: Int32($0.pitch), velocity: Int32($0.velocity), track: Int32($0.track), pad: Int32($0.pad),instrument:Int32($0.instrument)) }
        let mixes=trackMix(p,library:auditionSamples ?? samples)
        let tracks=layout.enumerated().map{i,t in LGProjectTrack(mix:mixes[i],presetVersion:t.preset,instrument:t.instrument,midiChannel:t.channel,identity:t.identity)}
        let fx=p.masterFX ?? MasterFX()
        let ok: Int32
        do {
            ok = try (auditionSamples ?? samples).withRoutes(for: p) { instruments, pads in
                notes.withUnsafeBufferPointer { n in tracks.withUnsafeBufferPointer { t in
                    lg_submit_project_eq(k,n.baseAddress,Int32(n.count),p.bpm,Int32(range.lowerBound),Int32(range.upperBound),loop ? 1:0,Int32(next),layoutToken(layout),t.baseAddress,Int32(t.count),Float(p.master),Float(fx.filter),Float(fx.delayWet),instruments,pads,p.equalizerBands())
                }}
            }
        } catch { self.error = error.localizedDescription; return false }
        guard ok != 0 else{error="Audio update could not be queued. Stop and retry.";return false}
        p.applyDynamics(to: k); p.applyFeel(to: k, seedOrigin: 0); p.applyAutomation(to: k, trims: p.voiceTrims(auditionSamples ?? samples)); p.applySynths(to: k)
        // 61 · A, M: the hosted slots and mastering 2.0 (nothing for a song without plug-in instruments or mastering).
        p.applyHosted(to: k); p.applyMastering(to: k, revision: next)
        // 59: the same expression and note bends the export sends (count 0 for a classic song).
        p.applyExpression(to: k); p.applyNoteCurves(to: k, notes: compiled, revision: next)
        // 60: the audio tracks' live tune and its chord masks, staged with this revision (group V).
        p.applyAudioTune(to: k, revision: next)
        lg_tail_on_end(k, !loop && p.hasComposedEnding == true ? 1 : 0)
        generation=next;sentRevisions[next]=p.revision;routing[next]=midiRouting(p)
        pruneRouting(k)
        submittedNotes=compiled;submittedBPM=p.bpm;submittedRange=range;submittedLoop=loop;submittedProject=p.id;submittedLayout=layout;submittedRoutes=routes
        submitAudio(p)
        return true
    }
    private func pruneRouting(_ k:OpaquePointer){
        // Reading just the applied revision and keeping recent submissions can
        // lose a generation adopted between that read and pruning. The kernel
        // exposes all three slot IDs on this same serialized publication thread.
        var slots=[Int32](repeating:-1,count:3)
        let count=slots.withUnsafeMutableBufferPointer{lg_snapshot_generations(k,$0.baseAddress,Int32($0.count))}
        let retained=Set(slots.prefix(Int(count)).map(Int.init)).union([generation])
        sentRevisions=sentRevisions.filter{retained.contains($0.key)}
        routing=routing.filter{retained.contains($0.key)}
    }
    /// 63: `library` is what this submit routes (an audition's own banks), so a previewed catalog instrument is laid out as studio.
    private func trackLayout(_ p:Project,library:SampleLibrary)->[AudioTrackLayout]{
        var melody:Int32=2
        return p.tracks.map{track in
            let channel:Int32
            switch track.role{case .harmony:channel=0;case .drums:channel=9;case .bass:channel=1;case .melody:channel=melody;melody+=1}
            return AudioTrackLayout(identity:MIDIController.trackIdentity(track.id),instrument:Int32(track.role.instrument),preset:Int32(track.presetVersion),channel:channel,sample:track.instrumentSample,pads:track.padSamples,studio:library.playsStudioSound(track) ? track.studioSound:nil)
        }
    }
    private func layoutToken(_ layout:[AudioTrackLayout])->UInt64 {
        var value:UInt64=14_695_981_039_346_656_037
        for track in layout{value=(value ^ track.identity) &* 1_099_511_628_211;value=(value ^ UInt64(track.instrument)) &* 1_099_511_628_211}
        return value==0 ? 1:value
    }
    private func midiRouting(_ p:Project)->AudioMIDIRouting {
        AudioMIDIRouting(midi:p.midi ?? MIDISettings(),tracks:p.tracks.map{var track=$0;track.clips=[];return track})
    }
    /// 65: a level-matched track plays its voice's trim above its fader (`Project.voiceTrims`; 0 elsewhere).
    private func trackMix(_ p:Project,library:SampleLibrary)->[LGTrackMix]{
        let solo=p.tracks.contains(where:\.solo)
        let gains=p.playingGains(trims:p.voiceTrims(library))
        return p.tracks.enumerated().map{index,track in LGTrackMix(gainDB:Float(gains[index]),pan:Float(track.pan),audible:!track.mute && (!solo || track.solo) ? 1:0)}
    }
    /// `library`: the banks the last submit routed (an audition's own); nil is the live library.
    @discardableResult func mix(_ p: Project, library: SampleLibrary? = nil)->Bool {
        guard let k=handle?.pointer,generation>0,p.id==submittedProject,trackLayout(p,library:library ?? samples)==submittedLayout else{return false}
        let tracks=trackMix(p,library:library ?? samples)
        let fx=p.masterFX ?? MasterFX()
        let accepted=tracks.withUnsafeBufferPointer{lg_mix_revision_eq(k,$0.baseAddress,Int32($0.count),Float(p.master),Float(fx.filter),Float(fx.delayWet),Int32(generation),p.equalizerBands())} != 0
        if accepted{p.applyDynamics(to: k); p.applyFeel(to: k, seedOrigin: 0); p.applyAutomation(to: k, trims: p.voiceTrims(library ?? samples)); p.applySynths(to: k); p.applyExpression(to: k); p.applyHosted(to: k); p.applyMastering(to: k, revision: generation)}
        if !accepted{error="Audio update could not be queued. Stop and retry."};return accepted
    }
    /// 84 · Until the song, Listen or a performance starts, the sound of another app goes on (`prepare`).
    @ObservationIgnored private var playsBesideOthers = false
    func takeOutput() {
        guard playsBesideOthers else { return }
        let session = AVAudioSession.sharedInstance()
        // While the microphone is on, its own category has already taken the output; the playback one comes back after it.
        guard session.category == .playback else { return }
        playsBesideOthers = false
        guard session.categoryOptions.contains(.mixWithOthers) else { return }
        preference("take-output") { try session.setCategory(.playback, mode: .default, options: []); try session.setActive(true) }
    }
    func play(countInBPM: Double? = nil) {
        guard let k = handle?.pointer else { return }
        takeOutput()
        if let bpm = countInBPM {lg_countin(k,Int32((sampleRate*240/bpm).rounded()))}
        lg_play(k,1); playing = true; ask(k,playing:true)
    }
    @discardableResult func audition(_ p: Project, range: Range<Int>, tick: Int? = nil, loop: Bool = true,
                                     samples: SampleLibrary? = nil, restart: Bool = false) -> Bool {
        refreshClock()
        let continuing = playing
        guard submit(p, loop: loop, range: range, auditionSamples: samples) else { return false }
        if restart || !continuing { restartAt(tick ?? range.lowerBound) }
        return true
    }
    func restartAt(_ tick: Int) {
        takeOutput()
        seek(tick)
        if let k = handle?.pointer { lg_restart(k); playing = true; ask(k,playing:true) }
    }
    func stop() {if let k = handle?.pointer {lg_play(k,0);ask(k,playing:false)}; playing = false}
    func seek(_ tick: Int) {if let k = handle?.pointer {lg_seek(k,Int32(tick));ask(k,tick:Double(tick))}; self.tick = Double(tick)}
    /// `touchTime` is the touch's `systemUptime` timestamp: with `LatencyLab.stampTouches` (the latency
    /// lab's touch test, group L) the kernel stamps when the hit sounds; scheduling is the same.
    @discardableResult func pad(_ pad: Int, velocity: Int = 100, touchTime: TimeInterval? = nil)->Bool {
        guard (0..<16).contains(pad),let k=handle?.pointer else{return false}
        let accepted:Bool
        if let touchTime,touchTime.isFinite,touchTime>0,LatencyLab.stampTouches {
            accepted=lg_pad_at(k,Int32(pad),Int32(velocity),Self.hostTime(uptime:touchTime)) != 0
        } else {
            accepted=lg_pad(k,Int32(pad),Int32(velocity)) != 0
        }
        if !accepted{error=NSLocalizedString("A pad hit could not be queued. Try again.",comment:"Live drum input")}
        return accepted
    }
    /// 60: a `systemUptime` time (a touch's timestamp) in host-time ticks, the render callback's clock.
    nonisolated static func hostTime(uptime:TimeInterval)->UInt64 {
        var info=mach_timebase_info_data_t();mach_timebase_info(&info)
        return UInt64(max(0,uptime)*1_000_000_000*Double(info.denom)/Double(info.numer))
    }
    func preview(_ chord: Chord) {if let k = handle?.pointer {for n in chord.notes {lg_preview(k,Int32(n))}}}
    func previewNote(_ pitch:Int,track:Int){
        guard (0...127).contains(pitch),let desired=routing[generation],desired.tracks.indices.contains(track)else{return}
        let id=desired.tracks[track].id
        if !previewNote(pitch,id:id){pendingPreviews.append((id,pitch));if pendingPreviews.count>32{pendingPreviews.removeFirst()}}
    }
    private func previewNote(_ pitch:Int,id:UUID)->Bool {
        guard let k=handle?.pointer,let active=activeMIDIRouting,active.tracks.contains(where:{$0.id==id})else{return false}
        // A layout can change after the main-thread lookup but before the
        // callback drains its input queue. Resolve the UUID key in that callback.
        return lg_note_preview_track(k,Int32(pitch),MIDIController.trackIdentity(id)) != 0
    }
    private func flushPreviews(){
        let waiting=pendingPreviews;pendingPreviews=[]
        for (id,pitch) in waiting where routing[generation]?.tracks.contains(where:{$0.id==id})==true {
            if !previewNote(pitch,id:id){pendingPreviews.append((id,pitch))}
        }
    }
    func stopRenderAndFinalizePerformance(){engine?.stop();if let k=handle?.pointer{lg_perform_finalize_paused(k)};asked=nil;playing=false}
    func withKernel<T>(_ action:(OpaquePointer)->T)->T?{guard let pointer=handle?.pointer else{return nil};return action(pointer)}
    /// 61 · U: the live kernel for hosted plug-in slots (PluginInstrumentHost keeps it alive until its slots are released).
    var hostedKernel:KernelHandle?{handle}
    /// 61 · J: the render front (`GrillaFront.h`) for the room's scheduled start and stop and "sound on host only".
    func withRenderFront<T>(_ action:(OpaquePointer)->T)->T?{guard let front=handle?.front else{return nil};return action(front)}
    func beginPerformance(_ p:Project,section:MusicDomain.Section,token:Int,recording:Bool,replay:[LGPerformanceEvent]?=nil,duration:UInt64=0)throws->Int {
        guard let k=handle?.pointer else{throw MusicError.invalidProject};performanceEpoch+=1;takeOutput()
        submittedNotes=nil;submit(p,loop:true,range:section.start..<section.start+section.length);metronome(false);seek(section.start)
        if let replay{let ok=replay.withUnsafeBufferPointer{lg_perform_replay_submit(k,$0.baseAddress,Int32($0.count),duration,Int32(performanceEpoch))};guard ok != 0 else{throw MusicError.invalidProject}}
        let limit=UInt64((Double(songTickLimit)/Double(ppq)*60/p.bpm*sampleRate).rounded())
        // 84: a refused start says so at once (it was silent, and the player gave up two seconds later).
        guard lg_perform_begin(k,Int32(token),Int32(performanceEpoch),recording ? 1:0,recording ? limit:0) != 0 else{throw PerformanceRefused()}
        playing=true;return performanceEpoch
    }
    func drainPerformance()->[LGPerformanceEvent]{guard let k=handle?.pointer else{return []};var result:[LGPerformanceEvent]=[];while true{let count=performanceBuffer.withUnsafeMutableBufferPointer{lg_perform_pop(k,$0.baseAddress,Int32($0.count))};if count==0{break};result.append(contentsOf:performanceBuffer.prefix(Int(count)))};return result}
    func effects(_ fx:MasterFX){if let k=handle?.pointer{lg_effects(k,Float(fx.filter),Float(fx.delayWet))}}
    func panic(){if let k=handle?.pointer{lg_panic(k);ask(k,playing:false)};playing=false}
    /// I10: level, accent, sound and count-in-only, kept in UserDefaults.
    var metronomeSettings = AudioController.storedMetronome {
        didSet {
            if let data = try? JSONEncoder().encode(metronomeSettings) { UserDefaults.standard.set(data, forKey: "metronome.settings") }
            if let k = handle?.pointer { metronomeSettings.apply(to: k); lg_metronome(k, metronomeOn && !metronomeSettings.countInOnly ? 1 : 0) }
        }
    }
    private static var storedMetronome: MetronomeSettings {
        guard let data = UserDefaults.standard.data(forKey: "metronome.settings"), let value = try? JSONDecoder().decode(MetronomeSettings.self, from: data) else { return MetronomeSettings() }
        return MetronomeSettings(gainDB: value.gainDB, accent: value.accent, sound: value.sound, countInOnly: value.countInOnly)
    }
    private var metronomeOn = false
    /// I15: live arpeggio of the held pitches on the track with `identity`; empty stops.
    @discardableResult func arp(identity: UInt64, pitches: [Int], step: Int, mode: Int, octaves: Int, velocity: Int = 100) -> Bool {
        guard let k = handle?.pointer else { return false }
        let values = pitches.prefix(16).map { Int32($0) }
        return values.withUnsafeBufferPointer { lg_arp(k, identity, $0.baseAddress, Int32($0.count), Int32(step), Int32(mode), Int32(octaves), Int32(velocity)) } != 0
    }
    /// 55: share of each live arpeggio step that sounds (0.1…1).
    @discardableResult func arpGate(_ gate: Double) -> Bool {
        guard let k = handle?.pointer, gate.isFinite else { return false }
        return lg_arp_gate(k, Float(min(1, max(0.1, gate)))) != 0
    }
    /// I29: the custom pattern played by arpeggio mode 4 (empty clears it).
    @discardableResult func arpPattern(_ codes: [Int]) -> Bool {
        guard let k = handle?.pointer else { return false }
        let values = codes.prefix(16).map { Int32($0) }
        return values.withUnsafeBufferPointer { lg_arp_pattern(k, $0.baseAddress, Int32($0.count)) } != 0
    }
    /// I16: pitch bend (semitones) and modulation (0...1) for the track with `identity`.
    func pitchBend(identity: UInt64, semitones: Float, modulation: Float) { if let k = handle?.pointer { lg_pitch_bend(k, identity, semitones, modulation) } }
    /// I54: MPE — channels 2…16 bend their own note by up to ±48 semitones; pressure per note.
    func setMPE(_ on: Bool) { if let k = handle?.pointer { lg_mpe(k, on ? 1 : 0) } }
    /// I37: a lane being re-recorded stops reading so the hand on the control is heard.
    func suspendAutomation(track index: Int, parameter: AutomationLane.Parameter) {
        guard let k = handle?.pointer, (0..<masterBus).contains(index) else { return }
        _ = lg_track_automation(k, Int32(index), parameter == .level ? 0 : 1, nil, 0)
    }
    /// I55: hear a synth patch while its knobs move, before the edit is committed.
    func previewSynth(track index: Int, _ patch: SynthPatch?) {
        guard let k = handle?.pointer, (0..<masterBus).contains(index) else { return }
        if let patch { var value = LGSynthPatch(wave: Int32(patch.wave.rawValue), cutoff: Float(patch.cutoff), resonance: Float(patch.resonance), attack: Float(patch.attack), decay: Float(patch.decay), sustain: Float(patch.sustain), release: Float(patch.release)); _ = lg_synth(k, Int32(index), &value) }
        else { _ = lg_synth(k, Int32(index), nil) }
    }
    /// I82: MIDI clock and transport messages on the selected output.
    func midiClock(_ on: Bool) { if let k = handle?.pointer { lg_midi_clock_out(k, on ? 1 : 0) } }
    /// I63: the latest mono master samples for the spectrum view.
    func scope(_ count: Int) -> [Float] {
        guard let k = handle?.pointer else { return [] }
        var samples = [Float](repeating: 0, count: max(0, min(4096, count)))
        let n = samples.withUnsafeMutableBufferPointer { lg_scope_read(k, $0.baseAddress, Int32($0.count)) }
        return Array(samples.prefix(Int(n)))
    }
    /// I3: start (pad) or stop (nil) the kernel's note repeat.
    @discardableResult func padRepeat(_ pad: Int?, step: Int = 240, velocity: Int = 100) -> Bool {
        guard let k = handle?.pointer else { return false }
        return lg_pad_repeat(k, Int32(pad ?? -1), Int32(step), Int32(velocity)) != 0
    }
    func metronome(_ on: Bool) {metronomeOn=on;if let k = handle?.pointer {metronomeSettings.apply(to: k);lg_metronome(k,on && !metronomeSettings.countInOnly ? 1 : 0)}}
    func invalidateMusicSnapshot(){submittedNotes=nil}
    func reset() {
        musicCompilationCache.reset()
        submittedNotes=nil;submittedLayout=[];routing=[:];sentRevisions=[:];pendingPreviews=[];generation=0
        stop();timer?.invalidate()
        if let configurationObserver{NotificationCenter.default.removeObserver(configurationObserver)};configurationObserver=nil
        engine?.stop();engine=nil;source=nil;handle=nil;asked=nil
        inputConfigured=false;inputTransitionCount=0;inputTransitionMilliseconds=0
        pendingInputRetirement=nil;lastRetiredInputEngine=nil;inputRetirementCount=0;inputRetirementMilliseconds=0;inputNodeTouchedInCurrentGraph=false
    }
}
