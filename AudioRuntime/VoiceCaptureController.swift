import Foundation
import AVFoundation
import Observation
import MusicDomain

struct VoiceCaptureResult:Sendable {
    let sourceURL:URL;let data:Data;let record:AudioAssetRecord;let analysis:VoiceAnalysis
    /// 59: what the take became (notes with expression, beatbox hits or chords; key, tempo, issues).
    let transcription:VoiceTranscription
    /// 59: recorded without the beat ("Free, no beat").
    let freeTake:Bool
}
/// 59 · How a take is analysed after Stop: its mode, the song tempo it was recorded against, the
/// musician's beatbox calibration, and the analyzer that already heard it while it was recorded.
struct VoiceAnalysisJob:Sendable {
    let mode:VoiceMode
    let freeTake:Bool
    let bpm:Double
    let calibration:BeatboxCalibration?
    let heard:VoiceAnalysisFeed?
    static let melody=VoiceAnalysisJob(mode:.melody,freeTake:false,bpm:120,calibration:nil,heard:nil)
}
private enum VoiceSourceIO {
    nonisolated static func write(_ samples:[Float],to url:URL)throws {
        let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:48000,channels:1,interleaved:false)!
        let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count))!
        buffer.frameLength=AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer{source in buffer.floatChannelData![0].update(from:source.baseAddress!,count:source.count)}
        let file=try AVAudioFile(forWriting:url,settings:format.settings);try file.write(from:buffer)
    }
    nonisolated static func countIn(to url:URL,bpm:Double)throws {
        let length=Int((240/bpm*48000).rounded());var samples=[Float](repeating:0,count:length)
        for beat in 0..<4{let start=Int((Double(beat)*60/bpm*48000).rounded());for frame in 0..<min(2400,length-start){let t=Double(frame)/48000;samples[start+frame]=Float(sin(2*Double.pi*(beat==0 ? 2200:1600)*t)*exp(-t*100)*0.5)}}
        try write(samples,to:url)
    }
    nonisolated static func fixture(to url:URL)throws {
        // Native fixture exercises the same off-tap conversion/file sink as a
        // 44.1 kHz input route; it remains explicitly synthetic in UI/metadata.
        let rate=44100,voiceFrames=35280
        var samples=[Float](repeating:0,count:rate*3)
        for (index,pitch) in [60,64,67].enumerated(){let hz=440*pow(2,Double(pitch-69)/12);for frame in 0..<voiceFrames{let t=Double(frame)/Double(rate);let gain=min(1,t/0.01,Double(voiceFrames-1-frame)/Double(rate)/0.01);samples[index*rate+frame]=Float(sin(2*Double.pi*hz*t)*gain*0.6)}}
        let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:Double(rate),channels:1,interleaved:false)!
        let receiver=try VoicePCMSink.receiver(url:url,input:format)
        for start in stride(from:0,to:samples.count,by:997){
            let count=min(997,samples.count-start),buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count))!
            buffer.frameLength=AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer{buffer.floatChannelData![0].update(from:$0.baseAddress!.advanced(by:start),count:count)}
            try receiver.receive(buffer)
        }
        try receiver.finish()
    }
    nonisolated static func analyze(_ url:URL,recordedAt:Date?,inputLatency:Double?,tempoBPM:Double?,origin:AudioAssetRecord.Origin,job:VoiceAnalysisJob = .melody,progress:@escaping @Sendable(Double)->Void)throws->VoiceCaptureResult {
        let count=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        // 59: two minutes of mono Float32 at 48 kHz is 23 MB (the asset cap is 32 MB).
        guard (64...32_000_000).contains(count)else{throw VoiceAnalysisError.invalidInput}
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let rate=file.processingFormat.sampleRate,declaredFrames=file.length
        guard rate.isFinite,(8000...192000).contains(rate),file.processingFormat.channelCount==1,declaredFrames>0,Double(declaredFrames)<=rate*AudioAssetRecord.maximumDuration else{throw VoiceAnalysisError.invalidInput}
        let samples=try readComplete(file,declaredFrames:declaredFrames)
        let data=try Data(contentsOf:url),duration=Double(samples.count)/rate
        let record=AudioAssetRecord(sha256:try AssetIntegrity.sha256(data),byteCount:data.count,sampleRate:rate,duration:duration,origin:origin,recordedAt:recordedAt,inputLatencySeconds:inputLatency,tempoBPM:tempoBPM)
        try AssetIntegrity.validate(data,record:record)
        progress(0.3)
        // The analyzer heard the take while it was recorded; a file without one (a fixture, a
        // retry) is analysed now. Without group E's DSP both run the Swift fallback.
        let signal:VoiceSignal
        if let heard=job.heard{signal=heard.finish()}
        else{
            let fresh=VoiceAnalysisSession(inputRate:rate,mode:job.mode);fresh.push(samples)
            try Task.checkCancellation()
            signal=fresh.finish()
        }
        progress(0.8)
        var transcription=VoiceTranscriber.transcribe(signal,mode:job.mode,bpm:job.bpm,freeTake:job.freeTake,calibration:job.calibration)
        // The stored source is the reference: its exact length, whatever rate the input had.
        transcription.duration=duration
        let analysis=VoiceAnalysis(transcription:transcription,waveform:VoiceAnalysis.waveform(samples))
        progress(1)
        return VoiceCaptureResult(sourceURL:url,data:data,record:record,analysis:analysis,transcription:transcription,freeTake:job.freeTake)
    }
    /// 59 · A named synthetic take (`--voice-fixture`): its analyzer output is the fixture's, its
    /// source recording a plain rendering of it, marked as a synthetic fixture.
    nonisolated static func fixture(_ fixture:VoiceFixtures.Fixture,bpm:Double,calibration:BeatboxCalibration?,to url:URL)throws->VoiceCaptureResult {
        let samples=VoiceFixtures.render(fixture.signal)
        try write(samples,to:url)
        let data=try Data(contentsOf:url)
        let record=AudioAssetRecord(sha256:try AssetIntegrity.sha256(data),byteCount:data.count,sampleRate:48000,duration:Double(samples.count)/48000,origin:.syntheticFixture,tempoBPM:fixture.freeTake ? nil:bpm)
        try AssetIntegrity.validate(data,record:record)
        let transcription=VoiceTranscriber.transcribe(fixture.signal,mode:fixture.mode,bpm:bpm,freeTake:fixture.freeTake,calibration:calibration)
        return VoiceCaptureResult(sourceURL:url,data:data,record:record,analysis:VoiceAnalysis(transcription:transcription,waveform:VoiceAnalysis.waveform(samples)),transcription:transcription,freeTake:fixture.freeTake)
    }
    nonisolated private static func readComplete(_ file:AVAudioFile,declaredFrames:AVAudioFramePosition)throws->[Float] {
        // A native 139,200-frame CAF returned only 138,240 frames from one read.
        // Accumulate explicit bounded reads; never pad or call a short prefix
        // the complete original recording.
        guard let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:4096),file.framePosition==0 else{throw VoiceAnalysisError.invalidInput}
        var samples:[Float]=[];samples.reserveCapacity(Int(declaredFrames))
        while samples.count<Int(declaredFrames) {
            try Task.checkCancellation()
            let requested=AVAudioFrameCount(min(4096,Int(declaredFrames)-samples.count)),position=file.framePosition
            buffer.frameLength=0
            try file.read(into:buffer,frameCount:requested)
            let actual=buffer.frameLength
            guard actual>0,actual<=requested,file.framePosition==position+AVAudioFramePosition(actual),let channel=buffer.floatChannelData?[0]else{throw VoiceAnalysisError.invalidInput}
            let chunk=UnsafeBufferPointer(start:channel,count:Int(actual))
            guard chunk.allSatisfy(\.isFinite)else{throw VoiceAnalysisError.invalidInput}
            samples.append(contentsOf:chunk)
        }
        guard samples.count==Int(declaredFrames),file.framePosition==declaredFrames,file.length==declaredFrames else{throw VoiceAnalysisError.invalidInput}
        // AVAudioFile may throw when asked to read at EOF; the exact decoded
        // count, cursor and stable declared length above prove completion.
        return samples
    }
}

/// The converter invokes its input block synchronously from one serial drain
/// call. This box transfers buffer ownership into that block without capturing
/// a mutable local or sharing the PCM buffer with an unrelated executor.
private final class VoiceConversionInput:@unchecked Sendable {
    private let buffer:AVAudioPCMBuffer
    private var supplied=false
    init(_ buffer:AVAudioPCMBuffer){self.buffer=buffer}
    func next(_ state:UnsafeMutablePointer<AVAudioConverterInputStatus>)->AVAudioBuffer? {
        if supplied{state.pointee = .noDataNow;return nil}
        supplied=true;state.pointee = .haveData;return buffer
    }
}

/// AVAudioFile and converter are confined to the input drain's serial worker.
/// The original capture remains mono 48 kHz Float32 CAF regardless of input route.
final class VoicePCMSink:@unchecked Sendable {
    private var file:AVAudioFile?
    private let converter:AVAudioConverter?
    private let outputFormat:AVAudioFormat
    init(url:URL,input:AVAudioFormat)throws {
        guard let output=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:48000,channels:1,interleaved:false)else{throw VoiceAnalysisError.invalidInput}
        outputFormat=output
        file=try AVAudioFile(forWriting:url,settings:output.settings)
        if input.sampleRate==48000{converter=nil}
        else{guard let value=AVAudioConverter(from:input,to:output)else{throw VoiceAnalysisError.invalidInput};value.primeMethod = .none;converter=value}
    }
    nonisolated static func receiver(url:URL,input:AVAudioFormat)throws->LiveInputReceiver {
        let sink=try VoicePCMSink(url:url,input:input)
        return LiveInputReceiver(receive:{ @Sendable [sink] buffer in try sink.append(buffer)},finish:{ @Sendable [sink] in try sink.finish()},keepsCut:true)
    }
    private func append(_ buffer:AVAudioPCMBuffer)throws {
        guard let file else{throw VoiceAnalysisError.invalidInput}
        guard let converter else{try file.write(from:buffer);return}
        let capacity=AVAudioFrameCount(ceil(Double(buffer.frameLength)*48000/buffer.format.sampleRate)+64)
        guard let output=AVAudioPCMBuffer(pcmFormat:outputFormat,frameCapacity:capacity)else{throw VoiceAnalysisError.invalidInput}
        let input=VoiceConversionInput(buffer)
        var failure:NSError?
        let status=converter.convert(to:output,error:&failure){ @Sendable [input] _,state in input.next(state) }
        if status == .error{throw failure ?? VoiceAnalysisError.invalidInput as NSError}
        if output.frameLength>0{try file.write(from:output)}
    }
    private func finish()throws {
        defer{file=nil}
        guard let file,let converter else{return}
        for _ in 0..<8 {
            guard let output=AVAudioPCMBuffer(pcmFormat:outputFormat,frameCapacity:4096)else{throw VoiceAnalysisError.invalidInput}
            var failure:NSError?
            let status=converter.convert(to:output,error:&failure){_,state in state.pointee = .endOfStream;return nil}
            if status == .error{throw failure ?? VoiceAnalysisError.invalidInput as NSError}
            if output.frameLength>0{try file.write(from:output)}
            if status == .endOfStream || output.frameLength==0{return}
        }
        throw VoiceAnalysisError.invalidInput
    }
}

@MainActor @Observable final class VoiceCaptureController {
    /// 59: `interrupted` holds a take a call (or another interruption) cut short: what was
    /// recorded is kept and waits for "Analyse" or "Record anew".
    enum State:Equatable {case idle,preparing,waiting,countIn,recording,interrupted,analyzing,ready}
    var state:State = .idle;var result:VoiceCaptureResult?{didSet{resultVersion+=1}};var error:String?
    /// 59: changes with every result (a re-analysis keeps the same recording and record).
    private(set) var resultVersion=0
    var elapsed=0.0;var remaining=4;var waitingSeconds=0.0;var plannedDuration=0.0;var level=0.0;var progress=0.0;var originalPlaying=false
    /// 59: the live trace (level, hint, pitch line, hits or chords) while recording.
    var trace=VoiceLiveTrace.Snapshot()
    /// 59: seconds kept by an interrupted take.
    var keptSeconds=0.0
    var isCapturing:Bool{state == .preparing || state == .waiting || state == .countIn || state == .recording}
    private var microphone:LiveMicrophone?
    private var countPlayer:AVAudioPlayer?;private var originalPlayer:AVAudioPlayer?
    private var timer:Timer?;private var worker:Task<VoiceCaptureResult,Error>?
    private var generation=0;private var recordedAt:Date?;private var inputLatency:Double?;private var tempoBPM:Double?;private var origin:AudioAssetRecord.Origin = .microphone;private var activeURL:URL?
    private var job=VoiceAnalysisJob.melody
    private var tracer:VoiceLiveTrace?
    private var live:VoiceLiveMonitor?
    /// `mode`, `freeTake` and `calibration` (59) choose what the take becomes; `live` plays the
    /// voice on the instrument while recording ("Hear the instrument while I sing").
    func start(
        audio: AudioController,
        bpm: Double,
        duration: Double,
        countIn: Bool,
        mode: VoiceMode = .melody,
        freeTake: Bool = false,
        calibration: BeatboxCalibration? = nil,
        live: VoiceLiveMonitor? = nil,
        schedule: (@MainActor (Double) -> Double?)? = nil,
        scheduleDuration: (@MainActor () -> Double?)? = nil
    ) async {
        guard !isCapturing,state != .analyzing else{return}
        if state == .interrupted{clearActive()} // 84: a new take instead of the one that waited
        stopOriginal();state = .preparing;plannedDuration=0;waitingSeconds=0;elapsed=0;level=0;error=nil;trace=VoiceLiveTrace.Snapshot();keptSeconds=0;generation+=1;let attempt=generation
        let permission=await MicrophoneAccess.request() // 66 · K: after the one-button primer, the first time
        guard attempt==generation else{return}
        guard permission else{error=NSLocalizedString("Microphone access was denied. You can still write notes in Piano roll.",comment:"");state=result==nil ? .idle:.ready;return}
        do {
            guard bpm.isFinite,(40...240).contains(bpm),duration.isFinite,duration>0 else{throw VoiceAnalysisError.invalidInput}
            if !audio.isPrepared{try audio.prepare()}
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent("VoiceDraft-"+UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let url=folder.appendingPathComponent("source.caf");activeURL=url
            let bar=countIn ? 240/bpm:0
            if countIn {
                let click=folder.appendingPathComponent("count-in.caf")
                try await Task.detached{try VoiceSourceIO.countIn(to:click,bpm:bpm)}.value
                guard attempt==generation else{return}
                let player=try AVAudioPlayer(contentsOf:click);player.prepareToPlay();player.volume=0.4;countPlayer=player
            }
            let limit=min(VoiceTake.maximumSeconds,duration)
            self.live=live
            var heard:VoiceAnalysisFeed?
            var tracer:VoiceLiveTrace?
            let stream=try LiveMicrophone(audio:audio,delay:0.2+bar,duration:limit,maximum:VoiceTake.maximumSeconds,schedule:schedule,scheduleDuration:scheduleDuration,receiver:{format in
                // 59: the take goes to the file, to the analyzer (while it records), to the live
                // trace and, when asked, to the live follower. 84: the input's drain worker only writes the file (`VoiceAnalysisFeed`).
                let sink=try VoicePCMSink.receiver(url:url,input:format)
                let analysis=VoiceAnalysisSession(inputRate:format.sampleRate,mode:mode)
                let trace=VoiceLiveTrace(inputRate:format.sampleRate,mode:mode,bpm:bpm)
                let follower=mode == .melody ? live?.makeWorker(inputRate:format.sampleRate):nil
                let feed=VoiceAnalysisFeed(analysis:analysis,trace:trace,follower:follower)
                heard=feed;tracer=trace
                return VoiceTee.receiver(sink:sink,feed:feed)
            },onFailure:{[weak self] message in
                guard let self,self.generation==attempt,self.isCapturing else{return}
                if self.state == .recording{self.finish(attempt:attempt)}else{self.fail(message)}
            })
            microphone=stream
            self.tracer=tracer
            job=VoiceAnalysisJob(mode:mode,freeTake:freeTake,bpm:bpm,calibration:calibration,heard:heard)
            if let player=countPlayer {
                let untilClick=stream.secondsUntilStart-bar
                guard untilClick>0,player.play(atTime:player.deviceCurrentTime+untilClick)else{throw VoiceAnalysisError.invalidInput}
            }
            recordedAt=nil;inputLatency=AVAudioSession.sharedInstance().inputLatency;tempoBPM=freeTake ? nil:bpm;origin = .microphone
            elapsed=0;remaining=countIn ? 4:0;plannedDuration=stream.duration;waitingSeconds=stream.secondsUntilStart;state = .waiting
            timer?.invalidate();timer=Timer.scheduledTimer(withTimeInterval:1/30,repeats:true){[weak self] _ in Task { @MainActor in self?.poll(bpm:bpm) }}
        }catch{guard generation==attempt else{return};fail(error.localizedDescription)}
    }
    private func poll(bpm:Double){
        guard let microphone else{return}
        let until=microphone.secondsUntilStart
        waitingSeconds=until
        if state == .waiting || state == .countIn {
            let bar=countPlayer==nil ? 0:240/bpm
            if until<=0{state = .recording;remaining=0}
            else if bar>0,until<=bar{state = .countIn;remaining=min(4,max(1,Int(ceil(until*bpm/60))))}
            else{state = .waiting}
        }
        elapsed=microphone.elapsed;level=microphone.level
        if let tracer{trace=tracer.snapshot()}
        if elapsed==0,microphone.secondsSinceStart>2{fail(LiveInputError.unavailable.localizedDescription);return}
        if let date=microphone.recordedAt{recordedAt=date}
        if microphone.complete{finish(attempt:generation)}
    }
    func stop(){
        if state == .waiting || state == .countIn || state == .preparing {
            generation+=1;calibrating=false;try? microphone?.stop();microphone=nil;timer?.invalidate();timer=nil;countPlayer?.stop();countPlayer=nil;endLive();clearActive();state=result==nil ? .idle:.ready;return
        }
        if state == .recording{finish(attempt:generation)}
    }
    /// 59 · A call or another interruption: what was recorded stays and waits for the musician
    /// ("Recording was interrupted. 0:34 was kept; analyse it?"). Before the take starts it simply
    /// stops.
    func interrupt(){
        guard state == .recording,!calibrating else{stop();return}
        guard endInput() else{return}
        hold()
    }
    /// Stops the input. 84: the take's file is closed before the output comes back. iOS refuses the output during a call, and that must not cost
    /// the take; it did here. False, after `fail`, only when there is no whole file.
    private func endInput()->Bool {
        do{try microphone?.stop()}catch{
            guard microphone?.delivered==true else{fail(error.localizedDescription);return false}
        }
        return true
    }
    /// What was recorded waits for "Analyse" or "Record anew". `reason` is said when nothing was.
    private func hold(_ reason:String?=nil){
        recordedAt=microphone?.recordedAt ?? recordedAt
        keptSeconds=microphone?.elapsed ?? elapsed
        microphone=nil;countPlayer?.stop();countPlayer=nil;timer?.invalidate();timer=nil;endLive()
        if keptSeconds<0.25{clearActive();error=reason;state=result==nil ? .idle:.ready;return}
        state = .interrupted
    }
    /// "Analyse" after an interruption.
    func analyzeInterrupted(){
        guard state == .interrupted,let url=activeURL else{return}
        state = .analyzing;progress=0;analyze(url,attempt:generation)
    }
    /// "Record anew" after an interruption: the kept part is dropped.
    func dropInterrupted(){
        guard state == .interrupted else{return}
        generation+=1;clearActive();state=result==nil ? .idle:.ready
    }
    /// 59 · Listens for "Teach me your sounds": hits show in `trace` (with their features); on
    /// Stop nothing is analysed or kept.
    func listen(audio:AudioController)async {
        calibrating=true
        await start(audio:audio,bpm:120,duration:VoiceTake.maximumSeconds,countIn:false,mode:.beatbox,freeTake:true)
        if !isCapturing{calibrating=false}
    }
    private var calibrating=false
    private func finish(attempt:Int){
        guard let url=activeURL,state != .analyzing else{return}
        if calibrating {
            calibrating=false;try? microphone?.stop();microphone=nil;countPlayer?.stop();countPlayer=nil;timer?.invalidate();timer=nil;endLive();clearActive()
            state=result==nil ? .idle:.ready;return
        }
        guard endInput() else{return}
        // 84: the input ended by itself (the file could not keep up, the microphone gave broken sound): what came before waits, as after a call.
        if let reason=microphone?.cutShort{hold(reason);return}
        recordedAt=microphone?.recordedAt ?? recordedAt
        microphone=nil;state = .analyzing;countPlayer?.stop();countPlayer=nil;timer?.invalidate();timer=nil;progress=0;endLive()
        analyze(url,attempt:attempt)
    }
    private func endLive(){live?.stop();live=nil;tracer=nil}
    private func analyze(_ url:URL,attempt:Int){
        let progress:@Sendable(Double)->Void={ [weak self] value in Task { @MainActor in guard let self,self.generation==attempt else{return};self.progress=value } }
        let date=recordedAt,latency=inputLatency,bpm=tempoBPM,kind=origin,job=job
        // The live analyzer is used once; a later re-analysis reads the file.
        self.job=VoiceAnalysisJob(mode:job.mode,freeTake:job.freeTake,bpm:job.bpm,calibration:job.calibration,heard:nil)
        let task=Task.detached(priority:.userInitiated){try VoiceSourceIO.analyze(url,recordedAt:date,inputLatency:latency,tempoBPM:bpm,origin:kind,job:job,progress:progress)};worker=task
        Task{do{let value=try await task.value;guard generation==attempt else{return};if let old=result?.sourceURL.deletingLastPathComponent(){try? FileManager.default.removeItem(at:old)};result=value;activeURL=nil;state = .ready;worker=nil}
            catch{guard generation==attempt else{return};if !(error is CancellationError){fail(error.localizedDescription)}}}
    }
    /// 59 · The same recording analysed again: in another mode, or after teaching beatbox sounds.
    func reanalyze(mode:VoiceMode,calibration:BeatboxCalibration?){
        guard let current=result,!isCapturing,state != .analyzing,current.transcription.source != .fixture else{return}
        generation+=1;let attempt=generation
        job=VoiceAnalysisJob(mode:mode,freeTake:current.freeTake,bpm:job.bpm,calibration:calibration,heard:nil)
        recordedAt=current.record.recordedAt;inputLatency=current.record.inputLatencySeconds;tempoBPM=current.record.tempoBPM;origin=current.record.origin
        state = .analyzing;progress=0
        let progress:@Sendable(Double)->Void={ [weak self] value in Task { @MainActor in guard let self,self.generation==attempt else{return};self.progress=value } }
        let url=current.sourceURL,date=recordedAt,latency=inputLatency,bpm=tempoBPM,kind=origin,job=job
        let task=Task.detached(priority:.userInitiated){try VoiceSourceIO.analyze(url,recordedAt:date,inputLatency:latency,tempoBPM:bpm,origin:kind,job:job,progress:progress)};worker=task
        Task{do{let value=try await task.value;guard generation==attempt else{return};result=value;state = .ready;worker=nil}
            catch{guard generation==attempt else{return};if !(error is CancellationError){self.error=error.localizedDescription;state = .ready}}}
    }
    /// 59 · A named synthetic take (`--voice-fixture=<name>`), never the microphone.
    func loadFixture(named name:String,bpm:Double,calibration:BeatboxCalibration?)async {
        guard !isCapturing,let fixture=VoiceFixtures.make(name,bpm:bpm)else{return}
        generation+=1;let attempt=generation;origin = .syntheticFixture;state = .analyzing;error=nil
        job=VoiceAnalysisJob(mode:fixture.mode,freeTake:fixture.freeTake,bpm:bpm,calibration:calibration,heard:nil)
        do {
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent("VoiceFixture-"+UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let url=folder.appendingPathComponent("source.caf")
            let value=try await Task.detached{try VoiceSourceIO.fixture(fixture,bpm:bpm,calibration:calibration,to:url)}.value
            guard generation==attempt else{return}
            if let old=result?.sourceURL.deletingLastPathComponent(){try? FileManager.default.removeItem(at:old)}
            result=value;state = .ready
        }catch{guard generation==attempt else{return};fail(error.localizedDescription)}
    }
    func loadFixture()async {
        guard !isCapturing else{return};generation+=1;let attempt=generation;recordedAt=nil;inputLatency=nil;tempoBPM=nil;origin = .syntheticFixture;state = .analyzing;error=nil;job = .melody
        do{let folder=FileManager.default.temporaryDirectory.appendingPathComponent("VoiceFixture-"+UUID().uuidString);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true);let url=folder.appendingPathComponent("source.caf");activeURL=url;try await Task.detached{try VoiceSourceIO.fixture(to:url)}.value;guard generation==attempt else{return};analyze(url,attempt:attempt)}catch{guard generation==attempt else{return};fail(error.localizedDescription)}
    }
    func toggleOriginal()throws {
        if originalPlayer?.isPlaying==true{stopOriginal();return}
        guard let url=result?.sourceURL else{return};let player=try AVAudioPlayer(contentsOf:url);player.prepareToPlay();player.play();originalPlayer=player;originalPlaying=true
    }
    func pollOriginal(){originalPlaying=originalPlayer?.isPlaying ?? false}
    func stopOriginal(){originalPlayer?.stop();originalPlayer=nil;originalPlaying=false}
    private func fail(_ message:String){error=message;try? microphone?.stop();microphone=nil;countPlayer?.stop();countPlayer=nil;timer?.invalidate();timer=nil;endLive();clearActive();state=result==nil ? .idle:.ready}
    private func clearActive(){if let folder=activeURL?.deletingLastPathComponent(){try? FileManager.default.removeItem(at:folder)};activeURL=nil}
    func discard(){generation+=1;worker?.cancel();worker=nil;try? microphone?.stop();microphone=nil;timer?.invalidate();timer=nil;countPlayer?.stop();countPlayer=nil;endLive();stopOriginal();clearActive();if let folder=result?.sourceURL.deletingLastPathComponent(){try? FileManager.default.removeItem(at:folder)};result=nil;state = .idle}
}

/// 84 · The analyzer, the live trace and the live follower hear the take on a queue of their own. They ran on the worker that writes the
/// file, and an analysis slower than the singing filled the input's buffer and ended the take.
final class VoiceAnalysisFeed:@unchecked Sendable {
    private let queue=DispatchQueue(label:"com.alexgazin.LaGrilla.voice-analysis",qos:.userInitiated)
    private let analysis:VoiceAnalysisSession
    private let trace:VoiceLiveTrace
    private let follower:VoiceLiveWorker?
    init(analysis:VoiceAnalysisSession,trace:VoiceLiveTrace,follower:VoiceLiveWorker?){self.analysis=analysis;self.trace=trace;self.follower=follower}
    func push(_ samples:[Float]){
        queue.async{ [self] in samples.withUnsafeBufferPointer{analysis.push($0);trace.push($0);follower?.push($0)} }
    }
    /// What the analyzer made of the whole take. It waits for the sound still in the queue: never call it on the main actor.
    func finish()->VoiceSignal{queue.sync{analysis.finish()}}
}

/// 59 · One input buffer to the take's file and then to those who listen to it, on the drain worker (never the audio thread). The file
/// comes first: if it fails, the take ends.
enum VoiceTee {
    nonisolated static func receiver(sink:LiveInputReceiver,feed:VoiceAnalysisFeed)->LiveInputReceiver {
        LiveInputReceiver(receive:{ @Sendable buffer in
            try sink.receive(buffer)
            guard let channel=buffer.floatChannelData?[0] else{return}
            feed.push(Array(UnsafeBufferPointer(start:channel,count:Int(buffer.frameLength))))
        },finish:sink.finish,keepsCut:sink.keepsCut)
    }
}
