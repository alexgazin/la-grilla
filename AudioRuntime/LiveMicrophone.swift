import AVFoundation
import AudioToolbox
import AudioDSP
import Darwin
import Foundation

enum LiveInputError:Error,LocalizedError {
    case unavailable,notReady,unsupportedFormat,overflow,invalidSamples,outputUnavailable
    var errorDescription:String? {
        let key=switch self {
        case .unavailable:"No microphone is available. Check the audio route and retry."
        case .notReady:"The microphone could not start. Retry recording or check the audio route."
        case .unsupportedFormat:"This microphone format is unavailable. Try another input."
        case .overflow:"Recording stopped because the input could not be saved fast enough. Your previous draft is preserved."
        case .invalidSamples:"The microphone returned invalid audio. Check the input and retry."
        case .outputUnavailable:"The audio route changed. Check the output before recording again."
        }
        return NSLocalizedString(key,comment:"")
    }
}

/// Captured while playAndRecord is active, before cleanup restores playback.
/// Values describe the real route; a zero node format alone is not proof that
/// the host has no microphone. No port UIDs or recorded samples enter this log.
struct LiveInputRouteSnapshot:Codable,Sendable {
    struct EnableIO:Codable,Sendable {
        let scope:UInt32
        let bus:UInt32
        let status:OSStatus?
        let byteCount:UInt32?
        let value:UInt32?
        @MainActor init(unit:AudioUnit?,scope:AudioUnitScope,bus:AudioUnitElement){
            self.scope=scope;self.bus=bus
            guard let unit else{status=nil;byteCount=nil;value=nil;return}
            var raw:UInt32=0,bytes=UInt32(MemoryLayout<UInt32>.size)
            let result=AudioUnitGetProperty(unit,kAudioOutputUnitProperty_EnableIO,scope,bus,&raw,&bytes)
            status=result;byteCount=bytes
            value=result==noErr && bytes==UInt32(MemoryLayout<UInt32>.size) ? raw:nil
        }
        private enum CodingKeys:String,CodingKey{case scope,bus,status,byteCount,value}
        func encode(to encoder:Encoder)throws {
            var fields=encoder.container(keyedBy:CodingKeys.self)
            try fields.encode(scope,forKey:.scope);try fields.encode(bus,forKey:.bus)
            // Failed/unsupported reads and missing units remain explicit nulls;
            // an initialized scratch value must never look like disabled I/O.
            try fields.encode(status,forKey:.status);try fields.encode(byteCount,forKey:.byteCount);try fields.encode(value,forKey:.value)
        }
    }
    struct IOUnit:Codable,Sendable {
        let hostTime:UInt64
        let unitAvailable:Bool
        let inputEnabled:EnableIO
        let outputEnabled:EnableIO
        @MainActor init(_ node:AVAudioIONode){
            hostTime=mach_absolute_time()
            let unit=node.audioUnit;unitAvailable=unit != nil
            // Public read-only queries. AVAudioEngine retains ownership of all
            // initialization, enablement, formats and connections.
            inputEnabled=EnableIO(unit:unit,scope:kAudioUnitScope_Input,bus:1)
            outputEnabled=EnableIO(unit:unit,scope:kAudioUnitScope_Output,bus:0)
        }
    }
    struct Port:Codable,Sendable {
        let type:String
        let name:String
        let channels:Int
        init(_ port:AVAudioSessionPortDescription){type=port.portType.rawValue;name=port.portName;channels=port.channels?.count ?? 0}
    }
    struct Format:Codable,Sendable {
        let sampleRate:Double?
        let channels:Int
        let commonFormat:Int
        let interleaved:Bool
        init(_ format:AVAudioFormat){sampleRate=format.sampleRate.isFinite ? format.sampleRate:nil;channels=Int(format.channelCount);commonFormat=Int(format.commonFormat.rawValue);interleaved=format.isInterleaved}
    }
    let stage:String
    let category:String
    let mode:String
    let sessionSampleRate:Double
    let isInputAvailable:Bool
    let inputs:[Port]
    let availableInputs:[Port]
    let outputs:[Port]
    let inputFormat:Format
    let outputFormat:Format
    let engineRunning:Bool
    let outputUnitBeforeInputNode:IOUnit?
    let inputUnit:IOUnit
    let outputUnit:IOUnit
    var hardwareAbsent:Bool{!isInputAvailable && inputs.isEmpty && availableInputs.isEmpty}
    @MainActor static func capture(_ engine:AVAudioEngine,stage:String,outputUnitBeforeInputNode:IOUnit?=nil)->LiveInputRouteSnapshot {
        let session=AVAudioSession.sharedInstance(),input=engine.inputNode
        return LiveInputRouteSnapshot(stage:stage,category:session.category.rawValue,mode:session.mode.rawValue,sessionSampleRate:session.sampleRate,isInputAvailable:session.isInputAvailable,inputs:session.currentRoute.inputs.map{Port($0)},availableInputs:(session.availableInputs ?? []).map{Port($0)},outputs:session.currentRoute.outputs.map{Port($0)},inputFormat:Format(input.inputFormat(forBus:0)),outputFormat:Format(input.outputFormat(forBus:0)),engineRunning:engine.isRunning,outputUnitBeforeInputNode:outputUnitBeforeInputNode,inputUnit:IOUnit(input),outputUnit:IOUnit(engine.outputNode))
    }
}
struct LiveInputSetupFailure:Error,LocalizedError,Sendable {
    let message:String
    let routes:[LiveInputRouteSnapshot]
    private let cleanupFailed:Bool
    var errorDescription:String?{message}
    var hardwareAbsent:Bool{!cleanupFailed && routes.count==1 && (routes.first.map{$0.stage=="activated-playAndRecord" && $0.hardwareAbsent && $0.category==AVAudioSession.Category.playAndRecord.rawValue} ?? false)}
    init(_ error:Error,routes:[LiveInputRouteSnapshot],cleanupFailure:Error?=nil){
        message=cleanupFailure.map{LiveInputCleanupFailure(primary:error,cleanup:$0).localizedDescription} ?? error.localizedDescription
        self.routes=routes;cleanupFailed=cleanupFailure != nil
    }
}

/// Keep the original operation/drain error first without concealing a failed
/// category/output rollback. Both error messages are retained.
private struct LiveInputCleanupFailure:Error,LocalizedError {
    let primary:Error
    let cleanup:Error
    var errorDescription:String?{primary.localizedDescription+"\n"+cleanup.localizedDescription}
}

private struct InputSessionLease {
    let id:UUID
    let category:AVAudioSession.Category
    let mode:AVAudioSession.Mode
    let options:AVAudioSession.CategoryOptions
}
/// AVAudioSession category ownership is global, even across engine instances.
/// Retain only a token/baseline, never resources or an engine. A failed closed
/// lease passes its original baseline to its successor; stale deinit work must
/// not restore over that successor's active recording category.
@MainActor private enum InputSessionOwnership {
    private static var current:(lease:InputSessionLease,closed:Bool)?
    static func acquire(_ session:AVAudioSession)throws->InputSessionLease {
        guard current?.closed != false else{throw LiveInputError.outputUnavailable}
        let previous=current?.lease
        let lease=InputSessionLease(id:UUID(),category:previous?.category ?? session.category,mode:previous?.mode ?? session.mode,options:previous?.options ?? session.categoryOptions)
        current=(lease,false);return lease
    }
    static func owns(_ id:UUID)->Bool{current?.lease.id==id}
    static func close(_ id:UUID){if owns(id){current?.closed=true}}
    static func restored(_ id:UUID){if owns(id){current=nil}}
}

struct LiveInputReceiver:Sendable {
    let receive:@Sendable(AVAudioPCMBuffer)throws->Void
    let finish:@Sendable()throws->Void
    /// 84 · A take: when the input ends by itself, the sound before that is delivered and `finish` closes the file over it.
    var keepsCut=false
}

/// 60: the record ring, 1 or 2 channels (2 keeps both, interleaved) and up to 600.25 s
/// (`lg_input_create2`, group K). Until the kernel offers stereo or long rings it falls back to
/// mono and then to the 54 limit of 120.25 s, so recording keeps working; `channels` and `limit`
/// say what was granted. The input callback is the `AVAudioSinkNode` of `MonitorInput`.
/// 84: the ring holds 20 s (3.8 MB at 48 kHz mono; 5.5 s at 192 kHz, the kernel's largest ring). It held 2 s, and a phone that
/// did not give the worker or the disk those two seconds ended the take.
final class InputRingHandle:@unchecked Sendable {
    let pointer:OpaquePointer
    let channels:Int
    let limit:Double
    init(rate:Double,limit wanted:Double,channels requested:Int=1)throws {
        var info=mach_timebase_info_data_t();mach_timebase_info(&info)
        let ticks=1_000_000_000*Double(info.denom)/Double(info.numer)
        var attempts:[(channels:Int,seconds:Double)]=[(requested,wanted)]
        if requested==2{attempts.append((1,wanted))}
        if wanted>120.25{attempts.append((requested,120.25));if requested==2{attempts.append((1,120.25))}}
        let capacity=UInt32(min(1_048_576,ceil(rate*20)))
        for attempt in attempts {
            if let made=lg_input_create2(rate,UInt32(attempt.channels),capacity,UInt64.max,ticks,UInt64(ceil(rate*attempt.seconds))) {
                pointer=made;channels=attempt.channels;limit=attempt.seconds;return
            }
        }
        throw LiveInputError.unsupportedFormat
    }
    deinit{lg_input_destroy(pointer)}
}

private enum InputNotifications {
    nonisolated static func forward(_ update:@escaping @MainActor @Sendable(String)->Void)->@Sendable(String)->Void {
        {message in Task{@MainActor in update(message)}}
    }
}

/// The only consumer of the SPSC ring. Conversion, speech append and file writes
/// run on this serial worker; a slow consumer produces an explicit bounded error.
private final class InputDrain:@unchecked Sendable {
    let ring:InputRingHandle
    private let queue=DispatchQueue(label:"com.alexgazin.LaGrilla.microphone",qos:.userInitiated)
    private let format:AVAudioFormat
    private let receiver:LiveInputReceiver
    private let onFailure:@Sendable(String)->Void
    /// 60: 4,096 frames of the ring's channels (interleaved when stereo).
    private let scratch:UnsafeMutablePointer<Float>
    private var timer:DispatchSourceTimer?
    private var stopped=false
    private var failed:Error?
    private var closedFile=false
    /// 84: the receiver has all the sound there is and has closed its file.
    var delivered:Bool{queue.sync{closedFile}}
    /// 84: why the input ended by itself, or nil.
    var cutShort:String?{queue.sync{failed?.localizedDescription}}
    init(ring:InputRingHandle,format:AVAudioFormat,receiver:LiveInputReceiver,onFailure:@escaping @Sendable(String)->Void){
        self.ring=ring;self.format=format;self.receiver=receiver;self.onFailure=onFailure
        scratch=UnsafeMutablePointer<Float>.allocate(capacity:4096*max(1,ring.channels))
    }
    deinit{scratch.deallocate()}
    func start(){
        let timer=DispatchSource.makeTimerSource(queue:queue)
        timer.schedule(deadline:.now(),repeating:.milliseconds(10),leeway:.milliseconds(2))
        timer.setEventHandler{[weak self] in self?.drainAndReport()}
        queue.sync{self.timer=timer;timer.resume()}
    }
    private func drain()throws {
        let state=lg_input_state(ring.pointer)
        let channels=ring.channels
        while true {
            // 60: a stereo ring pops interleaved frames (capacity and count in frames).
            let count=lg_input_pop(ring.pointer,scratch,4096)
            if count==0{break}
            guard let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:count),let destination=buffer.floatChannelData,Int(format.channelCount)==channels else{throw LiveInputError.unsupportedFormat}
            buffer.frameLength=count
            if channels==1{destination[0].update(from:scratch,count:Int(count))}
            else{for frame in 0..<Int(count){for channel in 0..<channels{destination[channel][frame]=scratch[frame*channels+channel]}}}
            try receiver.receive(buffer)
        }
        // 84: either of the two closes the ring; what it holds is whole up to there and has just been delivered. It was thrown away.
        if state.overflow != 0{throw LiveInputError.overflow}
        if state.invalidInput != 0{throw LiveInputError.invalidSamples}
    }
    private func drainAndReport(){
        guard !stopped,failed==nil else{return}
        do{try drain()}catch{failed=error;lg_input_close(ring.pointer);timer?.cancel();keepCut();onFailure(error.localizedDescription)}
    }
    /// 84: a take that ended by itself keeps what came before.
    private func keepCut(){
        guard receiver.keepsCut,!closedFile else{return}
        do{try receiver.finish();closedFile=true}catch{}
    }
    func finish()throws {
        try queue.sync {
            timer?.cancel();timer=nil
            guard !stopped else{if let failed{throw failed};return}
            stopped=true
            defer{lg_input_close(ring.pointer)}
            if let failed{throw failed}
            do{try drain();try receiver.finish();closedFile=true}catch{failed=error;keepCut();throw error}
        }
    }
}

/// Wall-clock observations of the synchronous cleanup path. These are measured
/// on demand for QA, not latency guarantees or realtime callback work.
struct LiveInputStopMetrics:Codable,Sendable {
    var tapRemovalMilliseconds:Double?
    var workerDrainMilliseconds:Double?
    var outputRestorationMilliseconds:Double?
    var elapsedMilliseconds=0.0
}

/// Resource lifetime outlives any in-flight input callback. Explicit stop removes
/// the sink node before joining the consumer; deinit schedules the same cleanup on main.
private final class InputResources:@unchecked Sendable {
    let engine:AVAudioEngine
    let ring:InputRingHandle
    let worker:InputDrain
    let owner:UUID
    private let restoreOutput:@MainActor ()throws->Void
    /// 60: the sink node that feeds the ring (it replaced the 1,024-frame tap).
    var sink:AVAudioSinkNode?
    private var closed=false
    private(set) var restorationComplete=false
    private(set) var stopMetrics:LiveInputStopMetrics?
    private var drainFailure:Error?
    init(engine:AVAudioEngine,ring:InputRingHandle,worker:InputDrain,lease:InputSessionLease,restoreOutput:@escaping @MainActor ()throws->Void){self.engine=engine;self.ring=ring;self.worker=worker;owner=lease.id;self.restoreOutput=restoreOutput}
    @MainActor func stop()throws {
        let started=DispatchTime.now().uptimeNanoseconds
        var metrics=LiveInputStopMetrics()
        func elapsed(_ start:UInt64)->Double{Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000}
        defer{metrics.elapsedMilliseconds=elapsed(started);stopMetrics=metrics}
        if !closed {
            closed=true
            InputSessionOwnership.close(owner)
            if let sink{let start=DispatchTime.now().uptimeNanoseconds;MonitorInput.detach(sink,from:engine);self.sink=nil;metrics.tapRemovalMilliseconds=elapsed(start)}
            lg_input_close(ring.pointer)
            let drainStarted=DispatchTime.now().uptimeNanoseconds
            do{try worker.finish()}catch{drainFailure=error}
            metrics.workerDrainMilliseconds=elapsed(drainStarted)
        }
        var restorationFailure:Error?
        if !restorationComplete,InputSessionOwnership.owns(owner) {do {
            let restoreStarted=DispatchTime.now().uptimeNanoseconds
            defer{metrics.outputRestorationMilliseconds=elapsed(restoreStarted)}
            // The current lease alone restores the session. For output-only
            // policy its input-enabled I/O graph is stopped and retired BEFORE
            // restoring playback; the shared DSP transport itself is retained.
            try restoreOutput()
            restorationComplete=true
            InputSessionOwnership.restored(owner)
        }catch{restorationFailure=error}}
        // Only the current owner may retry from explicit stop/deinit. Once a
        // newer lease owns the category, old cleanup cannot change it. Tap and
        // worker close once; saved drain error stays primary beside any current
        // restoration error.
        if let drainFailure {
            if let restorationFailure{throw LiveInputCleanupFailure(primary:drainFailure,cleanup:restorationFailure)}
            throw drainFailure
        }
        if let restorationFailure{throw restorationFailure}
    }
}

@MainActor final class LiveMicrophone {
    private let resources:InputResources
    let sampleRate:Double
    let startHostTime:UInt64
    let duration:Double
    let routeDiagnostics:[LiveInputRouteSnapshot]
    private let ticksPerSecond:Double
    var elapsed:Double{Double(lg_input_state(resources.ring.pointer).frames)/sampleRate}
    var level:Double{Double(lg_input_state(resources.ring.pointer).peak)}
    var complete:Bool{lg_input_state(resources.ring.pointer).finished != 0}
    var secondsUntilStart:Double{max(0,(Double(startHostTime)-Double(mach_absolute_time()))/ticksPerSecond)}
    var secondsSinceStart:Double{max(0,(Double(mach_absolute_time())-Double(startHostTime))/ticksPerSecond)}
    var recordedAt:Date? {
        let host=lg_input_state(resources.ring.pointer).firstHostTime
        return host==0 ? nil:Date(timeIntervalSinceNow:(Double(host)-Double(mach_absolute_time()))/ticksPerSecond)
    }
    /// 60: the channels the take records (2 only when asked and the route gives two).
    let channels:Int
    /// 60: the longest take the ring was granted (600.25 s once the kernel allows it).
    let maximumSeconds:Double
    /// `channels` (60): 2 asks for stereo, granted only when the input has two channels. `monitor`
    /// (60): the live kernel whose monitor ring hears the input (wired headphones only), or nil.
    /// `listenOnly` (60 · Voice 2.0): push-to-talk and hands-free only listen, so the session allows
    /// Bluetooth A2DP output and no HFP: Bluetooth headphones keep their quality and the built-in mic
    /// listens (architect A11.4). `shareWithListeners`: the input also feeds hands-free (`InputFanOut`).
    init(
        audio: AudioController,
        delay: Double,
        duration: Double,
        maximum: Double = 30,
        channels requestedChannels: Int = 1,
        monitor: KernelHandle? = nil,
        listenOnly: Bool = false,
        shareWithListeners: Bool = false,
        schedule: (@MainActor (Double) -> Double?)? = nil,
        scheduleDuration: (@MainActor () -> Double?)? = nil,
        receiver: (AVAudioFormat) throws -> LiveInputReceiver,
        onFailure: @escaping @MainActor @Sendable (String) -> Void
    ) throws {
        guard delay.isFinite,(0...30).contains(delay),duration.isFinite,duration>0,maximum.isFinite,(1...600.25).contains(maximum) else{throw LiveInputError.invalidSamples}
        // 54: audio-track takes may run to two minutes; 59: so do voice takes
        // (`VoiceTake.maximumSeconds`); 60: build-60 takes to ten minutes. Others keep 30 s.
        let limit=maximum
        guard let engine=audio.captureEngine,engine.isRunning else{throw LiveInputError.outputUnavailable}
        let session=AVAudioSession.sharedInstance()
        let lease=try InputSessionOwnership.acquire(session)
        let category=lease.category,mode=lease.mode,options=lease.options
        var pending:InputResources?
        var transitionStart:UInt64?
        var stage="begin-input-transition"
        var observedRoutes:[LiveInputRouteSnapshot]=[]
        var info=mach_timebase_info_data_t();mach_timebase_info(&info)
        ticksPerSecond=1_000_000_000*Double(info.denom)/Double(info.numer)
        do {
            transitionStart=try audio.beginMicrophoneConfiguration()
            stage="set-recording-category"
            // A2DP permits Bluetooth output only. HFP permits a headset input;
            // the session still chooses the real hardware route and its rate.
            // 60 · Listening only (speech): A2DP and no HFP, so the headphones keep playing the song.
            try session.setCategory(.playAndRecord,mode:.measurement,options:listenOnly ? [.defaultToSpeaker,.allowBluetoothA2DP]:[.defaultToSpeaker,.allowBluetooth,.allowBluetoothA2DP])
            stage="activate-recording-session"
            try session.setActive(true)
            // 66 · Haptics and system sounds play during the take only through an external input; on the built-in
            // microphone they stay silent (they were allowed for every take and the Taptic Engine was in it).
            MicrophoneHaptics.refresh()
            stage="inspect-recording-route"
            // Input access can initialize I/O. Reject a genuinely absent route
            // before asking AVAudioEngine to create its input node.
            if !session.isInputAvailable,session.currentRoute.inputs.isEmpty,session.availableInputs?.isEmpty != false {
                throw LiveInputError.unavailable
            }
            // 60: a stereo take on a mono route tries the built-in microphone's stereo pattern.
            if requestedChannels==2,!session.currentRoute.inputs.contains(where:{($0.channels?.count ?? 0)>=2}){_ = MonitorInput.preferStereoBuiltInMicrophone()}
            // Observe I/O before this lease accesses the pre-created input.
            // This read must not change input enablement or hardware formats.
            let beforeInputNode=LiveInputRouteSnapshot.IOUnit(engine.outputNode)
            audio.noteMicrophoneInputAccess(on:engine)
            let input=engine.inputNode
            let hardware=input.inputFormat(forBus:0),format=input.outputFormat(forBus:0)
            let routes=[LiveInputRouteSnapshot.capture(engine,stage:"activated-playAndRecord",outputUnitBeforeInputNode:beforeInputNode)]
            observedRoutes=routes
            stage="validate-recording-formats"
            func usable(_ format:AVAudioFormat)->Bool{format.sampleRate.isFinite && (8000...192000).contains(format.sampleRate) && format.channelCount>0 && format.channelCount<=32}
            if routes.last?.hardwareAbsent==true{throw LiveInputSetupFailure(LiveInputError.unavailable,routes:routes)}
            // Apple defines enabled input by its hardware INPUT format. The
            // output format alone can be cached while the hardware is disabled.
            // Never install a tap using a manufactured fallback format.
            guard usable(hardware),usable(format)else{throw LiveInputSetupFailure(LiveInputError.notReady,routes:routes)}
            guard format.commonFormat == .pcmFormatFloat32 else{throw LiveInputSetupFailure(LiveInputError.unsupportedFormat,routes:routes)}
            routeDiagnostics=routes
            // 60: stereo only when asked and both the hardware and the node give two channels.
            let wanted=requestedChannels==2 && hardware.channelCount>=2 && format.channelCount>=2 ? 2:1
            let ring=try InputRingHandle(rate:format.sampleRate,limit:min(limit,max(0.2,duration)),channels:wanted)
            guard let captured=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:format.sampleRate,channels:AVAudioChannelCount(ring.channels),interleaved:false)else{throw LiveInputSetupFailure(LiveInputError.unsupportedFormat,routes:routes)}
            channels=ring.channels;maximumSeconds=ring.limit
            let worker=InputDrain(ring:ring,format:captured,receiver:try receiver(captured),onFailure:InputNotifications.forward(onFailure))
            let resources=InputResources(engine:engine,ring:ring,worker:worker,lease:lease,restoreOutput:{[weak audio] in
                if let audio {
                    try audio.restoreAfterMicrophone(expectedEngine:engine,category:category,mode:mode,options:options)
                }else{
                    // With no owning controller, release the old input graph.
                    // InputResources still checks its global lease before this.
                    engine.stop()
                    try AVAudioSession.sharedInstance().setCategory(category,mode:mode,options:options)
                }
            })
            pending=resources
            self.resources=resources;sampleRate=format.sampleRate
            // 60: an AVAudioSinkNode replaces the 1,024-frame tap: every I/O buffer goes to the
            // record ring and, while monitoring, to the kernel's monitor ring (MonitorInput).
            stage="install-recording-sink"
            let sink=MonitorInput.makeSink(InputSinkTargets(ring:ring,kernel:monitor,shareWithListeners:shareWithListeners,rate:format.sampleRate))
            MonitorInput.attach(sink,to:engine,format:format);resources.sink=sink
            stage="resume-shared-recording-graph"
            if !engine.isRunning{try audio.resumeOutputAfterInputChange()}
            guard engine.isRunning else{throw LiveInputError.outputUnavailable}
            audio.finishMicrophoneConfiguration(transitionStart,ready:true)
            transitionStart=nil
            stage="schedule-recording"
            let chosenDelay:Double
            if let schedule{guard let value=schedule(delay)else{throw LiveInputError.invalidSamples};chosenDelay=value}else{chosenDelay=delay}
            guard chosenDelay.isFinite,chosenDelay>=delay,chosenDelay<=600 else{throw LiveInputError.invalidSamples}
            var chosenDuration:Double
            if let scheduleDuration{guard let value=scheduleDuration()else{throw LiveInputError.invalidSamples};chosenDuration=value}else{chosenDuration=min(limit,duration)}
            guard chosenDuration.isFinite,chosenDuration>0,chosenDuration<=min(limit,duration)else{throw LiveInputError.invalidSamples}
            // 60: never past what the ring was granted (120.25 s until the kernel's long rings).
            chosenDuration=min(chosenDuration,ring.limit)
            self.duration=chosenDuration
            startHostTime=mach_absolute_time()+UInt64(max(0.05,chosenDelay)*ticksPerSecond)
            guard lg_input_arm_limit(ring.pointer,startHostTime,UInt64(ceil(sampleRate*chosenDuration))) != 0 else{throw LiveInputError.invalidSamples}
            worker.start()
        }catch{
            audio.finishMicrophoneConfiguration(transitionStart,ready:false)
            // Capture real duplex route/format metadata BEFORE restoring the
            // playback category, without exporting port names or recording PCM.
            audio.recordInputFailure(error,stage:stage,routes:observedRoutes)
            // The root lease handles presentation/retry; never silently replace
            // the continuing beat with a separate recording-only audio engine.
            // A failed initializer has no LiveMicrophone deinit to retry a
            // transient rollback failure. Retry once synchronously, before any
            // newer lease can begin; never leave an asynchronous stale rollback.
            InputSessionOwnership.close(lease.id)
            var cleanupFailure:Error?
            for _ in 0..<2 {
                do {
                    if let pending{try pending.stop()}
                    else if InputSessionOwnership.owns(lease.id){try audio.restoreAfterMicrophone(expectedEngine:engine,category:category,mode:mode,options:options);InputSessionOwnership.restored(lease.id)}
                    cleanupFailure=nil;break
                }catch {
                    cleanupFailure=error
                    if pending?.restorationComplete==true{break}
                }
            }
            if let cleanupFailure {
                audio.recordInputCleanupFailure(cleanupFailure)
                if let failure=error as? LiveInputSetupFailure{throw LiveInputSetupFailure(failure,routes:failure.routes,cleanupFailure:cleanupFailure)}
                throw LiveInputCleanupFailure(primary:error,cleanup:cleanupFailure)
            }
            throw error
        }
    }
    deinit{let resources=resources;Task{@MainActor in try? resources.stop()}}
    func stop()throws{try resources.stop()}
    /// 84 · After `stop`, whatever it threw (iOS refuses the output during a call): the receiver has the whole take and has closed its file.
    var delivered:Bool{resources.worker.delivered}
    /// 84 · Why the input ended by itself (the file could not keep up, the microphone gave broken sound), or nil.
    var cutShort:String?{resources.worker.cutShort}
    var stopMetrics:LiveInputStopMetrics?{resources.stopMetrics}
}
